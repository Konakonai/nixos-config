{
  config,
  hostProfile,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  ffmpeg = pkgs.ffmpeg_8.override {
    withCuda = false;
    withCudaLLVM = false;
    withNvcodec = false;
    withNvdec = false;
    withNvenc = false;
  };
  nectarlink =
    inputs.nectarlink.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs
      (old: {
        patches = (old.patches or [ ]) ++ [
          ../../patches/nectarlink-wayland-layer-shell.patch
        ];
        nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.patchelf ];
        qtWrapperArgs = (old.qtWrapperArgs or [ ]) ++ [
          "--prefix"
          "PATH"
          ":"
          (lib.makeBinPath [ pkgs.pulseaudio ])
        ];
        buildInputs =
          (map (p: if lib.hasPrefix "ffmpeg" (p.pname or "") then ffmpeg else p) old.buildInputs)
          ++ lib.optionals (pkgs ? aws-lc) [ pkgs.aws-lc ]
          ++ [
            pkgs.sqlite
            pkgs.kdePackages.layer-shell-qt
          ];
        postFixup = ''
          patchelf --add-rpath "${
            lib.makeLibraryPath [
              pkgs.libGL
              pkgs.vulkan-loader
              pkgs.libx11
              pkgs.libxkbcommon
              pkgs.libxtst
              ffmpeg
              pkgs.openh264
              pkgs.lame
            ]
          }" $out/bin/.nectarlink-desktop-wrapped
        '';
      });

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
