# WG2 — Biomes & Multi-Noise Climate Sampling (Java 26.3 Parity)

- **Squad:** Squad 2: Worldgen Parity (`wp/s2-worldgen-parity`, stacked on `wp/s2-wg1-noise` @ `3974a2f`)
- **Oracle:** Official Minecraft Java Edition `26.3` (`server-26.3.jar`, Data Pack `121.0`)

## 1. Changes
- **`src/world/worldgen/climate.goose`**: Implemented exact Java 26.3 `Climate.quantizeCoord(f32)` (`10000.0F` scale), `Climate.unquantizeCoord`, `ClimateParam`, `ClimateTarget`, `ClimatePoint`, exact 6D squared-distance + offset `climate_fitness`, official Nether 5-biome multi-noise parameter table (`nether_wastes`, `soul_sand_valley`, `crimson_forest`, `warped_forest`, `basalt_deltas`), generic `select_biome_nearest`, and `is_valid_263_biome` (`0..66`, all 67 Java 26.3 biomes incl. `dappled_forest` #8 and `sulfur_caves` #54).
- **`tests/test_area03_worldgen.goose`**: Added `test_wg2_climate_oracle()`.

## 2. Oracle Evidence
- Extracted exact `Climate.quantizeCoord` (`1234`, `-5678`, `3750`) and `Climate.ParameterPoint.fitness` (`93885558`) directly from `.cache/mc-26.3/versions/26.3/server-26.3.jar`.
- Verified 0 diffs across quantization, fitness, Nether 5-biome climate points, and all 67 Java 26.3 biome IDs.
- Existing live Overworld 3D biome parity in `docs/WORLDGEN_PARITY_REPORT.md` remains `192,000 / 192,000` (`100.0000%`, 0 biome diffs across 5 seeds x 25 chunks).

## 3. Open Blockers / ICRs
- Full 100-seed x 100-chunk live Overworld biome/block sweep requires upstream `steel_bridge.dll` parity or full pure-Goose Overworld NoiseRouter cutover (tracked in `docs/BLOCKERS.md`).
