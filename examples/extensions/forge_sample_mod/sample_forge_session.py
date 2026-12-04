#!/usr/bin/env python3
"""Runnable NeoForge sample mod session over LivingWorld ABI v1 (Python stdlib only)."""
from __future__ import annotations

import re
import sys
from pathlib import Path
from typing import Any

SAMPLE_DIR = Path(__file__).resolve().parent
BRIDGE_DIR = SAMPLE_DIR.parents[2] / "tools" / "hosts" / "mod_loader_bridge"
if str(BRIDGE_DIR) not in sys.path:
    sys.path.insert(0, str(BRIDGE_DIR))

from mod_host import (  # noqa: E402
    CAP_COMMANDS, CAP_CUSTOM_CONTENT, CAP_EVENTS, HOST_KIND_FORGE,
    LW_EXT_ABI_VERSION, LW_EXT_STATE_READY, LW_EXT_STATE_STOPPED,
    ModLoaderHost, decode_envelope, encode_envelope,
)


def parse_neoforge_toml(path: Path) -> dict[str, str]:
    """Validate and extract NeoForge descriptor fields using Python stdlib."""
    raw = path.read_text(encoding="utf-8")
    try:
        import tomllib

        data = tomllib.loads(raw)
        mods = data.get("mods", [])
        assert isinstance(mods, list) and len(mods) >= 1, "missing [[mods]] entry"
        mod = mods[0]
        return {
            "loaderName": str(data.get("loaderName", data.get("modLoader", ""))),
            "modId": str(mod.get("modId", "")),
            "version": str(mod.get("version", "")),
            "displayName": str(mod.get("displayName", "")),
        }
    except ImportError:
        kv = dict(re.findall(r'^([A-Za-z0-9_]+)\s*=\s*"([^"]+)"', raw, flags=re.M))
        return {
            "loaderName": kv.get("loaderName", kv.get("modLoader", "")),
            "modId": kv.get("modId", ""),
            "version": kv.get("version", ""),
            "displayName": kv.get("displayName", ""),
        }


def send_abi(host: ModLoaderHost, msg_type: str, body: dict[str, Any], seq: int) -> dict[str, Any]:
    """Round-trip one ABI v1 framed message through ModLoaderHost."""
    req_frame = encode_envelope(msg_type, body, seq=seq)
    resp_frame = host.handle_envelope(decode_envelope(req_frame), now_ms=1000 + seq * 10)
    resp_env = decode_envelope(resp_frame)
    assert resp_env["abi"] == LW_EXT_ABI_VERSION and resp_env["seq"] == seq
    return resp_env["body"]


def main() -> int:
    meta = parse_neoforge_toml(SAMPLE_DIR / "META-INF" / "neoforge.mods.toml")
    assert meta["modId"] == "lw_neoforge_sample" and meta["loaderName"] == "javafml"
    assert meta["version"] and meta["displayName"]

    host = ModLoaderHost(loader="neoforge")

    # 1. ABI v1 hello handshake
    hello = send_abi(host, "hello", {}, seq=1)
    assert hello["host_kind"] == HOST_KIND_FORGE and hello["loader"] == "neoforge"
    assert hello["init_phase"] == "FMLCommonSetupEvent"

    # 2. Negotiate valid NeoForge mod
    caps = CAP_COMMANDS | CAP_EVENTS | CAP_CUSTOM_CONTENT
    neg_ok = send_abi(host, "negotiate", {
        "mod_id": meta["modId"], "version": meta["version"],
        "loader": "neoforge", "requested_caps": caps,
    }, seq=2)
    assert neg_ok["accepted"] is True and neg_ok["init_phase"] == "FMLCommonSetupEvent"

    # 3. Mixin policy gate (reject unsafe internal target & raw bytecode patch)
    neg_mixin = send_abi(host, "negotiate", {
        "mod_id": "bad_mixin", "loader": "neoforge",
        "mixins": ["net.minecraft.server.MinecraftServer"],
    }, seq=3)
    assert neg_mixin["accepted"] is False and "mixin" in neg_mixin["reason"]
    neg_patch = send_abi(host, "negotiate", {
        "mod_id": "bad_patch", "loader": "neoforge", "mixin_bytecode_patch": True,
    }, seq=4)
    assert neg_patch["accepted"] is False and "bytecode" in neg_patch["reason"]

    # 4. FMLCommonSetupEvent lifecycle phase
    setup = send_abi(host, "lifecycle", {"phase": "FMLCommonSetupEvent", "mod_id": meta["modId"]}, seq=5)
    assert setup["ok"] is True and setup["state"] == LW_EXT_STATE_READY
    assert meta["modId"] in setup["initialized_mods"]

    # 5. Custom registry sync (block + item)
    reg = send_abi(host, "registry_sync", {
        "mod_id": meta["modId"],
        "entries": [
            {"kind": "block", "id": "lw_neoforge_sample:cobalt_ore"},
            {"kind": "item", "id": "lw_neoforge_sample:cobalt_ingot"},
        ],
    }, seq=6)
    assert reg["ok"] is True and reg["added"] == 2

    # 6. Clean shutdown
    shut = send_abi(host, "lifecycle", {"phase": "shutdown"}, seq=7)
    assert shut["ok"] is True and shut["state"] == LW_EXT_STATE_STOPPED

    print("forge_sample_mod session: PASS (neoforge.mods.toml, hello, FMLCommonSetupEvent, mixin gate, registry_sync, shutdown)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
