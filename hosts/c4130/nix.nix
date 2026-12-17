# Nix on c4130: substituters and a memory cap on builds. Remote builds
# between the nodes are modules/cluster/nix-builders.nix.
{ ... }:
{
  # Substitutes from the binary cache inside the cluster
  # (modules/system/nix-cache.nix). docs/build-cache.md#binary-cache.
  custom.nixCache.enable = true;
  custom.nixCache.inCluster = true;
  # CUDA redist packages (nvcc, cuBLAS, ...) from nixpkgs' CUDA cache.
  custom.nixCache.cuda.enable = true;

  # Applies to the whole nix-daemon cgroup: the daemon and every build, the
  # other nodes' included. MemoryHigh throttles first; MemoryMax OOM-kills
  # a build (the largest process) instead of vLLM. Keep
  # maxJobs x cores (cluster/definition.nix) within it.
  systemd.services.nix-daemon.serviceConfig = {
    MemoryAccounting = true;
    MemoryHigh = "28G";
    MemoryMax = "32G";
    MemorySwapMax = "0";
    OOMScoreAdjust = 500;
  };
}
