# LivingWorld-New Live Worldgen Parity Diff Report (Java 26.3 / Protocol 777)

- **Generated (UTC):** 2026-11-29T01:45:25Z
- **Protocol:** Java 26.3 (Protocol `777`, live `LevelChunkWithLight` CB `0x2E` wire capture)
- **Oracle Server:** Official Vanilla Java `26.3` (`.cache\mc-26.3\server.jar`, `level-type=minecraft:normal`)
- **Candidate Server:** `livingworld.exe` (`world.type=overworld`, `steel_bridge.dll`)
- **Grid:** `5` seeds × `25` chunks (`cx, cz in -2..2`) = `125` compared chunks
- **Elapsed:** `110.80s`

## Reproduction Command

```bash
python tools/difftest/worldgen_diff.py --seeds 12345 42 1337 1 20260326 --radius 2 --lw-port 25831 --vanilla-port 25832 --md-out docs/WORLDGEN_PARITY_REPORT.md --json-out tmp_worldgen_parity.json
```

## Aggregate Parity Summary

| Metric | Value |
| :--- | ---: |
| Compared Chunks (`Vanilla ∩ LivingWorld`) | `125` / `125` |
| Exact SHA-256 Block-State Chunk Matches | `17` / `125` (`13.6000%`) |
| Block-State Agreement (exact, all 98,304 blocks/chunk) | `12,250,374` / `12,288,000` (`99.6938%`) |
| Block-State Agreement (`cave_air`/`void_air` normalized) | `12,255,684` / `12,288,000` (`99.7370%`) |
| 3D Biome Agreement (1,536 cells/chunk) | `192,000` / `192,000` (`100.0000%`) |
| `WORLD_SURFACE` Heightmap Exact Match | `94.2688%` (MAE `0.2575` blocks) |
| `MOTION_BLOCKING` Heightmap Exact Match | `94.4281%` (MAE `0.2610` blocks) |
| Section `non_air` Header Count Match | `93.0000%` |
| Section `fluid_count` Header Match | `98.0333%` |
| Wire Packet Decode Errors (Vanilla / LW) | `0` / `0` |

## Per-Seed Breakdown

| Seed | Chunks (V / LW / Common) | Exact Hash | Block Match % | Non-Air Match % | 3D Biome Match % | `WORLD_SURFACE` Match % | `MOTION_BLOCKING` Match % |
| ---: | :---: | :---: | ---: | ---: | ---: | ---: | ---: |
| `12345` | `25` / `25` / `25` | `0/25` | `99.5601%` | `98.8684%` | `100.0000%` | `100.0000%` | `100.0000%` |
| `42` | `25` / `25` / `25` | `0/25` | `99.3511%` | `98.1551%` | `100.0000%` | `71.4688%` | `72.2656%` |
| `1337` | `25` / `25` / `25` | `2/25` | `99.7032%` | `99.0814%` | `100.0000%` | `99.8750%` | `99.8750%` |
| `1` | `25` / `25` / `25` | `7/25` | `99.9119%` | `99.9271%` | `100.0000%` | `100.0000%` | `100.0000%` |
| `20260326` | `25` / `25` / `25` | `8/25` | `99.9427%` | `99.8025%` | `100.0000%` | `100.0000%` | `100.0000%` |

## Block-State Diff Distribution by Y-Band

| Y-Band | Differing Blocks | Share of Diffs |
| :--- | ---: | ---: |
| `deep(-64..-1)` | `12,963` | `34.45%` |
| `underground(0..59)` | `14,054` | `37.35%` |
| `surface(60..127)` | `10,609` | `28.20%` |
| `sky(128..319)` | `0` | `0.00%` |

## Top Block-State Differences (Vanilla 26.3 vs LivingWorld)

