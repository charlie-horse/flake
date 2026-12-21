# The flake's `lib` output, also reachable in the mkHost modules as
# `lib.custom`. `lib` is nixpkgs-unstable's lib; `systems` is the flake's
# list of systems (parts/hosts.nix passes both).
{
  inputs,
  lib,
  systems,
}:
let
  inherit (lib)
    filter
    findSingle
    genAttrs
    mapAttrsToList
    ;
in
{
  # switch value pred cases: the value of the one case whose name matches.
  # Never use the string "null" as a case's value: it marks non-matching
  # cases.
  switch = (
    value: pred: cases:
    findSingle (_: true) (abort "No matching case") (abort "Multiple matching cases") (
      filter (v: v != "null") (
        mapAttrsToList (case: return: if (pred value case) then return else "null") cases
      )
    )
  );

  # system.<system>.{mkHost,mkHostIso,mkServer}: the host builders.
  system = genAttrs systems (
    system:
    let
      args = {
        inherit inputs lib system;
        # Desktop-side pkgs (mkHost / mkHostIso); mkServer does not use it.
        pkgs = import inputs.nixpkgs-unstable {
          inherit system;
          config.allowUnfree = true;
        };
      };
    in
    (import ./mkHost.nix args) // (import ./mkServer.nix args)
  );
}
