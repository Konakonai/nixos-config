import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/uplink-failover.sh"

FAKE_IP = """#!BASH
metric=$(cat "$STATE/metric")
[ -n "$metric" ] && echo "default via 192.168.31.1 dev wlp0s20f3 proto dhcp src 192.168.31.5 metric $metric"
exit 0
"""

FAKE_CURL = """#!BASH
echo "$*" >> "$STATE/curl.log"
result=$(head -n 1 "$STATE/probes")
sed -i 1d "$STATE/probes"
[ "$result" = ok ]
"""

FAKE_NMCLI = """#!BASH
case "$*" in
  "-g UUID,DEVICE connection show --active")
    echo "gsm-uuid:cdc-wdm0"
    echo "wifi-uuid:wlp0s20f3"
    ;;
  "-g ipv4.route-metric,ipv6.route-metric connection show uuid wifi-uuid")
    cat "$STATE/profile"
    ;;
  "device modify wlp0s20f3 "*)
    echo "$*" >> "$STATE/modify.log"
    m=$5
    [ "$m" = -1 ] && m=600
    echo "$m" > "$STATE/metric"
    ;;
  *)
    echo "unexpected nmcli $*" >&2
    exit 2
    ;;
esac
"""


class UplinkFailoverTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.state = Path(self.temp.name) / "state"
        self.bin = Path(self.temp.name) / "bin"
        self.state.mkdir()
        self.bin.mkdir()
        for name, text in {"ip": FAKE_IP, "curl": FAKE_CURL, "nmcli": FAKE_NMCLI}.items():
            path = self.bin / name
            path.write_text(text.replace("#!BASH", f"#!{shutil.which('bash')}", 1))
            path.chmod(path.stat().st_mode | stat.S_IXUSR)
        self.set_metric("600")
        (self.state / "profile").write_text("-1\n-1\n")

    def set_metric(self, metric):
        (self.state / "metric").write_text(f"{metric}\n" if metric else "")

    def run_ticks(self, probes, ticks=None, urls="https://223.5.5.5/", extra_env=None):
        (self.state / "probes").write_text("".join(f"{p}\n" for p in probes))
        env = os.environ | {
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "STATE": str(self.state),
            "UPLINK_IFACE": "wlp0s20f3",
            "UPLINK_INTERVAL": "0",
            "UPLINK_MAX_TICKS": str(ticks if ticks is not None else len(probes)),
            "UPLINK_PROBES": urls,
        }
        if extra_env:
            env.update(extra_env)
        proc = subprocess.run(
            ["bash", str(SCRIPT)],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        return proc

    def modifies(self):
        log = self.state / "modify.log"
        return log.read_text().splitlines() if log.exists() else []

    def curl_calls(self):
        log = self.state / "curl.log"
        return log.read_text().splitlines() if log.exists() else []

    def test_leaves_a_working_wifi_alone(self):
        self.run_ticks(["ok"] * 5)
        self.assertEqual(self.modifies(), [])

    def test_penalizes_only_after_three_failures_in_a_row(self):
        self.run_ticks(["fail", "fail", "ok", "fail", "fail"])
        self.assertEqual(self.modifies(), [])
        self.run_ticks(["fail", "fail", "fail"])
        self.assertEqual(
            self.modifies(),
            ["device modify wlp0s20f3 ipv4.route-metric 20600 ipv6.route-metric 20600"],
        )

    def test_restores_the_profile_metric_after_three_successes(self):
        self.set_metric("20600")
        (self.state / "profile").write_text("450\n-1\n")
        self.run_ticks(["ok", "fail", "ok", "ok", "ok"])
        self.assertEqual(
            self.modifies(),
            ["device modify wlp0s20f3 ipv4.route-metric 450 ipv6.route-metric -1"],
        )
        self.assertEqual((self.state / "metric").read_text().strip(), "450")

    def test_full_outage_then_recovery_round_trip(self):
        self.run_ticks(["fail"] * 4 + ["ok"] * 3)
        self.assertEqual(
            self.modifies(),
            [
                "device modify wlp0s20f3 ipv4.route-metric 20600 ipv6.route-metric 20600",
                "device modify wlp0s20f3 ipv4.route-metric -1 ipv6.route-metric -1",
            ],
        )
        self.assertEqual((self.state / "metric").read_text().strip(), "600")

    def test_any_probe_url_answering_counts_as_online(self):
        self.run_ticks(
            ["fail", "ok"] * 3, ticks=3, urls="https://223.5.5.5/ https://1.12.12.12/"
        )
        self.assertEqual(self.modifies(), [])
        self.assertEqual(len(self.curl_calls()), 6)

    def test_probes_bind_to_the_wifi_interface_and_use_head(self):
        self.run_ticks(["ok"])
        call = self.curl_calls()[0]
        self.assertIn("--interface wlp0s20f3", call)
        self.assertIn("--head", call)

    def test_does_nothing_without_a_wifi_default_route(self):
        self.set_metric("")
        self.run_ticks([], ticks=4)
        self.assertEqual(self.curl_calls(), [])
        self.assertEqual(self.modifies(), [])

    def test_ignores_default_route_without_metric_field(self):
        fake_ip = self.bin / "ip"
        fake_ip.write_text(
            f"#!{shutil.which('bash')}\n"
            'echo "default via 192.168.31.1 dev wlp0s20f3 proto static"\n'
            "exit 0\n"
        )
        fake_ip.chmod(fake_ip.stat().st_mode | stat.S_IXUSR)
        self.run_ticks(["fail"] * 4, ticks=4)
        self.assertEqual(self.curl_calls(), [])
        self.assertEqual(self.modifies(), [])

    def test_adaptive_interval_uses_healthy_and_drops_on_failure_or_penalty(self):
        sleep_log = self.state / "sleep.log"
        fake_sleep = self.bin / "sleep"
        fake_sleep.write_text(
            f"#!{shutil.which('bash')}\n"
            f'echo "$1" >> "{sleep_log}"\n'
        )
        fake_sleep.chmod(fake_sleep.stat().st_mode | stat.S_IXUSR)

        self.run_ticks(
            ["ok", "fail", "fail", "fail", "ok", "ok", "ok", "ok"],
            extra_env={"UPLINK_INTERVAL": "10", "UPLINK_HEALTHY_INTERVAL": "30"},
        )
        self.assertEqual(
            sleep_log.read_text().splitlines(),
            ["30", "10", "10", "10", "10", "10", "30"],
        )


if __name__ == "__main__":
    unittest.main()
