# Squad 3 (BP1–BP14) Non-Owned ICR Audit & Master Ledger

- **Audit Base**: `main @ ae2416e` (`D:\LivingWorld-New`)
- **Worktree / Branch**: `D:\LivingWorld-New\.cache\worktrees\s3_w10` (`wp/s3-w10-audit`)
- **Audited By**: Squad 3 Subagent W10 (`S3-W10-Audit`, read-only audit)
- **Baseline DAG Check** (`python tools/cli/check_deps.py`, note: script moved from `tools/check_deps.py` to `tools/cli/check_deps.py`):
  - **256** `.goose` files scanned, **1368** internal import edges
  - **PASS**: `0` layer/edition/`lw.build` violations, `0` import cycles

---

## Status Summary (Already Wired vs. Open on `main @ ae2416e`)

| Item | Target File | Status on `main` | Notes |
|---|---|:-:|---|
| `w.random_tick_speed` tick-loop pass-through | `src/server/server_loop.goose:307,330` | **RESOLVED** | Already passes `w.random_tick_speed` (not `DEFAULT_RANDOM_TICK_SPEED`) |
| `random_tick_speed` snake_case gamerule alias | `src/command/gamerule.goose:123` | **RESOLVED** | `gamerule_java_26_3_name_at(11)` already returns `"random_tick_speed"` |
| Remaining non-owned wiring ICRs | 16 files across Squads 1, 2/7, 4, 5, 6, 8, 10 | **OPEN (22 ICRs)** | Detailed below with exact line numbers & snippets |

---

## 1. Squad 10: Perf, Soak & Release (`src/server/*`)

### `src/server/server_loop.goose` *(note: `src/server/server.goose:298` delegates all per-tick work to `tick_once`)*

#### ICR-S10-01 — Drain Anvil Impact Damage (`BP1`)
- **Location**: `src/server/server_loop.goose:349-357` (immediately after `falling::tick_world(g_falling, w, drop_store);` at L351)
- **Current State**: `falling::tick_world` populates `g_falling.last_impacts`, and `falling::drain_anvil_impacts(s: Store&, out: AnvilImpact[>..]&)` exists (`src/entity/falling.goose:202`), but `server_loop.goose` never drains it.
- **Proposed Wiring**:
  ```goose
  // Top-level scratch buffer near L42:
  var g_anvil_impacts: falling::AnvilImpact[>..<] = [];

  // After L351 falling::tick_world(g_falling, w, drop_store):
  if g_falling.last_impacts.len > 0 {
      g_anvil_impacts.clear();
      falling::drain_anvil_impacts(g_falling, g_anvil_impacts);
      for &imp in g_anvil_impacts {
          // Apply imp.damage (25% helmet reduction, cause "falling_anvil")
          // to online players & mobs whose AABB intersects (imp.x, imp.y, imp.z).
      }
  }
  ```

#### ICR-S10-02 — Drain `w.due_fire` & Drive `fire::tick_fire_block` (`BP3 ICR-3`)
- **Location**: `src/server/server_loop.goose:1-32` (imports) and `L275-285` (scheduled tick dispatch after `w.due_fluids` at L282-284)
- **Current State**: `world.fire` is not imported; `w.due_fire` does not exist yet (depends on `ICR-W-02` & `ICR-S6-02`).
- **Proposed Wiring** (exact signature from `src/world/fire.goose:605-615`):
  ```goose
  import world.fire;
  // Scratch buffers:
  var g_fire_rng: fire::JavaRng = fire::JavaRng { seed: 1337 };
  var g_fire_players: fire::PlayerPos[>..<] = [];
  var g_fire_tnt: fire::IgnitedTnt[>..<] = [];

  // After L284 (w.due_fluids):
  if w.due_fire.len > 0 {
      g_fire_players.clear();
      for &p in players.players {
          if p.online {
              g_fire_players.push(fire::PlayerPos {
                  dim: p.dimension, x: p.x as i32, y: p.y as i32, z: p.z as i32,
              });
          }
      }
      let frules = fire::FireRules {
          do_fire_tick: command::g_gamerules.do_fire_tick,
          fire_spread_radius_around_player: command::g_gamerules.fire_spread_radius_around_player,
      };
      var due_fire: world::ScheduledTick[>..<] = [];
      world::drain_due_fire(w, due_fire);
      for &st in due_fire {
          g_fire_tnt.clear();
          let fres = fire::tick_fire_block(w, st.dim, st.x, st.y, st.z, g_fire_rng, frules, g_fire_players, g_fire_tnt);
          if !fres.extinguished && fres.next_delay_ticks > 0 {
              world::schedule_tick(w, st.dim, st.x, st.y, st.z, fres.next_delay_ticks, world::TICK_KIND_FIRE, 0);
          }
          for &itnt in g_fire_tnt {
              let _ = combat_sim::spawn_primed_tnt_default(combat_sim::g_primed_tnt, w, itnt.x, itnt.y, itnt.z);
          }
      }
  }
  ```

