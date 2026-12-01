# BP7: Scheduled Ticks, Neighbor Updates & Block Support Rules

## Scope & Owned Paths
- `src/world/world/scheduler.goose`
- `src/world/world/support.goose`
- `tests/test_bp7_support.goose`
- `tools/difftest/scenarios/bp7_support.json`
- `docs/work/BP7.md`

## Audit Findings vs. Vanilla Java 26.3
1. **Scheduled-Tick Queue (`src/world/world/scheduler.goose`)**:
   - Previously lacked Java 26.3 `TickPriority` (`EXTREMELY_HIGH = -3` .. `EXTREMELY_LOW = 3`), used an unstable binary min-heap on `World.scheduled` that scrambled FIFO order on `(due_tick, priority)` ties, and lacked `(dim, pos, block_kind)` deduplication.
   - **Implemented**:
     - `TickPriority` enum, named `TICK_PRIORITY_*` constants (`-3..3`), `tick_priority_value`, `tick_priority_clamp`, `tick_priority_from_i8`.
     - Upgraded `World.scheduled` (`schedule_tick`, `schedule_tick_priority`, `pop_scheduled_tick`, `has_scheduled_tick`, `scheduled_tick_count`) to stable priority-ordered insertion preserving exact FIFO tie-breaking while keeping `w.scheduled[0]` as the minimum entry for `tick.goose`.
     - Added `OrderedScheduledTick` + `PriorityTickQueue` (`pq_schedule`, `pq_pop`, `pq_drain_due`, `pq_has_pending`, `pq_len`, `pq_clear`): O(log N) min-heap ordered by `(due_tick, priority, sub_tick_order)` with `(dim, x, y, z, block_kind)` deduplication.
2. **Neighbor-Update Order (`src/world/world/support.goose`)**:
   - `blocks.goose` iterated `[+X, -X, +Y, -Y, +Z, -Z]` instead of Vanilla `NeighborUpdater.UPDATE_ORDER`.
   - **Implemented**: `neighbor_update_order()` returning exact `WEST (-1,0,0), EAST (+1,0,0), DOWN (0,-1,0), UP (0,+1,0), NORTH (0,0,-1), SOUTH (0,0,+1)`, plus `collect_neighbor_updates`, `neighbor_dir_opposite`, `neighbor_dir_name`, `neighbor_dir_from_state`.
3. **Observer 2-Tick Pulse Trigger Helper (`src/world/world/support.goose`)**:
   - **Implemented**: `is_observer_block`, `observer_is_powered`, `trigger_adjacent_observers_dim`, `trigger_adjacent_observers`, and `step_observer_pulse_dim` (scans neighbors in vanilla order, deduplicates pending redstone ticks, schedules 2-tick pulse on `powered=false -> powered=true -> powered=false`).
4. **Block Support Rules (`src/world/world/support.goose`)**:
   - **Implemented**: `can_survive_dim` / `can_survive`, `find_unsupported_neighbors_dim`, `break_unsupported_neighbors_dim` / `break_unsupported_neighbors` with zero hardcoded raw block IDs (all via `blocks::*`).
   - Covers: torches & wall torches, rails (including ascending slope side support), carpets (`!is_air_like`), signs (standing, wall, ceiling hanging, wall hanging), banners (standing, wall), redstone dust/repeaters/comparators, buttons & levers (floor/ceiling/wall), ladders, crops/saplings/flowers/double plants/sugar cane/cactus, and snow layers.

## Interface Change Requests (ICRs — Non-Owned Files)
- **ICR-1 (`src/world/world.goose`)**: Add `import world.world.support;` to re-export `support.goose` symbols from the `world` facade.
- **ICR-2 (`src/world/world/blocks.goose`)**:
  1. Replace `[1, -1, 0, 0, 0, 0]` fluid-neighbor loops in `set_block_dim_raw` / `set_block_dim` with `neighbor_update_order()`.
  2. Call `trigger_adjacent_observers_dim(w, dim, x, y, z)` on block state mutations in `set_block_dim`.
  3. Wire `break_unsupported_neighbors_dim(w, dim, x, y, z, 512)` (or drop-emitting variant) on neighbor updates after block breaks/changes.
- **ICR-3 (`src/world/world/types.goose`, `src/world/world/tick.goose`)**:
  1. Optionally add `block_kind: u16` and `sub_tick_order: i64` to `ScheduledTick` (and `next_sub_order: i64` to `World`), or embed `PriorityTickQueue`, for O(log N) FIFO heap dispatch directly in `tick_budgeted`.
  2. Wire `step_observer_pulse_dim` / `TickPriority` constants at redstone and fluid scheduling sites.
- **ICR-4 (`tests/run_tests.goose`)**: Include `test_bp7_support` in the master test runner if desired.

## Verification
- Difftest scenarios: `tools/difftest/scenarios/bp7_support.json` (5 scenarios).
- `goose format --check src tests tools livingworld.goose`: PASS (0 errors).
- `goose check livingworld.goose`: PASS (0 errors, 0 warnings).
- `goose check tests/run_tests.goose`: PASS (0 errors, 0 warnings).
- `goose check tests/test_bp7_support.goose && goose run tests/test_bp7_support.goose`: PASS (`[PASS] test_bp7_support`, 0 errors, 0 warnings).
- `goose run tests/run_tests.goose`: PASS (`=== ALL TESTS PASSED ===`).
- `goose build -o livingworld.exe livingworld.goose`: PASS (0 errors, 0 warnings).
