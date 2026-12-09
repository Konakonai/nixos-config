{
  config,
  hostProfile,
  lib,
  pkgs,
  ...
}:

let
  runtimeDir = "/run/mihomo";
  configFile = "${runtimeDir}/config.yaml";
  proxiesFile = config.age.secrets.mihomo-proxies.path;
  urnetworkApiKeyFile = config.age.secrets.urnetwork-api-key.path;
  configBeforeProxies = ./config-before-proxies.yaml;
  configAfterProxies = ./config-after-proxies.yaml;
  configExtraProviders = ./config-extra-providers.yaml;
  encryptedProxies = ../../../secrets/mihomo-proxies.yaml.age;
  encryptedUrnetworkApiKey = ../../../secrets/urnetwork-api-key.age;
  urnetworkStateDir = "/var/lib/urnetwork-tr";
  urnetworkProviderFile = "${urnetworkStateDir}/provider.yaml";
  urnetworkGroup = "urnetwork-tr";
  pickerPython = pkgs.python3.withPackages (ps: [ ps.pyyaml ]);
  pickerBin = pkgs.writeShellApplication {
    name = "urnetwork-tr-picker";
    runtimeInputs = [
      pickerPython
      pkgs.android-tools
      pkgs.curl
    ];
    text = ''
      exec python3 ${../../../scripts/urnetwork-tr-picker.py} \
        --api-key-file ${urnetworkApiKeyFile} \
        --provider-file ${urnetworkProviderFile} \
        --state-file ${urnetworkStateDir}/state.json \
        --lock-file ${urnetworkStateDir}/.picker.lock \
        --mihomo-config ${configFile} \
        --group ${urnetworkGroup} \
        --adb-vendor-keys ${lib.escapeShellArg "${hostProfile.user.homeDirectory}/.android/adbkey"} \
        "$@"
    '';
  };
  pickerCli = pkgs.writeShellApplication {
    name = "ur-tr-pick";
    text = ''
      if [ "$(id -u)" -eq 0 ]; then
        exec ${lib.getExe pickerBin} "$@"
      fi
      exec /run/wrappers/bin/sudo ${lib.getExe pickerBin} "$@"
    '';
  };
  restartTriggers = [
    configBeforeProxies
    configAfterProxies
    configExtraProviders
    encryptedProxies
  ];
in
{
  users.groups.${urnetworkGroup} = { };

  systemd.tmpfiles.rules = [
    "d ${urnetworkStateDir} 0750 root ${urnetworkGroup} -"
  ];

  environment.systemPackages = [ pickerCli ];

  age.secrets.mihomo-proxies = {
    file = encryptedProxies;
    owner = "root";
    group = "root";
    mode = "0400";
  };

  age.secrets.urnetwork-api-key = {
    file = encryptedUrnetworkApiKey;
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
      pkgs.gawk
    ];
    inherit restartTriggers;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      install -d -m 0750 -o root -g ${urnetworkGroup} ${urnetworkStateDir}
      if [ ! -f ${urnetworkProviderFile} ]; then
        printf 'proxies: []\n' > ${urnetworkProviderFile}
        chown root:${urnetworkGroup} ${urnetworkProviderFile}
        chmod 0640 ${urnetworkProviderFile}
      fi
      bash ${../../../scripts/generate-mihomo-config.sh} \
        ${configBeforeProxies} \
        ${proxiesFile} \
        ${configAfterProxies} \
        ${configFile} \
        ${configExtraProviders}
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
    environment = {
      SKIP_SYSTEM_IPV6_CHECK = "1";
      SAFE_PATHS = urnetworkStateDir;
    };
    serviceConfig = {
      SupplementaryGroups = [ urnetworkGroup ];
      BindReadOnlyPaths = [ urnetworkStateDir ];
      Restart = "on-failure";
      RestartSec = "2s";
      LogRateLimitIntervalSec = "30s";
      LogRateLimitBurst = 1000;
    };
  };

  systemd.services.urnetwork-tr-picker = {
    description = "Pick a clean URnetwork Turkey proxy and reload Mihomo";
    after = [
      "network-online.target"
      "mihomo.service"
    ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe pickerBin;
      TimeoutStartSec = "15min";
    };
  };

  systemd.timers.urnetwork-tr-picker = {
    description = "Periodically verify and refresh the URnetwork Turkey proxy";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "30min";
      RandomizedDelaySec = "2min";
      Persistent = true;
    };
  };

  systemd.services.NetworkManager-wait-online.enable = false;
}