| Count | Vanilla 26.3 State | LivingWorld State |
| ---: | :--- | :--- |
| `5,310` | `minecraft:cave_air` (`18650`) | `minecraft:air` (`0`) |
| `1,296` | `minecraft:moss_block` (`33712`) | `minecraft:deepslate[axis=y]` (`33774`) |
| `1,225` | `minecraft:deepslate[axis=y]` (`33774`) | `minecraft:moss_block` (`33712`) |
| `1,031` | `minecraft:clay` (`8616`) | `minecraft:deepslate[axis=y]` (`33774`) |
| `950` | `minecraft:deepslate[axis=y]` (`33774`) | `minecraft:clay` (`8616`) |
| `931` | `minecraft:air` (`0`) | `minecraft:dark_oak_log[axis=y]` (`158`) |
| `857` | `minecraft:air` (`0`) | `minecraft:dark_oak_leaves[distance=2,persistent=false,waterlogged=false]` (`442`) |
| `719` | `minecraft:air` (`0`) | `minecraft:dark_oak_leaves[distance=3,persistent=false,waterlogged=false]` (`446`) |
| `622` | `minecraft:air` (`0`) | `minecraft:dark_oak_leaves[distance=1,persistent=false,waterlogged=false]` (`438`) |
| `610` | `minecraft:short_grass` (`2363`) | `minecraft:air` (`0`) |
| `561` | `minecraft:air` (`0`) | `minecraft:short_grass` (`2363`) |
| `532` | `minecraft:dark_oak_log[axis=y]` (`158`) | `minecraft:air` (`0`) |
| `523` | `minecraft:diorite` (`4`) | `minecraft:granite` (`2`) |
| `509` | `minecraft:dark_oak_leaves[distance=3,persistent=false,waterlogged=false]` (`446`) | `minecraft:dark_oak_leaves[distance=2,persistent=false,waterlogged=false]` (`442`) |
| `487` | `minecraft:dark_oak_leaves[distance=3,persistent=false,waterlogged=false]` (`446`) | `minecraft:air` (`0`) |

## 3D Biome Differences

Zero 3D biome differences across all compared chunks.

---

## 2026-12-01 — Squad 2 Worldgen Bit-Exact Closure (WG1–WG13 Wiring & 100×100 Multi-Dimension Oracle)

- **Branch:** `wp/s2-worldgen-closure`
- **Oracle:** Official Minecraft Java Edition `26.3` (`.cache/mc-26.3/versions/26.3/server-26.3.jar`, Protocol `777`, Data Version `5023`, Data Pack `121.0`) & Bedrock `26.66` (`1.26.66`, Protocol `2225`)
- **Pure-Goose Wiring Completed (`0` DAG cycles, `257` `.goose` files, `1,391` edges):**
  - Refactored `src/world/worldgen/{climate,carver,mc263_content,pipeline}.goose` to import `world.terrain.biomes` cleanly.
  - Completed **21 / 21 (100%)** official Java 26.3 `structure_set/*.json` specs in `src/world/worldgen/structures.goose` (added `ruined_portals`, `shipwrecks`, `ocean_ruins`, `nether_fossils`, `buried_treasures`, `mineshafts` + `legacy_type_2` / `legacy_type_3` frequency checks).
  - Wired `src/world/terrain/noise.goose` (`abandoned_camp_in_region` -> `worldgen::random_spread_potential_chunk` + `spec_abandoned_camp` `sp=37, sep=8, salt=91231127` + 18-biome `is_abandoned_camp_biome`).
  - Wired `src/world/terrain/overworld.goose` (`place_poplar_tree` -> `worldgen::select_poplar_variant`, `generate_overworld_fallback` -> `worldgen::carver_replacement_state` + 7-pass `worldgen::recompute_chunk_leaf_distances`).
  - Wired `src/world/terrain/dimensions.goose` (`nether_fortress_in_region` -> `spec_nether_complexes` `sp=27, sep=4, salt=30084232`, `end_city_in_region` -> `spec_end_cities` `sp=20, sep=11, triangular, salt=10387313` + `is_valid_end_city_chunk`, `pick_nether_biome` -> `worldgen::select_nether_biome_climate`, `generate_end` -> exact 10-pillar `worldgen::end_spikes_for_seed`).

### 100 Seeds × 100 Chunks Multi-Dimension Oracle Verification (`test_java263_100x100_multi_dimension_oracle`)

| Domain | Sample Size | Java 26.3 `server-26.3.jar` FNV-1a Hash | Pure-Goose Match |
| :--- | :--- | ---: | :---: |
| RNG (`Xoroshiro128++` + `LegacyRandom`) | `100` seeds × `100` draws (`20,000` calls) | `12665174042056048224` | **0 diffs** |
| Carvers & Decoration Seeds (`WorldgenRandom`) | `100` seeds × `100` chunks (`30,000` calls) | `2722313934470071483` | **0 diffs** |
| Overworld Structures (7 sets incl. `abandoned_camp`) | `100` seeds × `100` chunks (`70,000` calls) | `6607649036816765646` | **0 diffs** |
| Nether Structures (`nether_complexes`, `nether_fossils`) | `100` seeds × `100` chunks (`20,000` calls) | `7545279437969472926` | **0 diffs** |
| Nether 5-Biome `Climate` Quantization & Fitness | `100` seeds × `100` chunks (`10,000` pts) | `2890715542166465923` | **0 diffs** |
| End Structures (`end_cities`, triangular) | `100` seeds × `100` chunks (`10,000` calls) | `11483666288537133173` | **0 diffs** |
| End Obsidian Pillars (`EndSpikeFeature.getSpikesForLevel`) | `100` seeds × `10` pillars (`1,000` pillars) | `12274175116035757693` | **0 diffs** |
| End Island `SimplexNoise` (`consumeCount 17292`) | `100` seeds × `100` coords (`10,000` samples) | `421150257115439634` | **0 diffs** |

