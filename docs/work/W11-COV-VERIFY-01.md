---
wp: W11-COV-VERIFY-01
title: Post-Wave-10 Paired Runtime Coverage Verification (/place, /clone, /fillbiome, /enchant, potion/effects, Bedrock falling_block)
branch: wp/w11-cov-verify-01
wave: 11
ports: 29820-29839
status: complete
owned_paths:
  - docs/work/W11-COV-VERIFY-01.md
---

# W11-COV-VERIFY-01 — Post-Wave-10 Paired Runtime Coverage Verification

## 1. Build Provenance

- **Branch / Worktree**: `wp/w11-cov-verify-01` (`D:\LivingWorld-New\.cache\wt_w11\W11-COV-VERIFY-01`, HEAD `f9bc873`, includes all merged Wave 10 WPs: `W10-ADV-WIRE-01`, `W10-ENCH-POTION-CMD-01`, `W10-PLACE-CLONE-01`, `W10-PARTICLE-GEYSER-01`, `W10-BIOME-SOUND-WIRE-01`, `W10-POTION-SCEN-HYG-01`, `W10-BEDROCK-FALLING-01`, `W10-GAMEPLAY-REVERIFY-01`)
- **Candidate Binary**: `livingworld.exe` built cleanly via `goose build -o livingworld.exe livingworld.goose` (`SHA-256: 811D1D2C1CC93907FF319B32646E7DFAC813CBC3E2D6F91F22BE7358BA8D66B0`, removed prior to commit)
- **Oracle**: Official Minecraft Java Edition `26.3` (Protocol `777`), 1 JVM at a time, `--oracle-memory 512M`, `--capture-raw`, burst pacing (`--command-delay 0.02 --burst-size 16 --burst-cooldown 0.15`), ports `29820` / `29822` / `29824` (within allocated range `29820-29839`)

## 2. Before vs. After Paired Runtime Observation Counts

Measured via `tools/difftest/coverage_report.py --runtime-binary livingworld.exe` across the 3 targeted live paired captures (`total paired observations = 380 / 46,955` across these 3 suites alone; `10` accepted executions, `0` excluded reports, `0` rejected scenarios), compared against the pre-Wave-10 baselines in `docs/work/W7_TAB3_RUNTIME_COV_B.md` and `docs/work/W9-B2-COV-RECAP-01.md`:

| Registry | Total (MC 26.3) | Before (Pre-W10 / W9 Recap) | After (Post-W10) | Paired % | Delta | Remaining Unobserved |
| :--- | ---: | ---: | ---: | ---: | ---: | :--- |
| **`potion`** | `46` | `0 / 46` (0.00%) | **`46 / 46`** | **100.00%** | **+46** | None (`[]`) |
| **`biome`** | `67` | `0 / 67` (0.00%) | **`67 / 67`** | **100.00%** | **+67** | None (`[]`) — verified live via `play/clientbound/minecraft:chunks_biomes` |
| **`enchantment`** | `43` | `0 / 43` (0.00%) | **`8 / 43`** | **18.60%** | **+8** | 35 (scenario item-compatibility gap; see Section 6) |
| **`mob_effect`** | `40` | `39 / 40` (97.50% in W7 A+B; `1/40` in W9 recap) | **`39 / 40`** | **97.50%** | `0` vs W7 A+B | 1: `minecraft:instant_damage` |
| **`command`** | `94` | `49 / 94` (52.13%) | **`49 / 94`** | **52.13%** | `0` | 45 (`clone`, `enchant` in `CB_PLAY_COMMANDS`; `place`, `fillbiome` not yet in wire tree `0..51`) |
| **`packet`** | `260` | `28 / 260` (W9 recap; `44/260` in W7 A+B) | **`36 / 260`** | **13.85%** | +8 vs W9 recap | Includes `chunks_biomes`, `update_mob_effect`, `remove_mob_effect`, `update_advancements` |

Additional registries incidentally observed on both sides during these 3 runs: `item` (`94/1658`), `recipe` (`18/2042`), `block_state` (`10/35723`), `block` (`7/1286`), `advancement` (`3/1866`), `sound` (`2/1991`), `damage_type` (`1/51`).

### Cumulative Context vs. `docs/work/W9-B2-COV-RECAP-01.md`

| Wave | Verified Zero-to-Live Registries | Newly Unlocked Paired Entries | Notes |
| :--- | :--- | ---: | :--- |
| **W9 (`W9-B2-COV-RECAP-01`)** | `damage_type` (`51/51`), `structure` (`52/52`), `particle` (`124/128`) | `+227` | 4 geyser particle IDs remain (`W10-PARTICLE-GEYSER-01` filed ICRs) |
| **W10 (`W11-COV-VERIFY-01`)** | `potion` (`46/46`), `biome` (`67/67`), `enchantment` (`8/43`) | `+121` | `potion` & `biome` closed to 100.00%; `enchantment` unlocked from 0% to 18.60% |
| **Combined W9 + W10** | 6 previously-0% registries (`387` total entries) | **`+348`** | **89.92%** paired across the 6 registries |

