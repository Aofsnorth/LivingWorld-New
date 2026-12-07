#!/usr/bin/env python3
"""Unit tests for fuzzer.py FLK-02 isolation reset commands."""
from __future__ import annotations

import hashlib
import sys
import tempfile
import unittest
from pathlib import Path

DIFF_DIR = Path(__file__).resolve().parent
if str(DIFF_DIR) not in sys.path:
    sys.path.insert(0, str(DIFF_DIR))

import fuzzer


class TestFuzzerIsolationReset(unittest.TestCase):
    def test_build_isolation_reset_commands_flat_spawn_y(self) -> None:
        cmds = fuzzer._build_isolation_reset_commands(-60)
        self.assertIn("clear @s", cmds)
        self.assertIn("tp @s 0.5 -60 0.5", cmds)
        self.assertIn("fill -12 -60 -12 12 -52 12 minecraft:air", cmds)
        self.assertIn("fill -12 -61 -12 12 -61 12 minecraft:grass_block", cmds)
        self.assertIn("fill -12 -62 -12 12 -62 12 minecraft:dirt", cmds)
        self.assertNotIn("fill -12 -60 -12 12 -58 12 minecraft:air", cmds)

    def test_build_isolation_reset_commands_arbitrary_spawn_y(self) -> None:
        for spawn_y in (-60, 0, 64, 120):
            cmds = fuzzer._build_isolation_reset_commands(spawn_y)
            self.assertIn(f"tp @s 0.5 {spawn_y} 0.5", cmds)
            self.assertIn(f"fill -12 {spawn_y} -12 12 {spawn_y + 8} 12 minecraft:air", cmds)
            self.assertIn(f"fill -12 {spawn_y - 1} -12 12 {spawn_y - 1} 12 minecraft:grass_block", cmds)
            self.assertIn(f"fill -12 {spawn_y - 2} -12 12 {spawn_y - 2} 12 minecraft:dirt", cmds)


class TestFuzzerCoreLogic(unittest.TestCase):
    def test_generate_fuzz_scenario_seed_determinism(self) -> None:
        sc_a = fuzzer.generate_fuzz_scenario(0, seed=1337, target_ticks=100)
        sc_b = fuzzer.generate_fuzz_scenario(0, seed=1337, target_ticks=100)
        sc_c = fuzzer.generate_fuzz_scenario(0, seed=1338, target_ticks=100)
        self.assertEqual(sc_a, sc_b)
        self.assertNotEqual(sc_a["steps"], sc_c["steps"])
        self.assertEqual(sum(st["ticks"] for st in sc_a["steps"]), 100)

    def test_malformed_wire_opt_in(self) -> None:
        sc_default = fuzzer.generate_fuzz_scenario(0, seed=42, target_ticks=60)
        sc_mal = fuzzer.generate_fuzz_scenario(0, seed=42, target_ticks=60, malformed_wire=True)
        self.assertFalse(any(st["action"] == "malformed_wire" for st in sc_default["steps"]))
        self.assertTrue(any(st["action"] == "malformed_wire" for st in sc_mal["steps"]))

    def test_minimize_steps_memoization_and_reduction(self) -> None:
        steps = [{"action": "move", "i": i} for i in range(12)]
        calls = 0

        def reproduces(cand: list[dict]) -> bool:
            nonlocal calls
            calls += 1
            ids = {s["i"] for s in cand}
            return 2 in ids and 9 in ids

        minimized, evals = fuzzer.minimize_steps(steps, reproduces, max_evals=64)
        self.assertEqual([s["i"] for s in minimized], [2, 9])
        self.assertEqual(calls, evals)
        self.assertLessEqual(evals, 20)

    def test_check_livingworld_invariants_valid_and_invalid(self) -> None:
        sc = {"expect": {"logged_in": True}}
        ok_res = {
            "ok": True,
            "snapshot": {
                "logged_in": True,
                "chunks_received_gt0": True,
                "health": 20.0,
                "pos": [0.5, -60.0, 0.5],
                "food": 20,
                "xp_level": 0,
            },
        }
        self.assertEqual(fuzzer.check_livingworld_invariants(sc, ok_res), [])

        bad_res = {
            "ok": False,
            "error": "reset",
            "snapshot": {
                "logged_in": True,
                "chunks_received_gt0": False,
                "health": float("nan"),
                "pos": [0.0, float("inf"), 0.0],
                "food": 99,
                "xp_level": -1,
                "socket_closed_unexpectedly": True,
            },
        }
        issues = fuzzer.check_livingworld_invariants(sc, bad_res, server_log_errors=["PANIC: boom"])
        fields = {it["field"] for it in issues}
        for expected_field in (
            "run_ok",
            "chunks_received_gt0",
            "health_valid",
            "pos_valid",
            "food_valid",
            "xp_level_valid",
            "socket_closed_unexpectedly",
            "server_log_error",
        ):
            self.assertIn(expected_field, fields)

    def test_rebase_steps_y(self) -> None:
        steps = [
            {"action": "move", "x": 1.0, "y": 64.0, "z": 2.0},
            {"action": "dig", "x": 1, "y": 64, "z": 2},
            {"action": "command", "cmd": "setblock 3 64 3 minecraft:chest"},
            {"action": "command", "cmd": "summon zombie 3 64 2"},
        ]
        rebased = fuzzer._rebase_steps_y(steps, base_y=64, target_y=-60.0)
        self.assertEqual(rebased[0]["y"], -60.0)
        self.assertEqual(rebased[1]["y"], -60)
        self.assertEqual(rebased[2]["cmd"], "setblock 3 -60 3 minecraft:chest")
        self.assertEqual(rebased[3]["cmd"], "summon zombie 3 -60 2")

    def test_resolve_active_window_id_and_pick_target_entity_id(self) -> None:
        class _DummyBot:
            active_window_id = 5
            player_eid = 10
            entities = {"10": {}, "42": {}, "17": {}}

        bot = _DummyBot()
        self.assertEqual(fuzzer._resolve_active_window_id(bot, {"window_id": 1}), 5)  # type: ignore[arg-type]
        self.assertEqual(fuzzer._resolve_active_window_id(bot, {"window_id": 3}), 3)  # type: ignore[arg-type]
        self.assertEqual(fuzzer._pick_target_entity_id(bot, {"entity_id": 0}), 17)  # type: ignore[arg-type]
        self.assertEqual(fuzzer._pick_target_entity_id(bot, {"entity_id": 99}), 99)  # type: ignore[arg-type]

    def test_issue_signature_specificity(self) -> None:
        sig_a = fuzzer._issue_signature([{"field": "block[1,64,1]", "reference": 0, "candidate": 90}])
        sig_b = fuzzer._issue_signature([{"field": "block[1,64,1]", "reference": 0, "candidate": 97}])
        self.assertNotEqual(sig_a, sig_b)

    def test_scan_log_for_errors(self) -> None:
        hits = fuzzer._scan_log_for_errors("INFO ready\nPANIC: out of bounds\nWARN ok\nAssertion failed at x.c:12")
        self.assertEqual(len(hits), 2)


