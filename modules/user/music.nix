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

      beet-deezer = pkgs.writeShellApplication {
        name = "beet-deezer";
        runtimeInputs = with pkgs; [
          hmConfig.programs.beets.package
          curl
          flac
          jq
        ];
        text = ''
          if [ "$#" -eq 0 ]; then
            echo "usage: beet-deezer <album-dir>..." >&2
            exit 1
          fi

          for dir in "$@"; do
            upcs=$(
              find "$dir" -maxdepth 1 -name '*.flac' -exec metaflac --show-tag=BARCODE {} + 2>/dev/null |
                cut -d= -f2- | sort -u
            )
            if [ "$(printf '%s' "$upcs" | grep -c .)" -gt 1 ]; then
              echo "$dir: files from several releases (UPCs: $(paste -sd " " <<<"$upcs")); split them into one folder per album" >&2
              continue
            fi
            upc=$upcs
            id=""
            if [ -n "$upc" ]; then
              id=$(curl -fsS --retry 3 "https://api.deezer.com/album/upc:$upc" | jq -r '.id // empty')
            fi

            if [ -n "$id" ]; then
              echo "$dir -> https://www.deezer.com/album/$id"
              beet import --noincremental --search-id "$id" "$dir"
            else
              echo "$dir: no Deezer album for UPC '$upc', falling back to search" >&2
              beet import --noincremental "$dir"
            fi
          done
        '';
      };

      music-sync = pkgs.writeShellApplication {
        name = "music-sync";
        runtimeInputs = with pkgs; [
          openssh
          rsync
        ];
        text = ''
          src="${hmConfig.programs.beets.settings.directory}/"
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
            --library-db ${hmConfig.programs.beets.settings.library} \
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
        beet-deezer
        music-sync
        music-discover
        pkgs.flac
      ];

      programs.beets = {
        enable = true;
        package =
          with pkgs.python3Packages;
          toPythonApplication (
            beets.override {
              pluginOverrides.zhlyrics = {
                enable = true;
                propagatedBuildInputs = [ opencc ];
              };
            }
          );

        settings = {
          directory = "${hmConfig.home.homeDirectory}/Music";
          library = "${hmConfig.xdg.dataHome}/beets/library.db";

          pluginpath = [ "${inputs.lilya-tools}/beets-zhlyrics" ];
          plugins = [
            "musicbrainz"
            "deezer"
            "fetchart"
            "embedart"
            "lyrics"
            "zhlyrics"
            "replaygain"
            "ftintitle"
            "inline"
            "badfiles"
            "duplicates"
            "missing"
            "unimported"
            "mbsync"
            "edit"
            "info"
            "fromfilename"
          ];

          import = {
            move = true;
            write = true;
            incremental = true;
            incremental_skip_later = true;
            duplicate_action = "ask";
            languages = [
              "zh"
              "en"
            ];
            log = "${hmConfig.xdg.dataHome}/beets/import.log";
          };

          match = {
            preferred = {
              media = [ "Digital Media" ];
              countries = [
                "CN"
                "TW"
                "HK"
                "XW"
              ];
              original_year = true;
            };
          };

          asciify_paths = false;

          item_fields.disc_prefix = "f'{disc}-' if disctotal > 1 else ''";

          paths = {
            default = "$albumartist/$album%aunique{}/$disc_prefix$track $title";
            comp = "Various Artists/$album%aunique{}/$disc_prefix$track $title";
            singleton = "$artist/Singles/$title";
          };

          musicbrainz.external_ids.deezer = true;
          deezer.data_source_mismatch_penalty = 0.0;

          fetchart = {
            sources = [
              "filesystem"
              "cover_art_url"
              "coverart"
              "itunes"
            ];
            minwidth = 500;
            enforce_ratio = true;
            high_resolution = true;
          };

          embedart.maxwidth = 1000;

          lyrics = {
            synced = true;
            sources = [
              "netease"
              "lrclib"
            ];
          };

          replaygain = {
            backend = "ffmpeg";
            auto = true;
          };

          badfiles.check_on_import = true;
        };
      };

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
