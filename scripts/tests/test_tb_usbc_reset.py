import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/reset-usbc.sh"


class TbUsbcResetTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.ss = self.root / "sys/devices/pci0000:00/0000:00:0d.0/usb2/2-0:1.0/usb2-port1"
        self.ss2 = self.root / "sys/devices/pci0000:00/0000:00:0d.0/usb2/2-0:1.0/usb2-port2"
        self.hs = self.root / "sys/devices/pci0000:00/0000:00:0d.0/usb1/1-0:1.0/usb1-port1"
        self.pch_hs = self.root / "sys/devices/pci0000:00/0000:00:14.0/usb3/3-0:1.0/usb3-port1"
        self.typec = self.root / "sys/class/typec/port0"
        self.ucsi = self.root / "sys/bus/platform/drivers/ucsi_acpi"
        self.pci = self.root / "sys/bus/pci/devices/0000:00:0d.0/power"
        for path in (self.ss, self.ss2, self.hs, self.pch_hs, self.typec, self.ucsi, self.pci):
            path.mkdir(parents=True)
        (self.root / "run").mkdir()
        for port in (self.ss, self.ss2, self.hs, self.pch_hs):
            self._write(port / "state", "not attached\n")
            self._write(port / "disable", "0\n")
        self._write(self.typec / "data_role", "[device]\n")
        self._write(self.typec / "port0.0/active", "yes\n")
        self._write(self.typec / "port0.1/active", "yes\n")
        self._write(self.ucsi / "unbind", "")
        self._write(self.ucsi / "bind", "")
        self._write(self.pci / "control", "auto\n")

    def _write(self, path: Path, text: str) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def run_script(self, *args):
        env = os.environ | {"SYSROOT": str(self.root)}
        return subprocess.run(
            ["bash", str(SCRIPT), "tb", *args],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_skips_when_superspeed_already_configured(self):
        self._write(self.ss / "state", "configured\n")
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.ss / "disable").read_text(), "0\n")
        self.assertEqual((self.ucsi / "unbind").read_text(), "")
        self.assertIn("already has a device", result.stderr)
        self.assertEqual((self.pci / "control").read_text(), "on\n")

    def test_skips_when_pch_usb2_already_configured(self):
        self._write(self.pch_hs / "state", "configured\n")
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.ucsi / "unbind").read_text(), "")
        self.assertIn("already has a device", result.stderr)

    def test_bounces_idle_ports_and_reloads_ucsi(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.ss / "disable").read_text(), "0\n")
        self.assertEqual((self.hs / "disable").read_text(), "0\n")
        self.assertEqual((self.ucsi / "unbind").read_text(), "USBC000:00\n")
        self.assertEqual((self.ucsi / "bind").read_text(), "USBC000:00\n")
        self.assertEqual((self.typec / "port0.0/active").read_text(), "0\n")
        self.assertIn("reload UCSI", result.stderr)

    def test_skips_a_second_ucsi_reload_within_the_cooldown(self):
        self.assertEqual(self.run_script().returncode, 0)
        self._write(self.ucsi / "unbind", "")
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.ucsi / "unbind").read_text(), "")
        self.assertIn("skip reload", result.stderr)
        self.assertIn("done", result.stderr)

    def test_reloads_ucsi_again_after_the_cooldown(self):
        self._write(self.root / "run/usbc-reset.ucsi-reload", "-1000\n")
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.ucsi / "unbind").read_text(), "USBC000:00\n")

    def test_wakes_pci_even_when_idle_without_partner(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.pci / "control").read_text(), "on\n")
        self.assertNotIn("device appeared while waiting", result.stderr)

    def test_watch_once_bounces_when_idle(self):
        env = os.environ | {"SYSROOT": str(self.root), "WATCH_ONCE": "1", "WATCH_INTERVAL": "0"}
        result = subprocess.run(
            ["bash", str(SCRIPT), "tb", "watch"],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.pch_hs / "disable").read_text(), "0\n")
        self.assertEqual((self.ucsi / "unbind").read_text(), "")

    def test_watch_backs_off_while_unattached_and_resets_on_state_change(self):
        fake_bin = self.root / "bin"
        fake_bin.mkdir()
        sleep_log = self.root / "sleep.log"
        sleep_stub = fake_bin / "sleep"
        sleep_stub.write_text(
            f"#!{shutil.which('bash')}\n"
            f'echo "$1" >> "{sleep_log}"\n'
            f'count=$(wc -l < "{sleep_log}")\n'
            f'if [ "$count" -eq 6 ]; then\n'
            f'  printf "configured\\n" > "{self.ss / "state"}"\n'
            f"fi\n"
        )
        sleep_stub.chmod(sleep_stub.stat().st_mode | stat.S_IXUSR)

        env = os.environ | {
            "PATH": f"{fake_bin}:{os.environ['PATH']}",
            "SYSROOT": str(self.root),
            "WATCH_INTERVAL": "4",
            "WATCH_MAX_INTERVAL": "60",
            "WATCH_MAX_CYCLES": "8",
        }
        result = subprocess.run(
            ["bash", str(SCRIPT), "tb", "watch"],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        sleeps = sleep_log.read_text().splitlines()
        self.assertEqual(sleeps, ["4", "8", "16", "32", "60", "60", "4"])

    def test_builtin_state_reader_handles_missing_and_no_trailing_newline(self):
        (self.hs / "state").unlink()
        self._write(self.ss / "state", "configured")
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("usb1-port1=missing", result.stderr)
        self.assertIn("usb2-port1=configured", result.stderr)
        self.assertIn("already has a device", result.stderr)

    def test_rearm_bounces_pch_hs_without_ucsi(self):
        result = self.run_script("rearm")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.pch_hs / "disable").read_text(), "0\n")
        self.assertEqual((self.ucsi / "unbind").read_text(), "")
        self.assertIn("rearm", result.stderr)

    def test_prepare_does_not_reload_ucsi(self):
        result = self.run_script("prepare")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.pci / "control").read_text(), "on\n")
        self.assertEqual((self.typec / "port0.0/active").read_text(), "0\n")
        self.assertEqual((self.ucsi / "unbind").read_text(), "")
        self.assertEqual((self.ss / "disable").read_text(), "0\n")
        self.assertIn("prepare", result.stderr)
