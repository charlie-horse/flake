# Garage (S3 object store), namespace `garage`: the clusters in
# cluster/definition.nix (`garage`), for every component that needs buckets.
#
#   Service <cluster> :3900 S3, path-style, on the cluster's non-edge nodes.
#     Consumers read the endpoint from ./settings.nix.
#   Deployment and Service <cluster>-<node>: one Garage per node; the
#     Service's fixed ClusterIP is that node's RPC address (:3901).
#
# Data in a node-local volume /var/lib/<cluster> on each node. Nodes join
# and the layout (zones, capacity) is set by hand once; buckets and keys
# live in Garage's metadata, one key per consumer.
# Secret garage/garage-secrets (sops: rpc-secret-<cluster>).
# Operating it: docs/k8s/apps.md#garage
{
  lib,
  cluster,
  k8sLib,
  ...
}:
let
  g = import ./settings.nix;
  inherit (g) namespace;
  secretName = "garage-secrets";
  edgeNodes = cluster.edge.nodes or [ ];

  labelsOf = c: n: {
    "app.kubernetes.io/name" = "garage";
    "app.kubernetes.io/instance" = c;
    "neuros.is/garage-node" = n;
    # Edge nodes serve RPC only; S3 clients use the other nodes.
    "neuros.is/garage-s3" = lib.boolToString (!lib.elem n edgeNodes);
  };

  configOf = c: spec: ip: ''
    replication_factor = ${toString spec.replicationFactor}
    metadata_dir = "/var/lib/garage/meta"
    data_dir = "/var/lib/garage/data"
    metadata_auto_snapshot_interval = "6h"
    rpc_bind_addr = "0.0.0.0:${toString g.rpcPort}"
    rpc_public_addr = "${ip}:${toString g.rpcPort}"

    [s3_api]
    api_bind_addr = "0.0.0.0:${toString g.s3Port}"
    s3_region = "${g.region}"

    [admin]
    api_bind_addr = "0.0.0.0:${toString g.adminPort}"
  '';

  # One Garage of cluster `c` on node `n`, RPC at `ip`.
  member =
    c: spec: n: ip:
    let
      name = "${c}-${n}";
      labels = labelsOf c n;
      edge = lib.elem n edgeNodes;
    in
    {
      imports = [
        (k8sLib.localVolume {
          inherit namespace name;
          node = n;
          path = "/var/lib/${c}";
          size = if edge then "30Gi" else "200Gi";
        })
      ];

      resources.core.v1.ConfigMap.${name} = {
        metadata = { inherit namespace labels; };
        data."garage.toml" = configOf c spec ip;
      };

      resources.apps.v1.Deployment.${name} = {
        metadata = { inherit namespace labels; };
        spec = {
          replicas = 1;
          selector.matchLabels = labels;
          strategy.type = "Recreate";
          template = {
            metadata.labels = labels;
            spec = {
              nodeSelector."kubernetes.io/hostname" = n;
              # Pinned to one node: tolerate its taints (the edge's too).
              tolerations = [ { operator = "Exists"; } ];
              securityContext.seccompProfile.type = "RuntimeDefault";
              containers = [
                {
                  name = "garage";
                  inherit (g) image;
                  command = [
                    "/garage"
                    "server"
                  ];
                  env = [
                    {
                      name = "GARAGE_RPC_SECRET";
                      valueFrom.secretKeyRef = {
                        name = secretName;
                        key = "rpc-secret-${c}";
                      };
                    }
                  ];
                  ports = [
                    {
                      name = "s3";
                      containerPort = g.s3Port;
                    }
                    {
                      name = "rpc";
                      containerPort = g.rpcPort;
                    }
                    {
                      name = "admin";
                      containerPort = g.adminPort;
                    }
                  ];
                  readinessProbe = {
                    tcpSocket.port = "s3";
                    periodSeconds = 10;
                  };
                  livenessProbe = {
                    tcpSocket.port = "rpc";
                    periodSeconds = 30;
                    failureThreshold = 5;
                  };
                  securityContext = {
                    allowPrivilegeEscalation = false;
                    capabilities.drop = [ "ALL" ];
                  };
                  resources = {
                    requests = {
                      cpu = "50m";
                      memory = "128Mi";
                    };
                    limits.memory = if edge then "512Mi" else "1Gi";
                  };
                  volumeMounts = [
                    {
                      name = "config";
                      mountPath = "/etc/garage.toml";
                      subPath = "garage.toml";
                      readOnly = true;
                    }
                    {
                      name = "data";
                      mountPath = "/var/lib/garage";
                    }
                  ];
                }
              ];
              volumes = [
                {
                  name = "config";
                  configMap.name = name;
                }
                {
                  name = "data";
                  persistentVolumeClaim.claimName = name;
                }
              ];
            };
          };
        };
      };

      # Fixed address of this node's RPC port; publishes not-ready pods so
      # nodes can reach each other before the layout exists.
      resources.core.v1.Service.${name} = {
        metadata = { inherit namespace labels; };
        spec = {
          clusterIP = ip;
          selector = labels;
          publishNotReadyAddresses = true;
          ports = [
            {
              name = "rpc";
              port = g.rpcPort;
              targetPort = "rpc";
            }
          ];
        };
      };
    };

  # S3 Service of cluster `c`: its non-edge nodes.
  s3Service = c: {
    resources.core.v1.Service.${c} = {
      metadata = {
        inherit namespace;
        labels."app.kubernetes.io/name" = "garage";
      };
      spec = {
        selector = {
          "app.kubernetes.io/name" = "garage";
          "app.kubernetes.io/instance" = c;
          "neuros.is/garage-s3" = "true";
        };
        ports = [
          {
            name = "s3";
            port = g.s3Port;
            targetPort = "s3";
          }
        ];
      };
    };
  };
in
{
  imports = lib.concatLists (
    lib.mapAttrsToList (
      c: spec: [ (s3Service c) ] ++ lib.mapAttrsToList (member c spec) spec.nodes
    ) cluster.garage
  );

  validation.strict = true;

  # baseline: Garage runs as root.
  resources.core.v1.Namespace.${namespace}.metadata.labels = {
    "pod-security.kubernetes.io/enforce" = "baseline";
    "pod-security.kubernetes.io/warn" = "restricted";
  };
}
