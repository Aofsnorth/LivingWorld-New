# W6-WG-VERIFY-01 — Worldgen Verification (`main @ c0cff80`) & `abandoned_camp` Placement ICR

- **Subagent:** `W6-WG-VERIFY-01`
- **Date (UTC):** `2026-12-01`
- **Baseline Commit:** `c0cff8088a8de8d2cf29adeeb64f754bc8a4d894` (`c0cff80`)
- **Worktree / Branch:** `D:\LivingWorld-New\.cache\wt_active\W6-WG-VERIFY-01` / `wp/w6-wg-verify-01`
- **Isolated `GOOSE_HOME`:** `D:\LivingWorld-New\.cache\tmp\lw\W6-WG-VERIFY-01\goose_home`
- **Owned Path:** `docs/work/W6-WG-VERIFY-01.md` (docs-only; zero source edits)

---

## 1. Worldgen Test & Static Gate Verification on `c0cff80`

### 1.1 Exact Command Outputs

1. **Primary Area 03 Worldgen Suite (isolated `GOOSE_HOME`):**
   ```text
   GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W6-WG-VERIFY-01\goose_home
   goose run tests/test_area03_worldgen.goose
   ```
   - **Exit Code:** `0` (`12,132 ms`)
   - **Stdout:**
     ```text
     [PASS] test_area03_worldgen (all Area 03 worldgen/biome/dimension checks passed)
     ```
   - **Stderr:**
     ```text
     building the package lw's C
     ```

2. **Format, Typecheck & DAG Gates (isolated `GOOSE_HOME`):**
   ```text
   CMD: goose format --check src tests tools livingworld.goose -> RC: 0
   CMD: goose check livingworld.goose                          -> RC: 0
   CMD: goose check tests/run_tests.goose                      -> RC: 0
   CMD: goose check tests/test_area03_worldgen.goose           -> RC: 0
   CMD: python -X utf8 tools/cli/check_deps.py                 -> RC: 0
        LivingWorld DAG Check: scanned 382 .goose files (2164 internal import edges)
        PASS: 0 layer/edition/lw.build violations, 0 import cycles.
   ```

### 1.2 Pass/Fail Summary (`tests/test_area03_worldgen.goose`)

- **Total Test Functions Executed:** **`18 / 18` PASS, `0` FAIL** (`tests/test_area03_worldgen.goose:22-41`).
- **100×100 Multi-Dimension Oracle (`test_java263_100x100_multi_dimension_oracle`, lines `991–1123`):**
  - Verified **`0 diffs`** against official Java `26.3` `server-26.3.jar` across `100` seeds × `100` chunks per dimension (`30,000` seed×chunk points + `1,000` End obsidian pillars) on all **8 / 8** FNV-1a oracle domains:
    - `h_rng == 12665174042056048224` (`Xoroshiro128++` + `LegacyRandom`)
    - `h_carver == 2722313934470071483` (`WorldgenRandom` decoration/feature/large-feature seeds)
    - `h_ow_struct == 6607649036816765646` (7 Overworld `structure_set`s incl. `abandoned_camp`)
    - `h_ne_struct == 7545279437969472926` (`nether_complexes`, `nether_fossils`)
    - `h_en_struct == 11483666288537133173` (`end_cities`)
    - `h_en_spikes == 12274175116035757693` (`EndSpikeFeature`, 10 pillars × 100 seeds)
    - `h_en_simplex == 421150257115439634` (End island `SimplexNoise`)
    - `h_climate == 2890715542166465923` (Nether 5-biome `Climate` quantization & fitness)
- **Chunk-Order Invariance & MC 26.3 Wiring (`test_multi_order_chunk_invariance_and_mc263_wiring`, lines `1127–1185`):**
  - **PASS**: Bit-exact forward vs. reverse chunk-order invariance (`worldgen::hash_chunk_contents`) across all 3 dimensions (`generate_overworld_fallback`, `dimension::generate_nether`, `dimension::generate_end`).
  - **PASS**: `terrain::abandoned_camp_in_region`, `terrain::nether_fortress_in_region`, and `terrain::end_city_in_region` match `worldgen::random_spread_potential_chunk` bit-for-bit; `21 / 21` structure sets and `legacy_type_2` / `legacy_type_3` frequency checks pass.
- **Remaining 16 Area 03 Tests:** All **PASS** (`rng`, `noise`, `spline`, `density`, `climate`, `carver/aquifer`, `features/leaves`, `structures`, `nether_end`, `mc263_content`, `pipeline/bedrock`, `overworld_biomes_and_determinism`, `abandoned_camp_locator`, `nether_invariants_and_biomes`, `end_invariants_pillars_and_outer_islands`, `portal_scaling_and_dimension_specs`).

