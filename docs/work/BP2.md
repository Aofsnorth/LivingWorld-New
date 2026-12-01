# Work Package BP2 — Java 26.3 Fluid Parity (`wp/s3-bp2`)

## Scope & Owned Paths
- `src/world/fluid.goose`
- `tests/test_fluid_parity.goose`
- `tools/difftest/scenarios/bp2_fluids.json`
- `docs/work/BP2.md`

## Parity Audit & Implemented Changes (`src/world/fluid.goose`)
1. **Water Flow & Infinite Source (`FlowingFluid.getNewLiquid`)**
   - Verified 5-tick delay (`WATER_TICK_DELAY = 5`), flow distance 7 (`FLUID_LEVEL_MAX_FLOW = 7`), and step-by-step draining.
   - Fixed infinite water source priority in `compute_target_level`: 2+ adjacent horizontal water sources over solid ground or water source now convert to `FLUID_LEVEL_SOURCE` (0) *before* checking falling fluid from above (`level = 8`), matching Vanilla Java 26.3.
   - Confirmed lava never converts to infinite source under default gamerules.
2. **Slope-Finding BFS (`slope_distance_bfs`)**
   - Replaced recursive DFS (no visited set) with an allocation-free iterative BFS using fixed stack arrays (`i32[64]` queue, `bool[81]` visited grid) within `SLOPE_MAX_WATER = 4`, `SLOPE_MAX_LAVA_OW = 2`, `SLOPE_MAX_LAVA_NETHR = 4`.
   - Fixed `is_water_hole`: dropping into an existing same-fluid liquid pool/source below is now recognized as a valid drop-off target.
3. **Lava Dimension Parity & Water/Basalt Mixing**
   - Verified Overworld/End lava (flow distance 3, dropoff 2, 30-tick delay, slope depth 2) and Nether lava (flow distance 7, dropoff 1, 10-tick delay, slope depth 4) via `tick_delay_for`, `dropoff_for`, `slope_depth_for`.
   - Added `try_react_lava` in `tick_fluid_at` covering adjacent/above water, waterlogged blocks, and bubble columns (source -> `blocks::OBSIDIAN`, flowing -> `blocks::COBBLESTONE`) plus basalt generator (`minecraft:soul_soil` below + adjacent/above `minecraft:blue_ice` -> `minecraft:basalt`).
   - Tightened `try_mix_fluids` so falling lava only turns pure water (`is_pure_water`) into `blocks::STONE` and never overwrites waterlogged blocks or bubble columns.
4. **Waterlogging Rules (`SimpleWaterloggedBlock`)**
   - Added zero-hardcoded-ID waterlogging APIs: `is_waterloggable` (rejects `type=double` slabs), `set_waterlogged`, `try_waterlog_block`, `try_drain_waterlogged`, and `waterlog_on_place` (auto-waterlogs only in water source / bubble column, not flowing water).
   - Verified waterlogged blocks act as persistent level-0 water outflow sources and never drain to `blocks::AIR`.
5. **Bubble Columns (`BubbleColumnBlock`)**
   - Added `bubble_column_type`, `sync_bubble_column` (invoked on water source / bubble column ticks), and `bubble_column_push_vy` (Vanilla upward soul sand acceleration/caps `0.06` / `0.7` submerged / `1.8` surface; downward magma drag `-0.03` / `-0.3` submerged / `-0.9` surface).
6. **Zero Hardcoded Block IDs**
   - All block references use `blocks::*`, `blocks::id_by_name(...)`, or `blocks::id_by_state_str(...)`.

## Tests & Difftest Scenarios
- `tests/test_fluid_parity.goose`: Added deterministic parity tests for 5-tick water delay/distance-7, infinite source priority over falling water, 4-block slope-finding BFS (plus 5-block cutoff & water-pool drop-offs), Overworld/Nether/End lava timing & distance, waterlogging lifecycle & lava protection, and soul sand / magma bubble columns.
- `tools/difftest/scenarios/bp2_fluids.json`: Added 6 difftest scenarios covering water flow/infinite source, 4-block slope BFS, Overworld lava + water mixing, basalt generator, waterlogged slab outflow, and soul sand / magma bubble columns.

## Interface Change Requests (ICRs — Shared Wiring Outside Owned Paths)
- **ICR-BP2-1 (`src/world/world/types.goose`)**: Include `blocks::is_bubble_column(id)` in `world::is_water_state(id)` and `world::fluid_tick_delay(dim, state)` (returning `5`) so digging next to a bubble column or placing lava next to a bubble column triggers immediate neighbor fluid ticks and immediate lava-to-obsidian/cobblestone reactions.
- **ICR-BP2-2 (`src/protocol/java/play_world_place.goose`, `src/protocol/bedrock/play_blocks.goose`)**: Wire bucket placement/scooping and block placement to `fluid::try_waterlog_block`, `fluid::try_drain_waterlogged`, and `fluid::waterlog_on_place` for full in-game waterlogging interaction parity.
- **ICR-BP2-3 (`tests/run_tests.goose`)**: Import `test_fluid_parity` and invoke `test_fluid_parity::run_all()` from the master test runner.
- **ICR-BP2-4 (`src/gameplay/blocks.goose`)**: Optional named constants `SOUL_SOIL`, `BLUE_ICE`, and `BASALT` to avoid runtime `blocks::id_by_name` lookups during basalt reaction checks.
