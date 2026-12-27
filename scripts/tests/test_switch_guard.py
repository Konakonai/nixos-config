import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT_PATH = Path(__file__).resolve().parents[1] / "switch-guard.py"


class SwitchGuardTest(unittest.TestCase):
    def run_guard(self, current_lines: list[str], next_lines: list[str], extra_env=None):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cur = root / "current.txt"
            nxt = root / "next.txt"
            cur.write_text("\n".join(current_lines) + "\n")
            nxt.write_text("\n".join(next_lines) + "\n")
            env = os.environ.copy()
            env.pop("ALLOW_UNSAFE_SWITCH", None)
            if extra_env:
                env.update(extra_env)
            return subprocess.run(
                [sys.executable, str(SCRIPT_PATH), "--current-closure", str(cur), "--next-closure", str(nxt)],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )

    def test_allows_switch_when_core_packages_unchanged(self):
        base = [
            "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-glibc-2.44-57",
            "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-systemd-262.2",
            "/nix/store/cccccccccccccccccccccccccccccccc-linux-pam-1.7.2",
            "/nix/store/dddddddddddddddddddddddddddddddd-ripgrep-14.1.0",
        ]
        nxt = base[:-1] + ["/nix/store/eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee-ripgrep-14.1.1"]
        proc = self.run_guard(base, nxt)
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_blocks_switch_when_glibc_systemd_or_pam_changes(self):
        base = [
            "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-glibc-2.44-57",
            "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-systemd-262.2",
            "/nix/store/cccccccccccccccccccccccccccccccc-linux-pam-1.7.2",
        ]
        nxt = [
            "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-glibc-2.44-57",
            "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-systemd-262.2",
            "/nix/store/ffffffffffffffffffffffffffffffff-linux-pam-1.7.3",
        ]
        proc = self.run_guard(base, nxt)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("linux-pam", proc.stderr)
        self.assertIn("bootbuild", proc.stderr)

    def test_ignores_doc_or_man_outputs_of_core_packages(self):
        base = [
            "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-glibc-2.44-57",
            "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-systemd-262.2-man",
        ]
        nxt = [
            "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-glibc-2.44-57",
            "/nix/store/11111111111111111111111111111111-systemd-262.2-man",
        ]
        proc = self.run_guard(base, nxt)
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_allow_unsafe_switch_override(self):
        base = ["/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-glibc-2.44-57"]
        nxt = ["/nix/store/11111111111111111111111111111111-glibc-2.45-1"]
        proc = self.run_guard(base, nxt, extra_env={"ALLOW_UNSAFE_SWITCH": "1"})
        self.assertEqual(proc.returncode, 0, proc.stderr)