#### ICR-S10-03 — Daylight Detector 20-Tick Cadence Hook (`BP9/BP10 ICR-4`)
- **Location**: `src/server/server_loop.goose:297-302` (inside `!sim_paused`, gated by `(w.age % 20) == 0`) or `L587-592`
- **Current State**: No 20-tick periodic update for loaded daylight detectors.
- **Proposed Wiring** (`src/world/redstone/components.goose:517`):
  ```goose
  if (w.age % 20) == 0 {
      // Iterate tracked/loaded daylight detectors:
      // if redstone::update_daylight_detector(w, dim, dx, dy, dz) {
      //     redstone::propagate_from(w, dx, dy, dz);
      // }
  }
  ```

#### ICR-S10-04 — Hopper & Dispenser/Dropper Tick Dispatch (`BP11 ICR-BP11-02/04`)
- **Location**: `src/server/server_loop.goose:279-281` (scheduled redstone) and `L299-301` (container ticks alongside `containers.furnaces`)
- **Current State**: Only `container::tick_furnaces(containers)` is called at L300; blocked on `ICR-S4-01` (`HopperData`/`DispenserData` in `container::Store`).
- **Proposed Wiring** (`src/world/redstone/interact.goose:573,665`):
  ```goose
  // Alongside L299 containers.furnaces:
  for &h in containers.hoppers {
      if h.active {
          let _ = redstone::tick_hopper_with_redstone(w, containers, h.x, h.y, h.z, h);
      }
  }
  // On due dispenser/dropper scheduled ticks, invoke:
  // redstone::execute_dispenser_or_dropper_tick(w, containers, x, y, z, inv, rng_state)
  ```

---

## 2. World Manager Core — Squad 2 / Squad 7 (`src/world/world*`)

### `src/world/world/types.goose`

#### ICR-W-01 — Bubble Column Fluid Detection & Delay (`BP2 ICR-BP2-1`)
- **Location**: `src/world/world/types.goose:189-191` (`is_water_state`) and `L197-205` (`fluid_tick_delay`)
- **Current State**: Only checks `WATER..WATER+15` and `blocks::is_waterlogged(id)`.
- **Proposed Wiring**:
  ```goose
  fn is_water_state(id: u16) -> bool {
      return (id >= blocks::WATER && id <= blocks::WATER + 15)
          || blocks::is_waterlogged(id)
          || blocks::is_bubble_column(id);
  }

  fn fluid_tick_delay(dim: i32, state: u16) -> i64 {
      if is_water_state(state) { return 5; }
      if is_lava_state(state) { return if dim == DIM_NETHER { 10 } else { 30 }; }
      return 0;
  }
  ```

#### ICR-W-02 — `TICK_KIND_FIRE` & `World.due_fire` Queue (`BP3 ICR-1`)
- **Location**: `src/world/world/types.goose:16-18` and `L68-71` (plus `drain_due_fire` in `src/world/world/scheduler.goose:88`)
- **Proposed Wiring**:
  ```goose
  // After L18:
  const TICK_KIND_FIRE: u8 = 4;
  // On World struct after L71:
  due_fire: ScheduledTick[>..<] = [],
  ```

#### ICR-W-03 — Optional `ScheduledTick` FIFO Sub-Order / `PriorityTickQueue` (`BP7 ICR-3`)
- **Location**: `src/world/world/types.goose:20-28` (`ScheduledTick`) and `L68` (`World.scheduled`)
- **Current State**: `ScheduledTick` has `(dim, x, y, z, due_tick, kind, priority)` without `block_kind` or `sub_tick_order`.
- **Proposed Wiring**: Optionally add `block_kind: u16 = 0, sub_tick_order: i64 = 0` to `ScheduledTick` and `next_sub_order: i64 = 0` to `World` (or embed `PriorityTickQueue` from `src/world/world/scheduler.goose:222`).

