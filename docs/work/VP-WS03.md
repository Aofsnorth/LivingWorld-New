---
wp: VP-WS03
agent: WS03
squad: 7
role: World Systems — Portals & Dimension Transitions Audit & Fixes
date: 2026-12-06
baseline_head: 3fee7e9
status: done
owned_paths:
  - src/protocol/bedrock/play_dimension.goose
  - src/world/terrain/dimensions_end.goose
  - docs/work/VP-WS03.md
---

# VP-WS03 — Portals & Dimension Transitions Parity Audit

Audit of Nether/End portal mechanics, 8:1 / 1:8 coordinate scaling, portal delay/cooldown gamerules, End spawn platform `(100,49,0)`, End return portal podium, and Bedrock `26.66` (`Protocol 2225`) `ChangeDimension (0x3D)` transitions against Vanilla Java `26.3` & Bedrock `26.66`. Read-only inspected `src/world/dimension.goose`, `src/world/interact/functional.goose`, `src/command/state/gamerule.goose`, `src/protocol/bedrock/nethernet/change_dimension.goose`, `tests/test_bedrock_dimension.goose`, and `tests/test_area03_worldgen.goose`. Per mission rules, no `goose build`, `goose run`, or `server.jar` invocations were executed.

## 1. Verified Parity & Audit Findings (`file:line`)

| Area | Status | Evidence (`file:line`) |
|---|---|---|
| **Nether 8:1 / 1:8 Scaling & Border Clamp** | **PASS** | `src/world/dimension.goose:46-48,60-66` (`coordinate_scale`: Overworld `1.0`, Nether `8.0`, End `1.0`); `src/protocol/bedrock/play_dimension.goose:32,96-101,150-169` clamps to `±29,999,968.0` (`29,999,984 - 16`) and searches `128` (Overworld) / `16` (Nether) radius (`L27-28,173-227`). |
| **End Spawn Platform `(100,49,0)`** | **PASS** | `src/world/dimension.goose:143-145` returns `(100.5, 49.0, 0.5)`; `src/protocol/bedrock/play_dimension.goose:264-278` builds exact 5×5 obsidian at `x=98..102, y=48, z=-2..2` with 3-block air clearance `y=49..51`. |
| **End Portal Frame 3×3 Ring Ignition** | **PASS** (read-only) | `src/world/interact/functional.goose:36-92,143-168` verifies all 12 inward-facing `end_portal_frame[eye=true]` blocks and fills the 3×3 interior with `minecraft:end_portal` + `block.end_portal.spawn` sound. |
| **Bedrock `ChangeDimension (0x3D)` Sequence** | **PASS** | `src/protocol/bedrock/nethernet/change_dimension.goose:55-120` & `play_dimension.goose:308-425,571-634`: validates dimension IDs (`0/1/2`), dismounts boats/minecarts, removes old-dim actors, sends `ChangeDimension (0x3D)` + `LevelEvent` weather + `NetworkChunkPublisherUpdate`, validates `ServerboundLoadingScreen (312)`, and completes on `PlayerAction(ChangeDimensionAck=14)` with `PlayStatus(PLAYER_SPAWN)` + `MovePlayer` (`eye_y = y + 1.62`) + `SetTime` + `UpdateAbilities`. |
| **Portal Delay Gamerule Unwired** | **FIXED** | `play_dimension.goose:551-565` previously hardcoded `NETHER_PORTAL_SURVIVAL_DELAY_TICKS = 80` instead of reading `command::g_gamerules.players_nether_portal_default_delay` (`src/command/state/gamerule.goose:60`, default `80`). |
| **Upper-Body Portal Intersection Missed** | **FIXED** | `play_dimension.goose:526-532` previously checked only feet block `(bx, by, bz)`, missing portal blocks intersecting the player's upper body `(bx, by + 1, bz)`. |
| **End Arrival Yaw/Pitch & Self-End Guard** | **FIXED** | `play_dimension.goose:480-507`: arriving in The End did not reset player orientation to Vanilla `yaw = 90.0, pitch = 0.0` (facing West toward main island); returning from End lacked a guard against `respawn_target_dim == DIM_END`. |
| **End Pillar Ring Radius Doc Comment** | **FIXED** | `src/world/terrain/dimensions_end.goose:193` stated `43-block radius circle`; Vanilla Java `26.3` and `worldgen::end_spikes_for_seed` use `42`-block radius. |

## 2. Fixes Applied in Owned Paths

