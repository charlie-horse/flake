# Tangled spindle (CI runner of the knot), namespace `tangled-spindle`.
# Workflows run in QEMU microVMs, so the pod is privileged and runs only on
# nodes with `kvm = true` (cluster/definition.nix), preferring nodes
# without a GPU; it tolerates the GPU taint so it can fail over there.
#
#   https://<cluster.tangledSpindle.host> -> cloudflared + nginx
#     (apps/cloudflared) -> Service tangled-spindle at the fixed ClusterIP
#     cluster.tangledSpindle.serviceIP :80 -> pod :6555
#
# State: the SQLite database (secrets, allow-list, quotas, runs) lives in
# an emptyDir and is restored from / streamed to the Garage bucket
# `tangled-spindle` by Litestream (pkgs/atproto-images/tangled-spindle.nix),
# so the pod can start on any such node. Clones, logs and VM overlays stay
# in a per-node hostPath. Secret tangled-spindle/tangled-spindle-secrets
# (sops). Replicas 0 while digest is null.
# Operation: docs/k8s/apps.md#tangled-spindle
{
  lib,
  cluster,
  k8sLib,
  ...
}:
let
  namespace = "tangled-spindle";
  name = "tangled-spindle";
  labels."app.kubernetes.io/name" = name;
  secretName = "tangled-spindle-secrets";
  garage = (import ../atproto/atcr/settings.nix).garage;

  # From .github/workflows/atproto-images.yml on main.
  digest = "sha256:1c465d002c0446fd60d70bec6a1ac1a642f2eb60c1846f070e6065d6defe6fce";
  imageRepo = "ghcr.io/charlie-horse/flake/tangled-spindle";
  image = if digest == null then "${imageRepo}:main" else "${imageRepo}@${digest}";

  # Served publicly by describeSpindle.
  contactEmail = "charliesyvertsen06@icloud.com";

  kvmNodes = lib.attrNames (lib.filterAttrs (_: n: n.kvm or false) cluster.nodes);

  stateDir = "/var/lib/spindle";
  dbDir = "/var/lib/spindle-db";
  port = 6555;

  env = {
    SPINDLE_SERVER_HOSTNAME = cluster.tangledSpindle.host;
    SPINDLE_SERVER_LISTEN_ADDR = "0.0.0.0:${toString port}";
    SPINDLE_SERVER_OWNER = cluster.tranquilPds.adminDid;
    # Only the owner and the allow-list (`spindle allowlist add`) get CI.
    SPINDLE_SERVER_ADMISSION = "closed";
    SPINDLE_SERVER_MAX_JOB_COUNT = "2";
    SPINDLE_SERVER_KEY_PATH = "/run/secrets/spindle-key";
    SPINDLE_SERVER_DB_PATH = "${dbDir}/spindle.db";
    SPINDLE_SERVER_REPO_DIR = "${stateDir}/repos";
    SPINDLE_SERVER_HYDRANT_DIR = "${stateDir}/hydrant";
    SPINDLE_SERVER_LOG_DIR = "${stateDir}/logs";
    SPINDLE_CONTACT_EMAIL = contactEmail;
    SPINDLE_MICROVM_PIPELINES_OVERLAY_DIR = "${stateDir}/overlays";
    SPINDLE_MICROVM_PIPELINES_WORKFLOW_TIMEOUT = "30m";
    # All microVMs together; the pod's memory limit adds headroom.
    SPINDLE_MICROVM_PIPELINES_MAX_TOTAL_MEMORY_MIB = "8192";
    SPINDLE_MICROVM_PIPELINES_MAX_TOTAL_VCPUS = "8";
    SPINDLE_MICROVM_PIPELINES_MAX_TOTAL_DISK_MIB = "65536";
    LITESTREAM_BUCKET = "tangled-spindle";
    LITESTREAM_ENDPOINT = "http://${garage.name}.atproto.svc.${cluster.clusterDomain}:${toString garage.s3Port}";
    LITESTREAM_REGION = garage.region;
  };

  healthProbe = {
    path = "/_health";
    port = "http";
  };
in
{
  validation.strict = true;

  resources.core.v1.Namespace.${namespace}.metadata.labels = {
    # QEMU needs /dev/kvm, /dev/vhost-vsock, /dev/net/tun and namespaces.
    "pod-security.kubernetes.io/enforce" = "privileged";
  };

  resources.apps.v1.Deployment.${name} = {
    metadata = { inherit namespace labels; };
    spec = {
      replicas = if digest == null then 0 else 1;
      selector.matchLabels = labels;
      # One spindle per database (it holds a lock on it).
      strategy.type = "Recreate";
      template = {
        metadata.labels = labels;
        spec = {
          affinity.nodeAffinity = {
            requiredDuringSchedulingIgnoredDuringExecution.nodeSelectorTerms = [
              {
                matchExpressions = [
                  {
                    key = "kubernetes.io/hostname";
                    operator = "In";
                    values = kvmNodes;
                  }
                ];
              }
            ];
            # The GPU node's RAM belongs to vLLM.
            preferredDuringSchedulingIgnoredDuringExecution = [
              {
                weight = 100;
                preference.matchExpressions = [
                  {
                    key = "nvidia.com/gpu.present";
                    operator = "DoesNotExist";
                  }
                ];
              }
            ];
          };
          tolerations = k8sLib.nodeTolerations;
          # Running workflows get up to 8 min to stop on SIGTERM.
          terminationGracePeriodSeconds = 600;
          containers = [
            {
              name = "spindle";
              inherit image;
              env =
                lib.mapAttrsToList (n: v: {
                  name = n;
                  value = v;
                }) env
                ++
                  map
                    (key: {
                      name = key;
                      valueFrom.secretKeyRef = {
                        name = secretName;
                        inherit key;
                      };
                    })
                    [
                      "LITESTREAM_ACCESS_KEY_ID"
                      "LITESTREAM_SECRET_ACCESS_KEY"
                    ];
              ports = [
                {
                  name = "http";
                  containerPort = port;
                }
              ];
              # Restore waits for Garage before the spindle starts.
              startupProbe = {
                httpGet = healthProbe;
                periodSeconds = 10;
                failureThreshold = 90;
              };
              readinessProbe = {
                httpGet = healthProbe;
                periodSeconds = 10;
              };
              livenessProbe = {
                httpGet = healthProbe;
                periodSeconds = 30;
                failureThreshold = 5;
              };
              securityContext = {
                privileged = true;
                runAsUser = 0;
              };
              resources = {
                requests = {
                  cpu = "500m";
                  memory = "1Gi";
                };
                limits.memory = "10Gi";
              };
              volumeMounts = [
                {
                  name = "state";
                  mountPath = stateDir;
                }
                {
                  name = "db";
                  mountPath = dbDir;
                }
                {
                  name = "key";
                  mountPath = "/run/secrets";
                  readOnly = true;
                }
              ];
            }
          ];
          volumes = [
            {
              name = "state";
              hostPath = {
                path = "/var/lib/tangled-spindle";
                type = "DirectoryOrCreate";
              };
            }
            {
              name = "db";
              emptyDir = { };
            }
            {
              name = "key";
              secret = {
                inherit secretName;
                items = [
                  {
                    key = "spindle-key";
                    path = "spindle-key";
                  }
                ];
                defaultMode = 256; # 0400
              };
            }
          ];
        };
      };
    };
  };

  resources.core.v1.Service.${name} = {
    metadata = { inherit namespace labels; };
    spec = {
      clusterIP = cluster.tangledSpindle.serviceIP;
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
