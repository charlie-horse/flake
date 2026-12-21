# zram swap, and the kubelet settings that let it run with swap on. The
# nix-daemon memory cap is ./nix.nix.
{ ... }:
{
  # zram: compressed swap kept in RAM.
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 25;
    priority = 100;
  };

  # kubelet refuses to start with swap on unless failSwapOn = false (the
  # NixOS kubelet module doesn't handle swap). NoSwap: pods never swap (their
  # cgroups get memory.swap.max = 0); system daemons (etcd, apiserver,
  # builds) may. Merged with the node's kubeletConfig from
  # cluster/definition.nix. Don't drop this while zram is on,
  # and swapoff before rolling back to a generation without it.
  services.kubernetes.kubelet.extraConfig = {
    failSwapOn = false;
    memorySwap.swapBehavior = "NoSwap";
  };
}
