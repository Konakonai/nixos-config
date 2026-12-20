{ config, pkgs, ... }:

{
  systemd.services.uplink-failover = {
    description = "Fall back from Wi-Fi to LTE while the Wi-Fi uplink is down";
    wantedBy = [ "multi-user.target" ];
    after = [ "NetworkManager.service" ];
    path = [
      config.networking.networkmanager.package
      pkgs.coreutils
      pkgs.curl
      pkgs.gawk
      pkgs.gnused
      pkgs.iproute2
    ];
    environment = {
      UPLINK_IFACE = "wlp0s20f3";
      UPLINK_PROBES = "https://223.5.5.5/ https://1.12.12.12/";
    };
    serviceConfig = {
      ExecStart = "${pkgs.bash}/bin/bash ${../../scripts/uplink-failover.sh}";
      Restart = "always";
      RestartSec = "5s";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
    };
  };
}
