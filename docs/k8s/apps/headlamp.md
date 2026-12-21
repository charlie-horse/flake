# Headlamp

Terms and the list of apps: [README.md](README.md).

Log in with authentik (group `cluster-admins`); a user sees what their
`oidc:` groups allow.

## The Secret (headlamp/headlamp-oidc)

Key `OIDC_CLIENT_SECRET`: the client secret authentik generated for the
provider `headlamp` (Applications → Providers → `headlamp`; generate
nothing here). If authentik's secret changes, paste the new one into
`k8s/secrets/headlamp/headlamp-oidc.sops.yaml`
([../sops-secrets.md](../sops-secrets.md#changing-a-value-rotation), the `read -rs` line),
merge, then `kubectl -n headlamp rollout restart deploy/headlamp`.

Without the edge: `kubectl -n headlamp port-forward svc/headlamp 4466:80`
(the OIDC callback still points at the public host, so log in there).
