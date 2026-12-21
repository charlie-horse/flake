# Garage

Terms and the list of apps: [README.md](README.md).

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

## Starting the cluster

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

## Adding a consumer

```sh
$g bucket create <bucket>
$g key create <consumer>              # prints the key ID and secret key
$g bucket allow --read --write <bucket> --key <consumer>
```

Put the key in the consumer's sops Secret ([../sops-secrets.md](../sops-secrets.md#adding-one)).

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

## Adding a node

Add it with its zone and an unused fixed `rpcIP` to `garage` in
`cluster/definition.nix`, PR, merge, then run steps 2 and 3 of
[Starting the cluster](#starting-the-cluster) for it alone. Garage copies
data to it in the background.

## Removing a node

1. `$g layout remove <node id>`, then `$g layout show` and
   `$g layout apply --version <version shown>`. Garage moves the node's
   data to the nodes that remain.
2. Wait until `$g layout history` lists only the newest layout version as
   active (the older ones are no longer draining) and `$g status` shows
   every remaining node healthy.
3. Remove the node from `garage` in `cluster/definition.nix`. PR, merge.

## Operating it

- Health: `$g status`, `$g stats`. Uptime Kuma checks each node's RPC port
  and the S3 port.
- Bucket sizes: `$g bucket info <bucket>`.
- With 3 copies, reads and writes go on while one zone is down.
