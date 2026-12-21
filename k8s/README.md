# k8s/ — in-cluster resources (catenix)

Every object in the cluster that is not a NixOS service is declared here as
a catenix module, rendered by `nix build .#k8s.manifests`, published by CI as
a signed OCI artifact and applied by Flux.

Docs (canonical, in `docs/k8s/`):

- [README.md](../docs/k8s/README.md): render, deployment, deferred
  components, bootstrap
- [sops-secrets.md](../docs/k8s/sops-secrets.md): the sops-encrypted Secrets in
  `secrets/` (rotation, adding one, the bootstrap key)
- [cert-manager.md](../docs/k8s/cert-manager.md): certificates
- [apps/README.md](../docs/k8s/apps/README.md): terms shared by the app
  docs; the app docs are listed in [docs/README.md](../docs/README.md)
