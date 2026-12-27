#!/usr/bin/env python3

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import urlparse

HEAVY_DRV_SUFFIXES = (
    ".deb.drv",
    ".AppImage.drv",
    ".tar.gz.drv",
    ".tar.xz.drv",
    ".tar.bz2.drv",
    ".tar.zst.drv",
    ".zip.drv",
)

SUPPORTED_HASH_ALGOS = frozenset({"sha256", "sha512"})

HEAVY_EXACT_HOSTS = frozenset(
    {
        "persistent.oaistatic.com",
        "cdn.openai.com",
        "storage.googleapis.com",
        "release-assets.githubusercontent.com",
        "objects.githubusercontent.com",
        "downloads.cursor.com",
    }
)


@dataclass(frozen=True)
class HeavyArtifact:
    drv_path: str
    out_path: str
    name: str
    hash_algo: str
    urls: tuple[str, ...]


def is_heavy_url(url: str) -> bool:
    parsed = urlparse(url)
    if parsed.scheme not in ("http", "https"):
        return False
    host = (parsed.hostname or "").lower()
    if host in HEAVY_EXACT_HOSTS:
        return True
    return host == "github.com" and "/releases/download/" in parsed.path


def is_candidate_drv(path: str) -> bool:
    return path.endswith(HEAVY_DRV_SUFFIXES)


def extract_heavy_artifacts(
    drv_data: dict[str, dict],
    exists_fn=os.path.exists,
) -> list[HeavyArtifact]:
    artifacts: list[HeavyArtifact] = []
    for drv_path, info in drv_data.items():
        outputs = info.get("outputs") or {}
        out = outputs.get("out") or {}
        out_path = out.get("path")
        hash_algo = out.get("hashAlgo")
        method = out.get("method", "flat")
        if not out_path or method != "flat" or hash_algo not in SUPPORTED_HASH_ALGOS:
            continue
        if exists_fn(out_path):
            continue

        env = info.get("env") or {}
        name = env.get("name")
        raw_urls = env.get("urls") or env.get("url") or ""
        urls = tuple(u for u in raw_urls.split() if is_heavy_url(u))
        if not name or not urls:
            continue

        artifacts.append(
            HeavyArtifact(
                drv_path=drv_path,
                out_path=out_path,
                name=name,
                hash_algo=hash_algo,
                urls=urls,
            )
        )
    artifacts.sort(key=lambda item: item.name)
    return artifacts


def run_capture(cmd: list[str], timeout: int = 300) -> str:
    proc = subprocess.run(cmd, check=True, text=True, capture_output=True, timeout=timeout)
    return proc.stdout.strip()


def resolve_root_drvs(flake_dir: str, attr: str, full: bool) -> list[str]:
    if full:
        return [
            run_capture(
                [
                    "nix",
                    "eval",
                    "--raw",
                    f"{flake_dir}#{attr}.drvPath",
                ]
            )
        ]
    raw = run_capture(
        [
            "nix",
            "eval",
            "--json",
            "--apply",
            "map (p: p.drvPath)",
            f"{flake_dir}#legacyPackages.x86_64-linux.prefetchTargets",
        ]
    )
    return json.loads(raw)


def find_missing_heavy_artifacts(flake_dir: str, attr: str, full: bool = False) -> list[HeavyArtifact]:
    root_drvs = resolve_root_drvs(flake_dir, attr, full)
    if not root_drvs:
        return []
    requisites = run_capture(["nix-store", "--query", "--requisites", *root_drvs]).splitlines()
    candidates = sorted({path for path in requisites if is_candidate_drv(path)})
    if not candidates:
        return []

    raw_json = run_capture(["nix", "derivation", "show", *candidates])
    data = json.loads(raw_json)
    drv_map = data["derivations"] if isinstance(data.get("derivations"), dict) else data
    return extract_heavy_artifacts(drv_map)


