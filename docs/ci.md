# CI

`nix flake check` builds every check the flake declares
(`parts/checks.nix`). It is the gate: a commit is good when it passes. CI
(GitHub Actions, `.github/workflows/checks.yml`) only runs
`nix flake check`, on pull requests. Pushes to `main` are not re-checked;
they only render and publish (`render.yml`). Each workflow's header comment says what it does. Jobs
use the binary cache (cache.neuros.is) through `.github/actions/nix-cache`
([build-cache.md](build-cache.md#github-actions)).

- Run `nix flake check` before every commit. The hook in `.githooks/` does
  it; enable it once per clone with `git config core.hooksPath .githooks`.
  A Claude Code cloud session skips the local run (`git commit --no-verify`)
  and relies on CI's run on the pull request
  ([CLAUDE.md](../CLAUDE.md#checks)).
- Merge a pull request only after CI's `nix flake check` passes.
- A new check goes in `parts/checks.nix` as a flake check, never as a CI
  step. It must fetch only through fixed-output derivations (builds whose
  output hash is fixed in the source) and build nothing heavier than the
  k8s render.
- A pull request that changes only files under `docs/` or `.md` files
  passes the check without running `nix flake check`. Nix code must never
  read those files.
- Nix keeps its git clones of the flake inputs in `~/.cache/nix`.
  Whenever `flake.lock` changes, `render.yml`'s `git-cache` job fetches
  every input (`nix flake prefetch-inputs`, no build or check) and saves
  that folder to the GitHub Actions cache, keyed on the lock's hash; both
  workflows restore it before running Nix.
- CI never builds a NixOS toplevel (a host's whole system); builds happen
  on r440
  ([build-cache.md](build-cache.md)).
- `nix fmt` fixes what the `format` check reports.
- After changing recipients in `.sops.yaml`, run `sops updatekeys` on every
  file the rule matches, or the `sops` check fails.
- New files must be `git add`ed before Nix can see them.
- Pin every action by full commit SHA with the tag in a comment. To bump
  one: `git ls-remote https://github.com/<owner>/<repo> refs/tags/<tag> 'refs/tags/<tag>^{}'`,
  take the `^{}` line if there is one, then run actionlint.

## Running other checks locally

```sh
actionlint                                   # from nix develop
```

To compare a host's config with what runs on it, on the host:
`nix-diff /run/current-system $(nix eval --raw /etc/nixos#nixosConfigurations.<host>.config.system.build.toplevel.drvPath)`.

## render.yml

The render is the Kubernetes manifests the flake builds from `k8s/`; Flux
(the in-cluster deployer) applies it.

- Every push to `main` builds and publishes the render; dispatching
  `render.yml` on `main` rebuilds and republishes the current render. Flux accepts only artifacts signed by this
  workflow on `main`.
- Secrets: `FLUX_WEBHOOK_TOKEN` must be the same bytes as the cluster
  Secret `flux-system/webhook-token`, no trailing newline.
  `FLUX_WEBHOOK_URL` is `https://<cluster.fluxWebhook.host>` plus the
  Receiver's `status.webhookPath`; update it whenever the token changes.
- The GHCR package `manifests` must stay public (Flux pulls it without
  credentials).

## update.yml

- The run lands the update through a pull request from the
  `update/flake-lock` branch, which it merges itself once `nix flake check`
  passes. The repository setting "Allow GitHub Actions to create and
  approve pull requests" must be on.
- A check from a dispatched run does not satisfy the ruleset's required
  `nix flake check`. When the dispatched checks.yml run passes, the job
  sets a commit status named `nix flake check` on the branch head, which
  does. Keep that status name equal to the required check's name.
- If `main` moves before the merge, the merge fails (the check must run on
  an up-to-date branch). The next run rebuilds the branch from `main`.
- A failed run leaves the pull request open; the failed run is the signal.
- When the run warns that `vllm-sm70` moved, c4130's next switch changes
  production vLLM: build it on r440 and GC c4130 first
  ([c4130.md](hosts/c4130.md)).

## pki-export-image.yml

On `main` it pushes the image and writes its digest to the job summary; pin
that digest in `k8s/components/infra/cluster-pki/export.nix`
([pki.md](pki.md#export-job-image)).

## atproto-images.yml

On `main` it pushes each ATProto service image whose Nix store path has
no `nix-<store hash>` tag in GHCR yet, one job per image, and writes each
digest to the job summary. An unchanged image is not rebuilt or pushed.
Pin the digests as in [k8s/apps/atproto.md](k8s/apps/atproto.md). The
GHCR packages must stay public (the kubelets pull without credentials).
