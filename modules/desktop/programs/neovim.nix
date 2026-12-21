# The desktops put xclip on nvim's PATH (modules/shared/neovim).
{ lib, ... }:
{
  custom.neovim.xclip = lib.mkDefault true;
}
