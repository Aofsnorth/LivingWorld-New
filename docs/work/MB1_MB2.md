# MB1+MB2 Work Package Report — AI Goal/Brain & 3D A* Pathfinding

- **Squad / Subagent**: Squad 5 (Mobs & AI) — Subagent #1 (`S5-MB1-MB2`, `agent_30`)
- **Branch / Worktree**: `wp/s5-mb1-mb2` at `.cache/worktrees/s5_mb1_mb2` (base `main` @ `836d04f`)
- **Targets**: Java Edition `26.3` (protocol `777`, data version `5023`) & Bedrock Edition `26.66` (protocol `2225`)
- **Owned Paths Modified**:
  - `src/entity/mob/types.goose`
  - `src/entity/mob/brain.goose`
  - `src/entity/mob/targeting.goose`
  - `src/entity/mob/movement.goose`
  - `src/entity/pathfind/types.goose`
  - `src/entity/pathfind/grid.goose`
  - `src/entity/pathfind/astar.goose`
  - `tests/test_area08_mobs.goose`
  - `docs/work/MB1_MB2.md`

---

## 1. Summary of Gaps Found & Fixes Implemented

### MB1 — AI Goal/Brain Framework, Sensors & Memories
1. **Formal Goal Priority & Mutex Channel Arbitration (`types.goose`, `brain.goose`)**:
   - Added `GoalKind`, `GoalSpec`, `goal_spec(kind)`, `can_acquire_flags(active, required)`, and `try_acquire_goal(m, kind)` enforcing mutually exclusive control channels (`FLAG_MOVE`, `FLAG_LOOK`, `FLAG_JUMP`, `FLAG_TARGET`) and tracking active per-channel goal owners (`active_move_goal`, `active_look_goal`, `active_jump_goal`) inline on `MobEntity` with zero heap allocations.
   - Wired `FLAG_TARGET` when `run_target_selector` acquires a combat target so target channel state is observable and consistent across goals.
   - Verified concurrent non-overlapping channels (e.g., `FloatGoal` on `FLAG_JUMP` + `PanicGoal` on `FLAG_MOVE|FLAG_LOOK`) and priority preemption (`PanicGoal` prio 1 blocks `TemptGoal` prio 5 and `RandomStrollGoal` prio 7; `SwellGoal` prio 2 preempts `MeleeAttackGoal` prio 3).
2. **Brain Sensor & Memory Expiration (`types.goose`, `brain.goose`, `targeting.goose`)**:
   - Fixed stale `hurt_by_entity_id` memory on hostile and neutral mobs (previously only cleared inside passive `PanicGoal`). Added centralized `expire_brain_memories(m, def, pmgr)` executed every tick before target/goal selection, plus `has_memory_hurt_by`, `has_memory_anger`, and `has_memory_target`.
   - Added `TARGET_UNSEEN_TICKS = 60` (`last_seen_x/y/z`, `last_seen_expire_tick`) matching vanilla `TargetGoal.unseenMemoryTicks`: targets with clear LOS refresh last-seen memory; targets occluded behind opaque blocks expire cleanly after 60 unseen ticks; Creative/Spectator/dead/offline targets invalidate immediately.
   - Excluded Spectator players (`gamemode == 3`) from the proximity sensor (`nearest_player_id`).
3. **Allocation-Free Tick-Scoped A* Scratch Reuse (`brain.goose`, `movement.goose`)**:
   - Added `replan_path_with_scratch`, `navigate_to_with_scratch`, and `tick_single_mob_with_scratch` so `tick_all` reuses a single `pathfind::AStarScratch` across all mobs per tick.

