# Open Terminal (a shell and file API for the LLM), namespace
# `open-terminal`. Only Open WebUI talks to it, as an admin-level
# integration: open-webui -> Service open-terminal:8000 -> pod :8000.
#
# Sandbox: the `openshift` image (no sudo, non-root), namespace enforces
# `restricted`, read-only root, no ServiceAccount token, no host access,
# kept off the edge and GPU nodes by their taints. The workspace
# (/home/user) is an emptyDir: wiped when the pod restarts.
# NetworkPolicy: ingress from Open WebUI only; egress to DNS and the
# public internet, never to cluster, LAN or tailnet addresses. flannel
# does not enforce NetworkPolicy: it applies only where an enforcer runs.
#
# Secret open-terminal/open-terminal-secrets (sops: OPEN_TERMINAL_API_KEY),
# read at start. Connecting Open WebUI: docs/k8s/apps.md#open-terminal
{ lib, cluster, ... }:
let
  namespace = "open-terminal";
  name = "open-terminal";
  labels."app.kubernetes.io/name" = "open-terminal";
  secretName = "open-terminal-secrets";
  port = 8000;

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
          automountServiceAccountToken = false;
          enableServiceLinks = false;
          securityContext = {
            runAsNonRoot = true;
            runAsUser = 1001;
            runAsGroup = 0;
            fsGroup = 0;
            seccompProfile.type = "RuntimeDefault";
          };
          containers = [
            {
              inherit name;
              image = "ghcr.io/open-webui/open-terminal:0.19.4-openshift@sha256:0e8e68594b17022b8ad6a785ee8974496ce66bcdef83d851a656e5fc86b7f7ba";
              env =
                lib.mapAttrsToList (n: v: {
                  name = n;
                  value = v;
                }) env
                ++ [
                  {
                    name = "OPEN_TERMINAL_API_KEY";
                    valueFrom.secretKeyRef = {
                      name = secretName;
                      key = "OPEN_TERMINAL_API_KEY";
                    };
                  }
                ];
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
              securityContext = {
                allowPrivilegeEscalation = false;
                readOnlyRootFilesystem = true;
                capabilities.drop = [ "ALL" ];
              };
              resources = {
                requests = {
                  cpu = "100m";
                  memory = "256Mi";
                };
                limits = {
                  cpu = "2";
                  memory = "2Gi";
                  "ephemeral-storage" = "12Gi";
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
              emptyDir.sizeLimit = "1Gi";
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
