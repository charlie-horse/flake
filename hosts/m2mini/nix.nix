{ lib, config, ... }:
let
  inherit (lib)
    mkForce
    ;
  # The login accounts that may use (and are trusted by) the Nix daemon:
  # admin, and charlie while custom.server.legacyCharlie is on.
  logins = [
    "admin"
  ]
  ++ lib.optional config.custom.server.legacyCharlie.enable "charlie";
in
{
  environment.variables.NIXPKGS_ALLOW_UNFREE = "1";

  nixpkgs.hostPlatform = "aarch64-linux";
  nixpkgs.config.allowUnfree = true;

  nix = {
    gc.automatic = true;
    settings =
      let
        users = [ "root" ] ++ logins;
      in
      {
        experimental-features = [
          "flakes"
          "nix-command"
        ];
        auto-optimise-store = true;
        trusted-users = users;
        # Plus the remote-build user (modules/cluster/nix-builders.nix) and
        # the cache upload's user (custom.nixCache.push).
        allowed-users = users ++ [
          "nixremote"
          "niks3-auto-upload"
        ];
      };
  };

  # The cluster's binary cache (modules/system/nix-cache.nix). It holds
  # x86_64 paths, so this host gets only arch-independent paths from it
  # (sources, fixed-output downloads, data). Read inside the cluster, with
  # no password (docs/build-cache.md#binary-cache).
  custom.nixCache.enable = true;
  custom.nixCache.inCluster = true;
}
