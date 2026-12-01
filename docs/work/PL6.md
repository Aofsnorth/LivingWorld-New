# PL6 — Gamemodes, Death/Respawn Lifecycle, Waypoints & Official Java 26.3 Gamerules

- **Branch / Worktree**: `wp/s6-w7` (`.cache/worktrees/s6-w7`, branched from `main` @ `b72317f`)
- **Port Range**: `25600-25699`
- **Status**: Verified against live Java 26.3 oracle (`0` divergences on respawn lifecycle & random tick rule) + 5/5 mandatory Goose gates + standalone `test_area10_player` & `test_area11_commands` PASS

## Changes Implemented
1. **Gamemode Abilities & Transitions (`src/entity/player/{types,vitals}.goose`)**:
   - Added `previous_gamemode`, `death_ticks`, `has_last_death`, `last_death_pos` on `player::Player`.
   - Implemented `PlayerAbilities` + `abilities_for_gamemode(gm, flying)` for Survival (0), Creative (1), Adventure (2), Spectator (3) with exact Java 26.3 flags byte (`0x00`, `0x0F`/`0x0D`, `0x00`, `0x07`).
   - Implemented `set_player_gamemode(p, new_gm)` tracking `previous_gamemode`, updating `flying`, clearing fire/air/fall_distance in Creative/Spectator, and setting `meta_dirty = true`.
2. **Java 26.3 Gamerule Audit & Fixes (`src/command/gamerule.goose`)**:
   - Audited all 42 current entries against official Java 26.3 `server-26.3.jar` (`net.minecraft.world.level.gamerules.GameRules`) and `.cache/mc-26.3/generated/reports/commands.json` (59 official rules total).
   - Fixed 3 canonical Java 26.3 snake_case names in `gamerule_java_26_3_name_at` while preserving legacy aliases in `find_gamerule_index`:
     - idx 37: `max_command_chain_length` -> `max_command_sequence_length`
     - idx 38: `max_command_modification_block_limit` -> `max_block_modifications`
     - idx 40: `snow_accumulation_height` -> `max_snow_accumulation_height`
   - Enforced official Java 26.3 integer bounds in `gamerule_set_int`:
     - idx 38 (`max_block_modifications`): `min = 1`
     - idx 40 (`max_snow_accumulation_height`): `0..=8`
     - idx 41 (`max_minecart_speed`): `1..=1000`
3. **Respawn & Waypoint Lifecycle (`src/protocol/java/respawn.goose`, `src/protocol/java/waypoints.goose`)**:
   - Audited against live official Java 26.3 `server.jar` traces (`respawn_lifecycle_fixture.py`): owner/observer respawn timelines, `minecraft:bundle_delimiter` pairing, `ClientboundRespawnPacket` decoded fields, death waypoint teardown before periodic `set_time`, and T+1 respawn waypoint restore match with `0` divergences.

## Live Java 26.3 Oracle Verification (Ports `25600-25699`, Scratch `.cache/tmp/S6_w7`)
- **`tools/difftest/test_respawn_lifecycle_fixture.py`**: **5/5 PASS** (`OK`).
- **`tools/difftest/respawn_lifecycle_fixture.py`** (official Java 26.3 oracle on port `25610` vs rebuilt `livingworld.exe` on port `25614`): **PASS — 0 divergences** (`hp: 0.0 -> 20.0`, `food=20`, `sat=5.0`, `pos_after_respawn=[0.5, 100.0, 0.5]`, exact owner/observer timelines, bundled pairing, decoded respawn packet, and death/respawn waypoint order & payloads).
- **`tools/difftest/random_tick_rule_fixture.py`** (official Java 26.3 oracle on port `25620` vs rebuilt `livingworld.exe` on port `25624`): **PASS — `ok: true`, 0 divergences in scope** (`exact_disabled_states: true` — 256/256 grass, 0 dirt on both; `positive_speed_observed_both: true` — oracle 81 grass / 175 dirt, candidate 86 grass / 170 dirt after 60 ticks at speed 64).

