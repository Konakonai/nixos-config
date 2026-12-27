import importlib.util
import tempfile
import unittest
from pathlib import Path

SCRIPT_PATH = Path(__file__).resolve().parents[1] / "check-repo-hygiene.py"


def load_module():
    spec = importlib.util.spec_from_file_location("check_repo_hygiene", SCRIPT_PATH)
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    return module


class RepoHygieneTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.mod = load_module()

    def make_minimal_repo(self, root: Path):
        (root / "modules" / "core").mkdir(parents=True)
        (root / "secrets").mkdir(parents=True)
        (root / "modules" / "default.nix").write_text("{ ... }: { imports = [ ./core/base.nix ]; }\n")
        (root / "modules" / "core" / "base.nix").write_text("{ ... }: { }\n")
        (root / "secrets" / "sample.age").write_text("age-encrypted\n")
        (root / "README.md").write_text("[base](modules/core/base.nix)\n")

    def test_clean_repo_passes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.make_minimal_repo(root)
            self.assertEqual(self.mod.run_all_checks(root), [])

    def test_rejects_redundant_comments_but_allows_directives_and_strings(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.make_minimal_repo(root)
            (root / "modules" / "core" / "base.nix").write_text(
                '{ ... }: { description = "# not a comment"; text = \'\'\n# markdown header\n\'\'; }\n'
            )
            (root / "ok.py").write_text("#!/usr/bin/env python3\nx = '# ok'  # noqa: E501\n")
            (root / "ok.sh").write_text("#!/usr/bin/env bash\n# shellcheck disable=SC1090\necho ok\n")
            self.assertEqual(self.mod.check_comments(root), [])

            (root / "bad.nix").write_text("{ ... }: # redundant\n{ }\n")
            (root / "bad.py").write_text("x = 1  # redundant\n")
            (root / "bad.sh").write_text("# redundant\necho hi\n")
            (root / "bad.yaml").write_text("# redundant\na: 1\n")
            errors = self.mod.check_comments(root)
            self.assertEqual(len(errors), 4, errors)

    def test_rejects_orphan_module_or_readdir(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.make_minimal_repo(root)
            (root / "modules" / "core" / "orphan.nix").write_text("{ ... }: { }\n")
            errors = self.mod.check_module_layout(root)
            self.assertTrue(any("orphan.nix" in e for e in errors), errors)

            (root / "modules" / "misc").mkdir()
            (root / "modules" / "misc" / "bad.nix").write_text("{ ... }: { }\n")
            errors = self.mod.check_module_layout(root)
            self.assertTrue(any("outside modules/" in e for e in errors), errors)

            (root / "modules" / "default.nix").write_text("{ ... }: { x = builtins.readDir ./core; }\n")
            errors = self.mod.check_module_layout(root)
            self.assertTrue(any("readDir" in e for e in errors), errors)

    def test_rejects_unreviewed_or_unguarded_activation(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.make_minimal_repo(root)
            (root / "modules" / "core" / "base.nix").write_text(
                '{ ... }: { home.activation.clobberState = "echo overwrite > ~/.config/app"; }\n'
            )
            errors = self.mod.check_activations(root)
            self.assertTrue(any("clobberState" in e for e in errors), errors)

            (root / "modules" / "core" / "base.nix").write_text(
                '{ ... }: { home.activation.seedZedSettings = "cp a b"; }\n'
            )
            errors = self.mod.check_activations(root)
            self.assertTrue(any("must guard" in e for e in errors), errors)

    def test_rejects_plaintext_secrets_and_non_age_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.make_minimal_repo(root)
            (root / "secrets" / "plain.yaml").write_text("password: 123\n")
            leaked_key = "AGE-SECRET-" + "KEY-1" + "A" * 25
            (root / "leak.txt").write_text(leaked_key + "\n")
            errors = self.mod.check_secrets(root)
            self.assertTrue(any("non-.age" in e for e in errors), errors)
            self.assertTrue(any("age secret key" in e for e in errors), errors)

    def test_rejects_broken_markdown_link(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.make_minimal_repo(root)
            (root / "README.md").write_text("[missing](modules/core/nope.nix)\n")
            errors = self.mod.check_markdown_links(root)
            self.assertTrue(any("broken link" in e for e in errors), errors)

    def test_iter_repo_files_prunes_skip_dirs(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.make_minimal_repo(root)
            (root / ".venv" / "lib").mkdir(parents=True)
            (root / ".venv" / "lib" / "bad.py").write_text("# comment inside venv\n")
            (root / "__pycache__").mkdir()
            (root / "__pycache__" / "foo.pyc").write_bytes(b"pyc")
            files = {p.relative_to(root).as_posix() for p in self.mod.iter_repo_files(root)}
            self.assertIn("README.md", files)
            self.assertFalse(any(f.startswith((".venv/", "__pycache__/")) for f in files))
