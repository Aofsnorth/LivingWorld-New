#!/usr/bin/env python3
"""Unit tests and negative controls for tools/difftest/worldgen_diff.py (VP-QA09 P0-1)."""
from __future__ import annotations

import json
import os
import struct
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

_THIS_DIR = os.path.dirname(os.path.abspath(__file__))
if _THIS_DIR not in sys.path:
    sys.path.insert(0, _THIS_DIR)

from difftest import encode_varint  # noqa: E402
import worldgen_diff as wd  # noqa: E402


def _build_indirect_paletted_bytes(bpe: int, palette: list[int], indices: list[int]) -> bytes:
    """Pack an indirect PalettedContainer payload (Protocol 777, no long-array length prefix)."""
    per_long = 64 // bpe
    num_longs = (len(indices) + per_long - 1) // per_long
    longs = [0] * num_longs
    for idx, pi in enumerate(indices):
        li = idx // per_long
        shift = (idx % per_long) * bpe
        longs[li] |= (pi & ((1 << bpe) - 1)) << shift
    buf = bytearray([bpe])
    buf.extend(encode_varint(len(palette)))
    for v in palette:
        buf.extend(encode_varint(v))
    for lv in longs:
        buf.extend(struct.pack(">Q", lv))
    return bytes(buf)


def _make_chunk_dict(cx: int, cz: int, block_id: int, biome_id: int, hm_val: int) -> dict:
    return {
        "cx": cx,
        "cz": cz,
        "heightmaps": {1: [hm_val] * 256, 4: [hm_val] * 256},
        "non_air_counts": [4096 if block_id != 0 else 0] * wd.SECTIONS_COUNT,
        "fluid_counts": [0] * wd.SECTIONS_COUNT,
        "blocks": [block_id] * wd.BLOCKS_PER_CHUNK,
        "biomes": [biome_id] * wd.BIOMES_PER_CHUNK,
        "sec_bytes_used": 0,
        "sec_bytes_total": 0,
    }


def _build_corrupt_chunk_packet_with_oob_palette(cx: int = 0, cz: int = 0) -> bytes:
    """Build a minimal CB 0x2E LevelChunkWithLight packet whose section 0 has an OOB palette index."""
    sec_buf = bytearray()
    # Section 0 header: non_air=1, fluid_cnt=0
    sec_buf.extend(struct.pack(">hh", 1, 0))
    # Indirect bpe=4, palette=[1, 2] (len 2), entry 0 uses OOB palette index 5!
    indices = [5] + [0] * (wd.BLOCKS_PER_SECTION - 1)
    sec_buf.extend(_build_indirect_paletted_bytes(4, [1, 2], indices))
    # Biome single-value container (bpe=0, val=0)
    sec_buf.extend(bytes([0]) + encode_varint(0))

    pkt = bytearray(struct.pack(">ii", cx, cz))
    pkt.extend(encode_varint(0))  # 0 heightmaps
    pkt.extend(encode_varint(len(sec_buf)))
    pkt.extend(sec_buf)
    return bytes(pkt)


class TestPalettedContainerDecode(unittest.TestCase):
    def test_single_value_and_valid_indirect_decode(self) -> None:
        sv = bytes([0]) + encode_varint(42)
        vals, pos = wd._decode_paletted_container(sv, 0, 16, max_indirect_bits=8, direct_bits_fallback=16)
        self.assertEqual(vals, [42] * 16)
        self.assertEqual(pos, len(sv))

        ind = _build_indirect_paletted_bytes(4, [10, 20, 30], [0, 1, 2, 1, 0, 2])
        vals2, pos2 = wd._decode_paletted_container(ind, 0, 6, max_indirect_bits=8, direct_bits_fallback=16)
        self.assertEqual(vals2, [10, 20, 30, 20, 10, 30])
        self.assertEqual(pos2, len(ind))

    def test_oob_palette_index_raises_value_error(self) -> None:
        """Negative control: OOB palette index MUST raise ValueError, never coerce to air (0)."""
        bad = _build_indirect_paletted_bytes(4, [1, 2], [0, 1, 7, 0])
        with self.assertRaises(ValueError) as ctx:
            wd._decode_paletted_container(bad, 0, 4, max_indirect_bits=8, direct_bits_fallback=16)
        self.assertIn("Out-of-bounds", str(ctx.exception))

    def test_empty_indirect_palette_raises_value_error(self) -> None:
        bad = _build_indirect_paletted_bytes(4, [], [0, 0, 0, 0])
        with self.assertRaises(ValueError) as ctx:
            wd._decode_paletted_container(bad, 0, 4, max_indirect_bits=8, direct_bits_fallback=16)
        self.assertIn("palette length", str(ctx.exception))

    def test_chunk_capture_bot_records_oob_palette_error(self) -> None:
        bot = wd.ChunkCaptureBot.__new__(wd.ChunkCaptureBot)
        bot.packet_counts = {}
        bot.chunks_received = 0
        bot.chunks = {}
        bot.chunk_decode_errors = []
        pkt = _build_corrupt_chunk_packet_with_oob_palette(3, -2)
        bot._handle_play_packet(0x2E, pkt)
        self.assertNotIn((3, -2), bot.chunks)
        self.assertEqual(len(bot.chunk_decode_errors), 1)
        self.assertIn("Out-of-bounds", bot.chunk_decode_errors[0])


