---
wp: W9-B2-BLOCKS-ISO-01
wave: 9
batch: 9B
branch: wp/w9-b2-blocks-iso-01
ports: 26750-26799
status: done
owned_paths:
  - tools/difftest/scenarios/registry_blocks_items.json
  - docs/work/W9-B2-BLOCKS-ISO-01.md
---

# W9-B2-BLOCKS-ISO-01 — Registry Blocks/Items Scenario Teardown Isolation (`ICR-5`)

- **Worktree / Branch**: `D:\LivingWorld-New\.cache\wt_w9\W9-B2-BLOCKS-ISO-01` / `wp/w9-b2-blocks-iso-01`
- **Reference**: `docs/work/W8-PARITY-BLOCKS-01.md` (`ICR-5`)
- **Status**: `done` — 100% of `24 / 24` `15_registries_blocks` scenarios isolated with `/fill ... minecraft:air` teardown; static registry coverage preserved at **46,955 / 46,955 (`100.00%`)**.

## 1. Changes Made

- **`tools/difftest/scenarios/registry_blocks_items.json`**:
  - Appended 3 final-step `/fill ... minecraft:air` teardown commands to all **24** `15_registries_blocks` scenarios (all 24 place blocks in `x=10..25, y=64..67, z=10` and include fluids, waterlogged corals/aquatic blocks, falling blocks, fire, or ticking plants):
    1. `fill 9 64 9 26 72 11 minecraft:air` (`486` blocks — clears placed grid `y=64..72`)
    2. `fill 9 -59 9 26 63 11 minecraft:air` (`6,642` blocks — clears vertical pour/fall column `y=-59..63`)
    3. `fill 2 -60 2 33 -60 18 minecraft:air` (`544` blocks — clears landed falling blocks and spreading water/lava on the `y=-60` superflat floor)
  - Each `/fill` stays well below `MAX_FILL_VOLUME = 32,768` (`7,672` blocks total per scenario).
  - Preserved 100% of existing `setblock` (`1,286` distinct blocks) and `give` (`1,658` distinct items) steps verbatim across all 53 scenarios (`24` block + `29` item scenarios), preventing fluid/falling-block bleed into later block scenarios and eliminating the `593` cross-scenario diffs in `15_registries_items`.

## 2. Validation Results (4 / 4 PASS)

| # | Check | Result | Output |
|---:|---|:---:|---|
| 1 | JSON & driver-scenario schema validation (`registry_blocks_items.json`) | **PASS** | `53` scenarios valid; `1,286` blocks & `1,658` items preserved verbatim |
| 2 | `python -X utf8 tools/difftest/coverage_report.py --reports-dir .cache/mc-26.3/generated/reports --data-dir .cache/mc-26.3/generated/data/minecraft --summary` | **PASS** | `TOTAL: 46955 / 46955 (100.00%)`, `0` uncovered |
| 3 | `python -X utf8 -m unittest discover -s tools/difftest -p "test_*.py"` | **PASS** | `Ran 44 tests in 0.224s — OK` |
| 4 | `python -X utf8 tools/cli/check_deps.py` | **PASS** | `383` `.goose` files, `2,186` edges, `0` violations, `0` cycles |
