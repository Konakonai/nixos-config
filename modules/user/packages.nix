{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  spicePkgs = inputs.spicetify-nix.legacyPackages.${pkgs.stdenv.hostPlatform.system};
  kwriteconfig = "${pkgs.kdePackages.kconfig}/bin/kwriteconfig6";
  okularPartRc = "${config.xdg.configHome}/okularpartrc";

  python = pkgs.python3.withPackages (
    pythonPackages: with pythonPackages; [
      beautifulsoup4
      ddgs
      ipython
      jupyterlab
      lxml
      matplotlib
      numpy
      openpyxl
      pandas
      pillow
      python-docx
      requests
      rich
      scikit-learn
      scipy
      seaborn
    ]
  );
in
{
  programs.gh.enable = true;

  home.packages = with pkgs; [
    age
    aria2
    zip
    sshfs
    nh
    nvd
    nix-output-monitor
    nix-tree
    lilya.nix-update
    trash-cli
    ripdrag
    unrar
    _7zz
    pigz
    file
    bc
    dig
    duf
    dust
    hyperfine
    lazygit
    lm_sensors
    lsof
    mtr
    nvme-cli
    openssl
    playerctl
    restic
    smartmontools
    sqlite
    tealdeer
    yq-go
    poppler-utils
    ffmpeg-full
    typst
    tinymist
    wl-clipboard
    officecli

    gcc
    rustup
    go
    nodejs
    python
    uv
    ruff
    shellcheck
    shfmt
    statix
    deadnix
    nixfmt
    lua
    android-tools
    google-cloud-sdk

    chromium
    brave-origin

    calibre
    file-roller
    foliate
    gimp
    gnome-font-viewer
    hyprpicker
    jellyfin-desktop
    kdePackages.okular
    lilya.celluloid-gl
    lilya.localsend-no-csd
    loupe
    mcomix
    obsidian
    pavucontrol
    qgis
    resources
    splayer-next
    thunderbird
    zoom-us
  ];

  dconf.settings."io/github/celluloid-player/celluloid" = {
    mpv-config-enable = false;
  };
  xdg.configFile = {
    "celluloid/scripts/autoload.lua".source =
      "${pkgs.mpvScripts.autoload}/share/mpv/scripts/autoload.lua";
    "mpv/scripts/autoload.lua".source = "${pkgs.mpvScripts.autoload}/share/mpv/scripts/autoload.lua";
  };

  home.activation.configureOkular = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p ${lib.escapeShellArg config.xdg.configHome}

    ${kwriteconfig} --file ${lib.escapeShellArg okularPartRc} --group PageView --key ViewMode Facing
    ${kwriteconfig} --file ${lib.escapeShellArg okularPartRc} --group PageView --key MouseMode TextSelect
    ${kwriteconfig} --file ${lib.escapeShellArg okularPartRc} --group PageView --key TrimMargins --type bool true
    ${kwriteconfig} --file ${lib.escapeShellArg okularPartRc} --group Zoom --key ZoomMode 2
  '';

  programs.spicetify = {
    enable = true;
    wayland = true;
    theme = spicePkgs.themes.catppuccin;
    colorScheme = "latte";
  };
}
