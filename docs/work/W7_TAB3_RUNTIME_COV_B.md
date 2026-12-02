# Wave 7 Tab 3 — Runtime Coverage Shard Group B (`W7-Tab3-Runtime-Cov-B`)

- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Oracle JAR SHA1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)
- **Candidate Binary**: `livingworld.exe` (SHA256 `30bbb2182f78434215addfce2423f88dd38ffac675f508fe96d3e390ce49f520`, built on baseline `main @ da7fa18`, zero `src/*` edits)
- **Throttle & Pacing**: Strict 1-JVM oracle throttle (`--oracle-memory 512M`, `--capture-raw`, W6-COV-01 burst pacing `--command-delay 0.02 --burst-size 16 --burst-cooldown 0.15 --scenario-delay 0.10 --connect-retries 5`)
- **Port Allocation**: `29000–29999`
- **Raw Captures (gitignored)**: `.cache/w7_cov_b/*.json` (9 paired JSON reports, **220.23 MB** total)
- **Scope Caveat**: Paired raw Java packet and supported decoded registry observations only (`strict_parity_certified_entries: 0`); does not certify strict parity or Bedrock coverage.

---

## 1. Shard Execution Summary (B01–B09)

| WP | Scenario Suite | Output (`.cache/w7_cov_b/`) | Size (MB) | Elapsed (s) | Scenarios | van_ok | lw_ok | 0-Diff | With Diffs | Total Diffs |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| W7-COV-B01 | `registry_blocks_items.json` | `blocks_items.json` | 81.61 | 2027.77 | 53 | 53 | 53 | 5 | 48 | 24,248 |
| W7-COV-B02 | `registry_cov_world_advancements.json` | `world_advancements.json` | 33.65 | 1301.44 | 33 | 33 | 33 | 7 | 26 | 49 |
| W7-COV-B03 | `registry_cov_world_damage_types.json` | `world_damage_types.json` | 2.59 | 98.07 | 4 | 4 | 4 | 1 | 3 | 3 |
| W7-COV-B04 | `registry_cov_world_particles.json` | `world_particles.json` | 2.57 | 109.88 | 4 | 4 | 4 | 4 | 0 | 0 |
| W7-COV-B05 | `registry_cov_world_sounds.json` | `world_sounds.json` | 32.33 | 1381.72 | 40 | 40 | 40 | 7 | 33 | 98 |
| W7-COV-B06 | `registry_cov_world_structures.json` | `world_structures.json` | 1.69 | 63.82 | 4 | 4 | 4 | 4 | 0 | 0 |
| W7-COV-B07 | `registry_entities_packets.json` | `entities_packets.json` | 10.40 | 154.30 | 13 | 13 | 13 | 6 | 7 | 33 |
| W7-COV-B08 | `registry_potions_biomes_commands.json` | `potions_biomes_commands.json` | 4.35 | 176.12 | 7 | 6 | 6 | 3 | 4 | 66 |
| W7-COV-B09 | `biomes_weather_world`, `combat_mobs`, `s5_mobs_ai_vehicles`, `player_spawn_inventory`, `bp1..bp14` (14 files) | `gameplay_suite.json` | 40.83 | 686.45 | 60 | 60 | 60 | 12 | 48 | 2,417 |
| **TOTAL** | **22 scenario files** | **9 paired reports** | **210.02 MiB** | **~5,999.6 s** | **218** | **217** | **217** | **49** | **169** | **26,914** |

- **Single rejected scenario** (`1/218`): `registry_commands_server_and_admin` in `potions_biomes_commands.json` (`incomplete scripted capture`, expected because admin/stop/kick commands terminate the session).

---

## 2. Paired Runtime Coverage (`coverage_report.py` / `runtime_coverage.py`, All 10/10 Decoders)

