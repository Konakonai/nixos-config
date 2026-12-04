{
  config,
  lib,
  lilyaTheme,
  pkgs,
  ...
}:

let
  themeEnv = {
    GTK_THEME = lilyaTheme.theme.gtk;
    GTK_USE_PORTAL = "1";
    GTK2_RC_FILES = "${config.home.homeDirectory}/.gtkrc-2.0";
    QT_QPA_PLATFORMTHEME = "qt6ct";
    QT_STYLE_OVERRIDE = lilyaTheme.theme.qtStyle;
    XCURSOR_THEME = lilyaTheme.cursorThemeName;
    XCURSOR_SIZE = builtins.toString lilyaTheme.cursorSize;
    XCURSOR_PATH = "${config.home.homeDirectory}/.local/share/icons";
  };

  imEnv = {
    XMODIFIERS = "@im=fcitx";
    GTK_IM_MODULE = "fcitx";
    QT_IM_MODULE = "fcitx";
    SDL_IM_MODULE = "fcitx";
    GLFW_IM_MODULE = "fcitx";
  };

  themeFilesystems = [
    "/nix/store:ro"
    "xdg-config/gtk-3.0:ro"
    "xdg-config/gtk-4.0:ro"
    "xdg-config/qt6ct:ro"
    "xdg-data/themes:ro"
    "xdg-data/icons:ro"
  ];

  electronOverride = {
    Context.sockets = [
      "wayland"
      "x11"
    ];
    Context.filesystems = themeFilesystems;
    Environment =
      themeEnv
      // imEnv
      // {
        ELECTRON_OZONE_PLATFORM_HINT = "wayland";
        NIXOS_OZONE_WL = "1";
      };
  };

  qqLauncher = pkgs.writeShellScriptBin "qq-session" ''
    set -euo pipefail

    qq_config="$HOME/.var/app/com.qq.QQ/config"
    mkdir -p "$qq_config"
    {
      printf '%s\n' \
        "--ozone-platform=wayland" \
        "--enable-wayland-ime" \
        "--wayland-text-input-version=3"
      case "''${XDG_CURRENT_DESKTOP:-}" in
        *niri*|*Niri*)
          printf '%s\n' \
            "--use-gl=swiftshader" \
            "--enable-unsafe-swiftshader"
          ;;
      esac
    } > "$qq_config/qq-flags.conf"

    exec ${pkgs.flatpak}/bin/flatpak run \
      --branch=stable \
      --arch=x86_64 \
      --command=qq \
      com.qq.QQ "$@"
  '';

  wechatEmojiFont =
    pkgs.runCommand "wechat-noto-color-emoji"
      {
        nativeBuildInputs = [ (pkgs.python3.withPackages (ps: [ ps.fonttools ])) ];
      }
      ''
        mkdir -p "$out/share/fonts"
        python3 - "${pkgs.noto-fonts-color-emoji}/share/fonts/noto/NotoColorEmoji.ttf" "$out/share/fonts/NotoColorEmoji-WeChat.ttf" <<'PY'
        import sys
        from fontTools.ttLib import TTFont

        font = TTFont(sys.argv[1])
        drop = {0x20, 0x23, 0x2A, *range(0x30, 0x3A)}
        for table in font["cmap"].tables:
            if hasattr(table, "cmap") and isinstance(table.cmap, dict):
                for cp in drop:
                    table.cmap.pop(cp, None)
        font.save(sys.argv[2])
        PY
      '';

  wechatFontConfig = pkgs.writeText "wechat-fonts.conf" ''
    <?xml version="1.0"?>
    <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
    <fontconfig>
      <include>/app/etc/fonts/fonts.conf</include>
      <dir>${wechatEmojiFont}/share/fonts</dir>
      <selectfont>
        <rejectfont>
          <glob>*/NotoColorEmoji.ttf</glob>
        </rejectfont>
      </selectfont>
    </fontconfig>
  '';
in
{
  home.packages = [ qqLauncher ];

  xdg.dataFile = {
    "themes/${lilyaTheme.theme.gtk}".source = "${pkgs.adw-gtk3}/share/themes/${lilyaTheme.theme.gtk}";
    "icons/${lilyaTheme.iconThemeName}".source =
      "${pkgs.colloid-icon-theme}/share/icons/${lilyaTheme.iconThemeName}";
    "icons/Adwaita".source = "${pkgs.adwaita-icon-theme}/share/icons/Adwaita";
  };

  xdg.dataFile."applications/com.qq.QQ.desktop" = {
    force = true;
    text = ''
      [Desktop Entry]
      Name=QQ
      Exec=${lib.getExe qqLauncher} %U
      Terminal=false
      Type=Application
      Icon=com.qq.QQ
      StartupWMClass=QQ
      Categories=Network;InstantMessaging;
      Comment=QQ
      X-Flatpak=com.qq.QQ
    '';
  };

  services.flatpak = {
    enable = true;

    remotes = [
      {
        name = "flathub";
        location = "https://mirrors.ustc.edu.cn/flathub";
      }
    ];

    packages = [
      "com.qq.QQ"
      "com.getpostman.Postman"
      "com.tencent.WeChat"
      "io.github.kukuruzka165.materialgram"
    ];

    uninstallUnmanaged = false;

    update.auto = {
      enable = true;
      onCalendar = "weekly";
    };

    overrides = {
      "com.qq.QQ" = electronOverride;
      "com.getpostman.Postman" = electronOverride;
      "io.github.kukuruzka165.materialgram" = {
        Context.filesystems = themeFilesystems ++ [ "xdg-download" ];
        Environment = {
          inherit (themeEnv) XCURSOR_THEME XCURSOR_SIZE XCURSOR_PATH;
        };
      };
      "com.tencent.WeChat" = {
        Context.sockets = [
          "wayland"
        ];
        Context.filesystems = themeFilesystems ++ [
          "xdg-videos"
          "xdg-download"
        ];
        Environment =
          themeEnv
          // imEnv
          // {
            FONTCONFIG_FILE = "${wechatFontConfig}";
            QT_QPA_PLATFORM = "wayland";
            QT_IM_MODULE = "text-input-unstable-v3";
            QT_AUTO_SCREEN_SCALE_FACTOR = "1";
          };
      };
    };
  };

  home.activation.flatpak-managed-install = lib.mkForce (lib.hm.dag.entryAnywhere "");
  systemd.user.services.flatpak-managed-install.Install.WantedBy = lib.mkForce [ ];
  systemd.user.services.flatpak-managed-install.Unit.ConditionACPower = true;
  systemd.user.services.flatpak-managed-install-timer.Unit.ConditionACPower = true;
}
