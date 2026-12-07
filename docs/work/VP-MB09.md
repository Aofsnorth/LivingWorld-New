# VP-MB09: A* Pathfinding, Navigation Profiles, Goal Selector & Brain Parity Audit

- **Owner:** Agent MB09 (`sub_3`)
- **Target:** Minecraft Java Edition `26.3` (Protocol `777`, DataVersion `5023`) & Bedrock Edition `26.66`
- **Owned Files Audited & Updated:**
  - `src/entity/pathfind/types.goose`
  - `src/entity/pathfind/grid.goose`
  - `src/entity/pathfind/astar.goose`
  - `src/entity/mob/brain.goose`
  - `src/entity/mob/brain_goals.goose`

## Audit Summary & Fixes Made

### 1. Navigation Profiles & Hazard Malus (`src/entity/pathfind/types.goose`)
- **Verified parity:** Default land profile costs (`water_malus = 8.0`, `lava_malus = MALUS_BLOCKED`, `fire_malus = 16.0`, `danger_fire_malus = 8.0`, `cactus_malus = MALUS_BLOCKED`, `danger_other_malus = 8.0`, `door_closed_malus = 2.0`), step limits (`MAX_STEP_UP = 1`, `MAX_STEP_DOWN = 3`), and species overrides for `zombie`/`husk`/`zombie_villager`/`villager`/`piglin` (`CanOpenDoors`), `drowned` (`Swim` + doors), `enderman` (`AvoidWater`), `spider`/`cave_spider` (`Climb`), `slime`/`magma_cube` (`Hop`), `wither_skeleton`/`zombified_piglin` (fire/lava immune), `iron_golem` (`water_malus = 0.0`), and `blaze`/`ghast` (`Fly`, fire-immune) align with Vanilla Java 26.3 `PathType` and `Mob.setPathfindingMalus`.
- **Discrepancies fixed (`types.goose:239-267`):**
  1. `minecraft:phantom` previously shared `profile_for_nav(NavType.Fly)` with Nether fire-immune flyers (`blaze`/`ghast`), giving it `lava_malus = 8.0`, `fire_malus = 0.0`, `danger_fire_malus = 0.0`, and `cactus_malus = 0.0`. Separated `minecraft:phantom` into a non-fire-immune flying profile (`lava_malus = MALUS_BLOCKED`, `fire_malus = 16.0`, `danger_fire_malus = 8.0`, `cactus_malus = MALUS_BLOCKED`, `danger_other_malus = 8.0`, `water_malus = 8.0`).
  2. `minecraft:bee` was omitted from `nav_profile_for_species` and fell through to `default_land_profile()` (`can_fly = false`). Added explicit `minecraft:bee` flying profile matching Vanilla `Bee` (`can_fly = true`, `avoid_water = true`, `water_malus = MALUS_BLOCKED`, `danger_fire_malus = MALUS_BLOCKED`, `lava_malus = MALUS_BLOCKED`, `fire_malus = 16.0`, `cactus_malus = MALUS_BLOCKED`).

### 2. Walkability & Adjacent Hazard Avoidance (`src/entity/pathfind/grid.goose`)
- **Verified parity:** `classify_block` (`:113-132`), `is_passable_for_profile` (`:134-143`), `block_malus` (`:145-157`), fence/wall/closed-gate 1.5-block blocking (`:80-87, 207-210`), binary min-heap `heap_push`/`heap_pop`/`heap_sift_up` (`:261-334`), and LOS + collinear smoothing (`:337-514`) match Vanilla semantics and preserve zero-allocation scratch reuse.
- **Discrepancies fixed (`grid.goose:170-192, 232-238`):**
  1. `adjacent_danger_malus_dim` previously checked only the 4 cardinal neighbors at `y`, missing diagonal neighbors and floor-level (`y - 1`) lava/fire/cactus pits. Expanded to the 8 horizontal neighbors (`dx, dz in {-1, 0, 1}`, excluding `(0, 0)`) at `y` and `y - 1` (with `AIR` and `is_plain_terrain_block` fast-path skipping), matching Vanilla `WalkNodeEvaluator.checkNeighbourBlocks`.
  2. `cell_cost_and_walkable_dim` now rejects cells (`return 0.0, false`) when `adjacent_danger_malus_dim` returns `>= MALUS_BLOCKED` (required for `minecraft:bee` `DANGER_FIRE = -1.0f`).