### `src/world/world.goose`

#### ICR-W-04 — Re-Export `world.world.support` (`BP7 ICR-1`)
- **Location**: `src/world/world.goose:5-10`
- **Current State**: Imports `types`, `scheduler`, `lighting`, `chunks`, `blocks`, `tick`; omits `support`.
- **Proposed Wiring**: Add `import world.world.support;` after L10.

### `src/world/world/tick.goose`

#### ICR-W-05 — Route `TICK_KIND_FIRE` in `tick_budgeted` (`BP3 ICR-1`)
- **Location**: `src/world/world/tick.goose:116-133`
- **Proposed Wiring**:
  ```goose
  } else if st.kind == TICK_KIND_FLUID {
      w.due_fluids.push(st);
  } else if st.kind == TICK_KIND_FIRE {
      w.due_fire.push(st);
  }
  ```

### `src/world/world/blocks.goose`

#### ICR-W-06 — Vanilla Neighbor Order, Observer Trigger, Support Cascade & Fire Scheduling (`BP3 ICR-1`, `BP7 ICR-2`)
- **Location**: `src/world/world/blocks.goose:99-112` (`set_block_dim_raw`) and `L208-246` (`set_block_dim`)
- **Current State**: Fluid neighbor loop at L99 uses `[1, -1, 0, 0, 0, 0]` (`+X,-X,+Y,-Y,+Z,-Z`); `set_block_dim` does not schedule `TICK_KIND_FIRE`, trigger observers, or cascade unsupported blocks.
- **DAG Cycle Note**: `src/world/fire.goose` imports `world.world`, so `src/world/world/blocks.goose` MUST NOT `import world.fire;` (would create a cycle). Check `state >= blocks::FIRE && state < blocks::FIRE + 512` (or `blocks::is_normal_fire`) directly and schedule delay `30 + w.rng_state.rand_int(10)`.
- **Proposed Wiring**:
  ```goose
  // In set_block_dim_raw (L99-112): replace fdx/fdy/fdz with:
  let order = neighbor_update_order(); // WEST, EAST, DOWN, UP, NORTH, SOUTH
  for d in 6 {
      let nx = x + order[d].dx; let ny = y + order[d].dy; let nz = z + order[d].dz;
      ...
  }
  // In set_block_dim (after L209):
  // 1. If normal fire placed: schedule_tick(w, dim, x, y, z, 30 + w.rng_state.rand_int(10), TICK_KIND_FIRE, 0);
  // 2. let _ = trigger_adjacent_observers_dim(w, dim, x, y, z);
  // 3. Wire break_unsupported_neighbors_dim(w, dim, x, y, z, 512) on break/neighbor updates.
  ```

---

## 3. Squad 6: Player & Commands (`src/command/*`, `src/entity/player/*`)

### `src/command/gamerule.goose` & `src/command/cmd_world.goose`

#### ICR-S6-01 — Sync `random_tick_speed` to `world::World` (`BP6 Blocker 1`)
- **Location**: `src/command/gamerule.goose:307-315` (`sync_gamerule_to_world`)
- **Current State**: `random_tick_speed` alias already exists at L123, and `server_loop.goose:330` already reads `w.random_tick_speed`, **but** `sync_gamerule_to_world` only syncs `idx == 0, 1, 7` — so `/gamerule random_tick_speed 0` or `64` never updates `w.random_tick_speed`!
- **Proposed Wiring**:
  ```goose
  } else if idx == 7 {
      w.natural_health_regeneration = gr.natural_regeneration;
  } else if idx == 11 {
      w.random_tick_speed = gr.random_tick_speed;
  }
  ```

#### ICR-S6-02 — Integer `fire_spread_radius_around_player` Gamerule (`BP3 ICR-3`)
- **Location**:
  - `src/command/gamerule.goose:9,17,117,158-160,233-245,285-297`
  - `src/command/cmd_world.goose:181-190`
