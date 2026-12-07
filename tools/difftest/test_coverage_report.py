#!/usr/bin/env python3
"""Unit tests and negative controls for tools/difftest/coverage_report.py (VP-QA09)."""
from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path

DIFF_DIR = Path(__file__).resolve().parent
if str(DIFF_DIR) not in sys.path:
    sys.path.insert(0, str(DIFF_DIR))

import coverage_report


def _write_minimal_fixture(root: Path) -> tuple[Path, Path, Path, Path]:
    """Create a minimal synthetic MC 26.3 registry/data/scenario/test tree."""
    reports_dir = root / "reports"
    data_dir = root / "data"
    scenarios_dir = root / "scenarios"
    tests_dir = root / "tests"
    reports_dir.mkdir(parents=True)
    data_dir.mkdir(parents=True)
    scenarios_dir.mkdir(parents=True)
    tests_dir.mkdir(parents=True)

    registries_json = {
        "minecraft:block": {
            "entries": {
                "minecraft:stone": {"protocol_id": 0},
                "minecraft:dirt": {"protocol_id": 1},
                "minecraft:diamond_block": {"protocol_id": 2},
                "minecraft:emerald_block": {"protocol_id": 3},
                "minecraft:gold_block": {"protocol_id": 4},
            }
        },
        "minecraft:item": {
            "entries": {
                "minecraft:stick": {"protocol_id": 0},
                "minecraft:apple": {"protocol_id": 1},
            }
        },
        "minecraft:entity_type": {"entries": {}},
        "minecraft:mob_effect": {"entries": {}},
        "minecraft:potion": {"entries": {}},
        "minecraft:particle_type": {"entries": {}},
        "minecraft:sound_event": {"entries": {}},
    }
    blocks_json = {
        "minecraft:stone": {"states": [{"id": 1}]},
        "minecraft:dirt": {"states": [{"id": 2}]},
        "minecraft:diamond_block": {"states": [{"id": 3}]},
        "minecraft:emerald_block": {"states": [{"id": 4}]},
        "minecraft:gold_block": {"states": [{"id": 5}]},
    }
    packets_json = {
        "play": {
            "clientbound": {
                "minecraft:block_update": {"protocol_id": 0},
                "minecraft:explode": {"protocol_id": 1},
            },
            "serverbound": {
                "minecraft:chat_command": {"protocol_id": 0},
            },
        }
    }
    commands_json = {
        "type": "root",
        "children": {
            "setblock": {"type": "literal"},
            "give": {"type": "literal"},
        },
    }

    (reports_dir / "registries.json").write_text(json.dumps(registries_json), encoding="utf-8")
    (reports_dir / "blocks.json").write_text(json.dumps(blocks_json), encoding="utf-8")
    (reports_dir / "packets.json").write_text(json.dumps(packets_json), encoding="utf-8")
    (reports_dir / "commands.json").write_text(json.dumps(commands_json), encoding="utf-8")
    return reports_dir, data_dir, scenarios_dir, tests_dir


