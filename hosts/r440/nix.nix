# Nix on r440: substituters and a hard memory cap on nix-daemon (every
# build, the other nodes' included), with builds first in line for the OOM
# killer. Build concurrency is cluster.nodes.r440.nixBuilder
# (cluster/definition.nix). Remote builds between the nodes are
# modules/cluster/nix-builders.nix.
{ ... }:
{
  # CUDA redist packages (nvcc, cuBLAS, ...) from nixpkgs' CUDA cache, for
  # builds here and for the other nodes (builders-use-substitutes).
  custom.nixCache.cuda.enable = true;
  # The flake's binary cache, read inside the cluster
  # (modules/shared/nix-cache.nix).
  custom.nixCache.enable = true;
  custom.nixCache.inCluster = true;

  # Applies to the whole unit cgroup: the daemon, its connection handlers and
  # every build. MemoryHigh throttles and reclaims first; MemoryMax OOM-kills
  # inside the cgroup (the largest process, i.e. an nvcc/cicc, failing that
  # build). Keep MemoryMax far enough below RAM to leave room for etcd, the
  # control plane, kubelet + pods and the kernel. MemorySwapMax
  # keeps builds from using zram (./memory.nix) to slip past the cap (zram
  # pages aren't charged to the cgroup).
  systemd.services.nix-daemon.serviceConfig = {
    MemoryAccounting = true;
    MemoryHigh = "32G";
    MemoryMax = "36G";
    MemorySwapMax = "4G";
    # Builds inherit this. If the host still runs out of memory, the kernel
    # OOM killer takes a build before etcd, kube-apiserver or the kubelet.
    OOMScoreAdjust = 500;
  };
}
