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

  # Manage all substituters in one ordered list below so niri-flake does not
  # prepend duplicate niri-epireyn.cachix.org entries ahead of domestic mirrors.
  niri-flake.cache.enable = false;

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];

    # CERNET-peered mirrors first (measured ~54 MB/s USTC, ~16 MB/s TUNA vs
    # <1 MB/s SJTU), then upstream cache.nixos.org for brand-new paths not yet
    # mirrored, then project cachix caches. mkForce drops the duplicate trailing
    # https://cache.nixos.org/ default.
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

    # Fail fast on hung mirrors/streams instead of blocking 300s per path.
    connect-timeout = 10;
    stalled-download-timeout = 30;
    # Cap concurrent substituter HTTP connections (default 25) so mirrors like
    # USTC don't drop TLS handshakes and streams don't starve on cellular links.
    http-connections = 8;
    # Don't let a single transient proxy TLS EOF on cachix negative-cache a
    # miss for the default 3600s and force a 10-minute local C++/Rust compile.
    narinfo-cache-negative-ttl = 60;
  };

  # Fixed-output `fetchurl` builders read NIX_CURL_FLAGS from nix-daemon's
  # environment: avoid HTTP/2 stream resets (e.g. oaistatic.com) and abort
  # throttled TCP connections so `curl --retry --continue-at -` recovers.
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
  # Defer heavy store GC and hardlink optimisation until on mains power.
  systemd.services.nix-gc.unitConfig.ConditionACPower = true;
  systemd.services.nix-optimise.unitConfig.ConditionACPower = true;
  nixpkgs.config.allowUnfree = true;
}