class TestFuzzerNegativeControls(unittest.TestCase):
    def test_resolve_lw_connection_mode_refuses_silent_attach(self) -> None:
        # VP-QA09 P0-1: --lw-bin without --connect-existing must fail closed if port is already open.
        with self.assertRaises(RuntimeError):
            fuzzer._resolve_lw_connection_mode(
                "127.0.0.1", 25565, "./livingworld.exe", connect_existing=False, port_open_fn=lambda _h, _p: True
            )
        self.assertEqual(
            fuzzer._resolve_lw_connection_mode(
                "127.0.0.1", 25565, "./livingworld.exe", connect_existing=False, port_open_fn=lambda _h, _p: False
            ),
            "spawn_lw_bin",
        )
        self.assertEqual(
            fuzzer._resolve_lw_connection_mode(
                "127.0.0.1", 25565, None, connect_existing=True, port_open_fn=lambda _h, _p: True
            ),
            "connect_existing",
        )
        with self.assertRaises(RuntimeError):
            fuzzer._resolve_lw_connection_mode(
                "127.0.0.1", 25565, None, connect_existing=True, port_open_fn=lambda _h, _p: False
            )
        with self.assertRaises(RuntimeError):
            fuzzer._resolve_lw_connection_mode(
                "127.0.0.1", 25565, None, connect_existing=False, port_open_fn=lambda _h, _p: False
            )

    def test_verify_oracle_jar_sha1_negative_controls(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            jar = Path(tmp) / "fake-server.jar"
            with self.assertRaises(FileNotFoundError):
                fuzzer._verify_oracle_jar_sha1(str(jar))
            payload = b"not-vanilla-oracle-jar"
            jar.write_bytes(payload)
            expected = hashlib.sha1(payload).hexdigest()
            with self.assertRaises(RuntimeError):
                fuzzer._verify_oracle_jar_sha1(str(jar), expected_sha1="0" * 40)
            self.assertEqual(fuzzer._verify_oracle_jar_sha1(str(jar), expected_sha1=expected), expected)

    def test_invariants_reject_extreme_pos_xp_and_dead_proc(self) -> None:
        class _DeadProc:
            returncode = -11

            def poll(self) -> int:
                return self.returncode

        sc = {"expect": {"logged_in": True}}
        res = {
            "ok": True,
            "snapshot": {
                "logged_in": True,
                "chunks_received_gt0": True,
                "health": 20.0,
                "pos": [1e30, 64.0, 0.0],
                "food": 20,
                "xp_level": 21864,
            },
        }
        issues = fuzzer.check_livingworld_invariants(sc, res, lw_proc=_DeadProc())  # type: ignore[arg-type]
        fields = {it["field"] for it in issues}
        self.assertIn("pos_valid", fields)
        self.assertIn("xp_level_valid", fields)
        self.assertIn("server_alive", fields)

    def test_malformed_wire_allows_clean_disconnect_but_fails_on_crash(self) -> None:
        class _DeadProc:
            returncode = 139

            def poll(self) -> int:
                return self.returncode

        sc = {"steps": [{"action": "malformed_wire", "kind": "nan_move", "ticks": 1}], "expect": {"logged_in": True}}
        clean_disconnect = {
            "ok": False,
            "error": "disconnected",
            "snapshot": {"logged_in": True, "disconnected_reason": "Invalid move", "socket_closed_unexpectedly": True},
        }
        self.assertEqual(fuzzer.check_livingworld_invariants(sc, clean_disconnect), [])
        crash_issues = fuzzer.check_livingworld_invariants(
            sc, clean_disconnect, lw_proc=_DeadProc(), server_log_errors=["SIGSEGV"]  # type: ignore[arg-type]
        )
        fields = {it["field"] for it in crash_issues}
        self.assertIn("server_alive", fields)
        self.assertIn("server_log_error", fields)

    def test_issue_signature_distinguishes_crash_rc_and_error(self) -> None:
        sig1 = fuzzer._issue_signature([{"field": "server_alive", "returncode": 139}])
        sig2 = fuzzer._issue_signature([{"field": "server_alive", "returncode": 134}])
        self.assertNotEqual(sig1, sig2)


if __name__ == "__main__":
    unittest.main()
