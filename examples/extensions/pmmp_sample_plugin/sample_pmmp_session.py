#!/usr/bin/env python3
"""Runnable PocketMine-MP API 5.x ABI v1 sidecar demo (Python stdlib only)."""

from __future__ import annotations

import pathlib
import sys
from typing import Any

REPO_ROOT = pathlib.Path(__file__).resolve().parents[3]
BRIDGE_DIR = REPO_ROOT / "tools" / "hosts" / "bedrock_plugin_bridge"
if str(BRIDGE_DIR) not in sys.path:
    sys.path.insert(0, str(BRIDGE_DIR))

from bedrock_host import (  # noqa: E402
    LW_EXT_ABI_VERSION,
    LW_EXT_STATE_READY,
    BedrockPluginHost,
    BedrockPluginRecord,
    decode_envelope,
    encode_envelope,
)

MANIFEST_PATH = pathlib.Path(__file__).resolve().parent / "plugin.yml"


def parse_plugin_yml(path: pathlib.Path) -> dict[str, str]:
    """Parse top-level scalar fields from plugin.yml without third-party YAML libs."""
    meta: dict[str, str] = {}
    for raw in path.read_text(encoding="utf-8").splitlines():
        if not raw or raw.startswith((" ", "#", "\t")) or ":" not in raw:
            continue
        key, val = raw.split(":", 1)
        val = val.strip().strip("'\"")
        if val:
            meta[key.strip()] = val
    assert meta.get("name") == "LwPmmpSample", f"unexpected name: {meta.get('name')!r}"
    assert meta.get("main") == r"LivingWorld\Sample\Main", f"unexpected main: {meta.get('main')!r}"
    assert meta.get("api", "").startswith("5."), f"PMMP requires API 5.x, got {meta.get('api')!r}"
    return meta


def exchange(host: BedrockPluginHost, msg_type: str, body: dict[str, Any], seq: int) -> dict[str, Any]:
    """Roundtrip one ABI v1 framed message through BedrockPluginHost."""
    req_frame = encode_envelope(msg_type, body, seq=seq)
    resp_type, resp_body = host.handle_envelope(decode_envelope(req_frame))
    resp_frame = encode_envelope(resp_type, resp_body, seq=seq)
    env = decode_envelope(resp_frame)
    assert env["abi"] == LW_EXT_ABI_VERSION and env["seq"] == seq
    return env


def run_demo() -> None:
    meta = parse_plugin_yml(MANIFEST_PATH)
    host = BedrockPluginHost(default_provider="pocketmine")

    seen_events: list[str] = []

    def on_event(ev: dict[str, Any]) -> dict[str, Any]:
        seen_events.append(str(ev["native_event"]))
        return ev

    plugin_id = meta["name"]
    host.register_plugin(
        BedrockPluginRecord(
            plugin_id=plugin_id,
            provider="pocketmine",
            version=meta.get("version", "1.0.0"),
            api_version=meta["api"],
            commands={"welcome": "lwpmmp.welcome"},
            event_handler=on_event,
        )
    )

    # 1. hello handshake
    hello = exchange(host, "hello", {"provider": "pocketmine"}, seq=1)
    assert hello["type"] == "hello" and hello["body"]["provider"] == "pocketmine"
    assert hello["body"]["state"] == LW_EXT_STATE_READY

    # 2. lifecycle: onLoad -> onEnable
    loaded = exchange(host, "lifecycle", {"plugin_id": plugin_id, "action": "load"}, seq=2)
    assert loaded["body"]["ok"] is True and loaded["body"]["hook"] == "onLoad"

    enabled = exchange(host, "lifecycle", {"plugin_id": plugin_id, "action": "enable"}, seq=3)
    assert enabled["body"]["ok"] is True and enabled["body"]["hook"] == "onEnable"

    # 3. event_dispatch: PlayerJoinEvent
    join = exchange(
        host,
        "event_dispatch",
        {"event": "player_join", "payload": {"player": "Steve", "xuid": "2535412345678901"}},
        seq=4,
    )
    assert join["type"] == "event_result" and join["body"]["cancelled"] is False
    assert seen_events == [r"pocketmine\event\player\PlayerJoinEvent"]

    # 4. lifecycle: onDisable
    disabled = exchange(host, "lifecycle", {"plugin_id": plugin_id, "action": "disable"}, seq=5)
    assert disabled["body"]["ok"] is True and disabled["body"]["hook"] == "onDisable"
    assert host.plugins[plugin_id].hooks_called == ["onLoad", "onEnable", "onDisable"]

    print(f"PASS: {plugin_id} (api={meta['api']}, main={meta['main']}) verified PMMP ABI v{LW_EXT_ABI_VERSION} session")


if __name__ == "__main__":
    run_demo()
