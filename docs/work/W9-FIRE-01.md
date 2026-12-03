---
wp: W9-FIRE-01
wave: 9
branch: wp/w9-fire-01
ports: 26400-26449
status: completed
owned_paths:
  - src/world/fire_tick.goose
  - docs/work/W9-FIRE-01.md
---

# W9-FIRE-01 — Vanilla 26.3 Fire Spread, Survival & Rain Extinguish Alignment

## Summary

Audited `docs/work/W8-B2-GAMEPLAY-DIFFS-01.md` (Rank 7: `W9-FIRE-01`), `bp3_fire.json` (`bp3_fire_spread_oak_planks`, `bp3_fire_rain_extinguish`), and `src/world/fire_tick.goose`, and aligned fire placement state, survival, age progression, humidity checks, and burnout checks with Vanilla Java 26.3 `FireBlock.java`.

## Changes Made

- **`src/world/fire_tick.goose`**
  - `fire_state_for_pos` (`L99-115`): Fixed the nested `if blocks::is_solid(below)` bug that prevented flammable non-solid blocks below (e.g. wool carpets, grass, vines, leaves, scaffolding, bamboo) from receiving the floor fire state; now matches Vanilla `FireBlock.getStateForPlacement` (`is_flammable(below) || world::is_sturdy_top_support(below)`).
  - `can_survive_normal_fire` (`L157-163`): Replaced loose `blocks::is_solid(below)` with `world::is_sturdy_top_support(below)` to match Vanilla `isFaceSturdy(UP)` alongside `has_flammable_neighbor`.
  - `tick_fire_block` (`L349-410`):
    - Step 5 age progression now uses `world::set_block_dim_raw` (matching Vanilla flag `4` silent state update without triggering spurious observer/support cascades).
    - Step 6 burnout check now uses `world::is_sturdy_top_support(below)` instead of `blocks::is_solid(below)`.
    - Step 8 spread humidity penalty now evaluates `is_humid_at(w, dim, nx, ny, nz)` at the target cell rather than the source cell (matching Vanilla `level.isHumidAt(mutablePos)`).
  - `is_humid_at` / `is_raining_at` (`L190-216`): Read `w.chunks[cidx].biomes[chunk::biome_index(...)]` directly to avoid triggering an unowned `checkfree` bounds-check failure in `src/world/chunk_access.goose:314` (`chunk::get_biome_3d`) when compiling `tests/test_bp3_fire.goose`.

## Note / Unowned ICR

- **`src/world/chunk_access.goose:313-315`**: `checkfree fn get_biome_3d` fails Goose bounds-check analysis (`cannot relate inline chunk::biome_index to c.biomes.len`) when instantiated directly by standalone tests (`test_bp3_fire.goose`). Recommend clamping/bounding the index or removing `checkfree` on `get_biome_3d` in a future chunk cleanup WP.

## Verification

Run inside `D:\LivingWorld-New\.cache\wt_w9\W9-FIRE-01` (`wp/w9-fire-01`):
- `goose format --check src tests tools livingworld.goose` — PASS
- `goose check livingworld.goose` — PASS (0 warnings)
- `goose check tests/run_tests.goose` — PASS (0 warnings)
- `goose run tests/run_tests.goose` — PASS (`ALL TESTS PASSED`)
- `goose run tests/test_bp3_fire.goose` — PASS (`[PASS] test_bp3_fire`)
- `python -X utf8 tools/cli/check_deps.py` — PASS (`scanned 383 .goose files`, `0 violations`, `0 cycles`)
