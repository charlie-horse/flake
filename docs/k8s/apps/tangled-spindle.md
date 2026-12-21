# Tangled spindle

Terms and the list of apps: [README.md](README.md).

The CI runner for repositories on the knot: `components/apps/tangled-spindle.nix`,
namespace `tangled-spindle`, image `pkgs/images/tangled-spindle.nix`
(deployed like the [ATProto images](atproto.md)). It runs as two
roles of the same image:

| Role | What it does | Where it runs |
| --- | --- | --- |
| Mill (`deploy/tangled-spindle-mill`) | Serves `spindle.neuros.is`, holds the signing key and the database (allow-list, repository secrets, quotas), and hands each job to an executor. | Any amd64 workload node, preferring one without a GPU. Not privileged. |
| Executor (`deploy/tangled-spindle-executor-<node>`) | Runs workflows in QEMU microVMs (small virtual machines). Connects to the mill at `wss://spindle.neuros.is/mill`, through the public edge, with its own token. | The node it is named after; the nodes and their job slots are `executors` in the component. Privileged. |

State:

- The mill's database is copied continuously to the [Garage](garage.md)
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

## Going live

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

2. Write the mill's Secret ([../sops-secrets.md](../sops-secrets.md#adding-one)) with the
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

## Adding an executor

1. Add the node to `executors` in the component.
2. Make its token on the mill and register it:

   ```sh
   m="kubectl -n tangled-spindle exec -i deploy/tangled-spindle-mill --"
   t=$($m spindle mill executor token generate)
   $m sh -c 'cat > /tmp/t && spindle mill executor add <node> --label kvm --token-file /tmp/t; rm /tmp/t' <<<"$t"
   ```

3. Add the token as `token-<node>` to the executors' Secret, with
   `sops k8s/secrets/tangled-spindle/tangled-spindle-executors.sops.yaml`
   ([secrets.md](../../secrets.md#editing-a-sops-file-with-the-yubikey)), or
   create the file the way step 2 of Going live does, with
   `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` and the tokens. Unset `t`.
   PR, merge.

## Operating it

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
  copied across zones by [Garage](garage.md).
