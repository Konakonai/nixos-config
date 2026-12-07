import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest import mock

SCRIPT_PATH = Path(__file__).resolve().parents[1] / "prefetch-heavy.py"
SPEC = importlib.util.spec_from_file_location("prefetch_heavy", SCRIPT_PATH)
assert SPEC and SPEC.loader
prefetch_heavy = importlib.util.module_from_spec(SPEC)
import sys

sys.modules["prefetch_heavy"] = prefetch_heavy
SPEC.loader.exec_module(prefetch_heavy)


class PrefetchHeavyTest(unittest.TestCase):
    def test_is_heavy_url_matches_large_release_hosts_only(self):
        self.assertTrue(
            prefetch_heavy.is_heavy_url(
                "https://persistent.oaistatic.com/codex-app-prod/linux/deb/pool/main/c/chatgpt/chatgpt_26.1123.101703_amd64.deb"
            )
        )
        self.assertTrue(
            prefetch_heavy.is_heavy_url(
                "https://github.com/patrickjaja/claude-desktop-extra/releases/download/v18.19841.1-4/claude-desktop-18.19841.1-linux.tar.gz"
            )
        )
        self.assertTrue(
            prefetch_heavy.is_heavy_url(
                "https://storage.googleapis.com/antigravity-public/antigravity-hub/2.38.0-4725664708952064/linux-x64/Antigravity.tar.gz"
            )
        )
        self.assertFalse(prefetch_heavy.is_heavy_url("https://crates.io/api/v1/crates/serde/1.0.0/download"))
        self.assertFalse(prefetch_heavy.is_heavy_url("https://registry.npmjs.org/@jackwener/opencli/-/opencli-2.0.3.tgz"))
        self.assertFalse(prefetch_heavy.is_heavy_url("https://github.com/foo/bar/archive/main.tar.gz"))

    def test_extract_heavy_artifacts_filters_existing_and_non_flat(self):
        drvs = {
            "/nix/store/aaa-chatgpt.deb.drv": {
                "outputs": {
                    "out": {
                        "path": "/nix/store/out-missing-chatgpt.deb",
                        "hashAlgo": "sha256",
                        "method": "flat",
                    }
                },
                "env": {
                    "name": "chatgpt.deb",
                    "urls": "https://persistent.oaistatic.com/codex/chatgpt.deb",
                },
            },
            "/nix/store/bbb-already-present.tar.gz.drv": {
                "outputs": {
                    "out": {
                        "path": "/nix/store/out-existing.tar.gz",
                        "hashAlgo": "sha256",
                        "method": "flat",
                    }
                },
                "env": {
                    "name": "present.tar.gz",
                    "urls": "https://storage.googleapis.com/bucket/present.tar.gz",
                },
            },
            "/nix/store/ccc-recursive-source.tar.gz.drv": {
                "outputs": {
                    "out": {
                        "path": "/nix/store/out-recursive",
                        "hashAlgo": "sha256",
                        "method": "recursive",
                    }
                },
                "env": {
                    "name": "source",
                    "urls": "https://github.com/owner/repo/releases/download/v1/src.tar.gz",
                },
            },
            "/nix/store/ddd-small-npm.tgz.drv": {
                "outputs": {
                    "out": {
                        "path": "/nix/store/out-npm.tgz",
                        "hashAlgo": "sha256",
                        "method": "flat",
                    }
                },
                "env": {
                    "name": "opencli.tgz",
                    "urls": "https://registry.npmjs.org/@jackwener/opencli/-/opencli-2.0.3.tgz",
                },
            },
        }
        existing = {"/nix/store/out-existing.tar.gz"}
        found = prefetch_heavy.extract_heavy_artifacts(drvs, exists_fn=existing.__contains__)
        self.assertEqual(len(found), 1)
        self.assertEqual(found[0].name, "chatgpt.deb")
        self.assertEqual(found[0].out_path, "/nix/store/out-missing-chatgpt.deb")
        self.assertEqual(found[0].hash_algo, "sha256")

    def test_input_fingerprint_tracks_lock_and_pkgs_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "flake.lock").write_text('{"version": 1}\n', encoding="utf-8")
            (root / "flake.nix").write_text("{ }\n", encoding="utf-8")
            (root / "pkgs").mkdir()
            (root / "pkgs" / "app.nix").write_text("{ version = \"1\"; }\n", encoding="utf-8")
            (root / "modules").mkdir()
            (root / "modules" / "base.nix").write_text("{ timeZone = \"Asia/Taipei\"; }\n", encoding="utf-8")

            fp1 = prefetch_heavy.compute_input_fingerprint(root)
            (root / "modules" / "base.nix").write_text("{ timeZone = \"America/New_York\"; }\n", encoding="utf-8")
            self.assertEqual(fp1, prefetch_heavy.compute_input_fingerprint(root))

            (root / "pkgs" / "app.nix").write_text("{ version = \"2\"; }\n", encoding="utf-8")
            fp2 = prefetch_heavy.compute_input_fingerprint(root)
            self.assertNotEqual(fp1, fp2)

            (root / "flake.lock").write_text('{"version": 2}\n', encoding="utf-8")
            self.assertNotEqual(fp2, prefetch_heavy.compute_input_fingerprint(root))

    def test_main_skips_when_stamp_matches_and_respects_force(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "flake"
            root.mkdir()
            (root / "flake.lock").write_text("{}\n", encoding="utf-8")
            stamp = Path(tmp) / "stamp"

            with mock.patch.object(prefetch_heavy, "find_missing_heavy_artifacts", return_value=[]) as inspect_mock:
                self.assertEqual(prefetch_heavy.main(["--flake", str(root), "--stamp-file", str(stamp)]), 0)
                self.assertEqual(inspect_mock.call_count, 1)

                self.assertEqual(prefetch_heavy.main(["--flake", str(root), "--stamp-file", str(stamp)]), 0)
                self.assertEqual(inspect_mock.call_count, 1)

                self.assertEqual(
                    prefetch_heavy.main(["--flake", str(root), "--stamp-file", str(stamp), "--force"]), 0
                )
                self.assertEqual(inspect_mock.call_count, 2)


if __name__ == "__main__":
    unittest.main()
