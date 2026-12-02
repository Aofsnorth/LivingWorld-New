#!/usr/bin/env python3
"""Unit tests for difftest.py weather cycle isolation (R5) and inter-scenario vitals reset (R1)."""
from __future__ import annotations

import sys
import unittest
from pathlib import Path
from unittest import mock

DIFF_DIR = Path(__file__).resolve().parent
if str(DIFF_DIR) not in sys.path:
    sys.path.insert(0, str(DIFF_DIR))

import difftest


class FakeOracle:
    def __init__(self, port: int | None = 29722, frozen: bool = False) -> None:
        self.port = port
        self.frozen = frozen
        self.commands: list[str] = []
        self.steps: list[int] = []

    def send_command(self, cmd: str) -> None:
        self.commands.append(cmd)

    def tick_step(self, ticks: int) -> None:
        self.steps.append(ticks)


class FakeBot:
    instances: list["FakeBot"] = []

    def __init__(self, host: str, port: int, username: str = "DiffBot", connect_retries: int = 1) -> None:
        self.host = host
        self.port = port
        self.username = username
        self.connect_retries = connect_retries
        self.logged_in = False
        self.closed = False
        self.health = 14.0
        self.food = 17
        self.commands: list[str] = []
        self.pumps: list[float] = []
        FakeBot.instances.append(self)

    def login(self) -> bool:
        self.logged_in = True
        return True

    def send_command(self, cmd: str) -> None:
        self.commands.append(cmd)
        if "instant_health" in cmd:
            self.health = 20.0
        elif "saturation" in cmd:
            self.food = 20

    def pump(self, seconds: float) -> None:
        self.pumps.append(seconds)

    def close(self) -> None:
        self.closed = True