---

## 2. `abandoned_camp` Pure-Goose Physical Placement Inspection

### 2.1 Current Codebase Map (Exact Files, Line Counts & Line Ranges)

All worldgen/terrain modules are far below the **2,000-line CI cap**:

| File | Lines | Headroom | `abandoned_camp` / Worldgen Role & Exact Line Ranges |
| :--- | :---: | :---: | :--- |
| `src/world/terrain.goose` | `7` | `1,993` | Facade re-exporting `biomes`, `noise`, `overworld`, `dimensions`. |
| `src/world/terrain/biomes.goose` | `96` | `1,904` | Lines `79–82`: `ABANDONED_CAMP_SPACING=37`, `SEPARATION=8`, `SALT=91231127`; lines `84–91`: `struct StructureLocation`. |
| `src/world/terrain/noise.goose` | `218` | `1,782` | Lines `97–106`: `pick_biome()` (emits 9 biomes; only **3 of 18** camp biomes reachable: `DAPPLED_FOREST`, `FOREST`, `TAIGA`); lines `137–150`: `abandoned_camp_in_region`; lines `154–188`: `locate_nearest_abandoned_camp`. |
| `src/world/terrain/overworld.goose` | `298` | `1,702` | Lines `162–272`: `generate_overworld_fallback` (terrain, caves, ores, trees, shrubs, leaf distances, section compaction, heightmap — **no structure pass**); lines `274–298`: `generate_overworld` (SteelMC FFI + fallback). |
| `src/world/terrain/dimensions.goose` | `237` | `1,763` | Line `228`: Pass 4 `decorate_nether_fortress(...)` pattern reference. |
| `src/world/terrain/dimensions_nether.goose` | `381` | `1,619` | Lines `59–70`: `nether_fortress_in_region`; lines `240–375`: `decorate_nether_fortress` (multi-chunk deterministic structure clipped to current `(cx, cz)`). |
| `src/world/terrain/dimensions_end.goose` | `366` | `1,634` | Lines `17–28`: `end_city_in_region`; lines `64–190` & `357–359`: `place_end_city_tower` (anchor-chunk deterministic structure). |
| `src/world/worldgen/structures.goose` | `259` | `1,741` | Lines `36–38`: `spec_abandoned_camp()`; lines `137–153`: `random_spread_potential_chunk` + `floor_div_i32`. |
| `src/world/worldgen/mc263_content.goose` | `66` | `1,934` | Lines `12–44`: `MC263_ABANDONED_CAMP_VARIANT_COUNT=18`, `ABANDONED_CAMP_BIOMES: u8[18]`, `is_abandoned_camp_biome`. |
| `src/world/worldgen/pipeline.goose` | `171` | `1,829` | Lines `10–21`: 12 `ChunkStatus` stages (`STATUS_EMPTY..STATUS_FULL`); lines `111–127`: `hash_chunk_contents`. |
| `src/world/chunk_sections.goose` | `253` | `1,747` | Lines `39–52`: `struct Chunk` (sparse pooled `block_secs`, `light_secs`, `heightmap`, `motion_blocking`, `biomes`; **no container block-entity list**). |
| `src/world/chunk_access.goose` | `362` | `1,638` | `block_index`, `set_block_idx`, `get_block_idx`, `recompute_heightmap`. |
| `src/world/world/chunks.goose` | `166` | `1,834` | Lines `53–84`: `ensure_chunk_dim` dispatches `terrain::generate_overworld` -> `relight_chunk_3x3` -> `schedule_initial_chunk_springs`. |

### 2.2 Official Java `26.3` (`server-26.3.jar`) Asset Scope

Read-only ZIP inspection of `.cache/mc-26.3/versions/26.3/server-26.3.jar` confirms `abandoned_camp` consists of **447** entries:
- `1` structure set (`data/minecraft/worldgen/structure_set/abandoned_camp.json`: `spacing=37`, `separation=8`, `salt=91231127`, 18 equal-weight biome structures).
- `18` Jigsaw structure definitions (`type: "minecraft:jigsaw"`, `size: 2`, `max_distance_from_center: 80`, `project_start_to_heightmap: "WORLD_SURFACE_WG"`, `terrain_adaptation: "beard_thin"`, `use_expansion_hack: true`, `step: "surface_structures"`).
- `57` template pool JSONs (`camp/`, `tent/`, `trees/`).
- `297` `.nbt` structure templates (`519,155` bytes total).
- `3` loot tables (`barrels/abandoned_camp_barrel`, `chests/abandoned_camp_common_chest`, `chests/abandoned_camp_secret_chest`).
- `27` biome tags (`tags/worldgen/biome/has_structure/abandoned_camp_*.json`).

