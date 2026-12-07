# VP-QA02: Registry & Parity Coverage Report Audit (`MC 26.3 / Protocol 777`)

- **Agent**: QA02 (`sub_38`)
- **Date**: 2026-12-06
- **Scope**: Read-only audit of `docs/COVERAGE_REPORT.md` (47,178 lines), `docs/PARITY.md`, `.cache/mc-26.3/generated/reports/registries.json`, and `tools/difftest/gen_registry_scenarios.py`
- **Status**: Audit complete (no source/doc artifacts modified outside this report; no live oracle or build commands executed)

## 1. Executive Summary

`docs/COVERAGE_REPORT.md` headlines **`46,955 / 46,955 (100.00%)`** covered across 17 registries, and honestly notes on line 3: *"Static references only. A scenario/test reference is not evidence of oracle parity."* Breaking those static references down reveals that **`45,990 / 46,955` (`97.95%`) are covered *solely* by auto-generated `scenario:registry_*` files**, with only **`845` (`1.80%`)** referenced by unit tests (`test:`) and **`420` (`0.89%`)** referenced by non-generated functional difftest scenarios (`scenario:` excluding `registry_*`). Furthermore, **`88` of `95` static registries** in `.cache/mc-26.3/generated/reports/registries.json` are absent from `COVERAGE_REPORT.md`, and `docs/PARITY.md`'s auto-generated matrix still marks **`43,504` rows** as `Referenced (unverified)` (`0` strict parity certified).

## 2. Static Coverage Breakdown (`docs/COVERAGE_REPORT.md`)

Measured directly from the 40 scenario files and 51 Goose test files scanned in `docs/COVERAGE_REPORT.md`:

| Registry | Total | Unit Test (`test:`) | Functional Scenario | `registry_*` Generated Only | % Generated-Only |
|---|---:|---:|---:|---:|---:|
| `block` | 1,286 | 259 | 121 | 1,018 | 79.2% |
| `block_state` | 35,723 | 0 | 0 | 35,723 | 100.0% |
| `item` | 1,658 | 346 | 127 | 1,290 | 77.8% |
| `entity_type` | 161 | 41 | 21 | 111 | 68.9% |
| `enchantment` | 43 | 29 | 15 | 0 | 0.0% |
| `mob_effect` | 40 | 27 | 25 | 0 | 0.0% |
| `potion` | 46 | 7 | 18 | 26 | 56.5% |
| `biome` | 67 | 22 | 20 | 28 | 41.8% |
| `packet` | 260 | 55 | 39 | 194 | 74.6% |
| `command` | 94 | 59 | 25 | 32 | 34.0% |
| `damage_type` | 51 | 0 | 4 | 47 | 92.2% |
| `recipe` | 2,042 | 0 | 0 | 2,042 | 100.0% |
| `loot_table` | 1,447 | 0 | 0 | 1,447 | 100.0% |
| `advancement` | 1,866 | 0 | 0 | 1,866 | 100.0% |
| `structure` | 52 | 0 | 0 | 52 | 100.0% |
| `particle` | 128 | 0 | 1 | 127 | 99.2% |
| `sound` | 1,991 | 0 | 4 | 1,987 | 99.8% |
| **TOTAL** | **46,955** | **845** | **420** | **45,990** | **97.9%** |

*(Note: `unit_test` and `func_scen` overlap on some entries, so `unit_test + func_scen + reg_scen_only >= total`. Four exhaustive loop assertions are listed at `COVERAGE_REPORT.md:31-36` for `biome`, `block_states`, `enchantment`, and `item_count_assert`, which iterate tables rather than naming individual entries.)*

## 3. Verified Gaps & Discrepancies

### 3.1 Zero Per-Entry Unit Test Coverage on 8 of 17 Tracked Registries
- `block_state` (`35,723`), `recipe` (`2,042`), `sound` (`1,991`), `advancement` (`1,866`), `loot_table` (`1,447`), `particle` (`128`), `structure` (`52`), and `damage_type` (`51`) all report **`0` individual `test:` hits** in `COVERAGE_REPORT.md:13, 22-28`.
- **High-value behavioral gaps**:
  - `recipe` (`2,042`), `loot_table` (`1,447`), `advancement` (`1,866`), and `structure` (`52`) have **`0` functional scenario references** as well — 100.0% of their coverage comes from auto-generated registry shards (`registry_cov_*`).
  - `packet`: `194 / 260` (`74.6%`) are `registry_*`-only; `entity_type`: `111 / 161` (`68.9%`) are `registry_*`-only; `item`: `1,290 / 1,658` (`77.8%`) are `registry_*`-only; `block`: `1,018 / 1,286` (`79.2%`) are `registry_*`-only.
  - Only `enchantment` (`43/43`) and `mob_effect` (`40/40`) achieve `0.0%` generated-only reliance.

