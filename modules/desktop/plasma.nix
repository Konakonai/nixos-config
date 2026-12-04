{
  lib,
  lilyaTheme,
  pkgs,
  ...
}:

{
  xdg.dataFile."applications/lilya-kitty-shortcut.desktop".text = ''
    [Desktop Entry]
    Name=Kitty
    Comment=Open the terminal
    Exec=${lib.getExe pkgs.kitty}
    Icon=kitty
    Terminal=false
    Type=Application
    NoDisplay=true
    X-KDE-Shortcuts=Meta+Return
  '';

  programs.plasma = {
    enable = true;

    powerdevil = {
      AC = {
        autoSuspend.action = "nothing";
        whenLaptopLidClosed = "turnOffScreen";
      };
      battery = {
        autoSuspend.action = "nothing";
        whenLaptopLidClosed = "turnOffScreen";
      };
    };

    workspace = {
      lookAndFeel = "org.kde.breeze.desktop";
      theme = "default";
      colorScheme = "BreezeLight";
      iconTheme = lilyaTheme.iconThemeName;
      cursor = {
        theme = lilyaTheme.cursorThemeName;
        size = lilyaTheme.cursorSize;
      };
    };

    fonts = {
      general = {
        family = lilyaTheme.fonts.sans;
        pointSize = lilyaTheme.fonts.size;
      };
      fixedWidth = {
        family = lilyaTheme.fonts.mono;
        pointSize = lilyaTheme.fonts.terminalSize;
      };
      small = {
        family = lilyaTheme.fonts.sans;
        pointSize = lilyaTheme.fonts.size - 2;
      };
      toolbar = {
        family = lilyaTheme.fonts.sans;
        pointSize = lilyaTheme.fonts.size;
      };
      menu = {
        family = lilyaTheme.fonts.sans;
        pointSize = lilyaTheme.fonts.size;
      };
      windowTitle = {
        family = lilyaTheme.fonts.sans;
        pointSize = lilyaTheme.fonts.size;
      };
    };

    panels = [
      {
        location = "bottom";
        height = 44;
        floating = true;
        opacity = "opaque";
        widgets = [
          {
            kickoff = {
              icon = "nix-snowflake";
            };
          }
          {
            iconTasks = {
              launchers = [
                "applications:org.kde.dolphin.desktop"
                "applications:kitty.desktop"
                "applications:zen-beta.desktop"
                "applications:codex-desktop.desktop"
                "applications:systemsettings.desktop"
              ];
            };
          }
          "org.kde.plasma.panelspacer"
          "org.kde.plasma.systemtray"
          {
            digitalClock = {
              time.format = "24h";
              date.enable = false;
            };
          }
        ];
      }
    ];

    kwin = {
      effects.blur.enable = false;
    };

    shortcuts = {
      kwin = {
        "Overview" = [
          "Meta+O"
          "Meta+W"
        ];
        "Window Close" = "Meta+Q";
        "Window Maximize" = "Meta+F";
        "Window Fullscreen" = "Meta+Shift+F";
      };
      plasmashell = {
        "activate application launcher" = [
          "Meta+Space"
          "Alt+F1"
        ];
        "manage activities" = "none";
      };
    };

    configFile = {
      "kwinrc" = {
        "org.kde.kdecoration2" = {
          "BorderSize" = "None";
          "BorderSizeAuto" = false;
          "ButtonsOnLeft" = "";
          "ButtonsOnRight" = "IAX";
          "library" = "org.kde.klassy";
          "theme" = lilyaTheme.theme.qtStyle;
        };
      };

      "klassy/klassyrc" = {
        "Button" = {
          "ButtonIconStyle" = "StyleKlassy";
          "ButtonShape" = "ShapeSmallCircle";
        };
        "ButtonBehaviour" = {
          "ShowBackgroundNormallyActive" = true;
          "ShowBackgroundNormallyInactive" = false;
          "ShowIconNormallyActive" = true;
          "ShowIconNormallyInactive" = true;
          "UnisonHovering" = false;
        };
        "ButtonColors" = {
          "ButtonBackgroundColorsActive" = "Accent";
          "ButtonBackgroundColorsInactive" = "TitleBarTextAuto";
          "CloseButtonIconColorActive" = "AsSelected";
          "CloseButtonIconColorInactive" = "AsSelected";
        };
        "TitleBar" = {
          "BlurBehindTitleBar" = false;
          "OpaqueActiveTitleBar" = true;
          "TranslucentTitleBar" = false;
        };
        "TitleBarOpacity" = {
          "ActiveTitleBarOpacity" = 100;
          "InactiveTitleBarOpacity" = 100;
          "OpaqueMaximizedTitleBars" = true;
        };
        "Windeco" = {
          "BoldButtonIcons" = "BoldIconsBold";
          "ButtonIconStyle" = "StyleKlassy";
          "ButtonShape" = "ShapeSmallCircle";
          "DrawTitleBarSeparator" = false;
          "IconSize" = "IconMedium";
          "MatchTitleBarToApplicationColor" = true;
          "WindowCornerRadius" = 10;
        };
      };

      "kdeglobals" = {
        "General" = {
          "TerminalApplication" = lib.getExe pkgs.kitty;
          "TerminalService" = "";
        };
        "KDE" = {
          "widgetStyle" = lilyaTheme.theme.qtStyle;
        };
        "Sounds" = {
          "Theme" = lilyaTheme.theme.sound;
        };
      };
    };
  };

  home.activation.refreshKServiceCache = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    ${pkgs.kdePackages.kservice}/bin/kbuildsycoca6 --noincremental >/dev/null
  '';
}
