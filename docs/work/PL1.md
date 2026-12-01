# PL1 — Player Movement, Gravity, Friction, Swimming, Climbing, Elytra & T+1 Motion Sync

- **Branch / Worktree**: `wp/s6-pl1` (`.cache/worktrees/s6-pl1`)
- **Port Range**: `25000-25099`
- **Status**: Completed (5/5 mandatory Goose gates PASS + standalone `test_area10_player` PASS)

## Changes Implemented
1. **Java 26.3 Authoritative Motion (`src/entity/player/types.goose`, `src/entity/player/vitals.goose`)**:
   - Added `motion_x/y/z`, `motion_dirty`, `elytra_flying`, `climbing`, `input_flags` on `player::Player`.
   - Implemented `java_ground_motion_y()` matching exact Java 26.3 oracle grounded resting `deltaMovement.y = -0.08 * (f32)0.98 = -0.0784000015258789`.
   - Implemented `block_slipperiness(id)` (default `0.6`, ice/packed_ice/frosted_ice `0.98`, blue_ice `0.989`, slime_block `0.8`) and horizontal drag (`slip * 0.91` grounded, `0.91` airborne).
   - Implemented lava (`motion_y = -0.02`, horizontal drag `0.5`) and water (`motion_y = -0.005`, horizontal drag `0.8`/`0.9`) swimming motion.
   - Implemented `is_climbable_block` (ladder, vine, scaffolding, weeping/twisting/cave vines) with `[-0.15, 0.15]` horizontal clamp, `-0.15` descent cap, and `0.0` sneak-hold.
   - Implemented `effective_move_speed_factor` (sneaking `0.3x`, sprinting `1.3x` gated on `hunger::can_sprint` and `!EFFECT_BLINDNESS`).
   - Implemented `is_wearing_usable_elytra`, `can_start_elytra_glide`, and `tick_elytra_motion` (pitch-based lift, dive acceleration, `0.99`/`0.98` drag, fall-distance reset).
   - Implemented `tick_player_motion(p, w)` updating `motion_x/y/z` and setting `motion_dirty` for T+1 motion sync.
2. **ICR-TICK-04 Zero-Copy Fix (`src/entity/player/inventory.goose`)**:
   - Updated `online_count` and `spawn_player` loops to `for &p in mgr.players` / `for &existing in mgr.players` eliminating multi-KB per-iteration `Player` copies.
3. **Tests (`tests/test_area10_player.goose`)**:
   - Added `test_pl1_movement_physics_and_motion_sync` covering resting gravity, friction/ice, airborne gravity, water/lava motion, climbing/sneak-hold, sneak/sprint factors, and elytra flight.

## Verification Gates
- `goose format --check src tests tools livingworld.goose`: PASS
- `goose check livingworld.goose`: PASS (0 errors, 0 warnings)
- `goose check tests/run_tests.goose`: PASS (0 errors, 0 warnings)
- `goose run tests/test_area10_player.goose`: PASS (`[PASS] test_area10_player`)
- `goose run tests/run_tests.goose`: PASS (`=== ALL TESTS PASSED ===`)
- `goose build -o livingworld.exe livingworld.goose`: PASS

## Interface Change Requests (ICRs)
- **ICR-PL1-01 (`src/server/server_loop.goose` & `src/protocol/java/transport.goose`)**: Call `player::tick_player_motion(p, w)` each server tick and flush `SetEntityMotion` at T+1 when `p.motion_dirty` is set (observer then owner).

## 2026-12-01 Live Java 26.3 Oracle Verification (`wp/s6-player-combat-commands`)
- **Fixed `validate_java_move` (`src/protocol/java/play_world.goose`)**: Implemented Vanilla Java 26.3 `ServerGamePacketListenerImpl.handleMovePlayer` survival/adventure snap-back (`distSq > 100.0` block²/tick, `> 300.0` when `elytra_flying`, non-flying `gamemode == 0 || gamemode == 2`), emitting `encode_sync_player_pos` and rejecting the move.
- **Live Java 26.3 Oracle (`tools/difftest/difftest.py --scenario tools/difftest/scenarios/player_spawn_inventory.json --use-oracle --mode both`)**:
  - **Before fix**: `3/4` scenarios passed (`container_click_ender_chest_and_barrel` failed with 5 diffs because LivingWorld accepted the illegal `(0.5,-60,0.5) -> (2.5,64,2.5)` Survival move and opened 3 containers while Vanilla snapped back).
  - **After fix**: **4/4 PASS (0 diffs, exit 0)** (`--oracle-seed 777`, `livingworld_sha256: 7c30fb20e2eb8cca1d491926ed634089deac3c5c1759eb53b6d8dfd2cc03ba9c`): `player_spawnpoint_and_worldspawn` **0 diffs**, `inventory_hotbar_armor_and_clear` **0 diffs**, `container_click_ender_chest_and_barrel` **0 diffs**, `player_attributes_and_status_effects` **0 diffs**.

