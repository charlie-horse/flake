{
  lib,
  system,
  inputs,
  ...
}:
let
  inherit (builtins)
    baseNameOf
    ;
  inherit (lib)
    mkDefault
    removeSuffix
    ;
in
{
  # Server host builder. Unlike mkHost it does NOT import modules/desktop:
  # a server gets its host dir, modules/cluster, the server baseline
  # (modules/server, which imports the modules/shared files) and
  # `modules`.
  #   mkServer {
  #       path = ./hosts/c4130;         # host dir (or file)
  #       name = "c4130";               # optional; default: path's base name
  #       nixpkgs = inputs.nixpkgs;     # per-host nixpkgs input
  #       preModules = [ ... ];         # optional, imported BEFORE path
  #       modules = [ ... ];            # optional extra modules (after)
  #   }
  #   => { c4130 = <nixosSystem>; }
  #
  # specialArgs holds { inputs; cluster; hostName; } where cluster is
  # ./cluster/definition.nix (pure data).
  mkServer =
    {
      path,
      nixpkgs,
      name ? removeSuffix ".nix" (baseNameOf path),
      preModules ? [ ],
      modules ? [ ],
    }:
    let
      cluster = import ../cluster/definition.nix;
    in
    {
      ${name} = nixpkgs.lib.nixosSystem {
        specialArgs = {
          inherit inputs cluster;
          hostName = name;
        };
        # Import order: preModules (e.g. apple-silicon), the host dir, the
        # cluster module, then extras. Keep it: list options such as
        # firewall ports merge in import order.
        modules =
          preModules
          ++ [
            path
            ../modules/cluster
            ../modules/server
            {
              networking.hostName = mkDefault name;
              nixpkgs.hostPlatform = mkDefault system;
            }
          ]
          ++ modules;
      };
    };
}
