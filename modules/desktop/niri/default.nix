{
  config,
  hostProfile,
  lib,
  lilyaTheme,
  pkgs,
  ...
}:

let
  niriSticky = pkgs.writeShellApplication {
    name = "niri-sticky";
    runtimeInputs = [ pkgs.python3 ];
    text = ''
      exec python3 ${../../../scripts/niri-sticky.py} "$@"
    '';
  };

  framelessOverlay = {
    open-floating = true;
    open-focused = false;
    on-xdg-activate = "ignore";
    focus-ring.enable = false;
    border.enable = false;
    shadow.enable = false;
    geometry-corner-radius = 0.0;
    clip-to-geometry = false;
  };

  splayerAppId = "^(top\\.imsyy\\.splayer_next|[Ss][Pp]layer-[Nn]ext)$";

  xwaylandCoreFonts = pkgs.writeShellScript "xwayland-core-fonts" ''
    set -euo pipefail

    xset="${pkgs.xset}/bin/xset"
    xrdb="${pkgs.xrdb}/bin/xrdb"
    xresources="${config.home.homeDirectory}/.Xresources"
    font_dirs=(/run/current-system/sw/share/X11/fonts "${pkgs.unifont}/share/fonts")

    for _ in {1..50}; do
      if "$xset" q >/dev/null 2>&1; then
        for font_dir in "''${font_dirs[@]}"; do
          "$xset" -fp "$font_dir" >/dev/null 2>&1 || true
          "$xset" +fp "$font_dir" >/dev/null 2>&1 || true
        done
        "$xset" fp rehash >/dev/null 2>&1 || true
        if [ -r "$xresources" ]; then
          "$xrdb" -merge "$xresources" >/dev/null 2>&1 || true
        fi
        exit 0
      fi

      sleep 0.2
    done
  '';

  internalDisplay = hostProfile.display.internal;
  externalDisplay = hostProfile.display.external;
  outputName = display: "${display.make} ${display.model} ${display.serial}";
  outputOn = display: focusAtStartup: {
    inherit (display) scale position;
    focus-at-startup = focusAtStartup;
  };
