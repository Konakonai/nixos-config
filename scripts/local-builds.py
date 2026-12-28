#!/usr/bin/env python3
import argparse
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

TOPLEVEL = ".#nixosConfigurations.nixos.config.system.build.toplevel"

EXPECTED_LOCAL_BUILDS = [
    (r"fcitx5-rime-", "nononix", "rime-ice dictionary baked into fcitx5-rime (modules/desktop/fcitx5.nix)"),
    (r"claude-desktop-", "nononix", "sandbox and node-pty rpath fixes (modules/user/ai.nix)"),
    (r"noctalia-\d", "nononix", "inputs.nixpkgs.follows shares Qt with the system, so noctalia.cachix hashes never match"),
    (r"stb-unstable-", "nononix", "noctalia build input, rebuilt with the followed nixpkgs"),
    (
        (
            r"(alma|antigravity|codex-desktop|computer-use-linux|gemini-api|nectarlink|noctalia-mihomo-control|opencli|"
            r"pi|wiiu-downloader|wlroots-bridge|watchbound)(-[a-z0-9-]+?)?-\d"
        ),
        "nononix",
        "own packages under pkgs/ or flake inputs, listed in flake.nix ciPrebuild",
    ),
    (
        r"(mcomix|mupdf|python3\.\d+-(clang|pymupdf))-\d",
        "nononix",
        "pkgs/mcomix.nix: mupdf 1.28.5 fails to generate its bindings with clang 22 and 23, so it gets clang 21",
    ),
    (r"colloid-icon-theme-", "local", "pkgs/colloid-icon-theme.nix adds the fcitx-rime tray icon; file copy only"),
    (
        r"(genryumin|jetbrains-maple-mono|grub-theme-touhou-project|plymouth-theme-touhou-logo|spicetify-catppuccin)",
        "local",
        "font/theme packages from pkgs/ that only unpack files",
    ),
    (
        r"(antigravity-cli|claude-code|nvidia-x11|nvidia-settings|obsidian|steam-unwrapped|zoom|unrar|vista-fonts(-chs)?|zen-beta-bin-unwrapped)-",
        "local",
        "unfree or flake-only binaries: Hydra does not build them and they must not go to the public nononix",
    ),
]


def strip_store_hash(path: str) -> str:
    name = path.rsplit("/", 1)[-1]
    name = re.sub(r"^[a-z0-9]{32}-", "", name)
    return name.removesuffix(".drv")


def parse_dry_run(output: str) -> list[str]:
    drvs = []
    collecting = False
    for line in output.splitlines():
        if "will be built" in line:
            collecting = True
            continue
        if collecting:
            stripped = line.strip()
            if stripped.endswith(".drv"):
                drvs.append(stripped)
            elif stripped:
                collecting = False
    return drvs


def is_real_build(drv: dict) -> bool:
    env = drv.get("env", {})
    if env.get("preferLocalBuild") == "1" or env.get("allowSubstitutes") in ("", "0"):
        return False
    if "outputHash" in env or any("hash" in o or "method" in o for o in drv.get("outputs", {}).values()):
        return False
    return "src" in env or "srcs" in env


def classify(names: list[str], expected=EXPECTED_LOCAL_BUILDS):
    matched: dict[str, list[str]] = {}
    unexpected = []
    for name in sorted(set(names)):
        for pattern, cache, reason in expected:
            if re.match(pattern, name):
                matched.setdefault(f"{pattern}\t{cache}\t{reason}", []).append(name)
                break
        else:
            unexpected.append(name)
    unused = [p for p, c, r in expected if c == "local" and f"{p}\t{c}\t{r}" not in matched]
    return matched, unexpected, unused


def real_builds(store: str, drvs: list[str]) -> list[str]:
    names = []
    for i in range(0, len(drvs), 300):
        out = subprocess.run(
            ["nix", "derivation", "show", "--store", store, *drvs[i : i + 300]],
            check=True,
            capture_output=True,
            text=True,
            timeout=120,
        ).stdout
        data = json.loads(out)
        data = data.get("derivations", data)
        names.extend(strip_store_hash(p) for p, d in data.items() if is_real_build(d))
    return names


def dry_run(repo: Path, store_root: Path) -> tuple[str, list[str]]:
    store = f"local?root={store_root}"
    proc = subprocess.run(
        ["nix", "build", TOPLEVEL, "--dry-run", "--store", store],
        cwd=repo,
        check=False,
        capture_output=True,
        text=True,
        timeout=600,
    )
    if proc.returncode != 0:
        sys.stderr.write(proc.stderr)
        raise SystemExit(proc.returncode)
    return store, parse_dry_run(proc.stderr)


def report(matched, unexpected, unused) -> int:
    for key, names in matched.items():
        _, cache, reason = key.split("\t")
        flag = "MISS " if cache == "nononix" else "local"
        print(f"{flag} {', '.join(names)}\n      {reason}")
    for pattern in unused:
        print(f"stale allowlist entry (nothing matched): {pattern}")
    for name in unexpected:
        print(f"UNEXPECTED local build: {name}")
    if any(k.split("\t")[1] == "nononix" for k in matched):
        print("MISS = should come from nononix; CI has not pushed this lock (run `upgrade`, not a local update-pins)")
    return 1 if unexpected else 0


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description="List what the system would compile locally (empty store + configured substituters) "
        "and fail on anything outside the reviewed allowlist."
    )
    parser.add_argument("repo", nargs="?", default=".")
    args = parser.parse_args(argv)
    with tempfile.TemporaryDirectory(prefix="local-builds-") as tmp:
        try:
            store, drvs = dry_run(Path(args.repo), Path(tmp))
            names = real_builds(store, drvs)
        finally:
            subprocess.run(["chmod", "-R", "u+w", tmp], check=False)
    return report(*classify(names))


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
