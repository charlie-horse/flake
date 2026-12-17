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
| [build-cache.md](build-cache.md) | Remote builds between the nodes, binary cache: harmonia on r440 for the nodes, the Nix cache on Garage (niks3) at cache.neuros.is: setup, pushing, adding and revoking a reader |
| [ci.md](ci.md) | `nix flake check` as the gate, the pre-commit hook, CI rules |
| [auth.md](auth.md) | sops-nix on the hosts, `custom.auth` (registering keys, enabling the factor, lockout recovery), desktop YubiKey |
| [pki.md](pki.md) | Cluster PKI: renewal, break-glass, offline signing, CA rotation, export job, kubelet bootstrap |
| [hosts/c4130.md](hosts/c4130.md) | Deploying c4130 |
| [hosts/c4130-vllm.md](hosts/c4130-vllm.md) | vLLM rules, running a custom model, bge-m3 embeddings, bumping vllm-sm70, kill switches |
| [hosts/m2mini.md](hosts/m2mini.md) | Deploying m2mini, vendor firmware |
| [hosts/vps.md](hosts/vps.md) | Installing nether and phoenix with nixos-anywhere, enrolling them in sops, joining them to the cluster as edge nodes |
| [hosts/famine.md](hosts/famine.md) | Deploying Famine, YubiKey, enrolling it in sops |
| [k8s/README.md](k8s/README.md) | Render, deployment, bootstrapping a fresh cluster |
| [k8s/secrets.md](k8s/secrets.md) | In-cluster sops Secrets: rotating, adding, the Flux bootstrap key |
| [k8s/apps.md](k8s/apps.md) | cert-manager, authentik, Headlamp, public edge (Traefik, Gateway API), Open WebUI, Garage, ATProto services (Tranquil PDS, Tangled knot, ATCR), Tangled spindle, LLDAP, Uptime Kuma |
