{
  config,
  hostProfile,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  likedPlaylist = "2331288123";
  discoverPython = pkgs.python3.withPackages (p: [
    p.opencc
    p.ytmusicapi
  ]);
in
{
  age.secrets.netease-cookie = {
    file = ../../secrets/netease-cookie.age;
    owner = hostProfile.user.userName;
    group = hostProfile.user.group;
    mode = "0400";
  };

  home-manager.users.${hostProfile.user.userName} =
    hmArgs:
    let
      hmConfig = hmArgs.config;
      stateDir = "${hmConfig.xdg.stateHome}/music-discover";

      music-sync = pkgs.writeShellApplication {
        name = "music-sync";
        runtimeInputs = with pkgs; [
          openssh
          rsync
        ];
        text = ''
          src="${hmConfig.home.homeDirectory}/Music/"
          remote=shanghai
          dest=/srv/music/

          rsync_args=()
          if [ "''${1:-}" = "-n" ]; then
            rsync_args+=(--dry-run)
          fi

          if [ -z "$(find "$src" -type f -print -quit)" ]; then
            echo "music-sync: $src is empty, refusing to mirror it" >&2
            exit 1
          fi

          changes=$(
            rsync -a --delete --delete-delay --partial --chmod=D755,F644 \
              --out-format='%i %n' "''${rsync_args[@]}" "$src" "$remote:$dest" |
              grep -v '^\.d' || true
          )
          if [ -z "$changes" ]; then
            echo "music-sync: already up to date"
            exit 0
          fi
          printf '%s\n' "$changes"

          if [ "''${#rsync_args[@]}" -gt 0 ]; then
            exit 0
          fi
          echo "music-sync: rescanning library on $remote"
          ssh "$remote" runuser -u navidrome -- /opt/navidrome/navidrome scan --full \
            -c /etc/navidrome/navidrome.toml --nobanner 2>&1 | grep -i 'finished\|error' || true
        '';
      };

      music-discover = pkgs.writeShellApplication {
        name = "music-discover";
        runtimeInputs = with pkgs; [
          openssh
          rsync
        ];
        text = ''
          ${discoverPython}/bin/python3 ${inputs.lilya-tools}/music-discover/music-discover.py \
            --playlist ${likedPlaylist} \
            --library-db ${hmConfig.xdg.dataHome}/beets/library.db \
            --state ${stateDir} \
            --out ${stateDir}/site \
            --cookie-file ${config.age.secrets.netease-cookie.path}
          rsync -a --chmod=D755,F644 ${stateDir}/site/ shanghai:/var/www/discover/
          echo "music-discover: https://106.14.0.229:8443/discover/"
        '';
      };
    in
    {
      home.packages = [
        music-sync
        music-discover
        pkgs.flac
      ];

      systemd.user.services.music-discover = {
        Unit.Description = "Build the weekly music discovery page";
        Service = {
          Type = "oneshot";
          ExecStart = lib.getExe music-discover;
        };
      };

      systemd.user.timers.music-discover = {
        Unit.Description = "Weekly music discovery page";
        Timer = {
          OnCalendar = "Mon 09:00";
          Persistent = true;
          RandomizedDelaySec = "30m";
        };
        Install.WantedBy = [ "timers.target" ];
      };
    };
}
