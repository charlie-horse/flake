# The two configuration files of the cloudflared pods, built from
# cluster/definition.nix: cloudflared's own config (the locally managed
# tunnel's ingress rules) and the nginx sidecar's (nginx.conf template).
# A plain function, used by configmap.nix and deployment.nix.
{ lib, cluster }:
let
  table = import ../public-routes.nix { inherit cluster; };
in
rec {
  proxyPort = 9190;
  metricsPort = 20250;

  # Public hostname -> upstream (fixed ClusterIPs), from the shared route
  # table (../public-routes.nix).
  routes =
    lib.mapAttrs' (_: s: lib.nameValuePair s.host "${s.serviceIP}:${toString s.port}") table.services
    # The Nix binary cache: not in the cluster, but nginx (basic auth) on
    # the LAN address of its node. The host firewall must admit the nodes'
    # LAN IPs (this pod uses hostNetwork).
    // {
      ${table.binaryCache.host} = "${
        cluster.nodes.${table.binaryCache.node}.lanIP
      }:${toString table.binaryCache.port}";
    };

  # cloudflared sends every hostname to the nginx sidecar. JSON is YAML.
  cloudflared = builtins.toJSON {
    tunnel = cluster.tunnel.id;
    credentials-file = "/etc/cloudflared/credentials/credentials.json";
    metrics = "127.0.0.1:${toString metricsPort}";
    no-autoupdate = true;
    ingress =
      map (host: {
        hostname = host;
        service = "http://127.0.0.1:${toString proxyPort}";
      }) (lib.attrNames routes)
      ++ [ { service = "http_status:404"; } ];
  };

  nginx =
    lib.replaceStrings
      [
        "@ROUTES@"
        "@HOOK_HOST_REGEX@"
        "@PROXY_PORT@"
      ]
      [
        (lib.concatStringsSep "\n" (lib.mapAttrsToList (h: u: "    ${h} ${u};") routes))
        (lib.escapeRegex cluster.fluxWebhook.host)
        (toString proxyPort)
      ]
      (builtins.readFile ./nginx.conf);
}
