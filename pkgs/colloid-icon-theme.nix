{ colloid-icon-theme }:

colloid-icon-theme.overrideAttrs (old: {
  postInstall = (old.postInstall or "") + ''
    for theme in "$out"/share/icons/Colloid*; do
      symbolic="$theme/status/symbolic/fcitx-rime-symbolic.svg"
      [ -e "$symbolic" ] || continue
      [ -e "$theme/status/symbolic/fcitx-rime.svg" ] && continue
      ln -s fcitx-rime-symbolic.svg "$theme/status/symbolic/fcitx-rime.svg"
      gtk-update-icon-cache --force --quiet "$theme"
    done
  '';
})
