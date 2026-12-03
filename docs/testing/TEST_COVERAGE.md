# LivingWorld-New Test & Registry Coverage Summary (`D14` §22)

- **Baseline Commit:** `2d33fde` (`staging/w8-batch1`)
- **Last Verified:** `2026-12-03`
- **Authoritative Detailed Reports:** `docs/COVERAGE_REPORT.md`, `docs/PARITY.md`, `docs/work/W15-P01.md`, `docs/work/W15-P02.md`, `docs/work/W15-P03.md`, `docs/work/W15-P04.md`

## 1. Automated CI Suite Inventory (`tools/cli/run_ci.py`)

| Category | Count | Latest Verified Status |
| --- | ---: | --- |
| Goose Formatter & Static Checks (`format`, `check livingworld.goose`, `check tests/run_tests.goose`) | `3` | **PASS** (`c463b67` / `2d33fde`) |
| Integrated Goose Unit Suite (`tests/run_tests.goose`) | `19` modules | **19/19 PASS** (`=== ALL TESTS PASSED ===`) |
| Standalone Goose Test Suites (`STANDALONE_GOOSE_TESTS`) | `45` suites | Both pre-existing Wave 14 failures (`test_bedrock_subchunk_enc`, `test_bedrock_chunk_queue`) resolved in `c463b67`; full `59/59` `run_ci.py` confirmation queued post-soak |
| Python CLI & Tooling Unittests (`tools/cli`) | `32` tests | **32/32 PASS** |
| Architecture & Codegen Checks (`check_deps.py`, `gen_indexes.py --check`) | `2` checks | **PASS** (`395` files, `2,146` edges, `0` violations, `0` cycles; `459` indexed files) |

## 2. Live Java `26.3` Oracle & Registry Coverage (Wave 15 Evidence)

- **60-Scenario Gameplay Parity (`W15-P01`)**: `45/60` exact 0-diff PASS (`46/60` 0-block-diff); `259` total residual diffs (`255` RNG/timing: grass/dirt, ice-melt, fire, anvil/regen; `1` stray air packet; `1` deterministic `/effect clear @s` `SetHealth` diff now fixed in `2d33fde` awaiting live oracle re-check).
- **Live Paired Runtime Registry Sweep (`W15-P02`, `2,923 / 46,955` live paired observations)**:
  - `enchantment`: **`43/43` (100.00%, 0 diffs)**
  - `item`: **`1,657/1,658` (99.94%, only `minecraft:air` non-giveable)**
  - `command`: **`92/94` (97.87%, 0 diffs; LAN-only `publish`/`unpublish`)**
  - `mob_effect`: **`39/40` (97.50%; `instant_damage` + 1 `health_boost` clear diff now fixed in `2d33fde`)**
  - Incidental runtime coverage: `recipe` `1,025/2,042`, `advancement` `38/1,866`, `packet` `29/260`; `sound`, `entity_type`, `block` remain 100% static-verified with dedicated live runtime sweeps open.
- **Bedrock & Crossplay E2E (`W15-P04`)**: **`7/7` fixtures PASS** (`bedrock_stats` `1,100/1,100`, `bedrock_cooldown --boss` `v2.5.0`, `nethernet_smoke`, `bedrock_version` `5/5`, `bedrock_pack_lifecycle` `5/5`, `bedrock_hud_quarantine`, `crossplay_e2e`).
