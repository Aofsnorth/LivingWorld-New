#!/usr/bin/env python3
"""Unit tests for WP F7 Difftest Core (normalizer, differ, minimizer)."""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

DIFF_DIR = Path(__file__).resolve().parent
if str(DIFF_DIR) not in sys.path:
    sys.path.insert(0, str(DIFF_DIR))

import difftest_core as core


class TestDifftestCore(unittest.TestCase):
    def test_trivial_equality_with_whitelisted_session_diffs(self) -> None:
        oracle = {
            "server_brand": "vanilla",
            "player_name": "OracleBot",
            "uuid": "11111111-1111-1111-1111-111111111111",
            "packets": [
                {"tick": 1, "id": 10, "keep_alive_id": 1001, "timestamp_ms": 1700000001},
                {"tick": 2, "id": 42, "hp": 20.0, "pos": [0.5, 64.0, 0.5]},
            ],
        }
        candidate = {
            "server_brand": "LivingWorld",
            "player_name": "CandBot",
            "uuid": "22222222-2222-2222-2222-222222222222",
            "packets": [
                {"tick": 1, "id": 10, "keep_alive_id": 9999, "timestamp_ms": 1700009999},
                {"tick": 2, "id": 42, "hp": 20.0, "pos": [0.5, 64.0, 0.5]},
            ],
        }
        diffs = core.diff_traces(oracle, candidate, normalize=True)
        self.assertEqual(diffs, [])

    def test_intentional_gameplay_or_tick_diff_is_detected(self) -> None:
        oracle = {
            "packets": [
                {"tick": 2, "id": 42, "hp": 18.0, "rng_seed": 77},
            ],
        }
        candidate_hp = {
            "packets": [
                {"tick": 2, "id": 42, "hp": 19.0, "rng_seed": 77},
            ],
        }
        candidate_tick = {
            "packets": [
                {"tick": 3, "id": 42, "hp": 18.0, "rng_seed": 77},
            ],
        }
        d1 = core.diff_traces(oracle, candidate_hp, normalize=True)
        d2 = core.diff_traces(oracle, candidate_tick, normalize=True)
        self.assertEqual(len(d1), 1)
        self.assertEqual(d1[0].path, "$.packets[0].hp")
        self.assertEqual(len(d2), 1)
        self.assertEqual(d2[0].path, "$.packets[0].tick")

    def test_ddmin_minimizes_failing_scenario(self) -> None:
        steps = [
            {"op": "login"},
            {"op": "move", "x": 1},
            {"op": "move", "x": 2},
            {"op": "place", "block": "chest"},
            {"op": "move", "x": 3},
            {"op": "open", "block": "chest"},
            {"op": "chat", "msg": "hi"},
        ]
        # Failure triggers only when both place(chest) and open(chest) are present in order
        def fails(sub: list[dict]) -> bool:
            ops = [(s["op"], s.get("block")) for s in sub]
            return ("place", "chest") in ops and ("open", "chest") in ops and ops.index(("place", "chest")) < ops.index(("open", "chest"))

        minimized = core.minimize_steps_ddmin(steps, fails)
        self.assertEqual(minimized, [{"op": "place", "block": "chest"}, {"op": "open", "block": "chest"}])



    def test_play_cb_packet_names_env_override(self) -> None:
        import json, os, tempfile
        import difftest as dt
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / 'packets.json').write_text(json.dumps({'play': {'clientbound': {'minecraft:keep_alive': {'protocol_id': 43}}}}), encoding='utf-8')
            old_env, old_cache = os.environ.get('LW_JAVA_REPORTS_DIR'), dt._PLAY_CB_PACKET_NAMES_CACHE
            try:
                os.environ['LW_JAVA_REPORTS_DIR'] = tmp
                dt._PLAY_CB_PACKET_NAMES_CACHE = None
                self.assertEqual(dt._get_play_cb_packet_names(), {43: 'minecraft:keep_alive'})
            finally:
                dt._PLAY_CB_PACKET_NAMES_CACHE = old_cache
                os.environ.pop('LW_JAVA_REPORTS_DIR', None) if old_env is None else os.environ.__setitem__('LW_JAVA_REPORTS_DIR', old_env)


if __name__ == "__main__":
    unittest.main()
