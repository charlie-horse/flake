# The public HTTP route table, read by this component (routes.nix and
# certificate.nix) and apps/uptime-kuma (monitors.nix). A plain function,
# not a component.
#
#   services     hostname (cluster.<key>.host) -> Service <namespace>/<name>
#                port 80 at the fixed ClusterIP cluster.<key>.serviceIP;
#                pathPrefix: only paths under it are served
#                forwardAuth: only authentik logins get through (the
#                host's provider: apps/authentik/blueprints)
#   binaryCache  the Nix cache on Garage at cluster.binaryCache.host: one
#                route, `rules` by path prefix (the longest prefix wins);
#                basicAuth: name of the edge's basic-auth Middleware, on
#                the rules that set it; noStore: responses get
#                `Cache-Control: private, no-store`
#
# Add a public hostname here and in cluster/definition.nix; DNS: docs/k8s/apps/public-edge.md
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
  garage = import ../garage/settings.nix;
  cacheAuth = "nix-cache-auth";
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
    inherit (cluster.binaryCache) host edgeNodes;
    basicAuth = cacheAuth;
    rules = [
      # niks3's API (it checks its own bearer token).
      (route {
        namespace = "nix-cache";
        name = "niks3";
        pathPrefix = "/api/";
      })
      # Uploads with niks3's presigned URLs, path-style (Garage checks the
      # signature).
      (route {
        inherit (garage) namespace name;
        port = garage.s3Port;
        pathPrefix = "/${cluster.nixCache.bucket}/";
      })
      # Reads: the bucket's website, behind the password.
      (route {
        inherit (garage) namespace;
        name = garage.webName;
        basicAuth = cacheAuth;
        noStore = true;
      })
    ];
  };
}