class TestDifftestIsolation(unittest.TestCase):
    def setUp(self) -> None:
        FakeBot.instances.clear()

    def test_scenario_uses_weather_ignores_source_filename_and_snow_blocks(self) -> None:
        fillbiome = {
            "name": "fillbiome_and_locate_biomes",
            "_source": "tools/difftest/scenarios/biomes_weather_world.json",
            "steps": [{"action": "command", "cmd": "fillbiome 0 64 0 8 68 8 minecraft:forest"}],
        }
        snow_melt = {
            "name": "bp6_ice_and_snow_layer_melting",
            "_source": "tools/difftest/scenarios/bp6_env_randomticks.json",
            "steps": [{"action": "command", "cmd": "setblock 8 -60 20 minecraft:snow[layers=1]"}],
        }
        weather_cmds = {
            "name": "weather_time_difficulty_and_worldborder",
            "_source": "tools/difftest/scenarios/biomes_weather_world.json",
            "steps": [
                {"action": "command", "cmd": "weather clear"},
                {"action": "command", "cmd": "weather rain"},
                {"action": "command", "cmd": "weather thunder"},
            ],
        }
        rain_fire = {
            "name": "bp3_fire_rain_extinguish",
            "_source": "tools/difftest/scenarios/bp3_fire.json",
            "steps": [{"action": "command", "cmd": "weather rain 600"}],
        }
        cycle_opt_in = {
            "name": "custom_weather_cycle",
            "steps": [{"action": "command", "cmd": "gamerule advance_weather true"}],
        }

        self.assertFalse(difftest._scenario_uses_weather(fillbiome))
        self.assertFalse(difftest._scenario_uses_weather_cycle(fillbiome))
        self.assertFalse(difftest._scenario_uses_weather(snow_melt))
        self.assertFalse(difftest._scenario_uses_weather_cycle(snow_melt))

        self.assertTrue(difftest._scenario_uses_weather(weather_cmds))
        self.assertFalse(difftest._scenario_uses_weather_cycle(weather_cmds))
        self.assertTrue(difftest._scenario_uses_weather(rain_fire))
        self.assertFalse(difftest._scenario_uses_weather_cycle(rain_fire))

        self.assertTrue(difftest._scenario_uses_weather(cycle_opt_in))
        self.assertTrue(difftest._scenario_uses_weather_cycle(cycle_opt_in))

    def test_configure_oracle_isolation_disables_weather_cycle_in_mixed_suite(self) -> None:
        oracle = FakeOracle()
        scenarios = [
            {
                "name": "weather_time_difficulty_and_worldborder",
                "_source": "biomes_weather_world.json",
                "steps": [{"action": "command", "cmd": "weather thunder"}],
            },
            {
                "name": "fillbiome_and_locate_biomes",
                "_source": "biomes_weather_world.json",
                "steps": [{"action": "command", "cmd": "fillbiome 0 64 0 8 68 8 minecraft:forest"}],
            },
        ]
        iso = difftest._configure_oracle_isolation(oracle, scenarios)
        self.assertTrue(iso["weather_cycle_disabled"])
        self.assertIn("gamerule advance_weather false", oracle.commands)
        self.assertIn("weather clear", oracle.commands)

    def test_configure_oracle_isolation_respects_explicit_weather_cycle_opt_in(self) -> None:
        oracle = FakeOracle()
        scenarios = [
            {
                "name": "explicit_cycle",
                "allow_weather_cycle": True,
                "steps": [],
            },
        ]
        iso = difftest._configure_oracle_isolation(oracle, scenarios)
        self.assertFalse(iso["weather_cycle_disabled"])
        self.assertNotIn("gamerule advance_weather false", oracle.commands)

    def test_cleanup_between_scripted_scenarios_connects_bot_on_oracle_and_resets_vitals_and_weather(self) -> None:
        oracle = FakeOracle(port=29722, frozen=False)

        def oracle_send(cmd: str) -> None:
            oracle.commands.append(cmd)
            if FakeBot.instances and FakeBot.instances[0].logged_in and not FakeBot.instances[0].closed:
                if "instant_health" in cmd:
                    FakeBot.instances[0].health = 20.0
                elif "saturation" in cmd:
                    FakeBot.instances[0].food = 20

        oracle.send_command = oracle_send  # type: ignore[method-assign]

        next_sc = {
            "name": "fillbiome_and_locate_biomes",
            "_source": "biomes_weather_world.json",
            "steps": [{"action": "command", "cmd": "fillbiome 0 64 0 8 68 8 minecraft:forest"}],
        }

        with mock.patch.object(difftest, "Java263Bot", FakeBot):
            difftest._cleanup_between_scripted_scenarios(
                mode="both",
                host="127.0.0.1",
                lw_port=29720,
                vanilla_port=29722,
                oracle=oracle,
                username="DiffBot",
                next_scenario=next_sc,
            )

        # Two bot connections: first to Vanilla oracle (29722), second to LivingWorld (29720)
        self.assertEqual(len(FakeBot.instances), 2)
        oracle_bot, lw_bot = FakeBot.instances
        self.assertEqual(oracle_bot.port, 29722)
        self.assertTrue(oracle_bot.logged_in)
        self.assertTrue(oracle_bot.closed)
        self.assertEqual(oracle_bot.health, 20.0)
        self.assertEqual(oracle_bot.food, 20)

        self.assertEqual(
            oracle.commands,
            [
                "kill @e[type=!minecraft:player]",
                "gamerule advance_weather false",
                "weather clear",
                "effect clear DiffBot",
                "effect give DiffBot minecraft:instant_health 1 10 true",
                "effect give DiffBot minecraft:saturation 1 20 true",
                "effect clear DiffBot",
            ],
        )

        self.assertEqual(lw_bot.port, 29720)
        self.assertTrue(lw_bot.logged_in)
        self.assertTrue(lw_bot.closed)
        self.assertEqual(lw_bot.health, 20.0)
        self.assertEqual(lw_bot.food, 20)
        self.assertEqual(
            lw_bot.commands,
            [
                "kill @e[type=!minecraft:player]",
                "effect clear @s",
                "effect give @s minecraft:instant_health 1 10 true",
                "effect give @s minecraft:saturation 1 20 true",
                "effect clear @s",
                "gamerule advance_weather false",
                "weather clear",
            ],
        )

    def test_cleanup_oracle_vitals_steps_frozen_oracle(self) -> None:
        oracle = FakeOracle(port=29722, frozen=True)

        def oracle_send(cmd: str) -> None:
            oracle.commands.append(cmd)
            if FakeBot.instances and FakeBot.instances[0].logged_in:
                if "instant_health" in cmd:
                    FakeBot.instances[0].health = 20.0
                elif "saturation" in cmd:
                    FakeBot.instances[0].food = 20

        oracle.send_command = oracle_send  # type: ignore[method-assign]

        with mock.patch.object(difftest, "Java263Bot", FakeBot):
            ok = difftest._cleanup_oracle_player_vitals(
                "127.0.0.1",
                29722,
                oracle,
                username="DiffBot",
                reset_vitals=True,
            )

        self.assertTrue(ok)
        self.assertEqual(oracle.steps, [2, 1])


if __name__ == "__main__":
    unittest.main()
