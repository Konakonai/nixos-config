set -euo pipefail
set -m

repo_dir="${1:?usage: update-pins.sh <nixos-config-path>}"
cd "$repo_dir"

tmpdir="$(mktemp -d)"
flatpak_pid=""
probe_pids=()

kill_pgrp() {
  local pid="$1"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    kill -- "-$pid" 2>/dev/null || kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
}

cleanup() {
  local pid
  for pid in "${probe_pids[@]}"; do
    kill_pgrp "$pid"
  done
  if [ -n "$flatpak_pid" ]; then
    kill_pgrp "$flatpak_pid"
  fi
  rm -rf "$tmpdir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

flatpak_timeout="${FLATPAK_TIMEOUT:-300}"
if [ "${SKIP_FLATPAK:-0}" != "1" ] && command -v flatpak >/dev/null 2>&1; then
  timeout --kill-after=5 "$flatpak_timeout" \
    flatpak update --user --noninteractive </dev/null >"$tmpdir/flatpak.log" 2>&1 &
  flatpak_pid="$!"
fi

probe_github_release() {
  local pkg="$1" repo="$2" eff tag
  if eff="$(curl -fsSLI --connect-timeout 10 --max-time 20 -o /dev/null -w '%{url_effective}' "https://github.com/$repo/releases/latest" 2>/dev/null)"; then
    case "$eff" in
      */releases/tag/*)
        tag="${eff##*/releases/tag/}"
        tag="${tag%%[?#]*}"
        tag="${tag#v}"
        if [ -n "$tag" ]; then
          printf '%s\n' "$tag" >"$tmpdir/ver-$pkg"
        fi
        ;;
    esac
  fi
}

probe_json() {
  local pkg="$1" url="$2" filter="$3" out
  if out="$(curl -fsSL --connect-timeout 10 --max-time 20 "$url" | jq -er "$filter" 2>/dev/null)"; then
    printf '%s\n' "$out" >"$tmpdir/ver-$pkg"
  fi
}

probe_github_release alma yetone/alma-releases </dev/null &
probe_pids+=("$!")
probe_github_release wiiu-downloader Xpl0itU/WiiUDownloader </dev/null &
probe_pids+=("$!")
probe_github_release genryumin ButTaiwan/genryu-font </dev/null &
probe_pids+=("$!")
probe_github_release gemini-api google-gemini/gemini-api-cli </dev/null &
probe_pids+=("$!")
probe_github_release jetbrains-maple-mono SpaceTimee/Fusion-JetBrainsMapleMono </dev/null &
probe_pids+=("$!")
probe_json google-colab-cli \
  "https://pypi.org/pypi/google-colab-cli/json" \
  '.info.version' </dev/null &
probe_pids+=("$!")
probe_json opencli \
  "https://registry.npmjs.org/@jackwener/opencli/latest" \
  '.version' </dev/null &
probe_pids+=("$!")
(
  curl -fsSL --connect-timeout 10 --max-time 30 \
    https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/releases |
    jq -e 'max_by(.version | split(".") | map(tonumber))' >"$tmpdir/antigravity.json"
) </dev/null &
probe_pids+=("$!")

nix flake update

for pid in "${probe_pids[@]}"; do
  wait "$pid" || true
done
probe_pids=()

current_versions="$(
  nix eval --json --apply 'p: {
    "alma" = p.alma.version;
    "wiiu-downloader" = p.wiiu-downloader.version;
    "genryumin" = p.genryumin.version;
    "gemini-api" = p.gemini-api.version;
    "google-colab-cli" = p.google-colab-cli.version;
    "opencli" = p.opencli.version;
    "antigravity" = p.antigravity.version;
    "jetbrains-maple-mono" = p.jetbrains-maple-mono.version;
  }' '.#packages.x86_64-linux'
)"

maybe_nix_update() {
  local pkg="$1" cur upstream
  cur="$(jq -er --arg k "$pkg" '.[$k]' <<<"$current_versions")"
  upstream="$(cat "$tmpdir/ver-$pkg" 2>/dev/null || true)"
  if [ -n "$upstream" ] && [ "$upstream" = "$cur" ]; then
    echo "$pkg: $cur is current"
    return
  fi
  if [ -n "$upstream" ]; then
    echo "$pkg: $cur -> $upstream"
    nix-update --flake "$pkg" --version "$upstream"
  else
    nix-update --flake "$pkg"
  fi
}

for pkg in alma wiiu-downloader genryumin gemini-api google-colab-cli opencli; do
  maybe_nix_update "$pkg"
