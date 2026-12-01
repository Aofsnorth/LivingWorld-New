# MB1+MB2 Work Package Report — AI Goal/Brain & 3D A* Pathfinding

- **Squad / Subagent**: Squad 5 (Mobs & AI) — Subagent `S5-W1` (`agent_14`)
- **Branch / Worktree**: `wp/s5-w1-ai-pathfind` at `.cache/worktrees/s5_w1` (base `main` @ `b72317f`)
- **Targets**: Java Edition `26.3` (protocol `777`, data version `5023`) & Bedrock Edition `26.66` (protocol `2225`)
- **Owned Paths Modified**:
  - `src/entity/mob/types.goose`
  - `src/entity/mob/brain.goose`
  - `src/entity/mob/targeting.goose`
  - `src/entity/mob/movement.goose`
  - `src/entity/mob/physics.goose`
  - `src/entity/pathfind/types.goose`
  - `src/entity/pathfind/grid.goose`
  - `src/entity/pathfind/astar.goose`
  - `tests/test_area08_mobs.goose`
  - `docs/work/MB1_MB2.md`

---

## 1. S5-W1 Oracle Audit & Parity Fixes (`b72317f` -> `wp/s5-w1-ai-pathfind`)

### MB1 — Goal/Brain Scheduling, Sensors & Mob Physics (`types/brain/targeting/movement/physics.goose`)
1. **Complete GoalSelector Channel Arbitration (`types.goose`, `brain.goose`)**:
   - Added missing `GoalKind` variants (`FollowOwner` prio 5, `SeekShade` prio 6, `FollowParent` prio 6, `EatGrass` prio 6) to `goal_spec` and routed Goals 5b/6a/6b/6c through `try_acquire_goal` + `navigate_to_with_scratch` so every movement/look goal participates in mutex arbitration and shares the tick-scoped A* scratch.
2. **Mob Air Drag, Lava Physics, Fire Burn & Step-Height (`types.goose`, `physics.goose`, `movement.goose`)**:
   - Fixed missing vanilla vertical air drag (`0.98`) in `apply_gravity`: `vy = (vy - 0.08) * 0.98`, converging to vanilla's exact `-3.92` blocks/tick terminal velocity instead of unbounded acceleration.
   - Added vanilla lava physics in `apply_gravity` & `step_horizontal`: lava halves `fall_distance` each tick (`*= 0.5`), applies `0.5` horizontal/vertical drag and `-0.02` lava gravity.
   - Added `lava_and_fire_damage_system`: non-`fire_immune` mobs in lava take `4.0` HP contact damage (gated by `invuln_ticks`) + `300` ticks (15s) of fire, and any burning non-`fire_immune` mob takes `1.0` HP fire damage every 20 ticks until extinguished by water or rain (unified with `sunburn_system`).
   - Added `mob_step_height(def)`: `1.0` block for Horse and Iron Golem (direct 1-block step-up without jumping), `0.6` for standard land mobs.
3. **Enderman Gaze Parity & Zero Hardcoded Item IDs (`targeting.goose`)**:
   - Updated `find_staring_player` to enforce vanilla carved pumpkin helmet immunity (`player::SLOT_HELMET` == `minecraft:carved_pumpkin`) and vanilla's distance-dependent gaze cone (`dot > 1.0 - 0.025 / dist`).
   - Removed hardcoded magic item IDs (`1378`, `1065`) in `player_holds_food` in favor of canonical `item::id_by_name(food_name)`.

### MB2 — 3D A* Pathfinding Parity & Zero-Allocation Hot Paths (`pathfind/{types,grid,astar}.goose`)
1. **Zero-Allocation 20 Hz Hot Paths (`pathfind/{types,grid,astar}.goose`, `mob/{brain,movement}.goose`)**:
   - Moved A* open/closed `index: dictionary<PosKey, i32>` and LOS smoothing buffers (`los`, `smoothed`) directly into `root struct AStarScratch`, reused via `.clear()` across all calls.
   - Added `find_path_into_scratch` + `smooth_path_los_into` + `smooth_path_collinear_into` so `mob::replan_path_with_scratch` copies directly from `sc.smoothed` into inline `MobEntity.path` (`Waypoint[..48]`) with zero dynamic allocations.
   - Eliminated per-block `blocks::props(id)` and `var st: u8[>..] = []` allocations in `pathfind/grid.goose` via reusable module scratch (`g_pf_name_buf`, `g_pf_state_buf`) plus a common-terrain fast path (`is_plain_terrain_block`).
   - Promoted `g_tick_astar_sc` in `brain.goose` so `tick_all` reuses a single persistent `AStarScratch` across ticks.
