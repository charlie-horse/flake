# r440: a cluster node that also builds the flake checks of main
# (./flake-checks.nix).
# Built with lib mkServer (parts/hosts.nix), never mkHost.
{ ... }:
{
  imports = [
    ./configuration.nix
    ./firewall.nix
    ./containers.nix
    ./memory.nix
    ./files.nix
    ./flake-checks.nix
  ];
}
