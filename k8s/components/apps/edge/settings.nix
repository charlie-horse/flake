# Names shared by the edge's files (default.nix, certificate.nix).
# A plain function.
{ cluster }:
rec {
  namespace = "edge";
  release = {
    name = "traefik";
    inherit namespace;
  };
  gatewayClass = "traefik";
  # One Gateway per edge node; the node's Traefik serves only its own.
  gatewayName = node: "edge-${node}";
  gateways = map gatewayName cluster.edge.nodes;
  # Secret of the Let's Encrypt certificate every HTTPS listener serves.
  tlsSecret = "edge-tls";
  # Gateway listener names (sectionName in the routes).
  listeners = {
    http = "web";
    https = "websecure";
    ssh = "ssh";
    minecraft = "minecraft";
  };
  # Node label and taint of the edge nodes.
  nodeLabel = {
    "neuros.is/edge" = "true";
  };
  taint = {
    key = "node-role.neuros.is/edge";
    value = "true";
    effect = "NoSchedule";
  };
  # The parentRefs of a route served by the edge `nodes`: each of their
  # Gateways' listener `section`.
  parentRefsOn =
    nodes: section:
    map (node: {
      group = "gateway.networking.k8s.io";
      kind = "Gateway";
      name = gatewayName node;
      inherit namespace;
      sectionName = listeners.${section};
    }) nodes;
  # Every parentRef of a route: each Gateway's listener `section`.
  parentRefs = parentRefsOn cluster.edge.nodes;
}
