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

  # Services whose public host requires an authentik login (forwardAuth in
  # the route table).
  forwardAuth = lib.attrNames (lib.filterAttrs (_: s: s.forwardAuth) table.services);

  forwardAuthServer = s: ''
    server {
      listen 127.0.0.1:${toString proxyPort};
      server_name ${cluster.${s}.host};
      location /outpost.goauthentik.io {
        proxy_pass http://${cluster.authentik.serviceIP}/outpost.goauthentik.io;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $client_ip;
        proxy_set_header X-Forwarded-Proto $forwarded_proto;
        proxy_set_header X-Original-URL $forwarded_proto://$host$request_uri;
        proxy_pass_request_body off;
        proxy_set_header Content-Length "";
        auth_request_set $auth_cookie $upstream_http_set_cookie;
        add_header Set-Cookie $auth_cookie;
      }
      location @authentik_signin {
        internal;
        add_header Set-Cookie $auth_cookie;
        return 302 /outpost.goauthentik.io/start?rd=$forwarded_proto://$host$request_uri;
      }
      location / {
        auth_request /outpost.goauthentik.io/auth/nginx;
        error_page 401 = @authentik_signin;
        auth_request_set $auth_cookie $upstream_http_set_cookie;
        add_header Set-Cookie $auth_cookie;
        proxy_pass http://${cluster.${s}.serviceIP}:80;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $client_ip;
        proxy_set_header X-Real-IP $client_ip;
        proxy_set_header X-Forwarded-Proto $forwarded_proto;
        proxy_set_header X-Forwarded-Host $host;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        proxy_buffering off;
      }
    }
  '';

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
        "@FORWARD_AUTH_SERVERS@"
      ]
      [
        (lib.concatStringsSep "\n" (lib.mapAttrsToList (h: u: "    ${h} ${u};") routes))
        (lib.escapeRegex cluster.fluxWebhook.host)
        (toString proxyPort)
        (lib.concatMapStrings forwardAuthServer forwardAuth)
      ]
      (builtins.readFile ./nginx.conf);
}
