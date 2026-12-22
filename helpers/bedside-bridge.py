#!/usr/bin/env python3
"""Read-only bridge for the Omarchy theontho.bedside hardware monitor plugin.

Subcommands:
  sensors  - Query live grouped sensors directly from the local bedside daemon
             over read-only Protocol 4 (frame 'n' -> 'N') and emit JSON.
  fleet    - Poll the local host and every [hosts] entry in bedside's config.toml
             in parallel via `bedside export --since 15s --metrics * --json`.
"""

from __future__ import annotations

import contextlib
import json
import math
import os
import re
import socket
import struct
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from typing import Any

HOST_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")

GROUP_ORDER: list[str] = [
    "cpu",
    "gpu",
    "npu",
    "frequency",
    "soc",
    "memory",
    "drives",
    "battery",
    "fans",
    "board",
    "power",
    "voltage",
    "current",
    "other",
]

GROUP_TITLES: dict[str, str] = {
    "cpu": "CPU",
    "gpu": "GPU",
    "npu": "NPU",
    "frequency": "Core Clocks",
    "soc": "SoC",
    "memory": "Memory",
    "drives": "Drives",
    "battery": "Battery",
    "fans": "Fans",
    "board": "Board & PMIC",
    "power": "Power",
    "voltage": "Voltages",
    "current": "Currents",
    "other": "Other",
}


def find_socket_path() -> str:
    xdg = os.environ.get("XDG_RUNTIME_DIR")
    if xdg:
        cand = os.path.join(xdg, "bedside.sock")
        if os.path.exists(cand):
            return cand
    uid_cand = f"/run/user/{os.getuid()}/bedside.sock"
    if os.path.exists(uid_cand):
        return uid_cand
    with contextlib.suppress(OSError, subprocess.SubprocessError, json.JSONDecodeError, ValueError):
        r = subprocess.run(
            ["bedside", "status", "--json"],
            check=False,
            capture_output=True,
            text=True,
            timeout=2.0,
        )
        if r.stdout.strip():
            doc = json.loads(r.stdout)
            if isinstance(doc, dict) and doc.get("socket"):
                return str(doc["socket"])
    return uid_cand


