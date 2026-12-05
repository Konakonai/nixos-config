{
  hostProfile,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  inherit (pkgs.lilya)
    antigravity
    codex-desktop
    computer-use-linux
    gemini-api
    google-colab-cli
    opencli
    wlroots-bridge
    ;

  cuState = ''"$XDG_RUNTIME_DIR/claude-cu"'';
  claude-cu-desk = pkgs.writeShellApplication {
    name = "claude-cu-desk";
    runtimeInputs = [ pkgs.sway ];
    text = ''
      state=${cuState}
      mkdir -p "$state"
      if [ "''${1-}" = stop ]; then
        [ -r "$state/pid" ] && kill "$(cat "$state/pid")"
        exit 0
      fi

      config="$state/sway.conf"
      {
        echo "default_border none"
        echo "focus_follows_mouse no"
        echo "output HEADLESS-1 mode 1920x1200 scale 1.25 bg #303030 solid_color"
        # shellcheck disable=SC2016
        printf '%s\n' "exec sh -c 'printf \"WAYLAND_DISPLAY=%s\\nDISPLAY=%s\\n\" \"\$WAYLAND_DISPLAY\" \"\''${DISPLAY-}\" > $state/env.tmp && mv $state/env.tmp $state/env'"
      } > "$config"

      trap 'rm -f "$state/env" "$state/pid"' EXIT
      env -u WAYLAND_DISPLAY -u DISPLAY -u NIRI_SOCKET \
        WLR_BACKENDS=headless \
        WLR_RENDERER=pixman \
        WLR_LIBINPUT_NO_DEVICES=1 \
        sway -c "$config" &
      echo $! > "$state/pid"
      wait
    '';
  };

  claude-cu-run = pkgs.writeShellApplication {
    name = "claude-cu-run";
    text = ''
      env=${cuState}/env
      if [ ! -r "$env" ]; then
        echo "claude-cu-run: claude-cu-desk is not running" >&2
        exit 1
      fi
      set -a
      # shellcheck disable=SC1090
      . "$env"
      set +a
      exec "$@"
    '';
  };

  claude-desktop =
    (inputs.claude-desktop.packages.${pkgs.stdenv.hostPlatform.system}.claude-desktop.override {
      electron = pkgs.electron_44;
    }).overrideAttrs
      (oldAttrs: {
        postFixup = (oldAttrs.postFixup or "") + ''
          wrapProgram $out/bin/claude-desktop \
            --set CHROME_DEVEL_SANDBOX "$out/lib/claude-desktop/chrome-sandbox"

          pty=$out/lib/claude-desktop/resources/app.asar.unpacked/node_modules/node-pty/prebuilds/linux-x64/pty.node
          chmod u+w "$pty"
          patchelf --add-rpath ${lib.makeLibraryPath [ pkgs.stdenv.cc.cc.lib ]} "$pty"
        '';
      });

  swaySandbox = pkgs.writeShellApplication {
    name = "sway-sandbox";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.gnugrep
      pkgs.sway
      pkgs.util-linux
      wlroots-bridge
    ];
    text = builtins.readFile ../../scripts/sway-sandbox.sh;
  };

  wlrootsBridgeSkill = ''
    ---
    name: wlroots-bridge
    description: >-
      Control a wlroots Wayland compositor (such as an isolated headless Sway
      sandbox via sway-sandbox, or Sway/Hyprland/Niri) using the pure-Rust
      wlroots-bridge CLI over Wayland virtual-pointer, virtual-keyboard,
      screencopy, and foreign-toplevel protocols.
    ---

    # wlroots-bridge & sway-sandbox

    Use `sway-sandbox` + `wlroots-bridge` when you need an **isolated Wayland
    desktop sandbox** that does not hijack the user's host Niri cursor or window
    focus, or when you want stateless Wayland-native screenshot/input control.

    ## Isolated Headless Sway Workflow

    1. Start the sandbox (defaults to `1920x1080`):
       ```bash
       sway-sandbox start
       # or: sway-sandbox start --resolution 1280x800
       ```
    2. Launch a GUI app inside the sandbox in the background:
       ```bash
       sway-sandbox run <app> >/tmp/sandbox-app.log 2>&1 &
       ```
    3. Verify compositor protocols and capture screenshots / control input:
       ```bash
       sway-sandbox bridge doctor
       sway-sandbox bridge screens
       sway-sandbox bridge windows
       sway-sandbox bridge screenshot | jq -r .base64 | base64 -d > /tmp/sandbox.jpg
       sway-sandbox bridge pointer-click --x 640 --y 400 --button left --count 1
       sway-sandbox bridge pointer-scroll --x 640 --y 400 --dy 5
       sway-sandbox bridge type --text "hello"
       sway-sandbox bridge key-sequence --keys "ctrl+l"
       ```
    4. Stop the sandbox when finished:
       ```bash
       sway-sandbox stop
       ```

    ## Notes

    - `wlroots-bridge` outputs one JSON object/array on stdout per command.
    - `screenshot` and `zoom` return JSON with a `base64` JPEG field; decode it to a file and inspect with `read_file` instead of printing raw base64.
    - Check `wlroots-bridge --help` or `wlroots-bridge <subcommand> --help` for exact flags.
  '';

  cuPackageDir = "${computer-use-linux}/share/computer-use-linux";
  cuSkillsDir = "${cuPackageDir}/skills/computer-use-linux";

  frontendDesignSkill = "${inputs.demolab}/skills/gemini-frontend-design";

  opencliSkillsDir = "${opencli}/share/opencli/skills";
  opencliSkillNames = [
    "opencli-adapter-author"
    "opencli-autofix"
    "opencli-browser"
    "opencli-usage"
  ];
