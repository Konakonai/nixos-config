{
  config,
  lib,
  lilyaTheme,
  pkgs,
  ...
}:

let
  inherit (lilyaTheme) palette;
  inherit (palette) terminal;

  logoSvg = ../../assets/fastfetch-nixos-logo.svg;
  logoPng =
    pkgs.runCommand "fastfetch-nixos-logomark.png"
      {
        nativeBuildInputs = [ pkgs.resvg ];
      }
      ''
        resvg -w 640 ${logoSvg} $out
      '';

  starshipFishInit = pkgs.runCommand "starship-init.fish" { } ''
    ${lib.getExe config.programs.starship.package} init fish --print-full-init > $out
  '';

  direnvFishInit = pkgs.runCommand "direnv-hook.fish" { } ''
    ${lib.getExe config.programs.direnv.package} hook fish > $out
  '';

  zoxideFishInit = pkgs.runCommand "zoxide-init.fish" { } ''
    ${lib.getExe config.programs.zoxide.package} init fish > $out
  '';
in
{
  home.sessionPath = [
    "$HOME/.npm-global/bin"
  ];

  home.sessionVariables = {
    MANPAGER = "sh -c 'col -bx | bat -l man -p'";
    MANROFFOPT = "-c";
  };

  programs.fish = {
    enable = true;
    preferAbbrs = true;

    shellAbbrs = {
      gs = "git status";
    };

    functions.eza = {
      wraps = "eza";
      body = "command eza --icons=auto --git --group-directories-first $argv";
    };

    interactiveShellInit = lib.mkMerge [
      ''
        if test "$TERM" != "dumb" -a "$TERM" != "linux"
          source ${starshipFishInit}
        end
        source ${zoxideFishInit}
      ''
      (lib.mkAfter ''
        if not functions -q __direnv_export_eval
          source ${direnvFishInit}
        end
      '')
    ];
  };

  programs.man.generateCaches = false;

  programs.bash = {
    enable = true;

    shellAliases = {
      eza = "eza --icons=auto --git --group-directories-first";
      gs = "git status";
    };
  };

  programs.bat.enable = true;

  programs.eza = {
    enable = true;
    enableBashIntegration = true;
    enableFishIntegration = true;
  };

  programs.fzf = {
    enable = true;
    enableBashIntegration = true;
    enableFishIntegration = true;
    defaultCommand = "fd --type f --hidden --exclude .git";
    defaultOptions = [
      "--height=40%"
      "--layout=reverse"
      "--border"
    ];
    fileWidget.command = "fd --type f --hidden --exclude .git";
    changeDirWidget.command = "fd --type d --hidden --exclude .git";
  };

  programs.zoxide = {
    enable = true;
    enableBashIntegration = true;
    enableFishIntegration = false;
  };

  programs.direnv = {
    enable = true;
    enableFishIntegration = false;
    nix-direnv.enable = true;
  };

  programs.git = {
    enable = true;
    lfs.enable = true;

    settings = {
      user.name = "Konakonai";
      user.email = "215785833+Konakonai@users.noreply.github.com";
      init.defaultBranch = "main";
      core.autocrlf = "input";
      pull.rebase = true;
      push.autoSetupRemote = true;
      diff.algorithm = "histogram";
      merge.conflictstyle = "zdiff3";
      rerere.enabled = true;
      branch.sort = "-committerdate";
    };
  };

  programs.delta = {
    enable = true;
    enableGitIntegration = true;
    options = {
      navigate = true;
      line-numbers = true;
    };
  };

  programs.starship = {
    enable = true;
    enableFishIntegration = false;

    settings = {
      format = "$nix_shell$directory$git_branch$git_status$cmd_duration$line_break$character";

      character = {
        success_symbol = "[ ❯](bold ${palette.lavender})";
        error_symbol = "[ ❯](bold ${terminal.normal.red})";
      };

      directory = {
        style = "bold ${terminal.normal.cyan}";
        format = "[$path]($style) [$read_only]($read_only_style)";
        truncation_length = 3;
        truncate_to_repo = true;
        read_only = "";
        read_only_style = terminal.normal.red;
      };

      directory.substitutions = {
        "Documents" = "󱔗 Documents";
        "Downloads" = " Downloads";
        "Music" = "󰎆 Music";
        "Pictures" = " Pictures";
        "Projects" = "󱂚 Projects";
      };

      git_branch = {
        symbol = " ";
        style = "bold ${terminal.bright.blue}";
        format = "on [$symbol$branch]($style) ";
      };

      git_status = {
        style = "bold ${palette.tertiary}";
        format = "[($all_status$ahead_behind)]($style) ";
        conflicted = "=";
        ahead = "⇡";
        behind = "⇣";
        diverged = "⇕";
        untracked = "?";
        modified = "!";
        staged = "+";
        renamed = "»";
        deleted = "✘";
      };

      nix_shell = {
        symbol = " ";
        style = "bold ${terminal.normal.blue}";
        format = "via [$symbol\\($name\\)]($style) ";
      };

      cmd_duration = {
        min_time = 2000;
        style = "bold ${palette.accent}";
        format = "took [$duration]($style) ";
      };

      line_break = {
        disabled = false;
      };
    };
  };

  programs.kitty = {
    enable = true;

    font = {
      name = lilyaTheme.fonts.mono;
      size = lilyaTheme.fonts.terminalSize;
    };

    settings = {
      confirm_os_window_close = 0;
      enable_audio_bell = false;
      linux_display_server = "wayland";

      background_opacity = "1.0";
      window_padding_width = 16;

      modify_font = "cell_height 115%";

      cursor_shape = "block";
      cursor_trail = 1;
      cursor_trail_decay = "0.1 0.3";

      scrollback_lines = 10000;
      scrollback_pager = "less --chop-long-lines --RAW-CONTROL-CHARS +INPUT_LINE_NUMBER";

      tab_bar_edge = "bottom";
      tab_bar_style = "powerline";
      tab_powerline_style = "round";
      tab_bar_min_tabs = 1;
      tab_bar_margin_height = "0 0";

      url_style = "curly";
      open_url_with = "zen-beta";
    };

    extraConfig = ''
      envinclude KITTY_CONF_*
      include themes/noctalia.conf
    '';
  };

  xdg.configFile."fastfetch/config.jsonc".text = builtins.toJSON {
    "$schema" = "https://github.com/fastfetch-cli/fastfetch/raw/master/doc/json_schema.json";

    logo = {
      type = "kitty-direct";
      source = "${logoPng}";
      width = 26;
      preserveAspectRatio = true;
      padding = {
        top = 1;
        left = 2;
        right = 3;
      };
    };

    display = {
      separator = "  ";
      key = {
        width = 12;
      };
    };

    modules = [
      {
        type = "title";
        color = {
          user = "magenta";
          at = "cyan";
          host = "blue";
        };
      }
      {
        type = "separator";
        string = "─";
        outputColor = "bright_black";
      }
      {
        type = "os";
        key = "󱄅  OS";
        keyColor = "blue";
        format = "{pretty-name}";
      }
      {
        type = "host";
        key = "󰌢  Host";
        keyColor = "blue";
        format = "{version}";
      }
      {
        type = "kernel";
        key = "  Kernel";
        keyColor = "blue";
        format = "{sysname} {release}";
      }
      {
        type = "uptime";
        key = "󰅐  Uptime";
        keyColor = "blue";
      }
      {
        type = "packages";
        key = "󰏗  Pkgs";
        keyColor = "blue";
        combined = true;
        disabled = [ "winget" ];
      }
      {
        type = "wm";
        key = "  WM";
        keyColor = "cyan";
        format = "{pretty-name} ({protocol-name})";
      }
      {
        type = "display";
        key = "󰍹  Display";
        keyColor = "cyan";
        compactType = "original";
      }
      {
        type = "shell";
        key = "  Shell";
        keyColor = "cyan";
      }
      {
        type = "terminal";
        key = "  Term";
        keyColor = "cyan";
      }
      {
        type = "cpu";
        key = "  CPU";
        keyColor = "magenta";
        format = "{name} ({cores-logical})";
      }
      {
        type = "gpu";
        key = "󰢮  GPU";
        keyColor = "magenta";
        format = "{name}";
      }
      {
        type = "memory";
        key = "  Memory";
        keyColor = "magenta";
        format = "{used} / {total} ({percentage})";
      }
      {
        type = "disk";
        key = "󰋊  Disk";
        keyColor = "magenta";
        folders = "/";
        format = "{size-used} / {size-total} ({size-percentage})";
      }
      {
        type = "localip";
        key = "󰩟  IP";
        keyColor = "magenta";
        compact = true;
      }
      "break"
      {
        type = "colors";
        symbol = "circle";
      }
    ];
  };
}
