# Gateway API (gateway.networking.k8s.io): the upstream release's
# standard-channel install, pinned by URL and hash and applied as is: the
# CRDs (Gateway, HTTPRoute, TCPRoute, ReferenceGrant, ...) and the
# ValidatingAdmissionPolicy that blocks CRD downgrades. To bump: change
# `version`, set `hash = lib.fakeHash`, build, copy the hash Nix reports.
{ pkgs, catenix, ... }:
let
  version = "v1.7.0";
  install = pkgs.fetchurl {
    url = "https://github.com/kubernetes-sigs/gateway-api/releases/download/${version}/standard-install.yaml";
    hash = "sha256-TiYCxMvhr7w5TYb0rGUi4aUmOwETO7oeQKbRpUnnU6E=";
  };
in
{
  imports = [
    (catenix.chartModule {
      manifests = catenix.yaml2json pkgs install;
      release = {
        name = "gateway-api";
        namespace = "edge";
      };
      chartName = "gateway-api-${version}";
    })
  ];
}
