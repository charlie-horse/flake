# Public edge

Terms and the list of apps: [README.md](README.md).

The edge nodes (`cluster.edge.nodes` in `cluster/definition.nix`) carry
public traffic into the cluster: `components/apps/edge/` runs Traefik (a
reverse proxy) on each of them with the node's own network, on the ports in
`cluster.edge.ports`. Terms:

- **Gateway API**: Kubernetes' standard objects for public traffic. A
  **Gateway** is a set of listening ports (**listeners**); an
  **HTTPRoute** or **TCPRoute** sends a listener's traffic to a Service.
  A **ReferenceGrant** in a Service's namespace lets routes from another
  namespace use it.
- Each edge node has its own Gateway, `edge-<node name>`; the Traefik pod
  on a node serves only that node's Gateway. Every route attaches to every
  edge Gateway.

The HTTP routes come from one table,
`components/apps/edge/public-routes.nix`. The certificate `edge/edge-tls` (Let's Encrypt) covers every hostname in
it.

- **New hostname.** Add it to `public-routes.nix` (with its
  `host`/`serviceIP` in `cluster/definition.nix`), merge, then add its DNS
  records.
- **DNS records.** One A record per edge node, to that node's public IPv4,
  DNS only (not proxied). For PDS handles, the same for `*.at.neuros.is`.
  For Minecraft, the same for `mc.neuros.is` and `*.mc.neuros.is`.
- **New edge node.** Add it to `cluster.edge.nodes`; its Gateway follows.
- **Login wall** (authentik forward auth: the proxy asks authentik's
  embedded outpost about each request and sends a client without a
  session to authentik's login). Set `forwardAuth = true` on the service in
  `public-routes.nix` and give it a proxy provider in
  `components/apps/authentik/blueprints/` (as `uptime-kuma.yaml`; the
  embedded outpost serves exactly the providers listed there). The host's
  HTTPRoute then sends `/outpost.goauthentik.io` to authentik and
  everything else through the Traefik **Middleware** `edge/authentik` (a
  Traefik object that changes or checks a request; this one is a
  ForwardAuth). Traefik reads Middlewares only from the namespace `edge`.
- **Password wall** (HTTP basic auth): the Nix cache's reads
  (`binaryCache` in `public-routes.nix`) pass the Middleware
  `edge/nix-cache-auth`; its users are htpasswd lines in a Secret in
  `edge` ([build-cache.md](../../build-cache.md#adding-or-revoking-a-reader)).
- **Garage backends.** Traefik normally sends to pod IPs on any node. A
  Service annotated `traefik.io/service.nativelb: "true"` gets traffic at
  its ClusterIP instead, so Garage's `PreferSameNode` picks the Garage on
  the edge node.

Rules:

- The edge nodes' firewalls open the ports in `cluster.edge.ports` on the
  public address, and nothing else on the host listens on them (sshd
  included: Traefik takes port 22 for git over SSH).
- Apps that trust `X-Forwarded-*` trust only the nodes' own pod-network
  addresses (`k8sLib.nodePodNetworkAddresses`) and loopback.
  Traefik replaces the headers a client sends.

Status:

- `kubectl -n edge get gateway` (each `PROGRAMMED True`),
  `kubectl -n edge get httproute,tcproute,middleware`,
  `kubectl -n edge get certificate edge-tls` (Ready True).
- Logs: `kubectl -n edge logs ds/traefik` (one pod per edge node:
  `kubectl -n edge get pods -o wide`).
- Smoke test of one node, from outside:
  `curl --resolve auth.neuros.is:443:<node public IP> https://auth.neuros.is/`.
- PDS handles: `curl https://charlie.at.neuros.is/.well-known/atproto-did`
  returns the DID; any other path returns 404.
