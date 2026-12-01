# PL5 — Hunger, Saturation, Exhaustion, Natural Regeneration & Status Effect Ticking

- **Branch / Worktree**: `wp/s6-pl5` (`.cache/worktrees/s6-pl5`)
- **Port Range**: `25400-25499`
- **Status**: Completed (5/5 mandatory Goose gates PASS + standalone `test_area10_player` PASS)

## Changes Implemented
1. **Hunger, Exhaustion & Adventure Mode Parity (`src/entity/player/vitals.goose`)**:
   - Enabled hunger ticking, natural regeneration (`natural_health_regeneration`), starvation, `EFFECT_HUNGER`, and `EFFECT_SATURATION` for both Survival (`0`) and Adventure (`2`) modes (previously restricted to Survival only).
   - Added Survival/Adventure-gated player exhaustion helpers: `exhaust_player_move`, `exhaust_player_jump`, `exhaust_player_attack`, `exhaust_player_break_block`.
2. **Status Effect Ticking (`src/entity/player/{types,effects,vitals}.goose`)**:
   - Implemented `EFFECT_HEALTH_BOOST` (`max_health = 20 + 4*(amp+1)` on apply; restores `20.0` and clamps `health <= max_health` on remove/expire/clear).
   - Implemented `EFFECT_ABSORPTION` (`4*(amp+1)` shield on apply, shield-first `apply_absorbed_health_loss`, auto-expiry on depletion).
   - Fixed `EFFECT_POISON` to skip Creative/Spectator, respect absorption shield, and preserve the non-lethal `1.0` HP floor.
   - Verified `EFFECT_INSTANT_HEALTH` (`4 << amp` + 1-tick deferred `queue_command_instant_health` lifecycle), `EFFECT_INSTANT_DAMAGE` (`6 << amp`), `EFFECT_REGEN` (`50 >> amp`), and `EFFECT_WITHER` (`40 >> amp`, lethal).
3. **Tests (`tests/test_area10_player.goose`)**:
   - Added `test_pl5_hunger_regen_and_status_effects`.

## Interface Change Requests (ICRs)
- **ICR-PL5-01 (`src/world/hunger.goose`)**: Audit exact Java 26.3 saturation-boosted regeneration exhaustion formula (`min(sat, 6.0)` / 6.0 HP-scaled exhaustion) outside Squad 6 owned paths.
