# r440: a cluster node that also serves the Nix binary cache (./cache.nix).
# Built with lib mkServer (parts/hosts.nix), never mkHost.
{ ... }:
{
  imports = [
    ./configuration.nix
    ./cache.nix
    ./firewall.nix
    ./containers.nix
    ./memory.nix
    ./files.nix
    ./flake-checks.nix
  ];
}
