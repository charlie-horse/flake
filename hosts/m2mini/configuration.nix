{ ... }:
{
  # The apple-silicon module is imported by the flake
  # (inputs.apple-silicon-m2mini); peripheral firmware: ./firmware.nix.
  hardware.asahi = {
    enable = true;
    avd.enable = false;
  };

  networking.networkmanager.enable = false;

  # Never put a plaintext `password = ...` here.
  users.users.admin.extraGroups = [ "dialout" ];

  services.openssh.enable = true;
  networking.firewall.allowedTCPPorts = [
    22
  ];

  # Tailscale (modules/server/tailscale.nix, which also turns on IP
  # forwarding). No tag is advertised: tag:node is set in the admin console.
  custom.server.tailscale.advertiseRoutes = [ "10.0.0.0/16" ];

  # Neovim with the flake's config (modules/shared/neovim).
  custom.neovim.enable = true;

  system.stateVersion = "26.05";
}
