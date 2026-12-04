#!/usr/bin/env python3
"""Runnable Quilt sample mod session over LivingWorld ABI v1 (Python stdlib only)."""
from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

SAMPLE_DIR = Path(__file__).resolve().parent
BRIDGE_DIR = SAMPLE_DIR.parents[2] / "tools" / "hosts" / "mod_loader_bridge"
if str(BRIDGE_DIR) not in sys.path:
    sys.path.insert(0, str(BRIDGE_DIR))

from mod_host import (  # noqa: E402
    CAP_COMMANDS, CAP_CUSTOM_CONTENT, CAP_EVENTS, HOST_KIND_FABRIC,
    LW_EXT_ABI_VERSION, LW_EXT_STATE_READY, LW_EXT_STATE_STOPPED,
    ModLoaderHost, decode_envelope, encode_envelope,
)


def load_quilt_manifest(path: Path) -> dict[str, Any]:
    """Validate quilt.mod.json schema_version, quilt_loader.id, and entrypoints.init."""
    data = json.loads(path.read_text(encoding="utf-8"))
    assert data.get("schema_version") == 1, f"unexpected schema_version: {data.get('schema_version')}"
    ql = data.get("quilt_loader", {})
    assert ql.get("id") == "lw_quilt_sample", f"unexpected quilt_loader.id: {ql.get('id')}"
    init_eps = ql.get("entrypoints", {}).get("init", [])
    assert isinstance(init_eps, list) and len(init_eps) >= 1, "missing entrypoints.init"
    return {"id": ql["id"], "version": str(ql.get("version", "1.0.0")), "entrypoint": str(init_eps[0])}


def send_abi(host: ModLoaderHost, msg_type: str, body: dict[str, Any], seq: int) -> dict[str, Any]:
    """Round-trip one ABI v1 framed message through ModLoaderHost."""
    req_frame = encode_envelope(msg_type, body, seq=seq)
    resp_frame = host.handle_envelope(decode_envelope(req_frame), now_ms=2000 + seq * 10)
    resp_env = decode_envelope(resp_frame)
    assert resp_env["abi"] == LW_EXT_ABI_VERSION and resp_env["seq"] == seq
    return resp_env["body"]


def main() -> int:
    meta = load_quilt_manifest(SAMPLE_DIR / "quilt.mod.json")
    host = ModLoaderHost(loader="quilt")

    # 1. ABI v1 hello handshake
    hello = send_abi(host, "hello", {}, seq=1)
    assert hello["host_kind"] == HOST_KIND_FABRIC and hello["loader"] == "quilt"
    assert hello["init_phase"] == "onInitializeServer"

    # 2. Negotiate valid Quilt mod (entrypoints.init -> onInitialize / onInitializeServer)
    caps = CAP_COMMANDS | CAP_EVENTS | CAP_CUSTOM_CONTENT
    neg_ok = send_abi(host, "negotiate", {
        "mod_id": meta["id"], "version": meta["version"], "loader": "quilt",
        "entrypoint": meta["entrypoint"], "requested_caps": caps,
    }, seq=2)
    assert neg_ok["accepted"] is True and neg_ok["init_phase"] == "onInitializeServer"

    # 3. Mixin policy gate (reject unsafe internal mixin target & raw bytecode patch)
    neg_mixin = send_abi(host, "negotiate", {
        "mod_id": "bad_quilt_mixin", "loader": "quilt",
        "mixins": ["net.minecraft.server.MinecraftServer"],
    }, seq=3)
    assert neg_mixin["accepted"] is False and "mixin" in neg_mixin["reason"]
    neg_patch = send_abi(host, "negotiate", {
        "mod_id": "bad_quilt_patch", "loader": "quilt", "mixin_bytecode_patch": True,
    }, seq=4)
    assert neg_patch["accepted"] is False and "bytecode" in neg_patch["reason"]

    # 4. Quilt onInitialize (mapped to server init_phase onInitializeServer)
    init_res = send_abi(host, "lifecycle", {"phase": host.init_phase, "mod_id": meta["id"]}, seq=5)
    assert init_res["ok"] is True and init_res["state"] == LW_EXT_STATE_READY
    assert meta["id"] in init_res["initialized_mods"]

    # 5. Custom registry sync
    reg = send_abi(host, "registry_sync", {
        "mod_id": meta["id"],
        "entries": [
            {"kind": "block", "id": "lw_quilt_sample:amethyst_brick"},
            {"kind": "item", "id": "lw_quilt_sample:quilt_charm"},
        ],
    }, seq=6)
    assert reg["ok"] is True and reg["added"] == 2

    # 6. Clean shutdown
    shut = send_abi(host, "lifecycle", {"phase": "shutdown"}, seq=7)
    assert shut["ok"] is True and shut["state"] == LW_EXT_STATE_STOPPED

    print("quilt_sample_mod session: PASS (quilt.mod.json, hello, mixin gate, onInitialize, registry_sync, shutdown)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
