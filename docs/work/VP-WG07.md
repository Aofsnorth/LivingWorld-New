# VP-WG07: Vanilla Java 26.3 The End Worldgen Audit & Implementation

- **Agent**: WG07 (`WP: VP-WG07`)
- **Owned Paths**: `src/world/worldgen/end*`, `docs/work/VP-WG07.md`
- **Target**: Vanilla Java `26.3` (Data Pack `121.0`) — End main island, obsidian pillars, outer islands, and gateway placement.

---

## 1. Audit Findings (File:Line Evidence)

Prior to VP-WG07, no `src/world/worldgen/end*.goose` module existed. End generation code was split across WG06 (`src/world/worldgen/nether_end.goose`), WG09 (`src/world/terrain/dimensions_end.goose`), and WG05 (`src/world/worldgen/structures.goose`).

### A. Main Island & Outer Islands (`EndIslandDensityFunction` & `TheEndBiomeSource`)
1. **Verified Parity**: `src/world/worldgen/nether_end.goose:61-137` implements 2D `SimplexNoise2D` (`simplex_from_legacy`, `simplex_sample_2d`) matching Java 26.3 after `consumeCount(17292)` (oracle-checked in `tests/test_area03_worldgen.goose:1022-1027`).
2. **Missing Primitive (Fixed in `end.goose`)**: `EndIslandDensityFunction.getHeightValue` / `compute` and `TheEndBiomeSource` erosion thresholds were absent from `src/world/worldgen/`.
3. **Discrepancy (WG09-owned `src/world/terrain/dimensions_end.goose:238-246`)**: Main island uses a hardcoded circular cutoff `dist <= 64.0` with synthetic `value_noise_2d(seed + 71, ...)` instead of Vanilla `EndIslandDensityFunction` (`100 - sqrt(x^2+z^2)*8`, clamped `[-100, 80]`, positive radius ~92–100 blocks).
4. **Discrepancy (WG09-owned `src/world/terrain/dimensions_end.goose:313-338`)**: Outer islands start at `dist > 1000.0` using synthetic `value_noise_2d(seed + 31337)` / `value_noise_3d(seed + 51923)` and arbitrary biome cutoffs (`0.76 / 0.68 / 0.60`), diverging from Vanilla `secX^2 + secZ^2 > 4096` (1024-block section-radius boundary) and `TheEndBiomeSource` thresholds (`> 0.25` Highlands, `>= -0.0625` Midlands, `< -0.21875` Small End Islands, else Barrens).

### B. Obsidian Pillars (`EndSpikeFeature`)
1. **Verified Parity**: `src/world/worldgen/nether_end.goose:25-58` (`end_spikes_for_seed`) is bit-exact with Vanilla Java 26.3 `EndSpikeFeature.SpikeCacheLoader.load(seed)` (10 pillars on radius `42.0`, `radius = 2 + sz / 3`, `height = 76 + sz * 3`, `guarded = (sz == 1 || sz == 2)`).
2. **Discrepancy (WG09-owned `src/world/terrain/dimensions_end.goose:253-260`)**:
   - **Radius off-by-one**: Checks `dx*dx + dz*dz <= rad*rad` instead of Vanilla `distToLowCornerSqr <= radius*radius + 1`.
   - **Height off-by-one**: Places `OBSIDIAN` for `py <= py_top` (`height`) and `BEDROCK` at `py_top + 1` instead of Vanilla `OBSIDIAN` for `0 <= y < height` and `BEDROCK` at `y == height` (crystal at `height + 1.0`).
   - **Truncated base**: Starts pillar at `py = bot` (~Y=32..54) instead of Vanilla `minY = 0`, and omits air-clearing for `y >= 66` inside the spike bounding box.
3. **Discrepancy (WG09-owned `src/world/terrain/dimensions_end.goose:262-276`)**: Iron-bars cage is placed at `py_top + 1 .. py_top + 4` (1 block too high) instead of Vanilla `height .. height + 3`, and omits `iron_bars` horizontal connection states.
4. **Comment Mismatch (WG09-owned `src/world/terrain/dimensions_end.goose:193`)**: Doc comment states `43-block radius circle`; Vanilla and `nether_end.goose:44-45` use `42.0`.

