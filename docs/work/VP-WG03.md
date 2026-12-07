# VP-WG03: Vanilla Java 26.3 Multi-Noise Biome Placement Parity Audit

- **Work Package**: `VP-WG03` (Agent `WG03`)
- **Owned Paths**: `src/world/worldgen/biome*`, `docs/work/VP-WG03.md`
- **Target**: Vanilla Java `26.3` (`DataVersion 5023`, `Data Pack 121.0`) — multi-noise biome placement (`OverworldBiomeBuilder`, `MultiNoiseBiomeSourceParameterList`, `Climate`, `BiomeManager`), climate parameters, and canonical biome IDs (`67` biomes, `0..66`).
- **Constraint**: Static audit and owned-path implementation only (no `goose build`, `goose run`, or `server.jar`).

---

## 1. Audit Findings (File:Line Evidence)

Prior to `VP-WG03`, no `src/world/worldgen/biome*.goose` module existed. Biome logic was split across `src/world/worldgen/climate.goose` (WG2 primitives), `src/world/worldgen/mc263_content.goose` (26.3 inventory), and WG09-owned `src/world/terrain/{biomes,noise,overworld,dimensions_nether}.goose`.

### A. Canonical Java 26.3 Biome IDs — Verified Exact Parity
1. **`src/world/terrain/biomes.goose:14-81` vs `src/native/data/lw_block_table_26_3.c:22, 32723-32791`**: All `67` canonical Java `26.3` biomes (`0..66`) are present in exact alphabetical `minecraft:` registry order (`BIOME_BADLANDS = 0` .. `BIOME_WOODED_BADLANDS = 66`), including Java `26.3` Wilderness Bound biomes `BIOME_DAPPLED_FOREST = 8` and `BIOME_SULFUR_CAVES = 54` plus `BIOME_PALE_GARDEN = 40`.
2. **`src/world/worldgen/climate.goose:175-177`**: `is_valid_263_biome` correctly bounds-checks `biome_id < terrain::BIOME_COUNT` (`67`).

### B. 6D Climate Math & Nether Multi-Noise — Verified Exact Parity
1. **`src/world/worldgen/climate.goose:41-87`**: `climate_quantize` (`(v * 10000.0) as i64`), `climate_param_distance`, and `climate_fitness` (sum of 6D squared distances + `offset^2`) match `net.minecraft.world.level.biome.Climate` bit-for-bit (oracle-verified in `tests/test_area03_worldgen.goose:864-879`).
2. **`src/world/worldgen/climate.goose:91-158`**: `nether_biome_points()` and `select_nether_biome_climate()` match all 5 Vanilla `MultiNoiseBiomeSourceParameterList.Preset.NETHER` points (`nether_wastes`, `soul_sand_valley`, `crimson_forest`, `warped_forest` offset `0.375`, `basalt_deltas` offset `0.175`).
3. **`src/world/worldgen/climate.goose:180-245`**: `biome_lcg_next`, `biome_zoom_fiddle`, `biome_zoom_fiddled_dist`, and `biome_zoom_quart_coord` match Vanilla `LinearCongruentialGenerator.next` + `BiomeManager.getBiome` 3D Voronoi quart zoom.

### C. Verified Discrepancies & Missing Subsystems
1. **Missing `OverworldBiomeBuilder` in `src/world/worldgen/` (Fixed in `biome.goose`)**:
   - `climate.goose` only implemented Nether's 5-point table and generic `select_biome_nearest(...)`, with no Overworld 1D climate spans (`temperature[5]`, `humidity[5]`, `erosion[7]`, continentalness/depth thresholds), no `NoiseRouterData.peaksAndValleys(weirdness)` helper, no Overworld biome lookup tables (`OCEANS`, `MIDDLE_BIOMES`, `PLATEAU_BIOMES`, `SHATTERED_BIOMES` + variants incl. `pale_garden`), and no 6D Overworld/underground cave biome selector.
2. **Heuristic 9-Biome Fallback (WG09-owned `src/world/terrain/noise.goose:84-106`)**:
   - `pick_biome` only emits `9` of `53` Overworld biomes (`ocean`, `beach`, `jagged_peaks`, `taiga`, `snowy_plains`, `desert`, `dappled_forest`, `forest`, `plains`) using ad-hoc 2D `value_noise_2d` thresholds and surface height `h` instead of Vanilla 6D multi-noise climate parameters.
   - `src/world/terrain/overworld.goose:346-348` stamps 2D columns (`chunk::fill_biome_column_cell`) in the pure-Goose fallback rather than 3D 4×4×4 quart sampling (`depth` axis for `dripstone_caves`, `lush_caves`, `deep_dark`, `sulfur_caves`). (Primary Overworld path uses `steel_bridge.dll` which already achieves `100.0000%` 3D biome parity.)
