#!/usr/bin/env python3
"""M5 Endstone sample plugin validator & ABI v1 frame session demo (stdlib only)."""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
REPO_ROOT = HERE.parents[2]
sys.path.insert(0, str(REPO_ROOT / "tools" / "hosts" / "endstone_bridge"))

import endstone_host as eh  # noqa: E402


def load_and_validate_meta(meta_path: Path) -> dict[str, Any]:
    meta = json.loads(meta_path.read_text(encoding="utf-8"))
    assert isinstance(meta, dict), "plugin_meta.json root must be an object"
    for key in ("name", "version", "api_version", "runtime", "description"):
        assert isinstance(meta.get(key), str) and meta[key].strip(), f"invalid {key}"
    assert meta.get("abi_version") == eh.LW_EXT_ABI_VERSION, "abi_version must be 1"
    assert meta.get("host_kind") == eh.HOST_KIND_ENDSTONE, "host_kind must be 7"
    assert meta.get("runtime") == "endstone-python", "runtime must be endstone-python"
    events = meta.get("events")
    commands = meta.get("commands")
    assert isinstance(events, list) and "PlayerJoinEvent" in events, "missing PlayerJoinEvent"
    assert isinstance(commands, list) and "welcome" in commands, "missing welcome command"
    return meta


class SampleWelcomePlugin(eh.EndstonePlugin):
    def __init__(self, meta: dict[str, Any]) -> None:
        super().__init__()
        self.name = meta["name"]
        self.version = meta["version"]
        self.api_version = meta["api_version"]
        self.seen_players: list[str] = []

    def on_load(self, host: eh.EndstoneHost) -> None:
        super().on_load(host)
        host.emit_host_action("log", {"plugin": self.name, "stage": "load"})

    def on_enable(self, host: eh.EndstoneHost) -> None:
        super().on_enable(host)
        host.subscribe_event(self.name, "PlayerJoinEvent", self._on_join)
        host.register_command(self.name, "welcome", self._on_welcome)
        host.emit_host_action("log", {"plugin": self.name, "stage": "enable"})

    def on_disable(self, host: eh.EndstoneHost) -> None:
        super().on_disable(host)
        host.emit_host_action("log", {"plugin": self.name, "stage": "disable"})

    def _on_join(self, data: dict[str, Any]) -> dict[str, Any]:
        player = str(data.get("player", "unknown"))
        if data.get("blocked"):
            return {"cancelled": True}
        self.seen_players.append(player)
        return {"cancelled": False}

    def _on_welcome(self, sender: str, args: list[str]) -> dict[str, Any]:
        target = args[0] if args else sender
        return {"reply": f"Welcome to LivingWorld, {target}! (from {sender})"}


def send_frame(host: eh.EndstoneHost, seq: int, msg_type: str, body: dict[str, Any]) -> dict[str, Any]:
    raw_req = eh.encode_envelope(msg_type, body, seq=seq)
    raw_resp = host.process_frame(raw_req)
    resp = eh.decode_envelope(raw_resp)
    assert resp["abi"] == eh.LW_EXT_ABI_VERSION
    assert resp["seq"] == seq
    return resp


def main() -> int:
    meta = load_and_validate_meta(HERE / "plugin_meta.json")
    host = eh.EndstoneHost(host_id=7, clock_ms=lambda: 1000)
    plugin = SampleWelcomePlugin(meta)
    host.register_plugin(plugin)

    r1 = send_frame(host, 1, "hello", {})
    assert r1["type"] == "hello" and r1["body"]["host_kind"] == eh.HOST_KIND_ENDSTONE

    r2 = send_frame(host, 2, "lifecycle", {"op": "load", "plugin": plugin.name})
    assert r2["body"]["ok"] is True and plugin.state == "loaded"

    r3 = send_frame(host, 3, "lifecycle", {"op": "enable", "plugin": plugin.name})
    assert r3["body"]["ok"] is True and plugin.state == "enabled"

    r4 = send_frame(host, 4, "discover", {})
    assert "PlayerJoinEvent" in r4["body"]["events"]
    assert "welcome" in r4["body"]["commands"]

    r5 = send_frame(host, 5, "event_dispatch", {"event": "PlayerJoinEvent", "data": {"player": "Alex"}})
    assert r5["type"] == "event_result" and r5["body"]["ok"] is True
    assert r5["body"]["cancelled"] is False and "Alex" in plugin.seen_players

    r6 = send_frame(
        host, 6, "event_dispatch", {"event": "PlayerJoinEvent", "data": {"player": "Griefer", "blocked": True}}
    )
    assert r6["type"] == "event_result" and r6["body"]["cancelled"] is True

    r7 = send_frame(host, 7, "command_dispatch", {"command": "/welcome", "sender": "Alex", "args": ["Steve"]})
    assert r7["type"] == "command_result" and r7["body"]["ok"] is True
    assert r7["body"]["reply"] == "Welcome to LivingWorld, Steve! (from Alex)"

    r8 = send_frame(host, 8, "lifecycle", {"op": "disable", "plugin": plugin.name})
    assert r8["body"]["ok"] is True and plugin.state == "disabled"

    r9 = send_frame(host, 9, "host_action", {})
    stages = [a["payload"]["stage"] for a in r9["body"]["actions"]]
    assert stages == ["load", "enable", "disable"], f"unexpected stages: {stages}"

    print(
        f"[PASS] endstone_sample_plugin verified (plugin={plugin.name}, "
        f"abi={eh.LW_EXT_ABI_VERSION}, frames=9, stages={','.join(stages)})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
