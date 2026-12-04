#!/usr/bin/env python3
"""Validate nukkit.yml and exercise bedrock_host.py over ABI v1 frames."""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
REPO_ROOT = HERE.parents[2]
sys.path.insert(0, str(REPO_ROOT / "tools" / "hosts" / "bedrock_plugin_bridge"))

import bedrock_host as bh  # noqa: E402

CLASS_RE = re.compile(r"^[a-z_][a-z0-9_]*(\.[a-z_][a-z0-9_]*)*\.[A-Z][A-Za-z0-9_]*$")
SEMVER_RE = re.compile(r"^\d+\.\d+\.\d+$")


def parse_and_validate_nukkit_yml(path: Path) -> dict[str, Any]:
    meta: dict[str, Any] = {}
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        assert ":" in line, f"invalid YAML line: {line!r}"
        key, val = line.split(":", 1)
        key, val = key.strip(), val.strip()
        if val.startswith("[") and val.endswith("]"):
            meta[key] = json.loads(val)
        elif (val.startswith('"') and val.endswith('"')) or (val.startswith("'") and val.endswith("'")):
            meta[key] = val[1:-1]
        else:
            meta[key] = val

    assert meta.get("name") == "LwNukkitSample", f"unexpected name: {meta.get('name')!r}"
    assert isinstance(meta.get("version"), str) and SEMVER_RE.match(meta["version"]), f"invalid version: {meta.get('version')!r}"
    api = meta.get("api")
    assert isinstance(api, list) and "1.0.14" in api, f"expected api containing '1.0.14', got {api!r}"
    assert all(isinstance(v, str) and SEMVER_RE.match(v) for v in api), f"invalid api entries: {api!r}"
    main_cls = meta.get("main")
    assert main_cls == "dev.livingworld.sample.LwNukkitSample" and CLASS_RE.match(main_cls), f"invalid main: {main_cls!r}"
    return meta


def rpc(host: bh.BedrockPluginHost, msg_type: str, body: dict[str, Any], seq: int) -> dict[str, Any]:
    wire_req = bh.encode_envelope(msg_type, body, seq=seq)
    resp_type, resp_body = host.handle_envelope(bh.decode_envelope(wire_req))
    wire_resp = bh.encode_envelope(resp_type, resp_body, seq=seq)
    env = bh.decode_envelope(wire_resp)
    assert env["abi"] == bh.LW_EXT_ABI_VERSION and env["seq"] == seq
    return env


def run_session() -> int:
    meta = parse_and_validate_nukkit_yml(HERE / "nukkit.yml")
    seen_events: list[str] = []

    def on_event(ev: dict[str, Any]) -> dict[str, Any]:
        seen_events.append(ev["native_event"])
        if ev["data"].get("blocked"):
            ev["cancelled"] = True
        return ev

    host = bh.BedrockPluginHost(default_provider="nukkit")
    host.register_plugin(bh.BedrockPluginRecord(
        plugin_id=meta["name"],
        provider="nukkit",
        version=meta["version"],
        api_version=meta["api"][0],
        commands={"lwinfo": "lwnukkit.info"},
        event_handler=on_event,
    ))

    # 1. hello
    hello = rpc(host, "hello", {"provider": "nukkit"}, 1)
    assert hello["body"]["provider"] == "nukkit" and hello["body"]["provider_id"] == bh.PROVIDER_IDS["nukkit"]
    assert hello["body"]["state"] == bh.LW_EXT_STATE_READY

    # 2. onLoad & onEnable
    load = rpc(host, "lifecycle", {"plugin_id": meta["name"], "action": "load"}, 2)
    assert load["body"]["ok"] is True and load["body"]["hook"] == "onLoad" and load["body"]["state"] == "loaded"
    enable = rpc(host, "lifecycle", {"plugin_id": meta["name"], "action": "enable"}, 3)
    assert enable["body"]["ok"] is True and enable["body"]["hook"] == "onEnable" and enable["body"]["state"] == "enabled"

    # 3. PlayerJoinEvent dispatch
    ev = rpc(host, "event_dispatch", {"event": "player_join", "payload": {"player": "Alex", "blocked": False}}, 4)
    assert ev["type"] == "event_result" and ev["body"]["cancelled"] is False
    assert ev["body"]["dispatched"][0]["native_event"] == "cn.nukkit.event.player.PlayerJoinEvent"
    assert "cn.nukkit.event.player.PlayerJoinEvent" in seen_events

    # 4. discover, heartbeat, and onDisable
    disc = rpc(host, "discover", {}, 5)
    assert any(p["id"] == meta["name"] and p["state"] == "enabled" for p in disc["body"]["plugins"])
    hb = rpc(host, "heartbeat", {}, 6)
    assert hb["body"]["ok"] is True and hb["body"]["plugins"] == 1
    dis = rpc(host, "lifecycle", {"plugin_id": meta["name"], "action": "disable"}, 7)
    assert dis["body"]["ok"] is True and dis["body"]["hook"] == "onDisable" and dis["body"]["state"] == "disabled"
    assert host.plugins[meta["name"]].hooks_called == ["onLoad", "onEnable", "onDisable"]

    print("PASS: nukkit_sample_plugin (nukkit.yml, ABI v1, hello, onLoad, onEnable, PlayerJoinEvent, onDisable)")
    return 0


if __name__ == "__main__":
    raise SystemExit(run_session())
