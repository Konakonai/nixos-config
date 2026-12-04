{ pkgs, ... }:

let
  reset = "${pkgs.bash}/bin/bash ${../../scripts/reset-usbc.sh}";
  resetPath = [
    pkgs.bash
    pkgs.coreutils
    pkgs.util-linux
  ];
  onExternalPower = "${pkgs.bash}/bin/bash ${../../scripts/external-power.sh}";
  watchOnAc = pkgs.writeShellScript "tb-usbc-watch-ac" ''
    set -eu
    if ${onExternalPower}; then
      exec ${pkgs.systemd}/bin/systemctl start --no-block tb-usbc-watch.service
    fi
    exec ${pkgs.systemd}/bin/systemctl stop --no-block tb-usbc-watch.service
  '';
in
{
  services.hardware.bolt.enable = true;

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "usbc-recover" ''
      exec /run/wrappers/bin/sudo ${pkgs.systemd}/bin/systemctl start \
        tb-usbc-reset.service pch-usbc-reset.service
    '')
  ];

  systemd.services.pch-usbc-reset = {
    description = "Recover PCH USB-C data after a Type-C PD event";
    path = resetPath;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${reset} pch";
    };
  };

  systemd.services.tb-usbc-reset = {
    description = "Recover Thunderbolt USB-C data after a Type-C PD event";
    path = resetPath;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${reset} tb";
    };
  };

  systemd.services.tb-usbc-rearm = {
    description = "Rearm Thunderbolt USB2 (PCH HS01) after unplug";
    path = resetPath;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${reset} tb rearm";
    };
  };

  systemd.services.tb-usbc-watch = {
    description = "Poll-bounce Thunderbolt USB2 when UCSI omits the partner";
    wantedBy = [ "multi-user.target" ];
    after = [ "tb-usbc-prepare.service" ];
    unitConfig.ConditionACPower = true;
    path = resetPath;
    serviceConfig = {
      Type = "simple";
      Restart = "always";
      RestartSec = "2s";
      ExecStart = "${reset} tb watch";
    };
  };

  systemd.services.tb-usbc-prepare = {
    description = "Wake USB4 and clear idle Thunderbolt Type-C alt-modes";
    wantedBy = [ "multi-user.target" ];
    after = [ "sys-devices-platform-USBC000:00.device" ];
    path = resetPath;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${reset} tb prepare";
    };
  };

  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="pci", KERNEL=="0000:00:14.0", ATTR{power/control}="on"
    ACTION=="add", SUBSYSTEM=="pci", KERNEL=="0000:00:0d.0", ATTR{power/control}="on"
    ACTION=="add", SUBSYSTEM=="pci", KERNEL=="0000:00:0d.2", ATTR{power/control}="on"
    ACTION=="add", SUBSYSTEM=="pci", KERNEL=="0000:00:07.0", ATTR{power/control}="on"
    ACTION=="add|remove", SUBSYSTEM=="typec", KERNEL=="port1-partner", TAG+="systemd", ENV{SYSTEMD_WANTS}="pch-usbc-reset.service"
    ACTION=="add|remove", SUBSYSTEM=="typec", KERNEL=="port0-partner", TAG+="systemd", ENV{SYSTEMD_WANTS}="tb-usbc-reset.service"
    ACTION=="change", SUBSYSTEM=="typec", KERNEL=="port0", TAG+="systemd", ENV{SYSTEMD_WANTS}="tb-usbc-reset.service"
    ACTION=="remove", SUBSYSTEM=="usb", KERNEL=="3-1", TAG+="systemd", ENV{SYSTEMD_WANTS}="tb-usbc-rearm.service"
    ACTION=="change", SUBSYSTEM=="power_supply", KERNEL=="ADP0", RUN+="${watchOnAc}"
    ACTION=="change", SUBSYSTEM=="power_supply", KERNEL=="ucsi-source-psy-*", RUN+="${watchOnAc}"
  '';
}
