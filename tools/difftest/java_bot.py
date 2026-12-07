#!/usr/bin/env python3
"""Headless Minecraft: Java Edition 26.3 (Protocol 777) Bot Client facade (WP F8).

Re-exports `Java263Bot` and wire-codec primitives from `difftest.py` so callers and
test suites can import `tools/difftest/java_bot.py` directly without duplicating
Protocol 777 packet logic.
"""
from __future__ import annotations

import struct
import sys
from pathlib import Path

_DIFF_DIR = Path(__file__).resolve().parent
if str(_DIFF_DIR) not in sys.path:
    sys.path.insert(0, str(_DIFF_DIR))

from difftest import (  # noqa: E402,F401
    Java263Bot,
    decode_string,
    decode_varint_from_buf,
    decode_varlong_from_buf,
    encode_string,
    encode_varint,
    pack_block_pos,
    unpack_block_pos,
    unpack_section_pos,
)

JAVA_VERSION = "26.3"
JAVA_PROTOCOL = 777
JAVA_DATA_VERSION = 5023

# Verified Java 26.3 (Protocol 777) Play clientbound packet IDs (reports/packets.json)
CB_PLAY_BLOCK_UPDATE = 0x08           # 8: minecraft:block_update
CB_PLAY_CONTAINER_CLOSE = 0x11        # 17: minecraft:container_close
CB_PLAY_CONTAINER_SET_CONTENT = 0x12  # 18: minecraft:container_set_content
CB_PLAY_OPEN_SCREEN = 0x3C            # 60: minecraft:open_screen
CB_PLAY_SECTION_BLOCKS_UPDATE = 0x56  # 86: minecraft:section_blocks_update
CB_PLAY_TICKING_STATE = 0x82          # 130: minecraft:ticking_state
CB_PLAY_TICKING_STEP = 0x83           # 131: minecraft:ticking_step


def decode_block_update_packet(data: bytes) -> tuple[tuple[int, int, int], int]:
    """Decode Protocol 777 `minecraft:block_update` (0x08) -> ((x, y, z), state_id)."""
    if len(data) < 9:
        raise ValueError(f"block_update payload too short: {len(data)} bytes")
    packed = struct.unpack_from(">Q", data, 0)[0]
    xyz = unpack_block_pos(packed)
    state_id, _ = decode_varint_from_buf(data, 8)
    if state_id < 0:
        raise ValueError(f"block_update state_id must be non-negative, got {state_id}")
    return xyz, state_id


def decode_section_blocks_update_packet(data: bytes) -> list[tuple[tuple[int, int, int], int]]:
    """Decode Protocol 777 `minecraft:section_blocks_update` (0x56) -> [((x, y, z), state_id), ...]."""
    if len(data) < 9:
        raise ValueError(f"section_blocks_update payload too short: {len(data)} bytes")
    packed_sec = struct.unpack_from(">Q", data, 0)[0]
    sx, sy, sz = unpack_section_pos(packed_sec)
    count, pos = decode_varint_from_buf(data, 8)
    if count < 0:
        raise ValueError(f"section_blocks_update count must be non-negative, got {count}")
    updates: list[tuple[tuple[int, int, int], int]] = []
    for _ in range(count):
        entry, pos = decode_varlong_from_buf(data, pos)
        if entry < 0:
            raise ValueError(f"section_blocks_update entry must be non-negative, got {entry}")
        local_pos = entry & 0xFFF
        state_id = entry >> 12
        lx = (local_pos >> 8) & 0xF
        lz = (local_pos >> 4) & 0xF
        ly = local_pos & 0xF
        updates.append((((sx << 4) + lx, (sy << 4) + ly, (sz << 4) + lz), state_id))
    return updates


def decode_open_screen_packet(data: bytes) -> dict[str, int | str]:
    """Decode Protocol 777 `minecraft:open_screen` (0x3C) -> {window_id, type, title}."""
    if len(data) < 2:
        raise ValueError(f"open_screen payload too short: {len(data)} bytes")
    wid, pos = decode_varint_from_buf(data, 0)
    wtype, pos = decode_varint_from_buf(data, pos)
    title = ""
    if pos + 3 <= len(data) and data[pos] == 0x08:  # Network NBT TAG_STRING
        tlen = struct.unpack_from(">H", data, pos + 1)[0]
        if pos + 3 + tlen <= len(data):
            title = data[pos + 3:pos + 3 + tlen].decode("utf-8", "replace")
    return {"window_id": wid, "type": wtype, "title": title}


def decode_container_close_packet(data: bytes) -> int:
    """Decode Protocol 777 `minecraft:container_close` (0x11) -> window_id."""
    if not data:
        raise ValueError("container_close payload is empty")
    wid, _ = decode_varint_from_buf(data, 0)
    return wid


__all__ = [
    "CB_PLAY_BLOCK_UPDATE",
    "CB_PLAY_CONTAINER_CLOSE",
    "CB_PLAY_CONTAINER_SET_CONTENT",
    "CB_PLAY_OPEN_SCREEN",
    "CB_PLAY_SECTION_BLOCKS_UPDATE",
    "CB_PLAY_TICKING_STATE",
    "CB_PLAY_TICKING_STEP",
    "JAVA_DATA_VERSION",
    "JAVA_PROTOCOL",
    "JAVA_VERSION",
    "Java263Bot",
    "decode_block_update_packet",
    "decode_container_close_packet",
    "decode_open_screen_packet",
    "decode_section_blocks_update_packet",
    "decode_string",
    "decode_varint_from_buf",
    "decode_varlong_from_buf",
    "encode_string",
    "encode_varint",
    "pack_block_pos",
    "unpack_block_pos",
    "unpack_section_pos",
]
