# WP VP-BP05 — Falling Blocks Parity Audit (`src/entity/falling.goose`)

- **Agent**: BP05 (`VP-BP05`)
- **Owned Paths**: `src/entity/falling.goose`, `docs/work/VP-BP05.md`
- **Scope**: Static audit against Vanilla Java 26.3 (`FallingBlockEntity`, `AnvilBlock`, `ConcretePowderBlock`, `BrushableBlock`). No `goose build`, `goose run`, or `server.jar` invocations were executed in this worker lane.

## 1. Evidence-Backed Audit Findings

1. **Gravity, Air Drag, Timeout & Dimension Bounds (`falling.goose:23-25, 65-73, 456-470, 565-568`)**:
   - `FALLING_GRAVITY = 0.04` and `FALLING_AIR_DRAG = 0.98` match Vanilla `FallingBlockEntity.tick()` (`vy -= 0.04`, `y += vy`, `vy *= 0.98`).
   - `MAX_FALLING_TICKS = 600` drops the block as an item (`drop_broken_falling_block`) when exceeded, and `next_y < dim_min_y(dim)` (`-64` Overworld, `0` Nether/End) despawns without a drop.
   -Swept Y-cell loop (`sy` from `floor(fb.y)` down to `floor(next_y)`, `falling.goose:474-564`) prevents high-velocity tunneling through 1-block floors or water.

2. **Anvil Damage, Helmet Mitigation & Degradation (`falling.goose:145-184, 194-216, 511-530`)**:
   - `anvil_fall_damage()`: `min(40.0, ceil(fall_distance - 1.0) * 2.0)` for `fall_distance > 1.0` (`ANVIL_DAMAGE_PER_BLOCK = 2.0`, `ANVIL_MAX_DAMAGE = 40.0`). Matches Vanilla `Mth.ceil(fallDistance - 1.0F) * 2`.
   - `anvil_helmet_mitigation()`: `raw_damage * 0.75` and `max(1, floor(raw_damage / 4.0))` durability loss, matching Vanilla `#minecraft:damages_helmet`.
   - `anvil_degrade_chance_pct()`: `5 + ceil(fall_distance - 1.0) * 5` (capped at `100%`) for `fall_distance > 1.0`, matching Vanilla `0.05F + i * 0.05F`.
   - `degrade_anvil_state()`: transitions `minecraft:anvil -> chipped_anvil -> damaged_anvil -> AIR` while preserving `facing` (`north|south|west|east`). When `damaged_anvil` shatters (`anvil_destroyed == true`, `falling.goose:535-536`), no block is placed and no item is dropped.

3. **Concrete Powder -> Concrete in Water (`falling.goose:219-243, 421-425, 480-500, 531-532`)**:
   - `touches_water()` checks `(0,0,0)` and the 4 horizontal + UP neighbors (`+X, -X, +Z, -Z, +Y`) using `blocks::is_water(nb) || blocks::is_waterlogged(nb)` and intentionally excludes `DOWN (dy=-1)` so powder above water falls into the water before solidifying.
   - `spawn_due_from_world()` solidifies immediately if touching water at spawn; `tick_world()` solidifies mid-fall on first water contact or on landing if adjacent to water.

4. **Non-Full Block Drop-as-Item & Special Shatter Rules (`falling.goose:186-190, 246-298, 437-449, 537-553`)**:
   - `drop_broken_falling_block()` drops `blockState.getBlock().asItem()` directly (e.g. gravel always drops gravel, never flint), and shatters `minecraft:suspicious_sand` / `minecraft:suspicious_gravel` with no drop (`is_suspicious_block()`).
   - `is_partial_break_support()` breaks falling blocks into item drops when landing on non-full-top solid blocks (`type=bottom` slabs, `half=bottom,open=false` trapdoors, `snow` with `layers < 8`, `_bed`, `_carpet`, `_pressure_plate`, `_head`/`_skull`, `soul_sand`, `mud`, `farmland`, `dirt_path`, chests, `enchanting_table`, `end_portal_frame`, `daylight_detector`, `cake`, `stonecutter`, `campfire`, `sculk_sensor`, `amethyst_cluster`, `conduit`, `lantern`, `flower_pot`, `brewing_stand`, `lily_pad`).
   - `!can_place_landed(dest)` breaks falling blocks into item drops when landing on non-replaceable obstacles (e.g., torches, flowers, buttons).
   - `pop_column_above_on_fall()` and `pop_adjacent_cactus_on_land()` handle detached sugar cane / cactus columns.

5. **Minor Non-Blocking Observations**:
   - `VOID_Y: f64 = -64.0` (`falling.goose:26`) is an unused constant (superseded by `dim_min_y(dim)`).
   - `is_partial_break_support()` is an explicit allowlist of partial-height solid blocks; any newly added non-full-top solid block outside that list would need to be added there if `blocks::is_solid(hit)` is true for it.

## 2. Verification Needs (Deferred to Prime Orchestrator)
- No code edits were required in `src/entity/falling.goose`.
- Run `goose build` and `tests/test_area04_block_physics.goose` (falling block, anvil damage/degradation, concrete powder, and non-full support tests) under the Prime Orchestrator's exclusive build/test lock to confirm green status.
