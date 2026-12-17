# Garage (S3 object store), namespace `garage`, for every component that
# needs buckets. Nodes, zones and copies: `garage` in cluster/definition.nix.
#
#   Service garage :3900 S3, path-style, every node; a client is served by
#     the Garage on its own node when there is one. Consumers read the
#     endpoint from ./settings.nix.
#   Service garage-web :80 website endpoint (bucket = Host header), same;
#     fixed ClusterIP cluster.nixCache.webServiceIP, which the cluster
#     nodes read the Nix cache from.
#   Deployment and Service garage-<node>: one Garage per node; the
#     Service's fixed ClusterIP is that node's RPC address (:3901).
#
# Data in a node-local volume /var/lib/garage on each node. Nodes join and
# the layout (zones, capacity) is set by hand once; buckets and keys live
# in Garage's metadata, one key per consumer.
# Secrets (sops): garage/garage-secrets (rpc-secret), garage/garage-admin
# (admin-token: bearer token of the admin API, :3903). Docs: docs/k8s/apps.md#garage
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

  spec = cluster.garage;
  podLabels."app.kubernetes.io/name" = g.name;
  labelsOf = n: podLabels // { "neuros.is/garage-node" = n; };

  configOf = ip: ''
    replication_factor = ${toString spec.replicationFactor}
    metadata_dir = "/var/lib/garage/meta"
    data_dir = "/var/lib/garage/data"
    metadata_auto_snapshot_interval = "6h"
    rpc_bind_addr = "0.0.0.0:${toString g.rpcPort}"
    rpc_public_addr = "${ip}:${toString g.rpcPort}"

    [s3_api]
    api_bind_addr = "0.0.0.0:${toString g.s3Port}"
    s3_region = "${g.region}"

    [s3_web]
    bind_addr = "0.0.0.0:${toString g.webPort}"
    root_domain = "${g.webRootDomain}"
    index = "index.html"

    [admin]
    api_bind_addr = "0.0.0.0:${toString g.adminPort}"
  '';

  # The Garage on node `n`, RPC at `node.rpcIP`.
  member =
    n: node:
    let
      name = "${g.name}-${n}";
      labels = labelsOf n;
      edge = lib.elem n edgeNodes;
    in
    {
      imports = [
        (k8sLib.localVolume {
          inherit namespace name;
          node = n;
          path = "/var/lib/garage";
          size = if edge then "30Gi" else "200Gi";
        })
      ];

      resources.core.v1.ConfigMap.${name} = {
        metadata = { inherit namespace labels; };
        data."garage.toml" = configOf node.rpcIP;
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
                        key = "rpc-secret";
                      };
                    }
                    {
                      name = "GARAGE_ADMIN_TOKEN";
                      valueFrom.secretKeyRef = {
                        name = "garage-admin";
                        key = "admin-token";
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
                    {
                      name = "web";
                      containerPort = g.webPort;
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
          clusterIP = node.rpcIP;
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

  # A Service in front of every Garage, with one port.
  service = port: extraSpec: {
    metadata = {
      inherit namespace;
      labels = podLabels;
      annotations."traefik.io/service.nativelb" = "true";
    };
    spec = {
      selector = podLabels;
      trafficDistribution = "PreferSameNode";
      ports = [ port ];
    }
    // extraSpec;
  };
in
{
  imports = lib.mapAttrsToList member spec.nodes;

  validation.strict = true;

  # Both Services: the Garage on the client's node, else any. The
  # annotation makes the edge's Traefik send to the ClusterIP instead of
  # pod IPs, so kube-proxy on the edge node picks its own Garage.
  resources.core.v1.Service = {
    ${g.name} = service {
      name = "s3";
      port = g.s3Port;
      targetPort = "s3";
    } { };
    # The cluster nodes read the Nix cache here (custom.nixCache.inCluster).
    ${g.webName} = service {
      name = "http";
      port = 80;
      targetPort = "web";
    } { clusterIP = cluster.nixCache.webServiceIP; };
  };

  # baseline: Garage runs as root.
  resources.core.v1.Namespace.${namespace}.metadata.labels = {
    "pod-security.kubernetes.io/enforce" = "baseline";
    "pod-security.kubernetes.io/warn" = "restricted";
  };
}