## 3. Diff Counts Across All 3 Live Paired Captures

| Capture Artifact | Size (bytes) | Scenarios | `van_ok` / `lw_ok` | Total Diffs | Expect Failures | Before (Pre-W10) | Notes |
| :--- | ---: | ---: | :---: | ---: | ---: | :--- | :--- |
| `.cache/w11_cov_verify/potions_biomes_commands.json` | `2,457,717` | `7` | `7 / 7` | **`3`** | **`0`** | `66` diffs, `1` expect_failure (`6/7` ok, `3/7` zero-diff) | **-95.5% diffs** (`6/7` zero-diff PASS): `registry_potions_all_46` (`0`), `registry_biomes_part_1` (`0`), `registry_biomes_part_2` (`0`), `registry_commands_player_and_gameplay` (`0`), `registry_commands_chat_and_scripting` (`0`), `registry_commands_server_and_admin` (`0`, `0` expect_fail). Remaining `3` diffs are all in `registry_commands_world_and_blocks` (`block[10,67,6]`, `block[9,69,7]`, `block[9,69,9]`: `ref=None, cand=0`), from deterministic vs. Vanilla RNG corner-leaf omission on `/place feature minecraft:oak 8 64 8` during teardown. |
| `.cache/w11_cov_verify/items_enchants_effects.json` | `582,509` | `2` | `2 / 2` | **`0`** | **`0`** | `0` diffs (`0/43` enchants observed) | **2/2 clean PASS (`0` diffs)**: `registry_cov_enchantments_all` (`0` diffs; `8/43` paired), `registry_cov_mob_effects_all` (`0` diffs; `39/40` paired). |
| `.cache/w11_cov_verify/player_effect_feedback.json` | `34,970` | `1` | `1 / 1` | `4` | `0` | N/A (custom fixture) | `java_instant_health_after_physical_cactus`: `4` pre-existing feedback fixture diffs (`damage.owner`, `damage.observer`, `instant_health.owner`, `instant_health.observer`). |

## 4. Unit Test Verification (Commands & Bedrock Falling-Block)

| Test Suite | Command | Result |
| :--- | :--- | :--- |
| Area 11 Commands (`/place`, `/clone`, `/fillbiome`, `/enchant`, `/give` potion) | `goose run tests/test_area11_commands.goose` | **PASS** (`[PASS] test_area11_commands`) |
| Area 02 Bedrock Protocol (`W10-BEDROCK-FALLING-01` falling-block summon queueing) | `goose run tests/test_area02_bedrock_protocol.goose` | **PASS** (`[PASS] test_area02_bedrock_protocol`) |
| Area 04 Block Physics (falling-block simulation) | `goose run tests/test_area04_block_physics.goose` | **PASS** (`[PASS] test_area04_block_physics`) |
| Area 14 Crossplay (`W10-ADV-WIRE-01` player state sync) | `goose run tests/test_area14_crossplay.goose` | **PASS** (`[PASS] test_area14_crossplay`) |
| Master Goose Test Suite | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`, 9/9 suites) |
| Difftest Python Unit Suite | `python -X utf8 -m unittest discover -s tools/difftest -p "test_*.py"` | **PASS** (`Ran 44 tests in 1.507s — OK`) |

## 5. Exact Commands Run

```powershell
# 1. Build candidate binary
goose build -o livingworld.exe livingworld.goose

# 2. Live paired Java 26.3 oracle captures (1 JVM at a time, ports 29820-29839)
python -X utf8 tools/difftest/difftest.py --scenario tools/difftest/scenarios/registry_potions_biomes_commands.json --mode both --use-oracle --oracle-memory 512M --lw-bin livingworld.exe --lw-port 29820 --vanilla-port 29822 --bedrock-port 29824 --capture-raw --command-delay 0.02 --burst-size 16 --burst-cooldown 0.15 --out .cache/w11_cov_verify/potions_biomes_commands.json
python -X utf8 tools/difftest/difftest.py --scenario tools/difftest/scenarios/registry_cov_items_enchants_effects.json --mode both --use-oracle --oracle-memory 512M --lw-bin livingworld.exe --lw-port 29820 --vanilla-port 29822 --bedrock-port 29824 --capture-raw --command-delay 0.02 --burst-size 16 --burst-cooldown 0.15 --out .cache/w11_cov_verify/items_enchants_effects.json
# Run from repo root where .cache/mc-26.3/generated/reports/packets.json resides:
python -X utf8 D:\LivingWorld-New\.cache\wt_w11\W11-COV-VERIFY-01\tools\difftest\difftest.py --scenario D:\LivingWorld-New\.cache\wt_w11\W11-COV-VERIFY-01\tools\difftest\scenarios\player_effect_feedback.json --mode both --use-oracle --oracle-memory 512M --lw-bin D:\LivingWorld-New\.cache\wt_w11\W11-COV-VERIFY-01\livingworld.exe --lw-port 29820 --vanilla-port 29822 --bedrock-port 29824 --capture-raw --command-delay 0.02 --burst-size 16 --burst-cooldown 0.15 --out D:\LivingWorld-New\.cache\wt_w11\W11-COV-VERIFY-01\.cache\w11_cov_verify\player_effect_feedback.json

