{
  config,
  hostProfile,
  lib,
  pkgs,
  ...
}:

let
  thermalProfile = pkgs.writeShellScriptBin "thermal-profile" ''
    set -eu

    powerprofilesctl="${pkgs.power-profiles-daemon}/bin/powerprofilesctl"

    notify() {
      ${pkgs.libnotify}/bin/notify-send \
        --app-name=thermal-profile \
        "Thermal profile" \
        "$1" >/dev/null 2>&1 || true
    }

    current_profile() {
      "$powerprofilesctl" get 2>/dev/null || echo balanced
    }

    set_profile() {
      profile="$1"
      case "$profile" in
        balanced)
          label="Balanced"
          ;;
        performance)
          label="Performance"
          ;;
        power-saver)
          label="Power saver"
          ;;
        *)
          echo "unknown thermal profile: $profile" >&2
          exit 2
          ;;
      esac

      "$powerprofilesctl" set "$profile"
      echo "$profile"
      notify "$label"
    }

    case "''${1:-toggle}" in
      toggle)
        case "$(current_profile)" in
          performance)
            set_profile balanced
            ;;
          *)
            set_profile performance
            ;;
        esac
        ;;
      balanced|performance|power-saver)
        set_profile "$1"
        ;;
      status)
        current_profile
        if [ -r /sys/firmware/acpi/platform_profile ]; then
          printf 'platform_profile='
          cat /sys/firmware/acpi/platform_profile
        fi
        ;;
      *)
        echo "usage: thermal-profile [toggle|balanced|performance|power-saver|status]" >&2
        exit 2
        ;;
    esac
  '';

  python = pkgs.python3.withPackages (ps: [ ps.dbus-next ]);
  powerSaverCpuCommand = "${python}/bin/python3 ${../../scripts/power-saver-cpu.py}";

  internalUsbRule =
    { vendor, product }:
    ''ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="${vendor}", ATTR{idProduct}=="${product}", ATTR{power/control}="auto"'';

  inherit (hostProfile.graphics.nvidia) pci;
  hexByte = value: lib.fixedWidthString 2 "0" (lib.toLower (lib.toHexString value));
  pciAddress = "0000:${hexByte pci.bus}:${hexByte pci.device}.${toString pci.function}";

  onExternalPower = "${pkgs.bash}/bin/bash ${../../scripts/external-power.sh}";
  applyDgpuPolicy = pkgs.writeShellScript "dgpu-runtime-pm" ''
    set -eu
    control=/sys/bus/pci/devices/${pciAddress}/power/control
    [ -w "$control" ] || exit 0
    has_connected_display() {
      for status_file in /sys/bus/pci/devices/${pciAddress}/drm/card*/card*-*/status; do
        [ -r "$status_file" ] || continue
        read -r status < "$status_file" || continue
        if [ "$status" = connected ]; then
          return 0
        fi
      done
      return 1
    }
    if ${onExternalPower} && has_connected_display; then
      echo on > "$control"
    else
      echo auto > "$control"
    fi
  '';
in
{
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  services.upower.enable = true;
  services.power-profiles-daemon.enable = true;
  systemd.services.power-profiles-daemon.serviceConfig.ExecStart = [
    ""
    "${config.services.power-profiles-daemon.package}/libexec/power-profiles-daemon --disable-upower"
  ];
  services.thermald.enable = true;

  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchDocked = "ignore";
    HandleLidSwitchExternalPower = "ignore";
  };

  powerManagement.powertop.enable = false;

  boot.extraModprobeConfig = ''
    options iwlwifi power_save=1
    options snd_hda_intel power_save=1 power_save_controller=Y
  '';

  boot.kernel.sysctl = {
    "kernel.nmi_watchdog" = 0;
    "vm.dirty_writeback_centisecs" = 1500;
    "vm.page-cluster" = 0;
    "vm.swappiness" = 100;
    "vm.dirty_background_bytes" = 268435456;
    "vm.dirty_bytes" = 1073741824;
  };

  environment.systemPackages = [ thermalProfile ];

  services.udev.extraRules = ''
    ${lib.concatMapStringsSep "\n" internalUsbRule hostProfile.usb.internalDevices}

    ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_interface", ATTR{bInterfaceClass}=="03", TEST=="../power/control", RUN+="${pkgs.runtimeShell} -c 'echo on > /sys$devpath/../power/control'"

    ACTION=="add|change", SUBSYSTEM=="input", ATTRS{name}=="Xbox Wireless Controller", ENV{ID_INPUT_JOYSTICK}="1", ENV{ID_INPUT_GAMEPAD}="1", TAG+="uaccess"

    ACTION=="bind", SUBSYSTEM=="pci", KERNEL=="${pciAddress}", RUN+="${applyDgpuPolicy}"
    ACTION=="change", SUBSYSTEM=="power_supply", KERNEL=="ADP0", RUN+="${applyDgpuPolicy}"
    ACTION=="change", SUBSYSTEM=="power_supply", KERNEL=="ucsi-source-psy-*", RUN+="${applyDgpuPolicy}"
    ACTION=="change", SUBSYSTEM=="drm", RUN+="${applyDgpuPolicy}"
  '';

  systemd.services.power-saver-cpu = {
    description = "Step down performance on AC unplug and apply power-saver CPU/PCIe policy on battery";
    wantedBy = [ "graphical.target" ];
    wants = [
      "upower.service"
      "power-profiles-daemon.service"
    ];
    after = [
      "upower.service"
      "power-profiles-daemon.service"
    ];
    unitConfig.ConditionPathExists = "/sys/devices/system/cpu/intel_pstate/no_turbo";
    serviceConfig = {
      ExecStart = powerSaverCpuCommand;
      ExecStopPost = "${powerSaverCpuCommand} --restore";
      Restart = "on-failure";
      RestartSec = "5s";
      RuntimeDirectory = "power-saver-cpu";
      RuntimeDirectoryMode = "0700";
      UMask = "0077";
    };
  };

  systemd.services.dgpu-runtime-pm = {
    description = "Keep the NVIDIA dGPU awake on mains when driving a display";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = applyDgpuPolicy;
    };
  };
}
