# Public edge, namespace `edge`: Traefik (a reverse proxy) on the edge
# nodes (cluster.edge.nodes), serving the Gateway API (Kubernetes' standard
# objects for public traffic: Gateway = the listening ports, HTTPRoute and
# TCPRoute = where traffic goes):
#
#   https://<host> -> <edge node public IP>:443 -> Traefik (hostNetwork)
#     -> the backend pods over the pod network (the Nix cache: its node's
#        tailnet address; Garage: its ClusterIP, local Garage first)
#
#   gateway-api.nix  the Gateway API CRDs, pinned from upstream
#   traefik.nix      Traefik, one pod per edge node, own Gateway only
#   routes.nix       Gateways, routes, ReferenceGrants, the cache backend
#   certificate.nix  Certificate edge-tls (deferred: apps/edge-certs)
#   settings.nix     names shared by them
#
# hostNetwork needs the namespace to be `privileged`.
# Docs: docs/k8s/apps.md#public-edge
{ ... }:
{
  imports = [
    ./gateway-api.nix
    ./traefik.nix
    ./routes.nix
  ];

  validation.strict = true;

  resources.core.v1.Namespace.edge.metadata.labels = {
    "pod-security.kubernetes.io/enforce" = "privileged";
    "pod-security.kubernetes.io/warn" = "baseline";
  };
}
