# W5-WG-VERIFY — Independent Clean-Checkout Worldgen Verification (`main @ 5cfecc3`)

- **Subagent:** `W5-WG-VERIFY` (`worldgen-verifier`)
- **Date (UTC):** `2026-12-01`
- **Baseline Commit:** `5cfecc37ae9772e79d2affe782a7b65e03e1c25a` (`5cfecc3`)
- **Worktree / Branch:** `.cache/worktrees/W5-WG-VERIFY` / `wp/W5-WG-VERIFY`
- **Build Artifact (uncommitted):** `.cache/tmp/W5-WG-VERIFY/livingworld.exe` (`5,816,320` bytes)
- **Exclusive Port Range Used:** `22601-22610` (within `22600-22699`)

---

## 1. Multi-Dimension 100 Seeds × 100 Chunks Clean-Checkout Sweep

Compiled and executed an independent native Goose verifier against the clean `5cfecc3` checkout covering **100 seeds × 100 chunks (`cx, cz in -5..4`) per dimension = 30,000 full chunks** (plus 200 determinism re-generation checks per dimension using `worldgen::hash_chunk_contents`):

| Dimension | Backend | Seeds × Chunks | Crashes | Non-Empty Chunks | Bedrock & Biome Invariants (`< 67`) | Determinism Re-Checks (FNV-1a) |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: |
| Overworld | Pure-Goose (`generate_overworld_fallback`) | `100 × 100` (`10,000`) | `0` | `10,000 / 10,000` | `10,000 / 10,000` | `200 / 200` (100%) |
| Nether | Pure-Goose (`dimension::generate_nether`) | `100 × 100` (`10,000`) | `0` | `10,000 / 10,000` | `10,000 / 10,000` | `200 / 200` (100%) |
| End | Pure-Goose (`dimension::generate_end`) | `100 × 100` (`10,000`) | `0` | `6,200 / 10,000`\* | `10,000 / 10,000` | `200 / 200` (100%) |
| **Total** | **Pure-Goose Multi-Dim** | **`30,000` chunks** | **`0`** | **`26,200 / 30,000`** | **`30,000 / 30,000`** | **`600 / 600` (100%)** |

\* In the End, chunks outside the central island radius within `-5..4` are expected void chunks; main island + obsidian pillars generate cleanly across all 100 seeds.

### Java 26.3 Oracle Parity Checks (`5cfecc3`)

1. **Pure-Goose 100×100 Worldgen Primitives Oracle (`tests/test_area03_worldgen.goose::test_java263_100x100_multi_dimension_oracle`):**
   - Verified `0 diffs` against official Java 26.3 `server-26.3.jar` FNV-1a hashes across all 8 domains (RNG, Carvers/Decoration Seeds, Overworld 7 structure sets incl. `abandoned_camp`, Nether structures, Nether 5-biome climate fitness, End cities, End 10 obsidian pillars, End island SimplexNoise).
2. **Live Wire-Protocol Overworld Diff (`tools/difftest/worldgen_diff.py` on `5cfecc3`):**
   - Command: `python tools/difftest/worldgen_diff.py --seeds 12345 42 1337 1 20260326 --radius 2 --lw-bin .cache/tmp/W5-WG-VERIFY/livingworld.exe --jar .cache/mc-26.3/server.jar --steel-dll src/native/steel_bridge.dll --lw-port 22601 --vanilla-port 22602`
   - Compared chunks: **`125 / 125`** (`0` Vanilla decode errors, `0` LivingWorld decode errors, `189.73s`).
   - Exact SHA-256 block-state chunk matches: **`15 / 125` (`12.0000%`)**.
   - Exact block-state agreement: **`12,249,081 / 12,288,000` (`99.6833%`)** (residual delta `0.3167%`).
   - `cave_air`/`void_air`-normalized block-state agreement: **`12,254,405 / 12,288,000` (`99.7266%`)** (residual delta `0.2734%`).
   - 3D Biome agreement: **`192,000 / 192,000` (`100.0000%`)** (`0` biome diffs across all 5 seeds).
   - Heightmaps: `WORLD_SURFACE` **`94.8219%`** (MAE `0.2345`), `MOTION_BLOCKING` **`95.0437%`** (MAE `0.2375`).
   - Section headers: `non_air` **`92.7333%`**, `fluid_count` **`97.9000%`**.
   - Top diffs remain upstream SteelMC DLL deltas: `cave_air` vs `air` (`5,324`), `deepslate` vs `moss_block` (`1,678` / `1,509`), `deepslate` vs `clay` (`936` / `934`).

---

## 2. Chunk-Order Invariance (Forward vs Reversed vs Shuffled)

