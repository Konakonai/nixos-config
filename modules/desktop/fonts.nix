{
  config,
  hostProfile,
  lib,
  lilyaTheme,
  pkgs,
  ...
}:

let
  jetbrainsMapleMono = pkgs.lilya.jetbrains-maple-mono;

  fontMappings = [
    {
      from = "黑体";
      to = lilyaTheme.fonts.cjkSans;
    }
    {
      from = "SimHei";
      to = lilyaTheme.fonts.cjkSans;
    }
    {
      from = "华文细黑";
      to = lilyaTheme.fonts.cjkSans;
    }
    {
      from = "STXihei";
      to = lilyaTheme.fonts.cjkSans;
    }
    {
      from = "华文中宋";
      to = lilyaTheme.fonts.cjkSerif;
    }
    {
      from = "STZhongsong";
      to = lilyaTheme.fonts.cjkSerif;
    }
    {
      from = "仿宋";
      to = lilyaTheme.fonts.cjkSerif;
    }
    {
      from = "FangSong";
      to = lilyaTheme.fonts.cjkSerif;
    }
    {
      from = "楷体";
      to = lilyaTheme.fonts.cjkSerif;
    }
    {
      from = "KaiTi";
      to = lilyaTheme.fonts.cjkSerif;
    }
  ];

  steamMappings = [
    {
      from = "Helvetica";
      to = lilyaTheme.fonts.sans;
    }
    {
      from = "Motiva";
      to = lilyaTheme.fonts.sans;
    }
    {
      from = "Motiva Sans";
      to = lilyaTheme.fonts.sans;
    }
    {
      from = "Motiva Sans Light";
      to = lilyaTheme.fonts.sans;
    }
    {
      from = "Motiva Sans Medium";
      to = lilyaTheme.fonts.sans;
    }
    {
      from = "Motiva Sans Bold";
      to = lilyaTheme.fonts.sans;
    }
  ];

  steamOverrides = lib.concatMapStrings (m: ''
    <match target="pattern">
      <test qual="any" name="family"><string>${m.from}</string></test>
      <edit name="family" mode="assign" binding="same"><string>${m.to}</string></edit>
    </match>
  '') steamMappings;

  fontConfigXml = lib.concatStringsSep "\n" (
    map (m: ''
      <alias binding="same">
        <family>${m.from}</family>
        <accept><family>${m.to}</family></accept>
      </alias>
    '') fontMappings
  );

  steamFontConfigXml = ''
    <?xml version="1.0"?>
    <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
    <fontconfig>
      <include ignore_missing="yes">/etc/fonts/fonts.conf</include>
      ${steamOverrides}
    </fontconfig>
  '';

  cjkLocaleRules = [
    {
      lang = "zh-tw";
      family = "sans-serif";
      prefer = [
        lilyaTheme.fonts.sans
        "Noto Sans CJK TC"
      ];
    }
    {
      lang = "zh-hk";
      family = "sans-serif";
      prefer = [
        lilyaTheme.fonts.sans
        "Noto Sans CJK TC"
      ];
    }
    {
      lang = "ja";
      family = "sans-serif";
      prefer = [
        lilyaTheme.fonts.sans
        "Noto Sans CJK JP"
      ];
    }
    {
      lang = "zh-tw";
      family = "serif";
      prefer = [
        lilyaTheme.fonts.serif
        "Noto Serif CJK TC"
      ];
    }
    {
      lang = "zh-hk";
      family = "serif";
      prefer = [
        lilyaTheme.fonts.serif
        "Noto Serif CJK TC"
      ];
    }
    {
      lang = "ja";
      family = "serif";
      prefer = [
        lilyaTheme.fonts.serif
        "Noto Serif CJK JP"
      ];
    }
    {
      lang = "zh-tw";
      family = "monospace";
      prefer = [
        lilyaTheme.fonts.mono
        "Maple Mono Normal NF"
        "Noto Sans Mono CJK TC"
      ];
    }
    {
      lang = "zh-hk";
      family = "monospace";
      prefer = [
        lilyaTheme.fonts.mono
        "Maple Mono Normal NF"
        "Noto Sans Mono CJK TC"
      ];
    }
    {
      lang = "ja";
      family = "monospace";
      prefer = [
        lilyaTheme.fonts.mono
        "Maple Mono Normal NF"
        "Noto Sans Mono CJK JP"
      ];
    }
  ];

  cjkLocaleFontConfigXml = ''
    <?xml version="1.0"?>
    <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
    <fontconfig>
    ${
      lib.concatMapStrings (rule: ''
          <match target="pattern">
            <test name="lang" compare="contains"><string>${rule.lang}</string></test>
            <test name="family"><string>${rule.family}</string></test>
            <edit name="family" mode="prepend" binding="same">
        ${lib.concatMapStrings (font: "      <string>${font}</string>\n") rule.prefer}    </edit>
          </match>
      '') cjkLocaleRules
    }</fontconfig>
  '';

  steamFontConfigStamp = builtins.hashString "sha256" ''
    ${steamFontConfigXml}
    ${fontConfigXml}
  '';
