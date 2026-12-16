# The edge's certificate, deferred component `apps/edge-certs`:
# Certificate edge/edge-tls for every public hostname
# (../public-routes.nix), the Nix cache and *.<handleDomain>, from the
# ClusterIssuer letsencrypt-production (ACME DNS-01 via Cloudflare).
# Deferred, like every cert-manager.io object
# (docs/k8s/README.md#deferred-components). Traefik reloads the Secret
# when cert-manager renews it.
{
  lib,
  pkgs,
  catenix,
  charts,
  kubeVersion,
  cluster,
  ...
}:
let
  settings = import ./settings.nix { inherit cluster; };
  table = import ../public-routes.nix { inherit cluster; };
  crds = import ../../infra/cert-manager/crds.nix {
    inherit
      pkgs
      catenix
      charts
      kubeVersion
      ;
  };
in
{
  imports = [ (catenix.crdModule crds.certManager) ];

  validation.strict = true;

  resources."cert-manager.io".v1.Certificate.${settings.tlsSecret} = {
    metadata.namespace = settings.namespace;
    spec = {
      secretName = settings.tlsSecret;
      dnsNames = lib.sort lib.lessThan (
        map (s: s.host) (lib.attrValues table.services)
        ++ [
          table.binaryCache.host
          "*.${cluster.tranquilPds.handleDomain}"
        ]
      );
      issuerRef = {
        group = "cert-manager.io";
        kind = "ClusterIssuer";
        name = "letsencrypt-production";
      };
      privateKey = {
        algorithm = "ECDSA";
        size = 256;
        rotationPolicy = "Always";
      };
    };
  };
}