in
{
  programs.nix-ld.enable = true;
  programs.nix-ld.libraries = with pkgs; [
    fontconfig
    freetype
    lcms2
    nspr
    nss
  ];

  programs.ydotool.enable = true;
  users.users.${hostProfile.user.userName}.extraGroups = [ "ydotool" ];

  home-manager.users.${hostProfile.user.userName} = {
    home.packages = [
      antigravity
      claude-cu-desk
      claude-cu-run
      claude-desktop
      codex-desktop
      computer-use-linux
      gemini-api
      google-colab-cli
      opencli
      swaySandbox
      wlroots-bridge
      inputs.lanner.packages.${pkgs.stdenv.hostPlatform.system}.default
      inputs.pi.packages.${pkgs.stdenv.hostPlatform.system}.default
    ];

    xdg.desktopEntries.antigravity = {
      name = "Antigravity";
      exec = "${lib.getExe antigravity} %F";
      icon = "antigravity";
      type = "Application";
      categories = [ "Utility" ];
      terminal = false;
      mimeType = [ "x-scheme-handler/antigravity" ];
    };

    home.file = {
      ".claude/skills/token-band".source = "${inputs.lilya-tools}/claude-token-band";

      ".claude/skills/gemini-frontend-design".source = frontendDesignSkill;
      ".gemini/config/skills/gemini-frontend-design" = {
        source = frontendDesignSkill;
        recursive = true;
      };

      ".gemini/config/skills/colab-operator" = {
        source = "${google-colab-cli}/share/google-colab-cli/skills/colab-operator";
        recursive = true;
      };
      ".pi/agent/skills/colab-operator".source =
        "${google-colab-cli}/share/google-colab-cli/skills/colab-operator";

      ".pi/agent/extensions/computer-use-linux".source = cuPackageDir;
      ".pi/agent/skills/computer-use-linux".source = cuSkillsDir;
      ".pi/agent/skills/wlroots-bridge/SKILL.md".text = wlrootsBridgeSkill;

      ".gemini/config/plugins/computer-use-linux/plugin.json".text = builtins.toJSON {
        name = "computer-use-linux";
        displayName = "Computer Use Linux";
        inherit (computer-use-linux) version;
        description = "Native Linux desktop control over MCP: AT-SPI accessibility trees, screenshots, window targeting, and Wayland/X11 input.";
        homepage = "https://github.com/agent-sh/computer-use-linux";
        license = "MIT";
      };
      ".gemini/config/plugins/computer-use-linux/mcp_config.json".text = builtins.toJSON {
        mcpServers.computer-use-linux = {
          command = "${computer-use-linux}/bin/computer-use-linux";
          args = [ "mcp" ];
        };
      };
      ".gemini/config/plugins/computer-use-linux/skills/computer-use-linux" = {
        source = cuSkillsDir;
        recursive = true;
      };
      ".gemini/config/skills/wlroots-bridge/SKILL.md".text = wlrootsBridgeSkill;

      ".gemini/config/plugins/opencli/plugin.json".text = builtins.toJSON {
        name = "opencli";
        displayName = "OpenCLI";
        inherit (opencli) version;
        description = "Drive logged-in Chromium/Brave profiles and deterministic site adapters with OpenCLI.";
        homepage = "https://opencli.info";
        repository = "https://github.com/jackwener/OpenCLI";
      };
      ".gemini/config/plugins/opencli/skills" = {
        source = opencliSkillsDir;
        recursive = true;
      };
    }
    // builtins.listToAttrs (
      map (name: {
        name = ".pi/agent/skills/${name}";
        value.source = "${opencliSkillsDir}/${name}";
      }) opencliSkillNames
    );
  };
}
