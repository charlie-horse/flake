{ lib, ... }:
let
  inherit (lib.custom)
    systemSpecificLib
    ;
in
{
  system = systemSpecificLib (
    args:
    { } // (import ./mkHost.nix args) // (import ./mkServer.nix args)
  );
}
