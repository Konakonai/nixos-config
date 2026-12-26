{
  config,
  hostProfile,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  nectarlinkUpstream = inputs.nectarlink.packages.${pkgs.stdenv.hostPlatform.system}.default;

  nectarlink = pkgs.symlinkJoin {
    name = "${nectarlinkUpstream.name}-niri";
    paths = [ nectarlinkUpstream ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      rm "$out/bin/nectarlink-desktop"
      makeWrapper ${lib.getExe nectarlinkUpstream} "$out/bin/nectarlink-desktop" \
        --run 'if [ -n "''${NIRI_SOCKET:-}" ] && [ -z "''${NECTARLINK_DISABLE_LAYER_SHELL+x}" ]; then export NECTARLINK_DISABLE_LAYER_SHELL=1; fi'
    '';
    inherit (nectarlinkUpstream) meta;
  };

  autostart = pkgs.writeShellApplication {
    name = "nectarlink-autostart";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.systemd
    ];
    text = ''
      for _ in $(seq 60); do
        busctl --user status org.kde.StatusNotifierWatcher >/dev/null 2>&1 && break
        sleep 0.5
      done
      exec ${lib.getExe nectarlink} --minimized
    '';
  };
in
{
  boot = {
    extraModulePackages = [ config.boot.kernelPackages.v4l2loopback ];
    kernelModules = [ "v4l2loopback" ];
    extraModprobeConfig = ''
      options v4l2loopback exclusive_caps=1 card_label="NectarLink Webcam"
    '';
  };

  hardware.uinput.enable = true;
  users.users.${hostProfile.user.userName}.extraGroups = [ "uinput" ];

  networking.firewall.interfaces = {
    wlp0s20f3 = {
      allowedUDPPorts = [
        5353
        7718
      ];
    };
    tailscale0.allowedUDPPorts = [ 7718 ];
  };

  home-manager.users.${hostProfile.user.userName} = {
    home.packages = [ nectarlink ];

    xdg.dataFile."applications/nectarlink.desktop" = {
      source = "${nectarlink}/share/applications/nectarlink.desktop";
      force = true;
    };

    xdg.dataFile."Nectarlink/port" = {
      text = "7718";
      force = true;
    };

    systemd.user.services.nectarlink = {
      Unit = {
        Description = "NectarLink (started once the tray is available)";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
      };

      Service.ExecStart = lib.getExe autostart;

      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
