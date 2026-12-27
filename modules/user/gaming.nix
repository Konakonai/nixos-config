{
  hostProfile,
  lib,
  pkgs,
  ...
}:

let
  gameStatus = pkgs.writeShellScriptBin "game-status" ''
    set -euo pipefail

    section() {
      printf '\n== %s ==\n' "$1"
    }

    section "GPU"
    if command -v nvidia-smi >/dev/null 2>&1; then
      nvidia-smi \
        --query-gpu=name,pstate,power.draw,memory.used,memory.total \
        --format=csv,noheader,nounits 2>/dev/null || true
      nvidia-smi \
        --query-compute-apps=pid,process_name,used_memory \
        --format=csv,noheader,nounits 2>/dev/null || true
    else
      echo "nvidia-smi not found"
    fi

    section "GameMode"
    if command -v gamemoded >/dev/null 2>&1; then
      gamemoded -s 2>/dev/null || true
    else
      echo "gamemoded not found"
    fi

    section "Focused window"
    if command -v niri >/dev/null 2>&1; then
      niri msg --json focused-window 2>/dev/null \
        | ${pkgs.jq}/bin/jq '{title, app_id, pid}' 2>/dev/null \
        || true
    else
      echo "niri not found"
    fi

    section "Controllers"
    for node in /dev/input/js*; do
      [ -e "$node" ] || continue
      name="$(cat "/sys/class/input/$(basename "$node")/device/name" 2>/dev/null || true)"
      printf '%s %s\n' "$node" "$name"
    done

    section "Vulkan"
    if [ -x ${pkgs.vulkan-tools}/bin/vulkaninfo ]; then
      ${pkgs.vulkan-tools}/bin/vulkaninfo --summary 2>/dev/null \
        | ${pkgs.gnugrep}/bin/grep -E 'GPU id|deviceName|apiVersion|driverName' \
        || true
    else
      echo "vulkaninfo not found"
    fi
  '';