3. **Forced Origin Nether Wastes Box (WG09-owned `src/world/terrain/dimensions_nether.goose:51-60`)**:
   - `pick_nether_biome` overrides `[-32..31] × [-32..31]` to `BIOME_NETHER_WASTES` and feeds 2D `value_noise_2d` into `select_nether_biome_climate` rather than Vanilla 3D `NormalNoise` (`temperature`, `vegetation`) at quart coordinates.
4. **Java `26.3` `dappled_forest` & `sulfur_caves` Exact Parameter Bounds (Oracle Verification Needed)**:
   - Because `server-26.3.jar` execution is prohibited in worker lanes, the exact `OverworldBiomeBuilder` climate parameter slot overrides for Java `26.3`'s two new biomes (`dappled_forest` #8 and `sulfur_caves` #54) could not be extracted live here and remain to be verified against the Java `26.3` oracle.

---

## 2. Fixes Made in Owned Paths

Created **`src/world/worldgen/biome.goose`** (`namespace worldgen`):
- **Climate Spans & Banding**: Exact quantized `OverworldBiomeBuilder` thresholds (`Q_TEMP_*`, `Q_HUM_*`, `Q_EROS_*`, `Q_CONT_*`, `Q_DEPTH_*`), `overworld_temperature_spans()`, `overworld_humidity_spans()`, `overworld_erosion_spans()`, `biome_temp_band`, `biome_humidity_band`, `biome_erosion_band`, and `biome_peaks_and_valleys` (`-(||w| - 2/3| - 1/3) * 3`).
- **Canonical 26.3 Biome Predicates**: `biome_is_nether`, `biome_is_end`, `biome_is_cave`, `biome_is_ocean`, `biome_is_overworld`.
- **Vanilla `OverworldBiomeBuilder` Tables & Selector**:
  - `OVERWORLD_OCEANS_DEEP`, `OVERWORLD_OCEANS_SHALLOW`, `OVERWORLD_MIDDLE_BIOMES`, `OVERWORLD_MIDDLE_BIOMES_VARIANT`, `OVERWORLD_PLATEAU_BIOMES`, `OVERWORLD_PLATEAU_BIOMES_VARIANT` (incl. `BIOME_PALE_GARDEN` at `T2, H4`), and `OVERWORLD_SHATTERED_BIOMES`.
  - `select_overworld_biome_climate(target: ClimateTarget) -> u8` covering underground cave biomes (`deep_dark`, `dripstone_caves`, `lush_caves`), off-coast (`mushroom_fields`, deep/shallow oceans), and full PV-slice inland routing (`valleys`, `low_slice`, `mid_slice`, `high_slice`, `peaks`).

No files outside `src/world/worldgen/biome*` and `docs/work/VP-WG03.md` were modified.

---

## 3. Verification & Cross-WP Integration Needs

1. **Build & Static Checks (Prime Orchestrator Gate)**:
   - Run `goose build` and `tools/cli/check_deps.py` to confirm `src/world/worldgen/biome.goose` compiles cleanly with zero symbol collisions or import cycles.
2. **Java 26.3 Oracle Verification**:
   - Extract exact Java `26.3` `OverworldBiomeBuilder` parameter slots for `minecraft:dappled_forest` (`8`) and `minecraft:sulfur_caves` (`54`) from `server-26.3.jar` and patch them into `src/world/worldgen/biome.goose`.
   - Add deterministic unit tests in `tests/test_area03_worldgen.goose` verifying `biome_peaks_and_valleys`, all 5 temperature / 5 humidity / 7 erosion spans, and `select_overworld_biome_climate` across ocean, mushroom fields, river, swamp, peaks, plateau (`pale_garden`, `cherry_grove`), and underground cave (`deep_dark`, `lush_caves`, `dripstone_caves`) vectors.
3. **Handoff to WG09 (`src/world/terrain/noise.goose`, `overworld.goose`, `dimensions_nether.goose`)**:
   - Replace the 9-biome `pick_biome` heuristic in `src/world/terrain/noise.goose:97-106` with `worldgen::select_overworld_biome_climate` and 3D quart-level `depth` sampling in `overworld.goose:346-348`.
   - Remove the non-Vanilla `[-32..31]` `BIOME_NETHER_WASTES` origin clamp in `dimensions_nether.goose:53-55` once Nether 3D `NormalNoise` climate sampling is wired.
