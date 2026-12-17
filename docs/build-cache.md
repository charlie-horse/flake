# Remote builds and binary cache

- **Remote builds:** every cluster node with a `nixBuilder` entry is a
  Nix **remote builder** (a host that runs builds for another) for the
  other such nodes, over the tailnet. Each node also builds locally; a
  node without `nixBuilder` only builds locally. Code:
  `modules/cluster/nix-builders.nix`; limits per node:
  `cluster/definition.nix` `nodes.<name>.nixBuilder`.
- **Binary cache:** r440 serves its Nix store as a binary cache (a server
  other machines download finished builds from: `hosts/r440/cache.nix`;
  clients: `custom.nixCache`; host name and port: `cluster/definition.nix`
  `binaryCache`).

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
  first, r440's cache last. A new public cache gets a priority below
  `custom.nixCache.priority`, never equal to it.
- Every host that builds or runs CUDA code, r440 included, sets
  `custom.nixCache.cuda.enable`.
- Cluster nodes set `custom.nixCache.viaTailnet`: they reach the cache at
  its node's tailnet IP, and nginx lets the nodes' tailnet IPs in without
  the netrc. Other clients go through the
  [public edge](k8s/apps.md#public-edge) with their netrc.
- r440's root disk also holds etcd's WAL: watch etcd latency during large
  pulls ([cluster.md](cluster.md#etcd-health-check-any-member-in-bash)).
- A missing or wrong netrc costs only a warning: Nix disables the cache for
  60 s and falls back to cache.nixos.org.

### Flake checks from main

r440 builds every flake check of `main` every 10 minutes
(`flake-checks.service` and its timer) and keeps the outputs, so the cache
serves them to CI.

- Status: `systemctl status flake-checks`; log:
  `journalctl -u flake-checks`.
- A failed check on `main` makes the service fail; it retries the same
  commit on the next run.
- To rebuild the current commit: `sudo rm /var/lib/flake-checks/last-rev`,
  then `sudo systemctl start flake-checks`.

### GitHub Actions

The workflows use `.github/actions/nix-cache`, fed by the Actions secret
`NIX_CACHE_NETRC` (the `ci` user's netrc line). The action hard-codes the
URL and key: change them together with `cluster/definition.nix`
`binaryCache`.

### Adding or revoking a client

A netrc (the file Nix reads the cache login from) is one line,
`machine <cache host> login <user> password <pw>`; `<cache host>` is
`binaryCache.host` in `cluster/definition.nix`.

- **Revoke:** delete the user's line from `nix-cache-htpasswd`
  (`sops secrets/r440.yaml`), PR, switch r440. For CI, also delete the
  `NIX_CACHE_NETRC` secret.
- **Add:** make a password and htpasswd line as in step 3 below, add the
  line to `nix-cache-htpasswd`, put the netrc line in the client's
  `secrets/<host>.yaml` as `nix-cache-netrc`, set
  `custom.nixCache.enable = true` on the host, PR, switch r440 and then
  the client. Add a row to [secrets.md](secrets.md).
- **Check a client:**
  `sudo nix store info --store https://cache.neuros.is --option netrc-file /run/secrets/nix-cache-netrc`.

### Setting it up

To set up the cache from scratch, in this order; switch one host at a time and run the
[etcd health check](cluster.md#etcd-health-check-any-member-in-bash)
after each server.

1. Merge the config that enables the cache. Flux (the in-cluster
   deployer) applies the edge's route to it. No host uses the
   cache until it is switched.
2. **r440:** `git pull`, switch, `systemctl --failed`, the etcd check.
   nginx answers 500 until the htpasswd exists (step 3).
3. **htpasswd on r440** (one random password per client; typed nowhere,
   never on a command line). Use SHA-512 crypt, not bcrypt: nginx checks
   the password on every request.

   ```sh
   lan="$(nix eval --raw -f /etc/nixos/cluster/definition.nix nodes.r440.lanIP):$(nix eval -f /etc/nixos/cluster/definition.nix binaryCache.port)"
   cd ~ && umask 077
   users="ci famine c4130 m2mini"
   for u in $users; do openssl rand -hex 32 > "nix-cache-$u.pw"; done
   for u in $users; do printf '%s:' "$u"; openssl passwd -6 -stdin < "nix-cache-$u.pw"; done \
     > nix-cache.htpasswd   # becomes `nix-cache-htpasswd` in secrets/r440.yaml (sops)
   for u in $users; do
     { printf 'machine cache.neuros.is login %s password ' "$u"; cat "nix-cache-$u.pw"; } > "nix-cache-$u.netrc"
   done
   sed "s/cache.neuros.is/${lan%:*}/" nix-cache-ci.netrc > lan-check.netrc
   curl -s -o /dev/null -w '%{http_code}\n' "http://$lan/nix-cache-info"                # 401
   curl -s --netrc-file lan-check.netrc "http://$lan/nix-cache-info" | head -1   # StoreDir: /nix/store
   rm lan-check.netrc
   ```

4. **DNS**: the edge's records for `cache.neuros.is`
   ([public edge](k8s/apps.md#public-edge)).
   Check: `curl -sI https://cache.neuros.is/nix-cache-info` → 401,
   `cache-control: private, no-store`;
   `curl -s --netrc-file nix-cache-ci.netrc https://cache.neuros.is/nix-cache-info`
   → `StoreDir: /nix/store`.
5. **GitHub secret** `NIX_CACHE_NETRC` = the content of
   `nix-cache-ci.netrc` (Settings → Secrets and variables → Actions, or
   `gh secret set NIX_CACHE_NETRC --repo charlie-horse/flake < nix-cache-ci.netrc`).
6. **Netrc** (c4130, m2mini, Famine): `sops secrets/<host>.yaml`, key
   `nix-cache-netrc`, value the host's line from `r440:~/nix-cache-<host>.netrc`
   (never on a command line).
7. **m2mini:** switch (with its `--override-input`), `systemctl --failed`,
   the etcd check, then the client check above.
8. **c4130:** GC first ([c4130.md](hosts/c4130.md)), switch, `systemctl --failed`, the etcd
   check, then the client check.
9. **Famine:** PR with its netrc (step 6), switch Famine.
10. On r440: `shred -u ~/nix-cache-*.pw ~/nix-cache-*.netrc`.
