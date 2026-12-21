# r440's base system: host name, locale, firewall, logins, ssh, Tailscale,
# rootless podman and the minecraft data directory.

{
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [ ./hardware-configuration.nix ];

  nixpkgs.config.allowUnfree = true;
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  networking.hostName = "r440";
  # r440's own firewall rules. Never open the cluster ports here:
  # modules/cluster opens them, to the cluster nodes only, and
  # modules/cluster/firewall.nix trusts tailscale0 on every node.
  networking.firewall = {
    enable = true;
    # minecraft (25565), and ssh on every interface.
    allowedTCPPorts = [
      25565
      22
    ];
    # tailscaled's WireGuard port, for direct (non-relayed) connections.
    allowedUDPPorts = [ 41641 ];
  };

  time.timeZone = "America/New_York";

  i18n.defaultLocale = "en_US.UTF-8";

  environment.systemPackages = with pkgs; [
    neovim
  ];

  # /etc/containers for rootless podman.
  virtualisation.containers.enable = true;

  # The minecraft server's data directory.
  systemd.tmpfiles.rules = [ "d /var/lib/minecraft/cobblemon 0750 1000 1000 -" ];

  # nix-ld lets generic Linux binaries built outside Nix, such as conda
  # tools in a user's home, run here with its default libraries.
  programs.nix-ld.enable = true;

  services.openssh.enable = true;
  # Tailscale (modules/server/tailscale.nix, which also turns on IP
  # forwarding). No tag is advertised: tag:node is set in the admin console.
  custom.server.tailscale.advertiseRoutes = [ "10.0.1.0/24" ];

  # First NixOS version installed here; never change it (see
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion).
  system.stateVersion = "26.05";
}
