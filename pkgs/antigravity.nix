{
  lib,
  stdenv,
  pkgs,
  fetchurl,
  autoPatchelfHook,
  wrapGAppsHook3,
}:

let
  pname = "antigravity";
  version = "2.38.0";
  buildId = "4725664708952064";

  src = fetchurl {
    url = "https://storage.googleapis.com/antigravity-public/antigravity-hub/${version}-${buildId}/linux-x64/Antigravity.tar.gz";
    hash = "sha256-fkq2mx5QdPr0OOxmkWvFoezjQFRH/h04FbIOve5P4Hs=";
  };

  runtimeLibs = with pkgs; [
    alsa-lib
    at-spi2-atk
    at-spi2-core
    atk
    cairo
    cups
    dbus
    dbus-glib
    expat
    gdk-pixbuf
    glib
    gtk3
    libdrm
    libgbm
    libglvnd
    libnotify
    libpulseaudio
    libva
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxi
    libxkbcommon
    libxrandr
    libxscrnsaver
    libxshmfence
    libxtst
    mesa
    nspr
    nss
    pango
    pciutils
    pipewire
    systemd
    udev
    vulkan-loader
    wayland
  ];
in
stdenv.mkDerivation {
  inherit pname version src;

  sourceRoot = ".";
  unpackCmd = ''
    mkdir -p root
    tar -xzf "$curSrc" --strip-components=1 -C root
    sourceRoot=root
  '';

  nativeBuildInputs = [
    autoPatchelfHook
    wrapGAppsHook3
    pkgs.asar
  ];

  buildInputs = runtimeLibs ++ [
    pkgs.gsettings-desktop-schemas
  ];

  runtimeDependencies = map lib.getLib runtimeLibs;

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    asar extract resources/app.asar app
    substituteInPlace app/dist/loadingOverlay.js \
      --replace-fail "const [width, height] = win.getContentSize();" \
                     "const { width, height } = win.contentView.getBounds();" \
      --replace-fail "win.on('resize', updateBounds);" \
                     "win.contentView.on('bounds-changed', updateBounds);" \
      --replace-fail "win.off?.('resize', updateBounds);" \
                     "win.contentView.off('bounds-changed', updateBounds);"

    substituteInPlace app/dist/utils.js \
      --replace-fail "titleBarOverlay: isMacOS()" "titleBarOverlay: true"

    substituteInPlace app/dist/services/settingsService.js \
      --replace-fail "[SettingKey.RUN_IN_BACKGROUND, process.platform === 'darwin']" \
                     "[SettingKey.RUN_IN_BACKGROUND, true]"

    mkdir -p "$out/share/icons/hicolor/256x256/apps"
    cp app/icon.png "$out/share/icons/hicolor/256x256/apps/antigravity.png"

    asar pack app resources/app.asar --unpack-dir '**/chrome-devtools-mcp'
    rm -rf app

    mkdir -p "$out/opt/antigravity" "$out/bin"
    cp -r . "$out/opt/antigravity"

    rm -f "$out/opt/antigravity/libvulkan.so.1"
    ln -s "${lib.getLib pkgs.vulkan-loader}/lib/libvulkan.so.1" "$out/opt/antigravity/libvulkan.so.1"

    ln -s "$out/opt/antigravity/antigravity" "$out/bin/antigravity"

    runHook postInstall
  '';

  preFixup = ''
    gappsWrapperArgs+=(
      --set GTK_USE_PORTAL 1
      --set CHROME_DEVEL_SANDBOX "$out/opt/antigravity/chrome-sandbox"
      --add-flags "--remote-debugging-port=0"
    )
  '';

  meta = {
    description = "Antigravity - Agentic Desktop Application by Google";
    platforms = [ "x86_64-linux" ];
    mainProgram = "antigravity";
  };
}
