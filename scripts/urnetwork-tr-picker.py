#!/usr/bin/env python3
from __future__ import annotations

import argparse
import base64
import datetime as dt
import fcntl
import grp
import hashlib
import json
import os
import re
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

import yaml

API_BASE = "https://api.bringyour.com"
DEFAULT_API_KEY_FILE = "/run/agenix/urnetwork-api-key"
DEFAULT_PROVIDER_FILE = "/var/lib/urnetwork-tr/provider.yaml"
DEFAULT_STATE_FILE = "/var/lib/urnetwork-tr/state.json"
DEFAULT_LOCK_FILE = "/var/lib/urnetwork-tr/.picker.lock"
DEFAULT_MIHOMO_CONFIG = "/run/mihomo/config.yaml"
DEFAULT_MIHOMO_API = "http://127.0.0.1:9090"
DEFAULT_PROVIDER_NAME = "urnetwork-tr"
DEFAULT_DIALER_PROXY = "Auto"
DEFAULT_GROUP = "urnetwork-tr"
DEFAULT_PHONE_ADB_TCP = "100.121.227.28:5555"
DEFAULT_PHONE_PROVIDER_FILE = (
    "/data/user/0/com.boxproxy.box/files/box/mihomo/proxy_provider/urnetwork-tr.yaml"
)
DEFAULT_PHONE_MIHOMO_PORT = 9090
CREATE_MIN_INTERVAL_SEC = 13.5

GOOGLE_TR_RE = re.compile(
    r"(?:T(?:ü|&uuml;|\\u00fc|u)rkiye|google\.com\.tr|>Turkey<)",
    re.IGNORECASE,
)
YOUTUBE_GL_RE = re.compile(r'"GL":"([A-Z]{2})"')


