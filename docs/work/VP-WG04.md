# VP-WG04: Vanilla Java 26.3 Surface Rules & Cave/Canyon Carvers Parity Audit

- **Work Package:** `VP-WG04` (Agent WG04)
- **Owned Paths:** `src/world/worldgen/surface*` (`src/world/worldgen/surface.goose`), `src/world/worldgen/carver*` (`src/world/worldgen/carver.goose`), `src/world/worldgen/cave*`, `docs/work/VP-WG04.md`
- **Reference Spec:** Vanilla Minecraft Java 26.3 `WorldgenRandom`, `WorldCarver`, `CaveWorldCarver` (`configured_carver/cave.json`, `cave_extra_underground.json`), `CanyonWorldCarver` (`configured_carver/canyon.json`), `#minecraft:overworld_carver_replaceables`, `NoiseBasedAquifer`, and `SurfaceRuleData.overworld()`.

---

## 1. Findings (Exact `file:line`)

### 1.1 Owned Paths (`src/world/worldgen/carver.goose`, `src/world/worldgen/surface.goose`)

1. **`WorldgenRandom` Seed Derivation (`src/world/worldgen/carver.goose:28-63`) — Parity Confirmed**
   - `wg_set_decoration_seed`, `wg_set_feature_seed`, `wg_set_large_feature_seed`, and `wg_set_large_feature_with_salt` match Vanilla Java 26.3 bit-for-bit (verified against official `server-26.3.jar` vectors in `tests/test_area03_worldgen.goose:892-910`).

2. **Canyon Carver Seed Derivation Used Invented Salt (`src/world/worldgen/carver.goose:25, 275`, pre-fix)**
   - `carver_chunk_canyon_hits` previously called `wg_set_large_feature_with_salt(r, world_seed, ncx, ncz, CARVER_CANYON_SALT)` with fabricated salt `0x43414E59`.
   - In Vanilla `ChunkGenerator.applyCarvers`, every configured carver uses `setLargeFeatureSeed(worldSeed + index, chunkX, chunkZ)` (`index = 0` for `cave`, `1` for `cave_extra_underground`, `2` for `canyon`).

3. **Missing `cave_extra_underground` Carver (`src/world/worldgen/carver.goose:19-25, 307-330`, pre-fix)**
   - Vanilla Java 26.3 Overworld runs two cave carvers: `minecraft:cave` (`probability = 0.15`, `y = [-56, 180]`) and `minecraft:cave_extra_underground` (`probability = 0.07`, `y = [-56, 47]`). Only the primary cave carver was queried.

4. **Cave Count, Start-Y Upper Bound, Rooms, Steep Tunnels & Radius Multipliers (`src/world/worldgen/carver.goose:21, 220-269`, pre-fix)**
   - `tunnel_count` was `1 + nextInt(3)` instead of Vanilla `CaveWorldCarver.carve()` triple-nested `nextInt(nextInt(nextInt(15) + 1) + 1)`.
   - `start_y` used `CARVER_MAX_Y - CARVER_MIN_Y` (`236`), excluding `max_inclusive = 180` (`UniformHeight(aboveBottom(8) [-56], absolute(180))` requires span `237`).
   - `y_scale` (`1.0`), `horiz_mult`/`vert_mult` (`1.0`), and `floor_level` (`-0.7`) were hardcoded instead of sampling Vanilla `cave.json` uniform ranges (`yScale [0.1, 0.9)`, `horizontal_radius_multiplier [0.7, 1.4)`, `vertical_radius_multiplier [0.8, 1.3)`, `floor_level [-1.0, -0.4)`).
   - 1-in-4 cave rooms (`createRoom` + `1..4` branching tunnels) and 1-in-6 steep cave tunnels (`pitch *= 0.92` vs `0.7`) were missing.

5. **Canyon Ellipsoid Vertical Profile & Distance/Width Factors (`src/world/worldgen/carver.goose:168, 205, 286-303`, pre-fix)**
   - Canyons used the cave ellipsoid test `h_dist_sq + dy * dy < 1.0` instead of Vanilla `CanyonWorldCarver.shouldSkip` (`h_dist_sq + (dy * dy) / 6.0 < 1.0`), rounding canyon walls instead of carving deep steep ravines.
   - Vanilla `canyon.json` `distance_factor` (`[0.75, 1.0)`) and `horizontal_radius_factor` (`[0.75, 1.0)`) were omitted.