### 2.3 Verdict & Constraints Analysis

**Verdict: YES — split cleanly into two distinct scopes:**
1. **Immediate Follow-Up WP (`WP-WG-ABANDONED-CAMP-FALLBACK`, low-risk, self-contained):** Add deterministic pure-Goose procedural `abandoned_camp` physical block placement to `generate_overworld_fallback`, matching the existing `decorate_nether_fortress` / `place_end_city_tower` architecture.
2. **Future Architectural ICR (`ICR-WG-JIGSAW-LOADER`, multi-subsystem):** Required only if full 1:1 vanilla Jigsaw `.nbt` assembly (`297` templates, `57` pools, `beard_thin` terrain adaptation, cross-chunk bounding boxes, and container `LootTable` seeding) is desired in pure-Goose (note: primary Overworld already uses `steel_bridge.dll`).

**Hard Constraints Verified:**
- **2,000-Line Cap:** Adding a new submodule `src/world/terrain/structures_overworld.goose` (~160–240 lines) keeps every file in `src/world/terrain/` under `400` lines. Adding a new `.goose` file requires updating `src/world/terrain.goose` and regenerating `tools/codegen/generated_module_index.json` (`python -X utf8 tools/codegen/gen_indexes.py`).
- **Goose Memory Model & `tutorial.md` §18 Limitations:**
  - No `malloc`/`free`, no GC, no closures, no dynamic dispatch, and **no recursive functions retaining growable arrays across recursive calls**.
  - A single-chunk procedural camp builder writes directly into `chunk::Chunk&` via `chunk::set_block_idx` using only fixed-size stack locals (`0` heap/data-stack growth, `0` recursion), running **before** `chunk::compact_block_sections(c)` and `chunk::recompute_heightmap(c)` (`src/world/terrain/overworld.goose:268-269`).
  - A full Jigsaw loader (if pursued later) MUST avoid recursive template expansion with growable state — use an iterative fixed-capacity stack worklist (e.g. `JigsawPiece[64]`) and codegen'd static C/Goose template tables rather than runtime NBT file IO.
- **Chunk-Order Invariance (`forward == reverse == shuffled`):**
  - Computing `rx = worldgen::floor_div_i32(cx, ABANDONED_CAMP_SPACING)` and `rz = worldgen::floor_div_i32(cz, ABANDONED_CAMP_SPACING)`, calling `abandoned_camp_in_region(seed, rx, rz)`, and placing the camp strictly inside `(loc.chunk_x, loc.chunk_z)` (`lx in 2..13`, `lz in 2..13`) when `loc.found && loc.chunk_x == cx && loc.chunk_z == cz` guarantees **100% chunk-order invariance** with zero neighbor-chunk coupling.
  - Existing `test_java263_100x100_multi_dimension_oracle` hashes worldgen primitives (unaffected); `test_multi_order_chunk_invariance_and_mc263_wiring` compares forward vs. reverse hashes (remains 100% invariant).
- **DAG & Zero-Hardcoding (`check_deps.py`):**
  - `src/world/terrain/*` may import `gameplay.blocks` (already imported by `overworld.goose`). All camp blocks (`campfire`, `chest`, `barrel`, `straw_bed`, `*_cushion`, `*_wool`, `*_log`, `*_planks`, `*_fence`, `crafting_table`) resolve via named `blocks::*` constants or `blocks::id_by_name(...)` (zero magic state IDs).
- **Synthetic Biome Coverage & Container Loot Gap:**
  - `terrain::pick_biome` (`src/world/terrain/noise.goose:97-106`) only generates 3 of the 18 `ABANDONED_CAMP_BIOMES` (`DAPPLED_FOREST`, `FOREST`, `TAIGA`). That is sufficient for `100/100` seed reachability (already verified in `W5-WG-VERIFY.md`), but the remaining 15 biome variants will not appear in pure-Goose fallback until `pick_biome` is expanded or replaced by multi-noise climate sampling.
  - `terrain::generate_overworld_fallback` only mutates `chunk::Chunk&` (blocks/biomes/heightmaps) and does not hold `container::Store&`. Therefore, placing `blocks::CHEST` / `barrel` / `campfire` blocks in `terrain` will create physical blocks (like `decorate_nether_fortress` and `place_end_city_tower`), while populating vanilla `abandoned_camp_*` loot tables requires a separate interface change (ICR below).

