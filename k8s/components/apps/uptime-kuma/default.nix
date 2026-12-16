# Uptime Kuma (uptime monitor and status pages), namespace `uptime-kuma`.
#
#   https://<cluster.uptimeKuma.host> -> cloudflared + nginx (apps/cloudflared,
#     authentik forward auth) -> Service uptime-kuma at the fixed ClusterIP
#     cluster.uptimeKuma.serviceIP -> pod :3001
#
# One pod: Uptime Kuma (SQLite) plus setup.js in the same container (admin
# user, own login off), and AutoKuma, a sidecar that keeps Uptime Kuma's
# monitors equal to monitors.nix (creates, changes and deletes them). Data
# in a node-local volume. Secret uptime-kuma/uptime-kuma-admin (sops:
# USERNAME, PASSWORD), read at start. Docs: docs/k8s/apps.md#uptime-kuma
{
  lib,
  cluster,
  k8sLib,
  ...
}:
let
  namespace = "uptime-kuma";
  name = "uptime-kuma";
  labels."app.kubernetes.io/name" = name;
  secretName = "uptime-kuma-admin";
  monitorsConfigMap = "uptime-kuma-monitors";
  image = "docker.io/louislam/uptime-kuma:2.5.13-slim-rootless@sha256:fcd08ebd043fbd3ab05a5d58d908d64fe72d05afab67aa0616aa7e623c4bd227";
  autokumaImage = "ghcr.io/bigboot/autokuma:2.0.0@sha256:8acbd3ad3ec8cb6c066aa0ee541154921283ec78159015937128541921c47974";
  # The image's user (`node`).
  uid = 1000;
  port = 3001;

  monitors = import ./monitors.nix { inherit lib cluster; };

  secretEnv =
    prefix:
    map
      (key: {
        name = "${prefix}${key}";
        valueFrom.secretKeyRef = {
          name = secretName;
          inherit key;
        };
      })
      [
        "USERNAME"
        "PASSWORD"
      ];

  toEnv = lib.mapAttrsToList (
    n: v: {
      name = n;
      value = v;
    }
  );

  security = {
    runAsNonRoot = true;
    runAsUser = uid;
    runAsGroup = uid;
    allowPrivilegeEscalation = false;
    capabilities.drop = [ "ALL" ];
  };

  httpProbe = {
    httpGet = {
      path = "/";
      port = "http";
    };
  };
in
{
  imports = [
    (k8sLib.localVolume {
      inherit namespace name;
      node = "r440";
      path = "/var/lib/uptime-kuma";
      size = "5Gi";
    })
  ];

  validation.strict = true;

  # baseline: the init container runs as root to chown the hostPath volume.
  resources.core.v1.Namespace.${namespace}.metadata.labels = {
    "pod-security.kubernetes.io/enforce" = "baseline";
    "pod-security.kubernetes.io/warn" = "restricted";
  };

  resources.core.v1.ConfigMap = {
    ${name} = {
      metadata = { inherit namespace labels; };
      data."setup.js" = builtins.readFile ./setup.js;
    };
    ${monitorsConfigMap} = {
      metadata = { inherit namespace labels; };
      data = lib.mapAttrs' (id: m: lib.nameValuePair "${id}.json" (builtins.toJSON m)) monitors;
    };
  };

  resources.apps.v1.Deployment.${name} = {
    metadata = { inherit namespace labels; };
    spec = {
      replicas = 1;
      selector.matchLabels = labels;
      strategy.type = "Recreate";
      template = {
        metadata = {
          inherit labels;
          annotations."cluster/config-hash" = builtins.hashString "sha256" (builtins.readFile ./setup.js);
        };
        spec = {
          securityContext.seccompProfile.type = "RuntimeDefault";
          initContainers = [
            {
              name = "chown-data";
              inherit image;
              command = [
                "sh"
                "-c"
                "mkdir -p /data/kuma /data/autokuma && chown -R ${toString uid}:${toString uid} /data"
              ];
              securityContext = {
                runAsUser = 0;
                runAsNonRoot = false;
                allowPrivilegeEscalation = false;
                capabilities = {
                  drop = [ "ALL" ];
                  add = [ "CHOWN" ];
                };
              };
              volumeMounts = [
                {
                  name = "data";
                  mountPath = "/data";
                }
              ];
            }
          ];
          containers = [
            {
              inherit name image;
              # The server, plus setup.js in the background.
              command = [
                "/usr/bin/dumb-init"
                "--"
                "sh"
                "-c"
                "node /setup/setup.js & exec node server/server.js"
              ];
              env =
                toEnv {
                  # SQLite in /app/data; skips the database setup page.
                  UPTIME_KUMA_DB_TYPE = "sqlite";
                  UPTIME_KUMA_PORT = toString port;
                }
                ++ secretEnv "KUMA_";
              ports = [
                {
                  name = "http";
                  containerPort = port;
                }
              ];
              startupProbe = httpProbe // {
                periodSeconds = 10;
                failureThreshold = 60;
              };
              readinessProbe = httpProbe // {
                periodSeconds = 10;
              };
              livenessProbe = httpProbe // {
                periodSeconds = 30;
                failureThreshold = 5;
              };
              securityContext = security;
              resources = {
                requests = {
                  cpu = "100m";
                  memory = "256Mi";
                };
                limits.memory = "1Gi";
              };
              volumeMounts = [
                {
                  name = "data";
                  mountPath = "/app/data";
                  subPath = "kuma";
                }
                {
                  name = "setup";
                  mountPath = "/setup";
                  readOnly = true;
                }
              ];
            }
            {
              name = "autokuma";
              image = autokumaImage;
              env =
                toEnv {
                  AUTOKUMA__KUMA__URL = "http://127.0.0.1:${toString port}";
                  AUTOKUMA__DATA_PATH = "/data";
                  AUTOKUMA__STATIC_MONITORS = "/monitors";
                  # ConfigMap files are symlinks.
                  AUTOKUMA__FILES__FOLLOW_SYMLINKS = "true";
                  AUTOKUMA__DOCKER__ENABLED = "false";
                  AUTOKUMA__ON_DELETE = "delete";
                }
                ++ secretEnv "AUTOKUMA__KUMA__";
              securityContext = security;
              resources = {
                requests = {
                  cpu = "10m";
                  memory = "32Mi";
                };
                limits.memory = "256Mi";
              };
              volumeMounts = [
                {
                  name = "data";
                  mountPath = "/data";
                  subPath = "autokuma";
                }
                {
                  name = "monitors";
                  mountPath = "/monitors";
                  readOnly = true;
                }
              ];
            }
          ];
          volumes = [
            {
              name = "data";
              persistentVolumeClaim.claimName = name;
            }
            {
              name = "setup";
              configMap.name = name;
            }
            {
              name = "monitors";
              configMap.name = monitorsConfigMap;
            }
          ];
        };
      };
    };
  };

  resources.core.v1.Service.${name} = {
    metadata = { inherit namespace labels; };
    spec = {
      clusterIP = cluster.uptimeKuma.serviceIP;
      selector = labels;
      ports = [
        {
          name = "http";
          port = 80;
          targetPort = "http";
        }
      ];
    };
  };
}
