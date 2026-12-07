# VP-WG06: Vanilla Java 26.3 Nether Worldgen Parity Audit

- **Work Package:** `VP-WG06` (Agent WG06)
- **Owned Paths:** `src/world/worldgen/nether*` (`src/world/worldgen/nether_end.goose`), `docs/work/VP-WG06.md`
- **Reference Spec:** Vanilla Minecraft Java 26.3 `dimension_type/the_nether.json`, `noise_settings/nether.json`, `SurfaceRules.nether()`, and `MultiNoiseBiomeSourceParameterList.Preset.NETHER`.

---

## 1. Findings (Exact `file:line`)

### 1.1 Owned Path (`src/world/worldgen/nether_end.goose`)

1. **Out-of-bounds bedrock probability above roof & below floor (`src/world/worldgen/nether_end.goose:141-150`, pre-fix)**
   - `nether_bedrock_probability(y)` previously returned `1.0` for `y <= 0 || y >= 127`.
   - In Vanilla Java 26.3, Nether terrain generation spans `Y = 0..127` (`min_y = 0`, `noise_settings.height = 128`) inside a 256-block dimension (`dimension_type.height = 256`, `logical_height = 128`). Above the roof (`y >= 128`) is open air (`0.0`), not bedrock, and `y < 0` is below `min_y`. This also contradicted `nether_default_block_for_y(128) == blocks::AIR` (`nether_end.goose:153`, asserted by `tests/test_vanilla_parity.goose:4268`).
   - Within `Y = 0..127`, the gradient math matches Vanilla `SurfaceRules`:
     - Floor (`verticalGradient("bedrock_floor", bottom [0], aboveBottom(5) [5])`): `y=0 -> 1.0`, `y=1..4 -> 0.8, 0.6, 0.4, 0.2`, `y>=5 -> 0.0`.
     - Roof (`not(verticalGradient("bedrock_roof", belowTop(5) [122], top [127]))`): `y<=122 -> 0.0`, `y=123..126 -> 0.2, 0.4, 0.6, 0.8`, `y=127 -> 1.0`.

2. **Negative-Y default block (`src/world/worldgen/nether_end.goose:152-157`, pre-fix)**
   - `nether_default_block_for_y(y)` returned `blocks::BEDROCK` for `y <= 0` (including `y < 0`) instead of `blocks::AIR` for out-of-bounds `y < 0`.

3. **Lava sea level (`src/world/worldgen/nether_end.goose:155`) — Parity Confirmed**
   - Vanilla `noise_settings/nether.json` sets `sea_level = 32` with `default_fluid = minecraft:lava`; `NoiseChunk` fills fluid for `y < sea_level` (`y <= 31`), placing the lava surface at `Y = 31` and air at `Y = 32`. `y < 32` (`y <= 31`) matches Vanilla.

### 1.2 Related Out-of-Scope Files (Read-Only Audit — Not Modified by WG06)

1. **Nether 3D Terrain Density (`src/world/terrain/dimensions.goose:78-110`)**
   - Uses two-octave `value_noise_3d(seed + 419 / 827)` + `abs(y - 64.0) / 60.0 * 0.55 > 0.72` instead of Vanilla `noise_settings/nether.json` `BlendedNoise` (`base_3d_noise_nether`) with top/bottom `y_clamped_gradient` slides.
   - Bedrock placement (`dimensions.goose:74-77`) matches the marginal `(5 - dist)/5` gradient but draws from a chunk-sequential `xoroshiro_next` PRNG rather than Vanilla's position-hashed `PositionalRandomFactory` (`minecraft:bedrock_floor` / `minecraft:bedrock_roof`).
   - Lava sea (`dimensions.goose:107-108`) correctly fills `y <= 31` with `blocks::LAVA`.