in
{
  programs.xwayland.defaultFontPath = "";
  assertions = [
    {
      assertion = config.programs.xwayland.defaultFontPath == "";
      message = "a non-empty xwayland defaultFontPath (fonts.fontDir) forces a local xwayland rebuild on every update; niri's xwayland-core-fonts adds X11 fonts at runtime instead";
    }
  ];

  fonts = {
    fontDir.enable = true;

    enableDefaultPackages = false;

    packages = with pkgs; [
      jetbrainsMapleMono
      maple-mono."Normal-NF"

      dejavu_fonts
      freefont_ttf
      gyre-fonts
      liberation_ttf
      unifont

      noto-fonts
      noto-fonts-cjk-sans-static
      noto-fonts-cjk-serif-static
      noto-fonts-color-emoji
      inter

      lxgw-wenkai
      lxgw-wenkai-tc
      lxgw-wenkai-screen
      literata
      pkgs.lilya.genryumin

      corefonts
      vista-fonts
      vista-fonts-chs
    ];

    fontconfig = {
      localConf = cjkLocaleFontConfigXml;
      defaultFonts = {
        monospace = [
          lilyaTheme.fonts.mono
          "Maple Mono Normal NF"
          "Noto Sans Mono CJK SC"
        ];

        sansSerif = [
          lilyaTheme.fonts.sans
          lilyaTheme.fonts.cjkSans
        ];

        serif = [
          lilyaTheme.fonts.serif
          lilyaTheme.fonts.cjkSerif
        ];

        emoji = [
          "Noto Color Emoji"
        ];
      };
    };
  };

  home-manager.users.${hostProfile.user.userName} =
    { lib, ... }:
    {
      xdg.configFile."fontconfig/steam.conf".text = steamFontConfigXml;

      xdg.configFile."fontconfig/conf.d/99-simsun-alias.conf".text = ''
        <?xml version="1.0"?>
        <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
        <fontconfig>
          ${fontConfigXml}
        </fontconfig>
      '';

      home.activation.refreshSteamFontCache = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        stamp_dir="$HOME/.local/state/nixos-config"
        stamp_file="$stamp_dir/steam-fontconfig-stamp"
        stamp=${lib.escapeShellArg steamFontConfigStamp}

        if [ "$(cat "$stamp_file" 2>/dev/null || true)" != "$stamp" ]; then
          rm -rf "$HOME/.local/share/Steam/fontconfig" \
            "$HOME/.local/share/Steam/ubuntu12_32/fontconfig" \
            "$HOME/.local/share/Steam/ubuntu12_64/fontconfig"
          mkdir -p "$stamp_dir"
          printf '%s' "$stamp" > "$stamp_file"
        fi
      '';
    };
}
