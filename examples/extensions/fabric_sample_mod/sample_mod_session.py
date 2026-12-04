#!/usr/bin/env python3
"""Validate fabric.mod.json and exercise mod_host.py over ABI v1 frames."""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
REPO_ROOT = HERE.parents[2]
sys.path.insert(0, str(REPO_ROOT / "tools" / "hosts" / "mod_loader_bridge"))

import mod_host as mh  # noqa: E402

MOD_ID_RE = re.compile(r"^[a-z][a-z0-9_-]{1,63}$")
SEMVER_RE = re.compile(r"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$")


def load_and_validate_manifest(path: Path) -> dict[str, Any]:
    data = json.loads(path.read_text(encoding="utf-8"))
    assert isinstance(data, dict), "fabric.mod.json root must be an object"
    assert data.get("schemaVersion") == 1, f"expected schemaVersion=1, got {data.get('schemaVersion')!r}"
    mod_id = data.get("id")
    assert mod_id == "lw_fabric_sample" and MOD_ID_RE.match(mod_id), f"invalid mod id: {mod_id!r}"
    ver = data.get("version")
    assert isinstance(ver, str) and SEMVER_RE.match(ver), f"invalid semver version: {ver!r}"
    assert data.get("environment") == "server", f"expected environment='server', got {data.get('environment')!r}"
    eps = data.get("entrypoints")
    assert isinstance(eps, dict) and isinstance(eps.get("server"), list) and eps["server"], "missing entrypoints.server"
    assert all(isinstance(e, str) and e.strip() for e in eps["server"]), "entrypoints.server must contain non-empty strings"
    return data


def rpc(host: mh.ModLoaderHost, msg_type: str, body: dict[str, Any], seq: int, now_ms: int) -> dict[str, Any]:
    wire_req = mh.encode_envelope(msg_type, body, seq=seq)
    wire_resp = host.handle_envelope(mh.decode_envelope(wire_req), now_ms=now_ms)
    env = mh.decode_envelope(wire_resp)
    assert env["abi"] == mh.LW_EXT_ABI_VERSION and env["seq"] == seq
    return env


def run_session() -> int:
    manifest = load_and_validate_manifest(HERE / "fabric.mod.json")
    host = mh.ModLoaderHost(loader="fabric")
    now_ms = 10_000

    # 1. Handshake
    hello = rpc(host, "hello", {}, 1, now_ms)
    assert hello["body"]["host_kind"] == mh.HOST_KIND_FABRIC
    assert hello["body"]["init_phase"] == "onInitializeServer"

    # 2. Mixin policy gate: reject raw bytecode patching and internal MC targets
    rej_patch = rpc(host, "negotiate", {"mod_id": "bad_patch", "loader": "fabric", "mixin_bytecode_patch": True}, 2, now_ms)
    assert rej_patch["body"]["accepted"] is False and "bytecode" in rej_patch["body"]["reason"]

    rej_target = rpc(host, "negotiate", {
        "mod_id": "bad_mixin", "loader": "fabric", "mixins": ["net.minecraft.server.MinecraftServer"],
    }, 3, now_ms)
    assert rej_target["body"]["accepted"] is False and "internal mixin target" in rej_target["body"]["reason"]

    # 3. Negotiate clean sample mod
    req_caps = mh.CAP_COMMANDS | mh.CAP_EVENTS | mh.CAP_CUSTOM_CONTENT
    neg = rpc(host, "negotiate", {
        "mod_id": manifest["id"],
        "version": manifest["version"],
        "loader": "fabric",
        "entrypoint": manifest["entrypoints"]["server"][0],
        "requested_caps": req_caps,
        "mixins": [],
    }, 4, now_ms)
    assert neg["body"]["accepted"] is True
    assert neg["body"]["granted_caps"] == req_caps and neg["body"]["init_phase"] == "onInitializeServer"

    # 4. Lifecycle onInitializeServer
    init = rpc(host, "lifecycle", {"phase": "onInitializeServer", "mod_id": manifest["id"]}, 5, now_ms)
    assert init["body"]["ok"] is True and manifest["id"] in init["body"]["initialized_mods"]
    assert init["body"]["state"] == mh.LW_EXT_STATE_READY

    # 5. Custom block/item registry sync
    sync = rpc(host, "registry_sync", {
        "mod_id": manifest["id"],
        "entries": [
            {"kind": "block", "id": "lw_fabric_sample:glow_basalt"},
            {"kind": "item", "id": "lw_fabric_sample:basalt_shard"},
        ],
    }, 6, now_ms)
    assert sync["body"]["ok"] is True and sync["body"]["added"] == 2 and not sync["body"]["rejected"]
    assert "lw_fabric_sample:glow_basalt" in host.registry["block"]
    assert "lw_fabric_sample:basalt_shard" in host.registry["item"]

    # 6. Discover, heartbeat, and shutdown
    disc = rpc(host, "discover", {}, 7, now_ms)
    assert any(m["mod_id"] == manifest["id"] and m["initialized"] for m in disc["body"]["mods"])
    hb = rpc(host, "heartbeat", {}, 8, now_ms)
    assert hb["body"]["healthy"] is True and hb["body"]["state"] == mh.LW_EXT_STATE_READY
    sd = rpc(host, "lifecycle", {"phase": "shutdown"}, 9, now_ms)
    assert sd["body"]["ok"] is True and sd["body"]["state"] == mh.LW_EXT_STATE_STOPPED

    print("PASS: fabric_sample_mod (manifest, ABI v1, mixin policy gate, onInitializeServer, registry_sync)")
    return 0


if __name__ == "__main__":
    raise SystemExit(run_session())
