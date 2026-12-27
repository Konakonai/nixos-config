{
  hostProfile,
  lib,
  pkgs,
  ...
}:

let
  askPass = lib.getExe' pkgs.kdePackages.ksshaskpass "ksshaskpass";
in
{
  age.identityPaths = [ hostProfile.secrets.identityFile ];

  users.users.${hostProfile.user.userName} = {
    isNormalUser = true;
    description = hostProfile.user.userName;
    shell = pkgs.fish;

    extraGroups = [
      "networkmanager"
      "wheel"
      "audio"
      "video"
    ];
  };

  security.sudo.extraConfig = "Defaults pwfeedback";
  security.sudo.wheelNeedsPassword = false;

  systemd.services."home-manager-${hostProfile.user.userName}" = {
    before = lib.mkForce [ ];
    after = lib.mkAfter [ "systemd-user-sessions.service" ];
  };

  time.timeZone = "Asia/Taipei";
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };
  i18n.supportedLocales = [
    "C.UTF-8/UTF-8"
    "en_US.UTF-8/UTF-8"
    "zh_CN.UTF-8/UTF-8"
  ];

  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
    priority = 100;
  };

  boot.tmp.cleanOnBoot = true;

  services.journald.settings.Journal = {
    SystemMaxUse = "500M";
    MaxRetentionSec = "14day";
  };

  systemd.coredump.settings.Coredump = {
    MaxUse = "200M";
  };

  fileSystems."/".options = lib.mkAfter [
    "noatime"
    "compress=zstd:1"
  ];
  fileSystems."/home".options = lib.mkAfter [
    "noatime"
    "compress=zstd:1"
  ];
  fileSystems."/nix".options = lib.mkAfter [
    "noatime"
    "compress=zstd:1"
  ];

  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;

    wireplumber.extraConfig."51-ldac-hq" = {
      "monitor.bluez.rules" = [
        {
          matches = [ { "device.name" = "~bluez_card.*"; } ];
          actions.update-props."bluez5.a2dp.ldac.quality" = "hq";
        }
      ];
    };

    wireplumber.extraConfig."52-jack-profile-switch" = {
      "wireplumber.settings"."device.restore-profile" = false;
      "wireplumber.components" = [
        {
          name = "device/select-profile-on-route-change.lua";
          type = "script/lua";
          provides = "custom.select-profile-on-route-change";
        }
      ];
      "wireplumber.profiles".main."custom.select-profile-on-route-change" = "required";
    };
    wireplumber.extraScripts."device/select-profile-on-route-change.lua" = ''
      SimpleEventHook {
        name = "custom/select-profile-on-route-change",
        interests = {
          EventInterest {
            Constraint { "event.type", "=", "device-params-changed" },
            Constraint { "event.subject.param-id", "=", "EnumRoute" },
            Constraint { "device.api", "=", "alsa" },
          },
        },
        execute = function (event)
          local source = event:get_source ()
          source:call ("push-event", "select-profile", event:get_subject (), nil)
        end
      }:register ()
    '';
  };

  services.printing.enable = true;

  programs.fish = {
    enable = true;
    useBabelfish = true;
  };
  documentation = {
    nixos.enable = false;
    doc.enable = false;
    info.enable = false;
    man.cache.enable = false;
  };
  programs.vim = {
    enable = true;
    defaultEditor = true;
  };
  programs.ssh.askPassword = askPass;

  environment.variables = {
    GIT_ASKPASS = askPass;
    GIT_EXEC_PATH = "${pkgs.git}/libexec/git-core";
  };

  environment.systemPackages = with pkgs; [
    wget
    curl
    git
    pciutils
    usbutils
    ripgrep
    fd
    jq
    tree
    unzip
    killall
    btop
    fastfetch
    bubblewrap
    imagemagick
    kdePackages.ksshaskpass
  ];
}
