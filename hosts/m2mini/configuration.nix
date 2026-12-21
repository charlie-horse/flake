{ lib, ... }:
{
  # The apple-silicon module is imported by the flake
  # (inputs.apple-silicon-m2mini); peripheral firmware: ./firmware.nix.
  hardware.asahi = {
    enable = true;
    avd.enable = false;
  };

  networking.hostName = "m2mini";
  networking.networkmanager.enable = false;

  time.timeZone = lib.mkDefault "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";

  # Never put a plaintext `password = ...` here.
  users.users.admin.extraGroups = [ "dialout" ];

  services.openssh.enable = true;
  networking.firewall.allowedTCPPorts = [
    22
  ];

  # Tailscale (modules/server/tailscale.nix, which also turns on IP
  # forwarding). No tag is advertised: tag:node is set in the admin console.
  custom.server.tailscale.advertiseRoutes = [ "10.0.0.0/16" ];

  system.stateVersion = "26.05";
}
