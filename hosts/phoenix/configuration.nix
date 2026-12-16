# phoenix's base system: Nix settings, locale, logins, network and
# Tailscale.
{ pkgs, ... }:
{
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";

  # One NIC, IPv4 by DHCP from the provider.
  networking.useDHCP = true;

  # tailscaled's WireGuard port allows direct (non-relayed) tailnet
  # connections. modules/cluster/firewall.nix opens the edge ports.
  networking.firewall = {
    enable = true;
    allowedUDPPorts = [ 41641 ];
  };

  # No sshd: Traefik owns port 22 here. Tailscale SSH
  # (modules/server/tailscale.nix) is the way in; the host key (the sops
  # identity) comes from modules/system/sops.nix.
  services.openssh.enable = false;

  # admin (modules/system/admin.nix) is the only login.
  custom.server.legacyCharlie.enable = false;

  environment.systemPackages = [ pkgs.neovim ];

  # First NixOS version installed here; never change it (see
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion).
  system.stateVersion = "26.05";
}
