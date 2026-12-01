# WG9 — Nether & The End Generation (Java 26.3 Parity)

- **Squad:** Squad 2: Worldgen Parity (`wp/s2-worldgen-parity`)
- **Oracle:** Official Minecraft Java Edition `26.3` (`server-26.3.jar`, Data Pack `121.0`)

## 1. Changes
- **`src/world/worldgen/nether_end.goose`**:
  - Implemented exact Java 26.3 `EndSpikeFeature.getSpikesForLevel(seed)` (`end_spikes_for_seed`: 10 obsidian pillars with `LegacyRandom` seed derivation + Fisher-Yates shuffle on `0..9`, exact `center_x`, `center_z`, `radius`, `height`, `guarded` iron-bar cages).
  - Implemented exact Java 26.3 `SimplexNoise` (`simplex_from_legacy`, `simplex_sample_2d` with `xo/yo` offset and 12-gradient `% 12` table for End Island density after `consumeCount(17292)`).
  - Implemented exact Nether bedrock floor (`y=0..4`) / roof (`y=123..127`) vertical gradient (`nether_bedrock_probability`) and lava sea `y=31` defaults (`nether_default_block_for_y`).
- **`tests/test_area03_worldgen.goose`**: Added `test_wg9_nether_end_oracle()`.

## 2. Oracle Evidence
- **End Obsidian Pillars (`EndSpikeFeature.getSpikesForLevel`)**: 10/10 pillars bit-exact vs `.cache/mc-26.3/versions/26.3/server-26.3.jar` on seeds `12345` (`[0]=(42,0,r=4,h=97,g=false)`, `[1]=(33,24,r=5,h=103,g=false)`, `[6]=(-34,-25,r=2,h=79,g=true)`, `[9]=(33,-25,r=2,h=82,g=true)`) and `42`.
- **End `SimplexNoise` (`consumeCount 17292`)**: Bit-exact IEEE-754 float32 match against Java 26.3 `SimplexNoise.get(x, y)` (`-0.36370048`, `0.15050946`, `0.43036598` — **0 diffs**).

## 3. Open Blockers / ICRs
- Upstream `steel_bridge.dll` exposes Overworld only (`has_native_nether_end() == false`, documented in `docs/BLOCKERS.md`). Full chunk-level Nether/End replacement of synthetic terrain in `src/world/terrain/dimensions.goose` can now build directly on `worldgen::{climate,nether_end,structures,noise,density}`.
