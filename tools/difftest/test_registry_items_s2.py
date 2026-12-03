#!/usr/bin/env python3
"""Regression & schema validation tests for Java 26.3 items shard 2 scenarios."""

from __future__ import annotations

import json
import pathlib
import re
import shutil
import sys
import tempfile
import unittest

DIFFTEST_DIR = pathlib.Path(__file__).resolve().parent
REPO_ROOT = DIFFTEST_DIR.parents[1]
SCENARIO_PATH = DIFFTEST_DIR / "scenarios" / "registry_items_s2.json"
SIBLING_S1_PATH = DIFFTEST_DIR / "scenarios" / "registry_items_s1.json"
C_TABLE_PATH = REPO_ROOT / "src" / "native" / "data" / "lw_block_table_26_3.c"

if str(DIFFTEST_DIR) not in sys.path:
    sys.path.insert(0, str(DIFFTEST_DIR))

import coverage_report  # noqa: E402


def _load_canonical_java_26_3_items() -> list[str]:
    text = C_TABLE_PATH.read_text(encoding="utf-8")
    pool_m = re.search(r"k_iname_pool\[\d+\]\s*=\s*\{(.*?)\};", text, re.S)
    offs_m = re.search(r"k_iname_off\[[^\]]*\]\s*=\s*\{(.*?)\};", text, re.S)
    if not pool_m or not offs_m:
        raise AssertionError("Could not parse k_iname_pool/k_iname_off from lw_block_table_26_3.c")
    raw = bytes(int(tok) for tok in re.findall(r"\d+", pool_m.group(1)))
    offs = [int(tok) for tok in re.findall(r"\d+", offs_m.group(1))]
    return sorted(raw[offs[i] : offs[i + 1]].decode("utf-8") for i in range(len(offs) - 1))


class RegistryItemsShard2Tests(unittest.TestCase):
    def test_schema_and_partition_integrity(self) -> None:
        all_items = _load_canonical_java_26_3_items()
        self.assertEqual(len(all_items), 1658)
        mid = len(all_items) // 2
        expected_s1 = set(all_items[:mid])
        expected_s2 = all_items[mid:]
        self.assertEqual(len(expected_s2), 829)

        data = json.loads(SCENARIO_PATH.read_text(encoding="utf-8"))
        self.assertIsInstance(data, list)
        self.assertGreater(len(data), 0)

        seen_names: set[str] = set()
        covered_items: list[str] = []

        for idx, entry in enumerate(data):
            self.assertIsInstance(entry, dict, f"entry[{idx}] must be an object")
            name = entry.get("name")
            self.assertIsInstance(name, str)
            self.assertTrue(name.strip(), f"entry[{idx}] missing non-empty name")
            self.assertNotIn(name, seen_names, f"duplicate scenario name {name}")
            seen_names.add(name)

            self.assertEqual(entry.get("area"), "15_registries_items")
            steps = entry.get("steps")
            self.assertIsInstance(steps, list)
            self.assertGreater(len(steps), 0)
            self.assertEqual(steps[0], {"action": "command", "cmd": "clear @s"})

            give_items = [
                st["cmd"].split()[2]
                for st in steps
                if st.get("action") == "command" and st.get("cmd", "").startswith("give @s ")
            ]
            # Keep every batch <= 32 items so it fits cleanly inside the 36-slot player inventory
            self.assertGreater(len(give_items), 0)
            self.assertLessEqual(len(give_items), 32)

            cov_refs = entry.get("coverage_references", {}).get("item", [])
            self.assertEqual(cov_refs, give_items)
            covered_items.extend(give_items)

        self.assertEqual(len(covered_items), len(set(covered_items)), "duplicate items in shard 2")
        self.assertEqual(covered_items, expected_s2)
        self.assertEqual(set(covered_items) & expected_s1, set(), "shard 2 must not overlap shard 1")

        if SIBLING_S1_PATH.is_file():
            s1_data = json.loads(SIBLING_S1_PATH.read_text(encoding="utf-8"))
            s1_items = {
                st["cmd"].split()[2]
                for sc in s1_data
                for st in sc.get("steps", [])
                if st.get("action") == "command" and st.get("cmd", "").startswith("give @s ")
            }
            self.assertEqual(set(covered_items) & s1_items, set(), "s1/s2 file overlap detected")

    def test_coverage_scanner_recognizes_all_shard2_items(self) -> None:
        all_items = _load_canonical_java_26_3_items()
        registries = {
            "block": [],
            "block_state": [],
            "item": all_items,
            "entity_type": [],
            "enchantment": [],
            "mob_effect": [],
            "potion": [],
            "biome": [],
            "packet": [],
            "command": ["clear", "give"],
            "damage_type": [],
            "recipe": [],
            "loot_table": [],
            "advancement": [],
            "structure": [],
            "particle": [],
            "sound": [],
        }
        with tempfile.TemporaryDirectory() as tmpdir:
            shutil.copy2(SCENARIO_PATH, pathlib.Path(tmpdir) / SCENARIO_PATH.name)
            cov, files = coverage_report.scan_scenarios(tmpdir, registries)
        self.assertEqual(files, ["registry_items_s2.json"])
        s2_hits = {
            item
            for item, refs in cov["item"].items()
            if any(ref.startswith("scenario:registry_items_s2.json#") for ref in refs)
        }
        self.assertEqual(s2_hits, set(all_items[len(all_items) // 2 :]))
        self.assertEqual(set(cov["command"].keys()), {"clear", "give"})


if __name__ == "__main__":
    unittest.main()
