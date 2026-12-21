# Kubernetes apps: operating them

Procedures for the apps that run in the cluster. What each app runs and
with which settings: read its component under `k8s/components/`. Render,
Flux and bootstrap: [../README.md](../README.md) (it also defines Flux,
component and Kustomization). Changing a Secret value:
[../sops-secrets.md](../sops-secrets.md#changing-a-value-rotation).

Terms:

- **cert-manager**: issues TLS certificates in the cluster. An **Issuer**
  (one namespace) or **ClusterIssuer** (all namespaces) signs them; a
  **Certificate** object asks for one and names the Secret to store it in.
- **ACME DNS-01**: how Let's Encrypt checks that you own a name: cert-manager
  writes a TXT record through the Cloudflare API.
- **OIDC** (OpenID Connect): login through an identity provider, here
  authentik; each app is a **provider** (client) in authentik.
- **Blueprint**: an authentik YAML file that declares providers and groups.
- **port-forward**: `kubectl port-forward` makes a cluster Service reachable
  on your machine's localhost.
- **PDS** (Personal Data Server): hosts ATProto (Bluesky protocol) accounts.

| Doc | App |
| --- | --- |
| [../cert-manager.md](../cert-manager.md) | cert-manager |
| [authentik.md](authentik.md) | authentik |
| [headlamp.md](headlamp.md) | Headlamp |
| [edge.md](edge.md) | Public edge |
| [open-webui.md](open-webui.md) | Open WebUI |
| [open-terminal.md](open-terminal.md) | Open Terminal |
| [garage.md](garage.md) | Garage |
| [atproto.md](atproto.md) | ATProto services |
| [tangled-spindle.md](tangled-spindle.md) | Tangled spindle |
| [lldap.md](lldap.md) | LLDAP |
| [uptime-kuma.md](uptime-kuma.md) | Uptime Kuma |
