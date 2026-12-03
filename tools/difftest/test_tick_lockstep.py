#!/usr/bin/env python3
"""Unit tests for W17-T03 deterministic /tick freeze + /tick step lockstep (FLK-01)."""
from __future__ import annotations

import struct
import sys
import unittest
from pathlib import Path

DIFF_DIR = Path(__file__).resolve().parent
if str(DIFF_DIR) not in sys.path:
    sys.path.insert(0, str(DIFF_DIR))

import difftest
import difftest_core
import tick_lockstep as tl


def _encode_varint(value: int) -> bytes:
    v = value & 0xFFFFFFFF
    out = bytearray()
    while True:
        b = v & 0x7F
        v >>= 7
        if v:
            out.append(b | 0x80)
        else:
            out.append(b)
            break
    return bytes(out)


class _FakeBot:
    def __init__(self, *, auto_ack: bool = True) -> None:
        self.state = "play"
        self.tick_rate = 20.0
        self.tick_frozen = False
        self.tick_step_remaining = 0
        self.tick_step_events: list[int] = []
        self.commands: list[str] = []
        self.pumps: list[float] = []
        self.auto_ack = auto_ack

    def send_command(self, cmd: str) -> None:
        self.commands.append(cmd)
        if not self.auto_ack:
            return
        clean = cmd.lstrip("/").strip()
        if clean == "tick freeze":
            self.tick_frozen = True
            self.tick_step_remaining = 0
        elif clean == "tick unfreeze":
            self.tick_frozen = False
            self.tick_step_remaining = 0
        elif clean.startswith("tick step "):
            n = int(clean.split()[2])
            self.tick_step_remaining = n
            self.tick_step_events.append(n)

    def pump(self, duration_sec: float = 0.5) -> None:
        self.pumps.append(duration_sec)

    def drain(self, max_packets: int = 256) -> int:
        return 0


class _FakeOracle:
    def __init__(self) -> None:
        self.frozen = False
        self.calls: list[tuple[str, int]] = []

    def tick_freeze(self, timeout: float = 10.0) -> str:
        self.frozen = True
        self.calls.append(("freeze", 0))
        return "The game is frozen"

    def tick_unfreeze(self, timeout: float = 10.0) -> str:
        self.frozen = False
        self.calls.append(("unfreeze", 0))
        return "The game is running normally"

    def tick_step(self, ticks: int, timeout: float = 30.0) -> str:
        if not self.frozen:
            self.tick_freeze(timeout=timeout)
        self.calls.append(("step", int(ticks)))
        return f"Stepping {int(ticks)} tick(s)"


class TestTickLockstepParsing(unittest.TestCase):
    def test_parse_vanilla_and_livingworld_replies(self) -> None:
        r1 = tl.parse_tick_command_output("[12:00:00] [Server thread/INFO]: The game is frozen")
        self.assertEqual(r1.kind, "frozen")
        self.assertTrue(r1.frozen)

        r2 = tl.parse_tick_command_output("The game is running normally")
        self.assertEqual(r2.kind, "unfrozen")
        self.assertFalse(r2.frozen)

        r3 = tl.parse_tick_command_output("Stepping 50 tick(s)")
        self.assertEqual(r3.kind, "stepping")
        self.assertEqual(r3.ticks, 50)
        self.assertTrue(r3.frozen)

        r4 = tl.parse_tick_command_output("Stepped 20 ticks")
        self.assertEqual(r4.kind, "stepped")
        self.assertEqual(r4.ticks, 20)

        r5 = tl.parse_tick_command_output("Stopped stepping")
        self.assertEqual(r5.kind, "stepped")
        self.assertEqual(r5.ticks, 0)

        r6 = tl.parse_tick_command_output("The game is frozen (target tick rate: 20.0 per second)")
        self.assertEqual(r6.kind, "query")
        self.assertTrue(r6.frozen)
        self.assertAlmostEqual(r6.tick_rate or 0.0, 20.0)

        r7 = tl.parse_tick_command_output("The game must be frozen to step")
        self.assertEqual(r7.kind, "error")

    def test_decode_ticking_packets(self) -> None:
        state_payload = struct.pack(">f?", 20.0, True)
        rate, frozen = tl.decode_ticking_state_packet(state_payload)
        self.assertAlmostEqual(rate, 20.0)
        self.assertTrue(frozen)

        step_payload = _encode_varint(60)
        self.assertEqual(tl.decode_ticking_step_packet(step_payload), 60)

        with self.assertRaises(ValueError):
            tl.decode_ticking_state_packet(b"\x00\x01")
        with self.assertRaises(ValueError):
            tl.decode_ticking_step_packet(b"")


