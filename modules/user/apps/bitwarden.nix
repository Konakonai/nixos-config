{ lib, pkgs, ... }:

let
  autostart = pkgs.writeShellApplication {
    name = "bitwarden-autostart";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.systemd
    ];
    text = ''
      for _ in $(seq 60); do
        busctl --user status org.kde.StatusNotifierWatcher >/dev/null 2>&1 && break
        sleep 0.5
      done
      exec ${lib.getExe pkgs.bitwarden-desktop} --autostart
    '';
  };
in
{
  home.packages = [ pkgs.bitwarden-desktop ];

  systemd.user.services.bitwarden = {
    Unit = {
      Description = "Bitwarden (started once the tray is available)";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };

    Service.ExecStart = lib.getExe autostart;

    Install.WantedBy = [ "graphical-session.target" ];
  };
}
