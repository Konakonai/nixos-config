import json
import os
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

SCRIPT_PATH = Path(__file__).resolve().parents[1] / "update-pins.sh"

SAMPLE_ANTIGRAVITY_NIX = """{ fetchurl }:
let
  pname = "antigravity";
  version = "2.38.0";
  buildId = "4725664708952064";

  src = fetchurl {
    url = "https://example.invalid/${version}-${buildId}/Antigravity.tar.gz";
    hash = "sha256-OLDHASH=";
  };
in
src
"""


def make_executable(path: Path, body: str):
    path.write_text(body)
    path.chmod(path.stat().st_mode | stat.S_IXUSR)


class UpdatePinsTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.repo = self.root / "repo"
        (self.repo / "pkgs").mkdir(parents=True)
        (self.repo / "pkgs" / "antigravity.nix").write_text(SAMPLE_ANTIGRAVITY_NIX)
        self.bin_dir = self.root / "bin"
        self.bin_dir.mkdir()
        self.state_dir = self.root / "state"
        self.state_dir.mkdir()
        self.env = os.environ | {
            "PATH": f"{self.bin_dir}:{os.environ['PATH']}",
            "TEST_STATE_DIR": str(self.state_dir),
        }
        self._install_default_stubs()

    def _install_default_stubs(self):
        make_executable(
            self.bin_dir / "git",
            f"""#!{sys.executable}
import sys
if sys.argv[1:3] == ["status", "--short"]:
    sys.exit(0)
sys.exit(0)
""",
        )
        make_executable(
            self.bin_dir / "nix-update",
            f"""#!{sys.executable}
import json, os, sys
from pathlib import Path
state = Path(os.environ["TEST_STATE_DIR"])
log = state / "nix-update.log"
with log.open("a") as fh:
    fh.write(json.dumps(sys.argv[1:]) + "\\n")
sys.exit(int(os.environ.get("TEST_NIX_UPDATE_RC", "0")))
""",
        )
        make_executable(
            self.bin_dir / "aria2c",
            f"""#!{sys.executable}
import os, sys
from pathlib import Path
out_dir = None
out_name = None
args = sys.argv[1:]
for i, arg in enumerate(args):
    if arg == "--dir" and i + 1 < len(args):
        out_dir = Path(args[i + 1])
    elif arg == "--out" and i + 1 < len(args):
        out_name = args[i + 1]
rc = int(os.environ.get("TEST_ARIA2_RC", "0"))
if rc == 0 and out_dir and out_name:
    (out_dir / out_name).write_bytes(b"fake-tarball")
sys.exit(rc)
""",
        )
        make_executable(
            self.bin_dir / "nix",
            f"""#!{sys.executable}
import json, os, sys
args = sys.argv[1:]
if args[:2] == ["flake", "update"]:
    sys.exit(int(os.environ.get("TEST_FLAKE_UPDATE_RC", "0")))
if args[:2] == ["store", "add"]:
    print("/nix/store/fakehash-Antigravity.tar.gz")
    sys.exit(0)
if args[:2] == ["hash", "file"]:
    print("sha256-NEWHASH=")
    sys.exit(0)
if args[:1] == ["eval"]:
    if "--raw" in args:
        print(os.environ.get("TEST_EVAL_OUTPATH", "/nix/store/fakehash-Antigravity.tar.gz"))
        sys.exit(0)
    versions = json.loads(os.environ.get("TEST_CURRENT_VERSIONS", "{{}}"))
    print(json.dumps(versions))
    sys.exit(0)
sys.exit(1)
""",
        )
        make_executable(
            self.bin_dir / "curl",
            f"""#!{sys.executable}
import json, os, sys
args = sys.argv[1:]
url = args[-1]
redirects = json.loads(os.environ.get("TEST_REDIRECTS", "{{}}"))
responses = json.loads(os.environ.get("TEST_RESPONSES", "{{}}"))
if url in redirects:
    sys.stdout.write(redirects[url])
    sys.exit(0)
if url in responses:
    sys.stdout.write(responses[url])
    sys.exit(0)
sys.exit(22)
""",
        )
        make_executable(
            self.bin_dir / "flatpak",
            f"""#!{sys.executable}
import os, sys, time
from pathlib import Path
state = Path(os.environ["TEST_STATE_DIR"])
(state / "flatpak.pid").write_text(str(os.getpid()))
print("Updating app/com.example.App/x86_64/stable", flush=True)
sleep_secs = float(os.environ.get("TEST_FLATPAK_SLEEP", "0"))
if sleep_secs > 0:
    time.sleep(sleep_secs)
sys.exit(int(os.environ.get("TEST_FLATPAK_RC", "0")))
""",
        )

    def _base_versions(self):
        return {
            "alma": "0.4.3173",
            "wiiu-downloader": "3.2",
            "genryumin": "2.100",
            "gemini-api": "0.6.0",
            "google-colab-cli": "0.8.1",
            "opencli": "2.0.3",
            "antigravity": "2.38.0",
            "jetbrains-maple-mono": "1.2304.79",
        }

    def _base_network(self, overrides=None):
        redirects = {
            "https://github.com/yetone/alma-releases/releases/latest": "https://github.com/yetone/alma-releases/releases/tag/v0.4.3173",
            "https://github.com/Xpl0itU/WiiUDownloader/releases/latest": "https://github.com/Xpl0itU/WiiUDownloader/releases/tag/v3.2",
            "https://github.com/ButTaiwan/genryu-font/releases/latest": "https://github.com/ButTaiwan/genryu-font/releases/tag/v2.100",
            "https://github.com/google-gemini/gemini-api-cli/releases/latest": "https://github.com/google-gemini/gemini-api-cli/releases/tag/v0.6.0",
            "https://github.com/SpaceTimee/Fusion-JetBrainsMapleMono/releases/latest": "https://github.com/SpaceTimee/Fusion-JetBrainsMapleMono/releases/tag/1.2304.79",
        }
        responses = {
            "https://pypi.org/pypi/google-colab-cli/json": json.dumps({"info": {"version": "0.8.1"}}),
            "https://registry.npmjs.org/@jackwener/opencli/latest": json.dumps({"version": "2.0.3"}),
            "https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/releases": json.dumps(
                [{"version": "2.38.0", "execution_id": "4725664708952064"}]
            ),
        }
        if overrides:
            redirects.update(overrides.get("redirects", {}))
            responses.update(overrides.get("responses", {}))
        return {
            "TEST_CURRENT_VERSIONS": json.dumps(self._base_versions()),
            "TEST_REDIRECTS": json.dumps(redirects),
            "TEST_RESPONSES": json.dumps(responses),
        }

    def run_script(self, extra_env=None, timeout=15):
        env = self.env | self._base_network() | (extra_env or {})
        return subprocess.run(
            ["bash", str(SCRIPT_PATH), str(self.repo)],
            env=env,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )

    def test_early_failure_kills_background_flatpak(self):
        t0 = time.monotonic()
        proc = self.run_script(
            {
                "TEST_FLAKE_UPDATE_RC": "1",
                "TEST_FLATPAK_SLEEP": "60",
                "FLATPAK_TIMEOUT": "60",
            }
        )
        elapsed = time.monotonic() - t0
        self.assertNotEqual(proc.returncode, 0)
        self.assertLess(elapsed, 5.0)
        pid_file = self.state_dir / "flatpak.pid"
        if pid_file.exists():
            pid = int(pid_file.read_text().strip())
            with self.assertRaises(ProcessLookupError):
                os.kill(pid, 0)

    def test_flatpak_timeout_reports_log_and_fails(self):
        proc = self.run_script(
            {
                "TEST_FLATPAK_SLEEP": "30",
                "FLATPAK_TIMEOUT": "1",
            }
        )
        self.assertIn(proc.returncode, (124, 137))
        self.assertIn("Updating app/com.example.App/x86_64/stable", proc.stdout)
        self.assertIn("flatpak update timed out after 1s", proc.stderr)

    def test_probes_skip_current_and_pass_version_to_nix_update(self):
        net = self._base_network(
            {
                "redirects": {
                    "https://github.com/google-gemini/gemini-api-cli/releases/latest": "https://github.com/google-gemini/gemini-api-cli/releases/tag/v0.7.0",
                    "https://github.com/SpaceTimee/Fusion-JetBrainsMapleMono/releases/latest": "https://github.com/SpaceTimee/Fusion-JetBrainsMapleMono/releases/tag/1.2304.80",
                }
            }
        )
        proc = self.run_script(net | {"SKIP_FLATPAK": "1"})
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("wiiu-downloader: 3.2 is current", proc.stdout)
        self.assertIn("gemini-api: 0.6.0 -> 0.7.0", proc.stdout)
        self.assertIn("Bump by hand: jetbrains-maple-mono (1.2304.79 -> 1.2304.80)", proc.stdout)
        calls = [
            json.loads(line)
            for line in (self.state_dir / "nix-update.log").read_text().splitlines()
        ]
        self.assertEqual(calls, [["--flake", "gemini-api", "--version", "0.7.0"]])

    def test_antigravity_aria2_fast_path_updates_file_without_nix_update(self):
        net = self._base_network(
            {
                "responses": {
                    "https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/releases": json.dumps(
                        [
                            {"version": "2.38.0", "execution_id": "4725664708952064"},
                            {"version": "2.39.0", "execution_id": "6460267027103744"},
                        ]
                    ),
                }
            }
        )
        proc = self.run_script(net | {"SKIP_FLATPAK": "1"})
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertFalse((self.state_dir / "nix-update.log").exists())
        updated = (self.repo / "pkgs" / "antigravity.nix").read_text()
        self.assertIn('version = "2.39.0";', updated)
        self.assertIn('buildId = "6460267027103744";', updated)
        self.assertIn('hash = "sha256-NEWHASH=";', updated)

    def test_antigravity_fallback_restores_file_on_failure(self):
        net = self._base_network(
            {
                "responses": {
                    "https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/releases": json.dumps(
                        [{"version": "2.39.0", "execution_id": "6460267027103744"}]
                    ),
                }
            }
        )
        proc = self.run_script(
            net
            | {
                "SKIP_FLATPAK": "1",
                "SKIP_ARIA2": "1",
                "TEST_NIX_UPDATE_RC": "1",
            }
        )
        self.assertNotEqual(proc.returncode, 0)
        self.assertEqual(
            (self.repo / "pkgs" / "antigravity.nix").read_text(),
            SAMPLE_ANTIGRAVITY_NIX,
        )
