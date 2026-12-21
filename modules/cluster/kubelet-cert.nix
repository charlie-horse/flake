# certs = "bootstrap" (cluster.nodes.<n>): the node requests its kubelet and
# kube-proxy leaves itself. The unit kubelet-cert runs `kubelet-cert`
# (pkgs/kubelet-cert) before the kubelet and daily after; it renews a leaf
# when a third of its life is left. The kubelet and kube-proxy reload the
# new files without a restart. Procedure: docs/pki.md#kubelet-bootstrap.
{
  config,
  lib,
  pkgs,
  cluster,
  ...
}:
let
  cfg = config.custom.cluster;
  settings = import ../../k8s/components/infra/cluster-pki/settings.nix;
  kubelet = cfg.leaf "kubelet";
  dir = dirOf kubelet.cert;

  leaves = lib.filter (l: l.node == cfg.name) (
    import ../../k8s/components/infra/cluster-pki/leaves.nix {
      inherit lib cluster;
      bootstrapped = true;
    }
  );
  # The kubelet first: its token or cert signs in for the others.
  ordered = lib.sort (a: b: a.component == "kubelet" && b.component != "kubelet") leaves;

  spec = pkgs.writeText "kubelet-cert.json" (
    builtins.toJSON {
      node = cfg.name;
      server = config.services.kubernetes.apiserverAddress;
      caFile = cfg.bundle "ca.pem";
      inherit dir;
      tokenFile = "${dir}/bootstrap-token";
      inherit (settings) namespace keySize;
      issuer = settings.issuers.k8s;
      duration = settings.bootstrapDuration;
      renewFraction = 0.34;
      timeoutSeconds = 300;
      certs = map (l: {
        name = l.component;
        auth = if l.component == "kubelet" then "bootstrap" else "kubelet";
        inherit (l)
          commonName
          organizations
          dnsNames
          ipAddresses
          usages
          ;
      }) ordered;
    }
  );

  units = [
    "kubelet.service"
    "kube-proxy.service"
  ];
in
{
  config =
    lib.mkIf (cfg.enable && cfg.node.certs == "bootstrap" && lib.elem "worker" cfg.activeRoles)
      {
        assertions = [
          {
            assertion = lib.all (l: l.ca == "k8s") leaves && map (l: l.component) ordered != [ ];
            message = "custom.cluster: ${cfg.name} has certs = \"bootstrap\" but no bootstrap leaves.";
          }
        ];

        systemd.services.kubelet-cert = {
          description = "Request this node's kubelet and kube-proxy certificates";
          wants = [
            "network-online.target"
            "tailscaled.service"
          ];
          after = [
            "network-online.target"
            "tailscaled.service"
          ];
          before = units;
          wantedBy = units;
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${lib.getExe (pkgs.callPackage ../../pkgs/kubelet-cert { })} --spec ${spec}";
            RuntimeDirectory = "kubelet-cert";
            RuntimeDirectoryMode = "0700";
            StateDirectory = "kubelet-cert";
            StateDirectoryMode = "0755";
            # The API may be unreachable at boot: keep trying, slower each
            # time, up to once an hour.
            Restart = "on-failure";
            RestartSec = "30s";
            RestartSteps = 10;
            RestartMaxDelaySec = "1h";
          };
          startLimitIntervalSec = 0;
        };

        systemd.timers.kubelet-cert = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "daily";
            RandomizedDelaySec = "1h";
            Persistent = true;
          };
        };
      };
}
