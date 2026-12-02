#!/usr/bin/env python3
"""Unit tests for Java 26.3 items shard 1 difftest scenarios (W13-CB01)."""

from __future__ import annotations

import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCENARIO_S1 = ROOT / "tools" / "difftest" / "scenarios" / "registry_items_s1.json"
SCENARIO_S2 = ROOT / "tools" / "difftest" / "scenarios" / "registry_items_s2.json"
BLOCK_TABLE_C = ROOT / "src" / "native" / "data" / "lw_block_table_26_3.c"

EXPECTED_TOTAL_ITEMS = 1658
EXPECTED_SHARD1_COUNT = 829
MAX_GIVE_BETWEEN_CLEARS = 24


def load_canonical_java_26_3_items() -> list[str]:
    """Extract all canonical Java 26.3 item IDs from src/native/data/lw_block_table_26_3.c."""
    text = BLOCK_TABLE_C.read_text(encoding="utf-8")
    m_cnt = re.search(r"#define\s+LW_ITEM_COUNT\s+(\d+)", text)
    if not m_cnt:
        raise AssertionError("LW_ITEM_COUNT macro not found in lw_block_table_26_3.c")
    count = int(m_cnt.group(1))

    ip = text.find("k_iname_pool")
    pool_bytes = bytes(int(x) for x in re.findall(r"\d+", text[text.find("{", ip) : text.find(";", ip)]))
    io = text.find("k_iname_off")
    offs = [int(x) for x in re.findall(r"\d+", text[text.find("{", io) : text.find(";", io)])]
    return sorted(pool_bytes[offs[i] : offs[i + 1]].decode("ascii") for i in range(count))


class TestRegistryItemsShard1(unittest.TestCase):
    def setUp(self) -> None:
        self.all_items = load_canonical_java_26_3_items()
        self.expected_s1 = self.all_items[: len(self.all_items) // 2]
        self.expected_s2 = self.all_items[len(self.all_items) // 2 :]
        self.scenarios = json.loads(SCENARIO_S1.read_text(encoding="utf-8"))

    def test_schema_and_unique_names(self) -> None:
        self.assertIsInstance(self.scenarios, list)
        self.assertGreater(len(self.scenarios), 0)
        seen_names: set[str] = set()
        for entry in self.scenarios:
            self.assertIsInstance(entry, dict)
            name = entry.get("name")
            self.assertIsInstance(name, str)
            self.assertTrue(name.strip())
            self.assertNotIn(name, seen_names, f"Duplicate scenario name: {name}")
            seen_names.add(name)
            steps = entry.get("steps")
            self.assertIsInstance(steps, list)
            self.assertGreater(len(steps), 0)
            self.assertEqual(entry.get("expect", {}).get("logged_in"), True)

    def test_exact_shard1_coverage_and_no_shard2_collision(self) -> None:
        self.assertEqual(len(self.all_items), EXPECTED_TOTAL_ITEMS)
        self.assertEqual(len(self.expected_s1), EXPECTED_SHARD1_COUNT)

        ref_items: list[str] = []
        give_items: list[str] = []
        for sc in self.scenarios:
            refs = sc.get("coverage_references", {}).get("item", [])
            ref_items.extend(refs)
            for step in sc["steps"]:
                if step.get("action") == "command":
                    cmd = step.get("cmd", "")
                    if cmd.startswith("give @s "):
                        give_items.append(cmd.split()[2])

        self.assertEqual(len(ref_items), EXPECTED_SHARD1_COUNT)
        self.assertEqual(len(set(ref_items)), EXPECTED_SHARD1_COUNT)
        self.assertEqual(sorted(ref_items), self.expected_s1)

        # All non-air shard 1 items are actively exercised via /give @s <item> 1
        expected_giveable = [x for x in self.expected_s1 if x != "minecraft:air"]
        self.assertEqual(len(give_items), len(expected_giveable))
        self.assertEqual(sorted(give_items), expected_giveable)

        # Zero collision with canonical shard 2 partition
        self.assertEqual(set(ref_items) & set(self.expected_s2), set())

        # If sibling shard 2 file exists, also verify zero file-level overlap
        if SCENARIO_S2.is_file():
            s2_data = json.loads(SCENARIO_S2.read_text(encoding="utf-8"))
            s2_items: set[str] = set()
            for sc in s2_data:
                s2_items.update(sc.get("coverage_references", {}).get("item", []))
                for step in sc.get("steps", []):
                    if step.get("action") == "command":
                        cmd = step.get("cmd", "")
                        if cmd.startswith("give @s "):
                            s2_items.add(cmd.split()[2])
            self.assertEqual(set(ref_items) & s2_items, set())

    def test_inventory_overflow_guard_clear_cadence(self) -> None:
        for sc in self.scenarios:
            consec_gives = 0
            for step in sc["steps"]:
                if step.get("action") != "command":
                    continue
                cmd = step.get("cmd", "").strip()
                if cmd == "clear @s":
                    consec_gives = 0
                elif cmd.startswith("give @s "):
                    consec_gives += 1
                    self.assertLessEqual(
                        consec_gives,
                        MAX_GIVE_BETWEEN_CLEARS,
                        f"{sc['name']} exceeded {MAX_GIVE_BETWEEN_CLEARS} consecutive /give commands without clear @s",
                    )


if __name__ == "__main__":
    unittest.main()
