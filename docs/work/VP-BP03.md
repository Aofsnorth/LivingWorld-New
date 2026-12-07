# WP VP-BP03 — Fluid Simulation Parity Audit (`src/world/fluid.goose`, `src/world/fluid_flow.goose`, `src/world/fluid_state.goose`)

- **Agent**: BP03 (`VP-BP03`)
- **Owned Paths**: `src/world/fluid.goose`, `src/world/fluid_flow.goose`, `src/world/fluid_state.goose`, `docs/work/VP-BP03.md`
- **Scope**: Static audit against Vanilla Java 26.3 fluid rules and verified fix in `fluid_flow.goose`. No `goose build`, `goose run`, or `server.jar` invocations were executed in this worker lane.

## 1. Evidence-Backed Audit Findings

### A. `src/world/fluid.goose`
- Clean world-layer facade (`fluid.goose:1-8`) re-exporting `world.fluid_state` and `world.fluid_flow` with zero protocol imports.

### B. `src/world/fluid_state.goose`
1. **Flow Tick Delays & Dropoff (`fluid_state.goose:23-25, 81-89, 271-280`)**:
   - Water = `5` ticks (`dropoff = 1`, flow distance 7), Overworld/End lava = `30` ticks (`dropoff = 2`, flow distance 3), Nether lava = `10` ticks (`dropoff = 1`, flow distance 7). Matches Vanilla Java 26.3.
2. **Waterlogging (`fluid_state.goose:115-170`)**:
   - `is_waterloggable()` excludes air, fluids, and `type=double` slabs while matching `waterlogged=false|true`.
   - `try_waterlog_block()` enforces Nether ultrawarm evaporation (`dim == world::DIM_NETHER -> false`), `try_drain_waterlogged()` resets `waterlogged=false`, and `waterlog_on_place()` only waterlogs when placed into a water source (`blocks::WATER`) or bubble column.
3. **Bubble Columns & Washables (`fluid_state.goose:176-265`)**:
   - `bubble_column_type()` / `sync_bubble_column()` / `bubble_column_push_vy()` implement Soul Sand upward and Magma Block downward columns with exact Vanilla velocity caps (`0.7` / `1.8` / `-0.3` / `-0.9`).
   - `is_washable()` / `can_flow_into()` match Vanilla `FlowingFluid.canHoldFluid` exclusions (`_door`, `_sign`, `_banner`, `_pressure_plate`, `ladder`, `sugar_cane`, `bubble_column`, portals, `structure_void`, `scaffolding`, `powder_snow`, waterlogged blocks) and fragile solid washables (`end_rod`, `flower_pot`, `potted_*`, `_head`/`_skull` except `piston_head`, `repeater`, `comparator`, `snow`).
   - **Documented Simplification**: `can_flow_into()` / `spread_horizontally()` do not model directional `VoxelShape` face occlusion (`canPassThroughWall`) for partial/waterlogged blocks (e.g., waterlogged slabs/stairs can spread out on all 4 horizontal faces).

### C. `src/world/fluid_flow.goose`
1. **Verified Bug Fixed — Dimension Minimum-Y Guard (`fluid_flow.goose:48, 128, 179, 319`)**:
   - Previously, `try_react_lava()`, `slope_distance_bfs()`, `compute_target_level()`, and `tick_fluid_at()` checked `y > chunk::MIN_Y` (`-64`) instead of `dim_min_y(dim)` (`0` in Nether/End, `-64` in Overworld, defined at `fluid_state.goose:184-187`).
   - **Fix applied**: Replaced all 4 `y > chunk::MIN_Y` checks with `y > dim_min_y(dim)` so Nether/End fluid ticks do not inspect or attempt to flow into `y = -1` below dimension bedrock.
2. **Verified Parity**:
   - **Infinite Water Source (`fluid_flow.goose:179-183`)**: `>= 2` adjacent horizontal water sources over `blocks::is_solid(below)` or `is_source_of_same(below, false)` converts to `FLUID_LEVEL_SOURCE` (prioritized over falling water from above, matching Vanilla `FlowingFluid.getNewLiquid`; never triggers for lava).
   - **Slope-Finding BFS (`fluid_flow.goose:97-156, 200-243`)**: Allocation-free iterative BFS up to `slope_depth_for(dim, is_lava)` (`4` water / Nether lava, `2` Overworld lava) toward `is_slope_drop_hole(below, is_lava)`, preventing mid-air fanning (`flowed_down_freely` unless `adj_src >= 3`) and handling progressive draining (`is_weakening` early return at `fluid_flow.goose:295-303`).
   - **Lava + Water / Basalt Reactions (`fluid_flow.goose:36-86`)**: Water onto lava -> `OBSIDIAN` (source) / `COBBLESTONE` (flowing); falling lava onto pure water -> `STONE` (horizontal lava does not overwrite water); lava over `soul_soil` adjacent/below `blue_ice` -> `BASALT`.

## 2. Verification Needs (Deferred to Prime Orchestrator)
- Run `goose build` and `tests/test_fluid_parity.goose` + `tests/test_area04_block_physics.goose` under the Prime Orchestrator's exclusive build/test lock to verify the `dim_min_y(dim)` edit compiles and passes all fluid parity tests.