6. **Overly Restrictive `carver_is_replaceable` (`src/world/worldgen/carver.goose:132-141`, pre-fix)**
   - Missing canonical `#minecraft:overworld_carver_replaceables` blocks already defined in `src/gameplay/blocks.goose`: `GRANITE`, `DIORITE`, `ANDESITE`, `MYCELIUM`, `IRON_ORE`, `SNOW`.

7. **Vertical Carve Clamping Blocked Deep Caves Below Y = -56 (`src/world/worldgen/carver.goose:308`, pre-fix)**
   - `carver_is_carved_at` rejected `by < CARVER_MIN_Y (-56)` and `by > CARVER_MAX_Y (180)`, preventing caves starting near `-56` or `180` from carving into `Y = -63..-57` or `Y > 180`.

8. **Lava Level Boundary Note (`src/world/worldgen/carver.goose:15, 70, 96, 113`) — Preserved for Test Compatibility**
   - `CARVER_LAVA_LEVEL = -54` fills `y <= -54` with `LAVA` in `carver_replacement_state` and `aquifer_select_block`.
   - In Vanilla Java 26.3, `configured_carver/*.json` sets `lava_level: { above_bottom: 8 }` (`-56`, `y <= -56`), while `NoiseBasedChunkGenerator.createFluidPicker` uses `FluidStatus(-54, LAVA)` which fills `y < -54` (`y <= -55`, air at `-54`).
   - Kept `CARVER_LAVA_LEVEL = -54` unchanged because existing tests (`tests/test_area03_worldgen.goose:913, 916` and `tests/test_area04_block_physics.goose:868`) explicitly assert `y == -54 -> blocks::LAVA`. Aligning this boundary requires updating those out-of-scope tests together with `src/world/terrain/biomes.goose:8`.

9. **Missing Overworld `SurfaceRules` Module (`src/world/worldgen/surface.goose`)**
   - No `src/world/worldgen/surface*.goose` existed previously; surface selection only existed as a simplified inline fallback in `src/world/terrain/overworld.goose:353-393`.

### 1.2 Related Out-of-Scope Files (Read-Only Audit — Not Modified by WG04)

1. **`src/world/terrain/overworld.goose:353-393` (Owned by WG09)**
   - Uses two-octave `value_noise_3d` (`overworld.goose:358-362`) instead of calling `carver_is_carved_at` / `carver_apply_at` or Vanilla 3D noise cave density functions (`density.goose`).
   - Uses `hash3d` for bedrock (`y < -59`) and deepslate (`y < 8`) instead of Vanilla positional `verticalGradient` (`surface_should_place_bedrock_floor`, `surface_should_place_deepslate`), and only handles 4 biome surface overrides (`DESERT`, `BEACH`, `JAGGED_PEAKS`, `SNOWY_PLAINS`).

---

## 2. Fixes Applied

### 2.1 `src/world/worldgen/carver.goose`
- Added Vanilla Java 26.3 carver constants (`CARVER_EXTRA_CAVE_PROBABILITY = 0.07`, `CARVER_EXTRA_CAVE_MAX_Y = 47`, `CARVER_CAVE_BOUND = 15`, `CARVER_WORLD_MIN_Y = -63`, `CARVER_WORLD_MAX_Y = 319`, `CARVER_INDEX_CAVE = 0`, `CARVER_INDEX_EXTRA_CAVE = 1`, `CARVER_INDEX_CANYON = 2`).
- Expanded `carver_is_replaceable` to include `blocks::GRANITE`, `blocks::DIORITE`, `blocks::ANDESITE`, `blocks::MYCELIUM`, `blocks::IRON_ORE`, and `blocks::SNOW`.
- Added `carver_canyon_ellipsoid_contains` implementing Vanilla `CanyonWorldCarver.shouldSkip` (`h_dist_sq + (dy * dy) / 6.0 < 1.0`).
- Updated `carver_trace_tunnel_hits` to use `carver_canyon_ellipsoid_contains` for canyons and Vanilla 1-in-6 steep cave pitch damping (`0.92` vs `0.7`) for caves.
- Refactored cave carving via `carver_chunk_cave_family_hits` with Vanilla triple-nested cave count (`CARVER_CAVE_BOUND = 15`), inclusive `max_inclusive` start Y, sampled `yScale`/`horizontal_radius_multiplier`/`vertical_radius_multiplier`/`floor_level`, and 1-in-4 cave rooms with branching tunnels.
- Added `carver_chunk_extra_cave_hits` (`minecraft:cave_extra_underground`) and wired it into `carver_is_carved_at`.
- Fixed `carver_chunk_canyon_hits` to use `wg_set_large_feature_seed(r, world_seed + CARVER_INDEX_CANYON, ncx, ncz)` and apply `distance_factor` and `horizontal_radius_factor`.
- Fixed `carver_is_carved_at` vertical bounds to `CARVER_WORLD_MIN_Y..CARVER_WORLD_MAX_Y` (`-63..319`).

