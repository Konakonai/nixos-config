{
  hostProfile,
  lib,
  pkgs,
  ...
}:

let
  dbFile = lib.escapeShellArg "${hostProfile.services.openlistDataDir}/data.db";

  refreshOpenList = pkgs.writeShellScriptBin "refresh-openlist" ''
    set -euo pipefail

    openlist="${pkgs.openlist}/bin/OpenList"
    curl="${pkgs.curl}/bin/curl"
    jq="${pkgs.jq}/bin/jq"
    sed="${pkgs.gnused}/bin/sed"
    tail="${pkgs.coreutils}/bin/tail"
    systemctl="${pkgs.systemd}/bin/systemctl"

    path="''${1:-/quark}"
    data_dir=${lib.escapeShellArg hostProfile.services.openlistDataDir}

    token="$("$openlist" admin token --data "$data_dir" 2>/dev/null | "$sed" -n 's/^Admin token: //p' | "$tail" -n 1)"
    if [ -z "$token" ]; then
      echo "Could not read the OpenList admin token from $data_dir." >&2
      exit 1
    fi

    payload="$("$jq" -cn --arg path "$path" '{path: $path, password: "", page: 1, per_page: 0, refresh: true}')"
    response="$("$curl" -fsS --connect-timeout 5 -X POST \
      -H "Authorization: $token" \
      -H "Content-Type: application/json" \
      -d "$payload" \
      http://127.0.0.1:5244/api/fs/list)"

    count="$(printf '%s' "$response" | "$jq" -r '
      if .code == 200 then
        (.data.content // [] | length)
      else
        error(.message // "OpenList refresh failed")
      end
    ')"

    "$systemctl" --user restart openlist-webdav.service
    echo "OpenList $path refreshed, and the WebDAV mount was restarted. Current item count: $count"
  '';

  jellyfinOpen = pkgs.writeShellScriptBin "jellyfin-open" ''
    set -euo pipefail

    systemctl="${pkgs.systemd}/bin/systemctl"
    curl="${pkgs.curl}/bin/curl"
    sleep_bin="${pkgs.coreutils}/bin/sleep"
    seq_bin="${pkgs.coreutils}/bin/seq"
    xdg_open="${pkgs.xdg-utils}/bin/xdg-open"
    notify_send="${pkgs.libnotify}/bin/notify-send"

    notify() {
      "$notify_send" --app-name=jellyfin "Jellyfin" "$1" >/dev/null 2>&1 || true
    }

    if ! "$systemctl" is-active --quiet jellyfin.service; then
      notify "Starting Jellyfin server..."
      if ! ([ -x /run/wrappers/bin/sudo ] && /run/wrappers/bin/sudo -n "$systemctl" start jellyfin.service 2>/dev/null); then
        if ! "$systemctl" start jellyfin.service; then
          notify "Failed to start Jellyfin server."
          exit 1
        fi
      fi
    fi

    ready=0
    for _ in $("$seq_bin" 30); do
      if "$curl" --noproxy '*' -fsS --connect-timeout 1 --max-time 2 http://127.0.0.1:8096/health >/dev/null 2>&1; then
        ready=1
        break
      fi
      "$sleep_bin" 0.5
    done

    if [ "$ready" -eq 0 ]; then
      notify "Jellyfin is still starting; opening web UI..."
    fi

    exec "$xdg_open" "http://127.0.0.1:8096"
  '';

  jellyfinStop = pkgs.writeShellScriptBin "jellyfin-stop" ''
    set -euo pipefail

    systemctl="${pkgs.systemd}/bin/systemctl"
    notify_send="${pkgs.libnotify}/bin/notify-send"

    notify() {
      "$notify_send" --app-name=jellyfin "Jellyfin" "$1" >/dev/null 2>&1 || true
    }

    if ! "$systemctl" is-active --quiet jellyfin.service; then
      notify "Jellyfin server is already stopped."
      exit 0
    fi

    if ! ([ -x /run/wrappers/bin/sudo ] && /run/wrappers/bin/sudo -n "$systemctl" stop jellyfin.service 2>/dev/null); then
      if ! "$systemctl" stop jellyfin.service; then
        notify "Failed to stop Jellyfin server."
        exit 1
      fi
    fi

    notify "Jellyfin stopped and freed memory."
  '';
in
{
  environment.systemPackages = with pkgs; [
    openlist
    rclone
  ];

  systemd.services.openlist = {
    description = "OpenList Service";
    after = [ "mihomo.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "simple";
      ExecStartPre = [
        (pkgs.writeShellScript "openlist-db-wal" ''
          [ -f ${dbFile} ] || exit 0
          ${pkgs.sqlite}/bin/sqlite3 ${dbFile} 'PRAGMA journal_mode=WAL;' >/dev/null
        '')
      ];
      ExecStart = pkgs.writeShellScript "openlist-start" ''
        ready=0
        for _ in $(${pkgs.coreutils}/bin/seq 60); do
          if ${pkgs.getent}/bin/getent hosts drive.quark.cn >/dev/null 2>&1; then
            ready=1
            break
          fi
          ${pkgs.coreutils}/bin/sleep 1
        done
        if [ "$ready" -eq 0 ]; then
          echo "DNS still not ready after 60 s, starting OpenList anyway" >&2
        fi
        exec ${pkgs.openlist}/bin/OpenList server --data ${lib.escapeShellArg hostProfile.services.openlistDataDir}
      '';
      Restart = "always";
      RestartSec = "5s";
      User = hostProfile.user.userName;
      Group = hostProfile.user.group;

      NoNewPrivileges = true;
      RestrictSUIDSGID = true;
      ProtectHome = "tmpfs";
      BindPaths = [ hostProfile.services.openlistDataDir ];
      PrivateTmp = true;
    };
  };

  services.jellyfin = {
    enable = true;
    user = hostProfile.user.userName;
    inherit (hostProfile.user) group;
    openFirewall = false;
  };

  systemd.services.jellyfin = {
    wantedBy = lib.mkForce [ ];
    serviceConfig = {
      ProtectHome = "read-only";
      InaccessiblePaths = [
        "-/run/user"
      ]
      ++ map (path: "-${hostProfile.user.homeDirectory}/${path}") [
        ".ssh"
        ".gnupg"
        ".config/age"
        ".config/rclone"
        ".config/openlist"
      ];
    };
  };

  home-manager.users.${hostProfile.user.userName} = {
    home.packages = [
      refreshOpenList
      jellyfinOpen
      jellyfinStop
    ];

    xdg.desktopEntries = {
      jellyfin-open = {
        name = "Jellyfin";
        comment = "Start Jellyfin server and open web UI";
        exec = "${jellyfinOpen}/bin/jellyfin-open";
        icon = "jellyfin";
        categories = [
          "AudioVideo"
          "Video"
          "Player"
        ];
        terminal = false;
      };

      jellyfin-stop = {
        name = "Stop Jellyfin";
        comment = "Stop Jellyfin server to free memory";
        exec = "${jellyfinStop}/bin/jellyfin-stop";
        icon = "media-playback-stop";
        categories = [
          "AudioVideo"
          "System"
        ];
        terminal = false;
      };
    };

    systemd.user.services.openlist-webdav = {
      Unit = {
        Description = "Mount OpenList WebDAV with rclone";
        After = [ "network-online.target" ];
        Wants = [ "network-online.target" ];
        ConditionPathExists = "%h/.config/rclone/rclone.conf";
      };

      Service = {
        Type = "notify";
        Environment = [
          "PATH=/run/wrappers/bin:${pkgs.fuse3}/bin:${pkgs.coreutils}/bin"
        ];
        ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p %h/Mounts/OpenList %h/.cache/rclone/openlist";
        ExecStart = "${pkgs.rclone}/bin/rclone mount openlist: %h/Mounts/OpenList --config %h/.config/rclone/rclone.conf --cache-dir %h/.cache/rclone/openlist --vfs-cache-mode full --vfs-cache-max-size 8G --vfs-cache-max-age 24h --vfs-cache-poll-interval 1m --dir-cache-time 5m --poll-interval 0 --umask 022 --log-level NOTICE";
        ExecStop = "-/run/wrappers/bin/fusermount3 -uz %h/Mounts/OpenList";
        Restart = "on-failure";
        RestartSec = "10s";
      };

      Install.WantedBy = [ "default.target" ];
    };

    systemd.user.services.gdrive-mount = {
      Unit = {
        Description = "Mount Google Drive with rclone";
        After = [ "network-online.target" ];
        Wants = [ "network-online.target" ];
        ConditionPathExists = "%h/.config/rclone/rclone.conf";
      };

      Service = {
        Type = "notify";
        Environment = [
          "PATH=/run/wrappers/bin:${pkgs.fuse3}/bin:${pkgs.coreutils}/bin"
        ];
        ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p %h/Mounts/.GoogleDrive %h/.cache/rclone/gdrive";
        ExecStart = "${pkgs.rclone}/bin/rclone mount gdrive-mount: %h/Mounts/.GoogleDrive --config %h/.config/rclone/rclone.conf --cache-dir %h/.cache/rclone/gdrive --vfs-cache-mode full --vfs-cache-max-size 10G --vfs-cache-max-age 24h --dir-cache-time 1000h --poll-interval 1m --exclude /restic/** --umask 022 --log-level NOTICE";
        ExecStop = "-/run/wrappers/bin/fusermount3 -u %h/Mounts/.GoogleDrive";
        Restart = "on-failure";
        RestartSec = "10s";
      };

      Install.WantedBy = [ "default.target" ];
    };
  };
}
