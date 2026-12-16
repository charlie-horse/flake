# The public HTTP route table, read by apps/edge (routes.nix) and
# apps/uptime-kuma (monitors.nix). A plain function, not a component.
#
#   services     hostname (cluster.<key>.host) -> Service <namespace>/<name>
#                port 80 at the fixed ClusterIP cluster.<key>.serviceIP;
#                pathPrefix: only paths under it are served
#                forwardAuth: only authentik logins get through (the
#                host's provider: apps/authentik/blueprints)
#   binaryCache  the Nix cache: nginx on cluster.binaryCache.node, not a
#                Service; each reader picks the node address it can reach
#
# Add a public hostname here (with its host/serviceIP in
# cluster/definition.nix). DNS: docs/k8s/apps.md#public-edge
{ cluster, ... }:
let
  service = key: namespace: name: {
    inherit (cluster.${key}) host serviceIP;
    inherit namespace name;
    port = 80;
    pathPrefix = null;
    forwardAuth = false;
  };
in
{
  services = {
    authentik = service "authentik" "authentik" "authentik-server";
    headlamp = service "headlamp" "headlamp" "headlamp";
    openWebui = service "openWebui" "open-webui" "open-webui";
    fluxWebhook = service "fluxWebhook" "flux-system" "webhook-receiver" // {
      pathPrefix = "/hook/";
    };
    tranquilPds = service "tranquilPds" "atproto" "tranquil-pds";
    tangledKnot = service "tangledKnot" "atproto" "tangled-knot";
    tangledSpindle = service "tangledSpindle" "tangled-spindle" "tangled-spindle";
    atcr = service "atcr" "atproto" "atcr-appview";
    atcrHold = service "atcrHold" "atproto" "atcr-hold";
    uptimeKuma = service "uptimeKuma" "uptime-kuma" "uptime-kuma" // {
      forwardAuth = true;
    };
  };

  binaryCache = {
    inherit (cluster.binaryCache) host node port;
  };
}
