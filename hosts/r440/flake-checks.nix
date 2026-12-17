# Builds the flake checks of main every 10 minutes, keeps their outputs
# (GC roots in /var/lib/flake-checks/roots) and pushes them to the Nix
# cache on Garage through niks3's ClusterIP (cluster.nixCache.serviceIP).
# CI's `nix flake check` then downloads the checks a pull request leaves
# unchanged instead of rebuilding them. A failed push is logged and does
# not fail the run.
# Secret (sops, secrets/niks3.yaml): niks3-api-token.
# Details: docs/build-cache.md#flake-checks-from-main.
{
  config,
  pkgs,
  cluster,
  inputs,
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

  # niks3's API token; read at each push.
  sops.secrets.niks3-api-token = {
    sopsFile = builtins.path {
      path = "${inputs.self}/secrets/niks3.yaml";
      name = "niks3.yaml";
    };
    owner = "flake-checks";
    group = "flake-checks";
    mode = "0400";
  };

  systemd.services.flake-checks = {
    description = "Build the flake checks of main for the binary cache";
    path = [
      config.nix.package
      pkgs.git
      pkgs.jq
      inputs.niks3.packages.${pkgs.stdenv.hostPlatform.system}.niks3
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
    # Skips a commit it already built. Builds every output of every check
    # (`^*`: `nix flake check` needs all outputs, e.g. a Python package's
    # `dist`), keeps going past failures, swaps the new roots in place of
    # the old ones, then pushes what they point to (niks3 pushes each
    # closure).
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
        nix build --out-link "new/$a" "$checks.$a^*" || status=1
      done
      rm -rf roots
      mv new roots
      mapfile -t outs < <(find roots -maxdepth 1 -type l -exec readlink {} +)
      if [ "''${#outs[@]}" -gt 0 ]; then
        niks3 push --server-url "http://${cluster.nixCache.serviceIP}" \
          --auth-token-path ${config.sops.secrets.niks3-api-token.path} "''${outs[@]}" \
          || echo "niks3 push failed; the check run goes on" >&2
      fi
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