class TestGooseCommentStripping(unittest.TestCase):
    def test_strip_line_and_block_comments_preserves_strings(self) -> None:
        src = (
            'let a = "minecraft:stone"; // "minecraft:diamond_block" blocks::DIAMOND_BLOCK\n'
            '/* multiline comment with "minecraft:emerald_block" and\n'
            '   item::ITEM_APPLE and java_packets::CB_PLAY_EXPLODE */\n'
            'let url = "https://example.com/*not_a_comment*/";\n'
            'let esc = "quote \\" // still inside string";\n'
            'let b = "minecraft:dirt";\n'
        )
        stripped = coverage_report._strip_goose_comments(src)
        self.assertIn('"minecraft:stone"', stripped)
        self.assertIn('"minecraft:dirt"', stripped)
        self.assertIn('"https://example.com/*not_a_comment*/"', stripped)
        self.assertIn('"quote \\" // still inside string"', stripped)
        self.assertNotIn("diamond_block", stripped)
        self.assertNotIn("DIAMOND_BLOCK", stripped)
        self.assertNotIn("emerald_block", stripped)
        self.assertNotIn("ITEM_APPLE", stripped)
        self.assertNotIn("CB_PLAY_EXPLODE", stripped)
        # Line count is preserved across stripped multiline block comments.
        self.assertEqual(src.count("\n"), stripped.count("\n"))

    def test_commented_out_ids_cannot_inflate_goose_test_coverage(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            reports_dir, data_dir, _, tests_dir = _write_minimal_fixture(Path(tmp))
            registries, _ = coverage_report.load_registries(str(reports_dir), str(data_dir))
            (tests_dir / "test_negative_control.goose").write_text(
                "// Negative control: commented IDs must never count as covered.\n"
                '// let fake1 = "minecraft:diamond_block";\n'
                "// let fake2 = blocks::EMERALD_BLOCK;\n"
                "/*\n"
                ' * let fake3 = "minecraft:gold_block";\n'
                " * let fake4 = item::ITEM_APPLE;\n"
                " * let fake5 = java_packets::CB_PLAY_EXPLODE;\n"
                ' * let fake6 = "/give @s minecraft:apple";\n'
                " */\n"
                'let real_blk = "minecraft:dirt";\n'
                'let real_item = item::id_by_name("stick");\n',
                encoding="utf-8",
            )

            cov, test_files, _ = coverage_report.scan_goose_tests(str(tests_dir), registries)
            self.assertEqual(test_files, ["test_negative_control.goose"])
            self.assertIn("minecraft:dirt", cov["block"])
            self.assertIn("minecraft:stick", cov["item"])
            # Negative controls: none of the commented-out IDs may appear.
            self.assertNotIn("minecraft:diamond_block", cov["block"])
            self.assertNotIn("minecraft:emerald_block", cov["block"])
            self.assertNotIn("minecraft:gold_block", cov["block"])
            self.assertNotIn("minecraft:apple", cov["item"])
            self.assertNotIn("play/clientbound/minecraft:explode", cov["packet"])
            self.assertNotIn("give", cov["command"])


class TestScenarioValidationNegativeControls(unittest.TestCase):
    def test_unknown_registry_in_coverage_references_raises(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            reports_dir, data_dir, scenarios_dir, _ = _write_minimal_fixture(Path(tmp))
            registries, _ = coverage_report.load_registries(str(reports_dir), str(data_dir))
            (scenarios_dir / "bad_reg.json").write_text(
                json.dumps([{"name": "bad", "coverage_references": {"nonexistent_reg": ["x"]}}]),
                encoding="utf-8",
            )
            with self.assertRaises(ValueError):
                coverage_report.scan_scenarios(str(scenarios_dir), registries)

    def test_unknown_entry_in_coverage_references_raises(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            reports_dir, data_dir, scenarios_dir, _ = _write_minimal_fixture(Path(tmp))
            registries, _ = coverage_report.load_registries(str(reports_dir), str(data_dir))
            (scenarios_dir / "bad_entry.json").write_text(
                json.dumps([{"name": "bad", "coverage_references": {"block": ["minecraft:does_not_exist"]}}]),
                encoding="utf-8",
            )
            with self.assertRaises(ValueError):
                coverage_report.scan_scenarios(str(scenarios_dir), registries)


class TestStrictFiveTierSplit(unittest.TestCase):
    def test_static_and_runtime_t0_to_t4_partition_invariants(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            reports_dir, data_dir, scenarios_dir, tests_dir = _write_minimal_fixture(Path(tmp))

            # Scenario covers minecraft:stone and minecraft:gold_block (via setblock + coverage_references).
            (scenarios_dir / "sc_basic.json").write_text(
                json.dumps(
                    [
                        {
                            "name": "place_stone",
                            "steps": [{"action": "command", "cmd": "/setblock 0 64 0 minecraft:stone"}],
                            "coverage_references": {"block": ["minecraft:gold_block"]},
                        }
                    ]
                ),
                encoding="utf-8",
            )
            # Goose test covers minecraft:dirt (T1 only) and minecraft:stone (also in scenario -> must stay T2),
            # while minecraft:diamond_block is commented out (must remain T0).
            (tests_dir / "test_blocks.goose").write_text(
                'let live_dirt = "minecraft:dirt";\n'
                'let also_stone = "minecraft:stone";\n'
                '// let commented_diamond = "minecraft:diamond_block";\n',
                encoding="utf-8",
            )

            report = coverage_report.build_report(
                str(reports_dir), str(data_dir), str(scenarios_dir), str(tests_dir)
            )
            blk_tiers = report["summary"]["block"]["tiers"]
            self.assertEqual(
                blk_tiers,
                {
                    "T0_uncovered": 2,          # diamond_block (commented) + emerald_block (absent)
                    "T1_unit_test_only": 1,     # dirt
                    "T2_scenario_declared": 2,  # stone + gold_block (stone not double-counted in T1)
                    "T3_runtime_observed": 0,
                    "T4_strict_certified": 0,
                },
            )
            for reg, stats in report["summary"].items():
                tier_sum = sum(stats["tiers"].values())
                self.assertEqual(tier_sum, stats["total"], f"tier sum mismatch for {reg}")
            self.assertEqual(report["tiers"]["T3_runtime_observed"], 0)
            self.assertEqual(report["tiers"]["T4_strict_certified"], 0)

            summary_txt = coverage_report.format_summary_text(report)
            self.assertIn("STATIC REFERENCES ONLY", summary_txt)
            self.assertIn("5-Tier Split:", summary_txt)
            self.assertIn("T3(runtime_observed)=0", summary_txt)
            self.assertIn("T4(strict_certified)=0", summary_txt)

            # Promote stone (T3) and gold_block (T4) via runtime observations.
            runtime = {
                "summary": {
                    "block": {"strict_certified": 1},
                },
                "details": {
                    "block": {
                        "observed_on_both": {
                            "minecraft:stone": ["exec#1"],
                            "minecraft:gold_block": ["exec#1"],
                        }
                    }
                },
            }
            coverage_report.apply_runtime_tiers(report, runtime)
            blk_tiers_rt = report["summary"]["block"]["tiers"]
            self.assertEqual(
                blk_tiers_rt,
                {
                    "T0_uncovered": 2,          # diamond_block + emerald_block
                    "T1_unit_test_only": 1,     # dirt
                    "T2_scenario_declared": 0,  # both stone & gold_block promoted out of T2
                    "T3_runtime_observed": 1,   # stone (observed, not strict certified)
                    "T4_strict_certified": 1,   # gold_block (strict certified)
                },
            )
            for reg, stats in report["summary"].items():
                self.assertEqual(sum(stats["tiers"].values()), stats["total"], f"post-rt mismatch for {reg}")
            self.assertEqual(report["tiers"]["T3_runtime_observed"], 1)
            self.assertEqual(report["tiers"]["T4_strict_certified"], 1)

    def test_require_scenarios_cli_fails_when_entries_uncovered(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            reports_dir, data_dir, scenarios_dir, tests_dir = _write_minimal_fixture(Path(tmp))
            rc = coverage_report.main(
                [
                    "--reports-dir", str(reports_dir),
                    "--data-dir", str(data_dir),
                    "--scenarios-dir", str(scenarios_dir),
                    "--tests-dir", str(tests_dir),
                    "--require-scenarios",
                ]
            )
            self.assertEqual(rc, 1)


if __name__ == "__main__":
    unittest.main()
