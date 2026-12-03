---
wp: W9-CROPS-01
wave: 9
branch: wp/w9-crops-01
worktree: D:\LivingWorld-New\.cache\wt_w9\W9-CROPS-01
ports: 26250-26299
owned_paths:
  - src/world/randomticks/growth_crops.goose
  - docs/work/W9-CROPS-01.md
status: completed
---

# W9-CROPS-01 — Farmland Hydration/Drying & Crop/Stem Growth Parity (`growth_crops.goose`)

- **Work Package:** `W9-CROPS-01` | **Branch:** `wp/w9-crops-01`
- **Source Triage:** `docs/work/W8-B2-GAMEPLAY-DIFFS-01.md` (Rank 4) & `D:\LivingWorld-New\.cache\w7_cov_b\gameplay_suite.json`

## 1. Root-Cause Audit & Changes (Owned Paths Only)

### `src/world/randomticks/growth_crops.goose`
1. **Vanilla `FarmBlock.canSurvive` solid-above exception (`is_farmland_solid_blocker`, `tick_farmland`):**
   - Previously, `tick_farmland` turned farmland to `minecraft:dirt` whenever `blocks::is_solid(above)` was true.
   - Added `is_farmland_solid_blocker(id)` matching Vanilla Java `26.3` `FarmBlock.canSurvive` (`!above.isSolid() || above instanceof FenceGateBlock || above instanceof MovingPistonBlock`), so `*_fence_gate` and `minecraft:moving_piston` above farmland no longer revert farmland to dirt.
2. **Vanilla `BlockTags.MAINTAINS_FARMLAND` completeness (`is_farmland_maintaining_crop`):**
   - Added missing `minecraft:torchflower` and `minecraft:pitcher_plant` so dry farmland (`moisture=0`) beneath mature torchflowers or pitcher plants does not prematurely revert to dirt.
3. **Vanilla `StemBlock` fruit-spawn soil conversion (`tick_crop`):**
   - When a mature `melon_stem` or `pumpkin_stem` (`age=7`) spawns a `melon` or `pumpkin` onto adjacent `farmland`, immediately call `turn_farmland_to_dirt(w, tx, y - 1, tz)` rather than waiting for a subsequent farmland random tick.
4. **Audited Vanilla `26.3` Formulas (Verified 1:1):**
   - `farmland_moisture` (`blocks::FARMLAND` `6875..6882` = `moisture=0..7`), `crop_growth_speed` (`1.0` base + `3x3` farmland `+1.0` dry / `+3.0` hydrated, `/4` non-center, `/2` cross/diagonal same-crop penalty), `crop_growth_bound` (`(int)(25.0 / f) + 1`), `BeetrootBlock` `1/3` skip, light gate `>= 9`, and `trample_farmland` (`fall_distance > 0.5`).
   - **Note on `gameplay_suite.json` `#29` (`bp4_farmland_hydration_and_drying`) 92× `NONE -> dirt` diffs:** Direct inspection of `gameplay_suite.json` showed those 92 `y=-61` `dirt` (`10`) updates occurred around `(10, -61, 14)` where leftover `bp2` water covered superflat `grass_block` (`9`), causing grass-to-dirt decay when `bp4` raised `random_tick_speed` to `300` (addressed by `W9-ISO-01`/`W9-ISO-02`).

## 2. Verification Gate Results

All 6 required verification gates passed with **0 errors and 0 warnings**:

| Gate | Command | Result |
| :--- | :--- | :---: |
| 1. Format | `goose format --check src tests tools livingworld.goose` | **PASS** |
| 2. Check server | `goose check livingworld.goose` | **PASS** |
| 3. Check tests | `goose check tests/run_tests.goose` | **PASS** |
| 4. Full unit suite | `goose run tests/run_tests.goose` (`=== ALL TESTS PASSED ===`) | **PASS** |
| 5. Crops suite | `goose run tests/test_bp4_bp5_crops.goose` (`=== BP4+BP5 ALL TESTS PASSED ===`) | **PASS** |
| 6. DAG check | `python -X utf8 tools/cli/check_deps.py` (`383` files, `2186` edges, `0` violations/cycles) | **PASS** |
