# VER-COV-2 — Registry Coverage Closure: Items, Recipes, Loot Tables, Enchantments, Effects & Potions

- **Squad / Port Range:** Squad 9 (`28600-28699`)
- **Date (UTC):** `2026-11-30T23:46:30Z`
- **Oracle Source:** `.cache/mc-26.3/generated/{reports,data/minecraft}/` (Java 26.3 / Protocol 777)
- **Candidate Binary:** `livingworld.exe` (`4,896,768` B, SHA-256 `c520eb68c6f728cdc91b15e4c49c2294f0dd00b25496fce54c087abab80d6807`)

## 1. Static Scenario Reference Coverage (`coverage_report.py --require-scenarios`)

| Registry | Total Entries | Before (Scenarios) | After (Scenarios) | Coverage % | Scenarios Added |
| --- | ---: | ---: | ---: | ---: | --- |
| `item` | 1,658 | 1,658 | **1,658** | **100.00%** | Existing `registry_blocks_items.json` |
| `recipe` | 2,042 | 0 | **2,042** | **100.00%** | `registry_cov_items_recipes.json` (11 batches, `recipe give @s ...`) |
| `loot_table` | 1,447 | 0 | **1,447** | **100.00%** | `registry_cov_items_loot_tables.json` (8 batches, `loot give @s loot ...`) |
| `enchantment` | 43 | 16 | **43** | **100.00%** | `registry_cov_items_enchants_effects.json` (`enchant @s ... 1`) |
| `mob_effect` | 40 | 29 | **40** | **100.00%** | `registry_cov_items_enchants_effects.json` (`effect give @s ... 5 0`) |
| `potion` | 46 | 46 | **46** | **100.00%** | Existing `registry_potions_biomes_commands.json` |
| **VER-COV-2 Subtotal** | **5,276** | **1,749** | **5,276** | **100.00%** | **3 scenario suite files** |

## 2. Runtime Paired Oracle Observations (`runtime_coverage.py` — Strictly Separate!)

- Fresh live paired run (`player_effect_feedback.json` on `livingworld.exe` `c520eb68...` vs Java 26.3 `33680f5f...`) observed `minecraft:instant_health` (`mob_effect` 1/40) with matching `14.0 -> 18.0` HP and `update_mob_effect`/`remove_mob_effect` lifecycle, plus 4 strict raw window diffs.
- **Total paired runtime observations (current build):** `13 / 46,955` (`0` strict-parity certified).
- **Parity Verdict:** Static scenario mapping is 100% closed (`--require-scenarios` exit `0`), while runtime oracle parity remains open pending live execution of all 5,276 entries with raw packet capture.
