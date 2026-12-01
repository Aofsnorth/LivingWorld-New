# WG3 — Caves, Carvers & Aquifers (Java 26.3 Parity)

- **Squad:** Squad 2: Worldgen Parity (`wp/s2-worldgen-parity`)
- **Oracle:** Official Minecraft Java Edition `26.3` (`server-26.3.jar`, Data Pack `121.0`)

## 1. Changes
- **`src/world/worldgen/carver.goose`**: Implemented exact Java 26.3 `WorldgenRandom` seed derivation (`wg_set_decoration_seed`, `wg_set_feature_seed`, `wg_set_large_feature_seed`, `wg_set_large_feature_with_salt`), `CARVER_LAVA_LEVEL = -54`, `CARVER_NEIGHBOR_RADIUS = 8`, exact `carver_replacement_state` (`lava` at `y <= -54`, `cave_air` underground, `air` sky-exposed — addressing the #1 `5,310` `cave_air` vs `air` delta in `docs/WORLDGEN_PARITY_REPORT.md`), and `NoiseBasedAquifer` fluid status/selection helpers (`AquiferFluidStatus`, `aquifer_default_fluid`, `aquifer_select_block`).
- **`tests/test_area03_worldgen.goose`**: Added `test_wg3_carver_aquifer_oracle()`.

## 2. Oracle Evidence
- Verified bit-exact against `.cache/mc-26.3/versions/26.3/server-26.3.jar`:
  - `setDecorationSeed(12345, -32, 64)` = `2469711792436889625`, `nextLong()` = `-2239378010094321724`
  - `setFeatureSeed(dec, 3, 6)` -> `nextLong()` = `-6538161038548666547`
  - `setLargeFeatureSeed(12345, -5, 17)` -> `nextLong()` = `6647239115709423072`
  - `setLargeFeatureWithSalt(12345, -5, 17, 10387312)` -> `nextLong()` = `-2323217908473214130`

## 3. Open Blockers / ICRs
- Upstream `steel_bridge.dll` emits `minecraft:air` instead of `minecraft:cave_air` inside carved underground caverns (`5,310` blocks in `docs/WORLDGEN_PARITY_REPORT.md`); closing live Overworld chunks to 0 diffs requires either upstream SteelMC Rust fix or pure-Goose Overworld carver integration.