class TestParityGateFailClosed(unittest.TestCase):
    def _base_report(self, pct: float = 100.0) -> dict:
        return {
            "total_target_chunks": 1,
            "total_common_chunks": 1,
            "vanilla_decode_errors": 0,
            "lw_decode_errors": 0,
            "block_match_pct": pct,
            "biome_match_pct": pct,
            "ws_heightmap_match_pct": pct,
            "mb_heightmap_match_pct": pct,
        }

    def test_full_parity_passes_gate(self) -> None:
        ok, failures = wd.evaluate_parity_gate(self._base_report(100.0), min_parity=95.0)
        self.assertTrue(ok)
        self.assertEqual(failures, [])

    def test_zero_parity_fails_closed(self) -> None:
        """Negative control: 0% parity MUST fail closed."""
        ok, failures = wd.evaluate_parity_gate(self._base_report(0.0), min_parity=95.0)
        self.assertFalse(ok)
        self.assertGreaterEqual(len(failures), 4)

    def test_below_threshold_fails_closed(self) -> None:
        rep = self._base_report(100.0)
        rep["biome_match_pct"] = 80.0
        ok, failures = wd.evaluate_parity_gate(rep, min_parity=95.0)
        self.assertFalse(ok)
        self.assertTrue(any("Biome" in f for f in failures))

    def test_decode_error_fails_closed_even_at_100_pct(self) -> None:
        rep = self._base_report(100.0)
        rep["lw_decode_errors"] = 1
        ok, failures = wd.evaluate_parity_gate(rep, min_parity=95.0)
        self.assertFalse(ok)
        self.assertTrue(any("LivingWorld chunk decode errors" in f for f in failures))

    def test_zero_chunks_compared_fails_closed(self) -> None:
        rep = self._base_report(100.0)
        rep["total_common_chunks"] = 0
        ok, failures = wd.evaluate_parity_gate(rep, min_parity=95.0)
        self.assertFalse(ok)
        self.assertTrue(any("No chunks compared" in f for f in failures))

    def test_main_exits_nonzero_on_zero_parity_and_zero_on_full_parity(self) -> None:
        """End-to-end CLI negative & positive control via mocked chunk captures."""
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            dummy_jar = tmp / "server.jar"
            dummy_bin = tmp / "livingworld.exe"
            dummy_jar.write_bytes(b"jar")
            dummy_bin.write_bytes(b"bin")
            json_fail = tmp / "fail.json"
            json_pass = tmp / "pass.json"

            v_chunk = {(0, 0): _make_chunk_dict(0, 0, block_id=1, biome_id=0, hm_val=70)}
            lw_zero = {(0, 0): _make_chunk_dict(0, 0, block_id=2, biome_id=1, hm_val=64)}
            lw_match = {(0, 0): _make_chunk_dict(0, 0, block_id=1, biome_id=0, hm_val=70)}
            reg = ["minecraft:plains", "minecraft:desert"]

            # Negative control: 0% parity -> exit 1
            with mock.patch.object(wd, "capture_vanilla_chunks", return_value=(v_chunk, reg, [], 0.1)), \
                 mock.patch.object(wd, "capture_livingworld_chunks", return_value=(lw_zero, reg, [], 0.1)):
                rc = wd.main([
                    "--seeds", "42",
                    "--radius", "0",
                    "--jar", str(dummy_jar),
                    "--lw-bin", str(dummy_bin),
                    "--blocks-json", str(tmp / "missing_blocks.json"),
                    "--json-out", str(json_fail),
                ])
            self.assertEqual(rc, 1)
            fail_data = json.loads(json_fail.read_text(encoding="utf-8"))
            self.assertFalse(fail_data["parity_passed"])
            self.assertEqual(fail_data["block_match_pct"], 0.0)

            # Positive control: 100% parity -> exit 0
            with mock.patch.object(wd, "capture_vanilla_chunks", return_value=(v_chunk, reg, [], 0.1)), \
                 mock.patch.object(wd, "capture_livingworld_chunks", return_value=(lw_match, reg, [], 0.1)):
                rc2 = wd.main([
                    "--seeds", "42",
                    "--radius", "0",
                    "--jar", str(dummy_jar),
                    "--lw-bin", str(dummy_bin),
                    "--blocks-json", str(tmp / "missing_blocks.json"),
                    "--json-out", str(json_pass),
                ])
            self.assertEqual(rc2, 0)
            pass_data = json.loads(json_pass.read_text(encoding="utf-8"))
            self.assertTrue(pass_data["parity_passed"])
            self.assertEqual(pass_data["block_match_pct"], 100.0)


if __name__ == "__main__":
    unittest.main()