## Interface Change Requests (ICRs)
- **ICR-PL6-01 (RESOLVED)**: `src/protocol/java/respawn.goose` and `src/protocol/java/waypoints.goose` are now integrated on `main` and verified at `0` divergences against the live Java 26.3 oracle.
- **ICR-PL6-02 (PARTIALLY RESOLVED — `src/world/world/types.goose`, `src/command/gamerule.goose`, `src/protocol/java/types.goose`)**: `fall_damage`, `natural_health_regeneration`, and `random_tick_speed` are now wired on `world::World` and synced in `sync_gamerule_to_world`. Remaining world/server fields still needed for full runtime enforcement: `fire_damage`, `drowning_damage`, `freeze_damage`, `immediate_respawn`, `respawn_radius`, and live sync of `locator_bar` to `JavaServer.locator_bar`.
- **ICR-PL6-03 (`tests/test_area11_commands.goose`, `src/command/gamerule.goose`, `src/protocol/java_packets/play_state.goose`, `src/protocol/bedrock_packets/handshake.goose`)**: Official Java 26.3 `server-26.3.jar` (`net.minecraft.world.level.gamerules.GameRules`) defines **59** gamerules, whereas `GAMERULE_COUNT` is currently pinned to `42` by `assert(command::GAMERULE_COUNT == 42)` in `tests/test_area11_commands.goose`. Expand `GameRules` and `GAMERULE_COUNT` to `59` by adding the 17 missing official Java 26.3 rules: `allow_entering_nether_using_portals` (`true`), `block_explosion_drop_decay` (`true`), `command_blocks_work` (`true`), `elytra_movement_check` (`true`), `ender_pearls_vanish_on_death` (`true`), `global_sound_events` (`true`), `limited_crafting` (`false`), `log_admin_commands` (`true`), `max_command_forks` (`65536`, `min=0`), `mob_explosion_drop_decay` (`true`), `player_movement_check` (`true`), `players_nether_portal_creative_delay` (`0`, `min=0`), `projectiles_can_break_blocks` (`true`), `spawn_monsters` (`true`), `spawner_blocks_work` (`true`), `spread_vines` (`true`), and `tnt_explosion_drop_decay` (`false`).
- **ICR-PL6-04 (`src/command/cmd_world.goose`, `src/command/gamerule.goose`, `src/protocol/java_packets/play_state.goose`, `tests/test_area11_commands.goose`)**:
  1. `fire_spread_radius_around_player`: in official Java 26.3 `GameRules.class`, this is an **integer** (`default=128`, `min=-1`), not a bool aliased to legacy `doFireTick` (`true`); requires updating `GameRules` typing, `cmd_world.goose` negative-int allowance (`min=-1`), and `tests/test_area11_commands.goose`.
  2. `raids` vs `disableRaids`: in official Java 26.3 `GameRules.class`, `raids` defaults to `true` (raids enabled), which is the logical inverse of legacy `disableRaids` (`false`); requires polarity-aware get/set handling in `cmd_world.goose` / `gamerule.goose`.
  3. Bounds enforcement in `/gamerule`: `src/command/cmd_world.goose` currently ignores the `bool` return of `gamerule_set_int(...)` and checks only `n < 0 || n > 1000000`; surface `gamerule_set_int` bounds rejections (`min=1` for `max_block_modifications`, `0..=8` for `max_snow_accumulation_height`, `1..=1000` for `max_minecart_speed`).
  4. Java 26.3 Brigadier command tree: `src/protocol/java_packets/play_state.goose` currently registers only legacy camelCase `gamerule_name_at(gi)` under `/gamerule`; register canonical Java 26.3 `snake_case` names (and `minecraft:`-prefixed literals) to match `.cache/mc-26.3/generated/reports/commands.json`.
