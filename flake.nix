{
  inputs = {
    # Two nixpkgs, pinned by flake.lock (`nix flake update <name>` moves one):
    #   nixpkgs           the servers and the per-system packages.
    #   nixpkgs-unstable  only the desktops, their ISOs and the flake-level
    #                     `lib`. Every desktop-side input follows it.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    # Only lib from it, for the module system that wires the outputs.
    flake-parts.url = "github:hercules-ci/flake-parts";
    flake-parts.inputs.nixpkgs-lib.follows = "nixpkgs";

    # ---- Desktops (mkHost) ----------------------------------------------
    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs-unstable";

    generators.url = "github:nix-community/nixos-generators";
    generators.inputs.nixpkgs.follows = "nixpkgs-unstable";

    # ---- Secrets (every host) --------------------------------------------
    # sops-nix (modules/shared/sops.nix) decrypts secrets/*.yaml on the hosts.
    # Must follow `nixpkgs`, not nixpkgs-unstable: modules/shared/sops.nix
    # takes its sops tools from sops-nix's nixpkgs, on the desktops too.
    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";

    # ---- Servers (mkServer) ----------------------------------------------
    # All on `nixpkgs`.

    # vLLM for V100 GPUs (packages + nixosModules.vllm/lmcache).
    # Must not follow `nixpkgs`: vllm-sm70 builds with its own pinned nixpkgs.
    # Tracks the gated branch `latest` or a pinned rev. docs/hosts/c4130-vllm.md.
    vllm-sm70.url = "github:charlie-horse/vllm-sm70/711a198ff327d1b1dd0080420974b64e3379bd43";
    # The request manager page for vLLM (hosts/c4130/vllm.nix).
    vllm-requests.url = "github:charlie-horse/vllm-requests/f353327c46107d11713e4985e43baa06c79f2416";
    vllm-requests.inputs.nixpkgs.follows = "nixpkgs";

    # m2mini's Asahi (Apple Silicon) support, pinned to a rev.
    apple-silicon-m2mini.url = "github:nix-community/nixos-apple-silicon/57a14ae9be0eaf7bf66e95490ed2d7c6f4bd4c9e";
    apple-silicon-m2mini.inputs.nixpkgs.follows = "nixpkgs";

    # Placeholder dir without firmware.cpio (proprietary, never committed).
    # Deploy on m2mini with
    #   --override-input m2mini-vendorfw path:/boot/vendorfw
    # docs/hosts/m2mini.md#vendor-firmware.
    m2mini-vendorfw.url = "path:./hosts/m2mini/vendorfw";
    m2mini-vendorfw.flake = false;

    # niks3's client, the same release as its server image
    # (k8s/components/apps/nix-cache/settings.nix).
    niks3.url = "github:Mic92/niks3/v1.19.0";
    niks3.inputs.nixpkgs.follows = "nixpkgs";

    # Declarative disk layout for hosts installed with nixos-anywhere
    # (hosts/vps/disk.nix). docs/hosts/vps.md.
    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs";

    # The Tangled spindle (CI runner) image, pkgs/images/
    # tangled-spindle.nix: the Tangled monorepo at a release tag. No
    # nixpkgs.follows, so the spindle and its microVM image are upstream's
    # tested set; move it with the tag.
    tangled.url = "git+https://tangled.org/@tangled.org/core?ref=refs/tags/v1.20.1";

    # Kubernetes manifests in Nix (k8s/ renders every in-cluster resource).
    catenix.url = "github:charlie-horse/catenix";
    # The renders (helm, kubeconform) use the servers' nixpkgs.
    catenix.inputs.nixpkgs.follows = "nixpkgs";
  };

  # flake-parts: ./parts/hosts.nix holds `lib` and nixosConfigurations,
  # ./parts/packages.nix the per-system packages, ./parts/k8s.nix the
  # system-independent k8s render (`k8s`), ./parts/checks.nix the checks.
  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      imports = [
        ./parts/hosts.nix
        ./parts/packages.nix
        ./parts/k8s.nix
        ./parts/checks.nix
      ];
    };
}