- **Current State**: `gamerule.goose:117` maps Java 26.3 `"fire_spread_radius_around_player"` onto boolean index `5` (`do_fire_tick`), causing integer values (`0`, `128`, `-1`) to fail boolean parsing. Additionally, both `gamerule_set_int` (`L286`: `if val < 0 { return false; }`) and `cmd_world.goose:183` (`if !ok_n || n < 0 || n > 1000000`) reject the `-1` global-spread sentinel.
- **Proposed Wiring**:
  - Add `fire_spread_radius_around_player: i32 = 128` to `GameRules` (`GAMERULE_COUNT = 43`, index `42`).
  - Route `"fire_spread_radius_around_player"` to `idx == 42` in `gamerule_is_int`, `gamerule_get_int`, and `gamerule_set_int` (allowing `val >= -1` when `idx == 42`; keeping `idx == 5` as legacy `doFireTick` bool).
  - In `src/command/cmd_world.goose:183`: allow `n >= -1` when `ridx == 42`.

### `src/entity/player/vitals_damage.goose` *(and `src/entity/mob/*` for Squad 5)*

#### ICR-S6-03 — Farmland Trampling on Fall Landing (`BP4-02`)
- **Location**: `src/entity/player/vitals_damage.goose:275-292` (landing branch before `p.fall_distance = 0.0` at L291)
- **Current State**: Computes fall damage at L283-290 and resets `p.fall_distance = 0.0` at L291 without calling `randomticks::trample_farmland`.
- **Proposed Wiring** (`src/world/randomticks/growth.goose:142-150`):
  ```goose
  // On landing (!prev_on_ground && p.fall_distance > 0.5) inside update_movement_in_world:
  // let _ = randomticks::trample_farmland(w, w.rng_state, floor(nx) as i32, floor(ny - 0.1) as i32, floor(nz) as i32, p.fall_distance as f32, true);
  // (Squad 5 mirrors in src/entity/mob/* fall landing using command::g_gamerules.mob_griefing.)
  ```

---

## 4. Squad 8: Java & Bedrock Wire + Crossplay (`src/protocol/*`)

### `src/protocol/java/play_world_place.goose` & `src/protocol/bedrock/play_blocks.goose`

#### ICR-S8-01 — Waterlogging Bucket & Placement Hooks (`BP2 ICR-BP2-2`)
- **Locations**:
  - Java bucket: `src/protocol/java/play_world_place.goose:455-507` (water/lava bucket empty) & `L509-556` (empty bucket scoop)
  - Java placement: `src/protocol/java/play_world_place.goose:624-633` (`place_java_block`)
  - Bedrock bucket: `src/protocol/bedrock/play_blocks.goose:623-678` (water/lava bucket empty) & `L680-727` (empty bucket scoop)
  - Bedrock placement: `src/protocol/bedrock/play_blocks.goose:1138-1149` (`handle_bedrock_click_block`)
- **Current State**: Buckets only place into replaceable/air blocks and scoop pure `blocks::WATER`/`blocks::LAVA`; block placement does not auto-waterlog in water source / bubble column.
- **Proposed Wiring** (`src/world/fluid.goose:153,163,174`):
  ```goose
  // Water bucket on clicked block (bx, by, bz) before face-offsetting:
  if is_water_b && fluid::try_waterlog_block(w, dim, bx, by, bz) { /* broadcast, sound, consume bucket */ }
  // Empty bucket on clicked block (bx, by, bz) before raycast fallback:
  if is_empty_b && fluid::try_drain_waterlogged(w, dim, bx, by, bz) { /* broadcast, sound, fill water_bucket */ }
  // Block placement after resolve_placement_state:
  let final_id = fluid::waterlog_on_place(resolved_id, existing);
  ```

#### ICR-S8-02 — Door Hinge Scoring on Placement (`BP12-14 ICR-1`)
- **Locations**:
  - Java: `src/protocol/java/play_world_place.goose:624-662` (`if is_door`)
  - Bedrock: `src/protocol/bedrock/play_blocks.goose:1138-1169` (`if is_door`)
- **Current State**: Uses `blocks::resolve_placement_state(...)` without neighbor solid-block / double-door hinge scoring.
- **Proposed Wiring** (`src/world/interact/functional.goose:446-454`):
  ```goose
  let hinge = interact::compute_door_hinge(w, px, py, pz, facing, click_x, click_z);
  // Apply hinge="left"|"right" onto lower door state before resolve_door_upper_half/resolve_door_upper_state.
  ```

