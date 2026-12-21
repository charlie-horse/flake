# Open Terminal

Terms and the list of apps: [README.md](README.md).

Open Terminal gives the model in Open WebUI a shell and a file browser
inside its own pod. Anyone holding its API key can run any command there,
so treat the key like a root password. Inside, the terminal user installs
software with Nix (`nix shell nixpkgs#<pkg>`, `nix profile install`) or
`pip install --user`. Its files and installs are wiped whenever the pod
restarts.

Terms:

- **Tailscale OAuth client**: a credential, made in the Tailscale admin
  console, that lets a machine join the tailnet with a tag. Unlike an
  auth key it does not expire.
- **Tag**: a tailnet identity for machines (`tag:open-terminal`); the
  tailnet policy says what a tag may reach.

The Secret `open-terminal/open-terminal-secrets`:

- `OPEN_TERMINAL_API_KEY`: the key Open WebUI sends.
- `TS_AUTHKEY`: the OAuth client secret with
  `?ephemeral=true&preauthorized=true` appended. Without it the pod runs
  but stays off the tailnet.

After a change: `kubectl -n open-terminal rollout restart deploy/open-terminal`.

## Joining the tailnet

1. In the tailnet policy, add `tag:open-terminal` to `tagOwners`, and an
   `ssh` rule with `src` `tag:open-terminal`, `dst` the servers' tags and
   `users` `["admin"]`, plus a grant from `tag:open-terminal` to those
   tags on port 22. A tagged source reaches only tagged machines, so each
   target server needs a tag.
2. In the Tailscale admin console, create an OAuth client with the
   **Auth Keys** write scope and tag `tag:open-terminal`.
3. Store it as `TS_AUTHKEY`, with `?ephemeral=true&preauthorized=true`
   appended
   ([../sops-secrets.md](../sops-secrets.md#changing-a-value-rotation), typed or pasted
   form). PR, merge.
4. In the terminal: `ssh admin@<host>`.

## Connecting Open WebUI

As an Open WebUI admin:

1. Read the key:
   `kubectl -n open-terminal get secret open-terminal-secrets -o jsonpath='{.data.OPEN_TERMINAL_API_KEY}' | base64 -d`
2. **Admin Panel → Settings → Integrations → Open Terminal**: add the URL
   `http://open-terminal.open-terminal.svc.cluster.local:8000` and the
   key, then enable it.
3. In the connection's access settings, allow only the users or groups
   that may use it.

Never add it as a personal (user-level) connection: those calls come
from the browser, which can't reach the cluster address.

## Updating the image

`pkgs/images/open-terminal.nix` pins the upstream image, with one hash
per architecture (amd64, arm64). After a change merges,
`.github/workflows/atproto-images.yml` builds both, pushes one multi-arch
tag and prints its digest; pin it as `image.digest` in
`components/apps/open-terminal.nix`. A wrong hash fails that build, and
its error shows the right value.
