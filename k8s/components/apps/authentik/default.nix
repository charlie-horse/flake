# authentik (SSO / OIDC identity provider), namespace `authentik`.
#
#   chart.nix       server + worker (authentik Helm chart), one of each per node
#   backup.nix      daily `pg_dump -Fc` CronJob to a node-local volume
#   blueprints.nix  OIDC clients and groups (blueprints/*.yaml)
#
# PostgreSQL is k8sLib.postgres (k8s/postgres.nix), not the chart's bundled
# subchart.
#
# The Secret `authentik-secrets` (settings.nix) is sops-encrypted in
# k8s/secrets/authentik/; until it is applied the pods wait in
# CreateContainerConfigError. Public at cluster.authentik.host through
# apps/edge. Docs: docs/k8s/apps/authentik.md
{ k8sLib, ... }:
let
  inherit (import ./settings.nix) namespace db;
in
{
  imports = [
    ./chart.nix
    # PGDATA is a subdirectory: the kubelet creates the mount point itself
    # root-owned.
    (k8sLib.postgres {
      inherit namespace db;
      node = "m2mini";
      path = "/var/lib/authentik/postgres";
      size = "10Gi";
      pgdata = "/var/lib/postgresql/data/pgdata";
      mountPath = "/var/lib/postgresql/data";
    })
    ./backup.nix
    ./blueprints.nix
  ];

  validation.strict = true;

  # baseline: the postgres entrypoint starts as root (k8s/postgres.nix); the
  # server and worker meet `restricted`.
  resources.core.v1.Namespace.${namespace}.metadata.labels = {
    "pod-security.kubernetes.io/enforce" = "baseline";
    "pod-security.kubernetes.io/warn" = "restricted";
  };
}
