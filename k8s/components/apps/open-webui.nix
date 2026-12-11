# Open WebUI (chat front-end for vLLM), namespace `open-webui`.
#
#   https://<cluster.openWebui.host> -> cloudflared + nginx
#     (apps/cloudflared) -> Service open-webui at the fixed
#     ClusterIP cluster.openWebui.serviceIP -> pod :8080
#   models: vLLM's OpenAI-compatible API (vllmUrl)
#   document embeddings: bge-m3 on c4130 (embeddingUrl)
#
# One replica (SQLite), data in a node-local volume. Login: local form plus
# OIDC via authentik's provider `open-webui` (group `local-ai`); roles are
# never taken from authentik. Secret open-webui/open-webui-secrets (sops:
# WEBUI_SECRET_KEY, OAUTH_CLIENT_SECRET), read at start.
# Placement, login and secrets: docs/k8s/apps.md#open-webui
{
  lib,
  cluster,
  k8sLib,
  ...
}:
let
  namespace = "open-webui";
  name = "open-webui";
  labels."app.kubernetes.io/name" = "open-webui";
  secretName = "open-webui-secrets";

  # Single instance (SQLite).
  replicas = 1;

  port = 8080;
  vllmUrl = "http://${cluster.nodes.c4130.lanIP}:8000/v1";
  # hosts/c4130/llama-cpp.nix
  embeddingUrl = "http://${cluster.nodes.c4130.lanIP}:8001/v1";
  issuer = "https://${cluster.authentik.host}/application/o/open-webui/";

  env = {
    SCARF_NO_ANALYTICS = "True";
    DO_NOT_TRACK = "True";
    ANONYMIZED_TELEMETRY = "False";
    ENABLE_VERSION_UPDATE_CHECK = "False";

    WEBUI_URL = "https://${cluster.openWebui.host}";
    WEBUI_AUTH = "True";

    ENABLE_OLLAMA_API = "False";
    ENABLE_OPENAI_API = "True";
    OPENAI_API_BASE_URL = vllmUrl;
    OPENAI_API_KEY = "none";

    # No local embedding/RAG models, nothing downloaded. Embeddings come
    # from bge-m3 on c4130. Once saved in the database, these settings
    # ignore env changes: docs/k8s/apps.md#open-webui.
    OFFLINE_MODE = "True";
    HF_HUB_OFFLINE = "1";
    BYPASS_EMBEDDING_AND_RETRIEVAL = "False";
    RAG_EMBEDDING_ENGINE = "openai";
    RAG_EMBEDDING_MODEL = "bge-m3";
    RAG_OPENAI_API_BASE_URL = embeddingUrl;
    RAG_OPENAI_API_KEY = "none";
    RAG_EMBEDDING_BATCH_SIZE = "16";
    RAG_EMBEDDING_MODEL_AUTO_UPDATE = "False";
    RAG_RERANKING_MODEL_AUTO_UPDATE = "False";
    WHISPER_MODEL_AUTO_UPDATE = "False";

    # OIDC (authentik, group local-ai). The client secret is in the Secret.
    ENABLE_OAUTH_SIGNUP = "True";
    OAUTH_MERGE_ACCOUNTS_BY_EMAIL = "True";
    OAUTH_PROVIDER_NAME = "authentik";
    OAUTH_CLIENT_ID = "open-webui";
    OPENID_PROVIDER_URL = "${issuer}.well-known/openid-configuration";
    OPENID_REDIRECT_URI = "https://${cluster.openWebui.host}/oauth/oidc/callback";
    OAUTH_SCOPES = "openid email profile";
    OAUTH_CODE_CHALLENGE_METHOD = "S256";
  };
in
{
  imports = [
    (k8sLib.localVolume {
      inherit namespace name;
      node = "r440";
      path = "/var/lib/open-webui/data";
      size = "10Gi";
    })
  ];

  validation.strict = true;

  # baseline: the image runs as root.
  resources.core.v1.Namespace.${namespace}.metadata.labels = {
    "pod-security.kubernetes.io/enforce" = "baseline";
    "pod-security.kubernetes.io/warn" = "restricted";
  };

  resources.apps.v1.Deployment.${name} = {
    metadata = { inherit namespace labels; };
    spec = {
      inherit replicas;
      selector.matchLabels = labels;
      strategy.type = "Recreate";
      template = {
        metadata.labels = labels;
        spec = {
          securityContext.seccompProfile.type = "RuntimeDefault";
          containers = [
            {
              inherit name;
              image = "ghcr.io/open-webui/open-webui:v0.12.2";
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
                      "WEBUI_SECRET_KEY"
                      "OAUTH_CLIENT_SECRET"
                    ];
              ports = [
                {
                  name = "http";
                  containerPort = port;
                }
              ];
              startupProbe = {
                httpGet = {
                  path = "/health";
                  port = "http";
                };
                periodSeconds = 10;
                failureThreshold = 60;
              };
              readinessProbe = {
                httpGet = {
                  path = "/health";
                  port = "http";
                };
                periodSeconds = 10;
              };
              livenessProbe = {
                httpGet = {
                  path = "/health";
                  port = "http";
                };
                periodSeconds = 30;
                failureThreshold = 5;
              };
              securityContext = {
                allowPrivilegeEscalation = false;
                capabilities.drop = [ "ALL" ];
              };
              resources = {
                requests = {
                  cpu = "250m";
                  memory = "1Gi";
                };
                limits.memory = "4Gi";
              };
              volumeMounts = [
                {
                  name = "data";
                  mountPath = "/app/backend/data";
                }
              ];
            }
          ];
          volumes = [
            {
              name = "data";
              persistentVolumeClaim.claimName = name;
            }
          ];
        };
      };
    };
  };

  resources.core.v1.Service.${name} = {
    metadata = { inherit namespace labels; };
    spec = {
      clusterIP = cluster.openWebui.serviceIP;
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
