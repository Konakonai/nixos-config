#!/usr/bin/env python3
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys

CORE_PACKAGE_RE = re.compile(r"^[a-z0-9]{32}-(glibc|systemd|linux-pam)-[0-9]+(?:\.[0-9]+)*(?:-[0-9]+)?$")


def query_closure(path: str) -> list[str]:
    proc = subprocess.run(
        ["nix-store", "-qR", path],
        check=True,
        capture_output=True,
        text=True,
    )
    return [line.strip() for line in proc.stdout.splitlines() if line.strip()]


def load_closure_file(path: Path) -> list[str]:
    return [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


def extract_core_packages(store_paths: list[str]) -> dict[str, set[str]]:
    found: dict[str, set[str]] = {"glibc": set(), "systemd": set(), "linux-pam": set()}
    for store_path in store_paths:
        base = Path(store_path).name
        match = CORE_PACKAGE_RE.match(base)
        if match:
            found[match.group(1)].add(base)
    return found


def find_changed_core_packages(current_paths: list[str], next_paths: list[str]) -> list[str]:
    current = extract_core_packages(current_paths)
    nxt = extract_core_packages(next_paths)
    return [pkg for pkg in ("glibc", "systemd", "linux-pam") if current[pkg] != nxt[pkg]]


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(prog="switch-guard")
    parser.add_argument("--current", default="/run/current-system")
    parser.add_argument("--next", dest="next_system")
    parser.add_argument("--current-closure", type=Path)
    parser.add_argument("--next-closure", type=Path)
    args = parser.parse_args(argv)

    if os.environ.get("ALLOW_UNSAFE_SWITCH") == "1":
        return 0

    if args.current_closure and args.next_closure:
        current_paths = load_closure_file(args.current_closure)
        next_paths = load_closure_file(args.next_closure)
    else:
        if not args.next_system:
            print("switch-guard: --next is required", file=sys.stderr)
            return 2
        if not Path(args.current).exists():
            return 0
        current_paths = query_closure(args.current)
        next_paths = query_closure(args.next_system)

    changed = find_changed_core_packages(current_paths, next_paths)
    if changed:
        joined = ", ".join(changed)
        print(
            f"switch-guard: live switch blocked because {joined} changed. "
            "Run 'bootbuild' instead (or set ALLOW_UNSAFE_SWITCH=1).",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
