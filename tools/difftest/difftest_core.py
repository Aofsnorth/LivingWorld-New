#!/usr/bin/env python3
"""Difftest Core: Whitelist-Only Normalizer, Structured Differ, and Delta-Debugging Minimizer (WP F7).

Enforces docs/SUBAGENT_RULES.md §2.4:
  - Whitelist ONLY session-specific fields: UUIDs, timestamps, keep-alive IDs,
    player names, and server brand.
  - NEVER normalize away gameplay state, RNG outputs, packet order, or tick timing.
  - Provides deterministic `ddmin` (Zeller 1999/2002) scenario minimization.
"""
from __future__ import annotations

import copy
import math
from dataclasses import dataclass
from typing import Any, Callable

NORMALIZER_WHITELIST_KEYS: frozenset[str] = frozenset({
    "uuid",
    "player_uuid",
    "entity_uuid",
    "timestamp",
    "timestamp_ms",
    "wall_time_ms",
    "keep_alive_id",
    "keepalive_id",
    "player_name",
    "username",
    "server_brand",
    "brand",
})


def normalize_trace_whitelist_only(
    obj: Any,
    *,
    preserve_aliasing: bool = False,
    _alias_state: dict[tuple[str, str], str] | None = None,
) -> Any:
    """Recursively replace ONLY strictly whitelisted session-specific fields.

    When `preserve_aliasing=True`, distinct values for a whitelisted key within
    a single trace receive deterministic per-trace aliases (`<NORM:key#1>`,
    `<NORM:key#2>`, ...) so referential identity is preserved without leaking
    raw session values.
    """
    alias_map = _alias_state if _alias_state is not None else ({} if preserve_aliasing else None)
    if isinstance(obj, dict):
        out: dict[str, Any] = {}
        for k, v in obj.items():
            key_str = str(k)
            if key_str in NORMALIZER_WHITELIST_KEYS:
                if alias_map is not None:
                    val_key = (key_str, repr(v))
                    if val_key not in alias_map:
                        seq = sum(1 for existing_k, _ in alias_map if existing_k == key_str) + 1
                        alias_map[val_key] = f"<NORM:{key_str}#{seq}>"
                    out[k] = alias_map[val_key]
                else:
                    out[k] = f"<NORM:{k}>"
            else:
                out[k] = normalize_trace_whitelist_only(
                    v,
                    preserve_aliasing=preserve_aliasing,
                    _alias_state=alias_map,
                )
        return out
    if isinstance(obj, list):
        return [
            normalize_trace_whitelist_only(
                item,
                preserve_aliasing=preserve_aliasing,
                _alias_state=alias_map,
            )
            for item in obj
        ]
    if isinstance(obj, tuple):
        return tuple(
            normalize_trace_whitelist_only(
                item,
                preserve_aliasing=preserve_aliasing,
                _alias_state=alias_map,
            )
            for item in obj
        )
    return copy.deepcopy(obj)


def _decode_varint_bytes(buf: bytes, offset: int = 0) -> tuple[int, int]:
    """Decode a 32-bit Minecraft VarInt from `buf` at `offset`."""
    value = 0
    shift = 0
    pos = offset
    while pos < len(buf) and shift < 35:
        b = buf[pos]
        pos += 1
        value |= (b & 0x7F) << shift
        if not (b & 0x80):
            if value >= (1 << 31):
                value -= 1 << 32
            return value, pos
        shift += 7
    raise ValueError("Truncated or oversized VarInt")


def _encode_varint_bytes(val: int) -> bytes:
    """Encode a 32-bit signed int as a Minecraft VarInt."""
    uval = val & 0xFFFFFFFF
    out = bytearray()
    while True:
        byte = uval & 0x7F
        uval >>= 7
        if uval:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            break
    return bytes(out)


