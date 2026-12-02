---
id: W8-B2-WORLDGEN-AUDIT-01
owner: worker
branch: wp/w8-b2-worldgen-audit-01
status: done
deps:
  - W5-WG-VERIFY
---

# W8-B2-WORLDGEN-AUDIT-01 — Worldgen Parity & `abandoned_camp` Fallback Audit

## 1. Test Execution Results
Ran inside `D:\LivingWorld-New\.cache\wt_w8_b2\W8-B2-WORLDGEN-AUDIT-01`:
- `goose run tests/test_area03_worldgen.goose` — **PASS** (`[PASS] test_area03_worldgen (all Area 03 worldgen/biome/dimension checks passed)`)
- `goose run tests/test_world.goose` — **N/A standalone** (`tests/test_world.goose` is a library module imported by `tests/run_tests.goose` without `import lw from "../src"` or `fn main()`); verified via `goose run tests/run_tests.goose` — **PASS** (`[PASS] test_world`, `=== ALL TESTS PASSED ===`)

## 2. Pure-Goose WG1–WG13 vs Upstream `steel_bridge.dll` Parity Summary
Source: `docs/WORLDGEN_PARITY_REPORT.md` and `src/world/{terrain,worldgen}/`.

### Pure-Goose WG1–WG13 Verified State (11 `worldgen/` + 7 `terrain/` modules)
- **100 Seeds × 100 Chunks Multi-Dimension Oracle (`server-26.3.jar`, Data Version `5023`, Data Pack `121.0`):** **0 diffs** across all 8 domains:
  - RNG (`Xoroshiro128++` + `LegacyRandom`, `20,000` calls)
  - Carvers & decoration seeds (`WorldgenRandom`, `30,000` calls)
  - Overworld structures (7 sets incl. `abandoned_camp`, `70,000` calls; **21/21** official Java 26.3 `structure_set/*.json` specs in `src/world/worldgen/structures.goose`)
  - Nether structures (`nether_complexes`, `nether_fossils`, `20,000` calls) & Nether 5-biome `Climate` (`10,000` pts)
  - End structures (`end_cities` triangular, `10,000` calls), End obsidian pillars (`1,000` pillars), and End island `SimplexNoise` (`10,000` samples)
- **Full-Chunk 100×100 Sweep (`W5-WG-VERIFY`):** `30,000` pure-Goose chunks (`10,000` Overworld fallback + `10,000` Nether + `10,000` End), `0` crashes, `30,000/30,000` biome/bedrock invariants valid, `600/600` determinism re-checks bit-exact, **`240/240` (`100%`)** chunk-order invariance (forward vs reversed vs shuffled).

### Upstream `src/native/steel_bridge.dll` FFI Boundary & ~0.28% Residual Delta
- **Binary:** PE64 (`40,600,064` B, SHA-256 `98f59853942c2c242786a707814e01e65385df6cf7aab77ecba7af61b2883eef`), 4 C ABI exports (`steel_context_new`, `steel_generate_chunk`, `steel_context_free`, `steel_buffer_free`) — Overworld-only (`has_native_nether_end() == false`).
- **Live Wire-Protocol Overworld Diff (`5` seeds × `25` chunks = `125` chunks, Java 26.3 Protocol `777`):**
  - **3D Biome Agreement:** **`100.0000%`** (`192,000 / 192,000`, 0 diffs)
  - **Block-State Agreement (exact):** **`99.6938%`** baseline (`12,250,374 / 12,288,000`, `17/125` exact SHA-256 chunks) / **`99.6833%`** clean-checkout `W5-WG-VERIFY` (`12,249,081 / 12,288,000`, `15/125` exact SHA-256 chunks)
  - **Block-State Agreement (`cave_air`/`void_air` normalized):** **`99.7370%`** baseline (`99.7266%` `W5-WG-VERIFY`) — **~0.28% (`0.2771%`–`0.3062%` exact / `0.2630%`–`0.2734%` normalized) residual delta** concentrated in `cave_air` vs `air`, `dark_oak_leaves` distance/persistent states, and lush-cave/aquatic flora (`moss_block`, `clay`, `short_grass`).
  - **Heightmaps:** `WORLD_SURFACE` `94.2688%`–`94.8219%` (MAE `0.2345`–`0.2575`), `MOTION_BLOCKING` `94.4281%`–`95.0437%` (MAE `0.2375`–`0.2610`).
  - **Chunk-Order Invariance:** `4/4` (`100%`) with `LW_WORLDGEN_DETERMINISTIC=1`, `0/18` rev / `1/18` shuf in default streaming mode (`det=0`).

## 3. `abandoned_camp` Fallback Wiring Verification
Verified cleanly wired end-to-end across `src/world/terrain/` and `src/world/worldgen/`:
- **Spec & Allowlist:** `src/world/worldgen/structures.goose:36-38` (`spec_abandoned_camp`: `spacing=37, separation=8, salt=91231127`), `src/world/worldgen/mc263_content.goose:16-44` (`ABANDONED_CAMP_BIOMES`, 18 canonical biomes + `is_abandoned_camp_biome`).
- **Region Locator:** `src/world/terrain/noise.goose:137-186` (`abandoned_camp_in_region`, `locate_nearest_abandoned_camp`) delegates to `worldgen::random_spread_potential_chunk` and `worldgen::is_abandoned_camp_biome`.
- **Physical Fallback Placement:** `src/world/terrain/structures_overworld.goose:105-200` (`is_abandoned_camp_chunk`, `decorate_abandoned_camp`) builds a deterministic single-chunk camp strictly within `lx=3..12, lz=3..12` (10×10 leveled pad with foundation, central cobblestone hearth + campfire, biome-paletted 4×4 tent canopy with `STRAW_BED` and `CHEST`, barrels, crafting table, torch post), preserving 100% chunk-order invariance.
- **Pipeline Hook:** Invoked directly at `src/world/terrain/overworld.goose:265` (`decorate_abandoned_camp(c, seed, cx, cz)`) inside `generate_overworld_fallback` immediately prior to `worldgen::recompute_chunk_leaf_distances`.

## 4. ICRs
None.
