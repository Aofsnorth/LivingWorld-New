#!/usr/bin/env python3
"""Unit & DSL schema verification tests for Java 26.3 & Bedrock 26.66 headless bots (WP F8+F9)."""
from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

DIFF_DIR = Path(__file__).resolve().parent
if str(DIFF_DIR) not in sys.path:
    sys.path.insert(0, str(DIFF_DIR))

import bedrock_bot
import difftest
import java_bot


class TestBotsAndScenarioDsl(unittest.TestCase):
    def test_java_bot_module_exports(self) -> None:
        self.assertIs(java_bot.Java263Bot, difftest.Java263Bot)
        self.assertEqual(java_bot.JAVA_PROTOCOL, 777)
        self.assertEqual(java_bot.JAVA_VERSION, "26.3")
        self.assertEqual(java_bot.JAVA_DATA_VERSION, 5023)

    def test_java_varint_and_block_pos_roundtrip(self) -> None:
        for val in (0, 1, 127, 128, 777, 35723, 2147483647):
            enc = difftest.encode_varint(val)
            dec, pos = difftest.decode_varint_from_buf(enc, 0)
            self.assertEqual(dec, val)
            self.assertEqual(pos, len(enc))

        for x, y, z in ((0, 64, 0), (-12, -64, 345), (1000, 319, -1000)):
            packed = int.from_bytes(difftest.pack_block_pos(x, y, z), "big", signed=False)
            ux, uy, uz = difftest.unpack_block_pos(packed)
            self.assertEqual((ux, uy, uz), (x, y, z))

    def test_bedrock_protocol_2225_constants_and_bot_class(self) -> None:
        self.assertTrue(hasattr(bedrock_bot, "Bedrock2666Bot"))
        self.assertEqual(bedrock_bot.BEDROCK_PROTOCOL, 2225)
        self.assertIn("26.66", str(bedrock_bot.BEDROCK_VERSION))

    def test_core_scenario_dsl_files_valid_json(self) -> None:
        scen_dir = DIFF_DIR / "scenarios"
        self.assertTrue(scen_dir.is_dir())
        files = sorted(scen_dir.glob("*.json"))
        self.assertGreaterEqual(len(files), 5)
        for sf in files:
            data = json.loads(sf.read_text(encoding="utf-8"))
            self.assertTrue(isinstance(data, (dict, list)), f"Unexpected JSON root in {sf.name}")

    def test_core_dsl_actions_present_across_scenarios(self) -> None:
        scen_dir = DIFF_DIR / "scenarios"
        joined = "\n".join(p.read_text(encoding="utf-8") for p in sorted(scen_dir.glob("*.json")))
        for required_token in ("core_scenarios.json", "containers_crafting.json", "block_physics.json"):
            self.assertTrue((scen_dir / required_token).is_file())
        for keyword in ("chest", "furnace", "move"):
            self.assertIn(keyword, joined.lower())


if __name__ == "__main__":
    unittest.main()
