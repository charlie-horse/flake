# The Nix cache on Garage, namespace `nix-cache`:
#
#   niks3.nix     niks3 (upload API, signing, GC bookkeeping) on r440,
#                 Service niks3 at cluster.nixCache.serviceIP; daily GC
#
# niks3's PostgreSQL is k8sLib.postgres (k8s/postgres.nix).
#
# Objects live in the Garage bucket cluster.nixCache.bucket. Public at
# cluster.binaryCache.host through apps/edge: reads from Garage's website
# endpoint, uploads to Garage's S3 API, the API to niks3. Cluster nodes
# read the website endpoint in-cluster (custom.nixCache.inCluster).
# Secret nix-cache/niks3 (sops). Docs: docs/build-cache.md#binary-cache
{ k8sLib, ... }:
let
  inherit (import ./settings.nix) namespace node db;
in
{
  imports = [
    ./niks3.nix
    (k8sLib.postgres {
      inherit namespace node db;
      path = "/var/lib/nix-cache/postgres";
      size = "5Gi";
    })
  ];

  validation.strict = true;

  # baseline: the PostgreSQL image starts as root.
  resources.core.v1.Namespace.${namespace}.metadata.labels = {
    "pod-security.kubernetes.io/enforce" = "baseline";
    "pod-security.kubernetes.io/warn" = "restricted";
  };
}
