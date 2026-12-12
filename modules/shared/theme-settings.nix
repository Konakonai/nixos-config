let
  catppuccinLavenderLight =
    (builtins.fromJSON (
      builtins.readFile ../../assets/noctalia/palettes/catppuccin-lavender-light.json
    )).light;
in
{
  theme = {
    gtk = "adw-gtk3";
    qtStyle = "klassy";
    sound = "ocean";
  };

  palette = {
    accent = catppuccinLavenderLight.mPrimary;
    lavender = catppuccinLavenderLight.mSecondary;
    tertiary = catppuccinLavenderLight.mTertiary;
    onAccent = catppuccinLavenderLight.mOnPrimary;
    text = catppuccinLavenderLight.mOnSurface;
    surface = catppuccinLavenderLight.mSurface;
    surfaceVariant = catppuccinLavenderLight.mSurfaceVariant;
    outline = catppuccinLavenderLight.mOutline;
    crust = catppuccinLavenderLight.mShadow;
    shadow = "${catppuccinLavenderLight.mPrimary}29";
    inherit (catppuccinLavenderLight) terminal;
  };

  radius.windows = 14.0;

  iconThemeName = "Colloid-Light";
  cursorThemeName = "catppuccin-frappe-lavender-cursors";
  cursorSize = 32;

  fonts = {
    sans = "Noto Sans";
    serif = "Noto Serif";
    cjkSans = "Noto Sans CJK SC";
    cjkSerif = "Noto Serif CJK SC";
    mono = "JetBrains Maple Mono";
    size = 11;
    terminalSize = 12;
  };
}
