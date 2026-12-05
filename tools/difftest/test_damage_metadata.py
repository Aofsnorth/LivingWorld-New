#!/usr/bin/env python3
"""Regression for the observed Java 26.3 instant-health metadata bodies."""
import os
import struct
import tempfile
import unittest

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
            try:
                os.chdir(tmpdir)
                names, damage_id, sound_id = load_feedback_registry("cactus")
            finally:
                os.chdir(orig_cwd)
        self.assertIn("minecraft:set_health", names.values())
        self.assertIsInstance(damage_id, int)
        self.assertGreaterEqual(damage_id, 0)
        self.assertIsInstance(sound_id, int)
        self.assertGreaterEqual(sound_id, 0)


if __name__ == '__main__':
    unittest.main()
