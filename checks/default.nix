{
  pkgs,
  config,
  hostProfile,
}:

let
  inherit (pkgs) lib;
  home = config.home-manager.users.${hostProfile.user.userName};
  python = pkgs.python3.withPackages (ps: [ ps.pyyaml ]);
  qtPluginPath = config.environment.variables.QT_PLUGIN_PATH;
  qtPluginList =
    if builtins.isList qtPluginPath then qtPluginPath else lib.splitString ":" qtPluginPath;
in
assert lib.hasInfix "fcitx5" (toString qtPluginPath);
assert builtins.length qtPluginList > 1;
assert home.programs.zen-browser.profiles.default.settings."media.peerconnection.ice.no_host";
assert
  builtins.fromJSON config.environment.etc."chromium/policies/managed/webrtc.json".text == {
    WebRtcIPHandlingPolicy = "default_public_interface_only";
  };
assert
  config.environment.etc."brave/policies/managed/webrtc.json".text
  == config.environment.etc."chromium/policies/managed/webrtc.json".text;
assert !(home.xdg.configFile ? "zed/settings.json");
assert !(home.home.file ? ".config/zed/settings.json");
assert !(home.xdg.configFile ? "noctalia/settings.toml");
assert !(home.home.file ? ".local/state/noctalia/settings.toml");
assert lib.assertMsg (config.nix.settings.max-jobs * config.nix.settings.cores <= 32)
  "max-jobs * cores must stay <= 32: on 2026-12-16 a bootbuild ran 34 cc1plus at once and exhausted 32G RAM + 16G zram";
assert lib.assertMsg (config.systemd.services.nix-daemon.serviceConfig ? MemoryMax)
  "nix-daemon needs a cgroup MemoryMax so a runaway build OOMs inside its cgroup; systemd-oomd watches no cgroup here";
assert lib.assertMsg (config.systemd.services.nix-daemon.serviceConfig.OOMScoreAdjust > 300)
  "nix-daemon OOMScoreAdjust must exceed Electron children's 200-300, or a global OOM kills Claude before the build";
assert lib.assertMsg (config.programs.xwayland.defaultFontPath == "")
  "a non-empty xwayland defaultFontPath (fonts.fontDir) forces a local xwayland rebuild on every update; niri's xwayland-core-fonts adds X11 fonts at runtime instead";
{
  configuration =
    pkgs.runCommand "configuration-regressions"
      {
        nativeBuildInputs = [
          python
          pkgs.bash
          pkgs.coreutils
          pkgs.gawk
          pkgs.git
          pkgs.gnugrep
          pkgs.gnused
          pkgs.jq
          pkgs.mihomo
          pkgs.util-linux
        ];
        src = pkgs.lib.fileset.toSource {
          root = ../.;
          fileset = pkgs.lib.fileset.unions [
            ../scripts
            ../modules/services/mihomo
          ];
        };
      }
      ''
        set -euo pipefail
        cp -R "$src" source
        chmod -R u+w source
        cd source
        python -B -m unittest discover -s scripts/tests -v

        mihomo_work="$(mktemp -d)"
        cp ${pkgs.v2ray-geoip}/share/v2ray/geoip.dat "$mihomo_work/GeoIP.dat"
        cp ${pkgs.v2ray-domain-list-community}/share/v2ray/geosite.dat "$mihomo_work/GeoSite.dat"
        mkdir -p "$mihomo_work/rule_provider" "$mihomo_work/urnetwork"
        printf 'payload:\n  - DOMAIN,ads.example.com\n' > "$mihomo_work/rule_provider/awavenue-ads.yaml"
        printf 'proxies: []\n' > "$mihomo_work/urnetwork/provider.yaml"
        cat > "$mihomo_work/glados.yaml" <<'EOF'
        proxies:
          - name: US-Fixed-01
            type: direct
          - name: TW-Fixed-01
            type: direct
          - name: JP-Fixed-01
            type: direct
          - name: SG-Fixed-01
            type: direct
          - name: HK-Fixed-01
            type: direct
          - name: Fast-B1-1
            type: direct
        EOF
        cat > "$mihomo_work/proxies.yaml" <<'EOF'
        proxies:
          - name: JP-Azure
            type: direct
          - name: US-NexIP-Sticky
            type: direct
        proxy-providers:
          glados:
            type: file
            path: ./glados.yaml
          glados-fixed-ip:
            type: file
            path: ./glados.yaml
        EOF
        bash scripts/generate-mihomo-config.sh \
          modules/services/mihomo/config-before-proxies.yaml \
          "$mihomo_work/proxies.yaml" \
          modules/services/mihomo/config-after-proxies.yaml \
          "$mihomo_work/config.yaml" \
          modules/services/mihomo/config-extra-providers.yaml
        sed -i "s|/var/lib/urnetwork-tr/provider.yaml|$mihomo_work/urnetwork/provider.yaml|g" "$mihomo_work/config.yaml"
        printf '\ngeodata-mode: true\n' >> "$mihomo_work/config.yaml"
        SAFE_PATHS="$mihomo_work/urnetwork" mihomo -t -d "$mihomo_work" -f "$mihomo_work/config.yaml"

        touch "$out"
      '';

  lint =
    pkgs.runCommand "lint"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.shellcheck
          pkgs.statix
          pkgs.deadnix
          pkgs.nixfmt
        ];
        src = pkgs.lib.fileset.toSource {
          root = ../.;
          fileset = pkgs.lib.fileset.unions [
            (pkgs.lib.fileset.fileFilter (file: file.hasExt "nix") ../.)
            ../scripts
            ../modules
            ../secrets
            ../AGENTS.md
            ../README.md
            ../statix.toml
          ];
        };
      }
      ''
        set -euo pipefail
        cd "$src"
        statix check .
        deadnix --fail --exclude hardware-configuration.nix .
        if ! find . -name '*.nix' -exec nixfmt --check {} +; then
          echo "Nix formatting failed; run 'nix fmt'." >&2
          exit 1
        fi
        python3 scripts/check-repo-hygiene.py .
        shellcheck -s bash scripts/*.sh
        touch "$out"
      '';

  niri-config =
    pkgs.runCommand "niri-session-config"
      {
        nativeBuildInputs = [ home.programs.niri.package ];
        niriConfig = home.xdg.configFile.niri-config.source;
      }
      ''
        set -euo pipefail
        grep -F 'include "noctalia.kdl" optional=true' "$niriConfig"
        grep -F 'include "gpu.kdl" optional=true' "$niriConfig"

        work="$(mktemp -d)"
        cp "$niriConfig" "$work/config.kdl"

        niri validate -c "$work/config.kdl"

        cat > "$work/noctalia.kdl" <<'EOF'
        layout {
            focus-ring {
                active-color "#7c5cfa"
            }
        }
        EOF
        niri validate -c "$work/config.kdl"

        printf '%s\n' 'this is not valid kdl' > "$work/noctalia.kdl"
        if niri validate -c "$work/config.kdl"; then
          echo "corrupt noctalia.kdl was accepted" >&2
          exit 1
        fi

        touch "$out"
      '';
}
