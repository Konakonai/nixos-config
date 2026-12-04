set -euo pipefail

repo_dir="${1:?usage: update-pins.sh <nixos-config-path>}"
cd "$repo_dir"

tmpdir="$(mktemp -d)"
flatpak_pid=""
cleanup() {
  if [ -n "$flatpak_pid" ]; then
    wait "$flatpak_pid" 2>/dev/null || true
  fi
  rm -rf "$tmpdir"
}
trap cleanup EXIT

# Run Flatpak updates in parallel with flake updates to cut wall-clock time.
if [ "${SKIP_FLATPAK:-0}" != "1" ] && command -v flatpak >/dev/null 2>&1; then
  flatpak update --user --noninteractive >"$tmpdir/flatpak.log" 2>&1 &
  flatpak_pid="$!"
fi

nix flake update

# Evaluate all pinned package versions in one fast invocation (packages.x86_64-linux
# is decoupled from nixosConfigurations.nixos).
current_versions="$(
  nix eval --json --apply 'p: {
    "wiiu-downloader" = p.wiiu-downloader.version;
    "genryumin" = p.genryumin.version;
    "gemini-api" = p.gemini-api.version;
    "google-colab-cli" = p.google-colab-cli.version;
    "opencli" = p.opencli.version;
    "antigravity" = p.antigravity.version;
  }' '.#packages.x86_64-linux'
)"

probe_version() { # <pkg> <url> <jq-filter>
  local pkg="$1" url="$2" filter="$3"
  local out
  if out="$(curl -fsSL --connect-timeout 10 --max-time 20 "$url" | jq -er "$filter" 2>/dev/null)"; then
    printf '%s\n' "$out" >"$tmpdir/ver-$pkg"
  fi
}

# Probe upstream versions concurrently so unchanged packages skip nix-update.
probe_version wiiu-downloader \
  "https://api.github.com/repos/Xpl0itU/WiiUDownloader/releases/latest" \
  '.tag_name | ltrimstr("v")' &
probe_version genryumin \
  "https://api.github.com/repos/ButTaiwan/genryu-font/releases/latest" \
  '.tag_name | ltrimstr("v")' &
probe_version gemini-api \
  "https://api.github.com/repos/google-gemini/gemini-api-cli/releases/latest" \
  '.tag_name | ltrimstr("v")' &
probe_version google-colab-cli \
  "https://pypi.org/pypi/google-colab-cli/json" \
  '.info.version' &
probe_version opencli \
  "https://registry.npmjs.org/@jackwener/opencli/latest" \
  '.version' &
(
  curl -fsSL --connect-timeout 10 --max-time 30 \
    https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/releases |
    jq -e 'max_by(.version | split(".") | map(tonumber))' >"$tmpdir/antigravity.json"
) &
probe_pids="$(jobs -p | grep -vx "$flatpak_pid" || true)"
for pid in $probe_pids; do
  wait "$pid" || true
done

maybe_nix_update() { # <pkg>
  local pkg="$1" cur upstream
  cur="$(jq -er --arg k "$pkg" '.[$k]' <<<"$current_versions")"
  upstream="$(cat "$tmpdir/ver-$pkg" 2>/dev/null || true)"
  if [ -n "$upstream" ] && [ "$upstream" = "$cur" ]; then
    echo "$pkg: $cur is current"
    return
  fi
  nix-update --flake "$pkg"
}

for pkg in wiiu-downloader genryumin gemini-api google-colab-cli opencli; do
  maybe_nix_update "$pkg"
done

# Antigravity embeds a build ID in the URL, which nix-update cannot derive
# from the version: rewrite it first, then let nix-update set the version
# and refetch the hash.
bump_with_id() { # <attr> <id binding> <version> <id>
  if [ -z "$3" ] || [ -z "$4" ]; then
    echo "$1: unexpected updater response" >&2
    return 1
  fi
  local cur
  cur="$(jq -er --arg k "$1" '.[$k]' <<<"$current_versions")"
  if [ "$3" = "$cur" ]; then
    echo "$1: $3 is current"
    return
  fi
  sed -i -E "s|^(  $2 = \")[^\"]*\"|\1$4\"|" "pkgs/$1.nix"
  nix-update --flake "$1" --version "$3"
}

if [ -s "$tmpdir/antigravity.json" ]; then
  bump_with_id antigravity buildId \
    "$(jq -er .version "$tmpdir/antigravity.json")" \
    "$(jq -er .execution_id "$tmpdir/antigravity.json")"
else
  echo "antigravity: updater endpoint failed" >&2
  exit 1
fi

if [ -n "$flatpak_pid" ]; then
  flatpak_rc=0
  wait "$flatpak_pid" || flatpak_rc=$?
  flatpak_pid=""
  cat "$tmpdir/flatpak.log"
  if [ "$flatpak_rc" -ne 0 ]; then
    exit "$flatpak_rc"
  fi
fi

echo
echo "Bump by hand: jetbrains-maple-mono"
git status --short
