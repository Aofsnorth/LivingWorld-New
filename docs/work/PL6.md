# PL6 — Gamemodes, Death/Respawn Lifecycle, Waypoints & Official Java 26.3 Gamerules

- **Branch / Worktree**: `wp/s6-pl6-gm` (`.cache/worktrees/s6-pl6-gm`)
- **Port Range**: `25500-25599`
- **Status**: Completed (5/5 mandatory Goose gates PASS + standalone `test_area10_player` PASS)

## Changes Implemented
1. **Gamemode Abilities & Transitions (`src/entity/player/{types,vitals}.goose`)**:
   - Added `previous_gamemode`, `death_ticks`, `has_last_death`, `last_death_pos` on `player::Player`.
   - Implemented `PlayerAbilities` + `abilities_for_gamemode(gm, flying)` for Survival (0), Creative (1), Adventure (2), Spectator (3) with exact Java 26.3 flags byte (`0x00`, `0x0F`/`0x0D`, `0x00`, `0x07`).
   - Implemented `set_player_gamemode(p, new_gm)` tracking `previous_gamemode`, updating `flying`, clearing fire/air/fall_distance in Creative/Spectator, and setting `meta_dirty = true`.
2. **All 42 Official Java 26.3 Gamerules (`src/command/gamerule.goose`)**:
   - Expanded `GameRules` from 17 to 42 official Java 26.3 rules with defaults (adding `announce_advancements`/`show_advancement_messages`, `immediate_respawn`, `freeze_damage`, `do_entity_drops`, `do_mob_loot`, `do_insomnia`, `do_patrol_spawning`, `do_trader_spawning`, `do_warden_spawning`, `command_block_output`, `send_command_feedback`, `reduced_debug_info`, `spectators_generate_chunks`, `disable_raids`, `forgive_dead_players`, `universal_anger`, `water_source_conversion`, `lava_source_conversion`, `tnt_explodes`, `locator_bar`, `max_command_chain_length`, `command_modification_block_limit`, `players_nether_portal_default_delay`, `snow_accumulation_height`, `minecart_max_speed`).
   - Added `gamerule_java_26_3_name_at` and updated `find_gamerule_index` to accept BOTH Java 26.3 canonical `snake_case` (with optional `minecraft:` prefix) AND legacy/Bedrock `camelCase` aliases.
3. **Tests (`tests/test_area10_player.goose`, `tests/test_area11_commands.goose`)**:
   - Added `test_pl6_gamemodes_and_respawn_lifecycle` in `tests/test_area10_player.goose`.
   - Updated `test_gamerules_vanilla_26_3` in `tests/test_area11_commands.goose` to assert all 42 gamerules and Java 26.3 `minecraft:` snake_case aliases.

## Interface Change Requests (ICRs)
- **ICR-PL6-01 (`src/protocol/java.goose`, `src/protocol/java_packets/entities.goose`, `src/protocol/java/types.goose`)**: Integrate `src/protocol/java/respawn.goose` (69-byte RespawnInfo + bundled observer re-pairing) and `src/protocol/java/waypoints.goose` (death teardown before periodic time, T+1 respawn restore) once `java_packets::RespawnInfo` and `JavaConn` waypoint fields are merged on `main`.
- **ICR-PL6-02 (`src/world/world/types.goose`)**: Wire `fall_damage`, `fire_damage`, `drowning_damage`, `freeze_damage`, `random_tick_speed`, and `immediate_respawn` fields on `world::World` in `sync_gamerule_to_world`.
