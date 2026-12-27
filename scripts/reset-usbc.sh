set -euo pipefail

sysroot=${SYSROOT:-}
if [ -n "$sysroot" ]; then
  settle=0
  bounce_wait=0
  ucsi_wait=0
else
  settle=8
  bounce_wait=0.3
  ucsi_wait=1
fi

pch_xhci=${sysroot}/sys/devices/pci0000:00/0000:00:14.0
tb_xhci=${sysroot}/sys/devices/pci0000:00/0000:00:0d.0
name=${1:-}
mode=${2:-reset}

case "$name:$mode" in
  pch:reset)
    ports=(
      "$pch_xhci/usb3/3-0:1.0/usb3-port2"
      "$pch_xhci/usb4/4-0:1.0/usb4-port1"
    )
    typec_port=port1
    ;;
  tb:reset | tb:rearm | tb:watch | tb:prepare)
    ports=(
      "$pch_xhci/usb3/3-0:1.0/usb3-port1"
      "$tb_xhci/usb1/1-0:1.0/usb1-port1"
      "$tb_xhci/usb2/2-0:1.0/usb2-port1"
      "$tb_xhci/usb2/2-0:1.0/usb2-port2"
    )
    typec_port=port0
    ;;
  *)
    echo "usage: reset-usbc.sh pch | tb [reset|rearm|watch|prepare]" >&2
    exit 2
    ;;
esac
typec=${sysroot}/sys/class/typec/$typec_port
ucsi_drv=${sysroot}/sys/bus/platform/drivers/ucsi_acpi
ucsi_dev=USBC000:00
lock=${sysroot}/run/usbc-reset.lock
ucsi_stamp=${sysroot}/run/usbc-reset.ucsi-reload
ucsi_cooldown=30

log() {
  echo "$name-usbc-reset: $*" >&2
}

port_state() {
  local state=""
  if [ -r "$1/state" ]; then
    IFS= read -r state < "$1/state" || true
    printf '%s' "$state"
  else
    printf 'missing'
  fi
}

CURRENT_STATES=""
read_states() {
  local port state
  CURRENT_STATES=""
  for port in "${ports[@]}"; do
    state="missing"
    if [ -r "$port/state" ]; then
      state=""
      IFS= read -r state < "$port/state" || true
    fi
    CURRENT_STATES+="${port##*/}=$state "
  done
}

states() {
  read_states
  printf '%s' "$CURRENT_STATES"
}

attached() {
  local port state
  for port in "${ports[@]}"; do
    [ -r "$port/state" ] || continue
    state=""
    IFS= read -r state < "$port/state" || true
    case "$state" in
      *configured* | *suspended*)
        return 0
        ;;
    esac
  done
  return 1
}

data_role() {
  local role=""
  if [ -r "$typec/data_role" ]; then
    IFS= read -r role < "$typec/data_role" || true
  fi
  printf '%s' "${role:-unknown}"
}

bounce_ports() {
  for port in "${ports[@]}"; do
    if [ ! -e "$port/disable" ]; then
      log "skip bounce, $port/disable missing"
      continue
    fi
    printf '1\n' > "$port/disable"
    if [ "$bounce_wait" != "0" ]; then
      sleep "$bounce_wait"
    fi
    printf '0\n' > "$port/disable"
  done
}

wake_tb_pci() {
  for d in 0000:00:0d.0 0000:00:0d.2 0000:00:07.0; do
    ctrl=${sysroot}/sys/bus/pci/devices/$d/power/control
    [ -e "$ctrl" ] || continue
    printf 'on\n' > "$ctrl" 2>/dev/null || true
  done
}

clear_alt_modes() {
  for alt in "$typec/$typec_port.0" "$typec/$typec_port.1"; do
    [ -e "$alt/active" ] || continue
    printf '0\n' > "$alt/active" 2>/dev/null || true
    [ -e "$alt/mode1/active" ] || continue
    printf '0\n' > "$alt/mode1/active" 2>/dev/null || true
  done
  { printf 'host\n' > "$typec/data_role"; } 2>/dev/null || true
}