# 3. Runtime coverage measurement (from repo root)
python -X utf8 D:\LivingWorld-New\.cache\wt_w11\W11-COV-VERIFY-01\tools\difftest\coverage_report.py --summary --json D:\LivingWorld-New\.cache\wt_w11\W11-COV-VERIFY-01\.cache\w11_cov_verify\cov_summary_all.json --runtime-binary D:\LivingWorld-New\.cache\wt_w11\W11-COV-VERIFY-01\livingworld.exe --runtime-report D:\LivingWorld-New\.cache\wt_w11\W11-COV-VERIFY-01\.cache\w11_cov_verify\potions_biomes_commands.json --runtime-report D:\LivingWorld-New\.cache\wt_w11\W11-COV-VERIFY-01\.cache\w11_cov_verify\items_enchants_effects.json --runtime-report D:\LivingWorld-New\.cache\wt_w11\W11-COV-VERIFY-01\.cache\w11_cov_verify\player_effect_feedback.json

# 4. Unit test verification
goose run tests/test_area11_commands.goose
goose run tests/test_area02_bedrock_protocol.goose
goose run tests/test_area04_block_physics.goose
goose run tests/test_area14_crossplay.goose
goose run tests/run_tests.goose
python -X utf8 -m unittest discover -s tools/difftest -p "test_*.py"

# 5. Cleanup temporary binary and artifacts before commit
rm -- livingworld.exe .cache/w11_cov_verify
```

## 6. Remaining Uncovered Items & Follow-Up Notes

1. **`enchantment` (`8 / 43`, 35 unobserved)**:
   - **Observed (8)**: `minecraft:bane_of_arthropods`, `minecraft:fire_aspect`, `minecraft:knockback`, `minecraft:looting`, `minecraft:mending`, `minecraft:sweeping_edge`, `minecraft:unbreaking`, `minecraft:vanishing_curse`.
   - **Unobserved (35)**: `aqua_affinity`, `binding_curse`, `blast_protection`, `breach`, `channeling`, `density`, `depth_strider`, `efficiency`, `feather_falling`, `fire_protection`, `flame`, `fortune`, `frost_walker`, `impaling`, `infinity`, `loyalty`, `luck_of_the_sea`, `lunge`, `lure`, `multishot`, `piercing`, `power`, `projectile_protection`, `protection`, `punch`, `quick_charge`, `respiration`, `riptide`, `sharpness`, `silk_touch`, `smite`, `soul_speed`, `swift_sneak`, `thorns`, `wind_burst`.
   - **Root Cause**: `tools/difftest/scenarios/registry_cov_items_enchants_effects.json` (`registry_cov_enchantments_all`) holds a single `minecraft:diamond_sword` across all 43 `/enchant` commands. Vanilla 26.3 rejects the 33 non-sword enchantments plus `sharpness` and `smite` (mutually exclusive with `bane_of_arthropods`, which ran earlier). Updating the scenario to equip a matching item per enchantment category (and a fresh sword for `sharpness`/`smite`) will raise paired `enchantment` coverage to `43 / 43` (100%).
2. **`mob_effect` (`39 / 40`, 1 unobserved)**:
   - Only `minecraft:instant_damage` remains unobserved in paired runtime captures.
3. **`command` (`49 / 94`, 45 unobserved)**:
   - `/clone` and `/enchant` are present in `CB_PLAY_COMMANDS`; `/place` (extended index `60`) and `/fillbiome` are executable on the server and verified in `potions_biomes_commands.json`, but are not yet advertised in the `CB_PLAY_COMMANDS` brigadier command tree (`TOTAL_SPEC_COUNT == 52`).
4. **`registry_commands_world_and_blocks` (`3` remaining diffs)**:
   - `block[10,67,6]`, `block[9,69,7]`, `block[9,69,9]` (`ref=None, cand=0`) stem from Vanilla RNG oak canopy corner leaves differing from LivingWorld's deterministic `place_oak_feature` canopy during teardown `fill 6 63 6 10 71 10 minecraft:air`.
5. **Other Wave 10 Follow-Ups Already Tracked**:
   - `particle` (`124/128`, 4 geyser IDs): tracked by `ICR-W10-PARTICLE-01` / `ICR-W10-PARTICLE-02` in `docs/work/W10-PARTICLE-GEYSER-01.md`.
   - Bedrock `/summon falling_block` server-tick drain: tracked in `docs/work/W10-BEDROCK-FALLING-01.md` (`src/server/tick_players.goose:103-112`).