### `src/protocol/java/play_world.goose` & `src/protocol/bedrock/play_blocks.goose`

#### ICR-S8-03 — Live Bed Explosion/Sleep & Fence Gate Open-Away (`BP12-14 ICR-1`)
- **Locations**:
  - Java bed: `src/protocol/java/play_world.goose:460-470`; Java fence gate: `L620-646`
  - Bedrock bed: `src/protocol/bedrock/play_blocks.goose:898-906`; Bedrock fence gate: `L1042-1065`
- **Current State**:
  - Bed blocks hardcode `(tod >= 12541 && tod <= 23458) || Thunder` (missing Rain `12010..23991`, occupied check, and Nether/End power-5.0 explosion).
  - Fence gates go through `redstone::interact_block(w, bx, by, bz)` without player facing, so they cannot open away from the player.
- **Proposed Wiring** (`src/world/interact/functional.goose:585,660`):
  ```goose
  // Bed interaction:
  let bres = interact::interact_bed(w, p.dimension, bx, by, bz);
  if bres.trigger_explosion { /* explode with bres.explosion_power (5.0), clear both halves */ }
  else if bres.start_sleep { /* player::start_sleep(...) */ }
  // Fence gate interaction (before redstone::interact_block):
  let fgres = interact::interact_fence_gate(w, bx, by, bz, yaw_to_cardinal(p.yaw));
  ```

### `src/protocol/java/play_world_break.goose` & `src/protocol/bedrock/play_break.goose`

#### ICR-S8-04 — Exact Break Time Validation & Harvest Gating (`BP12-14 ICR-2`)
- **Locations**:
  - Java: `src/protocol/java/play_world_break.goose:48-51` (dig validation) & `L172` (`blocks::can_harvest`)
  - Bedrock: `src/protocol/bedrock/play_break.goose:95-116` (`bedrock_break_ticks`) & `L287` (`blocks::can_harvest`)
- **Current State**: Java does not validate survival break duration on `status == 3`; Bedrock `bedrock_break_ticks` omits Haste, Mining Fatigue, Efficiency, and Aqua Affinity; both call `blocks::can_harvest(cur_blk, tk, tier)` instead of `crack::can_harvest_with_item`.
- **Proposed Wiring** (`src/world/crack.goose:28-36,108,174,188`):
  ```goose
  let ctx = crack::MineContext {
      held_item: held.item_id, efficiency: eff_lvl, haste: haste_lvl,
      mining_fatigue: fatigue_lvl, underwater: in_water,
      aqua_affinity: has_aqua, on_ground: p.on_ground,
  };
  let bt = crack::break_ticks_exact(cur_blk, ctx);   // or crack::break_seconds_exact(cur_blk, ctx)
  let can_drop = crack::can_harvest_with_item(cur_blk, held.item_id);
  ```

### `src/protocol/crossplay/blocks.goose`

#### ICR-S8-05 — Optional Long-Fall Java Falling-Block Sync (`BP1 ICR-3`, Low Priority)
- **Location**: `src/protocol/crossplay/blocks.goose:96-135` (`sync_falling_blocks`)
- **Current State**: Sends Bedrock `MoveActorDelta` each tick (L119-130) but no periodic Java `SetEntityMotion`/`TeleportEntity` after initial `AddEntity` (L106). Optional improvement for >20-block falls.

---

## 5. Squad 4: Containers & Items (`src/gameplay/*`, `src/entity/combat_sim/*`)

### `src/gameplay/container/types.goose`

#### ICR-S4-01 — Persistent `HopperData` & `DispenserData` on `container::Store` (`BP11 ICR-BP11-04`)
- **Location**: `src/gameplay/container/types.goose:71-75` (`root struct Store`)
- **Current State**: `Store` only contains `chests: ChestData[>..]` and `furnaces: FurnaceData[>..]`. `HopperData` already exists in `src/gameplay/container/hopper.goose:11-19`, while `DispenserInventory` is transient in `src/world/redstone/interact.goose`.
- **Proposed Wiring**:
  - Define `DispenserData { x, y, z: i32, active: bool, slots: item::ItemStack[9] }` (or move `HopperData` into `types.goose`).
  - Add `hoppers: HopperData[>..] = []` and `dispensers: DispenserData[>..] = []` to `Store`, plus `find_*`/`ensure_*`/`remove_*` and codec serialization in `src/gameplay/container/codec.goose`.

