# Builds the flake checks of main every 10 minutes and keeps their outputs
# (GC roots in /var/lib/flake-checks/roots), so the binary cache
# (./cache.nix) serves them. CI's `nix flake check` then downloads the
# checks a pull request leaves unchanged instead of rebuilding them.
# Details: docs/build-cache.md#flake-checks-from-main.
{
  config,
  pkgs,
  ...
}:
let
  repo = "charlie-horse/flake";
  dir = "/var/lib/flake-checks";
in
{
  users.users.flake-checks = {
    isSystemUser = true;
    group = "flake-checks";
    home = dir;
  };
  users.groups.flake-checks = { };
  nix.settings.allowed-users = [ "flake-checks" ];

  systemd.services.flake-checks = {
    description = "Build the flake checks of main for the binary cache";
    path = [
      config.nix.package
      pkgs.git
      pkgs.jq
    ];
    environment.HOME = dir;
    serviceConfig = {
      Type = "oneshot";
      User = "flake-checks";
      Group = "flake-checks";
      StateDirectory = "flake-checks";
      WorkingDirectory = dir;
      Nice = 10;
      IOSchedulingClass = "idle";
    };
    # Skips a commit it already built. Builds every check, keeps going past
    # failures, then swaps the new roots in place of the old ones.
    script = ''
      set -euo pipefail
      rev=$(git ls-remote "https://github.com/${repo}" refs/heads/main | cut -f1)
      if [ "$rev" = "$(cat last-rev 2>/dev/null || true)" ]; then
        exit 0
      fi
      flake="github:${repo}/$rev"
      checks="$flake#checks.x86_64-linux"
      mapfile -t attrs < <(nix eval --json "$checks" --apply builtins.attrNames | jq -r '.[]')
      rm -rf new
      mkdir new
      status=0
      for a in "''${attrs[@]}"; do
        nix build --out-link "new/$a" "$checks.$a" || status=1
      done
      rm -rf roots
      mv new roots
      if [ "$status" = 0 ]; then
        echo "$rev" > last-rev
      fi
      exit "$status"
    '';
  };

  systemd.timers.flake-checks = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*:0/10";
      Persistent = true;
    };
  };
}
