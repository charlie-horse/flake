# Open Terminal (a shell and file API for the LLM), namespace
# `open-terminal`. Only Open WebUI talks to it, as an admin-level
# integration: open-webui -> Service open-terminal:8000 -> pod :8000.
#
# Image: pkgs/open-terminal-image.nix (non-root, Nix, ssh). A Tailscale
# sidecar (userspace, non-root) joins the tailnet as `tag:open-terminal`;
# ssh goes through it. Namespace enforces `restricted`; no ServiceAccount
# token, no host access; amd64 nodes only, and the edge and GPU taints
# keep it off those nodes.
# /home/user and /nix are wiped when the pod restarts.
# NetworkPolicy: ingress from Open WebUI only; egress to DNS and the
# public internet (tailnet traffic rides the sidecar's tunnel). flannel
# does not enforce NetworkPolicy: it applies only where an enforcer runs.
#
# Secret open-terminal/open-terminal-secrets (sops: OPEN_TERMINAL_API_KEY,
# TS_AUTHKEY), read at start. Setup: docs/k8s/apps/open-terminal.md
{ lib, cluster, ... }:
let
  namespace = "open-terminal";
  name = "open-terminal";
  labels."app.kubernetes.io/name" = "open-terminal";
  secretName = "open-terminal-secrets";
  port = 8000;

  # pkgs/open-terminal-image.nix, pushed by .github/workflows/atproto-images.yml.
  # null: the `main` tag; pin the pushed digest here.
  image = {
    repo = "ghcr.io/charlie-horse/flake/open-terminal";
    digest = "sha256:1c8956877472c7fe92829a71cd8fed9bf19d04c93b7064740d895bec9b1cac79";
  };
  imageRef = if image.digest == null then "${image.repo}:main" else "${image.repo}@${image.digest}";

  tailscaleImage = "ghcr.io/tailscale/tailscale:v1.106.6@sha256:b6f00ab1c0a8423591e587847c58ac21f64c043fc644a161a7f85791dbd94f45";
  tailscaleTag = "tag:open-terminal";
  tailscaleRun = "/run/tailscale";

  # Pods allowed to call it: Open WebUI (components/apps/open-webui.nix).
  clientNamespace = "open-webui";
  clientLabels."app.kubernetes.io/name" = "open-webui";

  # Egress never reaches these: private, tailnet (CGNAT), link-local, and
  # the cluster's pod and service ranges.
  blockedCidrs = lib.unique [
    "10.0.0.0/8"
    "172.16.0.0/12"
    "192.168.0.0/16"
    "100.64.0.0/10"
    "169.254.0.0/16"
    cluster.podCidr
    cluster.serviceCidr
  ];

  env = {
    OPEN_TERMINAL_ENABLE_BROWSER = "false";
    OPEN_TERMINAL_ENABLE_DESKTOP = "false";
    OPEN_TERMINAL_ENABLE_AGENTS = "false";
  };

  secretEnv = key: optional: {
    name = key;
    valueFrom.secretKeyRef = {
      name = secretName;
      inherit key optional;
    };
  };

  hardened = {
    allowPrivilegeEscalation = false;
    capabilities.drop = [ "ALL" ];
  };

  probe = {
    httpGet = {
      path = "/health";
      port = "http";
    };
    periodSeconds = 10;
  };