def prefetch_artifact(artifact: HeavyArtifact, connections: int) -> bool:
    tmpdir = Path(tempfile.mkdtemp(prefix="nix-prefetch-heavy-"))
    try:
        dest = tmpdir / artifact.name
        downloaded = False
        for url in artifact.urls:
            print(f"[prefetch-heavy] {artifact.name} <- {url}", flush=True)
            cmd = [
                "aria2c",
                "--file-allocation=none",
                "--allow-overwrite=true",
                "--auto-file-renaming=false",
                f"--max-connection-per-server={connections}",
                f"--split={connections}",
                "--min-split-size=1M",
                "--connect-timeout=15",
                "--timeout=30",
                "--max-tries=3",
                "--retry-wait=2",
                "--console-log-level=warn",
                "--summary-interval=10",
                "--dir",
                str(tmpdir),
                "--out",
                artifact.name,
                url,
            ]
            res = subprocess.run(cmd, check=False, timeout=600)
            if res.returncode == 0 and dest.is_file():
                downloaded = True
                break
            print(
                f"[prefetch-heavy] aria2c failed ({res.returncode}) for {url}; trying next or falling back to Nix",
                file=sys.stderr,
                flush=True,
            )

        if not downloaded:
            return False

        added_path = run_capture(
            [
                "nix",
                "store",
                "add",
                "--mode",
                "flat",
                "--hash-algo",
                artifact.hash_algo,
                "--name",
                artifact.name,
                str(dest),
            ]
        )
        if added_path == artifact.out_path:
            print(f"[prefetch-heavy] stored {added_path}", flush=True)
            return True

        print(
            f"[prefetch-heavy] hash mismatch for {artifact.name}: expected {artifact.out_path}, got {added_path}; Nix will refetch",
            file=sys.stderr,
            flush=True,
        )
        return False
    except (OSError, subprocess.SubprocessError, ValueError) as exc:
        print(f"[prefetch-heavy] skipped {artifact.name}: {exc}", file=sys.stderr, flush=True)
        return False
    finally:
        shutil.rmtree(tmpdir, ignore_errors=True)


def default_stamp_path() -> Path:
    cache_home = Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache"))
    return cache_home / "nixos-config" / "prefetch-heavy.stamp"


def compute_input_fingerprint(flake_dir: Path) -> str:
    digest = hashlib.sha256()
    files: list[Path] = []
    for name in ("flake.lock", "flake.nix"):
        path = flake_dir / name
        if path.is_file():
            files.append(path)
    pkgs_dir = flake_dir / "pkgs"
    if pkgs_dir.is_dir():
        files.extend(sorted(p for p in pkgs_dir.rglob("*.nix") if p.is_file()))
    for path in files:
        rel = path.relative_to(flake_dir).as_posix().encode("utf-8")
        digest.update(rel)
        digest.update(b"\0")
        digest.update(path.read_bytes())
        digest.update(b"\0")
    return digest.hexdigest()


def read_stamp(stamp_path: Path) -> str | None:
    try:
        return stamp_path.read_text(encoding="utf-8").strip()
    except OSError:
        return None


def write_stamp(stamp_path: Path, value: str) -> None:
    try:
        stamp_path.parent.mkdir(parents=True, exist_ok=True)
        stamp_path.write_text(value + "\n", encoding="utf-8")
    except OSError:
        pass


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Prefetch large missing fixed-output fetchurl artifacts with aria2c."
    )
    parser.add_argument(
        "--flake",
        default="/home/lilya/nixos-config",
        help="Path to the NixOS flake directory.",
    )
    parser.add_argument(
        "--attr",
        default="nixosConfigurations.nixos.config.system.build.toplevel",
        help="Flake attribute whose closure to inspect when --full is set.",
    )
    parser.add_argument(
        "--full",
        action="store_true",
        help="Inspect the full NixOS system closure instead of legacyPackages.prefetchTargets.",
    )
    parser.add_argument(
        "--connections",
        type=int,
        default=8,
        help="aria2c connections/splits per file (default: 8).",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="List missing heavy artifacts without downloading.",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="Ignore the input fingerprint stamp and re-inspect prefetchTargets.",
    )
    parser.add_argument(
        "--stamp-file",
        type=Path,
        default=None,
        help="Override path for the cached input fingerprint stamp.",
    )
    args = parser.parse_args(argv)

    use_stamp = not args.full and not args.dry_run
    stamp_path = args.stamp_file or default_stamp_path()
    fingerprint: str | None = None
    if use_stamp:
        fingerprint = compute_input_fingerprint(Path(args.flake))
        if not args.force and read_stamp(stamp_path) == fingerprint:
            return 0

    print("[prefetch-heavy] checking heavy downloads...", file=sys.stderr, flush=True)
    try:
        artifacts = find_missing_heavy_artifacts(args.flake, args.attr, full=args.full)
    except (OSError, subprocess.SubprocessError, ValueError) as exc:
        print(f"[prefetch-heavy] unable to inspect closure: {exc}", file=sys.stderr)
        return 0

    if not artifacts:
        if use_stamp and fingerprint:
            write_stamp(stamp_path, fingerprint)
        return 0

    if args.dry_run:
        for item in artifacts:
            print(f"{item.name}\t{item.out_path}\t{item.urls[0]}")
        return 0

    all_ok = True
    for item in artifacts:
        if not prefetch_artifact(item, args.connections):
            all_ok = False
    if use_stamp and fingerprint and all_ok:
        write_stamp(stamp_path, fingerprint)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
