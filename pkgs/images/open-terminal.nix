# The Open Terminal image (k8s/components/apps/open-terminal.nix): the
# upstream `openshift` image plus Nix, openssh and the tailscale CLI.
#
# The terminal user (UID 1001, group 0) owns /nix, so it runs Nix in
# single-user mode without root: `nix shell`, `nix profile install`.
# ssh reaches tailnet hosts through the pod's Tailscale sidecar
# (`tailscale nc` on the shared socket). Built for amd64 and arm64 and
# pushed to GHCR as one multi-arch tag by .github/workflows/atproto-images.yml.
{ pkgs }:
let
  inherit (pkgs) lib dockerTools;

  # The upstream image for the platform being built (amd64 or arm64).
  arch = if pkgs.stdenv.hostPlatform.isAarch64 then "arm64" else "amd64";
  base = dockerTools.pullImage {
    imageName = "ghcr.io/open-webui/open-terminal";
    imageDigest = "sha256:0e8e68594b17022b8ad6a785ee8974496ce66bcdef83d851a656e5fc86b7f7ba";
    hash =
      {
        amd64 = "sha256-6wTPtVL4n10DfmNj9fMfbWKORX/0aUgrJxfCstKMABU=";
        arm64 = "sha256-4hotebtLAl+ADlj0nkKHGAQJoithJmUV1JyraKDgK60=";
      }
      .${arch};
    finalImageName = "ghcr.io/open-webui/open-terminal";
    finalImageTag = "0.19.4-openshift";
    os = "linux";
    inherit arch;
  };

  uid = "1001";
  socket = "/run/tailscale/tailscaled.sock";

  tools = [
    pkgs.nix
    pkgs.openssh
    pkgs.tailscale
  ];

  nixConf = ''
    experimental-features = nix-command flakes
    build-users-group =
    sandbox = false
  '';

  sshConfig = ''
    Host *
      ProxyCommand tailscale --socket=${socket} nc %h %p
      StrictHostKeyChecking accept-new
  '';

  # The upstream image has no passwd entry for 1001; ssh and nix need one.
  passwd = ''
    root:x:0:0:root:/root:/bin/bash
    nobody:x:65534:65534:nobody:/nonexistent:/usr/sbin/nologin
    user:x:${uid}:0:user:/home/user:/bin/bash
  '';
in
dockerTools.streamLayeredImage {
  name = "open-terminal";
  fromImage = base;
  # Registers the tools' closure in the Nix database, like
  # `includeNixDB`, which only covers `contents`.
  extraCommands = ''
    export NIX_REMOTE=local?root=$PWD USER=nobody
    ${pkgs.buildPackages.nix}/bin/nix-store --load-db \
      < ${pkgs.closureInfo { rootPaths = tools; }}/registration
    ${lib.getExe pkgs.buildPackages.sqlite} nix/var/nix/db/db.sqlite \
      "UPDATE ValidPaths SET registrationTime = $SOURCE_DATE_EPOCH"
  '';

  fakeRootCommands = ''
    mkdir -p usr/local/bin etc/nix etc/ssh nix/store nix/var/nix
    for p in ${lib.concatMapStringsSep " " (p: "${p}/bin") tools}; do
      ln -sf "$p"/* usr/local/bin/
    done
    printf '%s' ${lib.escapeShellArg nixConf} > etc/nix/nix.conf
    printf '%s' ${lib.escapeShellArg sshConfig} > etc/ssh/ssh_config
    printf '%s' ${lib.escapeShellArg passwd} > etc/passwd
    chown -R ${uid}:0 nix
    chmod -R u+w nix/var
    chmod u+w nix/store
  '';
  enableFakechroot = false;

  config = {
    Entrypoint = [
      "/usr/bin/tini"
      "--"
      "/app/entrypoint-openshift.sh"
    ];
    Cmd = [ "run" ];
    User = uid;
    WorkingDir = "/home/user";
    ExposedPorts."8000/tcp" = { };
    Env = [
      "PYTHONDONTWRITEBYTECODE=1"
      "PYTHONUNBUFFERED=1"
      "HOME=/home/user"
      "USER=user"
      "SHELL=/bin/bash"
      "OPEN_TERMINAL_BROWSER_NO_SANDBOX=true"
      "XDG_CONFIG_HOME=/home/user/.config"
      "XDG_STATE_HOME=/home/user/.local/state"
      "XDG_CACHE_HOME=/home/user/.cache"
      "PATH=/home/user/.nix-profile/bin:/home/user/.local/bin:/usr/local/bin:/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin"
      "NIX_SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt"
      "TS_SOCKET=${socket}"
    ];
  };
}