---

## 3. Concrete ICR / Follow-Up WP Design

### Option A (Recommended Next WP): `WP-WG-ABANDONED-CAMP-FALLBACK` (Pure-Goose Procedural Camp Placement)

- **Owned Paths:**
  - `src/world/terrain/structures_overworld.goose` (new, ~180 lines)
  - `src/world/terrain/overworld.goose` (hook 1 call before `recompute_chunk_leaf_distances` / `compact_block_sections` at lines `266–269`)
  - `src/world/terrain.goose` (add `import world.terrain.structures_overworld;`)
  - `tools/codegen/generated_module_index.json` (regenerated via `gen_indexes.py`)
  - `tests/test_area03_worldgen.goose` (add physical placement + chunk-order invariance assertions for `abandoned_camp`)
- **Design:**
  1. `decorate_abandoned_camp(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32)`:
     - Computes `rx = worldgen::floor_div_i32(cx, ABANDONED_CAMP_SPACING)`, `rz = worldgen::floor_div_i32(cz, ABANDONED_CAMP_SPACING)`.
     - Calls `let loc = abandoned_camp_in_region(seed, rx, rz);` and returns immediately unless `loc.found && loc.chunk_x == cx && loc.chunk_z == cz`.
     - Computes deterministic surface `base_y` at `(loc.block_x, loc.block_z)` (`fbm_height(seed, loc.block_x, loc.block_z)`), clamped to `[SEA_LEVEL + 1, chunk::MAX_Y - 12]`.
     - Selects biome-appropriate wood palette (`poplar_log`/`oak_planks` for `BIOME_DAPPLED_FOREST`, `spruce_log`/`spruce_planks` for `BIOME_TAIGA`, `oak_log`/`oak_planks` for `BIOME_FOREST` / default) via `blocks::id_by_name(...)`.
     - Clears trees/foliage and levels a bounded `10×10` pad (`lx=3..12, lz=3..12`) with dirt/grass foundation support down to solid ground (no floating pads), then places:
       - Central `campfire` at `(8, base_y + 1, 8)` surrounded by log seats / `*_cushion`.
       - A small `4×4` tent canopy (`*_wool`, fence posts, `blocks::STRAW_BED`).
       - `blocks::CHEST`, `barrel`, and `crafting_table` at deterministic positions derived from `worldgen::legacy_from_seed` (`wg_set_large_feature_with_salt(..., ABANDONED_CAMP_SALT)`).
  2. **Verification:**
     - `test_abandoned_camp_locator()` extended to generate the located chunk via `terrain::generate_overworld_fallback`, assert physical presence of `campfire`, `chest`, `barrel`, and `straw_bed`, and assert bit-exact `hash_chunk_contents` invariance across forward/reverse generation orders.
     - Run full 5-command Goose gate + `check_deps.py` + `gen_indexes.py --check`.

### Option B (Deferred Architectural ICR): `ICR-WG-JIGSAW-AND-LOOT-SEEDING`

Required only if pure-Goose must achieve **block-for-block vanilla `26.3` Jigsaw parity** and **populated structure chests**:
1. **Interface Change 1 (`src/world/chunk_sections.goose` + `src/world/world/chunks.goose`):** Add a fixed-capacity `PendingLootChest[8]` (or `StructureBlockEntity[16]`) metadata array on `Chunk` (or return a small stack struct from `terrain::generate_*`) so `world::ensure_chunk_dim` / `server` can register `container::Store` chests/barrels/campfires with `abandoned_camp_common_chest` / `abandoned_camp_secret_chest` / `abandoned_camp_barrel` loot tables without violating the `world -> gameplay` DAG.
2. **Interface Change 2 (`tools/codegen/` -> `src/native/data/`):** Offline-compile the `297` `abandoned_camp` `.nbt` templates and `57` template pools from `server-26.3.jar` into static C LUTs (keeping Goose zero-alloc and respecting `AGENTS.md` §4).
3. **Interface Change 3 (`src/world/worldgen/jigsaw.goose`):** Iterative (non-recursive) `JigsawPlacement` solver (`size=2`, `max_distance_from_center=80`) + `beard_thin` terrain blending, clipping multi-chunk piece bounding boxes to `(cx, cz)` to preserve chunk-order invariance.
