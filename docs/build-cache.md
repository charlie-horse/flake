# Remote builds and binary cache

- **Remote builds:** every cluster node with a `nixBuilder` entry is a
  Nix **remote builder** (a host that runs builds for another) for the
  other such nodes, over the tailnet. Each node also builds locally; a
  node without `nixBuilder` only builds locally. Code:
  `modules/cluster/nix-builders.nix`; limits per node:
  `cluster/definition.nix` `nodes.<name>.nixBuilder`.
- **Binary cache** (a server other machines download finished builds
  from): `cache.neuros.is` (`cluster/definition.nix` `binaryCache.host`)
  is the Nix cache on Garage ([below](#nix-cache-on-garage-niks3)),
  public through the edge. harmonia on r440 (`hosts/r440/cache.nix`)
  serves r440's own store to the cluster nodes over the tailnet. Clients:
  `custom.nixCache`; every client trusts both signing keys
  (`binaryCache.publicKey`, `nixCache.publicKey`).

The secrets are listed in [secrets.md](secrets.md).

## Remote builds

Nix sends a build to another node when that node has a free slot
(`maxJobs`) and builds for the derivation's system. Among free nodes it
picks the highest `speedFactor`. When none is free, it builds locally.
Any user that may use Nix on a node gets this, admin included; no sudo.

- Keep `maxJobs × cores` of a node within its nix-daemon memory cap
  (`hosts/r440/memory.nix`, `hosts/c4130/nix.nix`). A build that hits
  the cap fails with an OOM kill; retry it.
- The build user `nixremote` must stay in `trusted-users` on every node.
- A node with its own `nix.settings.allowed-users` list adds `nixremote`
  to it (`hosts/m2mini/nix.nix`).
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

- Substituters are ordered by `?priority=` (lower first): public caches
  first, the flake's cache last. A new public cache gets a priority below
  `custom.nixCache.priority`, never equal to it.
- Every host that builds or runs CUDA code, r440 included, sets
  `custom.nixCache.cuda.enable`.
- Cluster nodes set `custom.nixCache.viaTailnet`: they reach harmonia at
  its node's tailnet IP, and nginx lets the nodes' tailnet IPs in without
  the netrc. Other clients (Famine, CI) read `cache.neuros.is` with their
  netrc.
- r440's root disk also holds etcd's WAL: watch etcd latency during large
  pulls ([cluster.md](cluster.md#etcd-health-check-any-member-in-bash)).
- A missing or wrong netrc costs only a warning: Nix disables the cache for
  60 s and falls back to cache.nixos.org.

### Flake checks from main

r440 builds every flake check of `main` every 10 minutes
(`flake-checks.service` and its timer), keeps the outputs, so harmonia
serves them to the cluster nodes, and pushes them to niks3, so
`cache.neuros.is` serves them to CI.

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
URL and keys: change them together with `cluster/definition.nix`
`binaryCache.host`, `binaryCache.publicKey` and `nixCache.publicKey`.

### harmonia on r440

harmonia serves only the cluster nodes, over the tailnet. Its nginx
also takes a password (`nix-cache-htpasswd` in `secrets/r440.yaml`,
SHA-512 crypt). Each cluster node still has a `nix-cache-netrc` in its
`secrets/<host>.yaml`, which `custom.nixCache` reads. A reader off the
tailnet is a reader of the Nix cache on Garage
([Adding or revoking a reader](#adding-or-revoking-a-reader)).

- **Check a node**, on that node:
  `curl -s "http://$(nix eval --raw -f /etc/nixos/cluster/definition.nix nodes.r440.tailnetIP):$(nix eval -f /etc/nixos/cluster/definition.nix binaryCache.port)/nix-cache-info" | head -1`
  → `StoreDir: /nix/store`.

To set it up from scratch, in this order; switch one host at a time and
run the [etcd health check](cluster.md#etcd-health-check-any-member-in-bash)
after each server.

1. Merge the config that enables the cache.
2. **r440:** `git pull`, switch, `systemctl --failed`, the etcd check.
   nginx answers 500 until the htpasswd exists (step 3).
3. **htpasswd and netrc on r440** (one random password per node; typed
   nowhere, never on a command line):

   ```sh
   cd ~ && umask 077
   users="c4130 m2mini"
   for u in $users; do openssl rand -hex 32 > "nix-cache-$u.pw"; done
   for u in $users; do printf '%s:' "$u"; openssl passwd -6 -stdin < "nix-cache-$u.pw"; done \
     > nix-cache.htpasswd   # becomes `nix-cache-htpasswd` in secrets/r440.yaml (sops)
   for u in $users; do
     { printf 'machine cache.neuros.is login %s password ' "$u"; cat "nix-cache-$u.pw"; } > "nix-cache-$u.netrc"
   done
   ```

4. **Netrc** (c4130, m2mini): `sops secrets/<host>.yaml`, key
   `nix-cache-netrc`, value the host's line from `r440:~/nix-cache-<host>.netrc`
   (never on a command line).
5. **m2mini:** switch (with its `--override-input`), `systemctl --failed`,
   the etcd check, then the node check above.
6. **c4130:** GC first ([c4130.md](hosts/c4130.md)), switch, `systemctl --failed`, the etcd
   check, then the node check.
7. On r440: `shred -u ~/nix-cache-*.pw ~/nix-cache-*.netrc ~/nix-cache.htpasswd`.

## Nix cache on Garage (niks3)

niks3 is a server that uploads Nix store paths to an S3 bucket, signs
them and deletes old ones. Code: `k8s/components/apps/nix-cache/`;
bucket: `cluster/definition.nix` `nixCache`; routes:
`k8s/components/apps/public-routes.nix` `binaryCache`.

- **Read:** a reader asks `https://cache.neuros.is`. The edge checks its
  password and sends the request to Garage's website endpoint (the
  Service `garage/garage-web`), which serves the bucket as plain files.
  The Garage on the same edge node answers.
- **Upload:** a pusher asks niks3 (`https://cache.neuros.is/api/`, or
  niks3's ClusterIP inside the cluster) which paths are missing, uploads
  them to `https://cache.neuros.is/nix-cache/` (Garage's S3 API) with
  short-lived signed URLs, and niks3 signs them. niks3 checks the API
  token and Garage the signatures; the edge asks no password there.
- **GC:** the CronJob `nix-cache/niks3-gc` deletes, once a day, paths
  older than `gcOlderThan` in `k8s/components/apps/nix-cache/niks3.nix`.

`$g` is Garage's command line ([k8s/apps.md](k8s/apps.md#garage)).
Secret values are read straight from the cluster, never put on a command
line:

```sh
secret() { kubectl -n nix-cache get secret niks3 -o json | jq -r --arg k "$1" '.data[$k]|@base64d'; }
```

### Bringing it up

After the merge, in this order:

1. Bucket and key in Garage. The website endpoint picks the bucket by the
   request's host name, so the bucket gets the cache's host name as a
   global alias. niks3 restarts until this step is done.

   ```sh
   $g bucket create nix-cache
   $g bucket alias nix-cache cache.neuros.is
   $g bucket website --allow nix-cache
   ```

   Import the key `niks3` as in
   [Adding a consumer](k8s/apps.md#adding-a-consumer), with the Secret
   `nix-cache/niks3` and this filter:
   `{name: "niks3", accessKeyId: (.data["s3-access-key"]|@base64d), secretAccessKey: (.data["s3-secret-key"]|@base64d)}`.
   Then:

   ```sh
   $g bucket allow --read --write --owner nix-cache --key niks3
   kubectl -n nix-cache rollout restart deploy/niks3
   ```

2. **CI's netrc:**
   `secret ci-netrc | gh secret set NIX_CACHE_NETRC --repo charlie-horse/flake`.
3. **Famine's netrc:** `sops secrets/famine.yaml`, key `nix-cache-netrc`,
   value the output of `secret famine-netrc` (pasted in the editor, never
   on a command line). PR, merge, switch Famine.
4. **r440:** switch. Its next `flake-checks` run pushes the checks of
   `main` ([Flake checks from main](#flake-checks-from-main)).
5. Check, with `umask 077`:
   `secret probe-netrc > probe.netrc`;
   `curl -sI https://cache.neuros.is/nix-cache-info` → 401,
   `cache-control: private, no-store`;
   `curl -s --netrc-file probe.netrc https://cache.neuros.is/nix-cache-info`
   → `StoreDir: /nix/store`; then `shred -u probe.netrc`. On Famine:
   `sudo nix store info --store https://cache.neuros.is --option netrc-file /run/secrets/nix-cache-netrc`.

### Pushing

With the API token in a file (`umask 077; secret api-token > token`):

```sh
nix shell github:Mic92/niks3/v1.19.0 -c \
  niks3 push --server-url https://cache.neuros.is --auth-token-path token <store path>
```

The token can push and delete: give it only to trusted pushers. r440
holds it as `niks3-api-token` in `secrets/niks3.yaml`; both copies change
together.

### Using it

A host off the tailnet sets `custom.nixCache.enable = true` and gets its
netrc line as `nix-cache-netrc` in `secrets/<host>.yaml`. By hand, with a
netrc line `machine cache.neuros.is login <user> password <pw>` and the
key `nixCache.publicKey`:

```sh
nix build <installable> --option extra-substituters https://cache.neuros.is \
  --option extra-trusted-public-keys <public key> --option netrc-file <netrc>
```

### Adding or revoking a reader

The edge reads the users from `k8s/secrets/edge/nix-cache-htpasswd.sops.yaml`,
key `users`: one htpasswd line per reader. Use bcrypt with cost 4: the
edge checks the password on every request, and a higher cost slows every
download. Traefik accepts only MD5, SHA1 or bcrypt.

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
