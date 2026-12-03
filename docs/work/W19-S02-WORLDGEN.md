# Wave 19 Squad 2 — Worldgen Parity Report (`W19-S02`)

- **Branch / Worktree**: `wp/w19-s02-worldgen` (`D:\LivingWorld-New\.cache\wt_w19\W19-S02`)
- **Baseline HEAD**: `be4614cdf96b1e31347939e75b7985023fffec0f` (`main`)
- **Target**: Java Edition `26.3` (*Wilderness Bound*, Protocol `777`, Data Version `5023`, Data Pack `121.0`) raw block-state worldgen exactness
- **Owned Paths**: `src/world/{chunk*,dimension*,terrain*,terrain/**,worldgen/**}`, `tests/test_area03_worldgen.goose`, `docs/WORLDGEN_PARITY_REPORT.md`, `docs/work/W19-S02*.md`

---

## 1. Workstream Audit Summary (`W19-S02-A01..A10`)

| Slot | Focus | Status | Key Findings & Fixes |
| :--- | :--- | :--- | :--- |
| **A01** | Seed derivation, RNG algorithms, call ordering (`worldgen/rng.goose`) | **Verified (0 diffs)** | `mix_stafford13`, `upgrade_seed_to_128bit`, MD5 `seed_from_hash_of`, `XoroshiroRandomSource`, `LegacyRandomSource`, `WorldgenRandom` (`set_large_feature_seed`, `set_decoration_seed`, `set_feature_seed`, `set_large_feature_with_salt`) already match Java `26.3` `server-26.3.jar` bit-exact across 100×100 oracle checksums. |
| **A02** | Overworld NoiseRouter & terrain density (`worldgen/{density,noise,spline}.goose`) | **Enhanced + Tested** | Perlin/NormalNoise/CubicSpline match Java `26.3` bit-exact. Added missing `DF_RANGE_CHOICE = 21` (`df_range_choice` builder + `df_sample` evaluator) required by vanilla Overworld `final_density` / `sloped_cheese` routing. |
| **A03** | Overworld surface rules, aquifers, terrain transitions (`terrain/overworld.goose`) | **Fixed + Tested** | Fixed `generate_overworld_fallback` bedrock floor to exact 5-layer Java `26.3` gradient (`y=-64..-60`), added `y=0..7` stone-to-deepslate vertical transition gradient, and switched deepslate-band ores (`y < 0`) to `minecraft:deepslate_{diamond,gold,iron}_ore`. |
| **A04** | Caves, carvers, ores, underground features (`worldgen/{carver,features}.goose`) | **Enhanced + Tested** | Carver/aquifer/ore discard math verified bit-exact. Generalized `sample_triangle_height` with exact Java `26.3` `sample_trapezoid_height(r, min_y, max_y, plateau)` for plateaued ore distributions (iron/gold/lapis/redstone). |
| **A05** | Biome selection, vegetation, placed features (`worldgen/{climate,mc263_content}.goose`, `terrain/biomes.goose`) | **Enhanced + Tested** | 67-biome registry (`dappled_forest = 8`, `sulfur_caves = 54`) and 6D Climate R-tree fitness verified bit-exact. Added exact Java `26.3` `BiomeManager` 3D Voronoi biome zoom (`biome_lcg_next`, `biome_zoom_fiddle`, `biome_zoom_fiddled_dist`, `QuartPos`, `biome_zoom_quart_coord`). |
| **A06** | Structures, Jigsaw placement, bounding boxes (`worldgen/structures.goose`, `terrain/structures_overworld.goose`) | **Enhanced + Tested** | All 21/21 Java `26.3` `structure_set` specs and `random_spread_potential_chunk` + `legacy_type_2/3` frequency checks verified bit-exact. Added `StructureBoundingBox`, `bbox_intersects`, `bbox_contains`, and `bbox_intersects_chunk` for chunk-clipped Jigsaw placement. |
| **A07** | Nether terrain, biomes, structures, gen ordering (`terrain/dimensions.goose`, `terrain/dimensions_nether.goose`, `worldgen/nether_end.goose`) | **Fixed + Tested** | Fixed Nether bedrock floor (`y=1..4`) and roof (`y=123..126`) gradient bug in `dimensions.goose`: replaced `xoroshiro_next(prng) & 3` (which produced 0% bedrock at `y=4` and `y=123`) with `(xoroshiro_next(prng) % 5) as i32 >= dist_edge` (exact 100%/80%/60%/40%/20% gradient matching `worldgen::nether_bedrock_probability`). |
| **A08** | End terrain, islands, pillars, structures (`terrain/dimensions_end.goose`) | **Fixed + Tested** | Fixed 32-bit signed integer overflow in `wx * wx + wz * wz` (which wrapped negative when `|wx| >= 32768`, causing `NaN` distance and spurious exit portal / main-island geometry in outer End) by promoting to 64-bit `wx64 * wx64 + wz64 * wz64`. |
| **A09** | Chunk-order independence, negative coords, boundaries, async gen determinism (`terrain/async_gen.goose`, `worldgen/pipeline.goose`) | **Verified** | Pure-Goose Overworld/Nether/End verified `240/240 (100%)` bit-exact chunk-order invariant across forward/reverse/spiral/negative coordinates. SteelMC FFI is `4/4 (100%)` order-invariant with `LW_WORLDGEN_DETERMINISTIC=1`, and non-invariant (`0/18` rev, `1/18` shuf) in default streaming mode (`det=0`) due to cross-chunk decoration neighbor caching inside `steel_bridge.dll`. |
| **A10** | SteelMC bridge (`steel_bridge.dll`) ~0.28% mismatch diagnosis & pure-Goose wiring/replacement strategy | **Completed** | See Section 2 & Section 3 below. |