### C. Exit Portal Fountain (`EndPodiumFeature`)
1. **Discrepancy (WG09-owned `src/world/terrain/dimensions_end.goose:282-311`)**:
   - Hardcodes `portal_y = 65` and places active `end_portal` blocks during initial chunk generation; Vanilla `EndPodiumFeature` anchors to surface heightmap at `(0, y, 0)` and stays **inactive** (`AIR`) until the Ender Dragon is killed.
   - Uses `r2_64 <= 9` (radius 3) instead of Vanilla `PODIUM_RADIUS = 4` (`r2 <= 12`, rim `6 < r2 <= 12`), and does not clear air up to `dy = 32`.

### D. End Gateway Placement (`EndDragonFight` + `EndGatewayFeature`)
1. **Missing Subsystem (Fixed in `end.goose`)**: Neither `src/world/worldgen/` nor `src/world/terrain/dimensions_end.goose` implemented:
   - The 20-gateway main-island ring (`radius = 96.0`, `Y = 75`, shuffled via `LegacyRandom(world_seed)`).
   - The 3×5×3 `EndGatewayFeature` block layout (1 `end_gateway`, 12 `bedrock`, `AIR`).
   - Outer End `end_gateway_return` placed feature (`rarity_filter = 700` in `end_highlands`, `Y = surface_y + UniformInt(3, 9)`).
2. **Existing Structure Placement (WG05-owned `src/world/worldgen/structures.goose:96-98,247-251`)**: `spec_end_cities()` (`spacing=20, separation=11, triangular, salt=10387313`) matches Java 26.3 JSON; `is_valid_end_city_chunk` checks `bx^2 + bz^2 > 1000000` (1000-block distance, close to Vanilla's 1024-block biome boundary).

---

## 2. Fixes Made in Owned Paths

Created **`src/world/worldgen/end.goose`** (`namespace worldgen`) providing pure, deterministic Vanilla Java 26.3 End worldgen primitives:
- **Main & Outer Islands**: `end_island_simplex`, `end_island_height_value`, `end_island_density`, `end_is_main_island_section`, `end_select_biome`.
- **Obsidian Pillars**: `end_spike_contains_column` (`r^2 + 1`), `end_spike_block_at` (`minY = 0`, `OBSIDIAN < height`, `BEDROCK == height`, guarded cage `height..height+3`, air clear `>= 66`), `end_spike_crystal_pos`.
- **End Gateways**: `end_gateway_ring_order` (20-slot `LegacyRandom` Fisher-Yates shuffle), `end_gateway_ring_pos` (`radius = 96.0`, `Y = 75`), `end_gateway_block_at` (3×5×3 `EndGatewayFeature`), `end_outer_gateway_passes_rarity` (`1/700`), `end_outer_gateway_height` (`surface_y + 3..9`).
- **Exit Portal Podium**: `end_podium_block_at` (`r2 <= 12`, rim `6 < r2 <= 12`, inactive/active toggle, air clear `dy <= 32`).

No files outside `src/world/worldgen/end*` and `docs/work/VP-WG07.md` were modified.

---

## 3. Verification & Cross-WP Integration Needs

1. **Build & Unit Tests** (deferred to Prime Orchestrator — `goose build`/`goose run` prohibited in worker lanes):
   - Compile `src/world/worldgen/end.goose` under `goose build` and verify zero warnings/cycle errors (`tools/cli/check_deps.py`).
   - Add Java 26.3 oracle vectors in `tests/test_area03_worldgen.goose` comparing `end_island_height_value`, `end_select_biome`, `end_spike_block_at`, and `end_gateway_ring_order` / `end_gateway_ring_pos` across seeds `12345` and `42`.
2. **Handoff to WG09 (`src/world/terrain/dimensions_end.goose`)**:
   - Replace synthetic `value_noise_2d` main/outer island generation and `dist > 1000.0` check with `worldgen::end_island_simplex`, `worldgen::end_island_density`, and `worldgen::end_select_biome`.
   - Replace the off-by-one pillar/cage loop (`dimensions_end.goose:248-280`) with `worldgen::end_spike_block_at` (plus connected `iron_bars` states).
   - Replace hardcoded `portal_y = 65` active fountain (`dimensions_end.goose:282-311`) with heightmap-anchored `worldgen::end_podium_block_at(..., active=false)` and add outer End `end_gateway_return` placement.
3. **Handoff to MB07 (`src/entity/boss/dragon.goose`)**:
   - Wire `worldgen::end_gateway_ring_order` + `worldgen::end_gateway_ring_pos` + `worldgen::end_gateway_block_at` on Ender Dragon death, and align crystal spawn Y to `worldgen::end_spike_crystal_pos` (`height + 1.0`).