def normalize_raw_packet(
    packet_name: str,
    payload_hex: str,
    *,
    entity_id_map: dict[int, int] | None = None,
) -> dict[str, Any]:
    """Packet-aware wire normalizer masking ONLY whitelisted session fields.

    Gameplay payloads (sounds, particles, health, damage_event, set_entity_data,
    block_updates, etc.) are preserved verbatim. Only strictly session-specific
    bytes corresponding to `NORMALIZER_WHITELIST_KEYS` (`keep_alive_id`,
    `server_brand`, `entity_uuid`) are masked.
    """
    if not payload_hex:
        return {"packet": packet_name, "payload": payload_hex}

    try:
        raw = bytes.fromhex(payload_hex)
    except ValueError:
        return {"packet": packet_name, "payload": payload_hex, "malformed": "invalid hex payload"}

    if packet_name == "minecraft:keep_alive":
        if len(raw) != 8:
            return {
                "packet": packet_name,
                "payload": payload_hex,
                "malformed": f"expected 8-byte keep_alive_id, got {len(raw)}B",
            }
        return {"packet": packet_name, "payload": "<NORM:keep_alive_id>"}

    if packet_name == "minecraft:custom_payload":
        try:
            chan_len, off = _decode_varint_bytes(raw, 0)
            if 0 <= chan_len <= len(raw) - off:
                channel = raw[off : off + chan_len].decode("utf-8", errors="replace")
                if channel == "minecraft:brand":
                    return {
                        "packet": packet_name,
                        "channel": channel,
                        "payload": "<NORM:server_brand>",
                    }
        except ValueError:
            return {"packet": packet_name, "payload": payload_hex, "malformed": "truncated custom_payload channel varint"}
        return {"packet": packet_name, "payload": payload_hex}

    if packet_name == "minecraft:add_entity":
        try:
            eid, off = _decode_varint_bytes(raw, 0)
            if off + 16 <= len(raw):
                remapped_eid = entity_id_map.get(eid, eid) if entity_id_map is not None else eid
                masked = _encode_varint_bytes(remapped_eid) + (b"\x00" * 16) + raw[off + 16 :]
                return {
                    "packet": packet_name,
                    "payload": masked.hex(),
                    "normalized_fields": ["entity_uuid"],
                }
            return {"packet": packet_name, "payload": payload_hex, "malformed": "truncated add_entity uuid"}
        except ValueError:
            return {"packet": packet_name, "payload": payload_hex, "malformed": "truncated add_entity eid varint"}

    return {"packet": packet_name, "payload": payload_hex}


def normalize_raw_packets(
    packets: list[dict[str, Any]],
    *,
    entity_id_map: dict[int, int] | None = None,
) -> list[dict[str, Any]]:
    """Normalize a list of `{packet, payload}` dicts using `normalize_raw_packet`."""
    out: list[dict[str, Any]] = []
    for entry in packets:
        if isinstance(entry, dict) and "packet" in entry and "payload" in entry:
            out.append(
                normalize_raw_packet(
                    str(entry["packet"]),
                    str(entry["payload"]),
                    entity_id_map=entity_id_map,
                )
            )
        else:
            out.append(normalize_trace_whitelist_only(entry))
    return out


def canonicalize_snapshot(
    snapshot: dict[str, Any],
    *,
    normalize_raw: bool = True,
    preserve_aliasing: bool = False,
    entity_id_map: dict[int, int] | None = None,
) -> dict[str, Any]:
    """Return a whitelist-normalized copy of a difftest snapshot."""
    norm = normalize_trace_whitelist_only(snapshot, preserve_aliasing=preserve_aliasing)
    if normalize_raw and isinstance(norm, dict) and isinstance(norm.get("raw_packets"), list):
        norm["raw_packets"] = normalize_raw_packets(norm["raw_packets"], entity_id_map=entity_id_map)
    return norm


@dataclass(frozen=True)
class TraceDiff:
    path: str
    kind: str  # "value_mismatch" | "missing_key" | "extra_key" | "length_mismatch" | "type_mismatch"
    expected: Any
    actual: Any


def _dict_sort_key(k: Any) -> tuple[int, Any]:
    """Deterministic total-order sort key for dict keys (handles mixed key types safely)."""
    if isinstance(k, str):
        return (0, k)
    if isinstance(k, (int, float)) and not isinstance(k, bool):
        return (1, k)
    return (2, (type(k).__qualname__, str(k)))