Verified against `livingworld.exe` (`30bbb2182f78434215addfce2423f88dd38ffac675f508fe96d3e390ce49f520`) with `0` excluded reports:
- **B-Only**: 9 reports from `.cache/w7_cov_b/*.json` (**217** accepted paired executions, 1 rejected).
- **Combined A+B**: 17 reports (9 B + 8 completed `.cache/w7_cov_a/*.json`: `blocks_shard_0..3.json`, `core_cg.json`, `items_enchants_effects.json`, `items_loot_tables.json`, `items_recipes.json`; **335** accepted paired executions, 1 rejected).

| Registry | Total MC 26.3 | B-Only Observed | B-Only % | A+B Observed | A+B % | Unobserved (A+B) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `block` | 1,286 | 1,243 | 96.66% | 1,243 | 96.66% | 43 |
| `block_state` | 35,723 | 1,290 | 3.61% | 1,739 | 4.87% | 33,984 |
| `item` | 1,658 | 227 | 13.69% | 233 | 14.05% | 1,425 |
| `entity_type` | 161 | 21 | 13.04% | 21 | 13.04% | 140 |
| `enchantment` | 43 | 0 | 0.00% | 0 | 0.00% | 43 |
| `mob_effect` | 40 | 19 | 47.50% | 39 | 97.50% | 1 |
| `potion` | 46 | 0 | 0.00% | 0 | 0.00% | 46 |
| `biome` | 67 | 0 | 0.00% | 0 | 0.00% | 67 |
| `packet` | 260 | 42 | 16.15% | 44 | 16.92% | 216 |
| `command` | 94 | 49 | 52.13% | 49 | 52.13% | 45 |
| `damage_type` | 51 | 0 | 0.00% | 0 | 0.00% | 51 |
| `recipe` | 2,042 | 1,025 | 50.20% | 1,025 | 50.20% | 1,017 |
| `loot_table` | 1,447 | 0 | 0.00% | 0 | 0.00% | 1,447 |
| `advancement` | 1,866 | 126 | 6.75% | 126 | 6.75% | 1,740 |
| `structure` | 52 | 0 | 0.00% | 0 | 0.00% | 52 |
| `particle` | 128 | 0 | 0.00% | 0 | 0.00% | 128 |
| `sound` | 1,991 | 0 | 0.00% | 0 | 0.00% | 1,991 |
| **TOTAL** | **46,955** | **4,042** | **8.61%** | **4,519** | **9.62%** | **42,436** |

---

## 3. Key Findings & Open Items for Wave 8

1. **Zero-Diff Clean Suites**: `world_particles.json` (4/4) and `world_structures.json` (4/4) passed with **0 diffs** against Java 26.3 vanilla oracle.
2. **High Paired Coverage Wins**: `mob_effect` reached **39/40 (97.50%)** across A+B, `block` reached **1,243/1,286 (96.66%)**, `command` reached **49/94 (52.13%)**, and `recipe` reached **1,025/2,042 (50.20%)**.
3. **Zero-Observation Registries (`enchantment`, `potion`, `biome`, `damage_type`, `loot_table`, `structure`, `particle`, `sound`)**: Scenarios executed cleanly on both servers (`van_ok` & `lw_ok` = 100% on these shards), but paired wire-level decoder observations stayed at `0` because LivingWorld either does not yet emit the matching clientbound wire packet (e.g. `level_particles`, `sound`, `damage_event`, `chunks_biomes`, `system_chat` structure/loot responses) or uses a wire format that differs from the Java 26.3 oracle decoder.
4. **High-Diff Hotspots**: `blocks_items.json` (24,248 diffs across 48/53 scenarios) and `gameplay_suite.json` (2,417 diffs across 48/60 scenarios) contain the primary parity gap surface for Wave 8 follow-up.
5. **Subagent Note**: 7 of 10 initial child subagent spawns hit `Task Limit Exceeded` and 2 hit transient tunnel errors; W7-COV-B07 completed via subagent and the remaining 8 capture shards + B10 aggregation were executed sequentially in this worker tab under strict 1-JVM hardware throttling.
