#!/usr/bin/env python3
"""Unit tests for difftest.py isolation (R5/R1), carryover (VP-W11-01), fail-closed decoders & container tracking (VP-W12-08)."""
from __future__ import annotations

import ast
import inspect
import json
import math
import struct
import sys
import textwrap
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
        kill_while_online: list[bool] = []

        def oracle_send(cmd: str) -> None:
            oracle.commands.append(cmd)
            online = bool(FakeBot.instances and FakeBot.instances[0].logged_in and not FakeBot.instances[0].closed)
            if cmd == "kill @e[type=!minecraft:player]":
                kill_while_online.append(online)
            if online:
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
        self.assertEqual(kill_while_online, [True])

        self.assertEqual(
            oracle.commands,
            [
                "gamerule advance_weather false",
                "weather clear",
                "kill @e[type=!minecraft:player]",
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

    def test_prev_scenario_cleanup_honors_explicit_teardown(self) -> None:
        sc = {
            "name": "explicit_teardown_case",
            "teardown": [
                "/fill 20 63 4 26 64 8 minecraft:air",
                {"cmd": "setblock 22 64 6 minecraft:air"},
                "   ",
            ],
            "steps": [
                {"action": "command", "cmd": "setblock 0 64 0 minecraft:water"},
            ],
        }
        cmds = difftest._build_prev_scenario_block_cleanup_commands(sc)
        self.assertEqual(
            cmds,
            [
                "fill 20 63 4 26 64 8 minecraft:air",
                "setblock 22 64 6 minecraft:air",
            ],
        )

    def test_prev_scenario_cleanup_covers_clone_destination(self) -> None:
        sc = {
            "name": "clone_dest_case",
            "steps": [
                {"action": "command", "cmd": "clone 0 64 0 2 66 3 20 70 30"},
            ],
        }
        cmds = difftest._build_prev_scenario_block_cleanup_commands(sc)
        # Destination box is [20..22, 70..72, 30..33], padded by +-1 for non-fluid.
        self.assertEqual(cmds, ["fill 19 69 29 23 73 34 minecraft:air"])

    def test_prev_scenario_cleanup_widens_fluid_fallback_bounds(self) -> None:
        sc = {
            "name": "fluid_fallback_case",
            "steps": [
                {"action": "command", "cmd": "setblock 10 64 10 minecraft:water"},
            ],
        }
        cmds = difftest._build_prev_scenario_block_cleanup_commands(sc)
        self.assertGreaterEqual(len(cmds), 1)
        # Fluid fallback widens XZ by +-8 ([2..18]) and extends Y down by 32 ([32..65]).
        self.assertIn("fill 2 34 2 18 65 18 minecraft:air", cmds)
        self.assertIn("fill 2 32 2 18 33 18 minecraft:air", cmds)

        # Near superflat floor, min_y clamps to -59 so bedrock/grass layers are preserved.
        low_sc = {
            "name": "fluid_near_floor_case",
            "steps": [
                {"action": "command", "cmd": "setblock 0 -58 0 minecraft:lava"},
            ],
        }
        low_cmds = difftest._build_prev_scenario_block_cleanup_commands(low_sc)
        self.assertEqual(low_cmds, ["fill -8 -59 -8 8 -57 8 minecraft:air"])

    def test_core_scenarios_lava_and_water_cobblestone_has_disjoint_bounds_and_teardown(self) -> None:
        core_path = DIFF_DIR / "scenarios" / "core_scenarios.json"
        scenarios = json.loads(core_path.read_text(encoding="utf-8"))
        by_name = {sc["name"]: sc for sc in scenarios}
        self.assertIn("lava_and_water_cobblestone", by_name)

        lava_sc = by_name["lava_and_water_cobblestone"]
        self.assertIn("bounds", lava_sc)
        self.assertIn("teardown", lava_sc)
        lava_bounds = difftest.compute_scenario_bounds(lava_sc)
        self.assertEqual(lava_bounds, (19, 62, 3, 27, 66, 9))

        teardown_cmds = difftest._build_prev_scenario_block_cleanup_commands(lava_sc)
        self.assertEqual(teardown_cmds, ["fill 20 63 4 26 64 8 minecraft:air"])

        # Verify lava_and_water_cobblestone bounds are disjoint from all other scenarios in core_scenarios.json.
        lx0, ly0, lz0, lx1, ly1, lz1 = lava_bounds
        for sc in scenarios:
            if sc["name"] == "lava_and_water_cobblestone":
                continue
            other = difftest.compute_scenario_bounds(sc, pad=0)
            if other is None:
                continue
            ox0, oy0, oz0, ox1, oy1, oz1 = other
            overlaps = (
                lx0 <= ox1 and ox0 <= lx1
                and ly0 <= oy1 and oy0 <= ly1
                and lz0 <= oz1 and oz0 <= lz1
            )
            self.assertFalse(
                overlaps,
                f"lava_and_water_cobblestone {lava_bounds} overlaps {sc['name']} {other}",
            )

    def test_java_bot_tracks_live_entities_and_remove_entities_without_weakening_snapshot(self) -> None:
        bot = object.__new__(difftest.Java263Bot)
        bot.packet_counts = {}
        bot.capture_raw = False
        bot.raw_packets = []
        bot._play_cb_names = {}
        bot.player_eid = 1
        bot.entities = {}
        bot.live_entity_ids = set()

        def add_entity_pkt(eid: int, etype: int, x: float, y: float, z: float) -> bytes:
            return (
                difftest.encode_varint(eid)
                + (b"\x00" * 16)
                + difftest.encode_varint(etype)
                + struct.pack(">ddd", x, y, z)
            )

        bot._handle_play_packet(0x01, add_entity_pkt(6, 52, 4.5, 33.31, 4.5))
        bot._handle_play_packet(0x01, add_entity_pkt(11, 72, -8.5, -58.68, -1.5))
        bot._handle_play_packet(0x01, add_entity_pkt(32, 154, 2.5, -9.87, 0.5))
        bot._handle_play_packet(0x01, add_entity_pkt(99, 159, 0.5, -60.0, 0.5))  # minecraft:player

        self.assertEqual(bot.live_entity_ids, {6, 11, 32})

        rem_payload = difftest.encode_varint(2) + difftest.encode_varint(6) + difftest.encode_varint(11)
        bot._handle_play_packet(difftest.CB_PLAY_REMOVE_ENTITIES, rem_payload)

        self.assertEqual(bot.live_entity_ids, {32})
        # Scenario snapshot entity map stays strictly intact (does not hide transient AddEntity packets).
        self.assertEqual(set(bot.entities.keys()), {"6", "11", "32", "99"})

    def test_cleanup_oracle_kills_reloaded_falling_block_online_and_clears_column(self) -> None:
        oracle = FakeOracle(port=29722, frozen=False)
        oracle.level_type = "minecraft:flat"

        class EntityReloadBot(FakeBot):
            def __init__(self, *args, **kwargs) -> None:
                super().__init__(*args, **kwargs)
                self.chunks_received = 0
                self.entities: dict[str, dict] = {}
                self.live_entity_ids: set[int] = set()
                self.block_updates: dict[str, int] = {}
                self.state = "play"
                self._loaded_anvil = False
                self._pending_despawn = False

            def pump(self, seconds: float) -> None:
                super().pump(seconds)
                if self.logged_in and not self._loaded_anvil:
                    self._loaded_anvil = True
                    self.chunks_received = 1
                    self.entities["26"] = {"type": 52, "pos": [7.5, 22.41, 2.5]}
                    self.live_entity_ids.add(26)
                elif self._pending_despawn:
                    self.live_entity_ids.discard(26)
                    self._pending_despawn = False

        killed_online = False

        def oracle_send(cmd: str) -> None:
            nonlocal killed_online
            oracle.commands.append(cmd)
            if FakeBot.instances and FakeBot.instances[0].logged_in and not FakeBot.instances[0].closed:
                bot = FakeBot.instances[0]
                if cmd == "kill @e[type=!minecraft:player]" and 26 in bot.live_entity_ids:
                    killed_online = True
                    bot._pending_despawn = True
                elif "instant_health" in cmd:
                    bot.health = 20.0
                elif "saturation" in cmd:
                    bot.food = 20

        oracle.send_command = oracle_send  # type: ignore[method-assign]
        anvil_sc = {
            "name": "anvil_combine",
            "steps": [{"action": "command", "cmd": "setblock 7 64 2 minecraft:anvil"}],
        }

        with mock.patch.object(difftest, "Java263Bot", EntityReloadBot):
            difftest._cleanup_between_scripted_scenarios(
                mode="vanilla-only",
                host="127.0.0.1",
                lw_port=29720,
                vanilla_port=29722,
                oracle=oracle,
                username="DiffBot",
                prev_scenario=anvil_sc,
            )

        self.assertTrue(killed_online)
        oracle_bot = FakeBot.instances[0]
        self.assertEqual(oracle_bot.live_entity_ids, set())
        self.assertEqual(oracle_bot.entities, {})
        self.assertIn("fill 6 63 1 8 65 3 minecraft:air", oracle.commands)
        self.assertIn("fill 7 -60 2 7 62 2 minecraft:air", oracle.commands)
        self.assertLess(
            oracle.commands.index("kill @e[type=!minecraft:player]"),
            oracle.commands.index("fill 7 -60 2 7 62 2 minecraft:air"),
        )

    def test_pump_until_entities_cleared_waits_for_zombie_death_and_kills_death_drops(self) -> None:
        kills: list[int] = []
        tracker_snapshots: list[tuple[int, int]] = []

        class ZombieDeathBot:
            def __init__(self) -> None:
                self.state = "play"
                self.entities = {"32": {"type": 154, "pos": [2.5, -9.87, 0.5]}}
                self.live_entity_ids = {32}
                self.pumps = 0

            def pump(self, seconds: float) -> None:
                self.pumps += 1
                tracker_snapshots.append((len(self.live_entity_ids), len(self.entities)))
                if self.pumps == 1:
                    # Zombie enters 20-tick death animation and drops rotten_flesh (eid 33).
                    self.entities["33"] = {"type": 72, "pos": [2.5, -10.5, 0.5]}
                    self.live_entity_ids.add(33)
                elif self.pumps == 2 and len(kills) >= 2:
                    # Follow-up kill discards item drop immediately while zombie still animates.
                    self.live_entity_ids.discard(33)
                elif self.pumps == 4:
                    # Zombie finishes deathTime==20 and server sends RemoveEntities(32).
                    self.live_entity_ids.discard(32)

        bot = ZombieDeathBot()
        cleared = difftest._pump_until_entities_cleared(
            bot,
            lambda: kills.append(bot.pumps),
            min_wait=0.0,
            max_wait=0.5,
            step_sec=0.01,
            settle_wait=0.0,
        )

        self.assertTrue(cleared)
        self.assertEqual(len(kills), 2)
        # Entities tracker was NOT cleared while zombie was still alive on pump 3.
        self.assertEqual(tracker_snapshots[2], (1, 2))
        self.assertEqual(bot.live_entity_ids, set())
        self.assertEqual(bot.entities, {})

    def test_pump_until_entities_cleared_steps_frozen_oracle_for_living_death_and_drop(self) -> None:
        oracle = FakeOracle(port=29722, frozen=True)
        total_ticks = 0
        kills = 0

        class FrozenZombieBot:
            def __init__(self) -> None:
                self.state = "play"
                self.entities = {"32": {"type": 154, "pos": [2.5, -9.87, 0.5]}}
                self.live_entity_ids = {32}
                self._dropped = False

            def pump(self, seconds: float) -> None:
                if total_ticks >= 1 and not self._dropped:
                    self._dropped = True
                    self.entities["33"] = {"type": 72, "pos": [2.5, -10.0, 0.5]}
                    self.live_entity_ids.add(33)
                if kills >= 2 and 33 in self.live_entity_ids:
                    self.live_entity_ids.discard(33)
                if total_ticks >= 20:
                    self.live_entity_ids.discard(32)

        def step(n: int) -> None:
            nonlocal total_ticks
            oracle.steps.append(n)
            total_ticks += n

        def send_kill() -> None:
            nonlocal kills
            kills += 1

        oracle.tick_step = step  # type: ignore[method-assign]
        bot = FrozenZombieBot()
        cleared = difftest._pump_until_entities_cleared(
            bot,
            send_kill,
            oracle=oracle,
            min_wait=0.0,
            step_sec=0.0,
        )

        self.assertTrue(cleared)
        self.assertEqual(kills, 2)
        self.assertGreaterEqual(total_ticks, 21)
        self.assertEqual(bot.live_entity_ids, set())
        self.assertEqual(bot.entities, {})

    def test_pump_until_entities_cleared_timeout_leaves_tracker_intact(self) -> None:
        class StuckEntityBot:
            def __init__(self) -> None:
                self.state = "play"
                self.entities = {"77": {"type": 154, "pos": [2.5, 64.0, 0.5]}}
                self.live_entity_ids = {77}

            def pump(self, seconds: float) -> None:
                pass

        bot = StuckEntityBot()
        kills = 0

        def send_kill() -> None:
            nonlocal kills
            kills += 1

        cleared = difftest._pump_until_entities_cleared(
            bot,
            send_kill,
            min_wait=0.01,
            max_wait=0.03,
            step_sec=0.01,
            settle_wait=0.01,
        )

        self.assertFalse(cleared)
        self.assertEqual(kills, 1)  # Does not spam re-kills for already-targeted EID.
        self.assertEqual(bot.live_entity_ids, {77})
        self.assertIn("77", bot.entities)

    def test_prev_scenario_cleanup_clears_falling_block_landing_columns_on_flat_only(self) -> None:
        sand_sc = {
            "name": "sand_falling_on_torch",
            "steps": [
                {"action": "command", "cmd": "setblock 4 64 4 minecraft:torch"},
                {"action": "command", "cmd": "setblock 4 66 4 minecraft:sand"},
            ],
        }
        self.assertEqual(
            difftest._build_prev_scenario_block_cleanup_commands(sand_sc, is_flat=True),
            [
                "fill 3 63 3 5 67 5 minecraft:air",
                "fill 4 -60 4 4 62 4 minecraft:air",
            ],
        )
        self.assertEqual(
            difftest._build_prev_scenario_block_cleanup_commands(sand_sc, is_flat=False),
            ["fill 3 63 3 5 67 5 minecraft:air"],
        )

        low_anvil_sc = {
            "name": "bp1_anvil_low",
            "steps": [{"action": "command", "cmd": "setblock 22 -59 4 minecraft:anvil[facing=north]"}],
        }
        self.assertEqual(
            difftest._build_prev_scenario_block_cleanup_commands(low_anvil_sc, is_flat=True),
            [
                "fill 21 -59 3 23 -58 5 minecraft:air",
                "fill 22 -60 4 22 -60 4 minecraft:air",
            ],
        )

        summon_fb_sc = {
            "name": "summon_falling_block_case",
            "steps": [{"action": "command", "cmd": "summon falling_block 9 64 3"}],
        }
        self.assertEqual(
            difftest._build_prev_scenario_block_cleanup_commands(summon_fb_sc, is_flat=True),
            ["fill 9 -60 3 9 64 3 minecraft:air"],
        )

        # soul_sand is NOT a gravity block; sand embedded in superflat floor (y=-61) is preserved.
        non_falling = {
            "name": "soul_sand_and_floor_sand",
            "steps": [
                {"action": "command", "cmd": "setblock 26 63 32 minecraft:soul_sand"},
                {"action": "command", "cmd": "setblock 25 -61 4 minecraft:sand"},
            ],
        }
        self.assertEqual(difftest._extract_prev_scenario_falling_columns(non_falling), [])

    def test_cleanup_clears_late_landed_falling_block_update(self) -> None:
        class LateLandBot:
            def __init__(self) -> None:
                self.block_updates = {
                    "7,-60,2": 12966,   # chipped_anvil landed inside prior anvil column
                    "7,64,2": 0,        # already air
                    "15,-60,4": 121,    # outside prior column -> untouched
                }
                self.pumps: list[float] = []

            def pump(self, seconds: float) -> None:
                self.pumps.append(seconds)

        sent: list[str] = []
        bot = LateLandBot()
        cleared = difftest._clear_late_landed_falling_blocks(
            bot,
            [(7, 7, 2, 2, 64)],
            sent.append,
        )
        self.assertEqual(cleared, 1)
        self.assertEqual(sent, ["setblock 7 -60 2 minecraft:air"])

    def test_cleanup_oracle_falls_back_offline_when_login_fails(self) -> None:
        class FailingBot(FakeBot):
            def login(self) -> bool:
                return False

        oracle = FakeOracle(port=29722, frozen=False)
        anvil_sc = {
            "name": "anvil_combine",
            "steps": [{"action": "command", "cmd": "setblock 7 64 2 minecraft:anvil"}],
        }
        with mock.patch.object(difftest, "Java263Bot", FailingBot):
            difftest._cleanup_between_scripted_scenarios(
                mode="vanilla-only",
                host="127.0.0.1",
                lw_port=29720,
                vanilla_port=29722,
                oracle=oracle,
                username="DiffBot",
                prev_scenario=anvil_sc,
            )

        self.assertIn("fill 6 63 1 8 65 3 minecraft:air", oracle.commands)
        self.assertIn("fill 7 -60 2 7 62 2 minecraft:air", oracle.commands)
        self.assertIn("kill @e[type=!minecraft:player]", oracle.commands)
        self.assertIn("effect give DiffBot minecraft:instant_health 1 10 true", oracle.commands)


    @staticmethod
    def _make_bare_java_bot() -> difftest.Java263Bot:
        bot = object.__new__(difftest.Java263Bot)
        bot.state = "play"
        bot.disconnected_reason = None
        bot.packet_counts = {}
        bot.capture_raw = False
        bot.raw_packets = []
        bot._play_cb_names = {}
        bot.player_eid = 1
        bot.pos = [0.5, -60.0, 0.5]
        bot.health = 20.0
        bot.food = 20
        bot.saturation = 5.0
        bot.xp_progress = 0.0
        bot.xp_level = 0
        bot.xp_total = 0
        bot.chunks_received = 1
        bot.block_updates = {}
        bot.entities = {}
        bot.live_entity_ids = set()
        bot.open_windows = []
        bot.active_windows = {}
        bot.closed_windows = []
        bot.containers = {}
        bot.chat_messages = []
        bot.decode_errors = []
        bot._sent_player_loaded = False
        bot.tick_rate = 20.0
        bot.tick_frozen = False
        bot.tick_step_remaining = 0
        bot.tick_step_events = []
        bot.sent_packets = []
        bot.send_packet = lambda pid, payload=b"": bot.sent_packets.append((pid, payload))
        return bot

    def test_no_silent_except_pass_in_handle_play_packet(self) -> None:
        src = textwrap.dedent(inspect.getsource(difftest.Java263Bot._handle_play_packet))
        tree = ast.parse(src)
        silent_handlers = []
        for node in ast.walk(tree):
            if isinstance(node, ast.ExceptHandler):
                if len(node.body) == 1 and isinstance(node.body[0], ast.Pass):
                    silent_handlers.append(node.lineno)
        self.assertEqual(silent_handlers, [], f"Found silent except:pass in _handle_play_packet: {silent_handlers}")

    def test_play_packet_decoders_record_decode_errors_without_silent_swallow(self) -> None:
        bot = self._make_bare_java_bot()
        bot.live_entity_ids.add(42)

        # Valid 1-entry header followed by truncated 2nd entry to verify atomic non-partial update.
        sec_pos = struct.pack(">Q", 0)
        valid_entry = difftest.encode_varint((1 << 12) | 0)  # state 1 at (0,0,0)
        truncated_section = sec_pos + difftest.encode_varint(2) + valid_entry + b"\x80"
        truncated_remove = difftest.encode_varint(2) + difftest.encode_varint(42) + b"\x80"

        bad_packets = [
            (0x32, b"\x00\x01", "login"),
            (0x49, b"\x80", "player_position"),
            (0x49, difftest.encode_varint(7) + struct.pack(">ddd", 1.0, 2.0, 3.0), "player_position"),
            (0x08, b"\x00" * 5, "block_update"),
            (0x08, b"\x00" * 8 + b"\x80", "block_update"),
            (0x08, b"\x00" * 8 + difftest.encode_varint(-1), "block_update"),
            (0x56, b"\x00" * 4, "section_blocks_update"),
            (0x56, sec_pos + difftest.encode_varint(-1), "section_blocks_update"),
            (0x56, truncated_section, "section_blocks_update"),
            (0x01, difftest.encode_varint(10) + b"\x00" * 4, "add_entity"),
            (0x01, difftest.encode_varint(10) + b"\x00" * 16 + difftest.encode_varint(52) + b"\x00" * 8, "add_entity"),
            (difftest.CB_PLAY_REMOVE_ENTITIES, difftest.encode_varint(-1), "remove_entities"),
            (difftest.CB_PLAY_REMOVE_ENTITIES, truncated_remove, "remove_entities"),
            (0x6A, b"\x00" * 3, "set_health"),
            (0x6A, struct.pack(">f", 18.0) + difftest.encode_varint(19), "set_health"),
            (0x69, b"\x00" * 4, "set_experience"),
            (0x69, struct.pack(">f", 0.5) + difftest.encode_varint(3) + b"\x80", "set_experience"),
            (0x3C, b"", "open_screen"),
            (0x3C, difftest.encode_varint(1), "open_screen"),
            (0x3C, difftest.encode_varint(-1) + difftest.encode_varint(2), "open_screen"),
            (difftest.CB_PLAY_CONTAINER_CLOSE, b"", "container_close"),
            (difftest.CB_PLAY_CONTAINER_CLOSE, b"\x80", "container_close"),
            (difftest.CB_PLAY_CONTAINER_CLOSE, difftest.encode_varint(-1), "container_close"),
            (difftest.CB_PLAY_CONTAINER_CLOSE, b"\x01\x02", "container_close"),
            (0x12, difftest.encode_varint(1) + difftest.encode_varint(0), "container_set_content"),
            (0x12, difftest.encode_varint(1) + difftest.encode_varint(0) + difftest.encode_varint(-5), "container_set_content"),
            (difftest.CB_PLAY_TICKING_STATE, b"\x00\x01", "ticking_state"),
            (difftest.CB_PLAY_TICKING_STEP, b"", "ticking_step"),
        ]

        for pid, payload, _expected_handler in bad_packets:
            bot._handle_play_packet(pid, payload)

        self.assertEqual(len(bot.decode_errors), len(bad_packets))
        for err, (pid, payload, expected_handler) in zip(bot.decode_errors, bad_packets):
            self.assertEqual(err["packet_id"], pid)
            self.assertEqual(err["packet_id_hex"], f"0x{pid:02X}")
            self.assertEqual(err["phase"], "play")
            self.assertEqual(err["handler"], expected_handler)
            self.assertTrue(err["error_type"])
            self.assertTrue(err["error"])
            self.assertEqual(err["payload_len"], len(payload))

        # Truncated packets must NOT emit ACKs or partially mutate state.
        self.assertEqual(bot.sent_packets, [])
        self.assertEqual(bot.block_updates, {})
        self.assertEqual(bot.entities, {})
        self.assertEqual(bot.live_entity_ids, {42})
        self.assertEqual(bot.open_windows, [])
        self.assertEqual(bot.active_windows, {})
        self.assertEqual(bot.closed_windows, [])
        self.assertEqual(bot.containers, {})

        snap = bot.snapshot()
        self.assertEqual(len(snap["decode_errors"]), len(bad_packets))

    def test_decode_errors_fail_diff_snapshots_expectations_and_exit_code(self) -> None:
        clean_bot = self._make_bare_java_bot()
        bad_bot = self._make_bare_java_bot()
        bad_bot._handle_play_packet(0x3C, difftest.encode_varint(1))  # truncated open_screen

        clean_res = {"ok": True, "snapshot": clean_bot.snapshot()}
        bad_res = {"ok": True, "snapshot": bad_bot.snapshot()}

        # Positive control: clean vs clean has zero diffs and exit code 0.
        self.assertEqual(difftest.diff_snapshots(clean_res, clean_res), [])
        self.assertEqual(
            difftest.compute_cli_exit_code({"total_diffs": 0, "results": [{"vanilla": clean_res, "livingworld": clean_res}]}),
            0,
        )

        # One-sided decode error -> hard diff.
        one_sided = difftest.diff_snapshots(clean_res, bad_res)
        dec_diffs = [d for d in one_sided if d["field"] == "decode_errors"]
        self.assertEqual(len(dec_diffs), 1)
        self.assertEqual(dec_diffs[0]["reason"], "decode_errors")
        self.assertEqual(dec_diffs[0]["reference"], [])
        self.assertEqual(len(dec_diffs[0]["candidate"]), 1)

        # Mutual identical decode errors MUST still fail closed (never false-green).
        mutual = difftest.diff_snapshots(bad_res, bad_res)
        mutual_dec = [d for d in mutual if d["field"] == "decode_errors"]
        self.assertEqual(len(mutual_dec), 1)
        self.assertEqual(mutual_dec[0]["reason"], "mutual_decode_errors")

        # check_expectations fails closed on decode_errors.
        exp_fails = difftest.check_expectations({"expect": {"logged_in": True}}, bad_res)
        self.assertEqual([f["field"] for f in exp_fails], ["decode_errors"])
        self.assertEqual(exp_fails[0]["count"], 1)

        # compute_cli_exit_code fails closed even if caller did not populate diffs/total_diffs.
        self.assertEqual(
            difftest.compute_cli_exit_code({"total_diffs": 0, "results": [{"livingworld": bad_res}]}),
            1,
        )

    def test_container_close_tracks_active_and_closed_windows_preserving_min_open_windows(self) -> None:
        self.assertEqual(difftest.CB_PLAY_CONTAINER_CLOSE, 0x11)
        bot = self._make_bare_java_bot()

        # Open furnace (wid=1, type=14), close wid=1 via 0x11, open chest (wid=2, type=2).
        bot._handle_play_packet(0x3C, difftest.encode_varint(1) + difftest.encode_varint(14))
        self.assertEqual(bot.active_windows, {"1": {"window_id": 1, "type": 14}})
        self.assertEqual(bot.closed_windows, [])

        bot._handle_play_packet(difftest.CB_PLAY_CONTAINER_CLOSE, difftest.encode_varint(1))
        self.assertEqual(bot.active_windows, {})
        self.assertEqual(bot.closed_windows, [1])
        # Cumulative open_windows log stays intact for min_open_windows contracts.
        self.assertEqual(bot.open_windows, [{"window_id": 1, "type": 14}])

        bot._handle_play_packet(0x3C, difftest.encode_varint(2) + difftest.encode_varint(2))
        snap = bot.snapshot()
        self.assertEqual(snap["decode_errors"], [])
        self.assertEqual(len(snap["open_windows"]), 2)
        self.assertEqual(snap["active_windows"], {"2": {"window_id": 2, "type": 2}})
        self.assertEqual(snap["closed_windows"], [1])

        # Existing min_open_windows contract passes across sequential open+close.
        failures = difftest.check_expectations(
            {"expect": {"logged_in": True, "min_open_windows": 2}},
            {"ok": True, "snapshot": snap},
        )
        self.assertEqual(failures, [])

        # Candidate missing container_close (0x11) must fail Java-vs-Java diff_snapshots.
        leaked_bot = self._make_bare_java_bot()
        leaked_bot._handle_play_packet(0x3C, difftest.encode_varint(1) + difftest.encode_varint(14))
        leaked_bot._handle_play_packet(0x3C, difftest.encode_varint(2) + difftest.encode_varint(2))
        diffs = difftest.diff_snapshots(
            {"ok": True, "snapshot": snap},
            {"ok": True, "snapshot": leaked_bot.snapshot()},
        )
        diff_fields = {d["field"] for d in diffs}
        self.assertIn("active_windows", diff_fields)
        self.assertIn("closed_windows", diff_fields)

        # Cross-edition comparison stays compatible when Bedrock omits active_windows/closed_windows.
        bedrock_snap = {
            "logged_in": True,
            "disconnected_reason": None,
            "health": 20.0,
            "food": 20,
            "saturation": 5.0,
            "chunks_received_gt0": True,
            "block_updates": {},
            "entities": {},
            "open_windows": [{"id": 1}, {"id": 2}],
            "containers": {},
            "chat_messages": [],
        }
        self.assertEqual(
            difftest.diff_snapshots(
                {"ok": True, "snapshot": snap},
                {"ok": True, "snapshot": bedrock_snap},
                cross_edition=True,
            ),
            [],
        )

    def test_core_scenarios_json_valid_container_reachability_bounds_and_teardown(self) -> None:
        core_path = DIFF_DIR / "scenarios" / "core_scenarios.json"
        scenarios = json.loads(core_path.read_text(encoding="utf-8"))
        self.assertIsInstance(scenarios, list)
        self.assertEqual(len(scenarios), 10)
        names = [sc["name"] for sc in scenarios]
        self.assertEqual(len(names), len(set(names)))

        by_name = {sc["name"]: sc for sc in scenarios}
        preserved = {
            "login_move_and_chunk_load",
            "sand_falling_on_torch",
            "lava_and_water_cobblestone",
            "piston_chain_and_redstone",
            "zombie_vs_player",
            "crop_growth_ticks",
        }
        container_scenarios = {
            "furnace_open_and_smelt",
            "chest_open_and_sync",
            "enchant_at_15_bookshelves",
            "anvil_combine",
        }
        self.assertEqual(set(by_name.keys()), preserved | container_scenarios)

        # Validate every container scenario has explicit bounds, floor-safe teardown, and min_open_windows >= 1.
        for cname in sorted(container_scenarios):
            sc = by_name[cname]
            self.assertIn("bounds", sc, f"{cname} missing explicit bounds")
            self.assertIn("teardown", sc, f"{cname} missing explicit teardown")
            teardown_cmds = difftest._build_prev_scenario_block_cleanup_commands(sc)
            self.assertGreaterEqual(len(teardown_cmds), 1, f"{cname} empty teardown")
            for tcmd in teardown_cmds:
                parts = tcmd.split()
                if parts[0].lower() == "fill" and len(parts) >= 7:
                    y_lo = min(int(parts[2]), int(parts[5]))
                    self.assertGreaterEqual(
                        y_lo,
                        -60,
                        f"{cname} teardown '{tcmd}' would break superflat grass layer at y=-61",
                    )
            self.assertGreaterEqual(
                int(sc.get("expect", {}).get("min_open_windows", 0)),
                1,
                f"{cname} must enforce min_open_windows >= 1 to prevent vacuous passes",
            )

        # Simulate bot position from superflat spawn (0.5, -60.0, 0.5) and assert all interacts are within reach.
        bot_pos = (0.5, -60.0, 0.5)
        interact_count = 0
        for sc in scenarios:
            for step in sc.get("steps", []):
                act = step.get("action")
                if act == "command":
                    parts = str(step.get("cmd", "")).lstrip("/").split()
                    if len(parts) >= 5 and parts[0].lower() in ("tp", "teleport") and parts[1] == "@s":
                        bot_pos = (float(parts[2]), float(parts[3]), float(parts[4]))
                elif act == "move":
                    nx, ny, nz = float(step["x"]), float(step["y"]), float(step["z"])
                    # Vanilla rejects single-tick Creative moves > 100 blocks^2/tick (OD-01 snap-back).
                    d2 = (nx - bot_pos[0]) ** 2 + (ny - bot_pos[1]) ** 2 + (nz - bot_pos[2]) ** 2
                    if d2 <= 100.0:
                        bot_pos = (nx, ny, nz)
                elif act == "interact":
                    interact_count += 1
                    bx, by, bz = float(step["x"]) + 0.5, float(step["y"]) + 0.5, float(step["z"]) + 0.5
                    feet_dist = math.dist(bot_pos, (bx, by, bz))
                    eye_dist = math.dist((bot_pos[0], bot_pos[1] + 1.62, bot_pos[2]), (bx, by, bz))
                    self.assertLessEqual(
                        feet_dist,
                        4.5,
                        f"{sc['name']} interact feet distance {feet_dist:.2f} > 4.5 (bot={bot_pos}, target={(bx, by, bz)})",
                    )
                    self.assertLessEqual(
                        eye_dist,
                        4.5,
                        f"{sc['name']} interact eye distance {eye_dist:.2f} > 4.5 (bot={bot_pos}, target={(bx, by, bz)})",
                    )
                    if sc["name"] in container_scenarios:
                        self.assertLessEqual(
                            eye_dist,
                            3.0,
                            f"{sc['name']} eye distance {eye_dist:.2f} > 3.0",
                        )
        self.assertEqual(interact_count, 4)

        # Verify enchant_at_15_bookshelves places exactly 15 bookshelves and keeps bot doorway open.
        ench_shelves: set[tuple[int, int, int]] = set()
        ench_bot_block: tuple[int, int, int] | None = None
        for step in by_name["enchant_at_15_bookshelves"]["steps"]:
            cmd = str(step.get("cmd", "")).lstrip("/").split()
            if len(cmd) >= 8 and cmd[0] == "fill" and cmd[7] == "minecraft:bookshelf":
                x0, y0, z0, x1, y1, z1 = (int(v) for v in cmd[1:7])
                for x in range(min(x0, x1), max(x0, x1) + 1):
                    for y in range(min(y0, y1), max(y0, y1) + 1):
                        for z in range(min(z0, z1), max(z0, z1) + 1):
                            ench_shelves.add((x, y, z))
            elif len(cmd) >= 5 and cmd[0] == "tp" and cmd[1] == "@s":
                ench_bot_block = (math.floor(float(cmd[2])), math.floor(float(cmd[3])), math.floor(float(cmd[4])))
        self.assertEqual(len(ench_shelves), 15)
        self.assertIsNotNone(ench_bot_block)
        self.assertNotIn(ench_bot_block, ench_shelves)

        # Verify all explicit scenario bounds are pairwise disjoint and clear of sand_falling_on_torch column (4, z=4).
        bounded = {
            sc["name"]: difftest.compute_scenario_bounds(sc)
            for sc in scenarios
            if sc.get("bounds")
        }
        bounded_names = sorted(bounded.keys())
        for i, name_a in enumerate(bounded_names):
            ax0, ay0, az0, ax1, ay1, az1 = bounded[name_a]
            self.assertFalse(
                ax0 <= 4 <= ax1 and az0 <= 4 <= az1,
                f"{name_a} bounds {bounded[name_a]} overlap sand_falling_on_torch column (4, *, 4)",
            )
            for name_b in bounded_names[i + 1:]:
                bx0, by0, bz0, bx1, by1, bz1 = bounded[name_b]
                overlaps = (
                    ax0 <= bx1 and bx0 <= ax1
                    and ay0 <= by1 and by0 <= ay1
                    and az0 <= bz1 and bz0 <= az1
                )
                self.assertFalse(overlaps, f"{name_a} {bounded[name_a]} overlaps {name_b} {bounded[name_b]}")


if __name__ == "__main__":
    unittest.main()
