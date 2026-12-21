# Kubernetes apps: shared terms

Terms shared by the app docs in this folder. The list of app docs is
[docs/README.md](../../README.md). What each app runs and with which
settings: read its component under `k8s/components/`. Render,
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
