#!/usr/bin/env python3
"""Wave 11 / M9: Adversarial ABI v1 IPC framing & dispatch fuzz tests (stdlib only)."""

from __future__ import annotations

import importlib.util
import io
import json
import pathlib
import random
import struct
import sys
from types import ModuleType
from typing import Any

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
HOSTS_DIR = REPO_ROOT / "tools" / "hosts"
MAX_FRAME = 16384


def load_module(name: str, rel_path: str) -> ModuleType:
    path = HOSTS_DIR / rel_path
    spec = importlib.util.spec_from_file_location(name, path)
    assert spec is not None and spec.loader is not None, f"cannot load {path}"
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


def pack_raw(payload: bytes) -> bytes:
    return struct.pack("<I", len(payload)) + payload


def build_adversarial_frames() -> list[tuple[str, bytes]]:
    """Construct targeted adversarial ABI v1 frames covering all framing/schema edge cases."""
    cases: list[tuple[str, bytes]] = [
        ("empty_bytes", b""),
        ("truncated_hdr_1", b"\x01"),
        ("truncated_hdr_3", b"\x05\x00\x00"),
        ("zero_length_hdr", struct.pack("<I", 0)),
        ("oversize_length_16385", struct.pack("<I", MAX_FRAME + 1) + b"{}"),
        ("oversize_length_u32max", struct.pack("<I", 0xFFFFFFFF) + b"abc"),
        ("truncated_body", struct.pack("<I", 64) + b'{"abi":1}'),
        ("nul_header_and_body", b"\x00" * 32),
        ("nul_payload", pack_raw(b"\x00" * 16)),
        ("binary_0xff", pack_raw(b"\xff\xfe\x80\x81" * 8)),
        ("invalid_utf8", pack_raw(b'{"abi":1,"type":"hello","seq":1,"body":{"x":"\xff\xfe"}}')),
        ("malformed_json", pack_raw(b'{"abi":1,"type":"hello",')),
        ("json_list_root", pack_raw(b"[1,2,3]")),
        ("json_scalar_root", pack_raw(b"42")),
        ("bad_abi_zero", pack_raw(b'{"abi":0,"type":"hello","seq":1,"body":{}}')),
        ("bad_abi_99", pack_raw(b'{"abi":99,"type":"hello","seq":1,"body":{}}')),
        ("bad_abi_str", pack_raw(b'{"abi":"1","type":"hello","seq":1,"body":{}}')),
        ("bad_magic_prefix", b"LWEX" + b"\x00\x01\x02\x03"),
        ("unknown_opcode", pack_raw(b'{"abi":1,"type":"exec_shell","seq":1,"body":{}}')),
        ("empty_opcode", pack_raw(b'{"abi":1,"type":"","seq":1,"body":{}}')),
        ("non_dict_body", pack_raw(b'{"abi":1,"type":"hello","seq":1,"body":[1,2]}')),
        ("nul_in_json_key", pack_raw(b'{"abi":1,"type":"hello\x00","seq":1,"body":{}}')),
        ("deep_json_nesting", pack_raw(b"[" * 200 + b"]" * 200)),
        ("trailing_garbage", pack_raw(b'{"abi":1,"type":"hello","seq":1,"body":{}}') + b"\xde\xad"),
    ]
    # Deterministic pseudo-random byte mutations
    rng = random.Random(20261204)
    for idx in range(40):
        size = rng.randint(0, 128)
        cases.append((f"rand_{idx}", rng.randbytes(size)))
    return cases


