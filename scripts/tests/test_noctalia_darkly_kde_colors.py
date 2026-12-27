import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/noctalia-darkly-kde-colors.sh"


class NoctaliaDarklyKdeColorsTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.config_home = self.root / "config"
        self.data_home = self.root / "data"
        self.bin_dir = self.root / "bin"
        self.log = self.root / "kwriteconfig6.log"
        for d in (
            self.config_home / "qt6ct/colors",
            self.data_home / "color-schemes",
            self.bin_dir,
        ):
            d.mkdir(parents=True)
        stub = self.bin_dir / "kwriteconfig6"
        stub.write_text(
            f"#!{shutil.which('bash')}\n"
            f'printf "%s\\n" "$*" >> "{self.log}"\n'
        )
        stub.chmod(stub.stat().st_mode | stat.S_IXUSR)
        self.env = os.environ | {
            "XDG_CONFIG_HOME": str(self.config_home),
            "XDG_DATA_HOME": str(self.data_home),
            "PATH": f"{self.bin_dir}:{os.environ['PATH']}",
        }

    def run_script(self):
        return subprocess.run(
            ["bash", str(SCRIPT)],
            env=self.env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_exits_cleanly_when_qt_scheme_missing(self):
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertFalse(self.log.exists())

    def test_exits_cleanly_when_noctalia_colors_missing(self):
        qt_scheme = self.config_home / "qt6ct/colors/darkly-noctalia.conf"
        colors = ["#ff000000"] * 14
        colors[12] = "#ff112233"
        colors[13] = "#ffaabbcc"
        qt_scheme.write_text("[ColorScheme]\nactive_colors=" + ", ".join(colors) + "\n")
        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertFalse(self.log.exists())

    def test_patches_kde_colors_from_argb_hex_roles(self):
        qt_scheme = self.config_home / "qt6ct/colors/darkly-noctalia.conf"
        colors = ["#ff000000"] * 14
        colors[12] = "#ff102030"
        colors[13] = "#ff405060"
        qt_scheme.write_text("[ColorScheme]\nactive_colors=" + ", ".join(colors) + "\n")
        kde_colors = self.data_home / "color-schemes/noctalia.colors"
        kde_colors.write_text("[Colors:Selection]\n")

        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stderr)
        lines = self.log.read_text().splitlines()
        self.assertEqual(len(lines), 8)
        self.assertIn(f"--file {kde_colors} --group Colors:Selection --key BackgroundNormal 16,32,48", lines)
        self.assertIn(f"--file {kde_colors} --group Colors:Selection --key ForegroundNormal 64,80,96", lines)

    def test_falls_back_on_invalid_hex_values(self):
        qt_scheme = self.config_home / "qt6ct/colors/darkly-noctalia.conf"
        colors = ["not-hex"] * 14
        qt_scheme.write_text("[ColorScheme]\nactive_colors=" + ", ".join(colors) + "\n")
        kde_colors = self.data_home / "color-schemes/noctalia.colors"
        kde_colors.write_text("[Colors:Selection]\n")

        proc = self.run_script()
        self.assertEqual(proc.returncode, 0, proc.stderr)
        lines = self.log.read_text().splitlines()
        self.assertIn(f"--file {kde_colors} --group Colors:Selection --key BackgroundNormal 229,205,204", lines)
        self.assertIn(f"--file {kde_colors} --group Colors:Selection --key ForegroundNormal 30,30,46", lines)


if __name__ == "__main__":
    unittest.main()
