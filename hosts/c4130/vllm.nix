# Host values for the vLLM service. The modules, packages, models and the
# Python environment live in vllm-sm70's flake (input `vllm-sm70`, nix/ there).
# Docs: docs/hosts/c4130-vllm.md
{ config, inputs, ... }:
let
  dir = "/var/lib/vllm/models";
  qwen4 =
    {
      path,
      # Tokenizer and config. LMCache keys its cache on this folder, so
      # each set of weights gets its own copy.
      hf ? "${dir}/Qwen4-35B-A3B-hf",
      mtp ? null,
      # A DFlash2 draft folder; it replaces MTP.
      dflash ? null,
    }:
    {
      inherit path;
      gguf = true;
      # vLLM picks KV blocks of 2112 tokens for this model with the NVFP4
      # KV cache, 2240 with a DFlash2 draft (its startup log: "kv lcm block
      # sizes"); the chunk must be a multiple of that.
      lmcacheChunkSize = if dflash == null then 2112 else 2240;
      asyncScheduling = true;
      maxModelLen = 1048576;
      # Leaves room for bge-m3 on GPU 1 (./llama-cpp.nix).
      gpuMemoryUtilization = 0.83;
      maxNumSeqs = 8;
      maxNumBatchedTokens = 8192;
      env = {
        CUDA_DEVICE_ORDER = "PCI_BUS_ID";
        VLLM_SKIP_P2P_CHECK = "0";
        VLLM_PLUGINS = "sm70,gguf,requests";
      };
      args = [
        "--tokenizer"
        hf
        "--hf-config-path"
        hf
        # 4-bit KV cache, including the indexer's keys: about 3.7x the
        # tokens of fp16 (vllm-sm70 docs/nix.md).
        "--kv-cache-dtype"
        "nvfp4"
        "--attention-config"
        ''{"indexer_kv_dtype":"nvfp4"}''
        # While other requests run, a long prompt is read at most 2048
        # tokens per step, so the others keep getting tokens between its
        # steps. A prompt that runs alone still uses the whole batch.
        "--long-prefill-token-threshold"
        "2048"
        "--speculative-config"
        (builtins.toJSON (
          if dflash != null then
            {
              method = "dflash";
              model = dflash;
              num_speculative_tokens = 7;
              # 7 draft tokens for one request, 3 when several run at once.
              num_speculative_tokens_per_batch_size = [
                [
                  1
                  1
                  7
                ]
                [
                  2
                  8
                  3
                ]
              ];
              # The draft's own cache stays fp16 next to the NVFP4 one.
              kv_cache_dtype = "auto";
              draft_sample_method = "probabilistic";
            }
          else
            {
              method = "mtp";
              num_speculative_tokens = 1;
            }
            // (if mtp == null then { } else { model = mtp; })
        ))
        "--reasoning-parser"
        "qwen3"
        "--tool-call-parser"
        "qwen3_coder"
        "--limit-mm-per-prompt"
        ''{"image":1,"video":0}''
        "--mm-processor-kwargs"
        ''{"max_pixels":1048576}''
      ];
    };
  uncensored = "${dir}/Qwen4-35B-A3B-UNCENSORED-Q4_K_M";
in
{
  imports = [
    inputs.vllm-sm70.nixosModules.vllm # also imports nixosModules.lmcache
    inputs.vllm-requests.nixosModules.default
  ];

  # Page at /admin/requests that lists and cancels running requests
  # (docs/hosts/c4130-vllm.md#request-manager). The active model's
  # VLLM_PLUGINS must name `requests`; the module refuses one that doesn't.
  services.vllm-requests = {
    enable = true;
    tokenFile = config.sops.secrets.vllm-requests-token.path;
  };

  services.vllm-sm70 = {
    enable = true;
    # Only one model fits on the GPUs at a time. Every entry's weights stay
    # on disk, so switching back (e.g. to "inkling-2-mini-uncensored") is
    # this one line.
    activeModel = "qwen4-35b-a3b-uncensored";

    # Interfaces the API is open on. The API has no authentication.
    firewallInterfaces = [
      "eno1"
      "tailscale0"
    ];
    # Concurrent sequences. Above 2, the M<=2 decode fast paths
    # (VLLM_SM70_MODELOPT_NVFP4_GEMV, ..._MOE_QPN_DECODE) give way to the
    # batched kernels: more total throughput, less speed per request.
    models.flint.maxNumSeqs = 20;
    # Serves Flint with vllm-sm70's sm_70 model class (--hf-overrides);
    # upstream's FlintForCausalLM needs FlashInfer and bf16, which V100 lacks.
    # `args` replaces the module's Flint list (nix/module.nix in vllm-sm70),
    # so keep this a copy of it plus --hf-overrides. The module's common
    # args already add `--dtype half`.
    models.flint.args = [
      "--kv-cache-dtype"
      "auto"
      "--enable-prompt-tokens-details"
      "--tool-call-parser"
      "glm47"
      "--reasoning-parser-plugin"
      "vllm_sm70.reasoning"
      "--reasoning-parser"
      "glm47_sm70"
      "--exclude-tools-when-tool-choice-none"
      "--override-generation-config"
      ''{"temperature":1.0,"top_p":0.95,"top_k":20}''
      "--hf-overrides"
      ''{"architectures":["FlintSm70ForCausalLM"]}''
    ];

    # Qwen4-35B-A3B GGUF builds with their vision tower (an mmproj-*.gguf
    # found next to the model file), served through vllm-sm70's GGUF plugin.
    # The HF dir holds the tokenizer and config. `mtp` is a separate MTP
    # draft file, for builds that ship it outside the model file. `dflash`
    # is a DFlash2 draft folder (vllm-sm70 docs/nix.md), used instead of MTP.
    # Weights are placed by hand: docs/hosts/c4130-vllm.md#running-a-custom-model.
    # The module adds --dtype half, TP2, --enable-prefix-caching and
    # --enable-auto-tool-choice.
    models."qwen4-35b-a3b" = qwen4 {
      path = "${dir}/Qwen4-35B-A3B-UD-Q5_K_M/Qwen4-35B-A3B-UD-Q5_K_M-00001-of-00002.gguf";
    };
    # dealignai's uncensored Q4_K_M build.
    models."qwen4-35b-a3b-uncensored" = qwen4 {
      path = "${uncensored}/Qwen4-35B-A3B-Q4_K_M.gguf";
      hf = "${uncensored}/hf";
      mtp = "${uncensored}/mtp-Qwen4-35B-A3B-Q8_0.gguf";
      # RadixArk/Qwen4-35B-A3B-Dflash2 at 162f0a55c9d0649a91eaf7d4514df15f6c5c95c8.
      dflash = "${dir}/Qwen4-35B-A3B-Dflash2";
    };
  };

  # Key of secrets/c4130.yaml; vllm.service reads it as a credential.
  sops.secrets.vllm-requests-token = { };

  # Enabled by the active model's `lmcache` field.
  services.lmcache-sm70 = {
    # L1 is pinned RAM, allocated in full at startup. Keep L1 + the active
    # model's vLLM RAM peak + ~30 GB under 125 GB.
    l1SizeGb = 64;
    # L2 lives on the root disk; keep it small. The pruner trims it to
    # <= 80% of this.
    l2SizeGb = 32;
    # Dashboard (8081); no authentication.
    ui.firewallInterfaces = [
      "eno1"
      "tailscale0"
    ];
  };
}
