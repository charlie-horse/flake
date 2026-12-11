# bge-m3 text embeddings on the GPUs: nixpkgs' llama-cpp service
# (llama.cpp's llama-server) with an OpenAI-style /v1/embeddings API.
# Weights are placed by hand: docs/hosts/c4130-vllm.md#bge-m3-embeddings.
{ lib, pkgs, ... }:
let
  port = 8001;
  dir = "/var/lib/llama-cpp-models";
  cuda = pkgs.cudaPackages_12_6;
  # CUDA build for sm_70 only; the CUDA libraries come from the binary cache.
  package =
    (pkgs.llama-cpp.override {
      cudaSupport = true;
      cudaPackages = cuda;
    }).overrideAttrs
      (old: {
        cmakeFlags =
          builtins.filter (f: !(lib.hasPrefix "-DCMAKE_CUDA_ARCHITECTURES" f)) old.cmakeFlags
          ++ [ (lib.cmakeFeature "CMAKE_CUDA_ARCHITECTURES" "70") ];
      });
in
{
  services.llama-cpp = {
    enable = true;
    inherit package port;
    host = "0.0.0.0";
    model = "${dir}/bge-m3-Q8_0-GGUF/bge-m3-q8_0.gguf";
    extraFlags = [
      "--embedding"
      "--alias"
      "bge-m3"
      # bge-m3 reads up to 8192 tokens; one input must fit one batch.
      "--ctx-size"
      "32768"
      "--parallel"
      "4"
      "--batch-size"
      "8192"
      "--ubatch-size"
      "8192"
      "--flash-attn"
      "on"
      "--n-gpu-layers"
      "999"
      # Embeddings need no prompt cache in RAM.
      "--cache-ram"
      "0"
      "--no-ui"
    ];
  };

  # One GPU: splitting the model over both takes more memory in total.
  systemd.services.llama-cpp.environment = {
    CUDA_DEVICE_ORDER = "PCI_BUS_ID";
    CUDA_VISIBLE_DEVICES = "1";
  };

  systemd.tmpfiles.rules = [ "d ${dir} 0755 root root -" ];

  # Same interfaces as vLLM's API. The API has no authentication.
  networking.firewall.interfaces = lib.genAttrs [ "eno1" "tailscale0" ] (_: {
    allowedTCPPorts = [ port ];
  });
}
