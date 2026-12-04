#!/usr/bin/env python3
"""Validate dragonfly.toml & levilamina_manifest.json and exercise BedrockPluginHost."""
from __future__ import annotations

import json
import re
import sys
import tomllib
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
REPO_ROOT = HERE.parents[2]
sys.path.insert(0, str(REPO_ROOT / "tools" / "hosts" / "bedrock_plugin_bridge"))

import bedrock_host as bh  # noqa: E402

SEMVER_RE = re.compile(r"^\d+\.\d+\.\d+$")


def validate_dragonfly_toml(path: Path) -> dict[str, Any]:
    data = tomllib.loads(path.read_text(encoding="utf-8"))
    plug = data.get("plugin", {})
    assert plug.get("id") == "lw_dragonfly_sample", f"unexpected dragonfly id: {plug.get('id')!r}"
    assert plug.get("provider") == "dragonfly"
    assert isinstance(plug.get("version"), str) and SEMVER_RE.match(plug["version"])
    assert isinstance(plug.get("api_version"), str) and SEMVER_RE.match(plug["api_version"])
    assert isinstance(plug.get("handler"), str) and plug["handler"].endswith("NewHandler")
    caps = data.get("capabilities", {})
    assert isinstance(caps.get("commands"), dict) and "dfstatus" in caps["commands"]
    return data


def validate_levilamina_manifest(path: Path) -> dict[str, Any]:
    data = json.loads(path.read_text(encoding="utf-8"))
    assert data.get("name") == "lw_levilamina_sample"
    assert data.get("type") == "native" and isinstance(data.get("entry"), str) and data["entry"].endswith((".dll", ".so"))
    assert isinstance(data.get("version"), str) and SEMVER_RE.match(data["version"])
    lw = data.get("livingworld", {})
    assert lw.get("provider") == "levilamina" and "llstatus" in lw.get("commands", {})
    return data


def rpc(host: bh.BedrockPluginHost, msg_type: str, body: dict[str, Any], seq: int) -> dict[str, Any]:
    wire_req = bh.encode_envelope(msg_type, body, seq=seq)
    resp_type, resp_body = host.handle_envelope(bh.decode_envelope(wire_req))
    wire_resp = bh.encode_envelope(resp_type, resp_body, seq=seq)
    env = bh.decode_envelope(wire_resp)
    assert env["abi"] == bh.LW_EXT_ABI_VERSION and env["seq"] == seq
    return env


def run_session() -> int:
    df = validate_dragonfly_toml(HERE / "dragonfly.toml")
    ll = validate_levilamina_manifest(HERE / "levilamina_manifest.json")
    seen: list[tuple[str, str]] = []

    def make_handler(tag: str):
        def _handle(ev: dict[str, Any]) -> dict[str, Any]:
            seen.append((tag, ev["native_event"]))
            if ev["lw_event"] == "block_break" and ev["data"].get("protected"):
                ev["cancelled"] = True
            return ev
        return _handle

    host = bh.BedrockPluginHost(default_provider="dragonfly")
    df_id, ll_id = df["plugin"]["id"], ll["name"]
    host.register_plugin(bh.BedrockPluginRecord(
        plugin_id=df_id, provider="dragonfly", version=df["plugin"]["version"],
        api_version=df["plugin"]["api_version"], commands=dict(df["capabilities"]["commands"]),
        event_handler=make_handler("dragonfly"),
    ))
    host.register_plugin(bh.BedrockPluginRecord(
        plugin_id=ll_id, provider="levilamina", version=ll["version"],
        api_version="1.0.0", commands=dict(ll["livingworld"]["commands"]),
        event_handler=make_handler("levilamina"),
    ))

    seq = 0
    def call(t: str, b: dict[str, Any]) -> dict[str, Any]:
        nonlocal seq
        seq += 1
        return rpc(host, t, b, seq)

    # 1. hello & discover
    hello = call("hello", {"provider": "dragonfly"})
    assert hello["body"]["provider_id"] == bh.PROVIDER_IDS["dragonfly"] == 6
    assert {"dragonfly", "levilamina"}.issubset(set(hello["body"]["supported_providers"]))

    # 2. load + enable for both providers
    assert call("lifecycle", {"plugin_id": df_id, "action": "load"})["body"]["hook"] == "NewHandler"
    assert call("lifecycle", {"plugin_id": df_id, "action": "enable"})["body"]["hook"] == "Attach"
    assert call("lifecycle", {"plugin_id": ll_id, "action": "load"})["body"]["hook"] == "load"
    assert call("lifecycle", {"plugin_id": ll_id, "action": "enable"})["body"]["hook"] == "enable"

    # 3. dual-provider event translation & cancellation
    ev_join = call("event_dispatch", {"event": "player_join", "payload": {"player": "Steve"}})
    natives = {d["plugin_id"]: d["native_event"] for d in ev_join["body"]["dispatched"]}
    assert natives[df_id] == "player.Handler.HandleJoin"
    assert natives[ll_id] == "ll::event::player::PlayerJoinEvent"

    ev_brk = call("event_dispatch", {"event": "block_break", "payload": {"protected": True}})
    assert ev_brk["body"]["cancelled"] is True
    assert ("dragonfly", "player.Handler.HandleBlockBreak") in seen
    assert ("levilamina", "ll::event::player::PlayerDestroyBlockEvent") in seen

    # 4. command permission checks for both providers
    assert call("command_dispatch", {"command": "/dfstatus", "permissions": ["lw.dragonfly.*"]})["body"]["ok"] is True
    assert call("command_dispatch", {"command": "/llstatus", "permissions": ["lw.levilamina.status"]})["body"]["ok"] is True
    assert call("command_dispatch", {"command": "/llstatus", "permissions": []})["body"]["ok"] is False

    # 5. discover, heartbeat, disable & unload
    assert len(call("discover", {})["body"]["plugins"]) == 2
    assert call("heartbeat", {})["body"]["ok"] is True
    assert call("lifecycle", {"plugin_id": df_id, "action": "disable"})["body"]["hook"] == "Detach"
    assert call("lifecycle", {"plugin_id": df_id, "action": "unload"})["body"]["hook"] == "Close"
    assert call("lifecycle", {"plugin_id": ll_id, "action": "disable"})["body"]["hook"] == "disable"
    assert call("lifecycle", {"plugin_id": ll_id, "action": "unload"})["body"]["hook"] == "unload"

    print("PASS: dragonfly_levilamina_sample (TOML/JSON descriptors, ABI v1, dragonfly + levilamina lifecycle/events/commands)")
    return 0


if __name__ == "__main__":
    raise SystemExit(run_session())
