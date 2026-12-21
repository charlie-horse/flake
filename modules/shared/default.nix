# Modules every host gets. Desktops import this directory through
# lib/mkHost.nix; servers import the same files one by one in
# modules/server/default.nix. A new file here goes in both lists.
{
  imports = [
    ./ssh.nix
    ./admin.nix
    ./auth
    ./nix-cache.nix
    ./sops.nix
    ./yubikey-tools.nix
    ./neovim
  ];
}