def recv_exact(sock: socket.socket, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise EOFError("unexpected EOF from bedside daemon")
        buf.extend(chunk)
    return bytes(buf)


def read_frame(sock: socket.socket) -> tuple[str, bytes]:
    (length,) = struct.unpack("<I", recv_exact(sock, 4))
    if length < 1 or length > 16 * 1024 * 1024:
        raise ValueError(f"invalid frame length {length}")
    body = recv_exact(sock, length)
    return chr(body[0]), body[1:]


def parse_sensors_payload(raw: str) -> dict[str, Any]:
    timestamp = 0
    grouped: dict[str, list[dict[str, Any]]] = {}
    in_body = False
    for line in raw.splitlines():
        if not in_body:
            if line == "":
                in_body = True
                continue
            if line.startswith("t="):
                try:
                    timestamp = int(line[2:].strip())
                except ValueError:
                    pass
            continue
        parts = line.split("\t")
        if len(parts) < 4:
            continue
        grp = parts[0].strip().lower() or "other"
        label = parts[1].strip()[:96]
        unit = parts[2].strip()[:16]
        val_str = parts[3].strip()[:64]
        max_val: float | None = None
        if len(parts) >= 5 and parts[4].strip() != "":
            try:
                max_val = float(parts[4].strip())
            except ValueError:
                max_val = None
        num_val: float | None = None
        text_val: str | None = None
        try:
            num_val = float(val_str)
        except ValueError:
            text_val = val_str

        grouped.setdefault(grp, []).append(
            {
                "label": label,
                "unit": unit,
                "num": num_val,
                "text": text_val,
                "max": max_val,
            }
        )

    ordered_keys = [g for g in GROUP_ORDER if g in grouped]
    for g in sorted(grouped.keys()):
        if g not in ordered_keys:
            ordered_keys.append(g)

    groups_out: list[dict[str, Any]] = []
    total_readings = 0
    for gid in ordered_keys:
        readings = grouped[gid][:120]
        total_readings += len(readings)
        temps = [
            float(r["num"])
            for r in readings
            if r["unit"] == "C" and isinstance(r["num"], (int, float))
        ]
        groups_out.append(
            {
                "id": gid,
                "title": GROUP_TITLES.get(gid, gid.title()),
                "count": len(readings),
                "maxTemp": max(temps) if temps else None,
                "readings": readings,
            }
        )

    return {
        "ok": True,
        "t": timestamp,
        "total": total_readings,
        "groups": groups_out,
    }


def cmd_sensors() -> None:
    sock_path = find_socket_path()
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(2.0)
        s.connect(sock_path)
        try:
            s.sendall(struct.pack("<IBI", 5, ord("a"), 4))
            ftype, payload = read_frame(s)
            if ftype != "A":
                msg = payload.decode("utf-8", "replace")
                print(json.dumps({"ok": False, "error": msg, "groups": []}))
                return
            s.sendall(struct.pack("<IB", 1, ord("n")))
            ftype, payload = read_frame(s)
            if ftype != "N":
                msg = payload.decode("utf-8", "replace")
                print(json.dumps({"ok": False, "error": msg, "groups": []}))
                return
            raw = payload.decode("utf-8", "replace")
        finally:
            s.close()
    except (OSError, EOFError, ValueError, struct.error) as exc:
        print(json.dumps({"ok": False, "error": str(exc)[:160], "groups": []}))
        return

    print(json.dumps(parse_sensors_payload(raw), separators=(",", ":")))


def parse_config_hosts_text(text: str) -> list[str]:
    hosts: list[str] = []
    seen: set[str] = set()
    in_hosts = False
    for raw_line in text.splitlines():
        line = raw_line.split("#", 1)[0].strip()
        if not line:
            continue
        if line.startswith("["):
            in_hosts = line == "[hosts]"
            continue
        if not in_hosts or "=" not in line:
            continue
        key = line.split("=", 1)[0].strip().strip("\"'")
        if HOST_RE.match(key) and key not in seen:
            seen.add(key)
            hosts.append(key)
        if len(hosts) >= 32:
            break
    return hosts


def read_config_hosts() -> list[str]:
    cfg_path = os.path.expanduser("~/.config/bedside/config.toml")
    if not os.path.isfile(cfg_path):
        return []
    try:
        with open(cfg_path, "r", encoding="utf-8", errors="replace") as fh:
            return parse_config_hosts_text(fh.read())
    except OSError:
        return []


def pick_latest(rows: list[dict[str, Any]], key: str) -> float | None:
    for r in reversed(rows):
        v = r.get(key)
        if v is not None:
            try:
                f = float(v)
                if math.isfinite(f):
                    return f
            except (TypeError, ValueError):
                pass
    return None


def summarize_export(doc: dict[str, Any], key_name: str, is_local: bool) -> dict[str, Any]:
    rows: list[dict[str, Any]] = doc.get("rows") or []
    if not rows:
        return {
            "key": key_name,
            "displayName": key_name or doc.get("host") or "local",
            "host": doc.get("host") or key_name,
            "isLocal": is_local,
            "online": False,
            "error": "no samples",
        }

    series_names: set[str] = {
        str(s.get("name"))
        for s in (doc.get("series") or [])
        if isinstance(s, dict) and s.get("name")
    }
    for k in rows[-1]:
        if k not in ("time", "unix"):
            series_names.add(k)

    cpu = pick_latest(rows, "cpu")
    t_cpu = pick_latest(rows, "t.cpu")
    load1 = pick_latest(rows, "load1")
    core_count = sum(1 for k in series_names if re.match(r"^c\.\d+$", k))

    mem_total = pick_latest(rows, "mem.total")
    mem_used = pick_latest(rows, "mem.used")
    mem_avail = pick_latest(rows, "mem.avail")
    if mem_used is None and mem_total is not None and mem_avail is not None:
        mem_used = max(0.0, mem_total - mem_avail)
    mem_pct = (
        (mem_used / mem_total * 100.0)
        if (mem_total and mem_total > 0 and mem_used is not None)
        else None
    )

    gpu_prefixes = sorted(
        {
            m.group(1)
            for k in series_names
            for m in [re.match(r"^([gaiqmv]\d+)\.(u|t|pw|mem|vram)$", k)]
            if m
        }
    )
    gpu_u: float | None = None
    gpu_t: float | None = None
    gpu_pw: float | None = None
    total_gpu_pw = 0.0
    has_gpu_pw = False
    for gp in gpu_prefixes:
        pw = pick_latest(rows, f"{gp}.pw")
        if pw is not None:
            total_gpu_pw += pw
            has_gpu_pw = True
        if gpu_u is None and gpu_t is None:
            gpu_u = pick_latest(rows, f"{gp}.u")
            gpu_t = pick_latest(rows, f"{gp}.t")
            gpu_pw = pw

    npu_u = pick_latest(rows, "npu.u")
    npu_t = pick_latest(rows, "t.npu")

    p_sys = pick_latest(rows, "p.sys")
    p_mod = pick_latest(rows, "p.module")
    p_psys = pick_latest(rows, "p.psys")
    p_pkg = pick_latest(rows, "p.pkg")
    batt_w = pick_latest(rows, "batt.w")
    batt_pct = pick_latest(rows, "batt")
    ac = pick_latest(rows, "ac")
    charging = batt_w is not None and batt_w > 0.2

    watts: float | None = None
    if p_sys is not None:
        watts = p_sys
    elif p_mod is not None:
        watts = p_mod
    elif p_psys is not None:
        watts = p_psys
    elif p_pkg is not None and has_gpu_pw:
        watts = p_pkg + total_gpu_pw
    elif p_pkg is not None:
        watts = p_pkg
    elif batt_w is not None:
        watts = abs(batt_w)
    elif has_gpu_pw:
        watts = total_gpu_pw

    disk_r = sum(pick_latest(rows, k) or 0.0 for k in series_names if re.match(r"^d\.[^.]+\.r$", k))
    disk_w = sum(pick_latest(rows, k) or 0.0 for k in series_names if re.match(r"^d\.[^.]+\.w$", k))
    net_rx = sum(
        pick_latest(rows, k) or 0.0
        for k in series_names
        if re.match(r"^n\.([^.]+)\.rx$", k) and not k.startswith(("n.tailscale", "n.wg"))
    )
    net_tx = sum(
        pick_latest(rows, k) or 0.0
        for k in series_names
        if re.match(r"^n\.([^.]+)\.tx$", k) and not k.startswith(("n.tailscale", "n.wg"))
    )

    temps = [x for x in (t_cpu, gpu_t, npu_t, pick_latest(rows, "t.board")) if x is not None]
    hot_temp = max(temps) if temps else None

    return {
        "key": key_name,
        "displayName": key_name or doc.get("host") or "local",
        "host": doc.get("host") or key_name,
        "isLocal": is_local,
        "online": True,
        "error": "",
        "cpu": cpu,
        "temp": t_cpu,
        "hotTemp": hot_temp,
        "load1": load1,
        "cores": core_count,
        "memUsed": mem_used,
        "memTotal": mem_total,
        "memPct": mem_pct,
        "gpuUsage": gpu_u,
        "gpuTemp": gpu_t,
        "gpuPower": gpu_pw,
        "npuUsage": npu_u,
        "npuTemp": npu_t,
        "watts": watts,
        "charging": charging,
        "battPct": batt_pct,
        "onAc": (ac >= 0.5) if ac is not None else None,
        "diskR": disk_r,
        "diskW": disk_w,
        "netRx": net_rx,
        "netTx": net_tx,
    }


def poll_host(target: tuple[str, bool]) -> dict[str, Any]:
    key_name, is_local = target
    cmd = ["bedside", "export"]
    if not is_local:
        cmd.extend(["--host", key_name])
    cmd.extend(["--since", "15s", "--metrics", "*", "--json"])
    try:
        r = subprocess.run(cmd, check=False, capture_output=True, text=True, timeout=3.0)
        if r.returncode != 0 or not r.stdout.strip():
            err = (r.stderr or "unreachable").strip().splitlines()
            return {
                "key": key_name,
                "displayName": key_name or "local",
                "host": key_name or "local",
                "isLocal": is_local,
                "online": False,
                "error": (err[-1] if err else "unreachable")[:96],
            }
        doc = json.loads(r.stdout)
        if not isinstance(doc, dict):
            return {
                "key": key_name,
                "displayName": key_name or "local",
                "host": key_name or "local",
                "isLocal": is_local,
                "online": False,
                "error": "invalid JSON",
            }
        return summarize_export(doc, key_name, is_local)
    except subprocess.TimeoutExpired:
        return {
            "key": key_name,
            "displayName": key_name or "local",
            "host": key_name or "local",
            "isLocal": is_local,
            "online": False,
            "error": "timeout",
        }
    except (OSError, subprocess.SubprocessError, json.JSONDecodeError, ValueError) as exc:
        return {
            "key": key_name,
            "displayName": key_name or "local",
            "host": key_name or "local",
            "isLocal": is_local,
            "online": False,
            "error": str(exc)[:96],
        }


def cmd_fleet() -> None:
    local_name = ""
    with contextlib.suppress(OSError, subprocess.SubprocessError, json.JSONDecodeError, ValueError):
        r = subprocess.run(
            ["bedside", "status", "--json"],
            check=False,
            capture_output=True,
            text=True,
            timeout=1.5,
        )
        if r.stdout.strip():
            st = json.loads(r.stdout)
            if isinstance(st, dict):
                info = st.get("info")
                if isinstance(info, dict):
                    local_name = str(info.get("host") or "").strip()

    cfg_hosts = read_config_hosts()
    targets: list[tuple[str, bool]] = [("", True)]
    for h in cfg_hosts:
        if local_name and h.lower() == local_name.lower():
            continue
        targets.append((h, False))

    with ThreadPoolExecutor(max_workers=min(8, max(1, len(targets)))) as ex:
        results = list(ex.map(poll_host, targets))

    online_hosts = [h for h in results if h.get("online")]
    total_watts = sum(
        float(h["watts"])
        for h in online_hosts
        if isinstance(h.get("watts"), (int, float)) and not h.get("charging")
    )
    has_watts = any(isinstance(h.get("watts"), (int, float)) for h in online_hosts)

    print(
        json.dumps(
            {
                "ok": True,
                "onlineCount": len(online_hosts),
                "totalCount": len(results),
                "totalWatts": round(total_watts, 1) if has_watts else None,
                "hosts": results,
            },
            separators=(",", ":"),
        )
    )


def main() -> None:
    if len(sys.argv) < 2:
        print(json.dumps({"ok": False, "error": "usage: bedside-bridge.py sensors|fleet"}))
        sys.exit(2)
    cmd = sys.argv[1]
    if cmd == "sensors":
        cmd_sensors()
    elif cmd == "fleet":
        cmd_fleet()
    else:
        print(json.dumps({"ok": False, "error": f"unknown command: {cmd}"}))
        sys.exit(2)


if __name__ == "__main__":
    main()
