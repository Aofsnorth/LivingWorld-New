#!/usr/bin/env python3
"""Verification tests for Java 26.3 registry/state/data codegen (WP F3).

Proves:
  1. Official Java 26.3 server.jar reports ingest cleanly (blocks, registries, packets, data).
  2. 0 k_bname_default_state mismatches across all 1,286 blocks and 35,723 states.
  3. All lw_block_table_26_3.c tables (names, state->name, state->props, #defines, items, biomes) match official reports.
  4. lw_java_26_3_sync.c regenerates deterministically and byte-for-byte identically to committed source.
  5. Hand-edited/mutated C LUTs are caught by --check mode.
  6. generated_damage_feedback.goose matches official 26.3 registry IDs.
"""
import hashlib
import json
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
import gen_registries  # noqa: E402


def find_java_reports_dir() -> Path:
    """Locate .cache/mc-26.3/generated/reports in repo root or parent (worktree-safe)."""
    for base in [REPO_ROOT, *REPO_ROOT.parents]:
        cand = base / ".cache" / "mc-26.3" / "generated" / "reports"
        if (cand / "blocks.json").is_file() and (cand / "registries.json").is_file():
            return cand
    raise FileNotFoundError("Could not locate .cache/mc-26.3/generated/reports")


class TestJava263Codegen(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        try:
            cls.reports_dir = find_java_reports_dir()
        except FileNotFoundError as exc:
            raise unittest.SkipTest(f"Offline CI: {exc}") from exc
        cls.regs_json = json.loads((cls.reports_dir / "registries.json").read_text(encoding="utf-8"))
        cls.blocks_json = json.loads((cls.reports_dir / "blocks.json").read_text(encoding="utf-8"))
        cls.packets_json = json.loads((cls.reports_dir / "packets.json").read_text(encoding="utf-8"))
        cls.block_table_c = REPO_ROOT / "src" / "native" / "data" / "lw_block_table_26_3.c"
        cls.java_sync_c = REPO_ROOT / "src" / "native" / "data" / "lw_java_26_3_sync.c"
        cls.damage_goose = REPO_ROOT / "src" / "protocol" / "java_packets" / "generated_damage_feedback.goose"

    def test_01_official_reports_counts(self):
        self.assertEqual(len(self.blocks_json), 1286)
        max_sid = max(st["id"] for entry in self.blocks_json.values() for st in entry["states"])
        self.assertEqual(max_sid + 1, 35723)
        self.assertEqual(len(self.regs_json["minecraft:item"]["entries"]), 1658)
        self.assertEqual(self.packets_json["configuration"]["clientbound"]["minecraft:registry_data"]["protocol_id"], 7)
        self.assertEqual(self.packets_json["configuration"]["clientbound"]["minecraft:update_tags"]["protocol_id"], 14)

    def test_02_block_table_zero_default_state_mismatches(self):
        java_states, default_states, _ = gen_registries.patch_java_block_table(
            str(self.reports_dir), str(self.block_table_c), check=True
        )
        self.assertEqual(len(java_states), 35723)
        self.assertEqual(len(default_states), 1286)

    def test_03_block_table_detects_and_repairs_hand_edit(self):
        with tempfile.TemporaryDirectory() as td:
            copy_c = Path(td) / "lw_block_table_26_3.c"
            original = self.block_table_c.read_text(encoding="utf-8")
            # Introduce a synthetic mismatch in k_bname_default_state[0]
            mutated = re.sub(
                r"(static const uint16_t k_bname_default_state\[1286\] = \{\n    )(\d+)",
                lambda m: f"{m.group(1)}{int(m.group(2)) + 1}",
                original,
                count=1,
            )
            self.assertNotEqual(mutated, original)
            copy_c.write_text(mutated, encoding="utf-8", newline="\n")

            # --check must fail on mutated file
            with self.assertRaises(ValueError):
                gen_registries.patch_java_block_table(str(self.reports_dir), str(copy_c), check=True)

            # patch mode must restore exact original default states
            gen_registries.patch_java_block_table(str(self.reports_dir), str(copy_c), check=False)
            gen_registries.patch_java_block_table(str(self.reports_dir), str(copy_c), check=True)
            self.assertEqual(copy_c.read_text(encoding="utf-8"), original)

    def test_04_java_sync_deterministic_byte_exact_regeneration(self):
        committed = self.java_sync_c.read_text(encoding="utf-8")
        committed_sha = hashlib.sha256(committed.encode("utf-8")).hexdigest()

        with tempfile.TemporaryDirectory() as td:
            out1 = Path(td) / "sync1.c"
            out2 = Path(td) / "sync2.c"
            gen_registries.generate_java_sync_c(str(self.reports_dir), self.regs_json, str(out1), check=False)
            gen_registries.generate_java_sync_c(str(self.reports_dir), self.regs_json, str(out2), check=False)
            b1 = out1.read_bytes()
            b2 = out2.read_bytes()
            self.assertEqual(b1, b2, "Regeneration is not deterministic")
            self.assertEqual(hashlib.sha256(b1).hexdigest(), committed_sha, "Committed lw_java_26_3_sync.c drifted")

            # Mutated copy must fail check=True
            out1.write_text(committed.replace("10023", "10024", 1), encoding="utf-8", newline="\n")
            with self.assertRaises(ValueError):
                gen_registries.generate_java_sync_c(str(self.reports_dir), self.regs_json, str(out1), check=True)

    def test_05_damage_feedback_ids_exact(self):
        gen_registries.generate_damage_feedback_ids(
            str(self.reports_dir),
            self.regs_json,
            sync_c_path=str(self.java_sync_c),
            out_goose_path=str(self.damage_goose),
            check=True,
        )

    def test_06_cli_check_java_only_passes(self):
        proc = subprocess.run(
            [
                sys.executable,
                str(REPO_ROOT / "tools" / "codegen" / "gen_registries.py"),
                "--check",
                "--java-only",
                "--java-reports",
                str(self.reports_dir),
            ],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
        )
        self.assertEqual(proc.returncode, 0, f"CLI --check failed:\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}")

    def test_07_moving_piston_and_piston_head_opacity_and_flags(self):
        """ICR-S3-BP8-01: moving_piston (12 states) and piston_head (24 states) have opacity=0 and no FLAG_REDSTONE_SOLID."""
        original = self.block_table_c.read_text(encoding="utf-8")
        light_vals = gen_registries._extract_c_ints(original, "k_bstate_light")
        flag_vals = gen_registries._extract_c_ints(original, "k_bstate_flags")

        moving_sids = [st["id"] for st in self.blocks_json["minecraft:moving_piston"]["states"]]
        head_sids = [st["id"] for st in self.blocks_json["minecraft:piston_head"]["states"]]
        self.assertEqual(len(moving_sids), 12)
        self.assertEqual(len(head_sids), 24)

        for sid in moving_sids + head_sids:
            self.assertEqual(light_vals[sid] & 0x0F, 0, f"Expected light_opacity=0 for state {sid}")
            self.assertEqual(flag_vals[sid] & 0x0800, 0, f"Expected FLAG_REDSTONE_SOLID=0 for state {sid}")

        # Verify --check catches and patch mode repairs a regressed moving_piston entry.
        with tempfile.TemporaryDirectory() as td:
            copy_c = Path(td) / "lw_block_table_26_3.c"
            bad_light = list(light_vals)
            bad_flags = list(flag_vals)
            for sid in moving_sids:
                bad_light[sid] = (bad_light[sid] & 0xF0) | 15
                bad_flags[sid] |= 0x0800

            m_light = re.search(r"(static const uint8_t k_bstate_light\[35723\] = \{\n)(.*?)(\n\};)", original, re.S)
            self.assertIsNotNone(m_light)
            mutated = original[:m_light.start(2)] + gen_registries.fmt_c_array(bad_light, per_line=24) + original[m_light.end(2):]
            m_flags = re.search(r"(static const uint16_t k_bstate_flags\[35723\] = \{\n)(.*?)(\n\};)", mutated, re.S)
            self.assertIsNotNone(m_flags)
            mutated = mutated[:m_flags.start(2)] + gen_registries.fmt_c_array(bad_flags, per_line=16) + mutated[m_flags.end(2):]
            self.assertNotEqual(mutated, original)
            copy_c.write_text(mutated, encoding="utf-8", newline="\n")

            with self.assertRaises(ValueError):
                gen_registries.patch_java_block_table(str(self.reports_dir), str(copy_c), check=True)

            gen_registries.patch_java_block_table(str(self.reports_dir), str(copy_c), check=False)
            gen_registries.patch_java_block_table(str(self.reports_dir), str(copy_c), check=True)
            self.assertEqual(copy_c.read_text(encoding="utf-8"), original)

    def test_08_light_lut_vanilla_26_3_overrides(self):
        """VP-W12-04 (VP-WS04): Verify all 104 k_bstate_light op/em nibble overrides and --check repair."""
        original = self.block_table_c.read_text(encoding="utf-8")
        light_vals = gen_registries._extract_c_ints(original, "k_bstate_light")

        # Verify representative canonical Java 26.3 state IDs directly.
        rep_expected = {
            105: ("minecraft:lava", 1, 15),
            18419: ("minecraft:kelp", 1, 0),
            18445: ("minecraft:kelp_plant", 1, 0),
            2370: ("minecraft:seagrass", 1, 0),
            2371: ("minecraft:tall_seagrass", 1, 0),
            2372: ("minecraft:tall_seagrass", 1, 0),
            8686: ("minecraft:glowstone", 15, 15),
            14739: ("minecraft:sea_lantern", 15, 15),
            8693: ("minecraft:jack_o_lantern", 15, 15),
            11198: ("minecraft:lava_cauldron", 0, 15),
            11202: ("minecraft:end_portal", 0, 15),
            16797: ("minecraft:end_gateway", 0, 15),
            35722: ("minecraft:firefly_bush", 0, 2),
        }
        for sid, (bname, exp_op, exp_em) in rep_expected.items():
            valid_sids = {st["id"] for st in self.blocks_json[bname]["states"]}
            self.assertIn(sid, valid_sids, f"State {sid} does not belong to {bname}")
            op = light_vals[sid] & 0x0F
            em = (light_vals[sid] >> 4) & 0x0F
            self.assertEqual((op, em), (exp_op, exp_em), f"{bname} state {sid}: got {(op, em)}, want {(exp_op, exp_em)}")

        # Exhaustively verify all 8 *_copper_grate (16 states) and all 8 *_copper_lantern (32 states) variants.
        copper_grates = sorted(k for k in self.blocks_json if k.endswith("copper_grate"))
        copper_lanterns = sorted(k for k in self.blocks_json if k.endswith("copper_lantern"))
        self.assertEqual(len(copper_grates), 8)
        self.assertEqual(len(copper_lanterns), 8)

        grate_count = 0
        for bname in copper_grates:
            for st in self.blocks_json[bname]["states"]:
                sid = st["id"]
                grate_count += 1
                self.assertEqual(
                    (light_vals[sid] & 0x0F, (light_vals[sid] >> 4) & 0x0F),
                    (0, 0),
                    f"{bname} state {sid} expected (op=0, em=0)",
                )
        self.assertEqual(grate_count, 16)

        lantern_count = 0
        for bname in copper_lanterns:
            for st in self.blocks_json[bname]["states"]:
                sid = st["id"]
                lantern_count += 1
                self.assertEqual(
                    (light_vals[sid] & 0x0F, (light_vals[sid] >> 4) & 0x0F),
                    (0, 15),
                    f"{bname} state {sid} expected (op=0, em=15)",
                )
        self.assertEqual(lantern_count, 32)

        # Exhaustively verify all 28 blocks / 104 distinct state IDs in JAVA_26_3_LIGHT_OVERRIDES.
        self.assertEqual(len(gen_registries.JAVA_26_3_LIGHT_OVERRIDES), 28)
        seen_sids: set[int] = set()
        for bname, (exp_op, exp_em) in gen_registries.JAVA_26_3_LIGHT_OVERRIDES.items():
            for st in self.blocks_json[bname]["states"]:
                sid = st["id"]
                self.assertNotIn(sid, seen_sids, f"Duplicate state ID {sid}")
                seen_sids.add(sid)
                self.assertEqual(
                    (light_vals[sid] & 0x0F, (light_vals[sid] >> 4) & 0x0F),
                    (exp_op, exp_em),
                    f"{bname} state {sid} mismatch",
                )
        self.assertEqual(len(seen_sids), 104)

        # Verify --check catches regressed entries and patch mode repairs them byte-identically.
        with tempfile.TemporaryDirectory() as td:
            copy_c = Path(td) / "lw_block_table_26_3.c"
            bad_light = list(light_vals)
            bad_light[105] = (15 << 4) | 0     # lava op 1 -> 0
            bad_light[8686] = (15 << 4) | 0    # glowstone op 15 -> 0
            bad_light[32878] = 15              # copper_grate op 0 -> 15
            bad_light[24205] = 0               # copper_lantern em 15 -> 0
            bad_light[35722] = 0               # firefly_bush em 2 -> 0

            m_light = re.search(r"(static const uint8_t k_bstate_light\[35723\] = \{\n)(.*?)(\n\};)", original, re.S)
            self.assertIsNotNone(m_light)
            mutated = (
                original[:m_light.start(2)]
                + gen_registries.fmt_c_array(bad_light, per_line=24)
                + original[m_light.end(2):]
            )
            self.assertNotEqual(mutated, original)
            copy_c.write_text(mutated, encoding="utf-8", newline="\n")

            with self.assertRaises(ValueError):
                gen_registries.patch_java_block_table(str(self.reports_dir), str(copy_c), check=True)

            gen_registries.patch_java_block_table(str(self.reports_dir), str(copy_c), check=False)
            gen_registries.patch_java_block_table(str(self.reports_dir), str(copy_c), check=True)
            self.assertEqual(copy_c.read_text(encoding="utf-8"), original)


if __name__ == "__main__":
    unittest.main(verbosity=2)
