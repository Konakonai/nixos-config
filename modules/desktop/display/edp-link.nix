{
  config,
  hostProfile,
  lib,
  pkgs,
  ...
}:

let
  inherit (hostProfile.display.internal) link;
  debugfs = "/sys/kernel/debug/dri/${link.drmDevice}/${link.connector}";

  applyLink = pkgs.writeShellScript "edp-link" ''
    set -u
    for _ in $(seq 30); do
      [ -w ${debugfs}/i915_dp_force_lane_count ] && break
      sleep 1
    done
    if [ ! -w ${debugfs}/i915_dp_force_lane_count ]; then
      echo "${debugfs} not available; leaving the eDP link alone"
      exit 0
    fi
    echo ${toString link.rate} > ${debugfs}/i915_dp_force_link_rate
    echo ${toString link.lanes} > ${debugfs}/i915_dp_force_lane_count
    echo 1 > ${debugfs}/i915_dp_force_link_retrain 2>/dev/null || true
    echo "eDP link limited to ${toString link.rate} kHz x ${toString link.lanes}"
  '';

  sddmOutputConfig = "${config.users.users.sddm.home}/.config/kwinoutputconfig.json";
  pinGreeterMode = ''
    if [ -f ${sddmOutputConfig} ]; then
      tmp=$(mktemp ${sddmOutputConfig}.XXXXXX)
      if ${lib.getExe pkgs.jq} --argjson mode ${lib.escapeShellArg (builtins.toJSON link.kwinMode)} \
        '(.[] | select(.name == "outputs") | .data[] | select(.connectorName == "${link.connector}") | .mode) = $mode' \
        ${sddmOutputConfig} > "$tmp"; then
        chown sddm:sddm "$tmp"
        chmod 644 "$tmp"
        mv -f "$tmp" ${sddmOutputConfig}
      else
        rm -f "$tmp"
      fi
    fi
  '';
in
{
  systemd.services.display-manager.preStart = pinGreeterMode;

  systemd.services.edp-link = {
    description = "Train the internal eDP link at the narrowest config the panel mode needs";
    wantedBy = [ "multi-user.target" ];
    before = [ "display-manager.service" ];
    after = [ "systemd-modules-load.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = applyLink;
    };
  };
}