reload_ucsi() {
  if [ ! -e "$ucsi_drv/unbind" ] || [ ! -e "$ucsi_drv/bind" ]; then
    log "UCSI sysfs missing, skip reload"
    return 0
  fi
  local now last
  read -r now _ < /proc/uptime
  now=${now%.*}
  last="-$ucsi_cooldown"
  if [ -r "$ucsi_stamp" ]; then
    IFS= read -r last < "$ucsi_stamp" || true
    [ -n "$last" ] || last="-$ucsi_cooldown"
  fi
  if [ $((now - last)) -lt "$ucsi_cooldown" ]; then
    log "UCSI was reloaded $((now - last)) s ago, skip reload"
    return 0
  fi
  printf '%s\n' "$now" > "$ucsi_stamp"
  printf '%s\n' "$ucsi_dev" > "$ucsi_drv/unbind" 2>/dev/null || true
  if [ "$ucsi_wait" != "0" ]; then
    sleep "$ucsi_wait"
  fi
  printf '%s\n' "$ucsi_dev" > "$ucsi_drv/bind" 2>/dev/null || true
}

mkdir -p "${lock%/*}"
exec 9>"$lock"

if [ "$mode" = watch ]; then
  base_interval=${WATCH_INTERVAL:-4}
  max_interval=${WATCH_MAX_INTERVAL:-60}
  max_cycles=${WATCH_MAX_CYCLES:-0}
  if [ -n "${WATCH_ONCE:-}" ]; then
    max_cycles=1
  fi
  interval=$base_interval
  prev_states=""
  cycle=0
  while true; do
    flock 9
    read_states
    before_states=$CURRENT_STATES
    is_attached=0
    if attached; then
      is_attached=1
    else
      bounce_ports
      if [ "$ucsi_wait" != "0" ]; then
        sleep "$ucsi_wait"
      fi
      read_states
      if attached; then
        is_attached=1
        log "watch recovered $CURRENT_STATES"
      fi
    fi
    after_states=$CURRENT_STATES
    flock -u 9
    cycle=$((cycle + 1))
    if [ "$max_cycles" -gt 0 ] && [ "$cycle" -ge "$max_cycles" ]; then
      exit 0
    fi
    if [ "$is_attached" -eq 1 ] || [ "$before_states" != "$prev_states" ] || [ "$after_states" != "$before_states" ]; then
      interval=$base_interval
    elif [ "$interval" -lt "$max_interval" ]; then
      interval=$((interval * 2))
      if [ "$interval" -gt "$max_interval" ]; then
        interval=$max_interval
      fi
    fi
    prev_states=$after_states
    sleep "$interval"
  done
fi

flock 9

if [ "$name" = tb ]; then
  wake_tb_pci
  clear_alt_modes
fi

if [ "$mode" = prepare ]; then
  log "prepare PCI awake, alt-modes cleared, role=$(data_role)"
  exit 0
fi

if attached; then
  log "$(states)already has a device, skip"
  exit 0
fi

if [ -d "$typec/$typec_port-partner" ]; then
  for ((i = 0; i < settle; i++)); do
    sleep 1
    if attached; then
      log "device appeared while waiting, skip"
      exit 0
    fi
  done
fi

if [ "$mode" = rearm ]; then
  log "rearm bounce $(states)"
  bounce_ports
  log "rearm done $(states)"
  exit 0
fi

log "idle $(states)bounce $name Type-C"
if [ "$name" = pch ]; then
  clear_alt_modes
fi
bounce_ports
if [ "$ucsi_wait" != "0" ]; then
  sleep "$ucsi_wait"
fi

if attached; then
  log "attached after bounce $(states)"
  exit 0
fi

log "still idle, reload UCSI and bounce again"
reload_ucsi
if [ "$ucsi_wait" != "0" ]; then
  sleep "$ucsi_wait"
fi
if [ "$name" = tb ]; then
  clear_alt_modes
fi
bounce_ports
if [ "$ucsi_wait" != "0" ]; then
  sleep "$ucsi_wait"
fi
log "done $(states)role=$(data_role)"
