# Nix remote builds between the cluster nodes that have a nixBuilder entry:
# each builds for every other over the tailnet, and builds locally too. A
# node without nixBuilder takes no part. Shared settings are
# cluster.nixBuilders, per-node limits cluster.nodes.<name>.nixBuilder
# (cluster/definition.nix). Operating it: docs/build-cache.md#remote-builds.
#
#   build user   `nixremote` may only run `nix-daemon --stdio`, and only
#                on sshd port sshPort, which is open on tailscale0 only.
#                Tailscale SSH owns port 22 on the tailnet.
#   client       root's nix-daemon connects as nixremote with the shared
#                key (sops, secrets/nix-builders.yaml).
#   no loops     nixremote is a trusted user, so a remote build arrives
#                without its .drv file and the builder never forwards it.
{
  config,
  lib,
  cluster,
  inputs,
  ...
}:
let
  inherit (lib) mkIf mapAttrsToList filterAttrs;
  cfg = config.custom.cluster;
  b = cluster.nixBuilders;
  self = cfg.node.nixBuilder;

  # The other building nodes, as Nix build machines.
  peers = filterAttrs (name: node: name != cfg.name && node ? nixBuilder) cluster.nodes;
in
{
  config = mkIf (cfg.enable && cfg.node ? nixBuilder) {
    # --- this node as a builder ---------------------------------------------
    users.users.${b.user} = {
      isSystemUser = true;
      group = b.user;
      useDefaultShell = true;
      openssh.authorizedKeys.keys = [ ''command="nix-daemon --stdio",restrict ${b.publicKey}'' ];
    };
    users.groups.${b.user} = { };

    # sshd also listens on sshPort; there only the build user may log in.
    # openFirewall is off so that sshPort stays closed outside tailscale0;
    # port 22 stays open on every interface.
    services.openssh = {
      ports = [
        22
        b.sshPort
      ];
      openFirewall = false;
      extraConfig = ''
        Match LocalPort ${toString b.sshPort}
          AllowUsers ${b.user}
      '';
    };
    networking.firewall.allowedTCPPorts = [ 22 ];
    networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ b.sshPort ];

    nix.settings = {
      trusted-users = [ b.user ];
      max-jobs = self.maxJobs;
      inherit (self) cores;
      system-features = self.features;
      # Remote builders fetch inputs from their own substituters instead of
      # receiving them from the client.
      builders-use-substitutes = true;
    };
    # Builds yield to etcd and the apiserver.
    nix.daemonCPUSchedPolicy = "batch";
    nix.daemonIOSchedClass = "idle";

    # --- the other nodes as builders ------------------------------------------
    # The whole key file (`-----BEGIN OPENSSH PRIVATE KEY-----` ...). ssh
    # reads it on every connection: no restart needed.
    sops.secrets.nix-builder-ssh-key = {
      sopsFile = builtins.path {
        path = "${inputs.self}/secrets/nix-builders.yaml";
        name = "nix-builders.yaml";
      };
      owner = "root";
      group = "root";
      mode = "0600";
    };

    nix.distributedBuilds = true;
    nix.buildMachines = mapAttrsToList (_: node: {
      hostName = "${node.tailnetIP}:${toString b.sshPort}";
      protocol = "ssh-ng";
      sshUser = b.user;
      sshKey = config.sops.secrets.nix-builder-ssh-key.path;
      systems = [ node.system ];
      inherit (node.nixBuilder) maxJobs speedFactor;
      supportedFeatures = node.nixBuilder.features;
    }) peers;

    # Host keys for the build port (ssh writes a non-22 port as [host]:port).
    programs.ssh.knownHosts = lib.mapAttrs (_: node: {
      hostNames = [ "[${node.tailnetIP}]:${toString b.sshPort}" ];
    }) peers;
  };
}