---

## 2. SteelMC Bridge (`steel_bridge.dll`) Residual ~0.28% Mismatch Diagnosis (A10)

### 2.1 Existing Evidence (`docs/WORLDGEN_PARITY_REPORT.md` & `docs/work/S2_WORLDGEN_CLOSURE.md`)
- **Live Wire-Protocol Diff** (`worldgen_diff.py`, 5 seeds `12345 42 1337 1 20260326` × 25 chunks = 125 chunks, 12,288,000 blocks):
  - Nov 29 baseline: **99.6938%** exact block-state match (`12,250,374 / 12,288,000`), **99.7370%** `cave_air`-normalized, **100.0000%** 3D biome match (`192,000 / 192,000`), `17/125` exact SHA-256 chunks.
  - Dec 1 `W5-WG-VERIFY` (`5cfecc3`): **99.6833%** exact block-state match (`12,249,081 / 12,288,000`), **99.7266%** `cave_air`-normalized, **100.0000%** 3D biome match, `15/125` exact SHA-256 chunks.
- **Root-Cause Breakdown of the 0.2771% Residual Delta**:
  1. **`cave_air` vs `air` (`5,310` blocks, `14.1%` of diffs)**: SteelMC's internal carver emits `minecraft:air` (`0`) where vanilla Java `26.3` emits `minecraft:cave_air` (`18650`).
  2. **Lush-Cave Surface/Feature Decoration (`4,502` blocks, `12.0%` of diffs)**: `moss_block` (`33712`) / `clay` (`8616`) vs `deepslate[axis=y]` (`33774`) differences in deep underground lush-cave patches (`deep(-64..-1)` accounts for `34.45%` of total diffs).
  3. **Surface Vegetation & Dark Oak Canopy (`6,026` blocks, `16.0%` of diffs)**: `dark_oak_log` (`158`) / `dark_oak_leaves[distance=1..3]` (`438`/`442`/`446`) (`4,855` diffs) + `short_grass` (`2363`, `1,171` diffs) from cross-chunk tree/foliage neighbor ordering inside `steel_bridge.dll`.
  4. **Opaque FFI Boundary**: `src/native/steel_bridge.dll` (PE64, `40,600,064` bytes, SHA-256 `98f59853942c2c242786a707814e01e65385df6cf7aab77ecba7af61b2883eef`) exposes only 4 C ABI functions (`steel_context_new`, `steel_generate_chunk`, `steel_context_free`, `steel_buffer_free`) and is Overworld-only (`has_native_nether_end() == false`). None of the ~0.28% residual mismatches can be patched from Goose while delegating chunk generation to the prebuilt DLL.