def log(message: str) -> None:
    ts = dt.datetime.now(dt.UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
    print(f"[{ts}] {message}", flush=True)


def api_request(
    path: str,
    *,
    method: str = "GET",
    token: str | None = None,
    payload: dict | None = None,
    timeout: int = 20,
) -> dict:
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    data = None
    if payload is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        f"{API_BASE}{path}",
        data=data,
        headers=headers,
        method=method,
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        raw = resp.read().decode("utf-8", "replace")
        return json.loads(raw) if raw.strip() else {}


def list_proxies(token: str) -> list[dict]:
    resp = api_request("/network/proxies", token=token)
    return resp.get("clients") or []


def remove_client(token: str, client_id: str) -> None:
    resp = api_request(
        "/network/remove-client",
        method="POST",
        token=token,
        payload={"client_id": client_id},
    )
    err = resp.get("error")
    if err and err.get("message"):
        raise RuntimeError(f"remove-client({client_id}) failed: {err['message']}")


def safe_remove_client(token: str, client_id: str) -> None:
    try:
        remove_client(token, client_id)
    except (urllib.error.URLError, TimeoutError, OSError, ValueError, RuntimeError) as exc:
        log(f"Warning: failed to remove proxy {client_id} ({exc})")


def find_turkey_location_id() -> str:
    resp = api_request("/network/provider-locations")
    for loc in resp.get("locations") or []:
        if (loc.get("country_code") or "").upper() == "TR" and loc.get(
            "location_type"
        ) == "country":
            return loc["location_id"]
    for loc in resp.get("locations") or []:
        if (loc.get("country_code") or "").upper() == "TR":
            return loc["location_id"]
    raise RuntimeError("No active Turkey (TR) location found on URnetwork")


def rank_providers(providers: list[dict]) -> list[dict]:
    return sorted(
        providers,
        key=lambda p: (
            bool(p.get("reputation_failed_names")),
            int(p.get("tier", 999)),
            -int(p.get("estimated_bytes_per_second", 0)),
        ),
    )


def find_turkey_providers(location_id: str, count: int = 50) -> list[dict]:
    resp = api_request(
        "/network/find-providers2",
        method="POST",
        payload={
            "specs": [{"location_id": location_id}],
            "count": count,
            "ip_family": "v4-capable",
        },
    )
    return rank_providers(resp.get("providers") or [])


def build_create_payload(
    candidate_client_id: str,
    tr_location_id: str,
    description: str = "nixos-mihomo-tr",
) -> dict:
    return {
        "description": description,
        "proxy_config": {
            "https_require_auth": True,
            "initial_device_state": {
                "location": {
                    "connect_location_id": {"client_id": candidate_client_id},
                    "country_code": "tr",
                    "country_location_id": tr_location_id,
                }
            },
        },
    }


def create_turkey_proxy(
    token: str,
    candidate_client_id: str,
    tr_location_id: str,
    description: str = "nixos-mihomo-tr",
) -> dict:
    payload = build_create_payload(candidate_client_id, tr_location_id, description)
    return api_request(
        "/network/auth-client",
        method="POST",
        token=token,
        payload=payload,
        timeout=30,
    )


def curl_via_proxy(
    proxy_host: str, proxy_port: int, auth_token: str, url: str, timeout: int = 15
) -> tuple[int, bytes, str]:
    escaped_token = auth_token.replace("\\", "\\\\").replace('"', '\\"')
    config_lines = [
        f'proxy = "https://{proxy_host}:{proxy_port}"',
        f'proxy-user = "{escaped_token}:"',
        f'url = "{url}"',
        f"max-time = {timeout}",
        "silent",
        "show-error",
        "location",
    ]
    res = subprocess.run(
        ["curl", "--config", "-"],
        input=("\n".join(config_lines) + "\n").encode("utf-8"),
        capture_output=True,
        timeout=timeout + 10,
        check=False,
    )
    return res.returncode, res.stdout, res.stderr.decode("utf-8", "replace").strip()


def evaluate_ippure(payload: dict, max_score: int) -> tuple[bool, str]:
    ip = payload.get("ip")
    country = (payload.get("countryCode") or "").upper()
    score = payload.get("fraudScore")
    if not ip:
        return False, "missing ip"
    if country != "TR":
        return False, f"countryCode={country or 'unknown'}"
    if not isinstance(score, (int, float)):
        return False, f"invalid fraudScore={score!r}"
    if score >= max_score:
        return False, f"fraudScore={score} >= {max_score}"
    return True, f"ip={ip} country=TR fraudScore={score}"


def evaluate_google_tr(youtube_html: str, google_html: str) -> tuple[bool, str | None, bool]:
    gl_matches = YOUTUBE_GL_RE.findall(youtube_html)
    yt_gl = gl_matches[0] if gl_matches else None
    google_tr = bool(GOOGLE_TR_RE.search(google_html))
    return (yt_gl == "TR" and google_tr), yt_gl, google_tr


def check_proxy_purity(
    proxy_host: str, proxy_port: int, auth_token: str, max_score: int
) -> tuple[bool, dict]:
    rc, raw_info, err = curl_via_proxy(
        proxy_host, proxy_port, auth_token, "https://my.ippure.com/v1/info", timeout=15
    )
    if rc != 0:
        return False, {"reason": f"ippure curl rc={rc}: {err}"}

    try:
        info = json.loads(raw_info.decode("utf-8", "replace"))
    except json.JSONDecodeError:
        return False, {"reason": "ippure returned non-JSON (likely challenge/error)"}

    ok_ippure, reason_ippure = evaluate_ippure(info, max_score)
    result = {
        "exit_ip": info.get("ip"),
        "country_code": info.get("countryCode"),
        "fraud_score": info.get("fraudScore"),
        "is_residential": info.get("isResidential"),
        "is_broadcast": info.get("isBroadcast"),
        "as_org": info.get("asOrganization"),
    }
    if not ok_ippure:
        result["reason"] = f"ippure rejected: {reason_ippure}"
        return False, result

    rc_yt, raw_yt, err_yt = curl_via_proxy(
        proxy_host, proxy_port, auth_token, "https://www.youtube.com/premium", timeout=15
    )
    if rc_yt != 0:
        result["reason"] = f"youtube curl rc={rc_yt}: {err_yt}"
        return False, result

    rc_g, raw_g, err_g = curl_via_proxy(
        proxy_host, proxy_port, auth_token, "https://www.google.com/?hl=en", timeout=15
    )
    if rc_g != 0:
        result["reason"] = f"google curl rc={rc_g}: {err_g}"
        return False, result

    ok_google, yt_gl, google_tr = evaluate_google_tr(
        raw_yt.decode("utf-8", "replace"),
        raw_g.decode("latin-1", "replace"),
    )
    result["youtube_gl"] = yt_gl
    result["google_tr"] = google_tr
    if not ok_google:
        result["reason"] = f"google rejected: youtube_gl={yt_gl} google_tr={google_tr}"
        return False, result

    return True, result


def proxy_node_name(exit_ip: str) -> str:
    safe_ip = re.sub(r"[^0-9A-Za-z]+", "-", exit_ip).strip("-")
    return f"TR-UR-{safe_ip}"


def build_provider_yaml(
    *,
    exit_ip: str,
    proxy_host: str,
    proxy_port: int,
    auth_token: str,
    dialer_proxy: str,
) -> str:
    basic_auth = base64.b64encode(f"{auth_token}:".encode()).decode("ascii")
    entry = {
        "name": proxy_node_name(exit_ip),
        "type": "http",
        "server": proxy_host,
        "port": int(proxy_port),
        "tls": True,
        "sni": proxy_host,
        "headers": {
            "Proxy-Authorization": f"Basic {basic_auth}",
        },
    }
    if dialer_proxy:
        entry["dialer-proxy"] = dialer_proxy
    return yaml.safe_dump({"proxies": [entry]}, sort_keys=False, allow_unicode=False)


def atomic_write(
    path: Path, content: str, *, mode: int, group_name: str | None = None
) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    gid = -1
    if group_name:
        try:
            gid = grp.getgrnam(group_name).gr_gid
        except KeyError:
            gid = -1
    fd, tmp_name = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.tmp.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(content)
        os.chmod(tmp_name, mode)
        if gid != -1 and os.geteuid() == 0:
            os.chown(tmp_name, -1, gid)
        os.replace(tmp_name, path)
    except Exception:
        if os.path.exists(tmp_name):
            os.unlink(tmp_name)
        raise


def read_mihomo_secret(config_path: Path) -> str | None:
    if not config_path.is_file():
        return None
    with config_path.open("r", encoding="utf-8") as fh:
        doc = yaml.safe_load(fh) or {}
    secret = doc.get("secret")
    return str(secret) if secret else None


def reload_mihomo_provider(
    mihomo_api: str, provider_name: str, config_path: Path
) -> bool:
    headers = {}
    secret = read_mihomo_secret(config_path)
    if secret:
        headers["Authorization"] = f"Bearer {secret}"
    req = urllib.request.Request(
        f"{mihomo_api.rstrip('/')}/providers/proxies/{provider_name}",
        headers=headers,
        method="PUT",
    )
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return 200 <= resp.status < 300
    except (urllib.error.URLError, TimeoutError) as exc:
        log(f"Warning: mihomo provider reload skipped ({exc})")
        return False


def parse_adb_devices(output: str) -> list[str]:
    usb: list[str] = []
    tcp: list[str] = []
    for line in output.splitlines():
        parts = line.strip().split()
        if len(parts) >= 2 and parts[1] == "device":
            serial = parts[0]
            if ":" in serial:
                tcp.append(serial)
            else:
                usb.append(serial)
    return usb + tcp


def adb_env(adb_vendor_keys: str) -> dict[str, str]:
    env = dict(os.environ)
    env["ADB_MDNS"] = "0"
    if adb_vendor_keys:
        env["ADB_VENDOR_KEYS"] = adb_vendor_keys
    return env


def tcp_reachable(addr: str, timeout: float = 1.5) -> bool:
    host, sep, port_str = addr.rpartition(":")
    if not sep or not host:
        return False
    try:
        port = int(port_str)
    except ValueError:
        return False
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return True
    except OSError:
        return False


def has_usb_adb_device(sys_usb_root: Path = Path("/sys/bus/usb/devices")) -> bool:
    if not sys_usb_root.is_dir():
        return False
    for cls_path in sys_usb_root.glob("*/bInterfaceClass"):
        iface_dir = cls_path.parent
        try:
            if (
                cls_path.read_text(encoding="ascii").strip() == "ff"
                and (iface_dir / "bInterfaceSubClass").read_text(encoding="ascii").strip() == "42"
                and (iface_dir / "bInterfaceProtocol").read_text(encoding="ascii").strip() == "01"
            ):
                return True
        except OSError:
            continue
    return False


def resolve_phone_serial(phone_adb_tcp: str, env: dict[str, str]) -> str | None:
    if not shutil.which("adb"):
        return None
    usb_present = has_usb_adb_device()
    tcp_ok = bool(phone_adb_tcp) and tcp_reachable(phone_adb_tcp)
    if not usb_present and not tcp_ok:
        return None
    res = subprocess.run(
        ["adb", "devices"],
        capture_output=True,
        text=True,
        timeout=5,
        env=env,
        check=False,
    )
    serials = parse_adb_devices(res.stdout)
    if serials:
        return serials[0]
    if not tcp_ok:
        return None
    try:
        subprocess.run(
            ["adb", "connect", phone_adb_tcp],
            capture_output=True,
            text=True,
            timeout=4,
            env=env,
            check=False,
        )
        res2 = subprocess.run(
            ["adb", "devices"],
            capture_output=True,
            text=True,
            timeout=5,
            env=env,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return None
    serials = parse_adb_devices(res2.stdout)
    return serials[0] if serials else None


def sync_phone_provider(
    provider_path: Path, args: argparse.Namespace, *, force_reload: bool = False
) -> bool:
    if args.no_phone_sync or not provider_path.is_file():
        return False
    env = adb_env(args.adb_vendor_keys)
    try:
        serial = resolve_phone_serial(args.phone_adb_tcp, env)
        if not serial:
            log("Phone ADB not reachable; skipping phone Box sync")
            return False

        remote_file = args.phone_provider_file
        remote_dir = os.path.dirname(remote_file)
        remote_tmp = f"{remote_file}.tmp"
        q_remote_dir = shlex.quote(remote_dir)
        q_remote_file = shlex.quote(remote_file)
        q_remote_tmp = shlex.quote(remote_tmp)
        local_bytes = provider_path.read_bytes()
        local_sha = hashlib.sha256(local_bytes).hexdigest()

        check_dir = subprocess.run(
            ["adb", "-s", serial, "shell", "-n", f"su -c {shlex.quote(f'test -d {q_remote_dir}')}"],
            capture_output=True,
            timeout=8,
            env=env,
            check=False,
        )
        if check_dir.returncode != 0:
            log(f"Phone Box provider dir missing on {serial}; skipping phone sync")
            return False

        remote_sha_res = subprocess.run(
            [
                "adb",
                "-s",
                serial,
                "shell",
                "-n",
                f"su -c {shlex.quote(f'sha256sum {q_remote_file} 2>/dev/null || true')}",
            ],
            capture_output=True,
            text=True,
            timeout=8,
            env=env,
            check=False,
        )
        remote_sha = (remote_sha_res.stdout.strip().split() or [""])[0]
        if remote_sha == local_sha and not force_reload:
            log(f"Phone Box ({serial}) provider already up to date")
            return True

        push_cmd = (
            f"cat > {q_remote_tmp} && "
            f"owner=$(stat -c %u:%g {q_remote_dir}) && "
            f'chown "$owner" {q_remote_tmp} && '
            f"chmod 600 {q_remote_tmp} && "
            f"mv {q_remote_tmp} {q_remote_file}"
        )
        subprocess.run(
            ["adb", "-s", serial, "shell", f"su -c {shlex.quote(push_cmd)}"],
            input=local_bytes,
            capture_output=True,
            timeout=15,
            check=True,
            env=env,
        )

        fwd = subprocess.run(
            [
                "adb",
                "-s",
                serial,
                "forward",
                "tcp:0",
                f"tcp:{args.phone_mihomo_port}",
            ],
            capture_output=True,
            text=True,
            timeout=8,
            check=True,
            env=env,
        )
        local_port = fwd.stdout.strip().splitlines()[-1].strip()
        try:
            req = urllib.request.Request(
                f"http://127.0.0.1:{local_port}/providers/proxies/{args.provider_name}",
                method="PUT",
            )
            with urllib.request.urlopen(req, timeout=10) as resp:
                ok = 200 <= resp.status < 300
        finally:
            subprocess.run(
                ["adb", "-s", serial, "forward", "--remove", f"tcp:{local_port}"],
                capture_output=True,
                timeout=5,
                env=env,
                check=False,
            )
        log(
            f"Synced provider to phone Box ({serial}) and reloaded "
            f"'{args.provider_name}' (ok={ok})"
        )
        return ok
    except (OSError, subprocess.SubprocessError, urllib.error.URLError, TimeoutError, ValueError) as exc:
        log(f"Warning: phone Box sync skipped ({exc})")
        return False


def publish_selection(
    *,
    client_id: str,
    proxy_host: str,
    proxy_port: int,
    auth_token: str,
    check_info: dict,
    args: argparse.Namespace,
) -> None:
    exit_ip = check_info["exit_ip"]
    yaml_text = build_provider_yaml(
        exit_ip=exit_ip,
        proxy_host=proxy_host,
        proxy_port=proxy_port,
        auth_token=auth_token,
        dialer_proxy=args.dialer_proxy,
    )
    provider_path = Path(args.provider_file)
    changed = True
    if provider_path.is_file():
        try:
            changed = provider_path.read_text(encoding="utf-8") != yaml_text
        except OSError:
            changed = True
    if changed:
        atomic_write(provider_path, yaml_text, mode=0o640, group_name=args.group)
        log(f"Updated provider file {provider_path} with {proxy_node_name(exit_ip)}")

    reloaded = reload_mihomo_provider(
        args.mihomo_api, args.provider_name, Path(args.mihomo_config)
    )
    if reloaded:
        log(f"Reloaded mihomo proxy-provider '{args.provider_name}'")

    sync_phone_provider(provider_path, args)

    state = {
        "client_id": client_id,
        "proxy_name": proxy_node_name(exit_ip),
        "proxy_host": proxy_host,
        "https_proxy_port": proxy_port,
        "exit_ip": exit_ip,
        "country_code": check_info.get("country_code"),
        "fraud_score": check_info.get("fraud_score"),
        "is_residential": check_info.get("is_residential"),
        "as_org": check_info.get("as_org"),
        "youtube_gl": check_info.get("youtube_gl"),
        "google_tr": check_info.get("google_tr"),
        "checked_at": dt.datetime.now(dt.UTC).isoformat(),
    }
    atomic_write(
        Path(args.state_file),
        json.dumps(state, indent=2) + "\n",
        mode=0o644,
        group_name=args.group,
    )


def load_state(state_file: Path) -> dict:
    if not state_file.is_file():
        return {}
    try:
        return json.loads(state_file.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError, ValueError):
        return {}


def extract_proxy_endpoint(client_obj: dict) -> tuple[str, int, str] | None:
    pc = client_obj.get("proxy_client") or client_obj.get("proxy_config_result") or {}
    host = pc.get("proxy_host")
    port = pc.get("https_proxy_port")
    tok = pc.get("auth_token")
    if host and port and tok:
        return str(host), int(port), str(tok)
    return None


def run_picker(args: argparse.Namespace) -> int:
    state_path = Path(args.state_file)
    if args.status:
        state = load_state(state_path)
        if not state:
            print("No URnetwork TR state recorded yet.")
            return 1
        print(json.dumps(state, indent=2, ensure_ascii=False))
        return 0

    if args.sync_phone:
        ok = sync_phone_provider(Path(args.provider_file), args, force_reload=True)
        return 0 if ok else 1

    token = Path(args.api_key_file).read_text(encoding="utf-8").strip()
    if not token:
        raise RuntimeError(f"Empty API key file: {args.api_key_file}")

    existing = list_proxies(token)
    log(f"Found {len(existing)} existing URnetwork hosted proxy client(s)")

    prior_state = load_state(state_path)
    preferred_id = prior_state.get("client_id")
    ordered_existing = sorted(
        existing, key=lambda c: (c.get("client_id") != preferred_id,)
    )

    if not args.force:
        for client in ordered_existing:
            cid = client.get("client_id")
            endpoint = extract_proxy_endpoint(client)
            if not cid or not endpoint:
                continue
            host, port, auth_token = endpoint
            ok, info = check_proxy_purity(host, port, auth_token, args.max_score)
            if ok:
                log(
                    f"Existing proxy {cid} passed: ip={info['exit_ip']} "
                    f"score={info['fraud_score']} yt_gl={info['youtube_gl']} "
                    f"google_tr={info['google_tr']}"
                )
                if args.dry_run:
                    return 0
                for other in existing:
                    other_id = other.get("client_id")
                    if other_id and other_id != cid:
                        log(f"Removing surplus hosted proxy {other_id}")
                        safe_remove_client(token, other_id)
                publish_selection(
                    client_id=cid,
                    proxy_host=host,
                    proxy_port=port,
                    auth_token=auth_token,
                    check_info=info,
                    args=args,
                )
                return 0
            log(f"Existing proxy {cid} failed: {info.get('reason')}")

    if args.dry_run:
        log("Dry-run: no existing proxy passed; would rotate to a new TR provider")
        return 1

    tr_location_id = find_turkey_location_id()
    candidates = find_turkey_providers(tr_location_id, count=50)
    log(f"Fetched {len(candidates)} candidate TR provider(s)")
    if not candidates:
        log("No active TR providers returned by URnetwork")
        return 1

    remaining_old_ids = [cid for client in existing if (cid := client.get("client_id"))]

    def prune_old_proxies() -> None:
        while remaining_old_ids:
            old_id = remaining_old_ids.pop(0)
            log(f"Removing old hosted proxy {old_id}")
            safe_remove_client(token, old_id)

    last_create_ts = 0.0
    for idx, cand in enumerate(candidates, start=1):
        cand_id = cand["client_id"]
        tier = cand.get("tier")
        rep_fail = cand.get("reputation_failed_names")

        elapsed = time.monotonic() - last_create_ts
        if last_create_ts > 0 and elapsed < CREATE_MIN_INTERVAL_SEC:
            time.sleep(CREATE_MIN_INTERVAL_SEC - elapsed)

        log(
            f"[{idx}/{len(candidates)}] Trying TR provider {cand_id} "
            f"(tier={tier}, rep_failed={bool(rep_fail)})"
        )
        last_create_ts = time.monotonic()
        resp = create_turkey_proxy(token, cand_id, tr_location_id)
        err = resp.get("error")
        if err and err.get("client_limit_exceeded"):
            if "minute" in (err.get("message") or "").lower():
                log("Hit per-minute create rate limit; sleeping 65s before retry")
                time.sleep(65)
                last_create_ts = time.monotonic()
                resp = create_turkey_proxy(token, cand_id, tr_location_id)
                err = resp.get("error")
            elif remaining_old_ids:
                log("Hit hosted client slot limit; removing old proxies before retry")
                prune_old_proxies()
                last_create_ts = time.monotonic()
                resp = create_turkey_proxy(token, cand_id, tr_location_id)
                err = resp.get("error")

        if err and err.get("message"):
            log(f"Create failed for {cand_id}: {err['message']}")
            continue

        new_cid = resp.get("client_id")
        endpoint = extract_proxy_endpoint(resp)
        if not new_cid or not endpoint:
            log(f"Create returned incomplete proxy data for {cand_id}")
            if new_cid:
                safe_remove_client(token, new_cid)
            continue

        host, port, auth_token = endpoint
        time.sleep(2.5)
        ok, info = check_proxy_purity(host, port, auth_token, args.max_score)
        if not ok and "curl rc=" in (info.get("reason") or ""):
            time.sleep(3.0)
            ok, info = check_proxy_purity(host, port, auth_token, args.max_score)

        if ok:
            log(
                f"Selected new TR proxy {new_cid} (provider {cand_id}): "
                f"ip={info['exit_ip']} score={info['fraud_score']} "
                f"yt_gl={info['youtube_gl']} google_tr={info['google_tr']}"
            )
            prune_old_proxies()
            publish_selection(
                client_id=new_cid,
                proxy_host=host,
                proxy_port=port,
                auth_token=auth_token,
                check_info=info,
                args=args,
            )
            return 0

        log(f"Candidate {cand_id} (proxy {new_cid}) rejected: {info.get('reason')}")
        safe_remove_client(token, new_cid)

    log("Exhausted all TR candidates without finding a compliant proxy")
    return 1


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Pick a clean URnetwork Turkey proxy and reload mihomo."
    )
    parser.add_argument("--api-key-file", default=DEFAULT_API_KEY_FILE)
    parser.add_argument("--provider-file", default=DEFAULT_PROVIDER_FILE)
    parser.add_argument("--state-file", default=DEFAULT_STATE_FILE)
    parser.add_argument("--lock-file", default=DEFAULT_LOCK_FILE)
    parser.add_argument("--mihomo-config", default=DEFAULT_MIHOMO_CONFIG)
    parser.add_argument("--mihomo-api", default=DEFAULT_MIHOMO_API)
    parser.add_argument("--provider-name", default=DEFAULT_PROVIDER_NAME)
    parser.add_argument("--dialer-proxy", default=DEFAULT_DIALER_PROXY)
    parser.add_argument("--group", default=DEFAULT_GROUP)
    parser.add_argument("--phone-adb-tcp", default=DEFAULT_PHONE_ADB_TCP)
    parser.add_argument("--phone-provider-file", default=DEFAULT_PHONE_PROVIDER_FILE)
    parser.add_argument(
        "--phone-mihomo-port", type=int, default=DEFAULT_PHONE_MIHOMO_PORT
    )
    parser.add_argument("--adb-vendor-keys", default="")
    parser.add_argument("--no-phone-sync", action="store_true")
    parser.add_argument("--sync-phone", action="store_true")
    parser.add_argument("--max-score", type=int, default=50)
    parser.add_argument("--force", action="store_true")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--status", action="store_true")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    if args.status:
        return run_picker(args)

    lock_path = Path(args.lock_file)
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    with lock_path.open("w", encoding="utf-8") as lock_fh:
        try:
            fcntl.flock(lock_fh.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            log("Another urnetwork-tr-picker instance is already running; exiting")
            return 0
        return run_picker(args)


if __name__ == "__main__":
    sys.exit(main())
