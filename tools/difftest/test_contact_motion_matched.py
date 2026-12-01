"""Lightweight, synthetic tests for the separate matched-fixture gate."""
import copy
import struct
import unittest

from contact_motion_matched import (
    DAMAGE, MOTION, POSITIONS, TOTAL, compare, expected_schedule, offered,
    packet_profile, state_profile,
)


def offered_fixture():
    plan = expected_schedule()
    clients = {name: {"sent": []} for name in POSITIONS}
    dispatches = []
    for action in plan:
        i = action["step"]
        ns = i * 10 + 100
        dispatches.append({"step": i, "after_tick": i + 50,
                           "following_boundary": i + 51, "command": action["command"],
                           "boundary_observed_ns": ns, "complete_ns": ns + 5,
                           "moves": [{**m, "sent_ns": ns + 2} for m in action["moves"]]})
        if action["command"]:
            cmd = action["command"].encode()
            clients["DiffBot"]["sent"].append({"id": 7, "ns": ns + 1,
                                              "payload": (bytes([len(cmd)]) + cmd).hex()})
        for name, pos in POSITIONS.items():
            clients[name]["sent"].extend([
                {"id": 30, "ns": ns + 2, "payload": struct.pack(">dddB", *pos, 1).hex()},
                {"id": 13, "ns": ns + 3, "payload": ""},
            ])
    return {"schedule": plan, "dispatches": dispatches, "final_boundary": 50 + TOTAL,
            "clients": clients}


def damage(eid, tick):
    payload = bytes([eid, 20, 0, 0, 0]).hex()
    return {"packet": DAMAGE, "entity": str(eid), "tick": tick, "line": tick,
            "payload": payload}, {"packet": DAMAGE, "ns": 1, "payload": payload}


def case_profile(eid, tick, motion):
    e, w = damage(eid, tick)
    packets = packet_profile([e], [w], tick - 13)
    if motion:
        p = bytes([eid]).hex() + "f9ff7ffeebed"
        packets += packet_profile(
            [{"packet": MOTION, "entity": str(eid), "tick": tick + 1, "line": tick + 1,
              "motion": "0,-0.0784000015258789,0"}],
            [{"packet": MOTION, "ns": 2, "payload": p}], tick - 13)
    return {"offered": {}, "state": {name: {
                "positions": {"after": [pos]}, "health": [20., 19.],
                "health_changes": [{"offset": 13, "health_before": 20., "health_after": 19.}]
            } for name, pos in POSITIONS.items()},
            "packets": {"victim->victim": packets},
            "enqueue_order": [("victim->victim", p["packet"], p["offset"]) for p in packets]}


class MatchedFixtureTests(unittest.TestCase):
    def test_offered_wire_and_schedule(self):
        r = offered_fixture()
        first, wire = offered(r)
        self.assertEqual(first, 50)
        self.assertEqual(wire["Steve"]["movement_pairs"], 36)
        for mutation in (
                lambda x: x["dispatches"].pop(),
                lambda x: x["dispatches"][5].update(following_boundary=99),
                lambda x: x["clients"]["Steve"]["sent"].pop(),
                lambda x: x["clients"]["DiffBot"]["sent"].__setitem__(24, {"id": 7, "ns": 221, "payload": "00"}),
        ):
            bad = copy.deepcopy(r)
            mutation(bad)
            with self.assertRaises(ValueError):
                offered(bad)

    def test_packet_identity_and_wire_agreement(self):
        e, w = damage(1, 213)
        self.assertEqual(packet_profile([e], [w], 200)[0]["offset"], 13)
        with self.assertRaises(ValueError):
            packet_profile([e], [], 200)
        with self.assertRaises(ValueError):
            packet_profile([e], [{**w, "payload": "6414000000"}], 200)
        with self.assertRaises(ValueError):
            packet_profile([e], [{**w, "payload": "0118000000"}], 200)

    def test_strict_failure_preserves_ids_and_missing_motion(self):
        a, b = case_profile(1, 213, True), case_profile(100, 186, False)
        r = compare(a, b)
        self.assertFalse(r["strict_pass"])
        self.assertTrue(r["state"]["DiffBot"]["relative_health_match"])
        self.assertEqual(r["state"]["DiffBot"]["motion_state"], "unavailable")
        d = r["packets"]["victim->victim"][DAMAGE]
        self.assertTrue(d["relative_enqueue_match"] and d["body_match"])
        self.assertFalse(d["original_payload_match"])
        self.assertEqual(r["packets"]["victim->victim"][MOTION]["candidate_count"], 0)
        self.assertEqual(r["oracle"]["packets"]["victim->victim"][0]["target_id"], 1)
        self.assertEqual(r["candidate"]["packets"]["victim->victim"][0]["target_id"], 100)
        # Even identical packet/position/HP observations cannot prove motion state.
        self.assertFalse(compare(a, a)["strict_pass"])

    def test_state_trace_consistency_and_push(self):
        rows = [{"name": "DiffBot", "tick": tick, "phase": "environment:" + phase,
                 "entity": "100", "health": "20.0", "pos": "0.5,100,0.5", "push": "0,0,0"}
                for tick in range(50, 50 + TOTAL + 1) for phase in ("before", "after")]
        raw = [{**{k: v for k, v in s.items() if k != "name"}, "line": i}
               for i, s in enumerate(rows)]
        r = {"observed_states": rows, "clients": {"DiffBot": {"entity_id": 100}}}
        state = state_profile(r, raw, "DiffBot", 50, True)
        self.assertIsNone(state["motion"])
        self.assertFalse(state["motion_available"])
        self.assertEqual(state["push"]["after"][0], (0., 0., 0.))
        with self.assertRaises(ValueError):
            state_profile(r, raw[:-1], "DiffBot", 50, True)
        with self.assertRaises(ValueError):
            state_profile(r, [{**raw[0], "pos": "1,100,0.5"}, *raw[1:]], "DiffBot", 50, True)

    def test_comparable_motion_state_compares_vectors(self):
        a = case_profile(1, 213, True)
        b = case_profile(100, 186, True)
        for p in (a, b):
            for name in POSITIONS:
                p["state"][name]["motion_available"] = True
                p["state"][name]["motion"] = {"before": [(0., -0.0784000015258789, 0.)],
                                              "after": [(0., -0.0784000015258789, 0.)]}
        r = compare(a, b)
        self.assertTrue(r["focused_pass"])
        self.assertFalse(r["strict_pass"])
        self.assertEqual(r["state"]["DiffBot"]["motion_state"], "compared")
        self.assertTrue(r["state"]["DiffBot"]["motion_match"])
        b["state"]["DiffBot"]["motion"]["after"] = [(0., -0.02, 0.)]
        r2 = compare(a, b)
        self.assertFalse(r2["focused_pass"])
        self.assertIn("DiffBot: relative motion differs", r2["strict_failures"])


if __name__ == "__main__":
    unittest.main()
