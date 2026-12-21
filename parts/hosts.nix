# Flake-level outputs: the `lib` output and every nixosConfiguration.
#
# lib.custom (./lib) is nixpkgs-unstable's lib extended with `custom`. Each
# host gets the plain flake `inputs` (not flake-parts' `inputs'`) and its
# own nixpkgs instance; nothing from perSystem (`pkgs` etc.) reaches host
# evaluation.
#
# Which nixpkgs:
#   - desktops (mkHost): nixpkgs-unstable. mkHost uses this lib's
#     nixosSystem, so this lib must stay nixpkgs-unstable's.
#   - servers (mkServer): `nixpkgs`, through the nixosSystem of the input
#     passed in. They take only eval-time helpers from this lib.
{ inputs, config, ... }:
let
  lib = config.flake.lib;
  inherit (inputs.nixpkgs.lib) concatMapAttrs mapAttrs;

  cluster = import ../cluster/definition.nix;

  # mkServer arguments of the cluster nodes that need more than the
  # defaults set in `flake.nixosConfigurations` below. A setting for one
  # VPS goes in a `modules` list in its entry here.
  nodeArgs = {
    m2mini = {
      # apple-silicon is imported before the host dir.
      preModules = [ inputs.apple-silicon-m2mini.nixosModules.default ];
      modules = [
        { custom.m2mini.vendorFirmware = inputs.m2mini-vendorfw; }
      ];
    };
    # The VPS edge nodes share one host dir (docs/hosts/vps.md).
    nether.path = ../hosts/vps;
    ash.path = ../hosts/vps;
  };

  # Servers that are not cluster nodes: per name, `system` plus any
  # mkServer argument.
  extraServers = { };

  # Every server: one per node of cluster/definition.nix, plus
  # extraServers.
  servers =
    mapAttrs (name: node: { inherit (node) system; } // (nodeArgs.${name} or { })) cluster.nodes
    // extraServers;
in
{
  flake.lib =
    (inputs.nixpkgs-unstable.lib.extend (
      final: _: {
        custom = import ../lib {
          inherit inputs;
          inherit (config) systems;
          lib = final;
        };
      }
    )).custom;

  flake.nixosConfigurations =
    (lib.system.x86_64-linux.mkHost ../hosts/famine)
    # Servers: only the host dir + modules/cluster + modules/server (no
    # desktop or home-manager; sops-nix and the admin account come through
    # modules/server). See lib/mkServer.nix. The host dir is hosts/<name>
    # unless the server's arguments give a `path`.
    // concatMapAttrs (
      name: server:
      lib.system.${server.system}.mkServer (
        {
          inherit name;
          path = ../hosts + "/${name}";
          nixpkgs = inputs.nixpkgs;
        }
        // removeAttrs server [ "system" ]
      )
    ) servers;
}
