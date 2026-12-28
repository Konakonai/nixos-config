{
  pkgs,
  inputs,
  lib ? pkgs.lib,
}:

{
  alma = pkgs.callPackage ./alma.nix { };
  antigravity = pkgs.callPackage ./antigravity.nix { };
  celluloid-gl = pkgs.symlinkJoin {
    name = "${pkgs.celluloid.name}-gl";
    paths = [ pkgs.celluloid ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      rm "$out/bin/celluloid"
      makeWrapper ${lib.getExe pkgs.celluloid} "$out/bin/celluloid" \
        --set GSK_RENDERER gl
      for f in "$out"/share/applications/*.desktop; do
        [ -e "$f" ] || continue
        target="$(readlink -f "$f")"
        rm -f "$f"
        substitute "$target" "$f" \
          --replace-quiet "${pkgs.celluloid}/bin/celluloid" "$out/bin/celluloid"
      done
    '';
    meta = pkgs.celluloid.meta;
  };
  codex-desktop = pkgs.callPackage ./codex-desktop.nix { inherit inputs; };
  computer-use-linux = pkgs.callPackage ./computer-use-linux.nix { };
  gemini-api = pkgs.callPackage ./gemini-api.nix { };
  genryumin = pkgs.callPackage ./genryumin.nix { };
  google-colab-cli = pkgs.callPackage ./google-colab-cli.nix { };
  jetbrains-maple-mono = pkgs.callPackage ./jetbrains-maple-mono.nix { };
  localsend-no-csd = pkgs.symlinkJoin {
    name = "${pkgs.localsend.name}-no-csd";
    paths = [ pkgs.localsend ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      rm "$out/bin/localsend_app"
      makeWrapper ${lib.getExe pkgs.localsend} "$out/bin/localsend_app" \
        --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ pkgs.zlib ]} \
        --run 'case "''${XDG_CURRENT_DESKTOP:-}:''${XDG_SESSION_DESKTOP:-}" in *niri*) export GTK_CSD=0 ;; esac'
    '';
    meta = pkgs.localsend.meta;
  };
  minecraft-launcher = pkgs.callPackage ./minecraft-launcher.nix { };
  nix-update = pkgs.nix-update.overridePythonAttrs (previous: {
    postPatch = (previous.postPatch or "") + ''
      substituteInPlace nix_update/options.py \
        --replace-fail \
          'result = subprocess.run(' \
          'subprocess.run(["nix", "flake", "prefetch", "."], cwd=import_path, capture_output=True, check=False); result = subprocess.run('
    '';
  });
  noctalia-mihomo-control = pkgs.callPackage ./noctalia-mihomo-control.nix { };
  opencli = pkgs.callPackage ./opencli.nix { };
  touhou-grub-theme = pkgs.callPackage ./touhou-grub-theme.nix { };
  touhou-plymouth-theme = pkgs.callPackage ./touhou-plymouth-theme.nix { };
  wiiu-downloader = pkgs.callPackage ./wiiu-downloader.nix { };
  wlroots-bridge = pkgs.callPackage ./wlroots-bridge.nix { };
}
