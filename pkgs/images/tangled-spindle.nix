# Tangled spindle (CI runner of the knot): the `spindle` package and the
# `nixos` microVM image of the `tangled` flake input, plus the tools its
# microVM engine runs (QEMU, slirp4netns, ip, mount, unshare, mkfs.ext4).
#
# One image for both roles (SPINDLE_ROLE). The entrypoint first points the
# artifact store's S3 client at the IP of SPINDLE_S3_HOST: with an IP
# endpoint the AWS SDK uses path-style URLs, which Garage needs. A mill
# then restores its SQLite database from its Litestream replica (an S3
# bucket) and runs under `litestream replicate`, which streams every change
# back and forwards SIGTERM. A missing replica means a first start; an
# unreachable bucket makes restore retry, so it never starts empty over
# existing state. An executor runs the spindle directly. Settings: env vars
# of the pods (k8s/components/apps/tangled-spindle.nix).
{ pkgs, tangled }:
let
  inherit (pkgs) lib;

  # Workflow `image:` names a directory here; the default is `nixos`.
  imageDir = pkgs.linkFarm "spindle-images" { nixos = tangled.spindle-nixos-image; };

  # ${VAR}s are filled from the pod's env when litestream starts.
  litestreamConfig = pkgs.writeText "litestream.yml" ''
    dbs:
      - path: ''${SPINDLE_SERVER_DB_PATH}
        replica:
          type: s3
          bucket: ''${LITESTREAM_BUCKET}
          path: spindle.db
          endpoint: ''${LITESTREAM_ENDPOINT}
          region: ''${LITESTREAM_REGION}
          force-path-style: true
  '';

  entrypoint = pkgs.writeShellApplication {
    name = "spindle-entrypoint";
    runtimeInputs = [
      pkgs.litestream
      pkgs.getent
      pkgs.gawk
      tangled.spindle
    ];
    text = ''
      until ip=$(getent ahostsv4 "$SPINDLE_S3_HOST" | awk 'NR == 1 { print $1 }') && [ -n "$ip" ]; do
        echo "waiting for $SPINDLE_S3_HOST to resolve" >&2
        sleep 5
      done
      export AWS_ENDPOINT_URL_S3="http://$ip:$SPINDLE_S3_PORT"
      if [ "$SPINDLE_ROLE" = executor ]; then
        exec spindle
      fi
      litestream restore -config ${litestreamConfig} \
        -if-replica-exists -if-db-not-exists "$SPINDLE_SERVER_DB_PATH"
      exec litestream replicate -config ${litestreamConfig} -exec spindle
    '';
  };

  path = [
    tangled.spindle
    pkgs.qemu_kvm
    pkgs.slirp4netns
    pkgs.iproute2
    pkgs.util-linux
    pkgs.e2fsprogs
    pkgs.git
    pkgs.nix
    pkgs.coreutils
    pkgs.bash
  ];
in
{
  tangled-spindle = pkgs.dockerTools.streamLayeredImage {
    name = "tangled-spindle";
    tag = tangled.spindle.version or "latest";
    contents = [
      pkgs.dockerTools.caCertificates
      # The engine's network-namespace wrapper is a #!/bin/sh script.
      pkgs.dockerTools.binSh
      pkgs.dockerTools.fakeNss
    ];
    extraCommands = ''
      mkdir -p -m 1777 tmp
    '';
    config = {
      Entrypoint = [ (lib.getExe entrypoint) ];
      WorkingDir = "/var/lib/spindle";
      ExposedPorts."6555/tcp" = { };
      Env = [
        "PATH=${lib.makeBinPath path}"
        "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        "HOME=/var/lib/spindle"
        "SPINDLE_MICROVM_PIPELINES_IMAGE_DIR=${imageDir}"
        "SPINDLE_MICROVM_PIPELINES_DEFAULT_IMAGE=nixos"
      ];
    };
  };
}
