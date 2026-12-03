---
wp: W11-COPPER-DIFF-01
wave: 11
branch: wp/w11-copper-diff-01
ports: 29740-29759
baseline_head: f9bc873
status: done
owned_paths:
  - tools/difftest/scenarios/bp6_env_randomticks.json
  - tools/difftest/scenarios/bp8_pistons.json
  - docs/work/W11-COPPER-DIFF-01.md
---

# W11-COPPER-DIFF-01 — R3 (`bp6_copper_oxidation`) & R4 (`bp8_oracle_warmup`) Diff Elimination

- **Worktree / Branch**: `D:\LivingWorld-New\.cache\wt_w11\W11-COPPER-DIFF-01` / `wp/w11-copper-diff-01` (base `f9bc873`)
- **Candidate Binary**: `livingworld.exe` (SHA-256 `550765a3d4ac2e9792ac8e444473ca8c536a7aa9dd3804131c6764e3243d2577`) — built cleanly for live verification and deleted prior to commit.
- **Oracle Provenance**: Official Minecraft Java Edition `26.3` (`Protocol 777`, `server.jar` SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, `seed=12345`, `minecraft:flat`, `-Xmx1G`).

## 1. Before vs. After Diff Counts (Live Java 26.3 Oracle)

| Bucket / Scenario | W10 Baseline | Local Repro Before | After Fix | Delta |
| :--- | ---: | ---: | ---: | ---: |
| **R3: `bp6_copper_oxidation_and_waxed_immunity` (`air -> NONE`)** | `51` | `51` (88 total w/ 37 R2 grass/dirt) | **`0`** (40 total, R2 grass/dirt only) | **`-51` (`-100%`)** |
| Collateral: `bp6_ice_and_snow_layer_melting` (flowing water) | — | `53` (122 total) | **`0`** (56 total, R2 grass/dirt only) | **`-53` (`-100%`)** |
| **R4: `bp8_oracle_warmup` (all diffs)** | `16` | `14` (`5 air->NONE`, `5 NONE->air`, `2 NONE->water`, `2 water->NONE`) | **`0`** (12/12 `bp7+bp8` PASS) | **`-16` vs W10 / `-14` repro (`-100%`)** |

## 2. Root Causes & Fixes

### R3 — `51 air -> NONE` diffs in `bp6_copper_oxidation_and_waxed_immunity`
- **Root Cause**: In `tools/difftest/scenarios/bp6_env_randomticks.json`, the immediately preceding scenario `bp6_ice_and_snow_layer_melting` enclosed `minecraft:ice` at `(4, -60, 20)` on four sides and the top (`stone` / `glowstone`), but did **not** place a solid floor block at `(4, -61, 20)`. When executed in the shared superflat world after `bp4_bp5_crops.json`, `bp4_farmland_hydration_and_drying` (`fill 4 -61 4 20 -60 20 minecraft:air`) and `bp5_sapling_and_copper_oxidation` (`fill 1 -61 21 26 -50 27 minecraft:air`) had already excavated the `y=-61` grass floor. When the ice melted into water at `(4, -60, 20)`, the water dropped through `(4, -61, 20)` and flooded 51+ cells across the excavated `y=-61` basin (`x=1..11, z=19..27`). Its teardown (`fill 3 -60 19 16 -59 21 minecraft:air`) only cleared `y=-60..-59`, leaving the `y=-61` flood to drain to `air` (`0`) during `bp6_copper_oxidation_and_waxed_immunity` (whose `pad=8` bounds cover `z=20..36, y=-68..-52`).
- **Fix (`tools/difftest/scenarios/bp6_env_randomticks.json`)**:
  - Added `setblock 4 -61 20 minecraft:stone` before placing `minecraft:ice` at `(4, -60, 20)` so melted water remains strictly contained in its 1x1x1 chamber.
  - Updated teardown to clear the water source first (`setblock 4 -60 20 minecraft:air`), then clear the walls (`fill 3 -60 19 16 -59 21 minecraft:air`), then remove the temporary floor (`setblock 4 -61 20 minecraft:air`).

### R4 — `16` residual diffs in `bp8_oracle_warmup`
- **Root Cause**: In `tools/difftest/scenarios/bp8_pistons.json`, `bp8_oracle_warmup` contains only `{"action": "wait", "seconds": 0.2}` with no block coordinates and no explicit `"bounds"` list. Consequently, `compute_scenario_bounds()` in `tools/difftest/difftest.py` returned `None`, disabling `--scope-scenario-bounds` filtering and comparing every ambient block update anywhere in the loaded world. In the sequential suite, the immediately preceding scenario `bp7_support.json` (`plants_cactus_sugarcane_snow_support`) places `minecraft:water` at `(41, 63, 4)` in mid-air (`y=63` over `y=-61` superflat ground) and ends after `0.4s`, so the falling water column at `(41, 38..53, 4)` was still descending and draining during `bp8_oracle_warmup`, producing the `air <-> NONE` and `water <-> NONE` diffs.
- **Fix (`tools/difftest/scenarios/bp8_pistons.json`)**:
  - Added explicit `"bounds": [8, 63, 18, 24, 67, 92]` matching the `bp8_pistons` test arena (`x=8..24, y=63..67, z=18..92`), so `bp8_oracle_warmup` still warms up the oracle/candidate connection and checks player vitals/windows/chunks plus its own arena while ignoring out-of-bounds falling water at `(41, y, 4)` from `bp7_support.json`.

## 3. Verification
- **R3 live Java 26.3 oracle run** (`bp4_bp5_crops.json` + `bp6_env_randomticks.json`, `--lw-port 29740 --vanilla-port 29742 --bedrock-port 29744 --scope-scenario-bounds`):
  - `bp6_copper_oxidation_and_waxed_immunity`: `51 -> 0` `air -> NONE` diffs (only stochastic R2 `grass_block <-> dirt` diffs remain).
  - `bp6_ice_and_snow_layer_melting`: `53 -> 0` flowing-water diffs (`122 -> 56` total diffs).
- **R4 live Java 26.3 oracle run** (`bp7_support.json` + `bp8_pistons.json`, `--lw-port 29752 --vanilla-port 29754 --bedrock-port 29756 --scope-scenario-bounds`):
  - `bp8_oracle_warmup`: `14 -> 0` diffs (`12 / 12` scenarios in `bp7_support.json` + `bp8_pistons.json` at `0` total diffs).
- **Schema & Repo Hygiene**: Verified valid JSON + driver-scenario schema on both modified files; no `.goose` files were modified; removed `livingworld.exe` and all temporary `.tmp_*` files prior to commit.
