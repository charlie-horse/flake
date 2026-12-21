# Tranquil PDS (ATProto Personal Data Server), namespace `atproto`.
#
#   https://<cluster.tranquilPds.host> -> the edge
#     (apps/edge) -> Service tranquil-pds at the fixed ClusterIP
#     cluster.tranquilPds.serviceIP -> pod :3000
#   https://*.<handleDomain> (handle resolution) -> apps/edge
#     -> the same Service
#
# One replica; repos in PostgreSQL (k8sLib.postgres), blobs in a node-local
# volume. Accounts are did:web:<handle>, hosted here, or did:plc. Login:
# password/passkey, or SSO through authentik's provider `tranquil-pds`
# (group `pds-users`); new accounts need an invite code either way. Secret atproto/tranquil-pds-secrets (sops). Image:
# pkgs/images/tranquil-pds.nix, pushed to GHCR by
# .github/workflows/atproto-images.yml; replicas 0 while digest is null.
# Operating it: docs/k8s/apps/atproto.md#tranquil-pds
{
  lib,
  cluster,
  k8sLib,
  ...
}:
let
  inherit (import ./settings.nix) namespace secretName db;
  name = "tranquil-pds";
  labels."app.kubernetes.io/name" = name;

  port = 3000;

  # From .github/workflows/atproto-images.yml on main.
  digest = "sha256:f95a19855a1b4afa92562eee07caff9ff5a3a300d1e26500bc55bed324c94d6c";
  imageRepo = "ghcr.io/charlie-horse/flake/tranquil-pds";
  image = if digest == null then "${imageRepo}:main" else "${imageRepo}@${digest}";
  # Handles are <name>.<handleDomain>, resolved over HTTPS
  # (/.well-known/atproto-did), so *.<handleDomain> must reach this Service.
  inherit (cluster.tranquilPds) handleDomain;
  issuer = "https://${cluster.authentik.host}/application/o/tranquil-pds/";

  env = {
    PDS_HOSTNAME = cluster.tranquilPds.host;
    SERVER_HOST = "0.0.0.0";
    SERVER_PORT = toString port;
    PDS_USER_HANDLE_DOMAINS = handleDomain;
    ENABLE_CADDY_ON_DEMAND_TLS = "false";
    INVITE_CODE_REQUIRED = "true";
    ENABLE_PDS_HOSTED_DID_WEB = "true";
    # Unverified accounts may still log in and write.
    DISABLE_ACCOUNT_VERIFICATION_GATE = "true";

    # Mail through iCloud's SMTP (the neuros.is custom domain); account and
    # app-specific password in the Secret tranquil-pds-mail.
    MAIL_FROM_ADDRESS = "pds@neuros.is";
    MAIL_FROM_NAME = "neuros.is PDS";
    MAIL_SMARTHOST_HOST = "smtp.mail.me.com";
    MAIL_SMARTHOST_PORT = "587";
    MAIL_SMARTHOST_TLS = "starttls";

    REPO_BACKEND = "postgres";
    DATABASE_URL = "postgres://${db.user}:$(POSTGRES_PASSWORD)@${db.name}:5432/${db.database}";
    DATABASE_MAX_CONNECTIONS = "20";
    DATABASE_MIN_CONNECTIONS = "2";
    BLOB_STORAGE_BACKEND = "filesystem";
    BLOB_STORAGE_PATH = "/var/lib/tranquil-pds/blobs";

    SSO_OIDC_ENABLED = "true";
    SSO_OIDC_CLIENT_ID = "tranquil-pds";
    SSO_OIDC_ISSUER = issuer;
    SSO_OIDC_DISPLAY_NAME = "authentik";
  };

  secretEnv = [
    "JWT_SECRET"
    "DPOP_SECRET"
    "MASTER_KEY"
  ];

  # The OIDC client secret; authentik reads the same value from its own copy
  # (authentik/tranquil-pds-oidc, blueprints/tranquil-pds.yaml).
  oidcSecretName = "tranquil-pds-oidc";

  # SMTP login (sops; optional: without it mail fails, the PDS still runs).
  mailSecretName = "tranquil-pds-mail";

  probe = path: {
    httpGet = {
      inherit path;
      port = "http";
    };
  };
in
{
  imports = [
    (k8sLib.postgres {
      inherit namespace db;
      node = "r440";
      path = "/var/lib/tranquil-pds/postgres";
      size = "10Gi";
    })
    (k8sLib.localVolume {
      inherit namespace name;
      node = "r440";
      path = "/var/lib/tranquil-pds/data";
      size = "50Gi";
    })
  ];

  validation.strict = true;

  resources.apps.v1.Deployment.${name} = {
    metadata = { inherit namespace labels; };
    spec = {
      replicas = if digest == null then 0 else 1;
      selector.matchLabels = labels;
      strategy.type = "Recreate";
      template = {
        metadata.labels = labels;
        spec = {
          # CI builds the image for x86_64 only.
          nodeSelector."kubernetes.io/arch" = "amd64";
          securityContext = {
            seccompProfile.type = "RuntimeDefault";
            runAsNonRoot = true;
            runAsUser = 65532;
            runAsGroup = 65532;
          };
          # The hostPath directory is created root-owned.
          initContainers = [
            {
              name = "chown";
              image = "docker.io/library/busybox:1.37.0";
              command = [
                "chown"
                "65532:65532"
                "/data"
              ];
              securityContext = {
                runAsNonRoot = false;
                runAsUser = 0;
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
              env = [
                {
                  name = "POSTGRES_PASSWORD";
                  valueFrom.secretKeyRef = {
                    name = secretName;
                    key = "POSTGRES_PASSWORD";
                  };
                }
              ]
              ++ lib.mapAttrsToList (n: v: {
                name = n;
                value = v;
              }) env
              ++ map (key: {
                name = key;
                valueFrom.secretKeyRef = {
                  name = secretName;
                  inherit key;
                };
              }) secretEnv
              ++ [
                {
                  name = "SSO_OIDC_CLIENT_SECRET";
                  valueFrom.secretKeyRef = {
                    name = oidcSecretName;
                    key = "CLIENT_SECRET";
                  };
                }
              ]
              ++
                map
                  (key: {
                    name = key;
                    valueFrom.secretKeyRef = {
                      name = mailSecretName;
                      inherit key;
                      optional = true;
                    };
                  })
                  [
                    "MAIL_SMARTHOST_USERNAME"
                    "MAIL_SMARTHOST_PASSWORD"
                  ];
              ports = [
                {
                  name = "http";
                  containerPort = port;
                }
              ];
              startupProbe = probe "/xrpc/_health" // {
                periodSeconds = 5;
                failureThreshold = 60;
              };
              readinessProbe = probe "/xrpc/_health" // {
                periodSeconds = 10;
              };
              livenessProbe = probe "/xrpc/_health" // {
                periodSeconds = 30;
                failureThreshold = 5;
              };
              securityContext = {
                allowPrivilegeEscalation = false;
                capabilities.drop = [ "ALL" ];
              };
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
                  mountPath = "/var/lib/tranquil-pds/blobs";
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
      clusterIP = cluster.tranquilPds.serviceIP;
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
