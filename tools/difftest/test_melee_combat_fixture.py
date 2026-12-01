import unittest

from melee_combat_fixture import decode_set_entity_motion, motion_signature


class MeleeMotionTest(unittest.TestCase):
    def test_observer_motion_is_victim_gravity_before_health_metadata(self):
        # Vanilla 26.3 unarmed hit: the observer sees the victim's retained velocity.
        damage = {"packet": "minecraft:damage_event", "data": {"entity_id": 2}}
        metadata = {"packet": "minecraft:set_entity_data", "data": {"health": 19.0}}
        velocity = decode_set_entity_motion("02f9ff7ffeebed")
        self.assertEqual(velocity["entity_id"], 2)
        self.assertEqual(velocity["vector"], [0.0, -0.078374, 0.0])

        motion = {"packet": "minecraft:set_entity_motion", "data": velocity}
        expected = motion_signature([damage, motion, metadata])
        self.assertNotEqual(expected, motion_signature([damage, metadata]))
        self.assertNotEqual(expected, motion_signature([damage, metadata, motion]))

        knockback = {"packet": "minecraft:set_entity_motion",
                     "data": decode_set_entity_motion("02c1cc7fff5c5a")}
        self.assertNotEqual(expected, motion_signature([damage, knockback, metadata]))
