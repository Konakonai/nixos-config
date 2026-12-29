{
  lib,
  stdenv,
  pkgs,
  fetchurl,
  autoPatchelfHook,
  dpkg,
  makeWrapper,
  wrapGAppsHook3,
}:

let
  pname = "alma";
  version = "0.4.3173";

  src = fetchurl {
    url = "https://github.com/yetone/alma-releases/releases/download/v${version}/alma-${version}-linux-amd64.deb";
    hash = "sha256-qqMmZ1bi5JjScIfZDVkam1PrQFhfwGZWwmFtHMXszbQ=";
  };

  runtimeLibs = with pkgs; [
    alsa-lib
    atk
    cairo
    ffmpeg_8
    fontconfig
    gdk-pixbuf
    glib
    gtk-layer-shell
    gtk3
    harfbuzz
    libayatana-appindicator
    libepoxy
    libglvnd
    libpulseaudio
    libsecret
    libsoup_3
    libx11
    libxext
    libxfixes
    libxscrnsaver
    mesa
    pango
    stdenv.cc.cc.lib
    wayland
    webkitgtk_4_1
  ];
in
stdenv.mkDerivation {
  inherit pname version src;

  sourceRoot = ".";
  unpackCmd = ''
    dpkg-deb -x "$curSrc" .
  '';

  nativeBuildInputs = [
    autoPatchelfHook
    dpkg
    makeWrapper
    wrapGAppsHook3
  ];

  buildInputs = runtimeLibs ++ [
    pkgs.glib-networking
    pkgs.gsettings-desktop-schemas
    pkgs.librsvg
  ];

  runtimeDependencies = map lib.getLib runtimeLibs;

  dontConfigure = true;
  dontBuild = true;
  dontWrapGApps = true;

  installPhase = ''
    runHook preInstall

    rm -f opt/alma/package-type opt/alma/app-update.yml
    rm -f opt/alma/alma-server/lib/node_modules/utf-8-validate/prebuilds/linux-x64/utf-8-validate.musl.node

    mkdir -p "$out/opt" "$out/bin"
    cp -a opt/alma "$out/opt/alma"
    cp -r usr/share "$out/share"

    substituteInPlace "$out/share/applications/alma.desktop" \
      --replace-fail "Exec=/opt/alma/alma %U" "Exec=$out/bin/alma-desktop %U"

    ln -s "$out/opt/alma/alma" "$out/bin/alma-desktop"
    makeWrapper "$out/opt/alma/alma-server/resources/bun/bun" "$out/bin/alma" \
      --add-flags "$out/opt/alma/alma-server/resources/cli/alma"

    runHook postInstall
  '';

  preFixup = ''
    addAutoPatchelfSearchPath "$out/opt/alma/alma-server/lib/node_modules/@img/sharp-libvips-linux-x64/lib"
    addAutoPatchelfSearchPath "$out/opt/alma/alma-server/lib/node_modules/onnxruntime-node/bin/napi-v3/linux/x64"
    gappsWrapperArgs+=(
      --set GTK_USE_PORTAL 1
      --set ALMA_FA6_NO_CLI 1
    )
  '';

  postFixup = ''
    wrapGApp "$out/bin/alma-desktop"
  '';

  meta = {
    description = "Local-first AI agent workspace and GUI client for herdr";
    homepage = "https://alma.now";
    license = lib.licenses.mit;
    mainProgram = "alma";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
