# authentik blueprints (YAML with authentik's custom tags such as !Find and
# !KeyOf), one file per OIDC client under ./blueprints. They become one
# ConfigMap, one key per file; the chart mounts it into the worker
# (blueprints.configMaps in chart.nix), which applies each file on change and
# hourly.
#
# Flows are found by slug (authz-implicit, app-logout, ...). If a flow's
# slug changes in the authentik UI, change it here too, or the blueprints
# fail with "authorization_flow: This field may not be null" (the providers
# keep working, but the blueprints stop reconciling).
#
# @NAME@ placeholders are filled in from cluster/definition.nix. Evaluation
# fails if one is left over, so a typo can't reach authentik.
{ lib, cluster, ... }:
let
  inherit (import ./settings.nix) namespace blueprintsConfigMap;

  placeholders = {
    "@AUTHENTIK_HOST@" = cluster.authentik.host;
    "@HEADLAMP_HOST@" = cluster.headlamp.host;
    "@OPEN_WEBUI_HOST@" = cluster.openWebui.host;
    "@TRANQUIL_PDS_HOST@" = cluster.tranquilPds.host;
    "@UPTIME_KUMA_HOST@" = cluster.uptimeKuma.host;
  };

  fill =
    file:
    let
      text = lib.replaceStrings (lib.attrNames placeholders) (lib.attrValues placeholders) (
        builtins.readFile (./blueprints + "/${file}")
      );
      leftover = builtins.match ".*(@[A-Z_]+@).*" (lib.replaceStrings [ "\n" ] [ " " ] text);
    in
    if leftover != null then
      throw "authentik blueprint ${file}: unknown placeholder ${lib.head leftover}"
    else
      text;

  files = lib.attrNames (
    lib.filterAttrs (n: t: t == "regular" && lib.hasSuffix ".yaml" n) (builtins.readDir ./blueprints)
  );
in
{
  resources.core.v1.ConfigMap.${blueprintsConfigMap} = {
    metadata = { inherit namespace; };
    data = lib.genAttrs files fill;
  };
}