### MB2 — 3D A* Pathfinding Node Costs & Malus (`pathfind/{types,grid,astar}.goose`)
1. **PathNodeType Classification & Vanilla Malus Table**:
   - Added `PathNodeType` (`Blocked`, `Open`, `Walkable`, `DoorOpen`, `DoorWoodClosed`, `DoorIronClosed`, `Fence`, `Water`, `Lava`, `DamageFire`, `DamageOther`, `Climbable`) and `classify_block(id)`.
   - Extended `NavProfile` with `fire_malus` (`16.0` default, `0.0` fire-immune), `door_closed_malus` (`2.0`), and `climb_malus` (`1.0` land / `0.5` spider). Updated `nav_profile_for_species` for Villagers & Piglins (`CanOpenDoors`), Zombified Piglin / Wither Skeleton / Magma Cube (`fire_malus = 0.0`, `lava_malus = 8.0`), and Iron Golem (`water_malus = 0.0`).
   - Added waterlogged block malus support (`blocks::is_waterlogged`) and fire/magma/campfire/sweet-berry-bush/wither-rose hazard malus checks across feet, head, and below cells.
2. **Open vs. Closed Doors & Fence Gates**:
   - Open wooden and iron doors (`open=true` in canonical state) and open fence gates are now passable for all mobs (`PathNodeType.DoorOpen`, malus `0.0`).
   - Closed wooden doors (`open=false`) are blocked for standard mobs and passable with `door_closed_malus` (`2.0`) for `CanOpenDoors` mobs; closed iron doors are blocked for all mobs.
3. **Fences & Walls 1.5-Block Barrier**:
   - Added `is_fence_or_wall_block` (`*_fence`, `*_wall`, closed `*_fence_gate`) preventing non-flying mobs from stepping onto or jumping over 1.5-block barriers.
4. **Climbable Blocks & Spider Wall Climbing**:
   - Enabled vertical in-place A* transitions (`dy = +1 / -1`) on `blocks::is_climbable` blocks (ladders, vines, scaffolding) for land mobs and adjacent to solid walls (`has_adjacent_solid_wall`) for `can_climb` mobs (Spiders/Cave Spiders).
5. **Malus-Safe LOS Path Smoothing**:
   - Fixed `has_walkable_los` to reject cells with non-zero malus (`cost > 1.01`), preventing LOS string-pulling from cutting back through water puddles, fire, magma, or closed doors that A* deliberately routed around.

---

## 2. TDD & Verification Evidence

### TDD Red → Green
- Added 3 deterministic parity test suites to `tests/test_area08_mobs.goose` first:
  1. `test_ai_goal_priority_and_mutex_flags`
  2. `test_brain_sensors_and_memory_expiration`
  3. `test_astar_3d_node_costs_doors_fences_climbs_and_malus`
- Verified failure against baseline code (`unknown function: mob::goal_spec`, `mob::has_memory_hurt_by`, missing pathfinding door/fence/climb/malus parity).
- Implemented MB1+MB2 fixes and verified all tests pass.

### Mandatory 5-Command Goose Gate (Worktree `.cache/worktrees/s5_mb1_mb2`)
1. `goose format --check src tests tools livingworld.goose` — **PASS** (exit 0)
2. `goose check livingworld.goose` — **PASS** (exit 0)
3. `goose check tests/run_tests.goose` — **PASS** (exit 0)
4. `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`, plus standalone `goose run tests/test_area08_mobs.goose` → `[PASS] test_area08_mobs`)
5. `goose build -o D:\LivingWorld-New\.cache\tmp\MB1_MB2\livingworld.exe livingworld.goose` — **PASS** (`4,318,208` bytes; worktree `livingworld.exe` verified and removed before commit)

---

## 3. Open Items & Blockers
- **Live Vanilla Server Oracle Diffs for Mob AI/Pathfinding**: Unit/parity tests verify deterministic goal arbitration, memory TTLs, and 3D A* node costs in Goose; live Java `26.3` / Bedrock `26.66` wire-level mob pathing & brain oracle scenarios (`tools/difftest/`) are outside MB1+MB2 owned paths and should be scheduled in the Squad 5 difftest/integration pass.
- **No interface change requests** required outside owned paths; all existing `mob::*` and `pathfind::*` signatures remain backwards-compatible.
