#!/usr/bin/env python3
"""Runnable ABI v1 Bukkit sidecar bridge demo using Python stdlib only."""

from __future__ import annotations

import pathlib
import sys
from typing import Any

REPO_ROOT = pathlib.Path(__file__).resolve().parents[3]
BRIDGE_DIR = REPO_ROOT / "tools" / "hosts" / "bukkit_bridge"
if str(BRIDGE_DIR) not in sys.path:
    sys.path.insert(0, str(BRIDGE_DIR))

from bridge_protocol import (  # noqa: E402
    LW_EXT_ABI_VERSION,
    LW_EXT_STATE_READY,
    MockBukkitSidecarHost,
    decode_envelope,
    make_discover,
    make_event_dispatch,
    make_heartbeat,
    make_hello,
    make_host_action,
    make_lifecycle,
)

PLUGIN_ID = "com.example.greeter"
MANIFEST_PATH = pathlib.Path(__file__).resolve().parent / "plugin.yml"


def verify_manifest(path: pathlib.Path) -> dict[str, str]:
    """Check required plugin.yml keys without third-party YAML packages."""
    text = path.read_text(encoding="utf-8")
    required_snippets = (
        "api-version: '1.21'",
        "folia-supported: true",
        "commands:",
        "greet:",
        "permissions:",
        "greeter.use:",
        "greeter.admin:",
    )
    for snippet in required_snippets:
        assert snippet in text, f"Missing {snippet!r} in {path.name}"

    meta: dict[str, str] = {}
    for line in text.splitlines():
        if line and not line.startswith(" ") and ":" in line:
            key, val = line.split(":", 1)
            val = val.strip().strip("'\"")
            if val:
                meta[key.strip()] = val
    return meta


def exchange(host: MockBukkitSidecarHost, frame: bytes) -> dict[str, Any]:
    """Send one ABI v1 frame to the sidecar host and decode its response."""
    reply_frame = host.handle_frame(frame)
    env, consumed = decode_envelope(reply_frame)
    assert consumed == len(reply_frame), "Trailing bytes in reply frame"
    assert env["abi"] == LW_EXT_ABI_VERSION, "Unexpected ABI version"
    return env


def run_demo() -> None:
    meta = verify_manifest(MANIFEST_PATH)
    host = MockBukkitSidecarHost()

    # 1. Handshake & plugin discovery
    hello = exchange(host, make_hello("livingworld", "0.1.0", ["event.mutate", "command.register"], seq=1))
    assert hello["type"] == "hello" and host.state == LW_EXT_STATE_READY

    disc = exchange(host, make_discover([], seq=2))
    assert disc["type"] == "discover"
    discovered_ids = [p["id"] for p in disc["body"]["plugins"]]
    assert PLUGIN_ID in discovered_ids, f"{PLUGIN_ID} not discovered"

    # 2. Lifecycle: load -> enable
    loaded = exchange(host, make_lifecycle(PLUGIN_ID, "load", seq=3))
    assert loaded["type"] == "lifecycle" and loaded["body"]["ok"] is True
    assert host.plugins[PLUGIN_ID] == "loadd"

    enabled = exchange(host, make_lifecycle(PLUGIN_ID, "enable", seq=4))
    assert enabled["type"] == "lifecycle" and enabled["body"]["ok"] is True
    assert host.plugins[PLUGIN_ID] == "enabled"

    # 3. Event dispatch -> event result (allowed + cancelled)
    ev_ok = exchange(
        host,
        make_event_dispatch(101, "player_chat", True, {"player": "Alex", "message": "hello world"}, seq=5),
    )
    assert ev_ok["type"] == "event_result"
    assert ev_ok["body"]["event_id"] == 101 and ev_ok["body"]["cancelled"] is False

    ev_block = exchange(
        host,
        make_event_dispatch(102, "player_chat", True, {"player": "Alex", "message": "forbidden word"}, seq=6),
    )
    assert ev_block["type"] == "event_result"
    assert ev_block["body"]["event_id"] == 102 and ev_block["body"]["cancelled"] is True
    assert ev_block["body"]["mutations"].get("reason") == "blocked_word"

    # 4. Host action: register /greet command & execute greeting
    reg = exchange(
        host,
        make_host_action(
            PLUGIN_ID,
            "command.register",
            {"command": "greet", "permission": "greeter.use", "usage": "/greet [player]"},
            seq=7,
        ),
    )
    assert reg["type"] == "host_action" and reg["body"]["params"]["accepted"] is True

    exec_cmd = exchange(
        host,
        make_host_action(
            PLUGIN_ID,
            "command.execute",
            {"command": "greet", "sender": "Alex", "args": ["Steve"]},
            seq=8,
        ),
    )
    assert exec_cmd["type"] == "host_action" and exec_cmd["body"]["params"]["accepted"] is True
    assert len(host.actions) == 2

    # 5. Heartbeat & lifecycle disable
    hb = exchange(host, make_heartbeat(77, 1700000001000, state=LW_EXT_STATE_READY, seq=9))
    assert hb["type"] == "heartbeat" and hb["body"]["nonce"] == 77

    disabled = exchange(host, make_lifecycle(PLUGIN_ID, "disable", seq=10))
    assert disabled["type"] == "lifecycle" and disabled["body"]["ok"] is True
    assert host.plugins[PLUGIN_ID] == "disabled"

    print(
        f"PASS: {meta['name']} v{meta['version']} (api={meta['api-version']}, "
        f"folia={meta['folia-supported']}) verified ABI v{LW_EXT_ABI_VERSION} bridge session"
    )


if __name__ == "__main__":
    run_demo()
