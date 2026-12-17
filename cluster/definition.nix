# Cluster definition: network, public services and nodes of the cluster.
#
# PURE DATA: no functions, no Nix paths, no secrets. Read by modules/cluster
# (via the `cluster` specialArg from lib/system/mkServer.nix),
# k8s/components/infra/cluster-pki/leaves.nix and k8s/. Keep the shape
# stable: add fields, don't rename them.
let
  # Shared by the edge nodes below. Worker only; the taint keeps every pod
  # off them but those that tolerate it (the edge and the per-node
  # DaemonSets such as flannel).
  edgeNode = {
    system = "x86_64-linux";
    roles = [ "worker" ];
    gpu = false;
    kvm = false;
    cri = "containerd";
    labels."neuros.is/edge" = "true";
    taints.edge = {
      key = "node-role.neuros.is/edge";
      value = "true";
      effect = "NoSchedule";
    };
    extraSANs = [ ];
    # 1 vCPU and 2 GB of RAM: reserve room for the host and the kubelet,
    # and evict pods before the host runs out of memory. List every
    # eviction signal: a partial evictionHard zeroes the others. The host
    # keeps its swap file; pods never use swap.
    kubeletConfig = {
      systemReserved = {
        cpu = "100m";
        memory = "256Mi";
      };
      kubeReserved = {
        cpu = "100m";
        memory = "384Mi";
      };
      evictionHard = {
        "memory.available" = "200Mi";
        "nodefs.available" = "5Gi";
        "nodefs.inodesFree" = "5%";
        "imagefs.available" = "5Gi";
        "imagefs.inodesFree" = "5%";
      };
      failSwapOn = false;
      memorySwap.swapBehavior = "NoSwap";
      maxPods = 30;
    };
    rollout.stage = "full";
    # No nixBuilder: not a build machine (modules/cluster/nix-builders.nix).
  };