### 3. 3D A* Step Transitions & Bounded Iteration (`src/entity/pathfind/astar.goose`)
- **Verified parity:** Search expansion is strictly bounded by `budget = if max_nodes > 0 { max_nodes } else { MAX_EXPAND }` (`:45`, `MAX_EXPAND = 1024`), falling back to `best_idx` on `budget_hit == true` (`:256-260`).
- **Discrepancies fixed (`astar.goose:110-154, 260-268`):**
  1. Step-up headroom check (`:110-118`) previously checked only `is_passable_for_profile`, allowing non-flying mobs to jump upward through non-solid lethal hazards (`LAVA`, `CACTUS`, `SWEET_BERRY_BUSH`, `WITHER_ROSE`). Added `block_malus(head_blk, prof) >= MALUS_BLOCKED` rejection.
  2. Step-down entry column (`cur.y`, `cur.y + 1`) and intermediate drop cells (`cur.y - dn`) (`:130-149`) previously checked only `is_passable_for_profile`, permitting drops through non-solid lethal hazards. Added `block_malus(...) < MALUS_BLOCKED` checks on entry and intermediate drop blocks.
  3. Added explicit `trace_steps < sc.nodes.len` loop bound (`:261-268`) on parent-chain waypoint reconstruction so backtracking is provably bounded.

### 4. Goal Priorities, Target Range & LOS Checks (`src/entity/mob/brain.goose`, `src/entity/mob/brain_goals.goose`)
- **Verified parity:**
  - `goal_spec` priorities and mutex flags (`brain_goals.goose:148-166`: `Float=0 [JUMP]`, `Panic=1 [MOVE|LOOK]`, `Swell=2 [MOVE|LOOK]`, `RangedAttack/MeleeAttack=3 [MOVE|LOOK]`, `LeapAtTarget=3 [JUMP]`, `Breed=4`, `Tempt/FollowOwner=5`, `SeekShade/FollowParent/EatGrass=6`, `RandomStroll=7`, `LookAtPlayer/RandomLookAround=8`) and `expire_brain_memories` (`:199-236`) are consistent with Vanilla and existing test contracts.
  - `SwellGoal` (`brain.goose:287-339`) uses Vanilla 3D thresholds (`d3_sq < 9.0` start, `d3_sq <= 49.0` keep, eye-to-eye LOS with sneaking `1.27` eye height, clean fuse decay on LOS/range loss).
  - `SIM_DIST_SQ` (`96^2`), EAR throttling, ridden-mob validation, and per-dimension spatial push resolution (`brain.goose:46-240, 444-538`) are sound.
- **Discrepancies fixed:**
  1. `brain.goose:347-359` (`RangedAttackGoal`): Changed `in_range` from 2D XZ `dist_sq` to 3D `dist3_sq = dx*dx + dy*dy + dz*dz` (matching Vanilla `distanceToSqr` in `RangedBowAttackGoal`/`RangedAttackGoal`/`BlazeAttackGoal`/`GhastShootFireballGoal`) and replaced hardcoded `m.y + 1.6` / `ty + 1.0` LOS endpoints with actual eye heights `m.y + mob_eye_height(m, def)` and `ty + (if tp.sneaking { 1.27 } else { PLAYER_EYE_HEIGHT })`.
  2. `brain_goals.goose:317-324` (`MeleeAttackGoal`): Updated vertical overlap to use sneaking player height `1.5` vs standing `1.8`, and replaced hardcoded `m.y + 1.0` / `ty + 1.0` LOS with `m_eye_y = m.y + max(1.0, mob_eye_height(m, def))` and `tp_eye_y = ty + (if tp.sneaking { 1.27 } else { PLAYER_EYE_HEIGHT })` (matching `targeting.goose:218-244` while preserving the Spider 1-block foot-wall test contract in `tests/test_entity.goose:1013-1023`).
  3. `brain_goals.goose:539-547` (`FollowOwnerGoal` safe teleport): Added `!pathfind::is_fence_or_wall_block(below)`, `!pathfind::is_fire_hazard_block(below/b0)`, and `!pathfind::is_damage_other_block(below/b0)` checks so tamed wolves never teleport onto fences, magma, fire, campfires, cactus, berry bushes, or wither roses (matching Vanilla `WalkNodeEvaluator.getPathTypeStatic == WALKABLE`).

## Verification Needs (Deferred to Prime Orchestrator)
- Per mission rules, `goose build`, `goose run`, and `server.jar` were **not** executed by Agent MB09.
- Recommended verification pass by Prime Orchestrator:
  1. Compile full workspace (`goose build`) to confirm all 5 edited `.goose` modules type-check cleanly.
  2. Run `tests/test_area08_mobs.goose`, `tests/test_entity.goose`, and `tests/test_vanilla_parity.goose` to confirm zero regressions in A* cost/drop/door/fence/hazard tests, GoalSelector mutex tests, Spider leap LOS, and ranged projectile queueing.
  3. Spot-check new parity behaviors: Bee/Phantom navigation profiles, diagonal/floor-level adjacent hazard malus, hazard-blocked step-up/step-down columns, 3D ranged attack distance + eye-to-eye LOS, and tamed Wolf teleport hazard rejection.
