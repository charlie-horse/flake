# famine

famine is the desktop workstation (`hosts/famine/`). sops is the tool that
keeps secrets encrypted in git (`secrets/`); a host can read a file only if
it is one of the file's recipients in `.sops.yaml`.

## Deploy

On famine, from its checkout: `sudo nixos-rebuild switch --flake .#famine`.

**Never switch famine to a sops generation before it is
[enrolled](#enrolling-famine-in-sops) and the decryption check passes on
famine.** Users are not mutable and root is locked, so a famine that
can't decrypt `secrets/common.yaml` and `secrets/famine.yaml` boots with
no usable password for admin or charlie. To recover, pick an older
generation in the boot menu.

## YubiKey

`custom.yubikey.enable` turns on pam_u2f (YubiKey touch) for login and
sudo. To enable it:

1. At famine, with the YubiKey 5 plugged in, run
   `pamu2fcfg -o pam://sortofasian -i pam://sortofasian`. It prints one
   line; the format is in the comments of
   `modules/desktop/system/yubikey.nix`.
2. Add the output to `secrets/famine.yaml` as `pam-yubikeys`
   (`sops secrets/famine.yaml`). Evaluation fails without it.
3. Set `custom.yubikey.enable = true` in `hosts/famine/configuration.nix`,
   then PR, merge, switch.

ssh and git signing need no secret: they use the `ssh:admin` key from the
agent (`ssh-keygen -K` + `ssh-add` where the YubiKey is plugged in). PAM
behaviour: [auth.md](../auth.md) (`custom.auth.desktopU2f`).

## Enrolling famine in sops

To read charlie's password, anywhere the YubiKey is plugged in (needs the
PIV PIN and a touch):
`sops -d --extract '["charlie-password"]' secrets/famine.yaml`

### Procedure

Follow [Enrolling a host](../auth.md#enrolling-a-host), with these
famine steps:

- Make the host key and print its recipient on famine while it still runs
  a pre-sops generation.
- famine reads `secrets/common.yaml` and `secrets/famine.yaml`: add
  `*famine` to both rules and re-wrap both files. The `secrets/famine.yaml`
  rule becomes `[*admin_yubikey, *admin_backup, *famine]`.
- Run the decryption check on famine, for both files, before merging.
- Optional, in the same PR, with the YubiKey 5 at famine:
  [YubiKey](#yubikey).
- After the merge, on famine: `sudo nixos-rebuild switch --flake .#famine`.
  Log in as charlie with the `charlie-password` secret; use `admin` for
  sudo (charlie is not in wheel).
