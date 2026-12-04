set -euo pipefail

sysroot=${SYSROOT:-}
shopt -s nullglob
for dir in "${sysroot}"/sys/class/power_supply/*; do
  [ -r "$dir/type" ] && [ -r "$dir/online" ] || continue
  read -r type < "$dir/type"
  [ "$type" = Battery ] && continue
  read -r online < "$dir/online"
  [ "$online" = 1 ] && exit 0
done
exit 1
