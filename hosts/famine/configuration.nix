# famine's system: hardware options, services, custom.* switches,
# packages and session variables.
{
  pkgs,
  lib,
  config,
  ...
}:
{
  environment.etc.hosts.mode = "0644";
  networking.firewall.enable = false;
  boot.extraModulePackages = with config.boot.kernelPackages; [ v4l2loopback ];
  boot.supportedFilesystems = [ "ntfs" ];
  boot.kernelParams = [ "nvidia_drm.fbdev=1" ];

  # Qt plugin paths for the installed profiles. The theme is set with
  # QT_QPA_PLATFORMTHEME below.
  qt.enable = true;

  services = {
    gnome.gnome-keyring.enable = true;
    tailscale.enable = true;
    udev.packages = [ pkgs.qmk-udev-rules ];
  };

  custom = {
    bluetooth.enable = true;
    cpu = "amd";
    gpu = "nvidia";
    cuda.enable = true;
    virtualisation.enable = true;

    user.name = "charlie";
    theme.colorscheme = "shadotheme";

    neovim.enable = true;
    neovim.dev = true;
    direnv.enable = true;
    networkmanager.enable = true;
    audio.enable = true;
    udisks.enable = true;

    gaming.enable = true;
    steam = true;
    star-citizen.enable = true;

    # The cluster's binary cache after cache.nixos.org; netrc: sops key
    # nix-cache-netrc in secrets/famine.yaml.
    nixCache.enable = true;

    # Needs sops key pam-yubikeys in secrets/famine.yaml to turn on; while
    # off, login and sudo take the password only. docs/hosts/famine.md#yubikey
    yubikey.enable = false;
  };

  programs.dconf.enable = true;
  environment.systemPackages = with pkgs; [
    gcc
    clang
    protontricks
    nautilus
    orchis-theme
    capitaine-cursors
    lxappearance

    prusa-slicer
    gparted
    ledger-live-desktop
    protonup-qt
    # proton-vpn where nixpkgs has it, else the deprecated alias.
    (pkgs.proton-vpn or protonvpn-gui)
    parsec-bin
    obs-studio
    imv
    mpv
    gimp
    #kicad
    lutris
    sioyek
    spotify
    libreoffice
    google-chrome
    firefox
    blender
    #obsidian
    eww
    prismlauncher
    #yuzu-early-access
    #(discord.override { withVencord = true; })
    discord
    rustup
  ];
  environment.variables = with config.custom; {
    "RUSTUP_HOME" = "${xdg.data}/rustup";
    "CARGO_HOME" = "${xdg.data}/cargo";
    "NPM_CONFIG_USERCONFIG" = "${xdg.config}/npm/npmrc";
    "GTK2_RC_FILES" = "${xdg.config}/gtk-2.0/gtkrc";
    # Qt follows the GTK theme via Qt's built-in GTK 3 platform theme; the
    # qt module has no "gtk3" value.
    "QT_QPA_PLATFORMTHEME" = "gtk3";
  };
  environment.sessionVariables = {
    WLR_NO_HARDWARE_CURSORS = "1";
  };
  custom.user.configFile."npm/npmrc".text = with config.custom; ''
    prefix=${xdg.data}/npm
    cache=${xdg.cache}/npm
    init-module=${xdg.config}/npm/config/npm-init.js
  '';

  xdg.sounds.enable = true;
  xdg.portal.enable = true;
  security.polkit.enable = true;
  systemd = {
    user.services.polkit-gnome-authentication-agent-1 = {
      description = "polkit-gnome-authentication-agent-1";
      wantedBy = [ "graphical-session.target" ];
      wants = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      serviceConfig = {
        Type = "simple";
        ExecStart = "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1";
        Restart = "on-failure";
        RestartSec = 1;
        TimeoutStopSec = 10;
      };
    };
  };
}
