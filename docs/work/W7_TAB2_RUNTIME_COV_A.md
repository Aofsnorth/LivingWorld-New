# Wave 7 Worker Tab #2 — Runtime Coverage Shard Group A (`W7-Tab2-Runtime-Cov-A`)

## 1. Provenance & Execution Environment
- **Baseline**: `main @ da7fa18` (zero edits to `src/*`)
- **Target**: Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`)
- **Candidate Binary (`livingworld.exe`) SHA-256**: `30bbb2182f78434215addfce2423f88dd38ffac675f508fe96d3e390ce49f520`
- **Official Java 26.3 Oracle SHA-1**: `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`
- **Hardware Throttle**: Serialized 1 live Java 26.3 oracle JVM at a time (`--oracle-memory 512M`), coordinated via MashPotato advisory lock (`w7_tab2_oracle_jvm.lock`).
- **Burst Pacing Flags**: `--command-delay 0.02 --burst-size 16 --burst-cooldown 0.15 --scenario-delay 0.10 --connect-retries 5 --capture-raw`

## 2. Paired Capture Shards (`.cache/w7_cov_a/*.json`)

| WP | Scenario Suite(s) | Output File | Ports | Scenarios | Size (bytes) | Socket Errors | Status |
|---|---|---|---|---:|---:|---:|---|
| W7-COV-A02 | `registry_cov_blocks_shard_0.json` | `blocks_shard_0.json` | 28100–28102 | 18 | 9,327,318 | 0 | Accepted |
| W7-COV-A03 | `registry_cov_blocks_shard_1.json` | `blocks_shard_1.json` | 28200–28202 | 18 | 8,752,663 | 0 | Accepted |
| W7-COV-A04 | `registry_cov_blocks_shard_2.json` | `blocks_shard_2.json` | 28300–28302 | 18 | 10,386,392 | 0 | Accepted |
| W7-COV-A05 | `registry_cov_blocks_shard_3.json` | `blocks_shard_3.json` | 28400–28402 | 18 | 9,741,418 | 0 | Accepted |
| W7-COV-A06 | `registry_cov_items_enchants_effects.json` | `items_enchants_effects.json` | 28500–28502 | 2 | 1,959,219 | 0 | Accepted |
| W7-COV-A07 | `registry_cov_items_loot_tables.json` | `items_loot_tables.json` | 28600–28602 | 8 | 4,395,067 | 0 | Accepted |
| W7-COV-A08 | `registry_cov_items_recipes.json` | `items_recipes.json` | 28700–28702 | 11 | 5,995,435 | 0 | Accepted |
| W7-COV-A09 | `core_scenarios.json`, `containers_crafting.json`, `enchant_anvil_brewing.json`, `cg1_cg10_containers_workstations.json` | `core_cg.json` | 28800–28802 | 25 | 8,413,872 | 0 | Accepted |
| **TOTAL** | **8 paired capture reports** | `.cache/w7_cov_a/*.json` | 28100–28802 | **118** | **58,971,384** | **0** | **8/8 Accepted** |

## 3. Provenance-Bound Runtime Coverage Aggregation (Shard Group A)

Aggregated via `coverage_report.py --runtime-binary livingworld.exe --runtime-report .cache/w7_cov_a/*.json` (using `runtime_coverage.py` with `wp/w7-cov-a01` @ `d811dc7`):

- **Accepted Reports / Executions**: **8 / 8** reports (**118 / 118** scenario executions accepted, **0 rejected**, **0 excluded**)
- **Strict Zero-Diff Executions**: **27 / 118** scenarios (`strict_window_differences == 0`)
- **Strict Parity Certified Entries**: `0` (paired observation counter only, per `runtime_coverage.py` contract)
- **Observed-on-Both Entries (Shard Group A)**: **982 / 46,955**

| Registry | Observed on Both | Total | Coverage % |
|---|---:|---:|---:|
| `block` | 131 | 1,286 | 10.19% |
| `block_state` | 531 | 35,723 | 1.49% |
| `item` | 130 | 1,658 | 7.84% |
| `entity_type` | 2 | 161 | 1.24% |
| `mob_effect` | 39 | 40 | 97.50% |
| `packet` | 37 | 260 | 14.23% |
| `command` | 49 | 94 | 52.13% |
| `recipe` | 50 | 2,042 | 2.45% |
| `advancement` | 13 | 1,866 | 0.70% |
| **TOTAL (Shard Group A)** | **982** | **46,955** | **2.09%** |

*(All other registries in Shard Group A had 0 paired observations; Shard Group B captures entities, sounds, particles, biomes, structures, potions, enchantments, and remaining block shards.)*

## 4. W7-COV-A01 Fixes & Critical W6-COV-01 Decoder Findings (`wp/w7-cov-a01` @ `d811dc7`)

When running unmodified `main @ da7fa18` `tools/difftest/runtime_coverage.py` against real Vanilla Java 26.3 captures, **118 / 118** executions were initially rejected (`0 / 46,955` observed) due to 3 wire-format bugs in W6-COV-01's new decoders:
1. **`minecraft:update_advancements`**: MC 26.3 `PositionedAdvancement` writes 8B `(x, y)` floats unconditionally (even when `has_display == 0`), causing 41+ `malformed update_advancements show_advancements trailer` rejections.
2. **`minecraft:recipe_book_add`**: `SlotDisplay` `dtype == 6` (`tag`) encodes a MC 26.3 `HolderSet` (`hs_len=0` + `TagKey` string) rather than a bare `vstr`, causing UTF-8 decode failures on Vanilla 26.3 recipes.
3. **`minecraft:block_entity_data`**: `kv_strings.get('LootTable', ()) + strings` raised `TypeError: can only concatenate tuple (not "list") to tuple` whenever a block entity lacked a `LootTable` key.

All 3 bugs plus **ICR-W6-COV-01-01** (`tools/difftest/test_runtime_coverage.py:239` updated to MC 26.3 53-byte `level_particles` layout + permanent unit tests for all 10 registry decoders) were fixed on branch `wp/w7-cov-a01` (`d811dc7`), passing **11 / 11** unit tests (`python -X utf8 tools/difftest/test_runtime_coverage.py -v`), and submitted to `merge_queue`.
