# authentik server and worker from the authentik Helm chart
# (charts.authentik, image ghcr.io/goauthentik/server). The chart's bundled
# postgresql subchart is off (k8sLib.postgres runs our own, in default.nix).
{
  lib,
  pkgs,
  catenix,
  charts,
  cluster,
  k8sLib,
  kubeVersion,
  ...
}:
let
  inherit (import ./settings.nix)
    namespace
    secretName
    blueprintsConfigMap
    db
    ;

  # Scheduling, sizing and hardening shared by server and worker. The image
  # runs as `authentik` (uid 1000), so both meet `restricted`.
  common = {
    # One per node but the edge nodes (with the "hard" anti-affinity below).
    replicas = lib.length (lib.attrNames k8sLib.workloadNodes);
    # One per node leaves no node for a surge pod, and the old pod would
    # never go: replace one at a time instead.
    deploymentStrategy = {
      type = "RollingUpdate";
      rollingUpdate = {
        maxSurge = 0;
        maxUnavailable = 1;
      };
    };
    # Those nodes' taints, so one lands on each of them.
    tolerations = k8sLib.nodeTolerations;
    securityContext = {
      runAsNonRoot = true;
      seccompProfile.type = "RuntimeDefault";
    };
    containerSecurityContext = {
      allowPrivilegeEscalation = false;
      capabilities.drop = [ "ALL" ];
    };
    resources = {
      requests = {
        cpu = "100m";
        memory = "512Mi";
      };
      limits.memory = "1536Mi";
    };
  };

  # Honour X-Forwarded-For/-Proto only from the public edge: Traefik
  # (apps/edge) uses hostNetwork, so it reaches the pods and ClusterIPs
  # from its node's cni0 (.1) or flannel.1 (.0) address in that node's pod
  # CIDR (any node subnet, as the controller picks them); loopback is for
  # healthchecks. Ordinary pods get .2 and up, so they cannot forge client
  # IPs. -Proto must stay trusted from the edge, or the issuer becomes
  # http://.
  trustedProxies = k8sLib.nodePodNetworkAddresses ++ [
    "127.0.0.1/32"
    "::1/128"
  ];
in
{
  imports = [
    (catenix.importChart {
      inherit pkgs kubeVersion;
      chart = charts.authentik;
      release = {
        name = "authentik";
        inherit namespace;
      };
      patch = k8sLib.fixedServiceIP {
        service = "authentik-server";
        ip = cluster.authentik.serviceIP;
      };
      values = {
        global.env = lib.mapAttrsToList (name: value: { inherit name value; }) {
          AUTHENTIK_POSTGRESQL__HOST = db.name;
          AUTHENTIK_POSTGRESQL__NAME = db.database;
          AUTHENTIK_POSTGRESQL__USER = db.user;
          AUTHENTIK_LOG_LEVEL = "info";
          AUTHENTIK_ERROR_REPORTING__ENABLED = "false";
          AUTHENTIK_LISTEN__TRUSTED_PROXY_CIDRS = lib.concatStringsSep "," trustedProxies;
        };
        # Only secrets live there; everything else is global.env above.
        authentik.existingSecret.secretName = secretName;
        blueprints.configMaps = [ blueprintsConfigMap ];
        postgresql.enabled = false;
        # Required anti-affinity on kubernetes.io/hostname: one per node.
        global.affinity.podAntiAffinity = "hard";
        server = common;
        # OIDC client secrets the blueprints read with !Env (sops Secrets in
        # this namespace, shared with the client's own namespace).
        worker = common // {
          env = [
            {
              name = "TRANQUIL_PDS_CLIENT_SECRET";
              valueFrom.secretKeyRef = {
                name = "tranquil-pds-oidc";
                key = "CLIENT_SECRET";
              };
            }
          ];
        };
      };
    })
  ];
}
