---
wp: VP-PL01
agent: PL01
role: Player Movement Handlers Audit & Parity Fixes (Java & Bedrock)
date: 2026-12-06
status: done
owned_paths:
  - src/protocol/java/play_world_move.goose
  - src/protocol/bedrock/play_movement.goose
  - src/protocol/bedrock/play_movement_riding.goose
  - src/protocol/bedrock/play_movement_world.goose
  - docs/work/VP-PL01.md
---

# VP-PL01 — Player Movement Parity Audit & Fixes (Java 26.3 & Bedrock 2225)

Static audit and targeted parity fixes across the Java (`play_world_move.goose`) and Bedrock (`play_movement.goose`, `play_movement_riding.goose`, `play_movement_world.goose`) movement handlers against Vanilla Java `26.3` (`ServerGamePacketListenerImpl.handleMovePlayer` / `LivingEntity.jumpFromGround`). Per mission rules, no `goose build`, `goose run`, or `server.jar` invocations were executed.

---

## 1. Evidence-Backed Findings

### A. Java Movement — `src/protocol/java/play_world_move.goose`
1. **P0 (`OD-01`) — Creative/Spectator/flying exempted from Vanilla `"moved too quickly!"` snap-back (`play_world_move.goose:346` before edit; `351` after)**:
   `validate_java_move()` restricted the `> 100.0 block²/packet` (`300.0` when `elytra_flying`) snap-back to `(p.gamemode == GM_SURVIVAL || p.gamemode == GM_ADVENTURE) && !p.flying`. On Vanilla Java `26.3` dedicated servers (`!isSingleplayerOwner()`), `handleMovePlayer` enforces the `100.0`/`300.0` 3D cap across all gamemodes, including Creative. This caused `core_scenarios.json` (`login_move_and_chunk_load`) to accept a 124-block jump to `(1.5, 64.0, 1.5)` while Vanilla snapped back to `(6.5, -60.0, 5.5)`, cascading into `5` diffs in `.cache/vp_w1_core.json` (`docs/work/VP-QA03.md` `OD-01`).
2. **P0/P1 — Creative/Spectator auto-acknowledged pending teleports on far-away packets (`play_world_move.goose:311-318` before edit; `318-325` after)**:
   `ac_ex_tp` included `p.gamemode == GM_CREATIVE || p.gamemode == GM_SPECTATOR`, so any in-flight or repeated move packet in Creative/Spectator immediately cleared `p.tp_pending` and set `just_acked_tp = true`, bypassing both server-initiated teleport confirmation and the subsequent sleeping/`"moved too quickly!"` guards.
3. **P2 — Missing self-defending NaN/Inf/bounds check in `validate_java_move()` (`play_world_move.goose:300`)**:
   Callers in `play_world.goose` validated `is_valid_java_coords`/`is_valid_java_rot`, but `validate_java_move()` itself lacked an entry guard against NaN/Inf or coordinates outside Vanilla `containsInvalidValues` bounds (`±30,000,000` XZ, `±20,000,000` Y).
4. **P2 — Delayed `elytra_flying` clear on landing (`play_world_move.goose:599`)**:
   `p.elytra_flying` remained `true` until the next 20 Hz tick (`vitals.goose:144-147`) instead of clearing immediately when a movement packet reported `on_ground == true`.

### B. Bedrock Movement — `src/protocol/bedrock/play_movement.goose`
1. **P0/P1 — Missing Vanilla `"moved too quickly!"` 3D cap across gamemodes & Creative/Spectator `tp_pending` bypass (`play_movement.goose:127`, `179-214` before edit; `132`, `201-236` after)**:
   - `ac_ex_tp` included `gamemode == 1 || gamemode == 3`, allowing Creative/Spectator players to clear `tp_pending` with pre-teleport packets.
   - `ac_exempt` skipped all speed/3D distance checks for Creative/Spectator, leaving no `100.0`/`300.0 block²/tick` cap on single-packet teleports, and did not exempt `p.flying` / `p.elytra_flying` from the ground horizontal speed gate.
   - Missing sleeping displacement snap-back (`sdist_sq <= 1.0`, `play_movement.goose:172-193` after).
2. **P1 — Coordinate bounds (`±30,000,000` XZ, `±20,000,000` Y) unchecked (`play_movement.goose:84-88` before edit; `83-90` after)**:
   `bmv_is_finite` rejected NaN/Inf, but finite extreme floats (e.g. `1e30`) were not rejected before `floor(...) as i32` and chunk index math.
