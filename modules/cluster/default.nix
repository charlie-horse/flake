# Host side of the Kubernetes cluster: services.kubernetes set up by hand
# (no easyCerts, roles or addons). In-cluster resources come from k8s/.
#
# Needs two specialArgs (lib/system/mkServer.nix passes both):
#   cluster  = import ./cluster/definition.nix;   # pure data
#   hostName = "<node name>";                     # key in cluster.nodes
# What the node runs follows its roles (etcd.nix, control-plane.nix,
# tailscale-service.nix, node.nix; keepalived.nix on every node with a LAN;
# firewall.nix and nix-builders.nix on every node), limited by
# clusterNode.stage (cluster.nodes.<n>.rollout.stage). A node with no
# lanIP reaches the other nodes and the API over the tailnet only.
#
# Every key and cert is a STRING path under /run/secrets/pki (sops-nix,
# ./pki-sops.nix), so nothing secret is ever copied into /nix/store. The
# public CA bundles come from cluster/pki in the store (clusterNode.bundle).
{
  config,
  lib,
  cluster,
  hostName,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.clusterNode;

  # A node without lanIP has no LAN: it reaches the API by its Tailscale
  # Service name, never the VIP.
  apiserverHost =
    if cfg.node ? lanIP then cluster.vip else "${cluster.apiserverTailscaleService}.${cluster.domain}";

  # Values every node must set (null placeholders fail here).
  missing = lib.concatLists (
    lib.mapAttrsToList (
      n: v:
      map (f: "cluster.nodes.${n}.${f}") (
        lib.filter (f: !(lib.isString (v.${f} or null))) [
          "tailnetIP"
          "sshHostKey"
        ]
      )
    ) cluster.nodes
  );
in
{
  imports = [
    ./etcd.nix
    ./control-plane.nix
    ./node.nix
    ./keepalived.nix
    ./firewall.nix
    ./tailscale-service.nix
    ./pki-sops.nix
    ./kubelet-cert.nix
    ./nix-builders.nix
  ];

  options.clusterNode = {
    enable = mkOption {
      type = types.bool;
      default =
        cluster.nodes ? ${hostName} && (cluster.nodes.${hostName}.rollout.stage or "full") != "none";
      defaultText = "whether hostName is a key of cluster.nodes whose rollout.stage is not \"none\"";
      description = "Configure this host as a node of the cluster.";
    };

    name = mkOption {
      type = types.str;
      default = hostName;
      description = ''
        Node name: etcd member name, Kubernetes node name, cert suffix.
      '';
    };

    stage = mkOption {
      type = types.enum [
        "none"
        "etcd"
        "controlPlane"
        "full"
      ];
      default = cfg.node.rollout.stage or "full";
      defaultText = "cluster.nodes.<name>.rollout.stage or \"full\"";
      description = ''
        Rollout stage: which of the node's roles
        actually run. "none": nothing of the cluster runs on the host (the
        cluster still issues its certificates); "etcd": etcd only;
        "controlPlane": + apiserver, controller-manager, scheduler and
        keepalived; "full": every role.
      '';
    };

    # ---- read-only values shared by the sub-modules -----------------------
    activeRoles = mkOption {
      type = types.listOf types.str;
      readOnly = true;
      internal = true;
      description = "The node's roles that run in the current stage.";
    };
    node = mkOption {
      type = types.attrs;
      readOnly = true;
      internal = true;
      description = "This node's entry of cluster.nodes, with defaults.";
    };
    secret = mkOption {
      type = types.functionTo types.str;
      readOnly = true;
      internal = true;
      description = "name -> string path of a file in /run/secrets/pki.";
    };
    bundle = mkOption {
      type = types.functionTo types.str;
      readOnly = true;
      internal = true;
      description = "name -> store path of a public CA bundle from cluster/pki.";
    };
    leaf = mkOption {
      type = types.functionTo (types.attrsOf types.str);
      readOnly = true;
      internal = true;
      description = "component -> { cert; key; } string paths for this node.";
    };
  };

  config = lib.mkMerge [
    {
      clusterNode = {
        node = {
          gpu = false;
          kvm = false;
          cri = "containerd";
          keepalivedPriority = 100;
          labels = { };
          taints = { };
          trustTailscale = true;
          extraSANs = [ ];
          kubeletConfig = { };
          rollout = { };
          roles = [ ];
          certs = "export";
        }
        // (cluster.nodes.${cfg.name} or { });
        activeRoles = lib.filter (
          r:
          lib.elem r (
            {
              none = [ ];
              etcd = [ "etcd" ];
              controlPlane = [
                "etcd"
                "controlPlane"
              ];
              full = [
                "etcd"
                "controlPlane"
                "worker"
              ];
            }
            .${cfg.stage}
          )
        ) cfg.node.roles;
        secret = n: "/run/secrets/pki/${n}";
        # Only the bundle goes to the store, not the flake source.
        bundle =
          n:
          "${builtins.path {
            path =
              {
                "ca.pem" = ../../cluster/pki/k8s-ca.pem;
                "etcd-ca.pem" = ../../cluster/pki/etcd-ca.pem;
                "front-proxy-ca.pem" = ../../cluster/pki/front-proxy-ca.pem;
              }
              .${n};
            name = n;
          }}";
        # certs = "bootstrap": the node requests these leaves itself
        # (./kubelet-cert.nix); every other leaf comes from sops.
        leaf =
          component:
          if
            cfg.node.certs == "bootstrap"
            && lib.elem component [
              "kubelet"
              "kube-proxy"
            ]
          then
            {
              cert = "/var/lib/kubelet-cert/${component}.pem";
              key = "/var/lib/kubelet-cert/${component}-key.pem";
            }
          else
            {
              cert = cfg.secret "${component}-${cfg.name}.pem";
              key = cfg.secret "${component}-${cfg.name}-key.pem";
            };
      };
    }

    {
      # On every server, cluster node or not: each one reads every node.
      assertions = [
        {
          assertion = missing == [ ];
          message = "cluster/definition.nix: set ${lib.concatStringsSep ", " missing} (null is a placeholder).";
        }
      ]
      ++ lib.mapAttrsToList (n: v: {
        assertion = v ? lanIP || !(lib.elem "etcd" v.roles || lib.elem "controlPlane" v.roles);
        message = "cluster/definition.nix: ${n} has no lanIP, so it can only be a worker (keepalived and etcd peer over the LAN).";
      }) cluster.nodes;
    }

    (lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = cluster.nodes ? ${cfg.name};
          message = "clusterNode: ${cfg.name} is not in cluster.nodes.";
        }
        {
          assertion = lib.elem cfg.node.cri [
            "containerd"
            "cri-o"
          ];
          message = "clusterNode: cri must be \"containerd\" or \"cri-o\".";
        }
        {
          assertion = cfg.node.gpu -> cfg.node.cri == "containerd";
          message = ''
            clusterNode: the NVIDIA runtime handler is only wired for
            containerd (node ${cfg.name} has gpu = true, cri = cri-o).
          '';
        }
      ];

      # dhcpcd (the DHCP client) must skip the pod, overlay and Tailscale
      # interfaces and keep the LAN address when the link drops; otherwise
      # it routes via flannel.1 and the node loses every apiserver. The
      # deny list merges with the hosts' own entries.
      networking.dhcpcd = {
        denyInterfaces = [
          "veth*"
          "cni*"
          "flannel*"
          "tailscale*"
        ];
        persistent = true;
      };

      # Manual PKI: no easyCerts / certmgr / cfssl. Keep roles empty: roles
      # turn easyCerts and flannel back on. No NixOS addons: k8s/ (applied
      # by Flux) provides CoreDNS etc.
      services.kubernetes = {
        easyCerts = false;
        pki.enable = false;
        roles = [ ];
        flannel.enable = false;
        addonManager.enable = false;
        addons.dns.enable = false;
        caFile = cfg.bundle "ca.pem";
        # The VIP (virtual IP, ./keepalived.nix) is the stable apiserver
        # address on the LAN; apiserverHost above.
        masterAddress = apiserverHost;
        apiserverAddress = "https://${apiserverHost}:${toString cluster.apiserverPort}";
        clusterCidr = cluster.podCidr;
      };

      # IP forwarding in the stages without a kubelet (the kubelet module
      # sets it otherwise; a second definition next to it is a conflict).
      boot.kernel.sysctl."net.ipv4.ip_forward" = lib.mkIf (!config.services.kubernetes.kubelet.enable) 1;
    })
  ];
}
