# Remote builds and binary cache

- **Remote builds:** every cluster node with a `nixBuilder` entry is a
  Nix **remote builder** (a host that runs builds for another) for the
  other such nodes, over the tailnet. Each node also builds locally; a
  node without `nixBuilder` only builds locally. Code:
  `modules/cluster/nix-builders.nix`; limits per node:
  `cluster/definition.nix` `nodes.<name>.nixBuilder`.
- **Binary cache** (a server other machines download finished builds
  from): the Nix cache on Garage, which niks3 fills
  ([below](#binary-cache)). Clients: `custom.nixCache`.

The secrets are listed in [secrets.md](secrets.md).

## Remote builds

Nix sends a build to another node when that node has a free slot
(`maxJobs`) and builds for the derivation's system. Among free nodes it
picks the highest `speedFactor`. When none is free, it builds locally.
Any user that may use Nix on a node gets this, admin included; no sudo.

- Keep `maxJobs × cores` of a node within its nix-daemon memory cap
  (`hosts/r440/nix.nix`, `hosts/c4130/nix.nix`). A build that hits
  the cap fails with an OOM kill; retry it.
- The build user `nixremote` must stay in `trusted-users` on every node.
- A node with its own `nix.settings.allowed-users` list adds `nixremote`
  and `niks3-auto-upload` to it (`hosts/m2mini/nix.nix`).
- **Build only on this node:** add `--option builders ''` to the build
  command.
- **Check a builder** from another node:
  `sudo nix store info --store 'ssh-ng://nixremote@<tailnet IP>:<sshPort>?ssh-key=/run/secrets/nix-builder-ssh-key'`,
  with `<tailnet IP>` from `cluster/definition.nix` and `<sshPort>` from
  its `nixBuilders`.
- **Rotate the key:** `ssh-keygen -t ed25519 -N '' -C nixremote`, put the
  private key in `secrets/nix-builders.yaml` as `nix-builder-ssh-key`
  (`sops`), the public key in `nixBuilders.publicKey`, PR, merge, switch
  every node.

## Binary cache

niks3 is a server that uploads Nix store paths to an S3 bucket in Garage
(the cluster's object store, [k8s/apps/garage.md](k8s/apps/garage.md)), signs
them and deletes old ones. Garage's website endpoint serves the bucket as
plain files, which is all a Nix cache needs. Code:
`k8s/components/apps/nix-cache/` and `modules/shared/nix-cache.nix`;
bucket, addresses and public key: `cluster/definition.nix` `nixCache` and
`binaryCache`; public routes: `k8s/components/apps/edge/public-routes.nix`
`binaryCache`.

- **Read, cluster nodes:** a node with `custom.nixCache.inCluster` reads
  `http://nix-cache.web.garage`, with no password. `/etc/hosts` maps that
  name to the fixed ClusterIP (a Service's virtual address) of the
  Service `garage/garage-web`, and kube-proxy sends the request to the
  Garage on the same node, else to any. Garage picks the bucket by the
  host name: the bucket's name plus `.web.garage`.
- **Read, other clients** (famine, CI): `https://cache.neuros.is`, with a
  netrc line (`machine cache.neuros.is login <user> password <pw>`). The
  edge checks the password and sends the request to `garage/garage-web`
  on the edge node; the bucket has the alias `cache.neuros.is`. Only the
  edge nodes in `binaryCache.edgeNodes` (`cluster/definition.nix`) serve
  this host.
- **Upload:** a pusher asks niks3 (`https://cache.neuros.is/api/`, or
  niks3's ClusterIP inside the cluster) which paths are missing, uploads
  them to `https://cache.neuros.is/nix-cache/` (Garage's S3 API) with
  short-lived signed URLs, and niks3 signs them. niks3 checks the API
  token and Garage the signatures; the edge asks no password there.
- **Push from every host:** each host with `custom.nixCache.push.enable`
  (the default) sends every path it builds to niks3: Nix's
  `post-build-hook` (a program Nix runs after each build) queues the
  paths and the service `niks3-auto-upload` uploads them. Paths a host
  downloads are not pushed. Cluster nodes with `inCluster` reach niks3 at
  its ClusterIP, others at `https://cache.neuros.is/api/`.
- **GC:** the CronJob `nix-cache/niks3-gc` runs once a day. It deletes
  each closure (a store path and everything it references) last pushed
  more than `gcOlderThan` ago (`k8s/components/apps/nix-cache/niks3.nix`).
  A pinned closure stays ([Pushing](#pushing)).
- Every client trusts niks3's key, `nixCache.publicKey`.
- Every host that pushes is a recipient of `secrets/common.yaml`
  (`.sops.yaml`): a new host is added there and the file re-wrapped with
  `sops updatekeys -y secrets/common.yaml`, else its switch is refused.

Rules:

- Only cluster nodes that run kube-proxy set `inCluster`; nothing else
  reaches a ClusterIP. Every other host reads `cache.neuros.is` with a
  netrc ([Using it](#using-it)).
- Substituters are ordered by `?priority=` (lower first): public caches
  first, the flake's cache last. A new public cache gets a priority below
  `custom.nixCache.priority`, never equal to it.
- Every host that builds or runs CUDA code, r440 included, sets
  `custom.nixCache.cuda.enable`.
- A missing or wrong netrc, or a down cache, costs only a warning: Nix
  disables the cache for 60 s and falls back to cache.nixos.org.

`$g` is Garage's command line ([k8s/apps/garage.md](k8s/apps/garage.md)).
Secret values are read straight from the cluster, never put on a command
line:

```sh
secret() { kubectl -n nix-cache get secret niks3 -o json | jq -r --arg k "$1" '.data[$k]|@base64d'; }
```

### Setting it up

After the merge, in this order:

1. **Bucket and key in Garage.** The bucket's name serves the cluster
   nodes; its alias `cache.neuros.is` serves the edge. niks3 restarts
   until this step is done.

   ```sh
   $g bucket create nix-cache
   $g bucket alias nix-cache cache.neuros.is
   $g bucket website --allow nix-cache
   ```

   Import the key `niks3` as in
   [Adding a consumer](k8s/apps/garage.md#adding-a-consumer), with the Secret
   `nix-cache/niks3` and this filter:
   `{name: "niks3", accessKeyId: (.data["s3-access-key"]|@base64d), secretAccessKey: (.data["s3-secret-key"]|@base64d)}`.
   Then:

   ```sh
   $g bucket allow --read --write --owner nix-cache --key niks3
   kubectl -n nix-cache rollout restart deploy/niks3
   ```

2. **DNS:** `cache.neuros.is` has one A record per node in
   `binaryCache.edgeNodes`, and no others
   ([public edge](k8s/apps/public-edge.md)).
3. **CI's netrc:**
   `secret ci-netrc | gh secret set NIX_CACHE_NETRC --repo charlie-horse/flake`.
4. **famine's netrc:** `sops secrets/famine.yaml`, key `nix-cache-netrc`,
   value the output of `secret famine-netrc` (pasted in the editor, never
   on a command line). PR, merge, switch famine.
5. **Cluster nodes:** switch r440, c4130 (GC first,
   [c4130.md](hosts/c4130.md#deploying-c4130)) and m2mini (with its
   `--override-input`, [m2mini.md](hosts/m2mini.md#deploy)), one at a
   time. After each: `systemctl --failed` and the
   [etcd health check](cluster.md#etcd-health-check-any-member-in-bash).
   r440's next `flake-checks` run pushes the outputs of `main`
   ([Flake outputs from main](#flake-outputs-from-main)).
6. **Check.** On a cluster node:
   `curl -s http://nix-cache.web.garage/nix-cache-info | head -1`
   → `StoreDir: /nix/store`. From anywhere, with `umask 077`:
   `secret probe-netrc > probe.netrc`;
   `curl -sI https://cache.neuros.is/nix-cache-info` → 401,
   `cache-control: private, no-store`;
   `curl -s --netrc-file probe.netrc https://cache.neuros.is/nix-cache-info`
   → `StoreDir: /nix/store`; then `shred -u probe.netrc`. On famine:
   `sudo nix store info --store https://cache.neuros.is --option netrc-file /run/secrets/nix-cache-netrc`.

### Flake outputs from main

Every 10 minutes r440 builds the flake outputs of `main` that
`hosts/r440/flake-outputs.nix` lists (`flake-checks.service` and its
timer), keeps every output of each and pushes each one to niks3 as soon
as it is built, checks first, so CI and the hosts download them. `skip` in `hosts/r440/flake-checks.nix` leaves
paths out. aarch64 outputs build on m2mini.

- Status: `systemctl status flake-checks`; log:
  `journalctl -u flake-checks`. A failed push logs `niks3 push failed`
  and does not fail the run.
- A failed check on `main` makes the service fail; it retries the same
  commit on the next run.
- To rebuild the current commit: `sudo rm /var/lib/flake-checks/last-rev`,
  then `sudo systemctl start flake-checks`.

### GitHub Actions

The workflows use `.github/actions/nix-cache`, fed by the Actions secret
`NIX_CACHE_NETRC` (the `ci` reader's netrc line). The action hard-codes the
URL and key: change them together with `cluster/definition.nix`
`binaryCache.host` and `nixCache.publicKey`.

### Pushing

With the API token in a file (`umask 077; secret api-token > token`):

```sh
nix shell github:Mic92/niks3/v1.19.0 -c \
  niks3 push --server-url https://cache.neuros.is --auth-token-path token <store path>
```

- **Pin** (keep a closure past GC): `niks3 pins create <name> <store path>`,
  or `--pin <name>` on a push of one path. `niks3 pins list` shows the
  pins; `niks3 pins delete <name>` lets GC take the closure again. Each
  takes the same `--server-url` and `--auth-token-path`.
- The token can push and delete. It is `niks3-api-token` in
  `secrets/common.yaml`, which every host reads; the copy in the Secret
  `nix-cache/niks3` changes with it.

### Using it

A cluster node sets `custom.nixCache.enable = true` and
`custom.nixCache.inCluster = true`; it needs no secret. Any other host
sets `custom.nixCache.enable = true` and gets its netrc line
([Adding or revoking a reader](#adding-or-revoking-a-reader)) as
`nix-cache-netrc` in `secrets/<host>.yaml`. By hand, with a netrc line
and the key `nixCache.publicKey`:

```sh
nix build <installable> --option extra-substituters https://cache.neuros.is \
  --option extra-trusted-public-keys <public key> --option netrc-file <netrc>
```

### Adding or revoking a reader

Readers outside the cluster need a password. The edge reads the users
from `k8s/secrets/edge/nix-cache-htpasswd.sops.yaml`, key `users`: one
htpasswd line per reader. Use bcrypt with cost 4: the edge checks the
password on every request, and a higher cost slows every download.
Traefik accepts only MD5, SHA1 or bcrypt.

- **Add:** make a password and append the line, never with the password
  on a command line:

  ```sh
  umask 077; u=<user>; f=k8s/secrets/edge/nix-cache-htpasswd.sops.yaml
  openssl rand -hex 32 | tr -d '\n' > "$u.pw"
  { sops decrypt "$f" | yq '.data.users' | base64 -d; echo; htpasswd -niB -C 4 "$u" < "$u.pw" | head -n1 | tr -d '\n'; } \
    | base64 -w0 | jq -R . | sops set --value-stdin "$f" '["data"]["users"]'
  { printf 'machine cache.neuros.is login %s password ' "$u"; cat "$u.pw"; } > "$u.netrc"
  shred -u "$u.pw"
  ```

  Give the reader `$u.netrc` (a host: `nix-cache-netrc` in its
  `secrets/<host>.yaml`, [Using it](#using-it)), then shred it. PR,
  merge; Traefik picks up the change without a restart.
- **Revoke:** drop the reader's line, then PR, merge. For CI, also delete
  the `NIX_CACHE_NETRC` secret.

  ```sh
  sops decrypt "$f" | yq '.data.users' | base64 -d | grep -v "^$u:" \
    | base64 -w0 | jq -R . | sops set --value-stdin "$f" '["data"]["users"]'
  ```
