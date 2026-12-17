# The public HTTP route table, read by apps/edge (routes.nix) and
# apps/uptime-kuma (monitors.nix). A plain function, not a component.
#
#   services     hostname (cluster.<key>.host) -> Service <namespace>/<name>
#                port 80 at the fixed ClusterIP cluster.<key>.serviceIP,
#                or (`route`) any hostname -> any Service and port;
#                pathPrefix: only paths under it are served
#                forwardAuth: only authentik logins get through (the
#                host's provider: apps/authentik/blueprints)
#                basicAuth: name of the edge's basic-auth Middleware
#                noStore: responses get `Cache-Control: private, no-store`
#   binaryCache  the Nix cache: nginx on cluster.binaryCache.node, not a
#                Service; each reader picks the node address it can reach
#
# Add a public hostname here and in cluster/definition.nix; DNS: docs/k8s/apps.md#public-edge
{ cluster, ... }:
let
  route =
    args:
    {
      port = 80;
      pathPrefix = null;
      forwardAuth = false;
      basicAuth = null;
      noStore = false;
    }
    // args;
  service =
    key: namespace: name:
    route {
      inherit (cluster.${key}) host;
      inherit namespace name;
    };
  garage = import ./garage/settings.nix;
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
    # The Nix cache on Garage: niks3's API, presigned uploads to the
    # bucket, reads from the bucket's website.
    nixCacheApi = route {
      host = cluster.nixCache.apiHost;
      namespace = "nix-cache";
      name = "niks3";
    };
    nixCacheUpload = route {
      host = cluster.nixCache.uploadHost;
      inherit (garage) namespace name;
      port = garage.s3Port;
      pathPrefix = "/${cluster.nixCache.bucket}/";
    };
    nixCache = route {
      inherit (cluster.nixCache) host;
      inherit (garage) namespace;
      name = garage.webName;
      basicAuth = "nix-cache-auth";
      noStore = true;
    };
  };

  binaryCache = {
    inherit (cluster.binaryCache) host node port;
  };
}
