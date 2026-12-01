"""Synthetic parser and phase evidence tests; no servers or expected vanilla timers."""
import copy
import struct
import unittest

from fire_contact_fixture import (
    DAMAGE, NAMES, TOTAL, behavior, block_updates, command_text, compare,
    feedback_wire, first_clear_offset, schedule, setup,
)


def vi(value):
    buf = bytearray()
    while value >= 128:
        buf.append((value & 127) | 128)
        value >>= 7
    buf.append(value)
    return bytes(buf)


def fixture():
    # Arbitrary synthetic state values; these do not define vanilla expectations.
    first = 100
    phases = {"contact": 6, "residual": 30, "extinguish": 60}
    after = []
    for i in range(TOTAL + 1):
        burning = 8 <= i < 65
        after.append({"tick": first + i, "health": str(20 - int(i >= 9) - int(i >= 40)),
                      "onFire": str(burning).lower(), "fireTicks": "123" if burning else "0"})
    hits = [{"packet": DAMAGE, "offset": 9, "damage_type": "in_fire", "wire_ns": 90},
            {"packet": DAMAGE, "offset": 40, "damage_type": "on_fire", "wire_ns": 400}]
    packets = {role: copy.deepcopy(hits) for role in NAMES}
    updates = {name: [{"updates": [{"ns": ns}]} for ns in (70, 310, 610)] for name in NAMES.values()}
    return after, packets, first, phases, updates


class FireFixtureTests(unittest.TestCase):
    def test_unavailable_motion_prevents_strict_pass(self):
        profile = {"behavior_failures": [], "states": [], "first_boundary": 100,
                   "packets": {role: [] for role in NAMES},
                   "feedback": {role: [] for role in NAMES},
                   "identities": {"DiffBot": 1, "Steve": 2},
                   "extinguish_observed_offset": 65, "block_transitions": {},
                   "motion_state_available": False}
        result = compare(profile, copy.deepcopy(profile))
        self.assertFalse(result["ok"])
        self.assertEqual(result["failures"], ["comparable internal motion state unavailable"])

    def test_physical_schedule(self):
        actions = schedule()
        self.assertEqual(len(actions), TOTAL)
        self.assertEqual([a["command"].split(":")[-1] for a in actions if a["command"]],
                         ["fire", "air", "water"])
        for candidate in (False, True):
            commands = [cmd for _, cmd in setup(candidate)] + [a["command"] for a in actions if a["command"]]
            self.assertFalse(any(c.startswith(("damage", "effect")) for c in commands))
            self.assertIn("setblock 0 99 0 minecraft:netherrack", commands)

    def test_actual_clear_time_not_prescribed(self):
        data = fixture()
        self.assertEqual(behavior(*data), [])
        self.assertEqual(first_clear_offset(data[0], data[2], data[3]["extinguish"]), 65)

    def test_missing_phase_and_recipient_fail(self):
        after, packets, first, phases, updates = fixture()
        packets["observer"].pop()
        self.assertTrue(behavior(after, packets, first, phases, updates))
        after, packets, first, phases, updates = fixture()
        packets["victim"][1]["damage_type"] = "in_fire"
        self.assertTrue(behavior(after, packets, first, phases, updates))
        after, packets, first, phases, updates = fixture()
        updates["DiffBot"][1]["updates"][0]["ns"] = 500
        self.assertTrue(behavior(after, packets, first, phases, updates))

    def test_natural_expiry_or_persistent_burn_fail(self):
        after, packets, first, phases, updates = fixture()
        after[60]["onFire"] = "false"
        after[60]["fireTicks"] = "0"
        self.assertTrue(any("water offer" in e for e in behavior(after, packets, first, phases, updates)))
        after, packets, first, phases, updates = fixture()
        after[-1]["onFire"] = "true"
        self.assertTrue(any("sustained" in e for e in behavior(after, packets, first, phases, updates)))

    def test_block_update_single_section_and_truncation(self):
        # Synthetic position (0,100,0), state 89, section (0,6,0), local y4.
        single = {"packet": "minecraft:block_update",
                  "payload": (struct.pack(">Q", 100) + vi(89)).hex()}
        section = {"packet": "minecraft:section_blocks_update",
                   "payload": (struct.pack(">Q", 6) + vi(1) + vi((89 << 12) | 4)).hex()}
        self.assertEqual(block_updates(single), [((0, 100, 0), 89)])
        self.assertEqual(block_updates(section), block_updates(single))
        for packet in (single, section):
            with self.assertRaises(ValueError):
                block_updates({**packet, "payload": packet["payload"][:-2]})

    def test_raw_feedback_retains_identity(self):
        packets = [
            {"ns": 1, "packet": "minecraft:set_entity_data", "payload": "01000001ff"},
            {"ns": 2, "packet": "minecraft:entity_event", "payload": "0000000143"},
            {"ns": 3, "packet": "minecraft:set_entity_data", "payload": "63000001ff"},
            {"ns": 4, "packet": "minecraft:set_health", "payload": "419000001440a00000"},
        ]
        rows = feedback_wire(packets, {"DiffBot": 1, "Steve": 2}, 1, 4)
        self.assertEqual([r["payload"] for r in rows], [packets[i]["payload"] for i in (0, 1, 3)])
        self.assertEqual(command_text({"payload": "03666f6f"}), "foo")
        with self.assertRaises(ValueError):
            command_text({"payload": "04666f6f"})


if __name__ == "__main__":
    unittest.main()
