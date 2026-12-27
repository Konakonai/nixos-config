{ inputs, pkgs, ... }:

let
  spicePkgs = inputs.spicetify-nix.legacyPackages.${pkgs.stdenv.hostPlatform.system};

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
    foot
    gimp
    gnome-font-viewer
    hyprpicker
    jellyfin-desktop
    kdePackages.okular
    lilya.celluloid-gl
    lilya.localsend-no-csd
    loupe
    mcomix
    nemo-with-extensions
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

  programs.okular = {
    enable = true;
    package = null;
    general = {
      viewMode = "Facing";
      zoomMode = "fitPage";
      mouseMode = "TextSelect";
    };
  };
  programs.plasma.configFile.okularpartrc.PageView.TrimMargins = true;

  programs.spicetify = {
    enable = true;
    wayland = true;
    theme = spicePkgs.themes.catppuccin;
    colorScheme = "latte";
  };
}
