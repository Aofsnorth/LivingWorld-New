# VP-WG05 — Structure Placement & Jigsaw Parity Audit (`src/world/worldgen/structures.goose`)

**Agent:** WG05 (`VP-WG05`)  
**Owned paths:** `src/world/worldgen/structure*`, `src/world/worldgen/jigsaw*`, `docs/work/VP-WG05.md`  
**Vanilla Reference:** `.cache/mc-26.3/generated/data/minecraft/worldgen/structure_set/*.json` (Java 26.3 / Data Pack 121.0) and Vanilla `RandomSpreadStructurePlacement` / `StructurePlacement` / `ChunkGeneratorStructureState`.

---

## 1. Audit Findings

### 1.1 Structure Set Specs (`src/world/worldgen/structures.goose:36-136, 285-287`) — VERIFIED MATCH (21/21)
Audited all 21 official Java 26.3 JSON files in `.cache/mc-26.3/generated/data/minecraft/worldgen/structure_set/*.json` against `structures.goose`:
- **20 `random_spread` sets** (`abandoned_camp`, `ancient_cities`, `buried_treasures`, `desert_pyramids`, `end_cities`, `igloos`, `jungle_temples`, `mineshafts`, `nether_complexes`, `nether_fossils`, `ocean_monuments`, `ocean_ruins`, `pillager_outposts`, `ruined_portals`, `shipwrecks`, `swamp_huts`, `trail_ruins`, `trial_chambers`, `villages`, `woodland_mansions`): all `spacing`, `separation`, `spread_type`, `salt`, `frequency`, `freq_method`, and `nether_complexes` weights (`2:3` fortress/bastion at `:268-274`) match Vanilla Java 26.3 verbatim.
- **1 `concentric_rings` set** (`strongholds`): `distance=32`, `spread=3`, `count=128` (`:285-287`) match `strongholds.json` verbatim.
- `random_spread_potential_chunk` (`:149-171`), `has_structure_in_chunk_radius` (`:248-264`, Chebyshev exclusion zone), `is_valid_end_city_chunk` (`:277-281`, `> 1000` blocks), and `frequency_passes_legacy_type_{1,2,3}` (`:204-245`) match Vanilla math.

### 1.2 Verified Discrepancies Found & Fixed
1. **BUG — Stronghold concentric ring radius multiplier (`4.0` vs Vanilla `6.0`)** (`src/world/worldgen/structures.goose:268` prior -> `:302` fixed):
   - Prior formula used `(4.0 * STRONGHOLD_DISTANCE) + (4.0 * STRONGHOLD_DISTANCE * ring)`.
   - Vanilla Java `ChunkGeneratorStructureState.generateRingPositions` uses `(4 * distance + distance * ring * 6) + (random.nextDouble() - 0.5) * distance * 2.5`.
   - Impact: Rings 1–7 (125 of 128 strongholds) were placed at incorrect radii (e.g., Ring 1 at `256` chunks instead of `320`, Ring 7 at `1024` instead of `1472`).
2. **BUG — Stronghold chunk coordinate rounding (`floor` vs Java `Math.round`)** (`src/world/worldgen/structures.goose:270-271` prior -> `:304-305` fixed):
   - Prior code used `floor(cos(angle) * dist_chunks)` and `floor(sin(angle) * dist_chunks)`.
   - Vanilla Java uses `(int)Math.round(Math.cos(angle) * d)` and `(int)Math.round(Math.sin(angle) * d)` (`floor(x + 0.5)`).
3. **GAP — Missing `FREQ_DEFAULT` reducer and unified `frequency_passes` dispatcher** (`src/world/worldgen/structures.goose:16-19, 175-202` fixed):
   - `FREQ_DEFAULT = 0` was defined and used as default in `RandomSpreadSpec.freq_method`, but had no reducer function or dispatcher.
   - Added `frequency_passes_default(world_seed, cx, cz, salt, frequency)` matching Vanilla `StructurePlacement.probabilityReducer` (`setLargeFeatureWithSalt(seed, salt, cx, cz)` + `nextFloat() < frequency`) and unified `frequency_passes(world_seed, cx, cz, spec)`.

### 1.3 Jigsaw Assembly Audit (`src/world/worldgen/jigsaw*`)
- No `src/world/worldgen/jigsaw*.goose` files currently exist in the repository (`src/world/worldgen/structures.goose:325-351` provides `StructureBoundingBox`, `bbox_intersects`, `bbox_contains`, and `bbox_intersects_chunk` only).
- Full Vanilla Jigsaw template-pool / connector / rotation / depth-limited piece assembly (for Villages, Pillager Outposts, Bastion Remnants, Ancient Cities, Trail Ruins, Trial Chambers) is **not yet implemented** in `src/world/worldgen/` and remains a tracked architectural parity gap.

---

## 2. Fixes Applied (`src/world/worldgen/structures.goose`)
- Fixed `compute_stronghold_rings` (`:301-305`) to use `6.0 * STRONGHOLD_DISTANCE * ring` and `floor(... + 0.5) as i32` (exact Java `Math.round`).
- Added `frequency_passes_default` (`:175-188`) and `frequency_passes` (`:190-202`) covering all four `FrequencyReductionMethod` variants.

---

## 3. Verification

### Completed Static Verification
- `python tools/cli/check_deps.py` — **PASS** (`438` `.goose` files, `0` violations, `0` cycles).
- Verified all 21 `.cache/mc-26.3/generated/data/minecraft/worldgen/structure_set/*.json` files against `structures.goose`.

### Pending Build & Test Verification (Not Run per WP-WG05 Rules)
Because `goose build`, `goose run`, and `server.jar` are prohibited in WP-WG05, the Prime Orchestrator should run:
1. `goose build` + `tests/test_area03_worldgen.goose` (`test_wg6_wg7_wg8_structures_oracle`) and `tests/test_vanilla_parity.goose`.
2. Add an oracle-verified Stronghold ring vector assertion (seed `12345`, rings `0` and `1..7`) in `tests/test_area03_worldgen.goose` (outside WP-WG05 owned paths) against Java 26.3 `ChunkGeneratorStructureState`.
