# LLDAP

Terms and the list of apps: [README.md](README.md).

LLDAP is a small LDAP user directory. Web UI:
`kubectl -n lldap port-forward svc/lldap 17170:17170`, then
http://localhost:17170, user `admin`. LDAP clients in the cluster use the
Service `lldap.lldap.svc.cluster.local` and the base DN in
`components/apps/lldap/default.nix`. Rule: give each LDAP client its own
user in the group `lldap_strict_readonly`, not the admin.

The Secret `lldap/lldap-secrets`:

- `LLDAP_LDAP_USER_PASS`: the admin password, used on the first start only.
  Read it with
  `sops decrypt --extract '["data"]["LLDAP_LDAP_USER_PASS"]' k8s/secrets/lldap/lldap-secrets.sops.yaml | base64 -d`,
  then change it in the UI. To force it back to the file's value, set
  `LLDAP_FORCE_LDAP_USER_PASS_RESET=true` for one start.
- `LLDAP_KEY_SEED`: never change it once LLDAP has started (stored
  passwords depend on it).
- `LLDAP_JWT_SECRET`: changing it logs everyone out.

New values: `openssl rand -base64 48 | tr -d "\n"`. After a change:
`kubectl -n lldap rollout restart deploy/lldap`. Removing the component
leaves `/var/lib/lldap/data` on its node; delete it by hand.
