# famine: the desktop workstation, built with lib mkHost (parts/hosts.nix).
# Host doc: docs/hosts/famine.md.
#
# ./configuration.nix (the system) and ./home.nix (home-manager) are merged
# into this module with mkMerge, not listed in `imports`. Keep it so: list
# options such as environment.systemPackages merge in module order, and an
# import would move these definitions relative to modules/desktop's.
args@{
  pkgs,
  lib,
  config,
  ...
}:
{
  config = lib.mkMerge [
    (import ./configuration.nix args)
    (import ./home.nix args)
  ];
}
