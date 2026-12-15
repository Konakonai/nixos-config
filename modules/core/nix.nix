{
  config,
  hostProfile,
  lib,
  ...
}:

let
  encryptedGithubAccessTokenConfig = ../../secrets/nix-github-access-token.conf.age;
in

{
  age.secrets.nix-github-access-token-conf = {
    file = encryptedGithubAccessTokenConfig;
    path = "/run/nix-github-access-token.conf";
    owner = hostProfile.user.userName;
    group = hostProfile.user.group;
    mode = "0400";
    symlink = false;
  };

  niri-flake.cache.enable = false;

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];

    substituters = lib.mkForce [
      "https://mirrors.ustc.edu.cn/nix-channels/store"
      "https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store"
      "https://cache.nixos.org"
      "https://nononix.cachix.org"
      "https://niri-epireyn.cachix.org"
      "https://noctalia.cachix.org"
    ];

    trusted-public-keys = lib.mkForce [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "nononix.cachix.org-1:1G+uCNOaqSof+ti6QJgDgdqdtku32gtX4HFur5YqSJc="
      "niri-epireyn.cachix.org-1:tlVyFN7CtsDT+ZcLPS+ekFWeT1X6X4OqvWqbBMyIzFA="
      "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
    ];

    connect-timeout = 10;
    stalled-download-timeout = 30;
    http-connections = 10;
    narinfo-cache-negative-ttl = 3600;
    fallback = true;
    fsync-metadata = false;

    max-jobs = 4;
    cores = 8;
  };

  systemd.services.nix-daemon.serviceConfig = {
    OOMScoreAdjust = 500;
    MemoryHigh = "20G";
    MemoryMax = "24G";
  };

  systemd.tmpfiles.rules = [
    "h /nix/var/nix/db - - - - +C"
  ];

  systemd.services.nix-daemon.environment.NIX_CURL_FLAGS =
    "--http1.1 --speed-time 30 --speed-limit 10240";

  nix.extraOptions = ''
    !include ${config.age.secrets.nix-github-access-token-conf.path}
  '';

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };

  nix.optimise.automatic = true;
  systemd.services.nix-gc.unitConfig.ConditionACPower = true;
  systemd.services.nix-optimise.unitConfig.ConditionACPower = true;
  nixpkgs.config.allowUnfree = true;
}
