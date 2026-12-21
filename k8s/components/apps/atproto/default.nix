# ATProto services, one namespace `atproto`:
#
#   tranquil-pds/  Tranquil PDS, logins through authentik
#   tangled.nix    Tangled knot
#   atcr/          ATCR AppView and hold (OCI registry)
#
# Public through apps/edge (hosts in cluster/definition.nix).
# Docs: docs/k8s/apps/atproto.md
{ ... }:
let
  namespace = "atproto";
in
{
  imports = [
    ./tranquil-pds
    ./tangled.nix
    ./atcr
  ];

  validation.strict = true;

  resources.core.v1.Namespace.${namespace}.metadata.labels = {
    "pod-security.kubernetes.io/enforce" = "baseline";
    "pod-security.kubernetes.io/warn" = "restricted";
  };
}