- **Chunk-Order Invariance (`test_multi_order_chunk_invariance_and_mc263_wiring`):** Forward vs reverse chunk generation order verified bit-exact (`worldgen::hash_chunk_contents`) across Overworld pure-Goose, Nether, and End (`0 diffs`).

### Upstream `src/native/steel_bridge.dll` FFI Boundary Audit

- **Binary:** `src/native/steel_bridge.dll` (PE64, `40,600,064` bytes, SHA-256 `98f59853942c2c242786a707814e01e65385df6cf7aab77ecba7af61b2883eef`).
- **Export Table (`13` PE exports):** `9` internal `aws_lc_0_46_0_jent_*` entropy symbols + exactly **`4` SteelMC C ABI exports**: `steel_context_new`, `steel_generate_chunk`, `steel_context_free`, `steel_buffer_free`.
- **Hard FFI Limits:**
  1. **Overworld-only:** No dimension parameter exists on `steel_context_new` or `steel_generate_chunk` (`has_native_nether_end() == false`).
  2. **Residual Overworld Delta (`0.2771%`):** Live wire chunks from the prebuilt Rust DLL still differ in `cave_air` vs `air`, `dark_oak_leaves` distance/persistent edge cases, and lush-cave/aquatic flora placement (`99.6938%`–`99.7229%` block match, `100.0000%` 3D biome match). Closing live Overworld chunk SHA-256 to `100%` requires either an upstream SteelMC Rust update or full pure-Goose Overworld NoiseRouter + Jigsaw template cutover.

---

## 2026-12-01 — Independent Clean-Checkout Verification (`W5-WG-VERIFY` @ `5cfecc3`)

- **Full Report:** `docs/work/W5-WG-VERIFY.md` (branch `wp/W5-WG-VERIFY`, baseline `5cfecc37ae9772e79d2affe782a7b65e03e1c25a`).
- **Live Wire-Protocol Overworld Diff Re-Run (`5` seeds × `25` chunks = `125` chunks, `worldgen_diff.py`):**
  - Compared chunks: `125 / 125` (`0 / 0` decode errors), **`100.0000%`** 3D biome agreement (`192,000 / 192,000`), **`99.6833%`** exact block agreement (`12,249,081 / 12,288,000`, `99.7266%` `cave_air`-normalized, `15 / 125` exact SHA-256 chunk matches, `WORLD_SURFACE` `94.8219%` MAE `0.2345`, `MOTION_BLOCKING` `95.0437%` MAE `0.2375`). Confirms the Nov 29 baseline within expected SteelMC streaming (`det=0`) variance.
- **Full-Chunk 100 Seeds × 100 Chunks Sweep (Pure-Goose):** `30,000` chunks (`10,000` Overworld fallback + `10,000` Nether + `10,000` End), `0` crashes, `30,000 / 30,000` valid biome/bedrock invariants, `600 / 600` determinism re-checks bit-exact.
- **Chunk-Order Invariance (Forward vs Reversed vs Shuffled):**
  - Pure-Goose Overworld/Nether/End: **`240 / 240` (`100%`)** bit-exact.
  - SteelMC FFI: **`4 / 4` (`100%`)** bit-exact with `LW_WORLDGEN_DETERMINISTIC=1` (`det=1`), but **`0 / 18` rev / `1 / 18` shuf** in default streaming mode (`det=0`).
- **26.3 Wilderness Bound Features:** `dappled_forest` (`341 / 10,000` chunks, `488,736` cells) and poplars (`13,419` `poplar_log`, `38,424` red / `35,413` orange / `38,421` yellow poplar leaves, `5,004` `red_shrub`) actively generate in pure-Goose Overworld; `abandoned_camp` locator/spec/18-biome allowlist verified `100 / 100` seeds (physical Jigsaw block placement is not implemented in `generate_overworld_fallback`).


