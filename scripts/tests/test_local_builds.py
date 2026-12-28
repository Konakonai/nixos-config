import importlib.util
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "local-builds.py"
spec = importlib.util.spec_from_file_location("local_builds", SCRIPT)
local_builds = importlib.util.module_from_spec(spec)
spec.loader.exec_module(local_builds)

DRY_RUN = """evaluating...
these 3 derivations will be built:
  /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-fcitx5-rime-5.1.16.drv
  /nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-hello-2.12.drv
  /nix/store/cccccccccccccccccccccccccccccccc-unit-foo.service.drv
these 2 paths will be fetched (1.0 MiB download, 2.0 MiB unpacked):
  /nix/store/dddddddddddddddddddddddddddddddd-glibc-2.42
"""


class LocalBuildsTest(unittest.TestCase):
    def test_parse_dry_run_keeps_only_built_drvs(self):
        drvs = local_builds.parse_dry_run(DRY_RUN)
        self.assertEqual(len(drvs), 3)
        self.assertEqual(local_builds.strip_store_hash(drvs[0]), "fcitx5-rime-5.1.16")

    def test_trivial_and_fixed_output_derivations_are_not_real_builds(self):
        self.assertFalse(local_builds.is_real_build({"env": {"preferLocalBuild": "1", "src": "x"}}))
        self.assertFalse(local_builds.is_real_build({"env": {"allowSubstitutes": "", "src": "x"}}))
        self.assertFalse(local_builds.is_real_build({"env": {"outputHash": "sha256-x", "src": "x"}}))
        self.assertFalse(local_builds.is_real_build({"env": {}, "outputs": {"out": {"hash": "x"}}}))
        self.assertFalse(local_builds.is_real_build({"env": {"buildCommand": "cp a b"}}))
        self.assertTrue(local_builds.is_real_build({"env": {"src": "/nix/store/x-src"}}))

    def test_unlisted_compile_is_unexpected(self):
        matched, unexpected, _ = local_builds.classify(["fcitx5-rime-5.1.16", "hello-2.12"])
        self.assertEqual(unexpected, ["hello-2.12"])
        self.assertEqual(sum(len(v) for v in matched.values()), 1)
        self.assertEqual(local_builds.report(matched, unexpected, []), 1)

    def test_allowlist_covers_known_variants(self):
        names = [
            "nvidia-x11-620.85.02",
            "alma-0.4.3173",
            "antigravity-cli-1.6.2",
            "claude-code-2.1.358",
            "noctalia-5.8.0",
            "noctalia-mihomo-control-0.2.1",
            "claude-desktop-extra-19.9903.1",
            "pi-1.10.0",
            "pi-workspace-packages-1.10.0",
            "watchbound-native-linux-x64-gnu-2.1.2",
            "vista-fonts-chs-1",
            "codex-desktop-feature-helpers-0.1.0",
            "codex-desktop-computer-use-linux-directory-only-working-tree-watch-frameless-titlebar-26.1212.32238",
        ]
        _, unexpected, _ = local_builds.classify(names)
        self.assertEqual(unexpected, [])

    def test_only_local_entries_go_stale(self):
        _, _, unused = local_builds.classify(["fcitx5-rime-5.1.16"])
        self.assertNotIn(r"stb-unstable-", unused)
        self.assertIn(r"colloid-icon-theme-", unused)


if __name__ == "__main__":
    unittest.main()
