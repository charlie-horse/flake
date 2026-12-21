# OCI images of the ATProto services (k8s/components/apps/atproto/) and
# Open Terminal (k8s/components/apps/open-terminal.nix), built from upstream
# sources and pushed to GHCR by .github/workflows/atproto-images.yml.
# Name -> image derivation; parts/packages.nix exposes each as <name>-image.
# pkgsUnstable: nixpkgs-unstable, for the Rust toolchain these need.
# tangled: the `tangled` input's packages (null: no spindle image).
{
  pkgs,
  pkgsUnstable,
  tangled,
}:
import ./tranquil-pds.nix { inherit pkgs pkgsUnstable; }
// import ./tangled-knot.nix { inherit pkgs pkgsUnstable; }
// import ./atcr.nix { inherit pkgs; }
// pkgs.lib.optionalAttrs (tangled != null) (import ./tangled-spindle.nix { inherit pkgs tangled; })
// {
  open-terminal = import ./open-terminal.nix { inherit pkgs; };
}
