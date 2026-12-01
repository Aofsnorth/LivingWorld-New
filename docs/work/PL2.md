# PL2 — Collision Shapes, Step-Up, Suffocation & Entity Push

- **Branch / Worktree**: `wp/s6-pl2` (`.cache/worktrees/s6-pl2`)
- **Port Range**: `25100-25199`
- **Status**: Completed (5/5 mandatory Goose gates PASS + standalone `test_area10_player` PASS)

## Changes Implemented
1. **Collision Shapes (`src/entity/player/vitals_damage.goose`, `src/entity/player/types.goose`)**:
   - Added `frozen_ticks`, `in_powder_snow`, `suffocation_ticks` on `player::Player`.
   - Implemented `block_collision_height` covering full blocks (`1.0`), slabs (`0.5` bottom / `1.0` top/double), stairs (`1.0`), fences/walls/fence gates (`1.5`), soul sand/mud (`0.875`), farmland/dirt_path/honey (`0.9375`), carpets (`0.0625`), scaffolding (solid top when `player_y >= by+1` and `!sneaking`), and powder snow (solid top when wearing leather boots, `!sneaking`, and `player_y >= by+1`).
   - Implemented `wearing_leather_boots` and `wearing_any_leather_armor`.
   - Updated `block_intersects_any_player` to zero-copy `for &p in mgr.players`.
2. **Step-Up, Suffocation, Powder Snow Freeze & Entity Push**:
   - Implemented `resolve_step_up` (`STEP_UP_HEIGHT = 0.6` with headroom clearance verification).
   - Implemented `is_suffocating_block` (full opaque cubes only, excluding glass/leaves/slabs/stairs/fences/walls/scaffolding/powder_snow) and `tick_player_suffocation` (eye-level `0.08` box, `1.0` HP `inWall` every 10 ticks in Survival/Adventure).
   - Implemented `tick_player_powder_snow_freeze` (+1/tick to 140, 1.0 HP `freeze` every 40 ticks above 140 unless wearing any leather armor; -2/tick thaw).
   - Implemented `compute_entity_push` matching vanilla Java `Entity.push` (`0.01` threshold, `1/d` clamped, `0.05 * (1 - push_reduction)`).
3. **Tests (`tests/test_area10_player.goose`)**:
   - Added `test_pl2_collision_stepup_suffocation_and_push`.

## Interface Change Requests (ICRs)
- **ICR-PL2-01 (`src/server/server_loop.goose`)**: Invoke `player::tick_player_suffocation` and `player::tick_player_powder_snow_freeze(p, w, gr.freeze_damage)` during the player tick phase.
- **ICR-PL2-02 (`src/server/server_loop.goose` & `src/protocol/java/transport.goose`)**: Wire `player::tick_player_motion` T+1 `SetEntityMotion` emission (observer then owner) for dry/magma/lava contact ticks to close the remaining `contact_motion_matched.py` strict failures (`dry=1`, `magma=10`, `lava=10` missing T+1 motion packets and comparable `deltaMovement` state).

## 2026-12-01 Live Java 26.3 Oracle Verification (`wp/s6-player-combat-commands`)
- `python -m unittest discover -s tools/difftest -p "test_contact_motion_matched.py"`: **5/5 PASS**.
- `tools/difftest/contact_motion_matched.py` (`.cache/contact-motion-fresh` vs `.cache/contact-motion-candidate`): `dry` (`offered=True, strict=False, failures=1`), `magma` (`offered=True, strict=False, failures=10`), `lava` (`offered=True, strict=False, failures=10`). Confirmed `src/entity/player/vitals.goose` (`tick_player_motion`, `java_ground_motion_y = -0.0784000015258789`, lava `motion_y = -0.02`) matches the measured Vanilla 26.3 constants; wire-level T+1 emission awaits `ICR-PL1-01`/`ICR-PL2-02`.

