#!/usr/bin/env python3
import io
import os
import re
import sys
import tokenize
from pathlib import Path

ALLOWED_COMMENT_PREFIXES = (
    "#!",
    "# shellcheck ",
    "# noqa",
    "# type:",
    "# ruff:",
    "# fmt:",
    "# pragma:",
    "# pylint:",
    "# statix:",
)

ALLOWED_MODULE_DOMAINS = {"core", "services", "desktop", "user"}

REVIEWED_ACTIVATIONS = {
    "configureDolphinKde",
    "configureOkular",
    "flatpak-managed-install",
    "refreshKServiceCache",
    "refreshSteamFontCache",
    "removeZenUserappDesktop",
    "seedLibreOfficeTabbedUi",
    "seedZedSettings",
}

SECRET_PATTERNS = [
    ("age secret key", re.compile(r"AGE-SECRET-KEY-1[A-Z0-9]{20,}")),
    ("PEM private key", re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----")),
    ("GitHub classic token", re.compile(r"\bghp_[A-Za-z0-9]{20,}\b")),
    ("GitHub fine-grained token", re.compile(r"\bgithub_pat_[A-Za-z0-9_]{20,}\b")),
    ("NetEase MUSIC_U cookie", re.compile(r"\bMUSIC_U=[A-Za-z0-9]{20,}")),
    ("xAI API key", re.compile(r"\bxai-[A-Za-z0-9]{20,}\b")),
]

CODE_SUFFIXES = {".nix", ".py", ".sh", ".yaml", ".yml"}
SKIP_DIRS = {".git", ".claude", ".ruff_cache", ".venv", "__pycache__", "result"}


def is_allowed_comment(text: str, line_no: int) -> bool:
    stripped = text.strip()
    if line_no == 1 and stripped.startswith("#!"):
        return True
    return any(stripped.startswith(prefix) for prefix in ALLOWED_COMMENT_PREFIXES[1:])


def check_python_comments(path: Path, text: str) -> list[str]:
    errors = []
    try:
        tokens = tokenize.generate_tokens(io.StringIO(text).readline)
        for tok in tokens:
            if tok.type == tokenize.COMMENT and not is_allowed_comment(tok.string, tok.start[0]):
                errors.append(f"{path}:{tok.start[0]}: redundant comment")
    except tokenize.TokenError as exc:
        errors.append(f"{path}: tokenize error: {exc}")
    return errors


def check_nix_comments(path: Path, text: str) -> list[str]:
    errors = []
    i = 0
    n = len(text)
    line = 1
    in_str = None
    interp_depth = 0
    str_stack = []

    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""

        if in_str == '"':
            if ch == "\\" and i + 1 < n:
                if nxt == "\n":
                    line += 1
                i += 2
                continue
            if ch == "$" and nxt == "{":
                str_stack.append((in_str, interp_depth))
                in_str = None
                interp_depth = 1
                i += 2
                continue
            if ch == '"':
                in_str = None
            elif ch == "\n":
                line += 1
            i += 1
            continue

        if in_str == "''":
            if ch == "'" and nxt == "'":
                third = text[i + 2] if i + 2 < n else ""
                if third in ("'", "$"):
                    i += 3
                    continue
                if third == "\\" and i + 3 < n:
                    if text[i + 3] == "\n":
                        line += 1
                    i += 4
                    continue
                in_str = None
                i += 2
                continue
            if ch == "$" and nxt == "{":
                str_stack.append((in_str, interp_depth))
                in_str = None
                interp_depth = 1
                i += 2
                continue
            if ch == "\n":
                line += 1
            i += 1
            continue

        if ch == "\n":
            line += 1
            i += 1
            continue

        if ch == '"':
            in_str = '"'
            i += 1
            continue

        if ch == "'" and nxt == "'":
            in_str = "''"
            i += 2
            continue

        if ch == "{" and str_stack:
            interp_depth += 1
            i += 1
            continue

        if ch == "}" and str_stack:
            interp_depth -= 1
            if interp_depth == 0:
                in_str, interp_depth = str_stack.pop()
            i += 1
            continue

        if ch == "#":
            end = text.find("\n", i)
            if end == -1:
                end = n
            comment = text[i:end]
            if not is_allowed_comment(comment, line):
                errors.append(f"{path}:{line}: redundant comment")
            i = end
            continue

        if ch == "/" and nxt == "*":
            end = text.find("*/", i + 2)
            if end == -1:
                errors.append(f"{path}:{line}: unterminated block comment")
                break
            errors.append(f"{path}:{line}: redundant block comment")
            line += text[i : end + 2].count("\n")
            i = end + 2
            continue

        i += 1

    return errors


def check_shell_comments(path: Path, text: str) -> list[str]:
    errors = []
    heredoc_delim = None
    for line_no, raw in enumerate(text.splitlines(), 1):
        if heredoc_delim is not None:
            if raw.strip() == heredoc_delim:
                heredoc_delim = None
            continue
        stripped = raw.lstrip()
        if stripped.startswith("#"):
            if not is_allowed_comment(stripped, line_no):
                errors.append(f"{path}:{line_no}: redundant comment")
            continue
        match = re.search(r"<<-?\s*['\"]?([A-Za-z_][A-Za-z0-9_]*)['\"]?", raw)
        if match:
            heredoc_delim = match.group(1)
    return errors


def check_yaml_comments(path: Path, text: str) -> list[str]:
    errors = []
    for line_no, raw in enumerate(text.splitlines(), 1):
        stripped = raw.lstrip()
        if stripped.startswith("#") and not is_allowed_comment(stripped, line_no):
            errors.append(f"{path}:{line_no}: redundant comment")
    return errors


def iter_repo_files(root: Path) -> list[Path]:
    files = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        base = Path(dirpath)
        for name in sorted(filenames):
            path = base / name
            if path.is_file():
                files.append(path)
    return files


def check_comments(root: Path) -> list[str]:
    errors = []
    for path in iter_repo_files(root):
        rel = path.relative_to(root)
        if rel == Path("hardware-configuration.nix"):
            continue
        if rel.parts and rel.parts[0] in {"docs", "patches", "assets"}:
            continue
        if path.suffix not in CODE_SUFFIXES:
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        if path.suffix == ".py":
            errors.extend(check_python_comments(rel, text))
        elif path.suffix == ".nix":
            errors.extend(check_nix_comments(rel, text))
        elif path.suffix == ".sh":
            errors.extend(check_shell_comments(rel, text))
        elif path.suffix in {".yaml", ".yml"}:
            errors.extend(check_yaml_comments(rel, text))
    return errors


def resolve_nix_relative_refs(file_path: Path) -> set[Path]:
    text = file_path.read_text(encoding="utf-8")
    refs = set()
    for match in re.finditer(r"(?<![A-Za-z0-9_./-])(\./[A-Za-z0-9_./-]+)", text):
        candidate = (file_path.parent / match.group(1)).resolve()
        if candidate.is_file() and candidate.suffix == ".nix":
            refs.add(candidate)
        elif candidate.is_dir() and (candidate / "default.nix").is_file():
            refs.add((candidate / "default.nix").resolve())
    return refs


def check_module_layout(root: Path) -> list[str]:
    errors = []
    modules_dir = root / "modules"
    entry = (modules_dir / "default.nix").resolve()
    if not entry.is_file():
        return ["modules/default.nix: missing"]

    all_module_files = set()
    for path in sorted(modules_dir.rglob("*.nix")):
        rel = path.relative_to(modules_dir)
        if rel == Path("default.nix") or (rel.parts and rel.parts[0] == "shared"):
            continue
        if rel.parts[0] not in ALLOWED_MODULE_DOMAINS:
            errors.append(f"modules/{rel}: outside modules/{{core,services,desktop,user}}/")
            continue
        all_module_files.add(path.resolve())

    reachable = set()
    queue = [entry]
    while queue:
        current = queue.pop()
        text = current.read_text(encoding="utf-8")
        if "readDir" in text:
            errors.append(f"{current.relative_to(root.resolve())}: builtins.readDir is forbidden in modules/")
        for target in resolve_nix_relative_refs(current):
            if target not in reachable and target.is_relative_to(modules_dir.resolve()):
                reachable.add(target)
                queue.append(target)

    for orphan in sorted(all_module_files - reachable):
        errors.append(f"{orphan.relative_to(root.resolve())}: not explicitly imported from modules/default.nix")

    return errors


def check_activations(root: Path) -> list[str]:
    errors = []
    modules_dir = root / "modules"
    pattern = re.compile(r"home\.activation\.([A-Za-z0-9_-]+)\s*=")
    for path in sorted(modules_dir.rglob("*.nix")):
        rel = path.relative_to(root)
        text = path.read_text(encoding="utf-8")
        for match in pattern.finditer(text):
            name = match.group(1)
            if name not in REVIEWED_ACTIVATIONS:
                errors.append(f"{rel}: unreviewed home.activation.{name} (ownership policy forbids state-clobbering hooks)")
            if name.startswith("seed"):
                tail = text[match.start() : match.start() + 1200]
                if "[ ! -e" not in tail and "! grep" not in tail:
                    errors.append(f"{rel}: home.activation.{name} must guard against overwriting existing user state")
    return errors


def check_secrets(root: Path) -> list[str]:
    errors = []
    secrets_dir = root / "secrets"
    if secrets_dir.is_dir():
        for path in sorted(secrets_dir.rglob("*")):
            if path.is_file() and path.suffix != ".age":
                errors.append(f"{path.relative_to(root)}: non-.age file inside secrets/")

    for path in iter_repo_files(root):
        rel = path.relative_to(root)
        if rel.parts and rel.parts[0] == "secrets":
            continue
        if path.suffix in {".png", ".jpg", ".webp", ".svg", ".ico", ".pyc"}:
            continue
        text = path.read_text(encoding="utf-8", errors="ignore")
        for label, pattern in SECRET_PATTERNS:
            if pattern.search(text):
                errors.append(f"{rel}: possible plaintext {label}")
    return errors


def check_markdown_links(root: Path) -> list[str]:
    errors = []
    link_re = re.compile(r"\[[^\]]+\]\(([^)\s]+)\)")
    for md_name in ("README.md", "AGENTS.md"):
        md_path = root / md_name
        if not md_path.is_file():
            continue
        text = md_path.read_text(encoding="utf-8")
        for match in link_re.finditer(text):
            target = match.group(1)
            if target.startswith(("http://", "https://", "mailto:", "#")):
                continue
            target_path = target.split("#", 1)[0]
            if not target_path:
                continue
            resolved = (md_path.parent / target_path).resolve()
            if not resolved.exists():
                errors.append(f"{md_name}: broken link target {target}")
    return errors


def run_all_checks(root: Path) -> list[str]:
    root = root.resolve()
    errors = []
    errors.extend(check_comments(root))
    errors.extend(check_module_layout(root))
    errors.extend(check_activations(root))
    errors.extend(check_secrets(root))
    errors.extend(check_markdown_links(root))
    return errors


def main(argv: list[str]) -> int:
    root = Path(argv[1]) if len(argv) > 1 else Path.cwd()
    errors = run_all_checks(root)
    if errors:
        for err in errors:
            print(err, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
