import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT_PATH = Path(__file__).resolve().parents[1] / "sway-sandbox.sh"


def make_executable(path: Path, body: str):
    path.write_text(body)
    path.chmod(path.stat().st_mode | stat.S_IXUSR)


class SwaySandboxTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bin_dir = self.root / "bin"
        self.bin_dir.mkdir()
        self.runtime_dir = self.root / "runtime"
        self.runtime_dir.mkdir()
        self.env = os.environ | {
            "XDG_RUNTIME_DIR": str(self.runtime_dir),
            "PATH": f"{self.bin_dir}:{os.environ['PATH']}",
        }

        self.bash = shutil.which("bash") or "/bin/sh"

        make_executable(
            self.bin_dir / "sway",
            f"""#!{sys.executable}
import os, signal, socket, sys, time
from pathlib import Path

rt = Path(os.environ["XDG_RUNTIME_DIR"])
ws = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
ws.bind(str(rt / "wayland-9"))
ws.listen(1)
ipc = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
ipc.bind(os.environ["SWAYSOCK"])
ipc.listen(1)

running = True
def stop(*_):
    global running
    running = False

signal.signal(signal.SIGTERM, stop)
while running:
    time.sleep(0.05)
""",
        )
        make_executable(self.bin_dir / "swaymsg", f"#!{self.bash}\nexit 0\n")

    def run_cmd(self, *args, extra_env=None):
        env = self.env | (extra_env or {})
        return subprocess.run(
            ["bash", str(SCRIPT_PATH), *args],
            env=env,
            capture_output=True,
            text=True,
            timeout=15,
            check=False,
        )

    def tearDown(self):
        self.run_cmd("stop")

    def test_help_documents_new_commands(self):
        proc = self.run_cmd("--help")
        self.assertEqual(proc.returncode, 0)
        self.assertIn("run-bg", proc.stdout)
        self.assertIn("opencli-browser", proc.stdout)

    def test_start_run_bg_and_stop(self):
        start = self.run_cmd("start")
        self.assertEqual(start.returncode, 0, start.stderr)
        self.assertIn("running=true", start.stdout)

        marker = self.root / "marker.txt"
        bg = self.run_cmd(
            "run-bg",
            "--log",
            str(self.root / "bg.log"),
            "bash",
            "-c",
            f'printf "%s" "$WAYLAND_DISPLAY" > {marker}',
        )
        self.assertEqual(bg.returncode, 0, bg.stderr)
        self.assertIn("pid=", bg.stdout)

        for _ in range(30):
            if marker.exists() and marker.read_text() == "wayland-9":
                break
            subprocess.run(["sleep", "0.05"], check=True)
        self.assertEqual(marker.read_text(), "wayland-9")

        stop = self.run_cmd("stop")
        self.assertEqual(stop.returncode, 0, stop.stderr)
        status = self.run_cmd("status")
        self.assertNotEqual(status.returncode, 0)

    def test_opencli_browser_short_circuits_when_already_connected(self):
        make_executable(
            self.bin_dir / "opencli",
            f'#!{self.bash}\necho \'{{"ok":true,"data":{{"extensionConnected":true}}}}\'\n',
        )
        proc = self.run_cmd("opencli-browser", "--timeout", "5")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("source=existing", proc.stdout)

    def test_opencli_browser_launches_sandbox_and_waits_for_extension(self):
        flag = self.root / "connected"
        make_executable(
            self.bin_dir / "brave-origin",
            f"""#!{self.bash}
touch {flag}
sleep 30
""",
        )
        make_executable(
            self.bin_dir / "opencli",
            f"""#!{self.bash}
if [ -f {flag} ]; then
  echo '{{"ok":true,"data":{{"extensionConnected":true}}}}'
else
  echo '{{"ok":true,"data":{{"extensionConnected":false}}}}'
fi
""",
        )
        proc = self.run_cmd("opencli-browser", "--timeout", "10")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("source=sandbox", proc.stdout)

    def test_missing_option_values_exit_with_usage_error(self):
        for args in (("start", "--resolution"), ("run-bg", "--log"), ("opencli-browser", "--timeout")):
            proc = self.run_cmd(*args)
            self.assertEqual(proc.returncode, 2, args)
            self.assertIn("requires a value", proc.stderr)
