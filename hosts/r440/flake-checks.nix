# Builds the flake outputs of main (./flake-outputs.nix) every 10 minutes,
# keeps them (GC roots in /var/lib/flake-checks/roots) and pushes them to
# the Nix cache on Garage through niks3's ClusterIP
# (cluster.nixCache.serviceIP). CI's `nix flake check` and host switches
# then download what a change leaves unchanged instead of rebuilding it.
# A failed push is logged and does not fail the run.
# Secret (sops, secrets/common.yaml): niks3-api-token.
# Details: docs/build-cache.md#flake-outputs-from-main.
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
  # Left out: the Famine ISO (large, past niks3's NAR size limit).
  skip = pkgs.writeText "flake-outputs-skip.json" (
    builtins.toJSON [ "packages.x86_64-linux.Famine" ]
  );
in
{
  users.users.flake-checks = {
    isSystemUser = true;
    group = "flake-checks";
    home = dir;
  };
  users.groups.flake-checks = { };
  # Plus admin and niks3-auto-upload's user (custom.nixCache.push): an own
  # list here replaces the default "*".
  nix.settings.allowed-users = [
    "admin"
    "flake-checks"
    "niks3-auto-upload"
  ];

  # niks3's API token; read at each push.
  sops.secrets.niks3-api-token = {
    sopsFile = builtins.path {
      path = "${inputs.self}/secrets/common.yaml";
      name = "common.yaml";
    };
    owner = "flake-checks";
    group = "flake-checks";
    mode = "0400";
  };

  systemd.services.flake-checks = {
    description = "Build the flake outputs of main for the binary cache";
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
    # Skips a commit it already built. Builds every output (`^*`) of each
    # path ./flake-outputs.nix lists, the aarch64 ones on m2mini (remote
    # builds), pushes each path's outputs as soon as they are built (niks3
    # pushes each closure), keeps going past failures, then swaps the new
    # roots in place of the old ones. `nix flake check` needs every output
    # of a check.
    script = ''
      set -euo pipefail
      rev=$(git ls-remote "https://github.com/${repo}" refs/heads/main | cut -f1)
      if [ "$rev" = "$(cat last-rev 2>/dev/null || true)" ]; then
        exit 0
      fi
      flake="github:${repo}/$rev"
      mapfile -t paths < <(nix eval --impure --json --expr \
        "import ${./flake-outputs.nix} { skip = builtins.fromJSON (builtins.readFile ${skip}); } (builtins.getFlake \"$flake\")" \
        | jq -r '.[]')
      rm -rf new
      mkdir new
      status=0
      for p in "''${paths[@]}"; do
        if nix build --out-link "new/$p" "$flake#$p^*"; then
          mapfile -t outs < <(find new -maxdepth 1 -type l \( -name "$p" -o -name "$p-*" \) -exec readlink {} +)
          niks3 push --server-url "http://${cluster.nixCache.serviceIP}" \
            --auth-token-path ${config.sops.secrets.niks3-api-token.path} "''${outs[@]}" \
            || echo "niks3 push of $p failed; the run goes on" >&2
        else
          status=1
        fi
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