class TestTickLockstepScheduling(unittest.TestCase):
    def test_seconds_to_ticks_and_compute_step_ticks(self) -> None:
        self.assertEqual(tl.seconds_to_ticks(2.5), 50)
        self.assertEqual(tl.seconds_to_ticks(0.4), 8)
        self.assertEqual(tl.seconds_to_ticks(0.01, minimum=1), 1)
        self.assertEqual(tl.seconds_to_ticks(0.0, minimum=0), 0)

        self.assertEqual(tl.compute_step_ticks({"action": "wait", "seconds": 2.5}, 2), 50)
        self.assertEqual(tl.compute_step_ticks({"action": "wait", "seconds": 2.5, "ticks": 12}, 2), 12)
        self.assertEqual(tl.compute_step_ticks({"action": "command", "cmd": "setblock 1 64 1 stone"}, 3), 3)
        self.assertEqual(tl.compute_step_ticks({"action": "tick_step", "ticks": 7}, 2), 7)
        self.assertEqual(tl.compute_step_ticks({"action": "tick_step"}, 4), 4)

    def test_chunk_step_ticks(self) -> None:
        self.assertEqual(tl.chunk_step_ticks(0), [])
        self.assertEqual(tl.chunk_step_ticks(-5), [])
        self.assertEqual(tl.chunk_step_ticks(50, max_chunk=200), [50])
        self.assertEqual(tl.chunk_step_ticks(450, max_chunk=200), [200, 200, 50])


class TestTickLockstepDriver(unittest.TestCase):
    def test_paired_oracle_and_bot_advance_identical_ticks(self) -> None:
        scenario_steps = [
            {"action": "command", "cmd": "setblock 6 64 6 minecraft:water"},
            {"action": "wait", "seconds": 2.5},
            {"action": "command", "cmd": "fill -3 63 -3 27 64 19 minecraft:air"},
        ]

        oracle = _FakeOracle()
        oracle_bot = _FakeBot()
        lw_bot = _FakeBot()

        oracle_drv = tl.TickLockstepDriver(oracle_bot, oracle=oracle, action_ticks=2, settle_sec=0.0, tick_period_sec=0.0)
        lw_drv = tl.TickLockstepDriver(lw_bot, oracle=None, action_ticks=2, settle_sec=0.0, tick_period_sec=0.0)

        for drv in (oracle_drv, lw_drv):
            drv.freeze()
            drv.step(2)
            for st in scenario_steps:
                drv.step(tl.compute_step_ticks(st, drv.action_ticks))
            drv.step(2)
            drv.unfreeze()

        self.assertEqual(oracle_drv.total_ticks_stepped, lw_drv.total_ticks_stepped)
        self.assertEqual(oracle_drv.step_history, lw_drv.step_history)
        self.assertEqual(oracle_drv.step_history, [2, 2, 50, 2, 2])
        self.assertEqual(oracle_drv.total_ticks_stepped, 58)
        self.assertEqual(lw_bot.commands, ["tick freeze", "tick step 2", "tick step 2", "tick step 50", "tick step 2", "tick step 2", "tick unfreeze"])
        self.assertEqual(oracle.calls, [("freeze", 0), ("step", 2), ("step", 2), ("step", 50), ("step", 2), ("step", 2), ("unfreeze", 0)])
        self.assertFalse(oracle.frozen)
        self.assertFalse(lw_bot.tick_frozen)

    def test_chunked_large_step_on_bot_backend(self) -> None:
        bot = _FakeBot()
        drv = tl.TickLockstepDriver(bot, oracle=None, max_chunk=40, settle_sec=0.0, tick_period_sec=0.0)
        drv.freeze()
        stepped = drv.step(100)
        self.assertEqual(stepped, 100)
        self.assertEqual(drv.step_history, [40, 40, 20])
        self.assertEqual(bot.commands, ["tick freeze", "tick step 40", "tick step 40", "tick step 20"])

    def test_normalizer_whitelist_and_comparator_unchanged(self) -> None:
        # Guardrail: lockstep must not expand NORMALIZER_WHITELIST_KEYS or weaken diff_snapshots.
        self.assertNotIn("tick", difftest_core.NORMALIZER_WHITELIST_KEYS)
        self.assertNotIn("tick_frozen", difftest_core.NORMALIZER_WHITELIST_KEYS)
        self.assertNotIn("block_updates", difftest_core.NORMALIZER_WHITELIST_KEYS)

        ref = {"snapshot": {"logged_in": True, "health": 20.0, "food": 20, "xp_level": 0, "chunks_received_gt0": True, "block_updates": {"6,64,6": 80}, "open_windows": []}}
        cand = {"snapshot": {"logged_in": True, "health": 20.0, "food": 20, "xp_level": 0, "chunks_received_gt0": True, "block_updates": {"6,64,6": 81}, "open_windows": []}}
        diffs = difftest.diff_snapshots(ref, cand)
        self.assertEqual(len(diffs), 1)
        self.assertEqual(diffs[0]["field"], "block[6,64,6]")


if __name__ == "__main__":
    unittest.main()
