#!/usr/bin/env python3
"""Regression for the observed Java 26.3 instant-health metadata bodies."""
import json
import os
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest import mock

_DIFF_DIR = str(Path(__file__).resolve().parent)
if _DIFF_DIR not in sys.path:
    sys.path.insert(0, _DIFF_DIR)

import damage_feedback
from damage_feedback import load_feedback_registry
from damage_metadata import decode_metadata
import difftest_core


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

    def _build_valid_cactus_trace(self, *, health_meta_hex=None, set_health_hex=None, sound_hex=None):
        eid = damage_feedback.encode_varint(1)
        damage_id = 3
        sound_id = 42
        dmg_hex = (eid + damage_feedback.encode_varint(damage_id) + b"\x00\x00\x00").hex()
        if health_meta_hex is None:
            # Multi-field metadata: health 19.0 (index 9, float) + empty particle list (index 10, ser 17)
            health_meta_hex = (eid + b"\x09\x03" + struct.pack(">f", 19.0) + b"\x0a\x11\x00\xff").hex()
        if set_health_hex is None:
            set_health_hex = (struct.pack(">f", 19.0) + damage_feedback.encode_varint(20) + struct.pack(">f", 5.0)).hex()
        if sound_hex is None:
            sound_hex = (
                damage_feedback.encode_varint(sound_id + 1)
                + damage_feedback.encode_varint(7)
                + struct.pack(">iiiffq", 4, 800, 4, 1.0, 1.0, 12345)
            ).hex()
        trace = {
            "victim_eid": 1,
            "observer_eid": 2,
            "hazard": "cactus",
            "clock": "wall_clock",
            "windows": [
                {
                    "window": 1,
                    "victim_health": 19.0,
                    "victim": [
                        {"packet": "minecraft:damage_event", "payload": dmg_hex},
                        {"packet": "minecraft:set_entity_data", "payload": health_meta_hex},
                        {"packet": "minecraft:set_health", "payload": set_health_hex},
                    ],
                    "observer": [
                        {"packet": "minecraft:damage_event", "payload": dmg_hex},
                        {"packet": "minecraft:sound", "payload": sound_hex},
                        {"packet": "minecraft:set_entity_data", "payload": health_meta_hex},
                    ],
                }
            ],
        }
        return trace, damage_id, sound_id

    def test_check_contact_feedback_accepts_multifield_metadata(self):
        trace, damage_id, sound_id = self._build_valid_cactus_trace()
        self.assertEqual(damage_feedback.check_contact_feedback(trace, damage_id, sound_id), [])

    def test_check_contact_feedback_rejects_bad_sound_fields_and_size(self):
        bad_vol_sound = (
            damage_feedback.encode_varint(43)
            + damage_feedback.encode_varint(7)
            + struct.pack(">iiiffq", 4, 800, 4, 0.0, 1.0, 12345)
        ).hex()
        trace, damage_id, sound_id = self._build_valid_cactus_trace(sound_hex=bad_vol_sound)
        failures = damage_feedback.check_contact_feedback(trace, damage_id, sound_id)
        self.assertTrue(any("incorrect hurt sound fields" in f for f in failures), failures)

        bad_pos_sound = (
            damage_feedback.encode_varint(43)
            + damage_feedback.encode_varint(7)
            + struct.pack(">iiiffq", 0, 0, 0, 1.0, 1.0, 12345)
        ).hex()
        trace2, damage_id, sound_id = self._build_valid_cactus_trace(sound_hex=bad_pos_sound)
        failures2 = damage_feedback.check_contact_feedback(trace2, damage_id, sound_id)
        self.assertTrue(any("position out of bounds" in f for f in failures2), failures2)

        truncated_sound = (damage_feedback.encode_varint(43) + damage_feedback.encode_varint(7) + b"\x00\x00").hex()
        trace3, damage_id, sound_id = self._build_valid_cactus_trace(sound_hex=truncated_sound)
        failures3 = damage_feedback.check_contact_feedback(trace3, damage_id, sound_id)
        self.assertTrue(any("invalid hurt sound size" in f for f in failures3), failures3)

        inline_sound = (damage_feedback.encode_varint(0) + b"\x04test").hex()
        trace4, damage_id, sound_id = self._build_valid_cactus_trace(sound_hex=inline_sound)
        failures4 = damage_feedback.check_contact_feedback(trace4, damage_id, sound_id)
        self.assertTrue(any("inline direct sound" in f for f in failures4), failures4)

    def test_check_contact_feedback_rejects_bad_set_health(self):
        trailing_sh = (struct.pack(">f", 19.0) + damage_feedback.encode_varint(20) + struct.pack(">f", 5.0) + b"\x99").hex()
        trace, damage_id, sound_id = self._build_valid_cactus_trace(set_health_hex=trailing_sh)
        failures = damage_feedback.check_contact_feedback(trace, damage_id, sound_id)
        self.assertTrue(any("invalid SetHealth" in f for f in failures), failures)

        bad_food_sh = (struct.pack(">f", 19.0) + damage_feedback.encode_varint(25) + struct.pack(">f", 5.0)).hex()
        trace2, damage_id, sound_id = self._build_valid_cactus_trace(set_health_hex=bad_food_sh)
        failures2 = damage_feedback.check_contact_feedback(trace2, damage_id, sound_id)
        self.assertTrue(any("food out of range" in f for f in failures2), failures2)

    def test_compare_contact_traces_normalize_session_option(self):
        ref, _, _ = self._build_valid_cactus_trace()
        cand, _, _ = self._build_valid_cactus_trace()
        ref["windows"][0]["victim"].append({"packet": "minecraft:keep_alive", "payload": "0000000000000001"})
        cand["windows"][0]["victim"].append({"packet": "minecraft:keep_alive", "payload": "0000000000000002"})
        self.assertTrue(damage_feedback.compare_contact_traces(ref, cand))
        self.assertEqual(damage_feedback.compare_contact_traces(ref, cand, normalize_session=True), [])

    def test_difftest_core_raw_packet_validation_and_aliasing(self):
        # Valid 8-byte keep_alive is masked; truncated 2-byte keep_alive is rejected as malformed.
        ok_ka = difftest_core.normalize_raw_packet("minecraft:keep_alive", "0000000000000001")
        self.assertEqual(ok_ka["payload"], "<NORM:keep_alive_id>")
        self.assertNotIn("malformed", ok_ka)

        bad_ka = difftest_core.normalize_raw_packet("minecraft:keep_alive", "0001")
        self.assertNotEqual(bad_ka["payload"], "<NORM:keep_alive_id>")
        self.assertIn("malformed", bad_ka)

        bad_hex = difftest_core.normalize_raw_packet("minecraft:set_health", "zzzz")
        self.assertIn("malformed", bad_hex)

        # custom_payload masks minecraft:brand only; other channels stay verbatim.
        brand_raw = (difftest_core._encode_varint_bytes(len("minecraft:brand")) + b"minecraft:brand\x07vanilla").hex()
        brand_norm = difftest_core.normalize_raw_packet("minecraft:custom_payload", brand_raw)
        self.assertEqual(brand_norm["payload"], "<NORM:server_brand>")

        # canonicalize_snapshot propagates entity_id_map to add_entity normalization.
        add_ent_raw = (difftest_core._encode_varint_bytes(7) + (b"\xaa" * 16) + b"\x01\x02").hex()
        snap = {"raw_packets": [{"packet": "minecraft:add_entity", "payload": add_ent_raw}]}
        norm_snap = difftest_core.canonicalize_snapshot(snap, entity_id_map={7: 1})
        expected_hex = (difftest_core._encode_varint_bytes(1) + (b"\x00" * 16) + b"\x01\x02").hex()
        self.assertEqual(norm_snap["raw_packets"][0]["payload"], expected_hex)

    def test_check_contact_feedback_rejects_spurious_wrong_hp_packets(self):
        # Extra SetHealth with wrong HP alongside a valid SetHealth must fail.
        trace, damage_id, sound_id = self._build_valid_cactus_trace()
        wrong_sh = (struct.pack(">f", 12.0) + damage_feedback.encode_varint(20) + struct.pack(">f", 5.0)).hex()
        trace["windows"][0]["victim"].append({"packet": "minecraft:set_health", "payload": wrong_sh})
        failures = damage_feedback.check_contact_feedback(trace, damage_id, sound_id)
        self.assertTrue(any("unexpected SetHealth 12.0" in f for f in failures), failures)

        # Extra set_entity_data with wrong HP alongside valid metadata must fail.
        trace2, damage_id, sound_id = self._build_valid_cactus_trace()
        eid = damage_feedback.encode_varint(1)
        wrong_meta = (eid + b"\x09\x03" + struct.pack(">f", 15.0) + b"\xff").hex()
        trace2["windows"][0]["observer"].append({"packet": "minecraft:set_entity_data", "payload": wrong_meta})
        failures2 = damage_feedback.check_contact_feedback(trace2, damage_id, sound_id)
        self.assertTrue(any("unexpected metadata health 15.0" in f for f in failures2), failures2)

    def test_check_contact_feedback_rejects_tightened_sound_bounds_hurt_anim_and_victim_sound(self):
        # Pitch 0.76 (outside Vanilla [0.8, 1.2]) rejected.
        bad_pitch = (
            damage_feedback.encode_varint(43)
            + damage_feedback.encode_varint(7)
            + struct.pack(">iiiffq", 4, 800, 4, 1.0, 0.76, 12345)
        ).hex()
        t1, dmg_id, snd_id = self._build_valid_cactus_trace(sound_hex=bad_pitch)
        self.assertTrue(any("incorrect hurt sound fields" in f for f in damage_feedback.check_contact_feedback(t1, dmg_id, snd_id)))

        # Position sx=24 (+2.5 blocks off) rejected by tightened +-1.5 block bound.
        bad_pos = (
            damage_feedback.encode_varint(43)
            + damage_feedback.encode_varint(7)
            + struct.pack(">iiiffq", 24, 800, 4, 1.0, 1.0, 12345)
        ).hex()
        t2, dmg_id, snd_id = self._build_valid_cactus_trace(sound_hex=bad_pos)
        self.assertTrue(any("position out of bounds" in f for f in damage_feedback.check_contact_feedback(t2, dmg_id, snd_id)))

        # Unexpected hurt_animation rejected.
        t3, dmg_id, snd_id = self._build_valid_cactus_trace()
        t3["windows"][0]["observer"].append({"packet": "minecraft:hurt_animation", "payload": damage_feedback.encode_varint(1).hex()})
        self.assertTrue(any("unexpected hurt animations" in f for f in damage_feedback.check_contact_feedback(t3, dmg_id, snd_id)))

        # Victim receiving explicit hurt sound rejected.
        t4, dmg_id, snd_id = self._build_valid_cactus_trace()
        valid_snd = t4["windows"][0]["observer"][1]["payload"]
        t4["windows"][0]["victim"].append({"packet": "minecraft:sound", "payload": valid_snd})
        self.assertTrue(any("explicit hurt sounds" in f for f in damage_feedback.check_contact_feedback(t4, dmg_id, snd_id)))

    def test_check_contact_feedback_lava_burn_order_negative_controls(self):
        eid = damage_feedback.encode_varint(1)
        damage_id = 18
        sound_id = 43
        burn_protocol_id = 90
        dmg_hex = (eid + damage_feedback.encode_varint(damage_id) + b"\x00\x00\x00").hex()
        meta_hex = (eid + b"\x09\x03" + struct.pack(">f", 16.0) + b"\xff").hex()
        sh_hex = (struct.pack(">f", 16.0) + damage_feedback.encode_varint(20) + struct.pack(">f", 5.0)).hex()
        hurt_snd = (
            damage_feedback.encode_varint(sound_id + 1)
            + damage_feedback.encode_varint(7)
            + struct.pack(">iiiffq", 4, 800, 4, 1.0, 1.0, 1)
        ).hex()
        burn_snd = (
            damage_feedback.encode_varint(burn_protocol_id + 1)
            + damage_feedback.encode_varint(7)
            + struct.pack(">iiiffq", 4, 800, 4, 0.4, 2.2, 2)
        ).hex()
        with tempfile.TemporaryDirectory() as tmpdir:
            reports = Path(tmpdir)
            (reports / "registries.json").write_text(
                json.dumps({"minecraft:sound_event": {"entries": {"minecraft:entity.generic.burn": {"protocol_id": burn_protocol_id}}}}),
                encoding="utf-8",
            )
            # Valid lava ordering: observer hurt -> burn; victim burn -> SetHealth.
            valid_lava = {
                "victim_eid": 1, "observer_eid": 2, "hazard": "lava", "clock": "wall_clock",
                "windows": [{
                    "window": 1, "victim_health": 16.0,
                    "victim": [
                        {"packet": "minecraft:damage_event", "payload": dmg_hex},
                        {"packet": "minecraft:sound", "payload": burn_snd},
                        {"packet": "minecraft:set_entity_data", "payload": meta_hex},
                        {"packet": "minecraft:set_health", "payload": sh_hex},
                    ],
                    "observer": [
                        {"packet": "minecraft:damage_event", "payload": dmg_hex},
                        {"packet": "minecraft:sound", "payload": hurt_snd},
                        {"packet": "minecraft:sound", "payload": burn_snd},
                        {"packet": "minecraft:set_entity_data", "payload": meta_hex},
                    ],
                }],
            }
            self.assertEqual(damage_feedback.check_contact_feedback(valid_lava, damage_id, sound_id, reports_dir=reports), [])

            # Broken lava ordering: burn before hurt on observer + burn after SetHealth on victim.
            bad_lava = {
                "victim_eid": 1, "observer_eid": 2, "hazard": "lava", "clock": "wall_clock",
                "windows": [{
                    "window": 1, "victim_health": 16.0,
                    "victim": [
                        {"packet": "minecraft:damage_event", "payload": dmg_hex},
                        {"packet": "minecraft:set_entity_data", "payload": meta_hex},
                        {"packet": "minecraft:set_health", "payload": sh_hex},
                        {"packet": "minecraft:sound", "payload": burn_snd},
                    ],
                    "observer": [
                        {"packet": "minecraft:damage_event", "payload": dmg_hex},
                        {"packet": "minecraft:sound", "payload": burn_snd},
                        {"packet": "minecraft:sound", "payload": hurt_snd},
                        {"packet": "minecraft:set_entity_data", "payload": meta_hex},
                    ],
                }],
            }
            fails = damage_feedback.check_contact_feedback(bad_lava, damage_id, sound_id, reports_dir=reports)
            self.assertTrue(any("generic burn precedes hurt sound" in f for f in fails), fails)
            self.assertTrue(any("generic burn must precede health" in f for f in fails), fails)

    def test_check_feedback_cli_runs_compare_contact_traces(self):
        oracle_trace, damage_id, sound_id = self._build_valid_cactus_trace()
        cand_same, _, _ = self._build_valid_cactus_trace()
        cand_same["windows"][0]["victim"].append({"packet": "minecraft:keep_alive", "payload": "0000000000000002"})
        oracle_trace["windows"][0]["victim"].append({"packet": "minecraft:keep_alive", "payload": "0000000000000001"})

        # Diverging candidate: different clock (still individually passes check_contact_feedback!)
        cand_diff, _, _ = self._build_valid_cactus_trace()
        cand_diff["clock"] = "oracle_step_with_player_ticks"

        with tempfile.TemporaryDirectory() as tmpdir:
            p_oracle = Path(tmpdir) / "oracle.json"
            p_same = Path(tmpdir) / "cand_same.json"
            p_diff = Path(tmpdir) / "cand_diff.json"
            p_oracle.write_text(json.dumps(oracle_trace), encoding="utf-8")
            p_same.write_text(json.dumps(cand_same), encoding="utf-8")
            p_diff.write_text(json.dumps(cand_diff), encoding="utf-8")

            with mock.patch.object(damage_feedback, "load_feedback_registry", return_value=({}, damage_id, sound_id)):
                with mock.patch("sys.argv", ["damage_feedback.py", "--check-feedback", str(p_oracle), str(p_same)]):
                    self.assertEqual(damage_feedback.main(), 0)
                with mock.patch("sys.argv", ["damage_feedback.py", "--check-feedback", str(p_oracle), str(p_diff)]):
                    self.assertEqual(damage_feedback.main(), 1)


if __name__ == '__main__':
    unittest.main()
