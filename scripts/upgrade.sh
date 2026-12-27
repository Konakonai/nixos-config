set -euo pipefail

repo_dir="${1:?usage: upgrade.sh <nixos-config-path> [--fresh]}"
shift

workflow=update.yml
branch=auto-update
fresh=0
gh_timeout="${GH_TIMEOUT:-30}"
gh_watch_timeout="${GH_WATCH_TIMEOUT:-7200}"
poll_interval="${UPGRADE_POLL_INTERVAL:-5}"
poll_attempts="${UPGRADE_POLL_ATTEMPTS:-24}"
pr_attempts="${UPGRADE_PR_ATTEMPTS:-6}"
nixos_version_file="${NIXOS_VERSION_FILE:-/run/current-system/nixos-version}"

usage() {
  cat <<'EOF'
usage: upgrade [--fresh]

Merge the auto-update PR that CI built and cached, pull main, then build:
bootbuild if nixpkgs changed (reboot afterwards), rebuild otherwise.
If there is no usable PR, CI is run first (about an hour).

  --fresh  always run the CI update workflow first
EOF
}

for arg in "$@"; do
  case "$arg" in
    --fresh) fresh=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
done

die() {
  echo "upgrade: $*" >&2
  exit 1
}

say() {
  echo "upgrade: $*"
}

cd "$repo_dir"

[ "$(git symbolic-ref --short HEAD)" = main ] || die "not on main"
if ! git diff --quiet || ! git diff --cached --quiet; then
  die "uncommitted changes; commit or stash them first"
fi

git fetch --quiet origin
git merge --ff-only --quiet origin/main || die "main has diverged from origin/main"
[ -z "$(git rev-list origin/main..main)" ] || die "main has unpushed commits; run git push first"

run_ci() {
  local since prev_id id
  since="$(date -u -d '60 seconds ago' +%Y-%m-%dT%H:%M:%SZ)"
  prev_id="$(timeout "$gh_timeout" gh run list --workflow "$workflow" --event workflow_dispatch --limit 1 \
    --json databaseId --jq '.[0].databaseId // 0' || echo 0)"
  if [[ ! "$prev_id" =~ ^[0-9]+$ ]]; then
    prev_id=0
  fi
  timeout "$gh_timeout" gh workflow run "$workflow" -f update_pins=true
  id=""
  for _ in $(seq "$poll_attempts"); do
    sleep "$poll_interval"
    id="$(timeout "$gh_timeout" gh run list --workflow "$workflow" --event workflow_dispatch --limit 5 \
      --json databaseId,createdAt \
      --jq "map(select((.databaseId > $prev_id) and (.createdAt >= \"$since\"))) | .[0].databaseId // empty")"
    [ -n "$id" ] && break
  done
  [ -n "$id" ] || die "started the CI workflow but could not find its run"
  say "CI is updating and building (about an hour): $(timeout "$gh_timeout" gh run view "$id" --json url --jq .url)"
  timeout "$gh_watch_timeout" gh run watch "$id" --exit-status --interval 60 >/dev/null ||
    die "CI run failed; see: gh run view $id --log-failed"
}

pr=""
mergeable=""
find_pr() {
  local line
  pr=""
  mergeable=""
  for _ in $(seq "$pr_attempts"); do
    line="$(timeout "$gh_timeout" gh pr list --head "$branch" --state open --limit 1 \
      --json number,mergeable --jq '.[] | "\(.number) \(.mergeable)"')"
    [ -z "$line" ] && return
    read -r pr mergeable <<<"$line"
    [ "$mergeable" != UNKNOWN ] && return
    sleep "$poll_interval"
  done
}

[ "$fresh" = 1 ] && run_ci
find_pr

if [ "$fresh" = 0 ] && { [ -z "$pr" ] || [ "$mergeable" = CONFLICTING ]; }; then
  if [ -z "$pr" ]; then
    say "no pending update PR; asking CI for a new one"
  else
    say "update PR #$pr conflicts with main; asking CI to redo it"
  fi
  run_ci
  find_pr
fi

if [ -n "$pr" ]; then
  [ "$mergeable" = MERGEABLE ] || die "update PR #$pr is $mergeable; resolve it on GitHub"
  say "merging update PR #$pr"
  timeout "$gh_timeout" gh pr merge "$pr" --rebase --delete-branch >/dev/null
  git pull --ff-only --quiet origin main
fi

running="$(sed 's/.*\.//' "$nixos_version_file")"
locked="$(jq -r '.nodes[.nodes.root.inputs.nixpkgs].locked.rev' flake.lock)"

if [[ $locked == "$running"* ]]; then
  if [ -z "$pr" ]; then
    say "already up to date"
    exit 0
  fi
  rebuild
else
  bootbuild
  say "nixpkgs changed ($running -> ${locked:0:7}); reboot to use the new system"
fi
