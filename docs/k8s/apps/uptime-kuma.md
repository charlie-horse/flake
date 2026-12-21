# Uptime Kuma

Terms and the list of apps: [README.md](README.md).

Uptime Kuma checks every service in the cluster and on the hosts once a
minute and shows which are up. Web UI: `https://` + `cluster.uptimeKuma.host`
in `cluster/definition.nix`. Log in with authentik; only members of the
authentik group `cluster-admins` get in (provider and application
`uptime-kuma`, `components/apps/authentik/blueprints/uptime-kuma.yaml`).
Uptime Kuma's own login is off: `setup.js` turns it off at every start.

The Secret `uptime-kuma/uptime-kuma-admin` holds the Uptime Kuma user that
the first start creates. AutoKuma (the sidecar that writes the monitors
into Uptime Kuma) logs in with it. Read the password with:

```sh
sops decrypt --extract '["data"]["PASSWORD"]' k8s/secrets/uptime-kuma/uptime-kuma-admin.sops.yaml | base64 -d
```

Rule: never give the Service a route that skips authentik. Anyone who
reaches the Service directly is an admin.

- **Monitors.** `components/apps/uptime-kuma/monitors.nix` holds them all.
  A new public host or fixed-IP service in `cluster/definition.nix` gets
  its monitors on its own; anything else gets a line there. Merge, and
  AutoKuma applies the change within a minute.
- Rule: change monitors only in `monitors.nix`. AutoKuma overwrites edits
  to its monitors in the UI and deletes monitors removed from the file.
  Monitors made in the UI (not tagged `AutoKuma`) are left alone.
- Notifications and status pages are set up in the UI; they live in the
  database on the node-local volume, not in git.
- Removing the component leaves `/var/lib/uptime-kuma` on its node; delete
  it by hand.
