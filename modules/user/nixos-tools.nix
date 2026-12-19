{
  config,
  hostProfile,
  lib,
  pkgs,
  ...
}:

let
  nh = lib.getExe pkgs.nh;

  prefetchHeavy = pkgs.writeShellApplication {
    name = "prefetch-heavy";
    runtimeInputs = [
      pkgs.aria2
      pkgs.nix
      pkgs.python3
    ];
    text = ''
      exec python3 ${../../scripts/prefetch-heavy.py} --flake ${lib.escapeShellArg hostProfile.user.nixosConfigPath} "$@"
    '';
  };

  switchGuard = ../../scripts/switch-guard.py;

  mkNhOsWrapper =
    name: subcommand: guarded:
    pkgs.writeShellScriptBin name ''
      set -euo pipefail
      export PATH="/run/wrappers/bin:$PATH"
      if [ "''${NO_PREFETCH_HEAVY:-0}" != "1" ]; then
        ${lib.getExe prefetchHeavy} || true
      fi
      ${
        if guarded then
          ''
            tmp="$(${pkgs.coreutils}/bin/mktemp -d)"
            trap '${pkgs.coreutils}/bin/rm -rf "$tmp"' EXIT
            ${nh} os build -o "$tmp/result" ${hostProfile.user.nixosConfigPath} "$@"
            if [ ! -e "$tmp/result" ]; then
              exit 0
            fi
            ${pkgs.python3}/bin/python3 ${switchGuard} --current /run/current-system --next "$tmp/result"
            target="$(${pkgs.coreutils}/bin/readlink -f "$tmp/result")"
            ${pkgs.coreutils}/bin/rm -rf "$tmp"
            trap - EXIT
            exec ${nh} os ${subcommand} --diff=never "$target"
          ''
        else
          ''
            exec ${nh} os ${subcommand} ${hostProfile.user.nixosConfigPath} "$@"
          ''
      }
    '';

  rebuild = mkNhOsWrapper "rebuild" "switch" true;
  testbuild = mkNhOsWrapper "testbuild" "test" true;

  bootbuild = mkNhOsWrapper "bootbuild" "boot" false;

  update-pins = pkgs.writeShellApplication {
    name = "update-pins";
    runtimeInputs = [
      pkgs.aria2
      pkgs.coreutils
      pkgs.curl
      pkgs.flatpak
      pkgs.git
      pkgs.gnused
      pkgs.jq
      pkgs.nix
      pkgs.lilya.nix-update
    ];
    text = ''
      if [ -z "''${CI:-}" ]; then
        echo "update-pins: a local lock differs from the one CI pushed to nononix, so building it compiles every custom variant; prefer 'upgrade --fresh'" >&2
      fi
      exec ${pkgs.bash}/bin/bash ${../../scripts/update-pins.sh} ${lib.escapeShellArg hostProfile.user.nixosConfigPath} "$@"
    '';
  };

  local-builds = pkgs.writeShellApplication {
    name = "local-builds";
    runtimeInputs = [
      pkgs.nix
      pkgs.python3
    ];
    text = ''
      exec python3 ${../../scripts/local-builds.py} ${lib.escapeShellArg hostProfile.user.nixosConfigPath} "$@"
    '';
  };

  upgrade = pkgs.writeShellApplication {
    name = "upgrade";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gh
      pkgs.git
      pkgs.gnused
      pkgs.jq
      rebuild
      bootbuild
    ];
    text = ''
      exec ${pkgs.bash}/bin/bash ${../../scripts/upgrade.sh} ${lib.escapeShellArg hostProfile.user.nixosConfigPath} "$@"
    '';
  };

  defaultsDir = "${config.xdg.dataHome}/nixos-config/defaults";
  noctaliaDefaults = config.xdg.configFile."noctalia/config.toml".source;
  jsonc = ../../scripts/jsonc.py;
  configDrift = pkgs.writeShellApplication {
    name = "config-drift";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.python3
      config.programs.noctalia.package
    ];
    text = ''
      case "''${1:-}" in
        noctalia)
          current="$(mktemp)"
          default="$(mktemp)"
          trap 'rm -f "$current" "$default"' EXIT
          noctalia config export merged > "$current"
          python3 - "${noctaliaDefaults}" "$current" "$default" <<'PYTHON'
      import json
      from pathlib import Path
      import sys
      import tomllib
      seed, current, default = map(Path, sys.argv[1:])
      for source, target in ((seed, default), (current, current)):
          data = tomllib.loads(source.read_text())
          target.write_text(json.dumps(data, sort_keys=True, indent=2, ensure_ascii=False) + "\n")
      PYTHON
          diff -u "$default" "$current"
          ;;
        zed)
          current="$(mktemp)"
          default="$(mktemp)"
          trap 'rm -f "$current" "$default"' EXIT
          python3 ${jsonc} canonicalize "${config.xdg.configHome}/zed/settings.json" > "$current"
          python3 ${jsonc} canonicalize "${defaultsDir}/zed-settings.json" > "$default"
          diff -u "$default" "$current"
          ;;
        *)
          echo "usage: config-drift <noctalia|zed>" >&2
          exit 2
          ;;
      esac
    '';
  };
in
{
  home.packages = [
    rebuild
    testbuild
    bootbuild
    prefetchHeavy
    update-pins
    local-builds
    upgrade
    configDrift
  ];
}