def fuzz_codec_module(label: str, mod: ModuleType, cases: list[tuple[str, bytes]]) -> int:
    """Assert every adversarial frame fails cleanly with FrameError/EnvelopeError."""
    allowed_errors = (mod.FrameError, mod.EnvelopeError)
    checked = 0

    for name, raw in cases:
        # Trailing-bytes case is valid for offset-based decode_envelope in bridge_protocol
        if name == "trailing_garbage" and label == "bukkit":
            env, next_off = mod.decode_envelope(raw)
            assert env["type"] == "hello" and next_off < len(raw)
            checked += 1
            continue
        try:
            mod.decode_envelope(raw)
            raise AssertionError(f"[{label}] accepted adversarial frame {name!r}")
        except allowed_errors:
            checked += 1

        if hasattr(mod, "read_frame_stream") and raw:
            try:
                frame = mod.read_frame_stream(io.BytesIO(raw))
                if frame is not None:
                    mod.decode_envelope(frame)
                    if name != "trailing_garbage":
                        raise AssertionError(f"[{label}] stream accepted {name!r}")
            except allowed_errors:
                pass

    # Verify encoder guards against empty/oversize payloads and unknown opcodes
    for bad_payload in (b"", b"A" * (MAX_FRAME + 1)):
        try:
            mod.encode_frame(bad_payload)
            raise AssertionError(f"[{label}] encode_frame accepted invalid size {len(bad_payload)}")
        except mod.FrameError:
            checked += 1

    for bad_op in ("", "unknown_op", "hello\x00"):
        try:
            mod.encode_envelope(bad_op, {}, seq=1)
            raise AssertionError(f"[{label}] encode_envelope accepted bad opcode {bad_op!r}")
        except mod.EnvelopeError:
            checked += 1

    return checked


def fuzz_dispatchers(bukkit: ModuleType, bedrock: ModuleType, cases: list[tuple[str, bytes]]) -> int:
    """Fuzz sidecar host frame/envelope dispatch paths for graceful error handling."""
    checked = 0
    bk_host = bukkit.MockBukkitSidecarHost()
    for name, raw in cases:
        if name == "trailing_garbage":
            continue
        try:
            bk_host.handle_frame(raw)
            raise AssertionError(f"[bukkit.handle_frame] accepted {name!r}")
        except (bukkit.FrameError, bukkit.EnvelopeError):
            checked += 1

    # BedrockPluginHost.handle_envelope graceful handling of unknown opcodes & missing fields
    br_host = bedrock.BedrockPluginHost(default_provider="pocketmine")
    for env in (
        {"abi": 1, "type": "unknown_opcode", "seq": 1, "body": {}},
        {"abi": 1, "type": "lifecycle", "seq": 2, "body": {"plugin_id": "../../etc/passwd", "action": "boom"}},
        {"abi": 1, "type": "event_dispatch", "seq": 3, "body": {"event": "\x00bad", "payload": {}}},
        {"abi": 1, "type": "command_dispatch", "seq": 4, "body": {"command": "nope", "permissions": []}},
    ):
        resp_type, resp_body = br_host.handle_envelope(env)
        assert isinstance(resp_type, str) and isinstance(resp_body, dict)
        assert resp_body.get("ok") is False or resp_type == "event_result"
        checked += 1

    return checked


def main() -> None:
    bukkit = load_module("lw_bukkit_bridge", "bukkit_bridge/bridge_protocol.py")
    endstone = load_module("lw_endstone_bridge", "endstone_bridge/endstone_host.py")
    bedrock = load_module("lw_bedrock_bridge", "bedrock_plugin_bridge/bedrock_host.py")

    cases = build_adversarial_frames()
    total = 0
    total += fuzz_codec_module("bukkit", bukkit, cases)
    total += fuzz_codec_module("endstone", endstone, cases)
    total += fuzz_codec_module("bedrock", bedrock, cases)
    total += fuzz_dispatchers(bukkit, bedrock, cases)

    # Sanity check: valid ABI v1 frame still decodes cleanly across all 3 hosts
    valid = pack_raw(json.dumps({"abi": 1, "type": "hello", "seq": 1, "body": {}}).encode("utf-8"))
    for mod in (bukkit, endstone, bedrock):
        res: Any = mod.decode_envelope(valid)
        env = res[0] if isinstance(res, tuple) else res
        assert env["abi"] == 1 and env["type"] == "hello"

    print(f"PASS: test_ipc_framing_fuzz ({total} adversarial checks across bukkit, endstone, bedrock hosts)")


if __name__ == "__main__":
    main()