### `src/entity/combat_sim/projectiles.goose`

#### ICR-S4-02 — Projectile Impact on `minecraft:target` (`BP9/BP10 ICR-4`)
- **Location**: `src/entity/combat_sim/projectiles.goose:114-138` (inside `if blocks::is_solid(blk)`)
- **Current State**: Records `HitTargetKind.Block` and handles fireball/splash potion, but never triggers `minecraft:target`.
- **Proposed Wiring** (`src/world/redstone/components.goose:540,559`; DAG-safe since `entity -> world` is permitted):
  ```goose
  if redstone::is_target_block(blk) {
      let is_arrow = pr.kind == PROJ_ARROW || pr.kind == PROJ_SPECTRAL_ARROW || pr.kind == PROJ_TRIDENT;
      let pwr = redstone::target_hit_power(hit_u, hit_v);
      let _ = redstone::trigger_target_block(w, world::DIM_OVERWORLD, bx, by, bz, pwr, is_arrow);
      let _ = redstone::propagate_from(w, bx, by, bz);
  }
  ```

### `src/gameplay/blocks.goose`

#### ICR-S4-03 — Optional Named Constants for Basalt Generator (`BP2 ICR-BP2-4`, Low Priority)
- **Location**: `src/gameplay/blocks.goose:42` (block constants table)
- **Current State**: `SOUL_SOIL`, `BLUE_ICE`, and `BASALT` are absent, requiring runtime `blocks::id_by_name` lookups in `fluid.goose` and `world/blocks.goose:131-141`.

### `src/gameplay/container/*`

#### ICR-S4-04 — Workstation Container Slot/Recipe Handlers (`BP12-14 ICR-4`, Informational)
- `functional.goose` maps menu IDs for `cartography_table` (`java=23, bedrock=25`), `loom` (`18/24`), and `stonecutter` (`24/29`); dedicated slot/recipe logic belongs in `src/gameplay/container/*`.

---

## 6. Squad 1: Foundation & Oracle (`tests/run_tests.goose`, `tools/difftest/difftest.py`)

### `tests/run_tests.goose`

#### ICR-S1-01 — Register Standalone BP Parity Test Suites (`BP2 ICR-BP2-3`, `BP4-03`, `BP7 ICR-4`, `BP12-14 ICR-3`)
- **Location**: `tests/run_tests.goose:1-27`
- **Registered Today (9)**: `test_core`, `test_gameplay`, `test_registries`, `test_world`, `test_entity`, `test_crossplay`, `test_server`, `test_area01_java_protocol`, `test_vanilla_parity`.
- **Standalone / Unregistered Squad 3 Parity Suites (9)**:
  1. `tests/test_fluid_parity.goose` (`BP2`)
  2. `tests/test_bp3_fire.goose` (`BP3`)
  3. `tests/test_bp4_bp5_crops.goose` (`BP4/BP5`)
  4. `tests/test_bp6_randomticks.goose` (`BP6`)
  5. `tests/test_bp7_support.goose` (`BP7`)
  6. `tests/test_bp9_bp10_redstone.goose` (`BP9/BP10`)
  7. `tests/test_bp11_devices.goose` (`BP11`)
  8. `tests/test_bp12_14_interact.goose` (`BP12-14`)
  9. `tests/test_door_parity.goose` (`BP12-14`)
  *(Note: `tests/test_area04_block_physics.goose` and `tests/test_area05_redstone.goose` are also standalone area runners outside `run_tests.goose`.)*

### `tools/difftest/difftest.py`

