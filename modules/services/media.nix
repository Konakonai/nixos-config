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

  systemd.services.jellyfin.serviceConfig = {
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

  home-manager.users.${hostProfile.user.userName} = {
    home.packages = [ refreshOpenList ];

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
        ExecStart = "${pkgs.rclone}/bin/rclone mount openlist: %h/Mounts/OpenList --config %h/.config/rclone/rclone.conf --cache-dir %h/.cache/rclone/openlist --vfs-cache-mode full --vfs-cache-max-size 8G --vfs-cache-max-age 24h --vfs-cache-poll-interval 1m --dir-cache-time 30s --poll-interval 0 --umask 022 --log-level NOTICE";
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
