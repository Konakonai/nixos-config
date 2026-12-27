set -euo pipefail

iface=${UPLINK_IFACE:?UPLINK_IFACE is required}
interval=${UPLINK_INTERVAL:-10}
if [ -n "${UPLINK_HEALTHY_INTERVAL+x}" ]; then
  healthy_interval=$UPLINK_HEALTHY_INTERVAL
elif [ "$interval" = "0" ]; then
  healthy_interval=0
else
  healthy_interval=30
fi
fail_after=${UPLINK_FAIL_AFTER:-3}
recover_after=${UPLINK_RECOVER_AFTER:-3}
penalty=${UPLINK_PENALTY_METRIC:-20600}
max_ticks=${UPLINK_MAX_TICKS:-0}
read -r -a probes <<< "${UPLINK_PROBES:-https://223.5.5.5/ https://1.12.12.12/}"

log() {
  printf '%s\n' "$*"
}

default_metric() {
  local out line token next=0
  local -a tokens=()
  out=$(ip -4 route show default dev "$iface" 2>/dev/null || true)
  IFS= read -r line <<< "$out" || true
  read -r -a tokens <<< "$line" || true
  for token in "${tokens[@]}"; do
    if [ "$next" -eq 1 ]; then
      case "$token" in
        '' | *[!0-9]*) return 0 ;;
        *) printf '%s' "$token"; return 0 ;;
      esac
    fi
    if [ "$token" = metric ]; then
      next=1
    fi
  done
}

probe() {
  local url
  for url in "${probes[@]}"; do
    if curl --silent --head --output /dev/null --interface "$iface" \
      --connect-timeout 3 --max-time 5 "$url"; then
      return 0
    fi
  done
  return 1
}

active_uuid() {
  { nmcli -g UUID,DEVICE connection show --active || true; } |
    awk -F: -v dev="$iface" '$2 == dev { print $1; exit }'
}

penalize() {
  log "$iface: no Internet after $fail_after probes; moving its default route to metric $penalty"
  nmcli device modify "$iface" \
    ipv4.route-metric "$penalty" ipv6.route-metric "$penalty" >/dev/null ||
    log "$iface: nmcli device modify failed"
}

restore() {
  local uuid metrics m4 m6
  uuid=$(active_uuid)
  if [ -z "$uuid" ]; then
    log "$iface: no active connection to restore"
    return
  fi
  metrics=$(nmcli -g ipv4.route-metric,ipv6.route-metric connection show uuid "$uuid" || true)
  m4=$(sed -n 1p <<< "$metrics")
  m6=$(sed -n 2p <<< "$metrics")
  log "$iface: Internet is back after $recover_after probes; restoring its profile route metric (${m4:--1})"
  nmcli device modify "$iface" \
    ipv4.route-metric "${m4:--1}" ipv6.route-metric "${m6:--1}" >/dev/null ||
    log "$iface: nmcli device modify failed"
}

fails=0
oks=0
tick=0
while :; do
  metric=$(default_metric)
  sleep_for=$healthy_interval
  if [ -z "$metric" ]; then
    fails=0
    oks=0
  else
    penalized=0
    if [ "$metric" -ge "$penalty" ]; then
      penalized=1
    fi
    if probe; then
      oks=$((oks + 1))
      fails=0
    else
      fails=$((fails + 1))
      oks=0
    fi

    if [ "$penalized" -eq 0 ] && [ "$fails" -ge "$fail_after" ]; then
      penalize
      penalized=1
      fails=0
    elif [ "$penalized" -eq 1 ] && [ "$oks" -ge "$recover_after" ]; then
      restore
      penalized=0
      oks=0
    fi

    if [ "$penalized" -eq 1 ] || [ "$fails" -gt 0 ]; then
      sleep_for=$interval
    fi
  fi

  tick=$((tick + 1))
  if [ "$max_ticks" -gt 0 ] && [ "$tick" -ge "$max_ticks" ]; then
    break
  fi
  sleep "$sleep_for"
done
