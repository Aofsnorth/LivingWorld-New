# Squad 3 — Subagent W5 (BP7 World Core: Scheduler, Support, Blocks, Tick)

## Owned Paths Modified
- `src/world/world/scheduler.goose`
- `src/world/world/support.goose`
- `src/world/world/blocks.goose`
- `src/world/world/tick.goose`
- `tests/test_bp7_support.goose`
- `docs/work/S3_W5_BP7.md`

## Summary of Changes

### 1. `TICK_KIND_FIRE` Wiring (Without Touching Unowned `src/world/world/types.goose`)
- **`src/world/world/scheduler.goose`**: Defined `const TICK_KIND_FIRE: u8 = 4;` and module-level `var g_due_fire: ScheduledTick[>..<] = [];` with `push_due_fire(st: ScheduledTick)` and `drain_due_fire(w: World&, out: ScheduledTick[>..]&)` (draining and clearing `g_due_fire` into `out`).
- **`src/world/world/tick.goose`**: Routed `st.kind == TICK_KIND_FIRE` in `tick_budgeted` to `push_due_fire(st);`.
- **`src/world/world/support.goose`** (`set_block_dim_raw`, in `namespace world;`): Added zero-hardcoded-ID helper `is_normal_fire_state(state)` (fast-pathing out air/solid/fluid before `blocks::append_name(state, name) == "minecraft:fire"`) and scheduled `TICK_KIND_FIRE` with vanilla delay `30 + w.rng_state.rand_int(10)` (`30..39` ticks) at `TickPriority.Normal`.

### 2. BP7 ICR Wiring & Acyclic Module DAG
- **Cycle-Free DAG (`support.goose` <- `blocks.goose`)**: Previously `support.goose` imported `world.world.blocks`. To allow `blocks.goose` to import `world.world.support` with **0 import cycles**, moved the low-level multi-dimension reads/raw-mutation (`get_block_if_loaded_dim`, `get_block_dim`, `get_sky_light_if_loaded_dim`, `get_block_light_if_loaded_dim`, `set_block_dim_raw`) and placement support predicates (`is_farmland_block` .. `can_place_block_support`) into `src/world/world/support.goose` (same `namespace world;`), replaced `import world.world.blocks;` in `support.goose` with `import world.world.chunks;`, and imported `world.world.support` in `src/world/world/blocks.goose`. Verified with `python tools/cli/check_deps.py`: `256 .goose files (1369 internal import edges) — PASS: 0 layer/edition/lw.build violations, 0 import cycles.`
- **Vanilla Neighbor-Update Order**: Replaced `[1, -1, 0, 0, 0, 0]` fluid-neighbor loops in `set_block_dim_raw` and basalt-check loops in `set_block_dim` with `neighbor_update_order()` (`WEST, EAST, DOWN, UP, NORTH, SOUTH`).
- **Observer Triggering**: Wired `trigger_adjacent_observers_dim(w, dim, x, y, z)` in `set_block_dim` on block state mutations and inside `break_unsupported_neighbors_dim` when cascading breaks occur.
- **Support-Break Cascade (`break_unsupported_neighbors_dim`)**: Wired deferred next-tick `process_pending_support_checks(w)` in `tick_budgeted` queued from `set_block_dim` (full neighbor cascade when a non-air block is broken/replaced with a different or non-full-solid block; horizontal cactus-only cascade when a solid/lava/cactus block is placed into air). Deferring to `tick_budgeted` preserves immediate same-tick drop-collecting callers (`play_world_break.goose`, `play_break.goose`, `tests/test_world.goose` `cascade_support_break_collect`) while matching Vanilla Java 26.3 `/setblock` support cascades across all block families.
- **Unit Tests (`tests/test_bp7_support.goose`)**: Added `test_fire_tick_scheduling_and_drain()` and `test_set_block_observer_and_support_cascade()`.

## Live Java 26.3 Oracle Difftest Results (`bp7_support.json`)

Command:
```bash
python tools/difftest/difftest.py \
  --scenario tools/difftest/scenarios/bp7_support.json \
  --edition java --mode both --use-oracle \
  --lw-bin D:\LivingWorld-New\.cache\tmp\s3_w5\lw.exe \
  --lw-port 22401 --vanilla-port 22402 --oracle-rcon-port 22403 \
  --out D:\LivingWorld-New\.cache\tmp\s3_w5\bp7_diff.json
```

Provenance:
- `java_oracle_sha1`: `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c` (`D:\LivingWorld-New\.cache\mc-26.3\server.jar`, Java `26.3`, protocol `777`, seed `12345`, `minecraft:flat`)
- `livingworld_sha256`: `1de908c49a7b10dd89909611d63ff6d0a5908cec80ddaf1c08efedb2cba1018d`

| # | Scenario | Owned Diffs | Total Diffs | Notes |
|---|----------|-------------|-------------|-------|
| 1 | `torch_and_wall_torch_support_break` | **0** | 3 (harness/oracle cold-op) | LivingWorld emitted exact expected `4,64,4: 0`, `4,65,4: 0`, `5,64,4: 0` (stone + floor torch + wall torch broken). Vanilla oracle returned `{}` (0 block updates) on scenario #1 only because the difftest harness opped the bot after scenario #1's initial `/setblock` commands. |
| 2 | `rail_carpet_sign_banner_support` | **0** | **0** | Exact match across all 8 block updates (`10,64,4..16,65,4 -> 0`). |
| 3 | `redstone_button_lever_ladder_support` | **0** | **0** | Exact match across all 10 block updates (`20,64,4..23,64,5 -> 0`). |
| 4 | `observer_two_tick_pulse_and_neighbor_order` | **0** | **0** | Exact match (`30,64,4: 16840`, `31,64,4: 11214`, `29,64,4: 1`). |
| 5 | `plants_cactus_sugarcane_snow_support` | **0** | **0** | Exact match across all 20 block updates (cactus next to stone, sugar cane, sand gravity, water flow, snow breaking on ice `44,64,4: 8597`, `44,65,4: 0`). |

## Non-Owned Interface Change Requests (ICRs)

1. **`src/world/world.goose` (Unowned)**:
   - Add explicit `import world.world.support;` so the `world` facade directly lists `world.world.support` alongside `world.world.blocks` (currently re-exported transitively via `blocks.goose`).
2. **`src/world/world/types.goose` (Unowned)**:
   - Promote `const TICK_KIND_FIRE: u8 = 4;` from `scheduler.goose` into `types.goose` alongside `TICK_KIND_GRAVITY`/`TICK_KIND_REDSTONE`/`TICK_KIND_FLUID`.
   - Move `due_fire: ScheduledTick[>..<] = []` onto `world::World` (replacing module-level `g_due_fire` in `scheduler.goose` so multi-world instances have isolated fire-tick queues).
   - Keep `is_water_state`, `is_lava_state`, and `fluid_tick_delay` in `types.goose` (or move to a shared fluid-predicate helper if `types.goose` is further slimmed).
3. **`tools/difftest/difftest.py` (Unowned)**:
   - Ensure the vanilla oracle bot receives `/op` confirmation before dispatching the first scenario's `/setblock` commands so scenario #1 (`torch_and_wall_torch_support_break`) does not record empty `block_updates: {}` on the vanilla side.
