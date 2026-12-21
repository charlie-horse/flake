# ATProto services

Terms and the list of apps: [README.md](README.md).

Tranquil PDS, the Tangled knot and ATCR, in the namespace `atproto`
(`components/apps/atproto/`). Each host in `cluster/definition.nix`, and
`*.at.neuros.is` for PDS handles, needs its DNS records
([Public edge](edge.md)).

Images: Tranquil PDS, the knot and ATCR's AppView and hold are built from
`pkgs/images/` and pushed to `ghcr.io/charlie-horse/flake/<image>`
by `.github/workflows/atproto-images.yml` on `main`. A component whose
`digest` is `null` runs no pods. To deploy or update one: merge the image
change, run or wait for the workflow, copy the digest from its summary
into `digest` in the component, PR, merge.

## Tranquil PDS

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
  ([../sops-secrets.md](../sops-secrets.md#changing-a-value-rotation)), merge, then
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
  [../sops-secrets.md](../sops-secrets.md#changing-a-value-rotation)), merge, then
  `kubectl -n atproto rollout restart deploy/tranquil-pds`.
- **The Secret `atproto/tranquil-pds-secrets`:** `JWT_SECRET`, `DPOP_SECRET`
  (changing either logs everyone out), `MASTER_KEY` (encrypts the account
  signing keys: never change it), `POSTGRES_PASSWORD` (change it in the
  database first, as for authentik). After a change:
  `kubectl -n atproto rollout restart deploy/tranquil-pds`.
- Without the edge: `kubectl -n atproto port-forward svc/tranquil-pds 3000:80`.
- Back up the database (`pg_dump -Fc` in `tranquil-pds-postgresql-0`) and
  `/var/lib/tranquil-pds` on the node its volume is pinned to.

## Tangled knot

- Health: `curl https://knot.neuros.is/xrpc/_health`; relay check:
  `kubectl -n atproto exec deploy/tangled-knot -- knot-server doctor`.
- Register: tangled.org → Settings → Knots → add `knot.neuros.is`, signed
  in as the owner DID set in `components/apps/atproto/tangled.nix`. If no relay
  has picked the knot up:
  `curl -X POST https://index.tangled.network/xrpc/com.atproto.sync.requestCrawl -H 'Content-Type: application/json' -d '{"hostname":"knot.neuros.is"}'`.
- Git over HTTPS and over SSH (port 22 of the edge nodes) reach the knot
  at `knot.neuros.is`.
- `atproto/tangled-knot-secrets`, key `KNOT_MASTER_KEY`: unseals
  `/var/lib/tangled-knot/sealed-keys`. Never change it: a new key cannot
  open the existing sealed keys.
- Back up `/var/lib/tangled-knot` on the node its volume is pinned to
  (repos, LFS, sealed keys, SSH host key).
- CI: the [Tangled spindle](tangled-spindle.md).

## ATCR

Push and pull as `cr.neuros.is/<handle>/<repo>`; log in with
`docker login cr.neuros.is` (an ATProto handle and an app password from
that account's PDS). Pulls are anonymous. Only the hold's captain
(`ownerDid` in `components/apps/atproto/atcr/hold.nix`) and its crew may
push; manage crew and storage at `https://hold.neuros.is/admin`.

- **Layers over 100 MB** fail through Cloudflare. Push them through a
  port-forward instead:
  `kubectl -n atproto port-forward svc/atcr-appview 5000:80`, then push to
  `localhost:5000/<handle>/<repo>`.
- **Blobs** are in the [Garage](garage.md) bucket `atcr-blobs`.
- **The Secret `atproto/atcr-secrets`:** `S3_ACCESS_KEY_ID`,
  `S3_SECRET_ACCESS_KEY`: the hold's Garage key. To change it, create a
  new key ([Adding a consumer](garage.md#adding-a-consumer)), allow it on
  `atcr-blobs`, put it in the file, PR, merge, then
  `kubectl -n atproto rollout restart deploy/atcr-hold`.
- Health: `curl https://hold.neuros.is/xrpc/_health`,
  `curl https://cr.neuros.is/v2/`.
- Back up `/var/lib/atcr` on the node its volumes are pinned to (signing
  and OAuth keys). Tags and manifests live in each owner's PDS.
