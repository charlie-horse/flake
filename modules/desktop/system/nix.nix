{ config, inputs, ... }:
let
  # modules/desktop is for the desktops only (mkHost), so the desktops'
  # nixpkgs.
  nixpkgs = inputs.nixpkgs-unstable;
  inherit (config.custom)
    user
    ;
in
{
  nixpkgs.config.allowUnfree = true;
  nix.gc.automatic = true;
  nix.nixPath = [ "nixpkgs=${nixpkgs}" ];
  environment.variables.NIXPKGS_ALLOW_UNFREE = "1";
  nix.settings = {
    experimental-features = [
      "flakes"
      "nix-command"
    ];
    auto-optimise-store = true;
    # trusted-users is root-equivalent (it can import unsigned store paths
    # and set any nix option): root and admin only, never the desktop user.
    trusted-users = [
      "root"
      "admin"
    ];
    # Plus the cache upload's user (custom.nixCache.push).
    allowed-users = [
      "root"
      "admin"
      user.name
      "niks3-auto-upload"
    ];
  };
  system.stateVersion = "23.05";
}
