#!/usr/bin/env python3
"""Unit tests for helpers/bedside-bridge.py."""

from __future__ import annotations

import importlib.util
from pathlib import Path
from typing import Any

BRIDGE_PATH = Path(__file__).resolve().parent.parent / "helpers" / "bedside-bridge.py"
spec = importlib.util.spec_from_file_location("bedside_bridge", BRIDGE_PATH)
assert spec is not None and spec.loader is not None
bridge: Any = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)


def test_parse_sensors_payload() -> None:
    raw = (
        "t=1797920796\n"
        "\n"
        "board\tPMIC Main\tC\t37.00\n"
        "cpu\tP-core 9\tC\t43.20\n"
        "frequency\tP-core 9\tMHz\t3628\n"
        "battery\tState\t\tdischarging\n"
        "drives\tnvme0 Composite\tC\t27.85\t87.85\n"
    )
    res = bridge.parse_sensors_payload(raw)
    assert res["ok"] is True
    assert res["t"] == 1797920796
    assert res["total"] == 5
    ids = [g["id"] for g in res["groups"]]
    assert ids == ["cpu", "frequency", "drives", "battery", "board"]
    assert res["groups"][0]["maxTemp"] == 43.2
    assert res["groups"][2]["readings"][0]["max"] == 87.85
    assert res["groups"][3]["readings"][0]["text"] == "discharging"


def test_parse_config_hosts_text() -> None:
    toml = (
        "[api]\n"
        "auth = \"required\"\n"
        "[hosts]\n"
        "gpu-box = \"100.86.204.19:7777\"\n"
        "nas = { addr = \"100.109.19.22:7777\" }\n"
        "\"bad;rm -rf /\" = \"1.2.3.4:7777\"\n"
        "# commented = \"1.2.3.4:7777\"\n"
        "[budget]\n"
        "total = \"256M\"\n"
    )
    assert bridge.parse_config_hosts_text(toml) == ["gpu-box", "nas"]


def test_summarize_export() -> None:
    doc = {
        "host": "gpu-box",
        "series": [{"name": "cpu"}, {"name": "g0.u"}, {"name": "g0.pw"}],
        "rows": [
            {
                "unix": 1797920796,
                "cpu": 42.5,
                "t.cpu": 68,
                "mem.total": 64000,
                "mem.used": 32000,
                "p.pkg": 75,
                "g0.u": 90,
                "g0.t": 72,
                "g0.pw": 250,
                "d.nvme0n1.r": 1200,
                "d.nvme0n1.w": 800,
                "n.eth0.rx": 500,
                "n.eth0.tx": 100,
                "n.tailscale0.rx": 9999,
            }
        ],
    }
    res = bridge.summarize_export(doc, "gpu-box", False)
    assert res["online"] is True
    assert res["cpu"] == 42.5
    assert res["memPct"] == 50.0
    assert res["watts"] == 325.0
    assert res["hotTemp"] == 72.0
    assert res["netRx"] == 500.0


if __name__ == "__main__":
    test_parse_sensors_payload()
    test_parse_config_hosts_text()
    test_summarize_export()
    print("All bedside-bridge.py tests passed!")
