# YubiKey smart-card support on every host (servers import this from
# modules/server, the desktops get it with modules/ wholesale):
#
#   pcscd                the smart-card daemon (PC/SC), with the CCID driver
#   sops, age-plugin-yubikey, ykman   on PATH for every user
#   SOPS_AGE_KEY_CMD     sops asks the plugged-in YubiKey for its identity,
#                        so no keys.txt stub is needed; other age keys
#                        (SOPS_AGE_KEY_FILE) still work
#
# Where polkit runs (desktops), wheel may use the card from SSH sessions
# too; without polkit, pcscd serves every local user.
# Usage: docs/secrets.md#editing-a-sops-file-with-the-yubikey
{ lib, pkgs, ... }:
{
  services.pcscd.enable = true;

  environment.systemPackages = [
    pkgs.sops
    pkgs.age-plugin-yubikey
    pkgs.yubikey-manager
  ];

  environment.variables.SOPS_AGE_KEY_CMD = "${lib.getExe pkgs.age-plugin-yubikey} --identity";

  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if ((action.id == "org.debian.pcsc-lite.access_pcsc" ||
           action.id == "org.debian.pcsc-lite.access_card") &&
          subject.isInGroup("wheel")) {
        return polkit.Result.YES;
      }
    });
  '';
}
