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

  flake.nixosConfigurations = inputs.nixpkgs.lib.mergeAttrsList [
    (lib.system.x86_64-linux.mkHost ../hosts/famine)

    # Servers: only the host dir + modules/cluster + modules/server (no
    # desktop or home-manager; sops-nix and the admin account come through
    # modules/server). See lib/mkServer.nix.
    (lib.system.x86_64-linux.mkServer {
      path = ../hosts/c4130;
      nixpkgs = inputs.nixpkgs;
    })
    (lib.system.x86_64-linux.mkServer {
      path = ../hosts/r440;
      nixpkgs = inputs.nixpkgs;
    })
    (lib.system.aarch64-linux.mkServer {
      path = ../hosts/m2mini;
      nixpkgs = inputs.nixpkgs;
      # apple-silicon is imported before the host dir.
      preModules = [ inputs.apple-silicon-m2mini.nixosModules.default ];
      modules = [
        { custom.m2mini.vendorFirmware = inputs.m2mini-vendorfw; }
      ];
    })
    # The VPS edge nodes share one host dir (docs/hosts/vps.md). A setting
    # for one of them goes in a `modules` list in its entry here.
    (lib.system.x86_64-linux.mkServer {
      path = ../hosts/vps;
      name = "nether";
      nixpkgs = inputs.nixpkgs;
    })
    (lib.system.x86_64-linux.mkServer {
      path = ../hosts/vps;
      name = "ash";
      nixpkgs = inputs.nixpkgs;
    })
  ];
}
