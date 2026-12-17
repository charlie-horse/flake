# niks3: the Nix cache's upload API. A pusher asks niks3 which paths are
# missing, uploads them straight to Garage with presigned URLs, and niks3
# signs and writes the narinfos. Reads never touch niks3: they go to
# Garage's website endpoint. niks3 tracks every upload in PostgreSQL;
# the CronJob niks3-gc deletes what is older than `gcOlderThan`.
#
#   https://<binaryCache.host>/api/ -> the edge -> Service niks3 at the
#     fixed ClusterIP cluster.nixCache.serviceIP -> pod :5751
#   https://<binaryCache.host>/<bucket>/ -> the edge -> Service garage/garage
#
# Secret nix-cache/niks3: api-token (pushers and GC), db-uri, s3-access-key
# and s3-secret-key (Garage key `niks3`), signing-key; it also holds the
# readers' netrc lines (<user>-netrc), which niks3 does not read.
{
  cluster,
  ...
}:
let
  s = import ./settings.nix;
  inherit (s) namespace secretName;
  inherit (s.niks3)
    name
    image
    port
    labels
    ;
  garage = import ../garage/settings.nix;
  spec = cluster.nixCache;
  url = "https://${cluster.binaryCache.host}";

  gcOlderThan = "336h";

  # Every Secret file the server reads, under /secrets.
  secretFiles = [
    "api-token"
    "db-uri"
    "s3-access-key"
    "s3-secret-key"
    "signing-key"
  ];
  secretVolume = files: {
    name = "secrets";
    secret = {
      inherit secretName;
      items = map (key: {
        inherit key;
        path = key;
      }) files;
      defaultMode = 288; # 0440, group 65534 (fsGroup)
    };
  };
  secretMount = {
    name = "secrets";
    mountPath = "/secrets";
    readOnly = true;
  };

  podSecurity = {
    runAsNonRoot = true;
    runAsUser = 65534;
    runAsGroup = 65534;
    fsGroup = 65534;
    seccompProfile.type = "RuntimeDefault";
  };
  containerSecurity = {
    allowPrivilegeEscalation = false;
    readOnlyRootFilesystem = true;
    capabilities.drop = [ "ALL" ];
  };

  probe = path: {
    httpGet = {
      inherit path;
      port = "http";
    };
  };
in
{
  resources.apps.v1.Deployment.${name} = {
    metadata = { inherit namespace labels; };
    spec = {
      replicas = 1;
      selector.matchLabels = labels;
      template = {
        metadata.labels = labels;
        spec = {
          nodeSelector."kubernetes.io/hostname" = s.node;
          automountServiceAccountToken = false;
          securityContext = podSecurity;
          containers = [
            {
              name = "niks3";
              inherit image;
              args = [
                "--http-addr=:${toString port}"
                "--db-file=/secrets/db-uri"
                "--s3-endpoint=${garage.hostPort cluster.clusterDomain}"
                "--s3-use-ssl=false"
                "--s3-bucket=${spec.bucket}"
                "--s3-region=${garage.region}"
                "--s3-bucket-lookup=path"
                "--s3-public-url=${url}"
                "--s3-access-key-path=/secrets/s3-access-key"
                "--s3-secret-key-path=/secrets/s3-secret-key"
                "--api-token-path=/secrets/api-token"
                "--sign-key-path=/secrets/signing-key"
                "--cache-url=${url}"
                "--max-nar-size=2G"
              ];
              ports = [
                {
                  name = "http";
                  containerPort = port;
                }
              ];
              # The listener opens only after the database migrations.
              startupProbe = probe "/healthz" // {
                periodSeconds = 5;
                failureThreshold = 60;
              };
              livenessProbe = probe "/healthz" // {
                periodSeconds = 30;
              };
              readinessProbe = probe "/readyz" // {
                periodSeconds = 10;
                timeoutSeconds = 3;
              };
              securityContext = containerSecurity;
              resources = {
                requests = {
                  cpu = "50m";
                  memory = "64Mi";
                };
                limits.memory = "512Mi";
              };
              volumeMounts = [ secretMount ];
            }
          ];
          volumes = [ (secretVolume secretFiles) ];
        };
      };
    };
  };

  resources.core.v1.Service.${name} = {
    metadata = { inherit namespace labels; };
    spec = {
      clusterIP = spec.serviceIP;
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

  # GC: deletes closures older than gcOlderThan and failed uploads.
  resources.batch.v1.CronJob."${name}-gc" = {
    metadata = { inherit namespace labels; };
    spec = {
      schedule = "0 3 * * *";
      startingDeadlineSeconds = 3600;
      concurrencyPolicy = "Forbid";
      jobTemplate.spec = {
        backoffLimit = 1;
        template = {
          # Not the Service's selector.
          metadata.labels."app.kubernetes.io/name" = "${name}-gc";
          spec = {
            restartPolicy = "Never";
            nodeSelector."kubernetes.io/hostname" = s.node;
            automountServiceAccountToken = false;
            securityContext = podSecurity;
            containers = [
              {
                name = "gc";
                inherit image;
                command = [ "/bin/niks3" ];
                args = [
                  "gc"
                  "--server-url=http://${name}.${namespace}.svc.${cluster.clusterDomain}"
                  "--auth-token-path=/secrets/api-token"
                  "--older-than=${gcOlderThan}"
                  "--failed-uploads-older-than=6h"
                ];
                securityContext = containerSecurity;
                resources = {
                  requests = {
                    cpu = "10m";
                    memory = "32Mi";
                  };
                  limits.memory = "128Mi";
                };
                volumeMounts = [ secretMount ];
              }
            ];
            volumes = [ (secretVolume [ "api-token" ]) ];
          };
        };
      };
    };
  };
}