in
{
  hardware.xpadneo.enable = true;

  programs.steam = {
    enable = true;
    package = pkgs.steamWithMillennium.override {
      extraEnv.FONTCONFIG_FILE = "${hostProfile.user.homeDirectory}/.config/fontconfig/steam.conf";
    };
    extraPackages = with pkgs; [
      pulseaudio
    ];
    remotePlay.openFirewall = true;
  };

  programs.gamemode.enable = true;
  programs.gamescope = {
    enable = true;
    capSysNice = true;
  };

  home-manager.users.${hostProfile.user.userName} =
    { config, ... }:
    let
      steamFollow = pkgs.writeShellApplication {
        name = "steam-follow";
        runtimeInputs = [
          pkgs.python3
          config.programs.niri.package
        ];
        text = ''
          exec python3 ${../../scripts/steam-follow.py} "$@"
        '';
      };

      gameRun = pkgs.writeShellApplication {
        name = "game-run";
        runtimeInputs = [
          pkgs.gamemode
          pkgs.jq
          config.programs.niri.package
          steamFollow
        ];
        text = ''
          usage() {
            cat <<'EOF'
          Usage: game-run [--scope] [--res WxH] [--hud] [--igpu] [--] <command...>

          Options:
            --scope      Run inside gamescope (fixes fractional scaling blur and cursor offset)
            --res WxH    Inner game resolution when using --scope (e.g. 2560x1440 or 1920x1080)
            --hud        Enable MangoHud (toggle with Right Shift + F12)
            --igpu       Keep Intel iGPU instead of offloading to NVIDIA RTX 4060
            -h, --help   Show this help
          EOF
          }

          use_scope=0
          use_hud=0
          use_dgpu=1
          inner_res=""

          while [ "$#" -gt 0 ]; do
            case "$1" in
              --scope)
                use_scope=1
                shift
                ;;
              --hud)
                use_hud=1
                shift
                ;;
              --igpu)
                use_dgpu=0
                shift
                ;;
              --res)
                if [ "$#" -lt 2 ]; then
                  echo "game-run: --res requires WxH" >&2
                  exit 2
                fi
                inner_res="$2"
                shift 2
                ;;
              -h|--help)
                usage
                exit 0
                ;;
              --)
                shift
                break
                ;;
              -*)
                echo "game-run: unknown option: $1" >&2
                usage >&2
                exit 2
                ;;
              *)
                break
                ;;
            esac
          done

          if [ "$#" -eq 0 ]; then
            usage >&2
            exit 2
          fi

          if [ "$use_dgpu" -eq 1 ]; then
            export __NV_PRIME_RENDER_OFFLOAD=1
            export __NV_PRIME_RENDER_OFFLOAD_PROVIDER=NVIDIA-G0
            export __GLX_VENDOR_LIBRARY_NAME=nvidia
            export __VK_LAYER_NV_optimus=NVIDIA_only
            export PROTON_ENABLE_NVAPI=1
          fi

          cmd=("$@")
          if command -v gamemoderun >/dev/null 2>&1; then
            cmd=(gamemoderun "''${cmd[@]}")
          fi

          if [ "$use_scope" -eq 1 ]; then
            out_w=2560
            out_h=1440
            out_hz=60
            if [ -n "''${NIRI_SOCKET:-}" ]; then
              if mode_line="$(niri msg --json focused-output 2>/dev/null | jq -r '
                .modes[.current_mode] // empty
                | "\(.width) \(.height) \(((.refresh_rate // 60000) + 500) / 1000 | floor)"
              ' 2>/dev/null)" && [ -n "$mode_line" ]; then
                read -r out_w out_h out_hz <<< "$mode_line"
              fi
            fi

            game_w="$out_w"
            game_h="$out_h"
            if [ -n "$inner_res" ]; then
              if [[ "$inner_res" =~ ^([0-9]+)x([0-9]+)$ ]]; then
                game_w="''${BASH_REMATCH[1]}"
                game_h="''${BASH_REMATCH[2]}"
              else
                echo "game-run: invalid --res '$inner_res' (expected WxH, e.g. 2560x1440)" >&2
                exit 2
              fi
            fi

            gamescope_bin="gamescope"
            if [ -x /run/wrappers/bin/gamescope ]; then
              gamescope_bin="/run/wrappers/bin/gamescope"
            fi

            scope_args=(
              -W "$out_w"
              -H "$out_h"
              -w "$game_w"
              -h "$game_h"
              -r "$out_hz"
              -f
              --force-grab-cursor
            )
            if [ "$use_hud" -eq 1 ]; then
              scope_args+=(--mangoapp)
            fi
            exec "$gamescope_bin" "''${scope_args[@]}" -- "''${cmd[@]}"
          fi

          if [ "$use_hud" -eq 1 ]; then
            export MANGOHUD=1
          fi
          if [ -n "''${SteamAppId:-}" ] && [ -n "''${NIRI_SOCKET:-}" ]; then
            exec steam-follow "''${cmd[@]}"
          fi
          exec "''${cmd[@]}"
        '';
      };
    in
    {
      home.sessionVariables.SDL_GAMECONTROLLERCONFIG = "050018dc491900000a0400001b010000,Xbox Wireless Controller,a:b0,b:b1,x:b2,y:b3,leftshoulder:b4,rightshoulder:b5,back:b6,start:b7,leftstick:b8,rightstick:b9,dpup:h0.1,dpdown:h0.4,dpleft:h0.8,dpright:h0.2,leftx:a0,lefty:a1,rightx:a3,righty:a4,lefttrigger:a2,righttrigger:a5,platform:Linux,";

      home.packages = with pkgs; [
        cabextract
        cemu
        crosspipe
        dolphin-emu
        evtest
        gameRun
        gameStatus
        steamFollow
        heroic
        linuxConsoleTools
        mangohud
        eden
        protonup-qt
        protontricks
        vulkan-tools
        wineWow64Packages.stableFull
        winetricks
        lilya.minecraft-launcher
        lilya.wiiu-downloader
      ];

      xdg.desktopEntries.minecraft-launcher = {
        name = "Minecraft Launcher";
        exec = lib.getExe pkgs.lilya.minecraft-launcher;
        icon = "${config.home.homeDirectory}/.minecraft/launcher/icons/minecraft256.png";
        categories = [ "Game" ];
        terminal = false;
      };

      xdg.configFile."MangoHud/MangoHud.conf".text = ''
        legacy_layout=false
        horizontal
        fps
        frametime
        frame_timing
        gpu_name
        gpu_stats
        gpu_temp
        gpu_power
        cpu_stats
        ram
        vram
        gamemode
        wine
        engine_version
        vulkan_driver
        toggle_hud=Shift_R+F12
        toggle_logging=Shift_R+F11
        output_folder=${config.home.homeDirectory}/Games/MangoHud
      '';
    };
}
