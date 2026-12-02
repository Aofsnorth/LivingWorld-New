# W7-ICR-08 — Pure-Goose `abandoned_camp` Physical Placement (`WP-WG-ABANDONED-CAMP-FALLBACK`)

- **Work Package:** `W7-ICR-08`
- **Date (UTC):** `2026-12-02`
- **Baseline Commit:** `da7fa18` (`main`)
- **Worktree / Branch:** `D:\LivingWorld-New\.cache\wt_w7\W7-ICR-08` / `wp/w7-icr-08`
- **Isolated `GOOSE_HOME`:** `D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-08\goose_home`
- **Owned Paths Modified:**
  - `src/world/terrain/structures_overworld.goose` (new, `200` lines, `<= 2000` CI cap)
  - `tests/test_area03_worldgen.goose` (extended `test_abandoned_camp_locator()` with physical placement, biome palette, non-camp no-op, and chunk-order invariance assertions)
  - `docs/work/W7-ICR-08.md` (this report + ICRs for unowned wiring/index files)

---

## 1. Implementation Summary (`WP-WG-ABANDONED-CAMP-FALLBACK`)

Implemented deterministic single-chunk pure-Goose `abandoned_camp` physical block placement in `src/world/terrain/structures_overworld.goose` (`namespace terrain;`), matching the specification in `docs/work/W6-WG-VERIFY-01.md` (§2.3 & §3 Option A):

- **Region & Chunk Dispatch (`is_abandoned_camp_chunk`, `decorate_abandoned_camp`):**
  - Computes `rx = worldgen::floor_div_i32(cx, ABANDONED_CAMP_SPACING)` and `rz = worldgen::floor_div_i32(cz, ABANDONED_CAMP_SPACING)` (`ABANDONED_CAMP_SPACING = 37`).
  - Queries `abandoned_camp_in_region(seed, rx, rz)` and returns immediately unless `loc.found && loc.chunk_x == cx && loc.chunk_z == cz`.
  - Derives deterministic orientation (`rot in 0..3`) and camp variant (`variant in 0..1`) via `worldgen::legacy_from_seed` + `worldgen::wg_set_large_feature_with_salt(..., ABANDONED_CAMP_SALT as i32)`.
- **Zero-Alloc, Zero-Hardcoding & Chunk-Order Invariance:**
  - Uses only fixed-size stack locals (`CampPalette`, scalar coordinates); `0` heap/data-stack allocations and `0` recursion (`C:\Dev\Goose\docs\tutorial.md` §18 compliant).
  - Resolves all camp blocks via `blocks::*` constants or `blocks::id_by_name(...)` (`minecraft:campfire`, `minecraft:barrel`, `blocks::CHEST`, `blocks::STRAW_BED`, `blocks::CRAFTING_TABLE`, `blocks::COBBLESTONE`, `blocks::TORCH`, and biome-appropriate `poplar`/`spruce`/`oak` logs, planks, fences, wool, and cushions).
  - Writes strictly inside `lx = 3..12, lz = 3..12` (bounded `10×10` leveled pad with solid dirt foundation down to natural terrain, central cobblestone hearth + `campfire` at `(8, base_y + 1, 8)`, log/cushion seating, `4×4` pitched wool tent canopy with fence posts, `straw_bed`, and `chest`, plus supply `barrel`s, `crafting_table`, and torch post). Zero neighbor-chunk coupling preserves 100% forward/reverse chunk-order invariance.

---

## 2. Verification Results

All checks executed from `D:\LivingWorld-New\.cache\wt_w7\W7-ICR-08` with isolated `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-08\goose_home`:

| Gate / Check | Command | Result |
| :--- | :--- | :--- |
| Area 03 Worldgen Suite | `goose run tests/test_area03_worldgen.goose` | **PASS** (`exit 0`, `[PASS] test_area03_worldgen`) |
| Goose Gate 1 (Format) | `goose format --check src tests tools livingworld.goose` | **PASS** (`exit 0`, 0 errors / 0 warnings) |
| Goose Gate 2 (Main Check) | `goose check livingworld.goose` | **PASS** (`exit 0`, 0 errors / 0 warnings) |
| Goose Gate 3 (Test Check) | `goose check tests/run_tests.goose` | **PASS** (`exit 0`, 0 errors / 0 warnings) |
| Goose Gate 4 (Full Tests) | `goose run tests/run_tests.goose` | **PASS** (`exit 0`, `=== ALL TESTS PASSED ===`) |
| Goose Gate 5 (Release Build) | `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-08\livingworld.exe livingworld.goose` | **PASS** (`6,379,520` bytes produced) |
| DAG / Layer Guardrail | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`383` `.goose` files, `2178` edges, `0` violations, `0` cycles) |
| Module Index Check | `python -X utf8 tools/codegen/gen_indexes.py --check` | **DRIFT (Expected — ICR below)** (`generated_module_index.json` is unowned) |

---

## 3. Interface Change Requests (ICRs) for Unowned Files

Per W7-ICR-08 path ownership rules, **zero unowned files were modified**. The following three follow-up edits are required in a wiring/integration WP (or merge-queue post-step) to hook `decorate_abandoned_camp` into the Overworld fallback pipeline and resync the module index:

1. **ICR-1 — `src/world/terrain.goose` (Re-export submodule):**
   - Add `import world.terrain.structures_overworld;` alongside `import world.terrain.overworld;` so callers importing `world.terrain` automatically see `terrain::decorate_abandoned_camp` and `terrain::is_abandoned_camp_chunk`.
2. **ICR-2 — `src/world/terrain/overworld.goose` (Hook fallback pipeline):**
   - Add `import world.terrain.structures_overworld;` to the imports of `src/world/terrain/overworld.goose`.
   - Call `decorate_abandoned_camp(c, seed, cx, cz);` inside `generate_overworld_fallback(c, seed, cx, cz)` immediately before `let _ = worldgen::recompute_chunk_leaf_distances(c, SEA_LEVEL, 150);` (`src/world/terrain/overworld.goose:266`).
   - Once wired, `tests/test_area03_worldgen.goose` can rely on `generate_overworld_fallback` directly without a separate `decorate_abandoned_camp` call (calling `decorate_abandoned_camp` is idempotent on the camp pad).
3. **ICR-3 — `tools/codegen/generated_module_index.json` (Regenerate index):**
   - Run `python -X utf8 tools/codegen/gen_indexes.py --write` to register the new module `src/world/terrain/structures_overworld.goose` and clear `gen_indexes.py --check`.
