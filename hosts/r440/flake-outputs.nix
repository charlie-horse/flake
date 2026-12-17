# The flake outputs r440 builds and pushes to the Nix cache
# (./flake-checks.nix), as attribute paths: every check, package and dev
# shell of each system, each system's formatter and every host's system.
# `skip` lists the paths left out.
{ skip }:
flake:
let
  inherit (builtins)
    attrNames
    concatMap
    filter
    elem
    ;
  perSystem =
    out:
    concatMap (s: map (n: "${out}.${s}.${n}") (attrNames flake.${out}.${s})) (attrNames flake.${out});
in
filter (p: !elem p skip) (
  perSystem "checks"
  ++ perSystem "packages"
  ++ perSystem "devShells"
  ++ map (s: "formatter.${s}") (attrNames flake.formatter)
  ++ map (h: "nixosConfigurations.${h}.config.system.build.toplevel") (
    attrNames flake.nixosConfigurations
  )
)