done

update_antigravity() {
  local ver="$1" build_id="$2" cur file backup url archive store_path sri expected_path
  if [[ ! "$ver" =~ ^[0-9A-Za-z._-]+$ ]] || [[ ! "$build_id" =~ ^[0-9A-Za-z._-]+$ ]]; then
    echo "antigravity: unexpected updater response" >&2
    return 1
  fi
  cur="$(jq -er '.antigravity' <<<"$current_versions")"
  if [ "$ver" = "$cur" ]; then
    echo "antigravity: $ver is current"
    return
  fi
  echo "antigravity: $cur -> $ver (build $build_id)"
  file="pkgs/antigravity.nix"
  backup="$tmpdir/antigravity.nix.bak"
  cp "$file" "$backup"

  if [ "${SKIP_ARIA2:-0}" != "1" ] && command -v aria2c >/dev/null 2>&1; then
    url="https://storage.googleapis.com/antigravity-public/antigravity-hub/${ver}-${build_id}/linux-x64/Antigravity.tar.gz"
    archive="$tmpdir/Antigravity.tar.gz"
    if timeout --kill-after=10 "${ARIA2_TIMEOUT:-600}" aria2c \
      --file-allocation=none \
      --allow-overwrite=true \
      --auto-file-renaming=false \
      --max-connection-per-server=8 \
      --split=8 \
      --min-split-size=1M \
      --connect-timeout=15 \
      --timeout=30 \
      --max-tries=3 \
      --retry-wait=2 \
      --console-log-level=warn \
      --summary-interval=10 \
      --dir "$tmpdir" \
      --out "Antigravity.tar.gz" \
      "$url" && [ -f "$archive" ]; then
      if store_path="$(nix store add --mode flat --hash-algo sha256 --name Antigravity.tar.gz "$archive")" \
        && sri="$(nix hash file --type sha256 --sri "$archive")"; then
        rm -f "$archive"
        sed -i -E \
          -e "s|^(  version = \")[^\"]*\"|\1$ver\"|" \
          -e "s|^(  buildId = \")[^\"]*\"|\1$build_id\"|" \
          -e "s|^(    hash = \")[^\"]*\"|\1$sri\"|" \
          "$file"
        if expected_path="$(nix eval --raw '.#packages.x86_64-linux.antigravity.src.outPath')" \
          && [ "$expected_path" = "$store_path" ]; then
          return 0
        fi
        cp "$backup" "$file"
      fi
      rm -f "$archive"
    fi
  fi

  sed -i -E "s|^(  buildId = \")[^\"]*\"|\1$build_id\"|" "$file"
  if ! nix-update --flake antigravity --version "$ver"; then
    cp "$backup" "$file"
    return 1
  fi
}

if [ -s "$tmpdir/antigravity.json" ]; then
  antigravity_ver="$(jq -er '.version // empty' "$tmpdir/antigravity.json" 2>/dev/null || true)"
  antigravity_id="$(jq -er '.execution_id // empty' "$tmpdir/antigravity.json" 2>/dev/null || true)"
  update_antigravity "$antigravity_ver" "$antigravity_id"
else
  echo "antigravity: updater endpoint failed" >&2
  exit 1
fi

if [ -n "$flatpak_pid" ]; then
  flatpak_rc=0
  wait "$flatpak_pid" || flatpak_rc=$?
  flatpak_pid=""
  if [ -s "$tmpdir/flatpak.log" ]; then
    cat "$tmpdir/flatpak.log"
  fi
  if [ "$flatpak_rc" -eq 124 ] || [ "$flatpak_rc" -eq 137 ]; then
    echo "flatpak update timed out after ${flatpak_timeout}s" >&2
    exit "$flatpak_rc"
  elif [ "$flatpak_rc" -ne 0 ]; then
    exit "$flatpak_rc"
  fi
fi

echo
jmm_cur="$(jq -er '."jetbrains-maple-mono"' <<<"$current_versions")"
jmm_up="$(cat "$tmpdir/ver-jetbrains-maple-mono" 2>/dev/null || true)"
if [ -n "$jmm_up" ] && [ "$jmm_up" = "$jmm_cur" ]; then
  echo "jetbrains-maple-mono: $jmm_cur is current"
elif [ -n "$jmm_up" ]; then
  echo "Bump by hand: jetbrains-maple-mono ($jmm_cur -> $jmm_up)"
else
  echo "Bump by hand: jetbrains-maple-mono"
fi
git status --short
