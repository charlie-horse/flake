# Tangled spindle (CI runner of the knot), namespace `tangled-spindle`:
# one image in two roles (SPINDLE_ROLE).
#
#   https://<cluster.tangledSpindle.host> -> the edge (apps/edge) ->
#     Service tangled-spindle (cluster.tangledSpindle.serviceIP :80) ->
#     Deployment tangled-spindle-mill :6555
#   tangled-spindle-executor-<node> --wss--> https://<host>/mill (the edge)
#
# Mill: unprivileged, any amd64 workload node; DID key, database (Litestream
# to Garage), job placement. Executors: one privileged Deployment per node in
# `executors`; QEMU microVMs, state in a hostPath. Logs: the shared Garage
# bucket. A role starts once the digest is pinned and its sops Secret exists.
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
  millLabels = {
    "app.kubernetes.io/name" = name;
    "app.kubernetes.io/component" = "mill";
  };
  millSecret = "tangled-spindle-secrets";
  executorSecret = "tangled-spindle-executors";
  garage = (import ../atproto/atcr/settings.nix).garage;
  garageHost = "${garage.name}.atproto.svc.${cluster.clusterDomain}";

  # From .github/workflows/atproto-images.yml on main.
  digest = "sha256:2387068db02af35e1345165c02a706aed49d847b7dfac2d5f9553b5607e2eb93";
  imageRepo = "ghcr.io/charlie-horse/flake/tangled-spindle";
  image = if digest == null then "${imageRepo}:main" else "${imageRepo}@${digest}";

  secretExists = n: builtins.pathExists (../../../secrets + "/${namespace}/${n}.sops.yaml");
  replicasFor = secret: if digest != null && secretExists secret then 1 else 0;

  # Executor nodes and the jobs each runs at once. Every node here needs
  # `kvm = true` (cluster/definition.nix) and a token in the Secret.
  executors = {
    r440.seats = 2;
    c4130.seats = 1;
  };
  executorLabel = "kvm";

  port = 6555;
  # Executors refuse plain ws:// to anything but loopback, so they reach the
  # mill through the edge's TLS.
  millUrl = "wss://${cluster.tangledSpindle.host}/mill";

  # Both roles.
  commonEnv = {
    SPINDLE_SERVER_HOSTNAME = cluster.tangledSpindle.host;
    SPINDLE_SERVER_LISTEN_ADDR = "0.0.0.0:${toString port}";
    SPINDLE_ARTIFACT_STORES_S3_BUCKET = "tangled-spindle-artifacts";
    SPINDLE_ARTIFACT_STORES_S3_REGION = garage.region;
    SPINDLE_MILL_ARTIFACT_STORE = "s3";
    # The entrypoint turns these into AWS_ENDPOINT_URL_S3.
    SPINDLE_S3_HOST = garageHost;
    SPINDLE_S3_PORT = toString garage.s3Port;
  };

  millDir = "/var/lib/spindle";
  millEnv = commonEnv // {
    SPINDLE_ROLE = "mill";
    SPINDLE_SERVER_OWNER = cluster.tranquilPds.adminDid;
    # Only the owner and the allow-list (`spindle allowlist add`) get CI.
    SPINDLE_SERVER_ADMISSION = "closed";
    SPINDLE_CONTACT_EMAIL = cluster.tangledContactEmail;
    SPINDLE_SERVER_KEY_PATH = "/run/secrets/spindle-key";
    SPINDLE_SERVER_DB_PATH = "${millDir}/spindle.db";
    SPINDLE_SERVER_REPO_DIR = "${millDir}/repos";
    SPINDLE_SERVER_HYDRANT_DIR = "${millDir}/hydrant";
    SPINDLE_SERVER_LOG_DIR = "${millDir}/logs";
    LITESTREAM_BUCKET = "tangled-spindle";
    LITESTREAM_ENDPOINT = "http://${garageHost}:${toString garage.s3Port}";
    LITESTREAM_REGION = garage.region;
  };

  executorDir = "/var/lib/spindle";
  executorEnv =
    node: seats:
    commonEnv
    // {
      SPINDLE_ROLE = "executor";
      SPINDLE_MILL_URL = millUrl;
      SPINDLE_MILL_SEATS = toString seats;
      SPINDLE_MILL_LABELS = executorLabel;
      SPINDLE_SERVER_DB_PATH = "${executorDir}/executor.db";
      SPINDLE_SERVER_REPO_DIR = "${executorDir}/repos";
      SPINDLE_SERVER_LOG_DIR = "${executorDir}/logs";
      SPINDLE_MICROVM_PIPELINES_OVERLAY_DIR = "${executorDir}/overlays";
      SPINDLE_MICROVM_PIPELINES_WORKFLOW_TIMEOUT = "30m";
      # 4 GiB, 4 vCPUs and 32 GiB of disk per seat, all VMs of the node
      # together; the pod's memory limit adds headroom.
      SPINDLE_MICROVM_PIPELINES_MAX_TOTAL_MEMORY_MIB = toString (seats * 4096);
      SPINDLE_MICROVM_PIPELINES_MAX_TOTAL_VCPUS = toString (seats * 4);
      SPINDLE_MICROVM_PIPELINES_MAX_TOTAL_DISK_MIB = toString (seats * 32768);
    };

  envList = lib.mapAttrsToList (
    n: v: {
      name = n;
      value = v;
    }
  );
  secretEnv =
    secretName:
    lib.mapAttrsToList (
      env: key: {
        name = env;
        valueFrom.secretKeyRef = {
          inherit key;
          name = secretName;
        };
      }
    );

  healthProbe = {
    path = "/_health";
    port = "http";
  };
  probes = {
    readinessProbe = {
      httpGet = healthProbe;
      periodSeconds = 10;
    };
    livenessProbe = {
      httpGet = healthProbe;
      periodSeconds = 30;
      failureThreshold = 5;
    };
  };

  millName = "${name}-mill";
  mill = {
    metadata = {
      inherit namespace;
      labels = millLabels;
    };
    spec = {
      replicas = replicasFor millSecret;
      selector.matchLabels = millLabels;
      # One mill per database (it holds a lock on it).
      strategy.type = "Recreate";
      template = {
        metadata.labels = millLabels;
        spec = {
          nodeSelector."kubernetes.io/arch" = "amd64";
          # The GPU node's RAM belongs to vLLM.
          affinity.nodeAffinity.preferredDuringSchedulingIgnoredDuringExecution = [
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
          tolerations = k8sLib.nodeTolerations;
          securityContext = {
            seccompProfile.type = "RuntimeDefault";
            runAsNonRoot = true;
            runAsUser = 65534;
            runAsGroup = 65534;
            fsGroup = 65534;
          };
          containers = [
            (
              {
                name = "mill";
                inherit image;
                env =
                  envList millEnv
                  ++ secretEnv millSecret {
                    LITESTREAM_ACCESS_KEY_ID = "S3_ACCESS_KEY_ID";
                    LITESTREAM_SECRET_ACCESS_KEY = "S3_SECRET_ACCESS_KEY";
                    AWS_ACCESS_KEY_ID = "S3_ACCESS_KEY_ID";
                    AWS_SECRET_ACCESS_KEY = "S3_SECRET_ACCESS_KEY";
                  };
                ports = [
                  {
                    name = "http";
                    containerPort = port;
                  }
                ];
                # Restore waits for Garage before the mill starts.
                startupProbe = {
                  httpGet = healthProbe;
                  periodSeconds = 10;
                  failureThreshold = 90;
                };
                securityContext = {
                  allowPrivilegeEscalation = false;
                  capabilities.drop = [ "ALL" ];
                };
                resources = {
                  requests = {
                    cpu = "200m";
                    memory = "256Mi";
                  };
                  limits.memory = "2Gi";
                };
                volumeMounts = [
                  {
                    name = "state";
                    mountPath = millDir;
                  }
                  {
                    name = "key";
                    mountPath = "/run/secrets";
                    readOnly = true;
                  }
                ];
              }
              // probes
            )
          ];
          volumes = [
            {
              name = "state";
              emptyDir = { };
            }
            {
              name = "key";
              secret = {
                secretName = millSecret;
                items = [
                  {
                    key = "spindle-key";
                    path = "spindle-key";
                  }
                ];
                defaultMode = 288; # 0440, group fsGroup
              };
            }
          ];
        };
      };
    };
  };

  executor =
    node:
    { seats }:
    let
      labels = {
        "app.kubernetes.io/name" = name;
        "app.kubernetes.io/component" = "executor";
        "app.kubernetes.io/instance" = node;
      };
    in
    {
      metadata = { inherit namespace labels; };
      spec = {
        replicas = replicasFor executorSecret;
        selector.matchLabels = labels;
        # One executor per outbox and hostPath.
        strategy.type = "Recreate";
        template = {
          metadata.labels = labels;
          spec = {
            nodeSelector."kubernetes.io/hostname" = node;
            tolerations = k8sLib.nodeTolerations;
            # Running workflows get up to 8 min to stop on SIGTERM.
            terminationGracePeriodSeconds = 600;
            containers = [
              (
                {
                  name = "executor";
                  inherit image;
                  env =
                    envList (executorEnv node seats)
                    ++ secretEnv executorSecret {
                      SPINDLE_MILL_SHARED_SECRET = "token-${node}";
                      AWS_ACCESS_KEY_ID = "S3_ACCESS_KEY_ID";
                      AWS_SECRET_ACCESS_KEY = "S3_SECRET_ACCESS_KEY";
                    };
                  ports = [
                    {
                      name = "http";
                      containerPort = port;
                    }
                  ];
                  # QEMU needs /dev/kvm, /dev/vhost-vsock, /dev/net/tun and
                  # namespaces.
                  securityContext = {
                    privileged = true;
                    runAsUser = 0;
                  };
                  resources = {
                    requests = {
                      cpu = "500m";
                      memory = "1Gi";
                    };
                    limits.memory = "${toString (seats * 4 + 2)}Gi";
                  };
                  volumeMounts = [
                    {
                      name = "state";
                      mountPath = executorDir;
                    }
                  ];
                }
                // probes
              )
            ];
            volumes = [
              {
                name = "state";
                hostPath = {
                  path = "/var/lib/tangled-spindle";
                  type = "DirectoryOrCreate";
                };
              }
            ];
          };
        };
      };
    };

  notKvm = lib.filter (n: !(cluster.nodes.${n}.kvm or false)) (lib.attrNames executors);
in
assert lib.assertMsg (
  notKvm == [ ]
) "tangled-spindle: executor nodes without kvm = true: ${toString notKvm}";
{
  validation.strict = true;

  resources.core.v1.Namespace.${namespace}.metadata.labels = {
    # The executors are privileged.
    "pod-security.kubernetes.io/enforce" = "privileged";
  };

  resources.apps.v1.Deployment = {
    ${millName} = mill;
  }
  // lib.mapAttrs' (
    node: e: lib.nameValuePair "${name}-executor-${node}" (executor node e)
  ) executors;

  resources.core.v1.Service.${name} = {
    metadata = {
      inherit namespace;
      labels = millLabels;
    };
    spec = {
      clusterIP = cluster.tangledSpindle.serviceIP;
      selector = millLabels;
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