2. **Vanilla 26.3 PathNodeType & Malus Parity (`pathfind/{types,grid}.goose`)**:
   - Fixed `is_damage_other_block` to cover all 16 cactus age states (`blocks::CACTUS .. blocks::CACTUS + 15`) in addition to `sweet_berry_bush` and `wither_rose`.
   - Fixed `is_fire_hazard_block` to check `lit=true` on `campfire` / `soul_campfire` so unlit campfires are safe (`cost == 1.0`).
   - Added vanilla adjacent danger malus (`danger_fire_malus = 8.0`, `danger_other_malus = 8.0`; `0.0` for fire-immune profiles) across cardinal neighbors in `cell_cost_and_walkable`.
   - Enforced `MALUS_BLOCKED` even on goal cells so non-fire-immune mobs never path into lethal lava.
   - Aligned `MAX_STEP_DOWN = 3` with vanilla `Mob.getMaxFallDistance()` (land mobs avoid >3-block cliffs that deal fall damage).

---

## 2. Verification Evidence

### Deterministic Unit & Parity Tests (`tests/test_area08_mobs.goose`)
- Added 2 comprehensive parity suites on top of the existing MB1+MB2 suites:
  1. `test_mb1_air_drag_lava_physics_step_height_and_pumpkin_gaze` (air drag `-3.92` terminal velocity, lava fall-distance halving / `4.0` HP contact / `300t` fire / post-lava burn / fire-immune exemption, `1.0` vs `0.6` step-height, carved pumpkin gaze immunity, `SeekShade` GoalSelector acquisition).
  2. `test_mb2_danger_malus_unlit_campfire_step_down_and_zero_alloc_scratch` (aged cactus `DamageOther`, adjacent `DANGER_OTHER`/`DANGER_FIRE` malus `8.0`, lit vs unlit campfire, blocked lava goal cell, `MAX_STEP_DOWN == 3` cliff rejection, 50-iteration bounded `AStarScratch` reuse).

### Mandatory 5-Command Goose Gate (Worktree `.cache/worktrees/s5_w1`, `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\S5_W1\goose_home`)
1. `goose format --check src tests tools livingworld.goose` — **PASS** (exit 0)
2. `goose check livingworld.goose` — **PASS** (exit 0, 0 warnings)
3. `goose check tests/run_tests.goose` — **PASS** (exit 0, 0 warnings)
4. `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`, plus standalone `goose run tests/test_area08_mobs.goose` → `[PASS] test_area08_mobs`)
5. `goose build -o D:\LivingWorld-New\.cache\tmp\S5_W1\livingworld.exe livingworld.goose` — **PASS** (exit 0, no binary committed to worktree)

---

## 3. Interface Change Requests (ICRs) & Open Items
- **ICR-1 (`tools/difftest/`)**: Add live Java `26.3` / Bedrock `26.66` wire-level mob AI, lava/water physics, and 3D pathfinding oracle scenarios to `tools/difftest/` to close wire-level oracle equality for MB1+MB2 (outside S5-W1 owned paths).
- **ICR-2 (`src/gameplay/blocks.goose`)**: `blocks::props(id)` currently allocates a temporary `u8[>..]` for `full_name` on each call; `pathfind/grid.goose` now bypasses it via `blocks::append_name` + reusable scratch, and non-owned callers in `src/gameplay/blocks.goose` could benefit from a shared zero-alloc helper in a future pass.
- All existing `mob::*` and `pathfind::*` public signatures remain 100% backwards-compatible.
