#!/usr/bin/env python3
"""Unit tests for fuzzer.py FLK-02 isolation reset commands."""
from __future__ import annotations

import sys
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


if __name__ == "__main__":
    unittest.main()