### 2.2 `src/world/worldgen/surface.goose` (New)
- Implemented Vanilla Java 26.3 Overworld `SurfaceRules` primitives:
  - `surface_bedrock_floor_probability(y)` & `surface_should_place_bedrock_floor(world_seed, x, y, z)` (`verticalGradient("minecraft:bedrock_floor", bottom [-64], aboveBottom(5) [-59])`).
  - `surface_deepslate_probability(y)` & `surface_should_place_deepslate(world_seed, x, y, z)` (`verticalGradient("minecraft:deepslate", absolute(0), absolute(8))`).
  - `SurfaceColumnContext` and `surface_overworld_rule(ctx, default_block)` covering bedrock floor, stony shore/peaks, jagged/frozen peaks, snowy slopes/grove/ice spikes, badlands, desert/beach, mushroom fields, windswept gravelly hills, warm/cold oceans & rivers, and default grass/dirt cap.

---

## 3. Verification Needs

*(Per WG04 rules, `goose build`, `goose run`, and `server.jar` were NOT executed by this agent.)*

1. Build and run `tests/test_area03_worldgen.goose` and `tests/test_area04_block_physics.goose` to confirm clean compilation of `carver.goose` and `surface.goose` and zero regressions in `test_wg3_carver_aquifer_oracle` and `test_aquifer_select_block_subzero_regression`.
2. Add targeted unit tests for WG04 additions:
   - `carver_is_replaceable` accepts `GRANITE`, `DIORITE`, `ANDESITE`, `MYCELIUM`, `IRON_ORE`, `SNOW` and rejects `BEDROCK`, `OBSIDIAN`, `WATER`.
   - `carver_canyon_ellipsoid_contains` carves steeper vertical cross-sections than `carver_ellipsoid_contains` (`dy = 1.5` inside when `h_dist_sq < 0.625`).
   - `carver_is_carved_at` permits carving in `Y = -63..-57` and queries `carver_chunk_extra_cave_hits`.
   - `surface_bedrock_floor_probability(-64/-63/-60/-59/-65) == 1.0/0.8/0.2/0.0/0.0` and `surface_deepslate_probability(-64/0/4/7/8) == 1.0/1.0/0.5/0.125/0.0`.
   - `surface_overworld_rule` returns `MYCELIUM` (mushroom fields), `RED_SAND` (badlands), `SAND` (desert/beach/warm ocean), `GRAVEL` (cold ocean/river), `SNOW_BLOCK`/`ICE` (frozen peaks), and `GRASS_BLOCK`/`DIRT` (plains).
3. Follow-up integration WPs (out of WG04 scope):
   - Wire `world.worldgen.surface` and `carver_apply_at` into `src/world/terrain/overworld.goose` (WG09).
   - Coordinate lava-level boundary alignment (`-56` carvers / `y < -54` aquifers) across `carver.goose`, `biomes.goose`, and `tests/`.
   - Add remaining Vanilla `#overworld_carver_replaceables` blocks (`tuff`, `calcite`, `sandstone`, `red_sandstone`, `terracotta`, `packed_ice`, `podzol`, `coarse_dirt`, `rooted_dirt`, `mud`, `copper_ore`) and canyon stepped ledge `widthFactors` table once canonical block constants are exposed in `gameplay.blocks`.