2. **Nether Biomes (`src/world/worldgen/climate.goose:91-144`, `src/world/terrain/dimensions_nether.goose:51-60`, `src/world/terrain/dimensions.goose:62-67`)**
   - `climate.goose:91-144` (`nether_biome_points()`) matches all 5 Vanilla Java 26.3 `MultiNoiseBiomeSourceParameterList.Preset.NETHER` parameter points exactly:
     - `nether_wastes` `(T=0.0, H=0.0, off=0.0)`
     - `soul_sand_valley` `(T=0.0, H=-0.5, off=0.0)`
     - `crimson_forest` `(T=0.4, H=0.0, off=0.0)`
     - `warped_forest` `(T=0.0, H=0.5, off=0.375)`
     - `basalt_deltas` `(T=-0.5, H=0.0, off=0.175)`
   - `dimensions_nether.goose:51-60` (`pick_nether_biome`) deviates from Vanilla by: (a) forcing `BIOME_NETHER_WASTES` in `[-32..31] x [-32..31]` (baseline test spawn hub override), and (b) sampling 2D `value_noise_2d` instead of 3D shifted `NormalNoise` (`temperature`, `vegetation`) at quart coordinates; `dimensions.goose:65-67` fills whole columns with one 2D biome instead of 3D quart biomes.

3. **Dimension Spec Metadata (`src/world/dimension.goose:46`)**
   - Records `height: 128, sea_level: 31` (Vanilla `dimension_type/the_nether.json` has `height: 256, logical_height: 128`; `noise_settings/nether.json` has `height: 128, sea_level: 32` with lava surface at `Y = 31`).

---

## 2. Fixes Applied (`src/world/worldgen/nether_end.goose`)

- Added Vanilla Java 26.3 Nether SSoT constants (`NETHER_MIN_Y = 0`, `NETHER_GEN_HEIGHT = 128`, `NETHER_DIM_HEIGHT = 256`, `NETHER_SEA_LEVEL = 32`, `NETHER_LAVA_SURFACE_Y = 31`, `NETHER_BEDROCK_FLOOR_MAX = 4`, `NETHER_BEDROCK_ROOF_MIN = 123`, `NETHER_BEDROCK_ROOF_Y = 127`).
- Fixed `nether_bedrock_probability(y)` to return `0.0` for `y < 0 || y >= 128`, `1.0` for `y == 0 || y == 127`, `(5.0 - y) / 5.0` for `y in 1..4`, and `(y - 122.0) / 5.0` for `y in 123..126`.
- Fixed `nether_default_block_for_y(y)` to return `blocks::AIR` for `y < 0 || y >= 128`, `blocks::BEDROCK` for `y == 0 || y == 127`, and `blocks::LAVA` for `y < NETHER_SEA_LEVEL` (`y <= 31`).

---

## 3. Verification Needs

*(Per WG06 rules, `goose build`, `goose run`, and `server.jar` were NOT executed by this agent.)*

1. Build and run existing worldgen/parity suites (`tests/test_area03_worldgen.goose`, `tests/test_vanilla_parity.goose`) to confirm zero regressions on `nether_bedrock_probability(0/64/127)` and `nether_default_block_for_y(128)`.
2. Add unit assertions for the newly fixed boundary cases:
   - `nether_bedrock_probability(-1) == 0.0`, `nether_bedrock_probability(128) == 0.0`, `nether_bedrock_probability(1) == 0.8`, `nether_bedrock_probability(4) == 0.2`, `nether_bedrock_probability(123) == 0.2`, `nether_bedrock_probability(126) == 0.8`.
   - `nether_default_block_for_y(-1) == blocks::AIR`, `nether_default_block_for_y(0) == blocks::BEDROCK`, `nether_default_block_for_y(31) == blocks::LAVA`, `nether_default_block_for_y(32) == blocks::AIR`, `nether_default_block_for_y(127) == blocks::BEDROCK`, `nether_default_block_for_y(128) == blocks::AIR`.
3. Follow-up WPs for out-of-scope files (`src/world/terrain/dimensions.goose`, `dimensions_nether.goose`, `src/world/dimension.goose`) to migrate Nether 3D terrain density to `BlendedNoise`, bedrock gradient to positional RNG, and 3D quart Nether biome climate sampling.
