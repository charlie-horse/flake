# flake

A Nix flake that declares the NixOS hosts of the neurosis cluster and the
Kubernetes resources that Flux applies to it.

- `hosts/`: one directory per host (the VPS hosts share `hosts/vps/`)
- `modules/`: NixOS modules: `shared/`, `server/`, `cluster/`, `desktop/`
- `cluster/`: cluster data shared by the hosts and `k8s/` (nodes, CA certs)
- `k8s/`: the in-cluster resources ([k8s/README.md](k8s/README.md))
- `lib/`, `parts/`, `pkgs/`: host builders, flake outputs and checks, packages
- `secrets/`: sops-encrypted secrets ([docs/secrets.md](docs/secrets.md))
- `docs/`: how to operate it all: start at [docs/README.md](docs/README.md)

Rules for working in this repository: [CLAUDE.md](CLAUDE.md).
