# neurosis cluster: operations

Procedures for the Kubernetes cluster the servers form. The nodes and
their roles are in `cluster/definition.nix`, the host side in
`modules/cluster/`, and everything inside the cluster in `k8s/`, which Flux
(the in-cluster tool that applies the rendered manifests) deploys
([k8s/README.md](k8s/README.md)). Every secret: [secrets.md](secrets.md).
Getting onto a host: [CLAUDE.md](../CLAUDE.md#access).

## Changing a host

1. Branch → PR → CI ([ci.md](ci.md)) → merge.
2. On the host, as admin:
   `cd /etc/nixos && git pull && sudo nixos-rebuild switch --flake /etc/nixos#<host>`.
   c4130 and m2mini have their own deploy steps:
   [hosts/c4130.md](hosts/c4130.md#deploying-c4130),
   [hosts/m2mini.md](hosts/m2mini.md#deploy).
3. Switch one host at a time. After each, read `systemctl --failed`
   (`switch` exits with status 4 when a unit failed) and run the etcd check
   below. Never take two etcd members down together.

Rules for `/etc/nixos` (no edits, no `nix flake update`, no git as root):
[CLAUDE.md](../CLAUDE.md#access). If a root-run git left root-owned files
there, a switch or reboot gives the tree back to admin. Builds are shared
between the nodes ([build-cache.md](build-cache.md#remote-builds)).

### Files in a host directory

Every `hosts/<host>/` directory follows one layout:

| File | Holds |
| --- | --- |
| `default.nix` | A header comment and the import list |
| `configuration.nix` | The base system |
| `hardware-configuration.nix` | Disks, boot loader, kernel modules |
| `nix.nix` | Nix daemon settings: substituters, memory caps |
| `<service>.nix` | One flat file per service |

Don't reorder an existing import list: list options (such as firewall
ports) merge in module order. `hosts/famine/default.nix` merges its files
with `mkMerge` in place of `imports`; keep it that way.

### etcd health check (any member, in bash)

etcd is the database that stores the cluster state; each node with the
`etcd` role runs one member.

```sh
D=/run/secrets/pki; n=$(hostname); C=$D/etcd-server-$n
E="sudo etcdctl --endpoints=https://$n:2379 \
   --cacert=/etc/kubernetes/pki/etcd-ca.pem --cert=$C.pem --key=$C-key.pem"
$E endpoint health --cluster -w table     # every member true
$E endpoint status --cluster -w table     # 1 leader, raft index moving
$E member list -w table                   # the etcd nodes of cluster/definition.nix
sudo journalctl -u etcd --since -5min | grep -iE 'x509|tls|handshake'   # empty
```

`$E snapshot save <file>` works as is: it takes exactly one endpoint.

## Adding a node

A node's certificates must be in git before its host can join, and the
cluster issues them only for nodes in `cluster/definition.nix`. So a node
joins in two PRs:

1. **Declare it.** Give the host a directory `hosts/<node>/` (a VPS uses
   the shared `hosts/vps/` instead, named as its `path` in `nodeArgs` in
   `parts/hosts.nix`: [hosts/vps.md](hosts/vps.md)), and enroll it in sops
   ([auth.md](auth.md#sops-nix-on-the-hosts)). Add it to `nodes` in
   `cluster/definition.nix` with its `system`, `rollout.stage = "none"`
   (the host runs nothing of the cluster yet), its `tailnetIP`
   (`tailscale ip -4` on the host) and `sshHostKey`
   (`/etc/ssh/ssh_host_ed25519_key.pub` on the host). The flake builds one
   host for each entry of `nodes`. Add a `.sops.yaml` rule for
   `secrets/pki/<node>.yaml` (the admins and the host), next to the
   others. PR, merge. cert-manager issues the node's certificates.
2. **Bring its certificates.** Run the export job
   ([pki.md](pki.md#export-job)) and merge its PR, which adds
   `secrets/pki/<node>.yaml`.
3. **Join.** Set `rollout.stage` to the stage the node should run
   (`"full"` for a worker). PR, merge, switch the host
   ([Changing a host](#changing-a-host)).
   A worker-only node with `certs = "bootstrap"` skips the `.sops.yaml`
   rule and step 2, and joins as in
   [pki.md, Kubelet bootstrap](pki.md#kubelet-bootstrap).
4. **Check:** `kubectl get node <node> -o wide` shows it Ready with its
   INTERNAL-IP, and `kubectl -n kube-flannel get pods -o wide` a Running
   flannel pod on it.

Rules:

- Removing a node from `nodes` in `cluster/definition.nix` removes its
  host from the flake's outputs. A server that is not a cluster node goes
  in `extraServers` in `parts/hosts.nix`.
- A node with no `lanIP` has no LAN: its INTERNAL-IP is its tailnet IP,
  it reaches the API by the Tailscale Service, never the VIP, and it takes
  no part in keepalived. As a control plane, it serves the API on the
  tailnet only. It needs the pod network on
  the tailnet ([below](#changing-the-pod-network-transport)) and the
  tailnet policy in [Tailscale](#tailscale-service-for-the-api-svckube-api).
- A node without `nixBuilder` takes no part in remote builds
  ([build-cache.md](build-cache.md#remote-builds)).

### Adding or removing an etcd member

etcd changes membership one member at a time, and the cluster keeps a
majority of voters up throughout. Run `$E` from the
[health check](#etcd-health-check-any-member-in-bash) on a current member.

**Add** (`<node>` has certs for the `etcd` role):

1. `$E member add <node> --peer-urls=https://<node>:2380 --learner`.
   A **learner** copies the data but does not vote yet.
2. Give the node the `etcd` role with `rollout.stage = "etcd"`. PR,
   merge, switch the node. Its etcd starts with
   `etcdInitialClusterState = "existing"` and joins.
3. `$E member list -w table` shows it started as a learner. When
   `$E endpoint status --cluster -w table` shows its raft index equal to
   the others', run `$E member promote <member id>`.
4. Raise its `rollout.stage` as needed. PR, merge, switch.

**Remove:**

1. If the node is the leader (`endpoint status`), run
   `$E move-leader <id of another member>`.
2. `$E member remove <member id>`.
3. Take `etcd` (and `controlPlane`) out of its roles. PR, merge, switch
   it. Then move its data dir aside:
   `sudo mv /var/lib/etcd /var/lib/etcd.removed`.

Rule: to replace a member, add the new one first, then remove the old one
right after the promote.

## Changing the pod network transport

flannel (the pod network) carries traffic between pods on different nodes
in VXLAN packets, over the LAN or the tailnet (`transport` in
`k8s/components/infra/flannel.nix`). A change moves every node's flannel
address and MTU (largest packet size); pods started before it keep the old
MTU and lose large packets to other nodes. Before switching to the
tailnet, the tailnet policy must let every node reach every other
([Tailscale](#tailscale-service-for-the-api-svckube-api)).

1. PR, merge. Flux rolls the flannel DaemonSet; wait for
   `kubectl -n kube-flannel rollout status ds/kube-flannel-ds`.
2. On each node, `ip -d link show flannel.1` shows the new `local`
   address and MTU (1230 on the tailnet).
3. One node at a time: `kubectl drain <node> --ignore-daemonsets
   --delete-emptydir-data`, reboot the host, `kubectl uncordon <node>`,
   then run the etcd check above. Every pod restarts with the new MTU.

## Changing something in the cluster

1. Edit `k8s/` (or `cluster/definition.nix`) on a branch and open a PR. CI
   renders it as part of `nix flake check`.
2. Merge. CI on `main` publishes the render and Flux applies it
   ([ci.md](ci.md#renderyml), [k8s/README.md](k8s/README.md#deployment)).

Check or force it with your OIDC kubeconfig or, on a node, the break-glass
one ([Kubernetes API access](#kubernetes-api-access)):

```sh
F="nix shell nixpkgs#fluxcd -c flux"                                # OIDC
F="sudo $(nix build --no-link --print-out-paths nixpkgs#fluxcd)/bin/flux --kubeconfig /etc/kubernetes/admin.kubeconfig"   # break-glass
$F get sources oci                    # Ready, SourceVerified
$F reconcile kustomization flux-system --with-source
$F get kustomizations                 # all Ready
```

## Kubernetes API access

A kubeconfig is the file that tells `kubectl` which API server to use and
how to log in.

- **Break-glass** (admin access that works without the login service): on
  any node, `sudo kubectl --kubeconfig /etc/kubernetes/admin.kubeconfig …`
  ([pki.md](pki.md#break-glass)).
- **People:** OIDC (single sign-on) through authentik, with kubectl and
  kubelogin, or Headlamp ([k8s/apps/headlamp.md](k8s/apps/headlamp.md)).
- **kubeconfig server:** on the LAN, the API's virtual IP (`vip`); from the
  tailnet, the Tailscale Service
  `https://<apiserverTailscaleService>.<domain>:<apiserverPort>`. All values
  are in `cluster/definition.nix`. Set it with
  `kubectl config set-cluster <name> --server=<url>`.

## Tailscale

The servers' Tailscale settings are in `modules/server/tailscale.nix` and
`custom.server.tailscale.*` per host. Rules:

- Never set `ssh` to false: it locks everyone out of the hosts.
- Keep the flags equal to the live prefs (`tailscale debug prefs`),
  `advertiseTags` included. A mismatch changes routing or SSH at the next
  switch.
- A hand-made `tailscale set` is undone by the next boot or switch: change
  the Nix instead.

**Reinstall:** in the Tailscale admin console, generate an auth key that is
pre-approved, non-ephemeral and tagged `tag:node`. On the new host (never
put the key in git, the Nix store or a command line):

```sh
sudo install -d -m 0700 /var/lib/tailscale
sudo sh -c 'umask 077; cat > /var/lib/tailscale/authkey'   # paste, ^D
```

Switch, then delete the file once the node shows up. Without the file,
`tailscaled-autoconnect` does nothing.

### Tailscale Service for the API (`svc:kube-api`)

A Tailscale Service is one tailnet name that forwards to every host that
advertises it. Declared in `modules/cluster/tailscale-service.nix`. The
nodes advertise it, unapproved, until this admin-console setup is done
(once per tailnet):

1. Services → Advertise → Define a Service: name `kube-api`, endpoint
   `tcp:6443`, description "neurosis Kubernetes API".
2. Policy file: approve tag:node hosts automatically, let the admins
   reach it (set `src` to who may use kubectl), and let the nodes reach
   it and each other (the pod network, the kubelets and the API run over
   the tailnet):

   ```jsonc
   "tagOwners": {
     "tag:node": ["autogroup:admin"],
   },
   "autoApprovers": {
     "services": {
       "svc:kube-api": ["tag:node"],
     },
   },
   "grants": [
     { "src": ["autogroup:admin"], "dst": ["svc:kube-api"], "ip": ["tcp:6443"] },
     { "src": ["tag:node"], "dst": ["svc:kube-api"], "ip": ["tcp:6443"] },
     { "src": ["tag:node"], "dst": ["tag:node"], "ip": ["*"] },
   ],
   ```

   Without `autoApprovers`, approve each host by hand on the service's page
   (Service hosts → Approve).

Linux clients older than Tailscale 1.94 need `--accept-routes` to reach it.
The Service also sends traffic to an apiserver that runs but is not ready.

Check (read-only), on a node and from a client:

```sh
tailscale serve status --json        # Services."svc:kube-api".TCP."6443"
tailscale debug prefs | jq .AdvertiseServices   # ["svc:kube-api"]
kubectl --server=https://kube-api.<domain>:6443 get --raw /readyz
```

After a change to `apiserverExtraSANs`, cert-manager (the in-cluster
certificate issuer) reissues the `apiserver-<node>` Certificates. Run the
export job ([pki.md](pki.md#export-job)), merge its PR and switch the hosts.
Check each with `curl -skf https://127.0.0.1:6443/readyz` (`-f` makes curl
fail on the HTTP 500 a not-ready apiserver returns).
