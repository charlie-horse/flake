# The edge's Gateways and routes, all in namespace `edge`:
#
#   Gateway edge-<node>   one per cluster.edge.nodes; listeners web (HTTP),
#                         websecure (HTTPS, Secret edge-tls), ssh, minecraft
#   HTTPRoute             one per public hostname (../public-routes.nix),
#                         plus the handle paths of *.<handleDomain>, the
#                         Nix cache and the HTTP -> HTTPS redirect
#   TCPRoute              ssh -> the Tangled knot, minecraft -> mc-router
#   ReferenceGrant        in each backend namespace: lets these routes
#                         reach its Services
#
# Every route attaches to every edge Gateway (settings.parentRefs).
{ lib, cluster, ... }:
let
  settings = import ./settings.nix { inherit cluster; };
  inherit (settings) namespace parentRefs;
  table = import ../public-routes.nix { inherit cluster; };
  gatewayGroup = "gateway.networking.k8s.io";

  # The Nix cache: nginx on its node's tailnet address, through a Service
  # without a selector and a hand-written EndpointSlice.
  cache = {
    name = "binary-cache";
    port = 80;
    address = cluster.nodes.${table.binaryCache.node}.tailnetIP;
  };

  backend = s: {
    inherit (s) name port;
    namespace = s.namespace or namespace;
  };

  # TCP listener -> Service.
  tcpRoutes = {
    ssh = {
      namespace = "atproto";
      name = "tangled-knot";
      port = 22;
    };
    minecraft = {
      namespace = "minecraft-router";
      name = "mc-router";
      port = 25565;
    };
  };

  # Route name: the hostname's first label (auth.neuros.is -> auth).
  routeName = host: lib.head (lib.splitString "." host);

  httpRoute = host: rules: {
    metadata = { inherit namespace; };
    spec = {
      parentRefs = parentRefs "https";
      hostnames = [ host ];
      inherit rules;
    };
  };

  serviceRoute =
    s:
    lib.nameValuePair (routeName s.host) (
      httpRoute s.host [
        (
          {
            backendRefs = [ (backend s) ];
          }
          // lib.optionalAttrs (s.pathPrefix != null) {
            matches = [
              {
                path = {
                  type = "PathPrefix";
                  value = s.pathPrefix;
                };
              }
            ];
          }
        )
      ]
    );

  pds = table.services.tranquilPds;
  handleRoute = httpRoute "*.${cluster.tranquilPds.handleDomain}" [
    {
      matches =
        map
          (value: {
            path = {
              type = "Exact";
              inherit value;
            };
          })
          [
            "/.well-known/atproto-did"
            "/.well-known/did.json"
          ];
      backendRefs = [ (backend pds) ];
    }
  ];

  # The services the edge routes: not those behind forward auth.
  services = lib.filter (s: !s.forwardAuth) (lib.attrValues table.services);

  # Backend namespace -> Service names the routes use there.
  remoteServices = lib.mapAttrs (_: ss: lib.unique (map (s: s.name) ss)) (
    lib.groupBy (s: s.namespace) (services ++ lib.attrValues tcpRoutes)
  );
in
{
  resources."gateway.networking.k8s.io".v1 = {
    Gateway = lib.genAttrs settings.gateways (_: {
      metadata = { inherit namespace; };
      spec = {
        gatewayClassName = settings.gatewayClass;
        listeners =
          let
            same.namespaces.from = "Same";
            listener = section: protocol: {
              name = settings.listeners.${section};
              port = cluster.edge.ports.${section};
              inherit protocol;
              allowedRoutes = same;
            };
          in
          [
            (listener "http" "HTTP")
            (
              listener "https" "HTTPS"
              // {
                tls = {
                  mode = "Terminate";
                  certificateRefs = [
                    {
                      group = "";
                      kind = "Secret";
                      name = settings.tlsSecret;
                    }
                  ];
                };
              }
            )
          ]
          ++ map (section: listener section "TCP") (lib.attrNames tcpRoutes);
      };
    });

    HTTPRoute = lib.listToAttrs (map serviceRoute services) // {
      at-handles = handleRoute;
      ${routeName table.binaryCache.host} = httpRoute table.binaryCache.host [
        { backendRefs = [ (backend cache) ]; }
      ];
      # Port 80: every request is redirected to https://, same host and path.
      https-redirect = {
        metadata = { inherit namespace; };
        spec = {
          parentRefs = parentRefs "http";
          rules = [
            {
              filters = [
                {
                  type = "RequestRedirect";
                  requestRedirect = {
                    scheme = "https";
                    statusCode = 301;
                  };
                }
              ];
            }
          ];
        };
      };
    };

    TCPRoute = lib.mapAttrs (section: s: {
      metadata = { inherit namespace; };
      spec = {
        parentRefs = parentRefs section;
        rules = [ { backendRefs = [ (backend s) ]; } ];
      };
    }) tcpRoutes;
  };

  resources."gateway.networking.k8s.io".v1.ReferenceGrant = lib.mapAttrs' (
    ns: names:
    lib.nameValuePair "edge-routes-${ns}" {
      metadata.namespace = ns;
      spec = {
        from =
          map
            (kind: {
              group = gatewayGroup;
              inherit kind namespace;
            })
            [
              "HTTPRoute"
              "TCPRoute"
            ];
        to = map (name: {
          group = "";
          kind = "Service";
          inherit name;
        }) names;
      };
    }
  ) remoteServices;

  resources.core.v1.Service.${cache.name} = {
    metadata = { inherit namespace; };
    spec.ports = [
      {
        name = "http";
        inherit (cache) port;
        targetPort = table.binaryCache.port;
        protocol = "TCP";
      }
    ];
  };

  resources."discovery.k8s.io".v1.EndpointSlice.${cache.name} = {
    metadata = {
      inherit namespace;
      labels."kubernetes.io/service-name" = cache.name;
    };
    addressType = "IPv4";
    endpoints = [
      {
        addresses = [ cache.address ];
        conditions.ready = true;
      }
    ];
    ports = [
      {
        name = "http";
        port = table.binaryCache.port;
        protocol = "TCP";
      }
    ];
  };
}