in
{
  name = "neurosis";
  domain = "leaffish-monster.ts.net";

  vip = "10.0.0.200";
  vipPrefixLength = 16;
  virtualRouterId = 2;
  apiserverPort = 6443;

  # "new" only when every etcd member starts from an empty data dir (a
  # fresh cluster); "existing" for a member added to a running one.
  etcdInitialClusterState = "existing";

  podCidr = "10.244.0.0/16";
  nodeCidrMaskSize = 24;
  serviceCidr = "10.96.0.0/12";
  kubernetesServiceIP = "10.96.0.1";
  dnsServiceIP = "10.96.0.10";
  clusterDomain = "cluster.local";

  # Name of the Tailscale Service (a tailnet-wide name served by several
  # nodes) that publishes the API server on the tailnet
  # (modules/cluster/tailscale-service.nix).
  apiserverTailscaleService = "kube-api";

  # Extra SANs (names a certificate is valid for) on every apiserver leaf
  # certificate; cert-manager re-issues on change. The Tailscale Service
  # name must be here, or kubectl fails TLS verification.
  apiserverExtraSANs = [ "kube-api.leaffish-monster.ts.net" ];

  # Public services: the edge (k8s/components/apps/edge/) -> http://<serviceIP>:80.
  # authentik (k8s/components/apps/authentik/).
  authentik = {
    host = "auth.neuros.is";
    serviceIP = "10.96.0.20";
  };

  # Headlamp (k8s/components/apps/headlamp.nix).
  headlamp = {
    host = "k8s.neuros.is";
    serviceIP = "10.96.0.21";
  };

  # Open WebUI (k8s/components/apps/open-webui.nix), chat front-end for
  # vLLM; logins through authentik.
  openWebui = {
    host = "chat.neuros.is";
    serviceIP = "10.96.0.22";
  };

  # Flux's webhook receiver (k8s/components/flux/), path /hook/ only.
  fluxWebhook = {
    host = "flux.neuros.is";
    serviceIP = "10.96.0.23";
  };

  # ATProto services, namespace `atproto` (k8s/components/apps/atproto/).
  # Tranquil PDS; logins through authentik.
  tranquilPds = {
    host = "pds.neuros.is";
    serviceIP = "10.96.0.24";
    # Handles are <name>.<handleDomain>; *.<handleDomain> routes to the PDS.
    handleDomain = "at.neuros.is";
    # did:web identities hosted by the PDS (did:web:<name>.<handleDomain>).
    # Owner of the Tangled knot and captain of the ATCR hold.
    adminDid = "did:web:charlie.at.neuros.is";
  };

  # Tangled knot (git hosting).
  tangledKnot = {
    host = "knot.neuros.is";
    serviceIP = "10.96.0.25";
  };

  # Tangled spindle (CI runner of the knot), namespace `tangled-spindle`
  # (k8s/components/apps/tangled-spindle/). The hostname is the spindle's
  # identity (did:web:<host>), and repositories name it: never change it.
  # Operator contact address of the Tangled knot and spindle, published by
  # their describeKnot / describeSpindle endpoints.
  tangledContactEmail = "tangled@neuros.is";

  tangledSpindle = {
    host = "spindle.neuros.is";
    serviceIP = "10.96.0.26";
  };

  # ATCR AppView (OCI registry API and web UI).
  atcr = {
    host = "cr.neuros.is";
    serviceIP = "10.96.0.27";
  };

  # ATCR hold (blob storage service).
  atcrHold = {
    host = "hold.neuros.is";
    serviceIP = "10.96.0.28";
  };

  # Public edge: Traefik (k8s/components/apps/edge/) runs with hostNetwork
  # on each node in `nodes` and owns that node's Gateway; public DNS points
  # at those nodes' public IPs. `ports` are the public listeners.
  edge = {
    nodes = [
      "nether"
      "phoenix"
      "ash"
    ];
    ports = {
      http = 80;
      https = 443;
      ssh = 22;
      minecraft = 25565;
    };
  };

  # Garage S3 store (k8s/components/apps/garage/), namespace `garage`.
  # Every object is stored `replicationFactor` times, once per `zone`.
  # Per node: its zone and the fixed ClusterIP that the other nodes reach
  # its RPC port at. Never change `replicationFactor` or a node's `rpcIP`
  # (docs/k8s/apps.md#garage).
  garage = {
    replicationFactor = 3;
    nodes = {
      r440 = {
        zone = "home";
        rpcIP = "10.96.0.30";
      };
      m2mini = {
        zone = "home";
        rpcIP = "10.96.0.31";
      };
      nether = {
        zone = "nether";
        rpcIP = "10.96.0.32";
      };
      phoenix = {
        zone = "phoenix";
        rpcIP = "10.96.0.33";
      };
      ash = {
        zone = "ash";
        rpcIP = "10.96.0.34";
      };
    };
  };

  # Uptime Kuma (k8s/components/apps/uptime-kuma/), uptime monitor of
  # every service; logins are its own.
  uptimeKuma = {
    host = "status.neuros.is";
    serviceIP = "10.96.0.29";
  };

  # Minecraft
  minecraft = {
    cobblemon.host = "cobblemon.mc.neuros.is";
  };

  # The Nix binary cache's public host name, served only by the edge
  # nodes in `edgeNodes` (their DNS A records alone); the cache itself is
  # `nixCache`.
  binaryCache = {
    host = "cache.neuros.is";
    edgeNodes = [ "ash" ];
  };

  # The Nix cache on Garage (k8s/components/apps/nix-cache/), bucket
  # `bucket`, served at binaryCache.host through the edge. serviceIP: the
  # niks3 Service. webServiceIP: the Service garage/garage-web, which the
  # cluster nodes read the bucket from (custom.nixCache.inCluster).
  # publicKey: the public half of niks3's signing key; every client
  # trusts it.
  nixCache = {
    bucket = "nix-cache";
    serviceIP = "10.96.0.36";
    webServiceIP = "10.96.0.35";
    publicKey = "cache.neuros.is-niks3-1:pYeWUJCT8KDT9qiOOgoOZwgibdbVf8QkGFovMJXoCCc=";
  };

  # Nix remote builds between the nodes (modules/cluster/nix-builders.nix).
  # Every node builds for every other over the tailnet: user `user`, on sshd
  # port `sshPort`, with the shared key whose public half is `publicKey`
  # (private half: secrets/nix-builders.yaml). Per-node limits are
  # nodes.<name>.nixBuilder.
  nixBuilders = {
    user = "nixremote";
    sshPort = 2222;
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILPRijIdI8bmXPSssaH2OyIc4BbwDmJISg4UJmj0Hj3c nixremote";
  };

  # OIDC issuers whose tokens kube-apiserver accepts: authentik's provider
  # `kubernetes`, and provider `headlamp` for the ID tokens Headlamp
  # forwards. Each authentik provider is its own issuer, so `headlamp` must
  # be an extra issuer, not an extra audience. Keep the trailing slash.
  oidc = {
    issuerUrl = "https://auth.neuros.is/application/o/kubernetes/";
    audiences = [ "kubernetes" ];
    extraIssuers = [
      {
        issuerUrl = "https://auth.neuros.is/application/o/headlamp/";
        audiences = [ "headlamp" ];
      }
    ];
  };

  # nodes.<n>.certs: "export" (default) or "bootstrap". With "bootstrap"
  # (worker-only nodes) the node requests its kubelet and kube-proxy
  # certificates itself instead of reading them from secrets/pki/
  # (docs/pki.md#kubelet-bootstrap).
  nodes = {
    c4130 = {
      system = "x86_64-linux";
      lanIP = "10.0.0.95";
      lanInterface = "eno1";
      tailnetIP = "100.74.71.16";
      sshHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDUwlxfYy40XJz4tlWpAIyHjnK0lODwr/1kUgYfGElz7";
      roles = [ "worker" ];
      gpu = true;
      # /dev/kvm and vhost-vsock: the Tangled spindle may run here.
      kvm = true;
      cri = "containerd";
      keepalivedPriority = 150;
      labels = { };
      # vLLM and llama-cpp use the GPUs. Only pods that tolerate this
      # taint run here (the NVIDIA device plugin and flannel do); opt a pod
      # in with
      #   tolerations: [{ key: nvidia.com/gpu, operator: Equal,
      #                   value: vllm, effect: NoSchedule }]
      # plus runtimeClassName: nvidia and a nvidia.com/gpu resource limit
      # (only while vLLM and llama-cpp are stopped: the GPUs are not
      # shareable).
      taints.gpu = {
        key = "nvidia.com/gpu";
        value = "vllm";
        effect = "NoSchedule";
      };
      # Open only the cluster ports on tailscale0; hosts/c4130/vllm opens
      # its own ports there.
      trustTailscale = false;
      extraSANs = [ ];
      # Absolute eviction thresholds: the upstream percentage defaults put
      # this node's small / in DiskPressure (kubelet evicts pods).
      # List every signal: a partial evictionHard zeroes the others.
      kubeletConfig = {
        evictionHard = {
          "memory.available" = "100Mi";
          "nodefs.available" = "5Gi";
          "nodefs.inodesFree" = "5%";
          "imagefs.available" = "5Gi";
          "imagefs.inodesFree" = "5%";
        };
        imageGCHighThresholdPercent = 98;
        imageGCLowThresholdPercent = 97;
      };
      rollout.stage = "full";
      # Nix builds (local and for the other nodes). maxJobs x cores CUDA
      # compiler jobs must fit in nix-daemon's memory cap
      # (hosts/c4130/nix.nix). speedFactor: higher gets picked first.
      nixBuilder = {
        maxJobs = 2;
        cores = 8;
        speedFactor = 4;
        features = [
          "nixos-test"
          "benchmark"
          "big-parallel"
          "kvm"
        ];
      };
    };

    r440 = {
      system = "x86_64-linux";
      lanIP = "10.0.0.239";
      lanInterface = "eno1";
      tailnetIP = "100.81.238.37";
      sshHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKEBW4ZqM6suV2KILiqUgRSOiXs14BvUaZNp3fkE3AuG";
      roles = [
        "etcd"
        "controlPlane"
        "worker"
      ];
      gpu = false;
      kvm = true;
      cri = "containerd";
      keepalivedPriority = 100;
      labels = { };
      taints = { };
      extraSANs = [ ];
      rollout.stage = "full";
      # maxJobs x cores at most 16 CUDA compiler jobs, or the builds run
      # this host out of RAM (hosts/r440/memory.nix caps nix-daemon).
      nixBuilder = {
        maxJobs = 2;
        cores = 8;
        speedFactor = 2;
        features = [
          "nixos-test"
          "benchmark"
          "big-parallel"
          "kvm"
        ];
      };
    };

    m2mini = {
      system = "aarch64-linux";
      lanIP = "10.0.0.147";
      lanInterface = "end0";
      tailnetIP = "100.71.194.116";
      sshHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICzEbLMGd6J5cm5Gsxuvr/YOAk2PkrbUXS4w12HUFr7v";
      roles = [
        "etcd"
        "controlPlane"
        "worker"
      ];
      gpu = false;
      kvm = false;
      cri = "containerd";
      keepalivedPriority = 50;
      labels = { };
      taints = { };
      extraSANs = [ ];
      rollout.stage = "full";
      nixBuilder = {
        maxJobs = 1;
        cores = 4;
        speedFactor = 1;
        features = [
          "benchmark"
          "big-parallel"
        ];
      };
    };

    # The public edge nodes (`edge.nodes`): VPS hosts with no LAN, so no
    # lanIP or lanInterface. They reach the other nodes over the tailnet
    # only. Joining: docs/hosts/vps.md.
    nether = edgeNode // {
      tailnetIP = "100.67.31.4";
      sshHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBPvM8S+yPxImdIkKXWah1UQhYwd7OXDkBDAtvOOf//q";
      # Requests its own kubelet and kube-proxy certs (docs/pki.md#kubelet-bootstrap).
      certs = "bootstrap";
    };

    phoenix = edgeNode // {
      tailnetIP = "100.112.133.106";
      sshHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJYI03csqid9QzAt6LV4Qf+3cnr5yxqAll+GZHCRpkrw";
      # Requests its own kubelet and kube-proxy certs (docs/pki.md#kubelet-bootstrap).
      certs = "bootstrap";
    };

    # An edge node that is also an etcd member and a control plane. Joining
    # etcd: docs/cluster.md#adding-or-removing-an-etcd-member.
    ash = edgeNode // {
      tailnetIP = "100.103.73.68";
      sshHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIChOIYdBfY3uvFnQoQg++emadnDU4MStFd+EXJTXWYm+";
      roles = [
        "etcd"
        "controlPlane"
        "worker"
      ];
      # 2 vCPU and 8 GB of RAM; etcd and the control plane run on the host.
      kubeletConfig = edgeNode.kubeletConfig // {
        systemReserved = {
          cpu = "500m";
          memory = "2Gi";
        };
        kubeReserved = {
          cpu = "200m";
          memory = "512Mi";
        };
      };
    };
  };
}
