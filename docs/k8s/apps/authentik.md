# authentik

Terms and the list of apps: [README.md](README.md).

Single sign-on (OIDC) for people. If authentik is down, only OIDC logins
fail; the break-glass is
`sudo kubectl --kubeconfig /etc/kubernetes/admin.kubeconfig` on any node
([../../pki.md](../../pki.md)). Database backups: `pg_dump -Fc` files in the
backup volume declared in `components/apps/authentik/backup.nix`.

Rule: give `akadmin` a strong password plus MFA (the admin UI is public),
and add real users rather than sharing it. Without the edge:

```sh
kubectl -n authentik port-forward svc/authentik-server 9000:80
```

If a flow's slug changes in the authentik UI, change it in
`components/apps/authentik/blueprints/*.yaml` too, or the blueprints stop
reconciling.

## The Secret (authentik/authentik-secrets)

- `AUTHENTIK_SECRET_KEY`: never change it once authentik has started.
- `AUTHENTIK_POSTGRESQL__PASSWORD`: set the new password in the database
  first (`ALTER ROLE authentik PASSWORD …` in `psql` in the postgres pod,
  typed in, not on a command line), then in the file; merge, then restart
  `authentik-server` and `authentik-worker`. Logins fail in between.
- `AUTHENTIK_BOOTSTRAP_PASSWORD`: `akadmin`'s password, used on the first
  start only. Read it with
  `sops decrypt --extract '["data"]["AUTHENTIK_BOOTSTRAP_PASSWORD"]' k8s/secrets/authentik/authentik-secrets.sops.yaml | base64 -d`
  (or `kubectl -n authentik get secret authentik-secrets -o jsonpath='{.data.AUTHENTIK_BOOTSTRAP_PASSWORD}' | base64 -d`),
  then change it in the UI.

New values: `openssl rand -base64 60 | tr -d "\n"` (secret key),
`openssl rand -hex 32 | tr -d "\n"` (database),
`openssl rand -base64 24 | tr -d "\n/+="` (bootstrap), each piped into
`base64 -w0 | jq -R . | sops set --value-stdin` as in
[../sops-secrets.md](../sops-secrets.md#changing-a-value-rotation).

## Cluster login (kube-apiserver OIDC)

Members of the authentik group `cluster-admins` are cluster-admin when they
log in with OIDC (usernames and groups get the `oidc:` prefix). The
issuers the apiservers trust are the `oidc` entry in
`cluster/definition.nix`; changing it means switching every control plane,
one at a time. To log in, add yourself to `cluster-admins` in authentik,
then on your machine:

```sh
kubectl krew install oidc-login   # or nixpkgs#kubelogin-oidc
kubectl config set-credentials neurosis-oidc \
  --exec-api-version=client.authentication.k8s.io/v1 \
  --exec-interactive-mode=IfAvailable \
  --exec-command=kubectl --exec-arg=oidc-login --exec-arg=get-token \
  --exec-arg=--oidc-issuer-url=https://auth.neuros.is/application/o/kubernetes/ \
  --exec-arg=--oidc-client-id=kubernetes \
  --exec-arg=--oidc-extra-scope=profile --exec-arg=--oidc-extra-scope=email \
  --exec-arg=--oidc-extra-scope=offline_access
kubectl --user=neurosis-oidc auth whoami   # oidc:<username>, groups oidc:cluster-admins
```

kubelogin serves its login page on `http://localhost:8000` (or `:18000`)
on the machine running kubectl. When kubectl runs over SSH, forward the
port first: `ssh -L 8000:localhost:8000 <host>`
([../../../CLAUDE.md](../../../CLAUDE.md#access)). Older kubectl without
`--exec-interactive-mode`: add `interactiveMode: IfAvailable` under the
user's `exec:` in the kubeconfig by hand.

## Automation login (service accounts)

Scripts and agents log in as an authentik **service account** (a user
with no password, only **app passwords**: revocable tokens). Members of
the authentik group `k8s-automation` get the built-in `view` role plus
`automation-ops` (`components/infra/rbac.nix`); they cannot read Secrets.

1. In authentik: Directory → Users → Create Service Account. Untick
   "Create group" and set an expiry. Copy the app password it shows once.
2. Add the account to the group `k8s-automation`.
3. Give the client the user name and app password as the environment
   variables `K8S_AUTOMATION_USER` and `K8S_AUTOMATION_TOKEN`, never in a
   file in git.
4. On the client, with `curl` and `jq` installed, save a script that
   fetches a token with authentik's client-credentials grant (a login
   with no browser), and add a kubectl user that runs it:

```sh
mkdir -p ~/.kube
cat > ~/.kube/neurosis-automation-token <<'EOF'
t=$(curl -fsS https://auth.neuros.is/application/o/token/ \
  -d grant_type=client_credentials -d client_id=kubernetes \
  -d scope="openid profile" \
  --data-urlencode username="$K8S_AUTOMATION_USER" \
  --data-urlencode password="$K8S_AUTOMATION_TOKEN" | jq -r .id_token)
printf '{"apiVersion":"client.authentication.k8s.io/v1","kind":"ExecCredential","status":{"token":"%s"}}' "$t"
EOF
kubectl config set-credentials neurosis-automation \
  --exec-api-version=client.authentication.k8s.io/v1 \
  --exec-interactive-mode=Never \
  --exec-command=sh --exec-arg="$HOME/.kube/neurosis-automation-token"
kubectl --user=neurosis-automation auth whoami   # oidc:<account>, groups oidc:k8s-automation
```

Keep the script in a file and pass its path as an `--exec-arg`:
`--exec-arg` splits its value at commas and newlines, and kubectl rewrites
an `--exec-command` path inside `~/.kube` to a bare name it looks up in
`PATH`.

Request the token from `https://auth.neuros.is`: authentik puts the
request's host name in the token's issuer, and the apiserver accepts only
that issuer. To revoke access, delete the app password in authentik;
tokens already issued stay valid until they expire (the provider's
`access_token_validity`).
