# Kubernetes apps: operating them

Procedures for the apps that run in the cluster. What each app runs and
with which settings: read its component under `k8s/components/`. Render,
Flux and bootstrap: [README.md](README.md) (it also defines Flux,
component and Kustomization). Changing a Secret value:
[secrets.md](secrets.md#changing-a-value-rotation).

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

## cert-manager

Workloads get TLS from the ClusterIssuer `cluster-ca` (the workload
intermediate under the YubiKey root, Secret `cert-manager/cluster-ca` from
sops). The cluster's own certificates come from the `cluster-pki` Issuers
instead ([../pki.md](../pki.md)).

### Requesting a certificate

```yaml
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: myapp-tls
  namespace: myapp
spec:
  secretName: myapp-tls           # gets tls.crt, tls.key and ca.crt (the root)
  dnsNames:
    - myapp.myapp.svc
    - myapp.myapp.svc.cluster.local
  privateKey: { algorithm: ECDSA, size: 256 }
  issuerRef: { group: cert-manager.io, kind: ClusterIssuer, name: cluster-ca }
```

Rules:

- As a catenix component it is
  `resources."cert-manager.io".v1.Certificate.<name>`, which needs the
  cert-manager CRDs imported (as `components/infra/cert-manager/issuers.nix`
  does), and the component must be **deferred**
  ([README.md](README.md#deferred-components)).
- Keep durations under the intermediate's remaining life.
- Use `cluster-ca` for in-cluster TLS only. Public hostnames go through the
  [public edge](#public-edge), which serves a
  [Let's Encrypt](#public-certificates-lets-encrypt) certificate. Clients
  trust `ca.crt` from any issued Secret, or `cluster/pki/root-ca.pem`.
- Anyone who may create a Certificate may get any non-CA name signed by
  `cluster-ca`.

### Public certificates (Let's Encrypt)

The ClusterIssuers `letsencrypt-staging` and `letsencrypt-production`
(`components/infra/cert-manager/acme.nix`) solve ACME DNS-01 through
Cloudflare with the token in the Secret `cert-manager/cloudflare-api-token`.
Request as [above](#requesting-a-certificate), with
`issuerRef: { group: cert-manager.io, kind: ClusterIssuer, name: letsencrypt-staging }`
until the certificate is Ready, then `letsencrypt-production`.

Rules:

- `dnsNames` only, each `neuros.is` or under it (wildcards such as
  `*.at.neuros.is` included); no `commonName`, IPs, URIs, subject or
  usages beyond `digital signature`, `key encipherment`, `server auth`.
  approver-policy denies anything else and the request stays unapproved.
- Use these certificates only for DNS-only Cloudflare records that point
  at something serving TLS with the Secret. Clients of a proxied
  (orange-cloud) record see Cloudflare's edge certificate instead.
- Let's Encrypt rate-limits production (duplicate certificates, failed
  validations): debug against staging.

Status: `kubectl get clusterissuer`, `kubectl -n <ns> describe certificate <name>`,
then `kubectl -n <ns> get challenges` while a DNS-01 challenge is pending.

#### The Cloudflare API token

The Secret `cert-manager/cloudflare-api-token` (key `api-token`), read by
the issuers. Without it the issuers are Ready (account registration needs
no token) but every challenge fails. To create or replace it:

1. Cloudflare dashboard, My Profile → API Tokens → Create Token → Custom
   token. Permissions: Zone / DNS / Edit and Zone / Zone / Read. Zone
   Resources: Include / Specific zone / `neuros.is`. Set an expiry and
   note it.
2. On a machine with an admin sops identity
   ([secrets.md](secrets.md#changing-a-value-rotation)), on a branch, paste
   the token at the prompt:

   ```sh
   nix shell nixpkgs#sops nixpkgs#yq-go
   f=k8s/secrets/cert-manager/cloudflare-api-token.sops.yaml
   read -rs t && t=$(printf %s "$t" | base64 -w0) yq -n \
     '.apiVersion = "v1" | .data["api-token"] = strenv(t) | .kind = "Secret" | .metadata.name = "cloudflare-api-token" | .metadata.namespace = "cert-manager" | .type = "Opaque" | sort_keys(..)' \
     | sops encrypt --filename-override "$f" --input-type yaml --output-type yaml /dev/stdin > "$f"; unset t
   ```

   The same lines replace it.
3. PR, merge. cert-manager reads the Secret when it uses it; no restart. Revoke the old token in Cloudflare after a
   replacement is applied.

### Renewing the intermediate

Nothing renews `cert-manager/cluster-ca`. Before it expires
(`sops decrypt --extract '["data"]["tls.crt"]' k8s/secrets/cert-manager/cluster-ca.sops.yaml | base64 -d | openssl x509 -noout -enddate`):
get a new signature from the root ([../pki.md](../pki.md)), then edit the
sops file, PR, merge. Without the Secret only `cluster-ca` (and the
Kustomization `cert-manager-issuers`) is NotReady.

Removing `infra/cert-manager` removes its CRDs and with them every
Certificate and Issuer in the cluster, the `cluster-pki` Issuers included.

## authentik

Single sign-on (OIDC) for people. If authentik is down, only OIDC logins
fail; the break-glass is
`sudo kubectl --kubeconfig /etc/kubernetes/admin.kubeconfig` on any node
([../pki.md](../pki.md)). Database backups: `pg_dump -Fc` files in the
backup volume declared in `components/apps/authentik/backup.nix`.

Rule: give `akadmin` a strong password plus MFA (the admin UI is public),
and add real users rather than sharing it. Without the edge:

```sh
kubectl -n authentik port-forward svc/authentik-server 9000:80
```

If a flow's slug changes in the authentik UI, change it in
`components/apps/authentik/blueprints/*.yaml` too, or the blueprints stop
reconciling.

### The Secret (authentik/authentik-secrets)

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
[secrets.md](secrets.md#changing-a-value-rotation).

### Cluster login (kube-apiserver OIDC)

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
([../../CLAUDE.md](../../CLAUDE.md#access)). Older kubectl without
`--exec-interactive-mode`: add `interactiveMode: IfAvailable` under the
user's `exec:` in the kubeconfig by hand.

### Automation login (service accounts)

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

## Headlamp

Log in with authentik (group `cluster-admins`); a user sees what their
`oidc:` groups allow.

### The Secret (headlamp/headlamp-oidc)

Key `OIDC_CLIENT_SECRET`: the client secret authentik generated for the
provider `headlamp` (Applications → Providers → `headlamp`; generate
nothing here). If authentik's secret changes, paste the new one into
`k8s/secrets/headlamp/headlamp-oidc.sops.yaml`
([secrets.md](secrets.md#changing-a-value-rotation), the `read -rs` line),
merge, then `kubectl -n headlamp rollout restart deploy/headlamp`.

Without the edge: `kubectl -n headlamp port-forward svc/headlamp 4466:80`
(the OIDC callback still points at the public host, so log in there).

## Public edge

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
`components/apps/public-routes.nix`. The certificate `edge/edge-tls` (Let's Encrypt) covers every hostname in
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
  `edge` ([build-cache.md](../build-cache.md#adding-or-revoking-a-reader)).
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

## Open WebUI

Log in with the local form or **Continue with authentik** (members of the
authentik group `local-ai`). New SSO users get the instance's default
role; roles are never taken from authentik.

The Secret `open-webui/open-webui-secrets`:
`WEBUI_SECRET_KEY` (changing it logs everyone out) and
`OAUTH_CLIENT_SECRET` (authentik's generated secret for the provider
`open-webui`). After a change:
`kubectl -n open-webui rollout restart deploy/open-webui`.

Document search uses bge-m3 embeddings from c4130
([c4130-vllm.md](../hosts/c4130-vllm.md#bge-m3-embeddings)). Open WebUI
reads its settings from env only for keys its database doesn't hold yet,
so after the first start a changed env setting does nothing. To change
one, as an admin: **Admin Panel → Settings → Documents**. For bge-m3:

- Embedding Model Engine: **OpenAI**.
- API Base URL: the `embeddingUrl` in `components/apps/open-webui.nix`.
- API Key: `none`.
- Embedding Model: `bge-m3`. Embedding Batch Size: `16`.
- Turn off **Bypass Embedding and Retrieval**.

Save. After a change of embedding model, press **Reindex Knowledge Base
Vectors** on the same page.

## Open Terminal

Open Terminal gives the model in Open WebUI a shell and a file browser
inside its own pod. Anyone holding its API key can run any command there,
so treat the key like a root password. Inside, the terminal user installs
software with Nix (`nix shell nixpkgs#<pkg>`, `nix profile install`) or
`pip install --user`. Its files and installs are wiped whenever the pod
restarts.

Terms:

- **Tailscale OAuth client**: a credential, made in the Tailscale admin
  console, that lets a machine join the tailnet with a tag. Unlike an
  auth key it does not expire.
- **Tag**: a tailnet identity for machines (`tag:open-terminal`); the
  tailnet policy says what a tag may reach.

The Secret `open-terminal/open-terminal-secrets`:

- `OPEN_TERMINAL_API_KEY`: the key Open WebUI sends.
- `TS_AUTHKEY`: the OAuth client secret with
  `?ephemeral=true&preauthorized=true` appended. Without it the pod runs
  but stays off the tailnet.

After a change: `kubectl -n open-terminal rollout restart deploy/open-terminal`.

### Joining the tailnet

1. In the tailnet policy, add `tag:open-terminal` to `tagOwners`, and an
   `ssh` rule with `src` `tag:open-terminal`, `dst` the servers' tags and
   `users` `["admin"]`, plus a grant from `tag:open-terminal` to those
   tags on port 22. A tagged source reaches only tagged machines, so each
   target server needs a tag.
2. In the Tailscale admin console, create an OAuth client with the
   **Auth Keys** write scope and tag `tag:open-terminal`.
3. Store it as `TS_AUTHKEY`, with `?ephemeral=true&preauthorized=true`
   appended
   ([secrets.md](secrets.md#changing-a-value-rotation), typed or pasted
   form). PR, merge.
4. In the terminal: `ssh admin@<host>`.

### Connecting Open WebUI

As an Open WebUI admin:

1. Read the key:
   `kubectl -n open-terminal get secret open-terminal-secrets -o jsonpath='{.data.OPEN_TERMINAL_API_KEY}' | base64 -d`
2. **Admin Panel → Settings → Integrations → Open Terminal**: add the URL
   `http://open-terminal.open-terminal.svc.cluster.local:8000` and the
   key, then enable it.
3. In the connection's access settings, allow only the users or groups
   that may use it.

Never add it as a personal (user-level) connection: those calls come
from the browser, which can't reach the cluster address.

### Updating the image

`pkgs/open-terminal-image.nix` pins the upstream image. After a change
merges, `.github/workflows/atproto-images.yml` pushes the new image and
prints its digest; pin it as `image.digest` in
`components/apps/open-terminal.nix`.

## Garage

Garage is the cluster's S3 object store (S3: the Amazon storage API most
tools speak): `components/apps/garage/`, namespace `garage`. One Garage
runs on each node in `garage` in `cluster/definition.nix`. Every object is
stored `replicationFactor` times, once per zone. Consumers read the
endpoint from `components/apps/garage/settings.nix`; each request goes to
the Garage on the client's own node when there is one.

Terms:

- **Bucket**: a named set of objects. **Key**: an access key ID and secret
  that may read or write some buckets.
- **Layout**: which nodes store data, their zone and capacity. A node
  outside the layout stores nothing.

Rules:

- Never change `replicationFactor`. A new value needs a new cluster and a
  copy of every bucket.
- Never change a node's `rpcIP`: the other nodes keep reaching it there.
- The layout's zones match the `zone` of each node in
  `cluster/definition.nix`.
- The smallest zone's capacity is the most the cluster can store.
- Give each consumer its own key, allowed only on its own buckets.
- Each node's data is in `/var/lib/garage` on that node.

`$g` below is Garage's command line:

```sh
g="kubectl -n garage exec deploy/garage-r440 -- /garage"
```

### Starting the cluster

1. Merge the nodes in `cluster/definition.nix`. The pods start with no
   layout.
2. Connect the nodes. For each node `<n>` other than r440:

   ```sh
   id=$(kubectl -n garage exec deploy/garage-<n> -- /garage node id -q)
   $g node connect "$id"
   ```

3. Give every node its zone and a capacity a little below the space free
   on its disk, then apply:

   ```sh
   $g status                          # lists node IDs
   $g layout assign -z <zone> -c <size>G <node id>
   $g layout show                     # check, then
   $g layout apply --version <version shown>
   ```

4. `$g status` shows every node healthy.

### Adding a consumer

```sh
$g bucket create <bucket>
$g key create <consumer>              # prints the key ID and secret key
$g bucket allow --read --write <bucket> --key <consumer>
```

Put the key in the consumer's sops Secret ([secrets.md](secrets.md#adding-one)).

To give Garage a key that already exists in a Secret, import it through
the admin API (HTTP on port 3903, bearer token in `garage/garage-admin`),
so the secret is never printed or put on a command line:

```sh
kubectl -n garage port-forward deploy/garage-r440 3903 &
kubectl -n <ns> get secret <secret> -o json \
  | jq --arg name <consumer> '{name: $name,
      accessKeyId: (.data.S3_ACCESS_KEY_ID|@base64d),
      secretAccessKey: (.data.S3_SECRET_ACCESS_KEY|@base64d)}' \
  | curl -sSf --data @- -H 'Content-Type: application/json' \
      -H @<(kubectl -n garage get secret garage-admin -o json \
        | jq -r '"Authorization: Bearer " + (.data["admin-token"]|@base64d)') \
      http://localhost:3903/v2/ImportKey >/dev/null
kill %1
```

Then allow the key on its buckets with `$g bucket allow`.

### Adding a node

Add it with its zone and an unused fixed `rpcIP` to `garage` in
`cluster/definition.nix`, PR, merge, then run steps 2 and 3 of
[Starting the cluster](#starting-the-cluster) for it alone. Garage copies
data to it in the background.

### Removing a node

1. `$g layout remove <node id>`, then `$g layout show` and
   `$g layout apply --version <version shown>`. Garage moves the node's
   data to the nodes that remain.
2. Wait until `$g layout history` lists only the newest layout version as
   active (the older ones are no longer draining) and `$g status` shows
   every remaining node healthy.
3. Remove the node from `garage` in `cluster/definition.nix`. PR, merge.

### Operating it

- Health: `$g status`, `$g stats`. Uptime Kuma checks each node's RPC port
  and the S3 port.
- Bucket sizes: `$g bucket info <bucket>`.
- With 3 copies, reads and writes go on while one zone is down.

## ATProto services

Tranquil PDS, the Tangled knot and ATCR, in the namespace `atproto`
(`components/apps/atproto/`). Each host in `cluster/definition.nix`, and
`*.at.neuros.is` for PDS handles, needs its DNS records
([Public edge](#public-edge)).

Images: Tranquil PDS, the knot and ATCR's AppView and hold are built from
`pkgs/atproto-images/` and pushed to `ghcr.io/charlie-horse/flake/<image>`
by `.github/workflows/atproto-images.yml` on `main`. A component whose
`digest` is `null` runs no pods. To deploy or update one: merge the image
change, run or wait for the workflow, copy the digest from its summary
into `digest` in the component, PR, merge.

### Tranquil PDS

Log in at `https://pds.neuros.is/app/` with a password or passkey, or with
**authentik** (group `pds-users`). New accounts need an invite code; the
first comes from
`kubectl -n atproto logs deploy/tranquil-pds | grep 'Bootstrap invite'`,
and the first account is admin (it mints further invites in the UI).
Choose did:web at signup for a DID of `did:web:<handle>`, which the PDS
serves; the owner of the knot and the hold is `adminDid` in
`cluster/definition.nix`.
Handles are `<name>.at.neuros.is`. Rule: keep their record DNS only (not
proxied); Cloudflare's Universal SSL covers one level (`*.neuros.is`) only.

- **OIDC client secret.** Two sops Secrets hold the same value, key
  `CLIENT_SECRET`: `atproto/tranquil-pds-oidc` (read by the PDS) and
  `authentik/tranquil-pds-oidc` (read by authentik's worker; the blueprint
  sets it on the provider). To change it, put one new value into both files
  ([secrets.md](secrets.md#changing-a-value-rotation)), merge, then
  `kubectl -n authentik rollout restart deploy/authentik-worker` and
  `kubectl -n atproto rollout restart deploy/tranquil-pds`.
- **Mail.** The PDS sends through iCloud's SMTP. Its sender address
  (in `components/apps/atproto/tranquil-pds/`) must exist under the
  neuros.is custom domain in iCloud+.
  The Secret `atproto/tranquil-pds-mail` holds `MAIL_SMARTHOST_USERNAME`
  (the Apple Account's primary email) and `MAIL_SMARTHOST_PASSWORD` (an
  app-specific password from account.apple.com → Sign-In and Security).
  Create the file with `sops k8s/secrets/atproto/tranquil-pds-mail.sops.yaml`
  (a v1 Secret, values base64 under `data`, keys sorted;
  [secrets.md](secrets.md#changing-a-value-rotation)), merge, then
  `kubectl -n atproto rollout restart deploy/tranquil-pds`.
- **The Secret `atproto/tranquil-pds-secrets`:** `JWT_SECRET`, `DPOP_SECRET`
  (changing either logs everyone out), `MASTER_KEY` (encrypts the account
  signing keys: never change it), `POSTGRES_PASSWORD` (change it in the
  database first, as for authentik). After a change:
  `kubectl -n atproto rollout restart deploy/tranquil-pds`.
- Without the edge: `kubectl -n atproto port-forward svc/tranquil-pds 3000:80`.
- Back up the database (`pg_dump -Fc` in `tranquil-pds-postgresql-0`) and
  `/var/lib/tranquil-pds` on the node its volume is pinned to.

### Tangled knot

- Health: `curl https://knot.neuros.is/xrpc/_health`; relay check:
  `kubectl -n atproto exec deploy/tangled-knot -- knot-server doctor`.
- Register: tangled.org → Settings → Knots → add `knot.neuros.is`, signed
  in as the owner DID set in `components/apps/atproto/tangled/`. If no relay
  has picked the knot up:
  `curl -X POST https://index.tangled.network/xrpc/com.atproto.sync.requestCrawl -H 'Content-Type: application/json' -d '{"hostname":"knot.neuros.is"}'`.
- Git over HTTPS and over SSH (port 22 of the edge nodes) reach the knot
  at `knot.neuros.is`.
- `atproto/tangled-knot-secrets`, key `KNOT_MASTER_KEY`: unseals
  `/var/lib/tangled-knot/sealed-keys`. Never change it: a new key cannot
  open the existing sealed keys.
- Back up `/var/lib/tangled-knot` on the node its volume is pinned to
  (repos, LFS, sealed keys, SSH host key).
- CI: the [Tangled spindle](#tangled-spindle).

### ATCR

Push and pull as `cr.neuros.is/<handle>/<repo>`; log in with
`docker login cr.neuros.is` (an ATProto handle and an app password from
that account's PDS). Pulls are anonymous. Only the hold's captain
(`ownerDid` in `components/apps/atproto/atcr/hold.nix`) and its crew may
push; manage crew and storage at `https://hold.neuros.is/admin`.

- **Layers over 100 MB** fail through Cloudflare. Push them through a
  port-forward instead:
  `kubectl -n atproto port-forward svc/atcr-appview 5000:80`, then push to
  `localhost:5000/<handle>/<repo>`.
- **Blobs** are in the [Garage](#garage) bucket `atcr-blobs`.
- **The Secret `atproto/atcr-secrets`:** `S3_ACCESS_KEY_ID`,
  `S3_SECRET_ACCESS_KEY`: the hold's Garage key. To change it, create a
  new key ([Adding a consumer](#adding-a-consumer)), allow it on
  `atcr-blobs`, put it in the file, PR, merge, then
  `kubectl -n atproto rollout restart deploy/atcr-hold`.
- Health: `curl https://hold.neuros.is/xrpc/_health`,
  `curl https://cr.neuros.is/v2/`.
- Back up `/var/lib/atcr` on the node its volumes are pinned to (signing
  and OAuth keys). Tags and manifests live in each owner's PDS.

## Tangled spindle

The CI runner for repositories on the knot: `components/apps/tangled-spindle/`,
namespace `tangled-spindle`, image `pkgs/atproto-images/tangled-spindle.nix`
(deployed like the [ATProto images](#atproto-services)). It runs as two
roles of the same image:

| Role | What it does | Where it runs |
| --- | --- | --- |
| Mill (`deploy/tangled-spindle-mill`) | Serves `spindle.neuros.is`, holds the signing key and the database (allow-list, repository secrets, quotas), and hands each job to an executor. | Any amd64 workload node, preferring one without a GPU. Not privileged. |
| Executor (`deploy/tangled-spindle-executor-<node>`) | Runs workflows in QEMU microVMs (small virtual machines). Connects to the mill at `wss://spindle.neuros.is/mill`, through the public edge, with its own token. | The node it is named after; the nodes and their job slots are `executors` in the component. Privileged. |

State:

- The mill's database is copied continuously to the [Garage](#garage)
  bucket `tangled-spindle` by Litestream (a SQLite replication tool) and restored
  from it at every start, so the mill can move between nodes.
- Finished workflow logs go to the Garage bucket
  `tangled-spindle-artifacts`, which the mill and the executors share.
- Clones, VM disks and each executor's outbox (events not yet received by
  the mill) stay on the executor's node, in `/var/lib/tangled-spindle`.

Each role starts once the image `digest` is pinned and its Secret file
exists in `k8s/secrets/tangled-spindle/`.

Rules:

- Admission stays `closed`: only the owner and the allow-list get CI.
  Allow only people whose code may run on a cluster node.
- Never change `cluster.tangledSpindle.host`: it is the spindle's DID
  (`did:web:<host>`), and repositories name it.
- Never replace `spindle-key` once the spindle has served: other services
  cache the public key from its DID document and reject a new one.
- The mill starts only while Garage is up: restore waits for the
  bucket rather than start with an empty database.
- An executor node needs `kvm = true` in `cluster/definition.nix`; the
  render fails otherwise.

### Going live

Run these as a cluster admin from a clone of this repository. `$g` is
Garage's command line:

```sh
g="kubectl -n garage exec deploy/garage-r440 -- /garage"
```

1. Create the buckets and one key per role:

   ```sh
   $g bucket create tangled-spindle
   $g bucket create tangled-spindle-artifacts
   $g key create tangled-spindle-mill       # prints the key ID and secret key
   $g key create tangled-spindle-executor
   $g bucket allow --read --write tangled-spindle --key tangled-spindle-mill
   $g bucket allow --read --write tangled-spindle-artifacts --key tangled-spindle-mill
   $g bucket allow --read --write tangled-spindle-artifacts --key tangled-spindle-executor
   ```

2. Write the mill's Secret ([secrets.md](secrets.md#adding-one)) with the
   mill key and a new signing key (an EC P-256 PEM), without plaintext on disk:

   ```sh
   read -rp 'Key ID: ' id; read -rsp 'Secret key: ' sk; echo
   f=k8s/secrets/tangled-spindle/tangled-spindle-secrets.sops.yaml
   kubectl create secret generic tangled-spindle-secrets -n tangled-spindle \
       --dry-run=client -o yaml \
       --from-literal=S3_ACCESS_KEY_ID="$id" \
       --from-file=S3_SECRET_ACCESS_KEY=<(printf %s "$sk") \
       --from-file=spindle-key=<(openssl ecparam -name prime256v1 -genkey -noout) \
     | yq '.metadata |= {"name": .name, "namespace": .namespace} | sort_keys(..)' \
     | sops encrypt --filename-override "$f" --input-type yaml --output-type yaml /dev/stdin > "$f.tmp" \
     && mv "$f.tmp" "$f"
   ```

3. Pin the image `digest` in the component, in the same PR as the Secret.
   Merge. The mill starts.
4. Make a token for each executor and write the executors' Secret with
   them and the executor key (see [Adding an executor](#adding-an-executor)
   for one node). Merge. The executors start and connect.
5. `curl https://spindle.neuros.is/_health`, and
   `kubectl -n tangled-spindle exec deploy/tangled-spindle-mill -- spindle mill executor list`.
6. On tangled.org, signed in as the owner: a repository's Settings →
   Pipelines → select `spindle.neuros.is`. Push a
   `.tangled/workflows/*.yml` to start a run.

### Adding an executor

1. Add the node to `executors` in the component.
2. Make its token on the mill and register it:

   ```sh
   m="kubectl -n tangled-spindle exec -i deploy/tangled-spindle-mill --"
   t=$($m spindle mill executor token generate)
   $m sh -c 'cat > /tmp/t && spindle mill executor add <node> --label kvm --token-file /tmp/t; rm /tmp/t' <<<"$t"
   ```

3. Add the token as `token-<node>` to the executors' Secret, with
   `sops k8s/secrets/tangled-spindle/tangled-spindle-executors.sops.yaml`
   ([secrets.md](../secrets.md#editing-a-sops-file-with-the-yubikey)), or
   create the file the way step 2 of Going live does, with
   `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` and the tokens. Unset `t`.
   PR, merge.

### Operating it

The `spindle` command in the mill runs the admin subcommands with the
mill's settings:

- Let someone use it:
  `kubectl -n tangled-spindle exec deploy/tangled-spindle-mill -- spindle allowlist add <handle or DID>`.
- Usage and limits: `… -- spindle quota usage`.
- Logs: `kubectl -n tangled-spindle logs deploy/tangled-spindle-mill` and
  `… deploy/tangled-spindle-executor-<node>`.
- Workflows name a microVM image with `image:`; the image ships only
  `nixos` (the default). `engine: nixery` (Docker) workflows fail.
- The buckets `tangled-spindle` and `tangled-spindle-artifacts` are
  copied across zones by [Garage](#garage).

## LLDAP

LLDAP is a small LDAP user directory. Web UI:
`kubectl -n lldap port-forward svc/lldap 17170:17170`, then
http://localhost:17170, user `admin`. LDAP clients in the cluster use the
Service `lldap.lldap.svc.cluster.local` and the base DN in
`components/apps/lldap/default.nix`. Rule: give each LDAP client its own
user in the group `lldap_strict_readonly`, not the admin.

The Secret `lldap/lldap-secrets`:

- `LLDAP_LDAP_USER_PASS`: the admin password, used on the first start only.
  Read it with
  `sops decrypt --extract '["data"]["LLDAP_LDAP_USER_PASS"]' k8s/secrets/lldap/lldap-secrets.sops.yaml | base64 -d`,
  then change it in the UI. To force it back to the file's value, set
  `LLDAP_FORCE_LDAP_USER_PASS_RESET=true` for one start.
- `LLDAP_KEY_SEED`: never change it once LLDAP has started (stored
  passwords depend on it).
- `LLDAP_JWT_SECRET`: changing it logs everyone out.

New values: `openssl rand -base64 48 | tr -d "\n"`. After a change:
`kubectl -n lldap rollout restart deploy/lldap`. Removing the component
leaves `/var/lib/lldap/data` on its node; delete it by hand.

## Uptime Kuma

Uptime Kuma checks every service in the cluster and on the hosts once a
minute and shows which are up. Web UI: `https://` + `cluster.uptimeKuma.host`
in `cluster/definition.nix`. Log in with authentik; only members of the
authentik group `cluster-admins` get in (provider and application
`uptime-kuma`, `components/apps/authentik/blueprints/uptime-kuma.yaml`).
Uptime Kuma's own login is off: `setup.js` turns it off at every start.

The Secret `uptime-kuma/uptime-kuma-admin` holds the Uptime Kuma user that
the first start creates. AutoKuma (the sidecar that writes the monitors
into Uptime Kuma) logs in with it. Read the password with:

```sh
sops decrypt --extract '["data"]["PASSWORD"]' k8s/secrets/uptime-kuma/uptime-kuma-admin.sops.yaml | base64 -d
```

Rule: never give the Service a route that skips authentik. Anyone who
reaches the Service directly is an admin.

- **Monitors.** `components/apps/uptime-kuma/monitors.nix` holds them all.
  A new public host or fixed-IP service in `cluster/definition.nix` gets
  its monitors on its own; anything else gets a line there. Merge, and
  AutoKuma applies the change within a minute.
- Rule: change monitors only in `monitors.nix`. AutoKuma overwrites edits
  to its monitors in the UI and deletes monitors removed from the file.
  Monitors made in the UI (not tagged `AutoKuma`) are left alone.
- Notifications and status pages are set up in the UI; they live in the
  database on the node-local volume, not in git.
- Removing the component leaves `/var/lib/uptime-kuma` on its node; delete
  it by hand.
