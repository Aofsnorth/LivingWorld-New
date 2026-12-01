# PL4 — Environmental Damage & Vitals Exact Tick Order & Feedback

- **Branch / Worktree**: `wp/s6-pl4` (`.cache/worktrees/s6-pl4`)
- **Port Range**: `25300-25399`
- **Status**: Completed (5/5 mandatory Goose gates PASS + standalone `test_area10_player` PASS)

## Changes Implemented
1. **Oracle-Verified Java 26.3 Fire, Lava, Cactus, Magma, Drowning, Fall & Absorption (`src/entity/player/{types,effects,vitals_damage,vitals}.goose`)**:
   - **Fire**: Exact `-20..-1` contact timer, dry reset to `-20`, 8s (`160` tick) ignition at `0`, `BaseFireBlock` RNG `+1..+2` contact refresh, `in_fire` (armor-checked) vs `on_fire` (armor-bypassing on 20-tick boundary), Fire Resistance still igniting/tracking `fire_ticks` while blocking damage, and water extinguishing to `-20` with `fire_extinguished = true`.
   - **Lava, Cactus & Magma**: 10-tick damage intervals, 4 HP lava + 300-tick burn, magma sneaking/Fire Resistance immunity, `fire_damage` gamerule support via `tick_player_environment_with_rules`.
   - **Drowning**: 300 max air, `-1/tick` underwater, `-20 -> 0` 2 HP damage (`drowning_only` flag), `+4/tick` recovery without erroneous Java `0 -> 300` reset, `drowning_damage` gamerule support.
   - **Fall Damage**: `VANILLA_FALL_SAFE_BLOCKS = 3.0`, Survival + Adventure (`0 || 2`), Creative/Spectator reset, Protection + Feather Falling EPF, `fall_damage` gamerule flag in `update_movement_at_ns_rules`.
   - **Absorption**: Shield-first `apply_absorbed_health_loss`, auto-removal of `EFFECT_ABSORPTION` on depletion, `last_damage_absorbed_only` flag, `has_last_death`/`last_death_pos` recording.
2. **Tests (`tests/test_area10_player.goose`)**:
   - Added `test_pl4_env_damage_fire_drowning_fall_absorption`.

## Interface Change Requests (ICRs)
- **ICR-PL4-01 (`src/protocol/java/transport.goose`, `src/server/server_loop.goose`)**: Pass `fire_damage`/`drowning_damage`/`fall_damage` gamerule flags and emit `UpdateAttributes` (`max_absorption`) + metadata index 17 for absorption shield changes, suppressing `SetHealth` when `p.last_damage_absorbed_only` is true.
