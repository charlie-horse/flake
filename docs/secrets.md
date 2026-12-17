# Secrets

Where every secret lives and how to change it. sops files (secret files
encrypted so they can live in git; [auth.md](auth.md#sops-nix-on-the-hosts))
are `secrets/*.yaml` for the hosts and `k8s/secrets/<namespace>/<name>.sops.yaml` for the cluster;
recipients are in `.sops.yaml`. How each secret is used is in the code that
declares it. Add a row for every new secret. In-cluster sops Secrets:
[k8s/secrets.md](k8s/secrets.md); the PKI: [pki.md](pki.md).

## Editing a sops file with the YubiKey

No host has sops, age-plugin-yubikey or pcscd (the smart-card daemon)
installed permanently. On any machine with the YubiKey plugged in, from a
checkout of this repo:

1. `nix shell nixpkgs#sops nixpkgs#age-plugin-yubikey`. Start pcscd if the
   machine doesn't already run it.
2. Once per user, write the identity stub sops uses to find the YubiKey
   (not secret): `age-plugin-yubikey --identity > ~/.config/sops/age/keys.txt`.
3. Run `sops …`, enter the PIV PIN and touch the key when it blinks.

On c4130 (no pcscd, no polkit rule for SSH sessions) run all of this as
root: as admin, `sudo -i`, add `nixpkgs#pcsclite` to the `nix shell`, and
start
`PCSCLITE_HP_DROPDIR=$(nix build --no-link --print-out-paths nixpkgs#ccid)/pcsc/drivers pcscd --foreground --auto-exit &`
(it exits by itself once idle).

The offline backup age key needs none of this: point `SOPS_AGE_KEY_FILE`
at it.

## Inventory

| Secret | Where | How to change |
| --- | --- | --- |
| Host certs and keys (etcd, apiserver, kubelet, admin, …) | `secrets/pki/<node>.yaml` (keys sops-encrypted) | automatic: cert-manager renews, the CronJob `cluster-pki/pki-export` opens a PR; merge and switch ([pki.md](pki.md#where-certs-come-from)) |
| Bootstrap tokens (`kube-system/bootstrap-token-*`, one per node with `certs = "bootstrap"`) | in the cluster and on the node, never in git; they expire after an hour | `kubelet-bootstrap-token <node>` ([pki.md](pki.md#kubelet-bootstrap)) |
| Workload intermediate CA `cert-manager/cluster-ca` | `k8s/secrets/cert-manager/cluster-ca.sops.yaml` | every 2 y, at a ceremony: key made in tmpfs, signed by the YubiKey root, encrypted straight from tmpfs with `sops` into that path, PR, merge, tmpfs shredded |
| Bootstrap intermediate CAs `cluster-pki/{k8s,etcd,front-proxy}-ca` (cluster-admin equivalent) | `k8s/secrets/cluster-pki/*-ca.sops.yaml`; also the only offline copy ([pki.md](pki.md#offline-signing-when-the-cluster-is-down)) | at a ceremony ([pki.md](pki.md#ca-rotation)) |
| Service-account keypair `sa.key` / `sa.pub` | `secrets/cluster-sa.yaml` | a new keypair invalidates every ServiceAccount token |
| `cluster-pki/pki-export-github` (fine-grained token, this repo only, Contents + Pull requests read/write) | `k8s/secrets/cluster-pki/pki-export-github.sops.yaml` | before it expires (≤ 1 y): new token, `sops` the file, PR, merge ([pki.md](pki.md#export-job-github-token)) |
| App Secrets (authentik, Headlamp, Open WebUI, Flux webhook token, Tranquil PDS, Tangled knot, ATCR, LLDAP, Uptime Kuma) | `k8s/secrets/<namespace>/<name>.sops.yaml` | `sops` the file, PR, merge, restart its readers ([k8s/secrets.md](k8s/secrets.md#changing-a-value-rotation)); for the webhook token also update the GitHub secret `FLUX_WEBHOOK_TOKEN` |
| Garage RPC secret `garage/garage-secrets` (`rpc-secret`; every Garage node shares it) | `k8s/secrets/garage/garage-secrets.sops.yaml` | `sops` the file, PR, merge, restart every Garage pod at once ([k8s/apps.md](k8s/apps.md#garage)) |
| Garage admin API token `garage/garage-admin` (`admin-token`; full control of buckets and keys) | `k8s/secrets/garage/garage-admin.sops.yaml` | `sops` the file, PR, merge, restart the Garage pods |
| `flux-system/sops-age` (Flux's age key, recipient `&flux`) | Kubernetes Secret only; never in git, on disk or copied out | once per cluster ([k8s/secrets.md](k8s/secrets.md#the-bootstrap-key-flux-systemsops-age)). Lost: make a new one, set `&flux` to its recipient, `sops updatekeys` every `k8s/secrets/*/*.sops.yaml`, PR, merge |
| `FLUX_WEBHOOK_TOKEN`, `FLUX_WEBHOOK_URL`, `NIX_CACHE_NETRC` | GitHub Actions secrets | by hand ([ci.md](ci.md)) |
| Cloudflare API token `cert-manager/cloudflare-api-token` (Zone DNS Edit + Zone Read, zone `neuros.is` only; ACME issuers) | `k8s/secrets/cert-manager/cloudflare-api-token.sops.yaml` | before it expires: new token, `sops` the file, PR, merge, revoke the old one ([k8s/apps.md](k8s/apps.md#the-cloudflare-api-token)) |
| ACME account keys `cert-manager/letsencrypt-{staging,production}-account` | Kubernetes Secrets only, made by cert-manager | never; lost, cert-manager registers a new account |
| Tangled spindle mill `tangled-spindle/tangled-spindle-secrets`: signing key `spindle-key` (EC P-256; its DID document) and the mill's Garage key `S3_ACCESS_KEY_ID`/`S3_SECRET_ACCESS_KEY` | `k8s/secrets/tangled-spindle/tangled-spindle-secrets.sops.yaml` | `spindle-key`: never once it has served. Garage key: new key on both buckets, `sops` the file, PR, merge ([k8s/apps.md](k8s/apps.md#tangled-spindle)) |
| Tangled spindle executors `tangled-spindle/tangled-spindle-executors`: one mill token `token-<node>` per executor and the executors' Garage key `S3_ACCESS_KEY_ID`/`S3_SECRET_ACCESS_KEY` | `k8s/secrets/tangled-spindle/tangled-spindle-executors.sops.yaml` | token: new token on the mill, `sops` the file, PR, merge ([k8s/apps.md](k8s/apps.md#adding-an-executor)) |
| harmonia (tailnet cache on r440): signing key, htpasswd | `secrets/r440.yaml` (`harmonia-signing-key`, `nix-cache-htpasswd`) | [build-cache.md](build-cache.md#harmonia-on-r440) |
| Binary cache client netrc | `nix-cache-netrc` in `secrets/<host>.yaml`: a cluster node's harmonia line, or another host's reader line from `nix-cache/niks3` | [build-cache.md](build-cache.md#using-it) |
| Nix cache on Garage `nix-cache/niks3`: niks3's API token `api-token`, database password `db-password` and `db-uri`, Garage key `s3-access-key`/`s3-secret-key`, signing key `signing-key`, the readers' netrc lines `ci-netrc`, `famine-netrc`, `probe-netrc` | `k8s/secrets/nix-cache/niks3.sops.yaml` | `sops` the file, PR, merge, restart niks3. `signing-key`: also `nixCache.publicKey` in `cluster/definition.nix` and `CACHE_KEYS` in `.github/actions/nix-cache/action.yml`. `db-password` only together with `db-uri` and the database. Garage key: import the new one ([build-cache.md](build-cache.md#nix-cache-on-garage-niks3)) |
| niks3's API token for r440's push of the flake checks (`niks3-api-token`, the same value as `api-token` in `nix-cache/niks3`) | `secrets/niks3.yaml` | together with `api-token`: `sops` both files, PR, merge, restart niks3, switch r440 |
| Nix cache on Garage readers `edge/nix-cache-htpasswd` (`users`: htpasswd lines, bcrypt cost 4) | `k8s/secrets/edge/nix-cache-htpasswd.sops.yaml` | [build-cache.md](build-cache.md#adding-or-revoking-a-reader) |
| Remote-build SSH key `nixremote` (shared by the cluster nodes) | `nix-builder-ssh-key` in `secrets/nix-builders.yaml`; public half `nixBuilders.publicKey` in `cluster/definition.nix` | [build-cache.md](build-cache.md#remote-builds) |
| Tailscale auth key (reinstall only) | `/var/lib/tailscale/authkey` (root, 0600) on the new server; delete after enrolment | admin console: pre-approved, non-ephemeral, tagged `tag:node` ([cluster.md](cluster.md#tailscale)) |
| Admin password | `admin-password` (plaintext) in `secrets/common.yaml` | `sops secrets/common.yaml`, switch every host ([auth.md](auth.md#sops-nix-on-the-hosts)) |
| charlie's password (Famine only) | `charlie-password` in `secrets/famine.yaml` | `sops secrets/famine.yaml` |
| sops-nix host identities | each host's `/etc/ssh/ssh_host_ed25519_key` (never in git); its `ssh-to-age` recipient is an anchor in `.sops.yaml` | a reinstalled host has a new key ([auth.md](auth.md#sops-nix-on-the-hosts)) |
| sops admin identities | admin YubiKey, PIV slot 82 (`admin_yubikey`); offline passphrase-protected backup age key (`admin_backup`). The same YubiKey holds FIDO2 `ssh:admin` and the root CA key ([pki.md](pki.md#yubikey-root-ca)). PINs are never in git | never `ykman piv reset` it. `age-plugin-yubikey --generate`, `age-keygen \| age -p`, `ssh-keygen -t ed25519-sk -O resident` |
| YubiKey PIV PUK | `yubikey-19830800-piv-puk` in `secrets/admin.yaml` (admin keys only) | unblocks the PIV PIN after 3 wrong tries; while the PIN is blocked, read `admin.yaml` with `admin_backup` |
| Desktop YubiKey files | `pam-yubikeys` in `secrets/famine.yaml` | made at Famine with the YubiKey ([hosts/famine.md](hosts/famine.md)) |
| Cloud session: Tailscale auth key, sudo password, YubiKey PIN | env vars of the Claude Code cloud environment ([CLAUDE.md](../CLAUDE.md#access)) | environment settings |

No plaintext secret goes into git, the Nix store or a command line; in git
secrets exist only sops-encrypted.