1. **`src/protocol/bedrock/play_dimension.goose`**:
   - Imported `command.state.gamerule` (`L19`) and wired `tick_bedrock_portal_transition` (`L557-563`) to use `command::g_gamerules.players_nether_portal_default_delay` (clamped `>= 0`) for non-Creative players (default remains `80`, preserving `test_bedrock_dimension` and `test_bedrock_portal_loop`).
   - Extended portal block detection in `tick_bedrock_portal_transition` (`L526-530`) to check both feet `(bx, by, bz)` and upper-body `(bx, by + 1, bz)` blocks when loaded.
   - Updated `trigger_bedrock_end_portal` (`L483-506`) to guard against `to_dim == world::DIM_END` on End return (falling back to Overworld safe spawn) and to set Vanilla arrival orientation `yaw = 90.0`, `pitch = 0.0` when entering The End.
2. **`src/world/terrain/dimensions_end.goose`**:
   - Corrected the doc comment on `L193` from `43-block radius circle` to `42-block radius circle`.

## 3. Intentional Test-Preserving Deviations & Cross-File Handoffs

1. **Test-Preserving Deviations (Unowned Tests Pin Current Behavior)**:
   - **End Podium & Pillar Geometry (`src/world/terrain/dimensions_end.goose:248-311`)**: `tests/test_area03_worldgen.goose:397-422` explicitly asserts `BEDROCK` at `(0,65,0)` and `(0,68,0)`, wall torches at `(1,67,0)`/`(0,67,1)`, `OBSIDIAN` at `sp.height`, `BEDROCK` at `sp.height + 1`, and `iron_bars` at `sp.height + 4`. Switching to `worldgen::end_podium_block_at(..., active=false)` (inactive until Ender Dragon death, `PODIUM_RADIUS = 4`) and `worldgen::end_spike_block_at` (`OBSIDIAN < height`, `BEDROCK == height`, cage `height..height+3`) requires coordinated updates to `tests/test_area03_worldgen.goose` and `src/entity/boss/dragon.goose` (cross-ref `VP-WG07`, `VP-MB07`).
   - **Player Portal Cooldown (`play_dimension.goose:31,462,506`)**: `tests/test_bedrock_dimension.goose:290` and `tests/test_bedrock_portal_loop.goose:81,96,100` assert `portal_cooldown == 300` (`NETHER_PORTAL_COOLDOWN_TICKS`); Vanilla Java `26.3` uses `10` ticks for players (`300` for non-player entities) and `0` on End portal exit.
2. **Cross-File Handoffs (Outside Owned Paths)**:
   - **`src/command/state/gamerule.goose`**: Add `players_nether_portal_creative_delay` (Vanilla Java `26.3` default `0`) alongside `players_nether_portal_default_delay`, then wire it in `play_dimension.goose:558`.
   - **`src/protocol/java/` (Java Portal Tick Loop)**: Verify Java Edition players share the same authoritative `players_nether_portal_default_delay` and Nether/End portal transition rules (zero edition divergence).
   - **`tests/test_bedrock_dimension.goose:232` vs `src/world/dimension.goose:77-86`**: Verify `compute_portal_destination(DIM_NETHER, DIM_OVERWORLD, 100.0, 40.0, -50.0)` — `dimension.goose` clamps Overworld Y to `[-63..318]` (keeping `40.0`), while `test_bedrock_dimension.goose:232` asserts `oy == 64.0`; reconcile during orchestrator build/test pass.
   - **`src/world/dimension.goose:89-139`**: `check_portal_axis_{x,z}_dim` validates only fixed 2×3 Nether portal frames; Vanilla allows variable frames from `2×3` up to `21×21` interior.

## 4. Verification Performed & Remaining Needs

- **Executed (pass)**:
  - `python tools/cli/check_deps.py` — **PASS** (`439` `.goose` files, `2349` internal import edges, `0` violations, `0` import cycles).
  - Balanced delimiter check (`{}`, `()`, `[]`) on `src/protocol/bedrock/play_dimension.goose` (`634` lines) and `src/world/terrain/dimensions_end.goose` (`372` lines) — **PASS**.
- **Pending Prime Orchestrator Verification (prohibited in worker lane)**:
  - Run `goose build` and `tests/test_bedrock_dimension.goose`, `tests/test_bedrock_portal_loop.goose`, `tests/test_area03_worldgen.goose`, and `tests/test_area11_commands.goose`.
  - Add unit test verifying `command::g_gamerules.players_nether_portal_default_delay` override (e.g., `5` ticks) and End arrival `yaw == 90.0` / `pitch == 0.0`.