### 3.2 Static Registries Missing From `COVERAGE_REPORT.md` (`88 / 95`)
`.cache/mc-26.3/generated/reports/registries.json` contains **95 static registries (`7,053` total entries)** (plus datapack-driven registries such as `enchantment`, `biome`, `damage_type`, `recipe`, `loot_table`, `advancement`, `structure`). Only 7 of those 95 static registry keys appear directly in `COVERAGE_REPORT.md`. Notable **omitted** high-impact registries include:
- `minecraft:data_component_type` (`122` entries) — core to Java 26.3 item serialization
- `minecraft:memory_module_type` (`115` entries) — villager/mob Brain AI
- `minecraft:custom_stat` (`78` entries) — player statistics
- `minecraft:incoming_rpc_methods` (`69` entries) — Java 26.3 management JSON-RPC
- `minecraft:command_argument_type` (`62` entries) — Brigadier typed nodes
- `minecraft:game_event` (`61` entries) — sculk/vibration events
- `minecraft:game_rule` (`59` entries) — gamerule parity
- `minecraft:trigger_type` (`58` entries) — advancement criteria triggers
- `minecraft:worldgen/feature_type` (`58` entries) & `minecraft:worldgen/structure_piece` (`56` entries)
- `minecraft:environment_attribute` (`51` entries) — Java 26.3 environment attributes
- `minecraft:block_entity_type` (`49` entries) — block entity codecs & persistence

### 3.3 `docs/PARITY.md` Reconciliation & Stale Status Rows
- **Matrix vs checkpoint tension**: The Wave 18 header (`docs/PARITY.md:17`) summarizes high live paired runtime registry observation counts (`damage_type 51/51`, `structure 52/52`, `particle 128/128`, `potion 46/46`, `biome 67/67`, `sound 1,991/1,991`, `enchantment 43/43`, `item 1,657/1,658`, `command 92/94`, `mob_effect 39/40`, `block 1,249/1,286`, `advancement 1,866/1,866`, `entity_type 158/158`, `recipe 2,042/2,042`), while explicitly noting **`Strict parity certified count remains 0`**.
- Meanwhile, the generated table at `docs/PARITY.md:240` carries **`43,504` rows labeled `Referenced (unverified)`** without distinguishing `static-only`, `runtime-observed (smoke)`, `functional-behavior-tested`, and `strict-oracle-certified`.
- **Minor Goose test scan omission**: `COVERAGE_REPORT.md:5` scans **51** `tests/test_*.goose` files, whereas `tools/cli/run_ci.py` registers additional standalone suites (e.g. `test_area09_combat.goose`, `test_bedrock_subchunk_enc.goose`, `test_boss_summon_event.goose`, `test_cross_edition_coexistence_e2e.goose`, `test_parser_fuzz.goose`, `test_vitals_combat.goose`) not listed in `COVERAGE_REPORT.md:5` — indicating `COVERAGE_REPORT.md` has drifted behind newly added test files.
- **No Bedrock 26.66 (Protocol 2225) registry matrix**: `COVERAGE_REPORT.md` is strictly Java 26.3 / Protocol 777; Bedrock runtime IDs (`23,960` block RIDs, item registry, entity metadata keys, Protocol 2225 packets) have no counterpart coverage table.

## 4. Prioritized Recommendations

1. **P0 — Split headline coverage tiers**: Update `tools/difftest/coverage_report.py` so the summary table separates **(a) Static/Generated Reference**, **(b) Functional Scenario**, **(c) Unit Test**, and **(d) Strict Live Oracle Verified** instead of a single `100.00%` column dominated (`97.95%`) by generated `registry_*` files.
2. **P1 — Re-run coverage scan over all current test suites**: Include missing `tests/test_*.goose` files (such as `test_area09_combat.goose`, `test_vitals_combat.goose`, `test_boss_summon_event.goose`) and regenerate `docs/COVERAGE_REPORT.md`.
3. **P1 — Track omitted gameplay-critical Java 26.3 registries**: Add `data_component_type` (122), `block_entity_type` (49), `game_rule` (59), `game_event` (61), `command_argument_type` (62), `trigger_type` (58), `recipe_serializer` (22), and `environment_attribute` (51).
4. **P1 — Close the functional test gap on `recipe`, `loot_table`, `advancement`, `packet`, and `entity_type`**: Add behavioral tests/scenarios rather than name-only registry references, prioritizing unverified `packet` (`194`) and `entity_type` (`111`) entries.
5. **P2 — Add a Bedrock 26.66 (Protocol 2225) coverage matrix**: Mirror block RID round-trip, item RID, and packet encoder/decoder coverage alongside Java 777.

## 5. Verification Status

- Read-only audit; zero source files modified.
- `goose build` / `goose run` and live oracle scripts skipped per rules.