def diff_traces(
    oracle_trace: Any,
    candidate_trace: Any,
    *,
    normalize: bool = True,
    preserve_aliasing: bool = False,
    strict_signed_zero: bool = False,
) -> list[TraceDiff]:
    """Compare oracle vs candidate traces strictly after optional whitelist-only normalization."""
    ref = (
        normalize_trace_whitelist_only(oracle_trace, preserve_aliasing=preserve_aliasing)
        if normalize
        else oracle_trace
    )
    cand = (
        normalize_trace_whitelist_only(candidate_trace, preserve_aliasing=preserve_aliasing)
        if normalize
        else candidate_trace
    )
    diffs: list[TraceDiff] = []

    def _walk(a: Any, b: Any, path: str) -> None:
        if type(a) is not type(b):
            diffs.append(TraceDiff(path=path, kind="type_mismatch", expected=a, actual=b))
            return
        if isinstance(a, dict):
            a_keys = set(a.keys())
            b_keys = set(b.keys())
            for k in sorted(a_keys - b_keys, key=_dict_sort_key):
                diffs.append(TraceDiff(path=f"{path}.{k}", kind="missing_key", expected=a[k], actual=None))
            for k in sorted(b_keys - a_keys, key=_dict_sort_key):
                diffs.append(TraceDiff(path=f"{path}.{k}", kind="extra_key", expected=None, actual=b[k]))
            for k in sorted(a_keys & b_keys, key=_dict_sort_key):
                _walk(a[k], b[k], f"{path}.{k}")
            return
        if isinstance(a, (list, tuple)):
            if len(a) != len(b):
                diffs.append(TraceDiff(path=f"{path}.len", kind="length_mismatch", expected=len(a), actual=len(b)))
            for idx in range(min(len(a), len(b))):
                _walk(a[idx], b[idx], f"{path}[{idx}]")
            return
        if isinstance(a, float):
            if math.isnan(a) and math.isnan(b):
                return
            if strict_signed_zero and a == 0.0 and b == 0.0:
                if math.copysign(1.0, a) != math.copysign(1.0, b):
                    diffs.append(TraceDiff(path=path, kind="value_mismatch", expected=a, actual=b))
                return
        if a != b:
            diffs.append(TraceDiff(path=path, kind="value_mismatch", expected=a, actual=b))

    _walk(ref, cand, "$")
    return diffs


def _partition_indices(indices: list[int], n: int) -> list[list[int]]:
    """Partition `indices` into `n` balanced contiguous chunks (Zeller ddmin)."""
    base, rem = divmod(len(indices), n)
    chunks: list[list[int]] = []
    pos = 0
    for i in range(n):
        size = base + (1 if i < rem else 0)
        if size > 0:
            chunks.append(indices[pos : pos + size])
            pos += size
    return chunks


def minimize_steps_ddmin(
    steps: list[Any],
    fails_predicate: Callable[[list[Any]], bool],
) -> list[Any]:
    """Zeller's ddmin algorithm to shrink a failing scenario step list to a 1-minimal subset."""
    if not steps:
        return []

    cache: dict[tuple[int, ...], bool] = {}

    def _check(idxs: list[int]) -> bool:
        key = tuple(idxs)
        if key not in cache:
            cache[key] = bool(fails_predicate([steps[i] for i in idxs]))
        return cache[key]

    current = list(range(len(steps)))
    if not _check(current):
        return list(steps)

    n = 2
    while len(current) >= 2:
        chunks = _partition_indices(current, min(n, len(current)))
        reduced = False

        # 1. Try each chunk alone
        for chunk in chunks:
            if chunk and _check(chunk):
                current = chunk
                n = 2
                reduced = True
                break
        if reduced:
            continue

        # 2. Try complements (removing one chunk); skip when len(chunks) <= 2 since
        # 2-chunk complements are identical to the individual chunks already tested above.
        if len(chunks) > 2:
            for idx in range(len(chunks)):
                complement = [item for j, c in enumerate(chunks) if j != idx for item in c]
                if complement and _check(complement):
                    current = complement
                    n = max(n - 1, 2)
                    reduced = True
                    break
        if reduced:
            continue

        if n >= len(current):
            break
        n = min(len(current), n * 2)

    return [steps[i] for i in current]