#### ICR-S1-02 — Fix Scenario-1 `op DiffBot` Warm-Up Gap Under `--oracle-step` (`BP1 ICR-2`)
- **Location**: `tools/difftest/difftest.py:504-514` (`run_scenario_on_port`) and `L836-837` (initial `oracle.tick_freeze()`)
- **Root Cause**: `oracle.tick_freeze()` executes at L837 before any bot joins. On Scenario 1, `oracle.send_command(f"op {bot.username}")` (L506) runs while Vanilla is frozen; a single `oracle.tick_step(max(2, oracle_step_ticks))` (L512) does not always propagate op permission / command-tree sync before Scenario 1's first `/setblock` commands fire, causing Vanilla to silently drop Scenario 1 `/setblock` calls until Scenario 2 reconnects.
- **Proposed Fix**: Pre-populate `ops.json` (or run `op <username>` + warm-up `tick_step` before `tick_freeze()`, or send `op` + `tick_step(2)` + wait for `Server opped` / reconnect before Scenario 1 steps execute).

### `tests/test_world.goose`

#### ICR-S1-03 — Update Stale Pre-Parity Assertions for Vanilla 26.3 Crop & 4-Tick Lamp Timing (`BP4/BP11`)
- **Location**: `tests/test_world.goose:223` and `tests/test_world.goose:268`
- **Root Cause**:
  1. `L220-223`: Places `minecraft:wheat[age=0]` over isolated dry `FARMLAND` (`moisture=0`) and ticks 20 times with `rng { 3 }`. Under exact vanilla Java 26.3 `CropBlock.getGrowthSpeed` (`f = 2.0`, `bound = floor(25/2) + 1 = 13`), `rng { 3 }` does not roll `0 mod 13` within 20 draws (whereas the old non-vanilla `tick.goose` used `1/6`). Update to hydrated farmland (`blocks::FARMLAND + 7`, `bound = 7`) or increase loop to `60` ticks.
  2. `L266-268`: Asserts `world::get_block(w, 9, -60, 10) == blocks::REDSTONE_LAMP` immediately on the tick a stone button releases. Under exact vanilla Java 26.3 `RedstoneLampBlock`, lamps turn OFF after a 4-tick scheduled delay (`LAMP_TURNOFF_DELAY = 4`). Advance 4 ticks (`world::tick(w); let _ = redstone::tick_scheduled(w);`) before asserting `REDSTONE_LAMP`.

---

## Appendix: Squad-3-Internal Cross-WP ICRs (CLOSED on `wp/s3-bp-wiring`)

All 5 Squad-3-internal cross-WP ICRs from `main @ ae2416e` have been wired and verified on `wp/s3-bp-wiring`:
1. [x] `src/world/randomticks/tick.goose`: Wired `tick_growth_block` (`BP4-01`) and replaced legacy fire branch with `fire::tick_fire_block` (`BP3 ICR-2`).
2. [x] `src/world/redstone/propagate.goose`: Wired `wire_can_propagate_down`, comparator `can_survive` (`BP9/10 ICR-1`), and `update_redstone_lamp`/`update_dispenser_or_dropper`/`update_copper_bulb`/`update_note_block_redstone`/`update_hopper_blockstate_lock` (`BP11 ICR-BP11-01`) via acyclic `src/world/redstone/devices.goose`.
3. [x] `src/world/redstone/ticks.goose`: Wired `reset_target_block`, `diode_tick_priority`, `torch_burnout_remaining_dim` (`BP9/10 ICR-2`), and `tick_redstone_lamp`/dispenser-dropper due ticks (`BP11 ICR-BP11-02`).
4. [x] `src/world/redstone/components.goose` & `power.goose`: Wired `copper_bulb_comparator_signal` and added `dispenser`/`dropper`/`hopper`/`copper_bulb` to `is_redstone_block` (`BP11 ICR-BP11-03`).
5. [x] `src/world/redstone/interact.goose`: Wired `update_daylight_detector` + `propagate_from` on daylight detector inversion toggle (`BP9/10 ICR-3`).
6. [x] `src/world/world/{scheduler,support,blocks,tick}.goose`: Wired `TICK_KIND_FIRE` (`= 4`) + `g_due_fire`/`drain_due_fire`, `neighbor_update_order()`, `trigger_adjacent_observers_dim`, and deferred `break_unsupported_neighbors_dim` (`BP3 ICR-1`, `BP7 ICR-2`).
7. [x] `src/world/crack.goose` & `src/world/interact/functional.goose`: Fixed Mining Fatigue exact switch multipliers, bamboo/vine tool speeds, material-specific door/trapdoor/gate sounds, and paired-half bed occupancy (`BP12-14`).
