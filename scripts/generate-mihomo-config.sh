set -euo pipefail

before=${1:?}
proxies=${2:?}
after=${3:?}
dest=${4:?}
extra_providers=${5:-}

if [ ! -r "$proxies" ]; then
  echo "Missing decrypted Mihomo proxy secret: $proxies" >&2
  exit 1
fi

if [ -n "$extra_providers" ] && [ ! -r "$extra_providers" ]; then
  echo "Missing extra Mihomo proxy providers: $extra_providers" >&2
  exit 1
fi

dir=$(dirname "$dest")
install -d -m 700 "$dir"

tmp=$(mktemp "$dir/$(basename "$dest").tmp.XXXXXX")
cleanup() {
  rm -f "$tmp"
}
trap cleanup EXIT

if [ -n "$extra_providers" ]; then
  cat "$before" "$proxies" "$after" | awk -v extra="$extra_providers" '
    function emit_extra(    line) {
      while ((getline line < extra) > 0) {
        if (line ~ /^[[:space:]]*$/) {
          print ""
        } else {
          print "  " line
        }
      }
      close(extra)
    }
    {
      print
      if (!inserted && $0 ~ /^proxy-providers:[[:space:]]*$/) {
        emit_extra()
        inserted = 1
      }
    }
    END {
      if (!inserted) {
        print "proxy-providers:"
        emit_extra()
      }
    }
  ' > "$tmp"
else
  cat "$before" "$proxies" "$after" > "$tmp"
fi
chmod 600 "$tmp"
mv "$tmp" "$dest"
trap - EXIT
