{ lib, ... }:

let
  cjkRange = lib.concatStringsSep ", " [
    "U+00B7"
    "U+2014-2015"
    "U+2018-2019"
    "U+201C-201D"
    "U+2026"
    "U+2E3A-2E3B"
    "U+2E80-2FFF"
    "U+3000-30FF"
    "U+3100-312F"
    "U+31C0-31FF"
    "U+3400-4DBF"
    "U+4E00-9FFF"
    "U+F900-FAFF"
    "U+FE10-FE1F"
    "U+FE30-FE4F"
    "U+FF00-FFEF"
    "U+20000-3134F"
  ];

  compositeFamily =
    family: cjkFont:
    lib.concatMapStrings
      (
        {
          font,
          style,
          range,
        }:
        ''
          @font-face {
            font-family: "${family}";
            src: local("${font}");
            font-weight: 100 900;
            font-style: ${style};
            ${lib.optionalString (range != null) "unicode-range: ${range};"}
          }
        ''
      )
      [
        {
          font = "Literata";
          style = "normal";
          range = null;
        }
        {
          font = "Literata";
          style = "italic";
          range = null;
        }
        {
          font = cjkFont;
          style = "normal";
          range = cjkRange;
        }
        {
          font = cjkFont;
          style = "italic";
          range = cjkRange;
        }
      ];

  mingFamilies = [
    "宋体"
    "宋體"
    "SimSun"
    "新宋体"
    "NSimSun"
    "华文宋体"
    "STSong"
    "华文中宋"
    "STZhongsong"
    "Songti SC"
    "Songti TC"
    "方正书宋_GBK"
    "FZShuSong-Z01"
    "思源宋体"
    "Source Han Serif SC"
    "Source Han Serif CN"
    "Source Han Serif TC"
    "Noto Serif CJK SC"
    "Noto Serif CJK TC"
    "明體"
    "新細明體"
    "細明體"
    "PMingLiU"
    "MingLiU"
  ];
in
{
  dconf.settings."com/github/johnfactotum/Foliate/viewer/font" = {
    serif = "LXGW WenKai TC";
    sans-serif = "LXGW WenKai TC";
    monospace = "LXGW WenKai Mono TC";
  };

  xdg.configFile."com.github.johnfactotum.Foliate/user-stylesheet.css".text = ''
    ${compositeFamily "Reading ZH" "LXGW WenKai TC"}
    ${lib.concatMapStrings (family: compositeFamily family "GenRyuMin2 TC") mingFamilies}

    :where(html:lang(zh), html:lang(ja)) {
      font-family: "Reading ZH", "LXGW WenKai TC", serif;
    }
    :where(html:not(:lang(zh)):not(:lang(ja))) {
      font-family: "Literata", "LXGW WenKai TC", serif;
    }
  '';
}
