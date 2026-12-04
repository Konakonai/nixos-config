{
  config,
  lib,
  pkgs,
  ...
}:

let
  runtimeDir = "/run/mihomo";
  configFile = "${runtimeDir}/config.yaml";
  proxiesFile = config.age.secrets.mihomo-proxies.path;
  configBeforeProxies = ./config-before-proxies.yaml;
  configAfterProxies = ./config-after-proxies.yaml;
  encryptedProxies = ../../../secrets/mihomo-proxies.yaml.age;
  restartTriggers = [
    configBeforeProxies
    configAfterProxies
    encryptedProxies
  ];
in
{
  age.secrets.mihomo-proxies = {
    file = encryptedProxies;
    owner = "root";
    group = "root";
    mode = "0400";
  };

  systemd.services.mihomo-config = {
    description = "Generate Mihomo runtime configuration";
    before = [ "mihomo.service" ];
    requiredBy = [ "mihomo.service" ];
    path = [
      pkgs.bash
      pkgs.coreutils
    ];
    inherit restartTriggers;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      bash ${../../../scripts/generate-mihomo-config.sh} \
        ${configBeforeProxies} \
        ${proxiesFile} \
        ${configAfterProxies} \
        ${configFile}
    '';
  };

  services.mihomo = {
    enable = true;
    tunMode = true;
    inherit configFile;
    webui = pkgs.metacubexd;
  };

  systemd.services.mihomo = {
    requires = lib.mkForce [ "mihomo-config.service" ];
    after = lib.mkForce [
      "network.target"
      "mihomo-config.service"
    ];
    inherit restartTriggers;
    environment.SKIP_SYSTEM_IPV6_CHECK = "1";
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = "2s";
      LogRateLimitIntervalSec = "30s";
      LogRateLimitBurst = 1000;
    };
  };

  systemd.services.NetworkManager-wait-online.enable = false;
}