in
{
  imports = [
    ./binds.nix
  ];

  home.packages = [ niriSticky ];

  systemd.user.services.niri-sticky = {
    Unit = {
      Description = "Sticky floating windows for Niri";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
      ConditionEnvironment = "NIRI_SOCKET";
    };

    Service = {
      ExecStart = "${lib.getExe niriSticky} daemon";
      Restart = "on-failure";
      RestartSec = 2;
    };

    Install.WantedBy = [ "graphical-session.target" ];
  };

  programs.niri.settings = {
    includes = [
      "gpu.kdl"
      "noctalia.kdl"
    ];

    prefer-no-csd = true;

    spawn-at-startup = [
      { command = [ "noctalia" ]; }
      { command = [ "${xwaylandCoreFonts}" ]; }
    ];

    hotkey-overlay.skip-at-startup = true;

    cursor = {
      theme = lilyaTheme.cursorThemeName;
      size = lilyaTheme.cursorSize;
    };

    environment = {
      GSK_RENDERER = "gl";
      QT_QPA_PLATFORMTHEME = "qt6ct";
      QT_WAYLAND_DECORATION = "adwaita";
      KITTY_CONF_NIRI_DECORATIONS = "hide_window_decorations yes";
      KITTY_CONF_NIRI_WINDOW_SIZE = "remember_window_size no";
      XCURSOR_THEME = lilyaTheme.cursorThemeName;
      XCURSOR_SIZE = builtins.toString lilyaTheme.cursorSize;
    };

    input = {
      keyboard = {
        xkb = {
          layout = "us";
          options = "caps:super";
        };
        repeat-delay = 250;
        repeat-rate = 40;
      };

      touchpad = {
        tap = true;
        natural-scroll = true;
      };

      mouse.natural-scroll = false;
    };

    layout = {
      gaps = 18;
      struts.bottom = -16;
      center-focused-column = "never";
      background-color = "transparent";

      preset-column-widths = [
        { proportion = 0.25; }
        { proportion = 0.5; }
        { proportion = 0.75; }
        { proportion = 1.0; }
      ];

      default-column-width = {
        proportion = 0.5;
      };

      focus-ring = {
        enable = true;
        width = 2;
      };

      border.enable = false;

      shadow = {
        enable = true;
        softness = 28;
        spread = 4;
        offset = {
          x = 0;
          y = 10;
        };
        color = lilyaTheme.palette.shadow;
      };
    };

    window-rules = [
      {
        geometry-corner-radius =
          let
            radius = lilyaTheme.radius.windows;
          in
          {
            top-left = radius;
            top-right = radius;
            bottom-left = radius;
            bottom-right = radius;
          };
        draw-border-with-background = false;
        clip-to-geometry = true;
      }
      {
        matches = [ { app-id = "^org\\.kde\\.okular$"; } ];
        default-column-width.proportion = 1.0;
      }
      {
        matches = [
          {
            app-id = "^nectarlink$";
            title = " · ";
          }
        ];
        open-floating = true;
        default-floating-position = {
          x = 24;
          y = 24;
          relative-to = "bottom-right";
        };
      }
      (
        framelessOverlay
        // {
          matches = [
            {
              app-id = "^nectarlink$";
              title = "^(Nectar Island|Nectar 岛)";
            }
          ];
          default-floating-position = {
            x = 0;
            y = -40;
            relative-to = "top";
          };
        }
      )
      (
        framelessOverlay
        // {
          matches = [
            {
              app-id = "^nectarlink$";
              title = "^NectarLink (Shelf|收纳架)$";
            }
          ];
          default-floating-position = {
            x = 12;
            y = 0;
            relative-to = "right";
          };
        }
      )
      (
        framelessOverlay
        // {
          matches = [
            {
              app-id = splayerAppId;
              title = "^Dynamic Island$";
            }
          ];
          default-floating-position = {
            x = 0;
            y = -34;
            relative-to = "top";
          };
        }
      )
      (
        framelessOverlay
        // {
          matches = [
            {
              app-id = splayerAppId;
              title = "^SPlayer-Next - Desktop Lyric$";
            }
          ];
          default-floating-position = {
            x = 0;
            y = 24;
            relative-to = "bottom";
          };
        }
      )
      {
        matches = [ { title = "^(Picture-in-Picture|画中画)$"; } ];
        open-floating = true;
        open-focused = false;
        on-xdg-activate = "set-urgent";
        default-floating-position = {
          x = 24;
          y = 24;
          relative-to = "bottom-right";
        };
      }
      {
        matches = [ { app-id = "^org\\.pulseaudio\\.pavucontrol$"; } ];
        open-floating = true;
        default-column-width.fixed = 760;
        default-window-height.fixed = 540;
      }
      {
        matches = [
          { app-id = "^steam_app_"; }
          { app-id = "^gamescope$"; }
          { app-id = "^Minecraft"; }
          {
            app-id = "^steam$";
            title = "^(Steam Big Picture Mode|Steam 大屏幕模式)$";
          }
        ];
        open-fullscreen = true;
        variable-refresh-rate = true;
        geometry-corner-radius = 0.0;
        clip-to-geometry = false;
        focus-ring.enable = false;
        shadow.enable = false;
      }
      {
        matches = [
          { app-id = "^(info\\.cemu\\.Cemu|Cemu)$"; }
          { app-id = "^(org\\.DolphinEmu\\.dolphin-emu|dolphin-emu)$"; }
          { app-id = "^(dev\\.eden_emu\\.eden|eden)$"; }
        ];
        variable-refresh-rate = true;
        geometry-corner-radius = 0.0;
        clip-to-geometry = false;
      }
      {
        matches = [
          {
            app-id = "^steam$";
            title = "^(Friends List|好友列表|Steam Settings|Steam 设置|Special Offers|优惠)$";
          }
        ];
        open-floating = true;
      }
    ];

    animations.enable = true;
    blur.enable = false;

    outputs = {
      "*" = {
        inherit (internalDisplay) scale;
      };
      ${outputName internalDisplay} = (outputOn internalDisplay false) // {
        variable-refresh-rate = "on-demand";
      };
      ${outputName externalDisplay} = outputOn externalDisplay true;
    };

    layer-rules = [
      {
        matches = [ { layer = "top"; } ];
        background-effect.xray = false;
      }
      {
        matches = [ { layer = "overlay"; } ];
        background-effect.xray = false;
      }
      {
        matches = [ { namespace = "^noctalia-bar-main$"; } ];
        popups.geometry-corner-radius = lilyaTheme.radius.windows;
      }
      {
        matches = [
          {
            namespace = "^(noctalia-control-center|noctalia-launcher|noctalia-session|noctalia-clipboard|notifications)$";
          }
        ];
        geometry-corner-radius = lilyaTheme.radius.windows;
        popups.geometry-corner-radius = lilyaTheme.radius.windows;
      }
      {
        matches = [ { namespace = "^noctalia-wallpaper.*"; } ];
        place-within-backdrop = true;
      }
    ];
  };
}