in
{
  validation.strict = true;

  resources.core.v1.Namespace.${namespace}.metadata.labels = {
    "pod-security.kubernetes.io/enforce" = "restricted";
    "pod-security.kubernetes.io/warn" = "restricted";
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
          # The image is amd64 only (pkgs/open-terminal-image.nix).
          nodeSelector."kubernetes.io/arch" = "amd64";
          automountServiceAccountToken = false;
          enableServiceLinks = false;
          securityContext = {
            runAsNonRoot = true;
            runAsUser = 1001;
            runAsGroup = 0;
            fsGroup = 0;
            seccompProfile.type = "RuntimeDefault";
          };
          # Native sidecar: starts first, runs as long as the pod. Without
          # TS_AUTHKEY in the Secret it waits, logged out.
          initContainers = [
            {
              name = "tailscale";
              image = tailscaleImage;
              restartPolicy = "Always";
              env =
                lib.mapAttrsToList
                  (n: v: {
                    name = n;
                    value = v;
                  })
                  {
                    TS_USERSPACE = "true";
                    # A subdirectory: tailscaled chmods its state dir, which it must own.
                    TS_STATE_DIR = "/var/lib/tailscale/state";
                    TS_SOCKET = "${tailscaleRun}/tailscaled.sock";
                    TS_KUBE_SECRET = "";
                    TS_ACCEPT_DNS = "false";
                    TS_HOSTNAME = "open-terminal";
                    TS_EXTRA_ARGS = "--advertise-tags=${tailscaleTag}";
                  }
                ++ [ (secretEnv "TS_AUTHKEY" true) ];
              securityContext = hardened // {
                readOnlyRootFilesystem = true;
              };
              resources = {
                requests = {
                  cpu = "20m";
                  memory = "64Mi";
                };
                limits.memory = "256Mi";
              };
              volumeMounts = [
                {
                  name = "tailscale-run";
                  mountPath = tailscaleRun;
                }
                {
                  name = "tailscale-state";
                  mountPath = "/var/lib/tailscale";
                }
                {
                  name = "tmp";
                  mountPath = "/tmp";
                  subPath = "tailscale";
                }
              ];
            }
          ];
          containers = [
            {
              inherit name;
              image = imageRef;
              env =
                lib.mapAttrsToList (n: v: {
                  name = n;
                  value = v;
                }) env
                ++ [ (secretEnv "OPEN_TERMINAL_API_KEY" false) ];
              ports = [
                {
                  name = "http";
                  containerPort = port;
                }
              ];
              startupProbe = probe // {
                failureThreshold = 30;
              };
              readinessProbe = probe;
              livenessProbe = probe // {
                periodSeconds = 30;
                failureThreshold = 5;
              };
              # Writable root: Nix adds to /nix/store.
              securityContext = hardened;
              resources = {
                requests = {
                  cpu = "100m";
                  memory = "256Mi";
                };
                limits = {
                  cpu = "4";
                  memory = "4Gi";
                  "ephemeral-storage" = "40Gi";
                };
              };
              volumeMounts = [
                {
                  name = "home";
                  mountPath = "/home/user";
                }
                {
                  name = "tmp";
                  mountPath = "/tmp";
                  subPath = "terminal";
                }
                {
                  name = "tailscale-run";
                  mountPath = tailscaleRun;
                }
              ];
            }
          ];
          volumes = [
            {
              name = "home";
              emptyDir.sizeLimit = "10Gi";
            }
            {
              name = "tmp";
              emptyDir.sizeLimit = "4Gi";
            }
            {
              name = "tailscale-run";
              emptyDir.medium = "Memory";
            }
            {
              name = "tailscale-state";
              emptyDir = { };
            }
          ];
        };
      };
    };
  };

  resources.core.v1.Service.${name} = {
    metadata = { inherit namespace labels; };
    spec = {
      selector = labels;
      ports = [
        {
          name = "http";
          inherit port;
          targetPort = "http";
        }
      ];
    };
  };

  resources."networking.k8s.io".v1.NetworkPolicy.${name} = {
    metadata = { inherit namespace labels; };
    spec = {
      podSelector.matchLabels = labels;
      policyTypes = [
        "Ingress"
        "Egress"
      ];
      ingress = [
        {
          from = [
            {
              namespaceSelector.matchLabels."kubernetes.io/metadata.name" = clientNamespace;
              podSelector.matchLabels = clientLabels;
            }
          ];
          ports = [ { port = "http"; } ];
        }
      ];
      egress = [
        {
          to = [ { namespaceSelector.matchLabels."kubernetes.io/metadata.name" = "kube-system"; } ];
          ports = [
            {
              protocol = "UDP";
              port = 53;
            }
            {
              protocol = "TCP";
              port = 53;
            }
          ];
        }
        {
          to = [
            {
              ipBlock = {
                cidr = "0.0.0.0/0";
                except = blockedCidrs;
              };
            }
          ];
        }
      ];
    };
  };
}