---

## 3. Pure-Goose Wiring & Replacement Strategy for Unwired Modules (A10)

Import audit of `src/world/worldgen/` shows **7 of 11 modules are already wired** into `src/world/terrain/`, while **4 modules remain test-only**:
- `src/world/worldgen/noise.goose` (Perlin / NormalNoise / BlendedNoise / SimplexNoise)
- `src/world/worldgen/spline.goose` (CubicSpline terrain shaper)
- `src/world/worldgen/density.goose` (DensityFunction DAG, now including `DF_RANGE_CHOICE`)
- `src/world/worldgen/pipeline.goose` (12-stage vanilla `ChunkStatus` scheduler & `hash_chunk_contents`)

### Phased Replacement Plan (No Big-Bang Regression)
1. **Phase 1 — Wire `worldgen/{noise,spline,density}.goose` into `terrain/overworld.goose` fallback**: Replace the coarse `hash3d` fallback in `generate_overworld_fallback` with the exact Java `26.3` `DensityGraph` (`initial_density_without_jaggedness`, `final_density`, `temperature`, `vegetation`, `continents`, `erosion`, `depth`, `ridges`) + `biome_zoom_quart_coord` so pure-Goose Overworld produces authentic Java `26.3` terrain & 3D biomes when `steel_bridge.dll` is absent.
2. **Phase 2 — Wire `worldgen/pipeline.goose` into `terrain/async_gen.goose`**: Adopt the 12-stage neighbor-radius `ChunkStatus` dependency graph (`EMPTY -> STRUCTURE_STARTS -> STRUCTURE_REFERENCES -> BIOMES -> NOISE -> SURFACE -> CARVERS -> FEATURES -> INITIALIZE_LIGHT -> LIGHT -> SPAWN -> FULL`) so cross-chunk tree/feature placement is 100% chunk-order independent without needing `LW_WORLDGEN_DETERMINISTIC=1` workarounds.
3. **Phase 3 — Close the ~0.28% Delta & Retire `steel_bridge.dll`**:
   - Emit `minecraft:cave_air` in `worldgen/carver.goose` (immediately recovers `14.1%` of residual diffs).
   - Port lush-cave `vegetation_patch` (`moss_block`/`clay`) and `dark_oak` 2×2 canopy rules with exact `WorldgenRandom` feature seeding (`+28.0%` of residual diffs).
   - Gate pure-Goose Overworld behind `LW_WORLDGEN_BACKEND=goose` until live `worldgen_diff.py` surpasses `99.95%` exact block-state parity and `100%` chunk-order invariance, then make pure-Goose the default and retire `steel_bridge.dll`.

---

## 4. Regression Tests & Verification Gates

Added `test_w19_s02_worldgen_parity_regressions()` to `tests/test_area03_worldgen.goose` validating:
- Nether 5-layer bedrock floor (`y=1..4`) and roof (`y=123..126`) gradients (non-zero bedrock at `y=4` and `y=123`).
- End far-coordinate 64-bit distance safety (`cx=2500, cz=0`, `wx >= 40000`, zero spurious exit portal/bedrock).
- Overworld fallback 5-layer bedrock floor (`y=-64..-60`), `y=0..7` deepslate transition, and `deepslate_*_ore` placement below `y=0`.
- `df_range_choice` boundary semantics (`[min_inclusive, max_exclusive)`).
- `sample_trapezoid_height` plateau & triangle bounds.
- `biome_zoom_quart_coord` 3D Voronoi determinism and negative-coordinate handling.
- `StructureBoundingBox` intersection, point containment, and chunk-overlap helpers.
