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


class TestDifftestNegativeControls(unittest.TestCase):
    @staticmethod
    def _base_snapshot(**overrides) -> dict:
        snap = {
            "logged_in": True,
            "disconnected_reason": None,
            "health": 20.0,
            "food": 20,
            "saturation": 5.0,
            "xp_level": 0,
            "xp_total": 0,
            "chunks_received_gt0": True,
            "block_updates": {},
            "entities": {},
            "open_windows": [],
            "containers": {},
            "chat_messages": [],
        }
        snap.update(overrides)
        return snap

    def test_diff_snapshots_fails_closed_on_mutual_login_and_ok_failure(self) -> None:
        import difftest as dt

        ref = {"ok": False, "error": "login timeout", "snapshot": self._base_snapshot(logged_in=False)}
        cand = {"ok": False, "error": "login timeout", "snapshot": self._base_snapshot(logged_in=False)}
        diffs = dt.diff_snapshots(ref, cand)
        fields = {d["field"] for d in diffs}
        self.assertIn("reference.ok", fields)
        self.assertIn("candidate.ok", fields)
        self.assertIn("logged_in", fields)
        self.assertTrue(any(d.get("reason") == "mutual_login_failure" for d in diffs))

        # Identical non-empty disconnected_reason must still fail closed.
        disc_ref = {"ok": True, "snapshot": self._base_snapshot(disconnected_reason="Kicked by server")}
        disc_cand = {"ok": True, "snapshot": self._base_snapshot(disconnected_reason="Kicked by server")}
        disc_diffs = dt.diff_snapshots(disc_ref, disc_cand)
        self.assertTrue(any(d["field"] == "disconnected_reason" and d.get("reason") == "mutual_disconnect" for d in disc_diffs))

    def test_diff_snapshots_compares_saturation_xp_total_and_disconnected_reason(self) -> None:
        import difftest as dt

        base_ref = {"ok": True, "snapshot": self._base_snapshot(saturation=5.0, xp_total=42)}
        base_cand = {"ok": True, "snapshot": self._base_snapshot(saturation=5.00001, xp_total=42)}
        self.assertEqual(dt.diff_snapshots(base_ref, base_cand), [])

        sat_diff = dt.diff_snapshots(
            base_ref,
            {"ok": True, "snapshot": self._base_snapshot(saturation=3.5, xp_total=42)},
        )
        self.assertEqual([d["field"] for d in sat_diff], ["saturation"])

        xp_diff = dt.diff_snapshots(
            base_ref,
            {"ok": True, "snapshot": self._base_snapshot(saturation=5.0, xp_total=99)},
        )
        self.assertEqual([d["field"] for d in xp_diff], ["xp_total"])
        # Cross-edition skips xp_total
        self.assertEqual(
            dt.diff_snapshots(
                base_ref,
                {"ok": True, "snapshot": self._base_snapshot(saturation=5.0, xp_total=99)},
                cross_edition=True,
            ),
            [],
        )

        disc_diff = dt.diff_snapshots(
            base_ref,
            {"ok": True, "snapshot": self._base_snapshot(saturation=5.0, xp_total=42, disconnected_reason="Timed out")},
        )
        self.assertEqual([d["field"] for d in disc_diff], ["disconnected_reason"])

    def test_diff_snapshots_compares_entities_containers_chat_messages(self) -> None:
        import difftest as dt

        # Different session EIDs for identical entities must normalize to 0 diffs.
        ref = {
            "ok": True,
            "snapshot": self._base_snapshot(
                entities={"12": {"type": 95, "pos": [1.0, 64.0, 2.0]}},
                containers={"1": 27},
                chat_messages=["Welcome"],
            ),
        }
        cand_same = {
            "ok": True,
            "snapshot": self._base_snapshot(
                entities={"77": {"type": 95, "pos": [1.0, 64.0, 2.0]}},
                containers={"1": 27},
                chat_messages=["Welcome"],
            ),
        }
        self.assertEqual(dt.diff_snapshots(ref, cand_same), [])

        # Entity mismatch, container mismatch, and chat_messages mismatch must all be caught.
        cand_bad = {
            "ok": True,
            "snapshot": self._base_snapshot(
                entities={"77": {"type": 96, "pos": [1.0, 64.0, 2.0]}},
                containers={"1": 54},
                chat_messages=["Different"],
            ),
        }
        diffs = dt.diff_snapshots(ref, cand_bad)
        self.assertEqual({d["field"] for d in diffs}, {"entities", "containers", "chat_messages"})

    def test_check_expectations_fails_closed_on_ok_false_and_disconnect(self) -> None:
        import difftest as dt

        # No expect block at all, yet ok=False must fail.
        failures = dt.check_expectations(
            {"name": "no_expect"},
            {"ok": False, "error": "EOF", "snapshot": {"logged_in": False, "disconnected_reason": "EOF"}},
        )
        fields = {f["field"] for f in failures}
        self.assertIn("ok", fields)
        self.assertIn("logged_in", fields)
        self.assertIn("disconnected_reason", fields)

        # Explicit allow_disconnect permits a disconnected snapshot when ok=True and logged_in=False is expected.
        allowed = dt.check_expectations(
            {"name": "expected_kick", "expect": {"logged_in": False, "allow_disconnect": True}},
            {"ok": True, "snapshot": {"logged_in": False, "disconnected_reason": "Banned"}},
        )
        self.assertEqual(allowed, [])

    def test_cli_exit_code_fails_closed_on_empty_skipped_mutual_and_vanilla_only_failure(self) -> None:
        import difftest as dt

        # Empty suite -> exit 1
        self.assertEqual(dt.compute_cli_exit_code({"results": [], "total_diffs": 0}), 1)
        # All scenarios skipped -> exit 1
        self.assertEqual(
            dt.compute_cli_exit_code({
                "results": [{"name": "drown", "skipped": "requires Java two-client driver"}],
                "total_diffs": 0,
            }),
            1,
        )
        # Target ok=False even if total_diffs was mistakenly 0 -> exit 1
        self.assertEqual(
            dt.compute_cli_exit_code({
                "results": [{"name": "s1", "vanilla": {"ok": False}, "livingworld": {"ok": False}}],
                "total_diffs": 0,
            }),
            1,
        )
        # Vanilla-only failure -> exit 1
        self.assertEqual(
            dt.compute_cli_exit_code({
                "results": [{"name": "s1", "vanilla": {"ok": True}, "oracle_expect_failures": [{"field": "logged_in"}]}],
                "total_diffs": 0,
            }),
            1,
        )
        # Clean passing run -> exit 0
        self.assertEqual(
            dt.compute_cli_exit_code({
                "results": [{"name": "s1", "vanilla": {"ok": True}, "livingworld": {"ok": True}, "diffs": [], "expect_failures": []}],
                "suite_errors": [],
                "total_diffs": 0,
            }),
            0,
        )

    def test_main_exits_nonzero_on_empty_suite_and_vanilla_only_failure(self) -> None:
        import io
        import json
        import tempfile
        from unittest import mock
        import difftest as dt

        with tempfile.TemporaryDirectory() as tmp:
            empty_path = Path(tmp) / "empty.json"
            empty_path.write_text("[]", encoding="utf-8")
            buf = io.StringIO()
            with mock.patch.object(sys, "argv", ["difftest.py", "--scenario", str(empty_path), "--mode", "livingworld-only"]):
                with mock.patch("sys.stdout", buf):
                    with self.assertRaises(SystemExit) as cm:
                        dt.main()
            self.assertEqual(cm.exception.code, 1)
            rep = json.loads(buf.getvalue())
            self.assertTrue(rep["suite_errors"])
            self.assertGreaterEqual(rep["total_diffs"], 1)

            sc_path = Path(tmp) / "one.json"
            sc_path.write_text(json.dumps([{"name": "van_fail", "steps": []}]), encoding="utf-8")
            buf2 = io.StringIO()
            failed_run = {
                "ok": False,
                "error": "Login failed: connection refused",
                "snapshot": {"logged_in": False, "disconnected_reason": "connection refused"},
            }
            with mock.patch.object(sys, "argv", ["difftest.py", "--scenario", str(sc_path), "--mode", "vanilla-only"]):
                with mock.patch.object(dt, "run_scenario_on_port", return_value=failed_run):
                    with mock.patch("sys.stdout", buf2):
                        with self.assertRaises(SystemExit) as cm2:
                            dt.main()
            self.assertEqual(cm2.exception.code, 1)
            rep2 = json.loads(buf2.getvalue())
            self.assertGreaterEqual(rep2["total_diffs"], 1)
            self.assertTrue(rep2["results"][0]["oracle_expect_failures"])


if __name__ == "__main__":
    unittest.main()