| Target | Mode | Seeds × Chunks | Forward vs Reversed | Forward vs Shuffled | Verdict |
| :--- | :--- | :---: | :---: | :---: | :---: |
| Overworld (Pure-Goose) | `generate_overworld_fallback` | `5 × 16` (`80`) | `80 / 80` (`100%`) | `80 / 80` (`100%`) | **PASS** |
| Nether (Pure-Goose) | `dimension::generate_nether` | `5 × 16` (`80`) | `80 / 80` (`100%`) | `80 / 80` (`100%`) | **PASS** |
| End (Pure-Goose) | `dimension::generate_end` | `5 × 16` (`80`) | `80 / 80` (`100%`) | `80 / 80` (`100%`) | **PASS** |
| Overworld (SteelMC FFI) | `LW_WORLDGEN_DETERMINISTIC=1` (`det=1`) | `1 × 4` (`4`) | `4 / 4` (`100%`) | `4 / 4` (`100%`) | **PASS** |
| Overworld (SteelMC FFI) | Default streaming (`det=0`) | `2 × 9` (`18`) | `0 / 18` (`0%`) | `1 / 18` (`5.6%`) | **NOT INVARIANT** (known streaming halo order) |

**Key Finding:** Pure-Goose generation is 100% chunk-order invariant across all three dimensions (`240/240`). SteelMC native Overworld is 100% chunk-order invariant when `LW_WORLDGEN_DETERMINISTIC=1` (`det=1`), but **not** in default streaming mode (`det=0`), which also explains the small run-to-run exact-hash variance (`15/125` vs `17/125`) in `worldgen_diff.py`.

---

## 3. Java 26.3 ("Wilderness Bound") Feature Verification

| Feature | Registry / Metadata | Pure-Goose Overworld (`100×100` sweep) | SteelMC Native Overworld | Honest Status |
| :--- | :--- | :--- | :--- | :--- |
| `dappled_forest` biome | Canonical ID `8` (`BIOME_DAPPLED_FOREST`, `67` biomes total) | **`341 / 10,000` chunks** (`3.41%`), **`488,736` biome cells** | `100.0000%` 3D biome match vs Vanilla 26.3 (`0` hits in the 5 spawn-grid seeds) | **VERIFIED** |
| Poplars (`poplar_log`, `red/orange/yellow_poplar_leaves`, `red_shrub`) | All 5 canonical block IDs present (`!= AIR`) | **`13,419` `poplar_log`**, **`38,424` `red_poplar_leaves`**, **`35,413` `orange_poplar_leaves`**, **`38,421` `yellow_poplar_leaves`** (all leaf distances recomputed to `1..6`), **`5,004` `red_shrub`** | Present in 26.3 block palette (0 in 5 non-dappled spawn grids) | **VERIFIED** |
| `abandoned_camp` structure | `spec_abandoned_camp` (`sp=37, sep=8, salt=91231127`), 18-biome allowlist, explorer-map & villager markers | Locator **`100 / 100` seeds** found (`<= 128` chunks), `100/100` deterministic, `100/100` valid biome, `100/100` exact match with `random_spread_potential_chunk` | N/A in `generate_overworld_fallback` | **LOCATOR VERIFIED / NO PURE-GOOSE JIGSAW PLACEMENT** (physical block placement is not implemented in `generate_overworld_fallback`) |

---

## 4. `docs/WORLDGEN_PARITY_REPORT.md` Audit Verdict

**Verdict: ACCURATE WITH MINOR NUANCES (updated in `docs/WORLDGEN_PARITY_REPORT.md`).**

- **Verified Claims:**
  - `src/native/steel_bridge.dll` PE64 audit matches byte-for-byte: `40,600,064` bytes, SHA-256 `98f59853942c2c242786a707814e01e65385df6cf7aab77ecba7af61b2883eef`, `13` PE exports (`4` SteelMC C ABI exports + `9` `aws_lc` entropy symbols), Overworld-only (`has_native_nether_end() == false`).
  - Live Overworld wire-protocol parity matches the Nov 29 baseline within streaming variance (`99.6833%` vs `99.6938%` exact block match; `99.7266%` vs `99.7370%` `cave_air`-normalized; `100.0000%` 3D biome match).
  - Pure-Goose 100×100 oracle hashes in `test_area03_worldgen.goose` pass with `0 diffs`.
- **Clarifications Documented:**
  1. The `100×100` table in `WORLDGEN_PARITY_REPORT.md` covers worldgen *primitives* against `server-26.3.jar`; this report adds independent full-chunk `100×100` generation evidence (`30,000` chunks across Overworld, Nether, End).
  2. Chunk-order invariance is bit-exact for pure-Goose (all 3 dimensions) and SteelMC `det=1`, whereas SteelMC default streaming (`det=0`) is order-sensitive (`0/18` rev, `1/18` shuf).
  3. `abandoned_camp` is verified at the structure-set/locator/biome layer (`100/100` seeds), while physical Jigsaw block placement is not present in `generate_overworld_fallback`.
