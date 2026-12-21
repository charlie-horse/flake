# Baseline for every server host built with lib.system.<system>.mkServer.
# lib/mkServer.nix sets networking.hostName and nixpkgs.hostPlatform.
{ lib, pkgs, ... }:
{
  # Tailscale prefs and autoconnect; per-host values (routes, tags) are
  # custom.server.tailscale.* in each host's configuration.nix.
  imports = [
    ./tailscale.nix
    # The flake's binary cache as a substituter (custom.nixCache.*).
    # Shared with the desktops (modules/shared).
    ../shared/nix-cache.nix
    # sops-nix (secrets/<host>.yaml, secrets/common.yaml) and the admin
    # account (wheel). The desktops get both through modules/shared, plus
    # their own user (modules/desktop/system/user.nix). Host-specific admin
    # settings live in the host's directory.
    ../shared/sops.nix
    ../shared/admin.nix
    # Authentication policy (sshd keys only, sudo, polkit, console; the
    # hardware factor): one module for every host, docs/auth.md.
    ../shared/auth
    # pcscd, sops and age-plugin-yubikey for editing sops files with the
    # YubiKey, shared with the desktops.
    ../shared/yubikey-tools.nix
    # The ssh client (cluster Host block, known host keys), shared with the
    # desktops.
    ../shared/ssh.nix
    # Neovim with the flake's config (custom.neovim.*, default off), shared
    # with the desktops.
    ../shared/neovim
  ];

  # No local ssh-agent: ssh and sudo (pam_rssh) must use the agent
  # forwarded from the client, and a local agent would shadow it.
  programs.ssh.startAgent = false;

  # nixpkgs' newest Nix, the same release line as the desktops.
  nix.package = pkgs.nixVersions.latest;
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # The desktops set the same pair in modules/desktop/system/localization.nix.
  time.timeZone = lib.mkDefault "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";

  environment.systemPackages = [
    # /etc/nixos is a checkout of this flake on the servers.
    pkgs.git
  ];

  # Re-owns all of /etc/nixos (the git checkout of this flake) to
  # admin:users at every boot and switch; git refuses a repository owned
  # by another user. `Z` changes symlinks themselves, never their targets;
  # `-` leaves modes alone. Does nothing if /etc/nixos is missing.
  systemd.tmpfiles.settings."10-etc-nixos"."/etc/nixos".Z = {
    user = "admin";
    group = "users";
    mode = "-";
  };
}
