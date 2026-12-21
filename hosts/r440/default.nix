# r440: a cluster node that also builds the flake checks of main
# (./flake-checks.nix).
# Built with lib mkServer (parts/hosts.nix), never mkHost.
#
# Keep the import order: list-merged options (such as firewall ports)
# follow it.
{ ... }:
{
  imports = [
    ./configuration.nix
    ./memory.nix
    ./nix.nix
    ./flake-checks.nix
  ];
}
