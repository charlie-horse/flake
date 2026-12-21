# Docs

This folder holds the procedures and rules for operating this flake (the
Nix repo that declares the hosts and the in-cluster resources). What runs
where and how it is configured: read the Nix source. Rules for these docs:
[CLAUDE.md](../CLAUDE.md#documentation-policy). Host access (Tailscale, SSH,
sudo): [CLAUDE.md](../CLAUDE.md#access).

Tools: `nix develop` (the dev shell; or direnv with `.envrc`) has every
tool these procedures use, except the root-CA tools in `ca-ceremony-tools`
([pki.md](pki.md)). On a host, use the `nix shell` lines given.

| Doc | Procedures for |
| --- | --- |
| [cluster.md](cluster.md) | Changing a host, etcd health check, adding a node, changing the pod network transport, changing something in the cluster, Kubernetes API access, Tailscale |
| [secrets.md](secrets.md) | Where each secret lives and how to change it |
| [build-cache.md](build-cache.md) | Remote builds between the nodes; the binary cache (niks3 on Garage): setup, pushing, pins, adding and revoking a reader |
| [ci.md](ci.md) | `nix flake check` as the gate, CI rules, running other checks locally, the workflows (commit rules: [CLAUDE.md](../CLAUDE.md#checks)) |
| [auth.md](auth.md) | sops-nix on the hosts, enrolling a host in sops, `custom.auth` (registering keys, enabling the factor, lockout recovery) |
| [pki.md](pki.md) | Cluster PKI: renewal, break-glass, offline signing, CA rotation, export job, kubelet bootstrap |
| [hosts/c4130.md](hosts/c4130.md) | Deploying c4130 |
| [hosts/c4130-vllm.md](hosts/c4130-vllm.md) | vLLM rules, running a custom model, bge-m3 embeddings, bumping vllm-sm70, kill switches |
| [hosts/m2mini.md](hosts/m2mini.md) | Deploying m2mini, vendor firmware |
| [hosts/vps.md](hosts/vps.md) | The VPS hosts' shared directory and per-host settings, installing them with nixos-anywhere, enrolling them in sops, joining them to the cluster as edge nodes |
| [hosts/famine.md](hosts/famine.md) | Deploying famine, the desktop YubiKey (pam_u2f), enrolling it in sops |
| [k8s/README.md](k8s/README.md) | Render, deployment, bootstrapping a fresh cluster |
| [k8s/sops-secrets.md](k8s/sops-secrets.md) | In-cluster sops Secrets: rotating, adding, the Flux bootstrap key |
| [k8s/cert-manager.md](k8s/cert-manager.md) | Requesting a certificate, Let's Encrypt certificates, the Cloudflare API token, renewing the intermediate |
| [k8s/apps/README.md](k8s/apps/README.md) | Terms shared by the app docs below |
| [k8s/apps/authentik.md](k8s/apps/authentik.md) | authentik: its Secret, cluster login (kube-apiserver OIDC), automation login (service accounts) |
| [k8s/apps/headlamp.md](k8s/apps/headlamp.md) | Headlamp and its Secret |
| [k8s/apps/edge.md](k8s/apps/edge.md) | Public edge (Traefik, Gateway API), DNS for public names |
| [k8s/apps/open-webui.md](k8s/apps/open-webui.md) | Open WebUI |
| [k8s/apps/open-terminal.md](k8s/apps/open-terminal.md) | Open Terminal: joining the tailnet, connecting Open WebUI, updating the image |
| [k8s/apps/garage.md](k8s/apps/garage.md) | Garage: starting the cluster, adding a consumer, adding or removing a node, operating it |
| [k8s/apps/atproto.md](k8s/apps/atproto.md) | ATProto services: Tranquil PDS, Tangled knot, ATCR, their images |
| [k8s/apps/tangled-spindle.md](k8s/apps/tangled-spindle.md) | Tangled spindle: going live, adding an executor, operating it |
| [k8s/apps/lldap.md](k8s/apps/lldap.md) | LLDAP |
| [k8s/apps/uptime-kuma.md](k8s/apps/uptime-kuma.md) | Uptime Kuma |
