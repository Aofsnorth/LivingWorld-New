#!/usr/bin/env python3
"""Regression for the observed Java 26.3 instant-health metadata bodies."""
import json
import os
from pathlib import Path
import struct
import tempfile
import unittest
from unittest import mock

import damage_feedback
from damage_feedback import load_feedback_registry
from damage_metadata import decode_metadata


class DamageMetadataTest(unittest.TestCase):
    def test_particle_lifecycle(self):
        # Actual oracle bodies from effects-oracle-cactus-ticks-r2.json.
        self.assertEqual(decode_metadata(bytes.fromhex('010a11011cfff82423ff'), 1, 28),
                         [[10, '[ColorParticleOption:fff82423]']])
        self.assertEqual(decode_metadata(bytes.fromhex('010903419000000a1100ff'), 1, 28),
                         [[9, 18.0], [10, '[]']])

    def test_other_entity(self):
        self.assertIsNone(decode_metadata(bytes.fromhex('020a11011cfff82423ff'), 1, 28))

    def test_unknown_particle_and_malformed_list(self):
        for raw in ('010a11011dfff82423ff', '010a11021cfff82423ff',
                    '010a11011cfff82423', '010a1100ff00'):
            with self.subTest(raw=raw), self.assertRaises((ValueError, struct.error)):
                decode_metadata(bytes.fromhex(raw), 1, 28)

    def test_load_feedback_registry_independent_of_cwd(self):
        orig_cwd = os.getcwd()
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            fake_repo = root / "repo"
            reports = fake_repo / ".cache/mc-26.3/generated/reports"
            damage_dir = fake_repo / ".cache/mc-26.3/generated/data/minecraft/damage_type"
            fake_module = fake_repo / "tools/difftest/damage_feedback.py"
            other_cwd = root / "elsewhere"
            reports.mkdir(parents=True)
            damage_dir.mkdir(parents=True)
            fake_module.parent.mkdir(parents=True)
            other_cwd.mkdir()
            (reports / "packets.json").write_text(
                json.dumps({"play": {"clientbound": {"minecraft:set_health": {"protocol_id": 99}}}}),
                encoding="utf-8",
            )
            (reports / "registries.json").write_text(
                json.dumps({
                    "minecraft:sound_event": {
                        "entries": {
                            "minecraft:entity.player.hurt": {"protocol_id": 42},
                            "minecraft:entity.player.hurt_on_fire": {"protocol_id": 43},
                        }
                    }
                }),
                encoding="utf-8",
            )
            for name in ("cactus", "hot_floor", "lava"):
                (damage_dir / f"{name}.json").write_text("{}", encoding="utf-8")
            fake_module.write_text("", encoding="utf-8")
            try:
                os.chdir(other_cwd)
                with mock.patch.object(damage_feedback, "__file__", str(fake_module)):
                    names, damage_id, sound_id = load_feedback_registry("cactus")
                    self.assertEqual(names, {99: "minecraft:set_health"})
                    self.assertEqual(damage_id, 0)
                    self.assertEqual(sound_id, 42)
                    _, magma_id, fire_sound_id = load_feedback_registry("magma")
                    self.assertEqual(magma_id, 1)
                    self.assertEqual(fire_sound_id, 43)
                real_reports = Path(damage_feedback.__file__).resolve().parents[2] / ".cache/mc-26.3/generated/reports"
                if (real_reports / "packets.json").is_file():
                    r_names, r_damage_id, r_sound_id = load_feedback_registry("cactus")
                    self.assertIn("minecraft:set_health", r_names.values())
                    self.assertIsInstance(r_damage_id, int)
                    self.assertGreaterEqual(r_damage_id, 0)
                    self.assertIsInstance(r_sound_id, int)
                    self.assertGreaterEqual(r_sound_id, 0)
            finally:
                os.chdir(orig_cwd)


if __name__ == '__main__':
    unittest.main()
