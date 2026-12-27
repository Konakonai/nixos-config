import json
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/upgrade.sh"


def make_executable(path: Path, body: str) -> None:
    path.write_text(body)
    path.chmod(path.stat().st_mode | stat.S_IXUSR)


class UpgradeScriptTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.origin = self.root / "origin.git"
        self.repo = self.root / "repo"
        self.bin_dir = self.root / "bin"
        self.state = self.root / "state"
        self.bin_dir.mkdir()
        self.state.mkdir()

        self._git(self.root, "init", "--bare", "-b", "main", str(self.origin))
        self._git(self.root, "init", "-b", "main", str(self.repo))
        self._git(self.repo, "config", "user.email", "test@example.invalid")
        self._git(self.repo, "config", "user.name", "Test")
        self._write_lock("1111111111111111111111111111111111111111")
        self._git(self.repo, "add", "flake.lock")
        self._git(self.repo, "commit", "-m", "initial")
        self._git(self.repo, "remote", "add", "origin", str(self.origin))
        self._git(self.repo, "push", "-u", "origin", "main")

        self.version_file = self.state / "nixos-version"
        self.version_file.write_text("26.05.20261227.1111111\n")
        self._install_stubs()

    def _git(self, cwd: Path, *args: str) -> None:
        subprocess.run(
            ["git", *args],
            cwd=cwd,
            check=True,
            capture_output=True,
            text=True,
        )

    def _write_lock(self, rev: str) -> None:
        doc = {
            "nodes": {
                "root": {"inputs": {"nixpkgs": "nixpkgs"}},
                "nixpkgs": {"locked": {"rev": rev}},
            }
        }
        (self.repo / "flake.lock").write_text(json.dumps(doc) + "\n")

    def _install_stubs(self) -> None:
        make_executable(
            self.bin_dir / "rebuild",
            f"#!{sys.executable}\n"
            "import os\n"
            "from pathlib import Path\n"
            'Path(os.environ["TEST_STATE"], "actions.log").open("a").write("rebuild\\n")\n',
        )
        make_executable(
            self.bin_dir / "bootbuild",
            f"#!{sys.executable}\n"
            "import os\n"
            "from pathlib import Path\n"
            'Path(os.environ["TEST_STATE"], "actions.log").open("a").write("bootbuild\\n")\n',
        )
        make_executable(
            self.bin_dir / "gh",
            f"""#!{sys.executable}
import json, os, subprocess, sys
from pathlib import Path

state = Path(os.environ["TEST_STATE"])
args = sys.argv[1:]
with (state / "gh.log").open("a") as fh:
    fh.write(json.dumps(args) + "\\n")

def apply_jq(data, expr):
    proc = subprocess.run(
        ["jq", "-r", expr],
        input=json.dumps(data),
        text=True,
        capture_output=True,
        check=True,
    )
    return proc.stdout

jq_expr = None
if "--jq" in args:
    jq_expr = args[args.index("--jq") + 1]

if args[:2] == ["pr", "list"]:
    prs = json.loads((state / "prs.json").read_text()) if (state / "prs.json").exists() else []
    sys.stdout.write(apply_jq(prs, jq_expr))
    sys.exit(0)

if args[:2] == ["pr", "merge"]:
    new_rev = os.environ.get("TEST_MERGE_REV")
    if new_rev:
        tmp_clone = state / "merge_clone"
        subprocess.run(["git", "clone", "-b", "main", os.environ["TEST_ORIGIN"], str(tmp_clone)], check=True, capture_output=True)
        subprocess.run(["git", "-C", str(tmp_clone), "config", "user.email", "ci@example.invalid"], check=True)
        subprocess.run(["git", "-C", str(tmp_clone), "config", "user.name", "CI"], check=True)
        doc = {{"nodes": {{"root": {{"inputs": {{"nixpkgs": "nixpkgs"}}}}, "nixpkgs": {{"locked": {{"rev": new_rev}}}}}}}}
        (tmp_clone / "flake.lock").write_text(json.dumps(doc) + "\\n")
        subprocess.run(["git", "-C", str(tmp_clone), "add", "flake.lock"], check=True)
        subprocess.run(["git", "-C", str(tmp_clone), "commit", "-m", "ci bump"], check=True, capture_output=True)
        subprocess.run(["git", "-C", str(tmp_clone), "push", "origin", "main"], check=True, capture_output=True)
    sys.exit(0)

if args[:2] == ["run", "list"]:
    runs = json.loads((state / "runs.json").read_text()) if (state / "runs.json").exists() else []
    sys.stdout.write(apply_jq(runs, jq_expr))
    sys.exit(0)

if args[:2] == ["workflow", "run"]:
    next_run = json.loads(os.environ["TEST_NEW_RUN"])
    runs = json.loads((state / "runs.json").read_text()) if (state / "runs.json").exists() else []
    runs.insert(0, next_run)
    (state / "runs.json").write_text(json.dumps(runs))
    if "TEST_POST_CI_PRS" in os.environ:
        (state / "prs.json").write_text(os.environ["TEST_POST_CI_PRS"])
    sys.exit(0)

if args[:2] == ["run", "view"]:
    sys.stdout.write(apply_jq({{"url": "https://example.invalid/runs/200"}}, jq_expr))
    sys.exit(0)

if args[:2] == ["run", "watch"]:
    sys.exit(0)

sys.exit(1)
""",
        )

    def run_upgrade(self, *args: str, extra_env: dict[str, str] | None = None):
        env = os.environ | {
            "PATH": f"{self.bin_dir}:{os.environ['PATH']}",
            "TEST_STATE": str(self.state),
            "TEST_ORIGIN": str(self.origin),
            "NIXOS_VERSION_FILE": str(self.version_file),
            "UPGRADE_POLL_INTERVAL": "0",
            "UPGRADE_POLL_ATTEMPTS": "2",
            "UPGRADE_PR_ATTEMPTS": "2",
            "GH_TIMEOUT": "10",
            "GH_WATCH_TIMEOUT": "10",
        }
        if extra_env:
            env.update(extra_env)
        return subprocess.run(
            ["bash", str(SCRIPT), str(self.repo), *args],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_merges_ready_pr_and_runs_rebuild_when_nixpkgs_unchanged(self):
        (self.state / "prs.json").write_text(json.dumps([{"number": 42, "mergeable": "MERGEABLE"}]))
        proc = self.run_upgrade()
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("merging update PR #42", proc.stdout)
        self.assertEqual((self.state / "actions.log").read_text().splitlines(), ["rebuild"])

    def test_runs_bootbuild_when_nixpkgs_rev_changes(self):
        (self.state / "prs.json").write_text(json.dumps([{"number": 43, "mergeable": "MERGEABLE"}]))
        proc = self.run_upgrade(
            extra_env={"TEST_MERGE_REV": "2222222222222222222222222222222222222222"}
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("nixpkgs changed", proc.stdout)
        self.assertEqual((self.state / "actions.log").read_text().splitlines(), ["bootbuild"])

    def test_run_ci_tolerates_clock_skew_and_skips_previous_run_id(self):
        old_ts = "2099-01-01T00:00:00Z"
        skewed_new_ts = subprocess.run(
            ["date", "-u", "-d", "15 seconds ago", "+%Y-%m-%dT%H:%M:%SZ"],
            capture_output=True,
            text=True,
            check=True,
        ).stdout.strip()
        (self.state / "runs.json").write_text(
            json.dumps([{"databaseId": 100, "createdAt": old_ts}])
        )
        (self.state / "prs.json").write_text(json.dumps([]))
        proc = self.run_upgrade(
            "--fresh",
            extra_env={
                "TEST_NEW_RUN": json.dumps({"databaseId": 101, "createdAt": skewed_new_ts}),
                "TEST_POST_CI_PRS": json.dumps([]),
            },
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("already up to date", proc.stdout)
        gh_calls = [json.loads(line) for line in (self.state / "gh.log").read_text().splitlines()]
        self.assertIn(["run", "watch", "101", "--exit-status", "--interval", "60"], gh_calls)


if __name__ == "__main__":
    unittest.main()