3. **P1 — `StartFlying`/`StopFlying` (bits 42/43) and `StartGliding`/`StopGliding` (bits 32/33) not synced to player state (`play_movement.goose:113-116`, `316-321` before edit; `116-122`, `383-413` after)**:
   - `flag_fly_toggle` never updated `pmgr.players[pidx].flying` for Creative (`gm == 1`) or Spectator (`gm == 3`), and skipped authoritative gamemode resync for ops in Survival/Adventure.
   - Elytra glide flags (bits 32/33) were ignored, leaving `elytra_flying` permanently `false` on Bedrock.
4. **P1 — Direct `hunger::exhaust_jump` bypassed gamemode/flying guards (`play_movement.goose:314` before edit; `396` after)**:
   Calling `hunger::exhaust_jump` directly exhausted Creative, Spectator, and flying Bedrock players on jump instead of delegating to authoritative `player::exhaust_player_jump`.

### C. Bedrock Riding & World Helpers — `play_movement_riding.goose`, `play_movement_world.goose`
1. **P2 — Boat riding omitted `fall_distance = 0.0` reset (`play_movement_riding.goose:104-110`)**:
   Minecart (`line 127`) and horse (`lines 150, 215`) branches reset `pmgr.players[pidx].fall_distance = 0.0`, while the boat branch did not.
2. **`play_movement_world.goose` (Audited Clean)**:
   NaN/Inf guards (`bmvw_is_finite`), dimension Y clamping (`bmvw_dim_min_y`/`bmvw_dim_max_y`), 5-point ground support checks (`is_solid_ground_at_dim`), safe dismount sync (`send_bedrock_dismount_sync`, `dismount_bedrock_rider_by_entity_id`), and pressure plate/big dripleaf handlers are consistent and require no edits.

---

## 2. Fixes Applied

- **`src/protocol/java/play_world_move.goose`**:
  - Added entry NaN/Inf/coordinate bounds guard (`±30,000,000` XZ, `±20,000,000` Y, finite `yaw`/`pitch`) in `validate_java_move()`.
  - Tightened `ac_ex_tp` to `p.ac_profile.exempt` (removing `GM_CREATIVE`/`GM_SPECTATOR` auto-ack of `tp_pending`).
  - Removed `(p.gamemode == GM_SURVIVAL || p.gamemode == GM_ADVENTURE) && !p.flying` from the `"moved too quickly!"` 3D snap-back guard so dedicated-server Creative/Spectator/flying moves obey the Vanilla `100.0` (`300.0` elytra) `block²/packet` cap (`OD-01`).
  - Cleared `p.elytra_flying = false` (`p.meta_dirty = true`) immediately on landing (`on_ground`) in `finish_java_move()`.
- **`src/protocol/bedrock/play_movement.goose`**:
  - Added `±30,000,000` XZ / `±20,000,000` Y bounds check alongside `bmv_is_finite()`.
  - Tightened `ac_ex_tp` to `pmgr.players[pidx].ac_profile.exempt`.
  - Added sleeping displacement snap-back (`> 1.0 block²`) and Vanilla 3D `"moved too quickly!"` cap (`100.0` / `300.0` elytra, scaled by `tick_delta` clamped to `[1, 5]`) across all gamemodes, while exempting `flying`/`elytra_flying` from the ground horizontal speed gate.
  - Wired `StartGliding`/`StopGliding` (bits 32/33) via `player::can_start_elytra_glide()` + landing clear, and `StartFlying`/`StopFlying` (bits 42/43) to `p.flying` / `p.fall_distance = 0.0` (forcing `flying = false` + authoritative gamemode resync in Survival/Adventure).
  - Replaced direct `hunger::exhaust_jump` with `player::exhaust_player_jump` and removed unused `import world.hunger`.
- **`src/protocol/bedrock/play_movement_riding.goose`**:
  - Added `pmgr.players[pidx].fall_distance = 0.0;` in the boat-riding branch.

---

## 3. Verification Status & Needs

- **Executed (PASS)**:
  - `py -u tools/cli/check_deps.py --root .` → `PASS: 0 layer/edition/lw.build violations, 0 import cycles` (`439` `.goose` files, `2,348` edges).
- **Deferred to Prime Orchestrator (requires exclusive build/test/oracle lock)**:
  - `goose check livingworld.goose`
  - `goose run tests/run_tests.goose` (specifically `test_area10_player.goose` and `test_crossplay.goose` movement/anticheat/teleport/riding assertions)
  - `goose run tests/test_area02_bedrock_protocol.goose`
  - Live Java `26.3` oracle differential run on `tools/difftest/scenarios/core_scenarios.json` (`--scope-scenario-bounds`) to confirm `OD-01` (`5` snap-back cascade diffs in `.cache/vp_w1_core.json`) drops to `0` diffs.
