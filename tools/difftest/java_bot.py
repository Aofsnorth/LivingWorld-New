#!/usr/bin/env python3
"""Headless Minecraft: Java Edition 26.3 (Protocol 777) Bot Client facade (WP F8).

Re-exports `Java263Bot` and wire-codec primitives from `difftest.py` so callers and
test suites can import `tools/difftest/java_bot.py` directly without duplicating
Protocol 777 packet logic.
"""
from __future__ import annotations

import sys
from pathlib import Path

_DIFF_DIR = Path(__file__).resolve().parent
if str(_DIFF_DIR) not in sys.path:
    sys.path.insert(0, str(_DIFF_DIR))

from difftest import (  # noqa: E402,F401
    Java263Bot,
    decode_varint_from_buf,
    encode_string,
    encode_varint,
    pack_block_pos,
    unpack_block_pos,
)

JAVA_VERSION = "26.3"
JAVA_PROTOCOL = 777
JAVA_DATA_VERSION = 5023

__all__ = [
    "JAVA_DATA_VERSION",
    "JAVA_PROTOCOL",
    "JAVA_VERSION",
    "Java263Bot",
    "decode_varint_from_buf",
    "encode_string",
    "encode_varint",
    "pack_block_pos",
    "unpack_block_pos",
]
