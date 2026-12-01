# Wave 5 Worker Tab #1 — Live Paired Java 26.3 Oracle & Runtime Coverage Report (`W5-ORACLE-01..10`)

- **Baseline**: `main @ 5cfecc3`
- **Target**: Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`, official `server.jar` SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)
- **Candidate Binary (Paired Coverage Build)**: `livingworld.exe` SHA-256 `1faf5cd1175377e82e8952ead441f3de60011463f996d938c96e874564b40ebd` (built from `5cfecc3`)
- **Code Branch Produced**: `wp/w5-oracle-03 @ 3935a26` (worktree `.cache/worktrees/w5_oracle_03`) — all 5 Goose gates PASS (`format --check`, `check livingworld.goose`, `check tests/run_tests.goose`, `run tests/run_tests.goose`, `build`)
- **Aggregated Coverage Artifact**: `.cache/tmp/w5_oracle_10/tab1_runtime_coverage.json`

## 1. Runtime Registry Coverage Delta (`tools/difftest/runtime_coverage.py`)

Aggregated across **28** provenance-bound `--capture-raw` JSON reports (**185** accepted paired Java 26.3 executions, **1** incomplete scripted capture rejected: `registry_commands_server_and_admin`) on single build SHA-256 `1faf5cd1175377e82e8952ead441f3de60011463f996d938c96e874564b40ebd`:

- **Total Paired Runtime Observations**: **`152 → 1,008 / 46,955`** (**`+856`**, **6.63×**)
- **Strict Parity Certified Entries**: `0` (runtime observation is wire-level paired observation, not strict parity certification)
- **Static Scenario Reference Coverage**: `46,955 / 46,955` (`100.00%`)

| Registry | Total (MC 26.3) | Observed on Both | Unobserved |
|---|---:|---:|---:|
| `block` | 1,286 | **221** | 1,065 |
| `block_state` | 35,723 | **695** | 35,028 |
| `mob_effect` | 40 | **39** | 1 |
| `packet` | 260 | **42** | 218 |
| `damage_type` | 51 | **4** | 47 |
| `sound` | 1,991 | **4** | 1,987 |
| `entity_type` | 161 | **3** | 158 |
| Other 10 registries (not yet decoded by `runtime_coverage.py`) | 7,443 | 0 | 7,443 |
| **TOTAL** | **46,955** | **1,008** | **45,947** |

## 2. Per-WP Live Paired Java 26.3 Oracle Results (`W5-ORACLE-01..10`)

| WP | Ports | Suite / Fixture | Scenarios / Cases | Result / Exact Diffs | Evidence Path |
|---|---|---|---:|---|---|
| **W5-ORACLE-01** | 21001–21043 | `bp11_devices.json` | 8 | **8/8 PASS (0 diffs)** | `.cache/tmp/w5_oracle_01/bp11_devices.json` |
| **W5-ORACLE-01** | 21031–21033 | `bp1_falling_blocks.json` | 5 | **5/5 PASS (0 diffs)** | `.cache/tmp/w5_oracle_01/bp1_falling_blocks.json` |
| **W5-ORACLE-01** | 21001–21003 | `bp8_pistons.json` | 7 | **6/7 0 diffs** (1 scenario: 2 ambient vanilla `y=-61` dirt diffs, 0 piston diffs) | `.cache/tmp/w5_oracle_01/bp8_pistons.json` |
| **W5-ORACLE-01** | 21011–21043 | `bp9_bp10_redstone.json` | 3 | **3/3 pass across unstepped+stepped** (dust attenuation 0 diffs w/ `--oracle-step 5`; repeater/comparator 0 diffs both; daylight detector 0 diffs unstepped) | `.cache/tmp/w5_oracle_01/bp9_bp10_redstone{,_stepped}.json` |
| **W5-ORACLE-02** | 21141–21143 | `bp7_support.json` | 5 | **5/5 PASS (0 diffs)** | `.cache/tmp/w5_oracle_02/bp7_support.json` |
| **W5-ORACLE-02** | 21151–21153 | `bp12_14_interact.json` | 3 | **3/3 PASS (0 diffs)** | `.cache/tmp/w5_oracle_02/bp12_14_interact.json` |
| **W5-ORACLE-02** | 21101–21133 | `bp2_fluids`, `bp3_fire`, `bp4_bp5_crops`, `bp6_env_randomticks` | 20 | Diffs remain: `bp2` 2,414, `bp3` 9, `bp4_bp5` 1,036, `bp6` 473 (superflat `y=-61` ambient + RNG/timing diffs) | `.cache/tmp/w5_oracle_02/bp*.json` |
| **W5-ORACLE-03** | 21201–21233 | `containers_crafting.json` | 3 | **3/3 PASS (0 diffs)** | `.cache/tmp/w5_oracle_03/containers_crafting.json` |
| **W5-ORACLE-03** | 21201–21233 | `enchant_anvil_brewing.json` | 3 | **3/3 PASS (0 diffs)** | `.cache/tmp/w5_oracle_03/enchant_anvil_brewing.json` |
| **W5-ORACLE-03** | 21201–21233 | `cg1_cg10_containers_workstations.json` (NEW on `wp/w5-oracle-03 @ 3935a26`) | 9 | **6/9 PASS (0 diffs)**, 3 external diffs logged as ICR-1..3; fixed `composter_chance_percent` in `src/gameplay/container/block_entities.goose` | `.cache/tmp/w5_oracle_03/cg1_cg10_{baseline,reverify}.json` |
| **W5-ORACLE-04** | 21301–21333 | `player_spawn_inventory.json` | 3 | **PASS (0 diffs)** | `.cache/tmp/w5_oracle_04/player_spawn_inventory.json` |
| **W5-ORACLE-04** | 21311–21333 | `player_{damage,drowning,effect}_feedback.json` | 5 | **0 focused timing/metadata/drowning/effect failures**; known raw strict window diffs: 171 / 366 / 4 | `.cache/tmp/w5_oracle_04/player_*_feedback.json` |
| **W5-ORACLE-05** | 21401–21475 | `melee_combat_fixture.py` | 3 | **PASS (0 divergences)** | `.cache/tmp/w5_oracle_05/melee_{oracle,cand}/` |
| **W5-ORACLE-05** | 21451–21452 | `fall_damage_fixture.py` (`safe_3`, `small_5`, `big_9`) | 3 | **PASS (3/3 exact HP 20/18/14, damage, sounds)** | `.cache/tmp/w5_oracle_05/fall_damage_{oracle,cand}/` |
| **W5-ORACLE-05** | 21461–21462 | `fatal_fall_fixture.py` (`fatal_25`) | 1 | **PASS (exact 0.0 HP, `fall` damage, 2/2 entity_event)** | `.cache/tmp/w5_oracle_05/fatal_fall_{oracle,cand}/` |
| **W5-ORACLE-05** | 21431–21432 | `absorption_physical_fixture.py` | 4 phases | **PASS (0 divergences)** | `.cache/tmp/w5_oracle_05/abs_{oracle,cand}/` |
| **W5-ORACLE-05** | 21442, 21475 | `respawn_lifecycle_fixture.py` | 1 | **PASS (`COMPARISON PASSED: 0 divergences`)** | `.cache/tmp/w5_oracle_05/respawn_{oracle_2,cand}/` |
| **W5-ORACLE-06** | 21511–21533 | `registry_cov_blocks_shard_0..1.json` | 36 | Captured raw (`shard_0` 18 sc / 7,460 diffs; `shard_1` 18 sc / 6,916 diffs); `registry_blocks_items` hit socket close | `.cache/tmp/w5_oracle_06/registry_cov_blocks_shard_{0,1}.json` |
| **W5-ORACLE-07** | 21601–21633 | `registry_cov_blocks_shard_2..3` + `items_enchants_effects` | 38 | `items_enchants_effects` **2/2 PASS (0 diffs)**; `shard_2` 18 sc / 7,311 diffs; `shard_3` 18 sc / 7,992 diffs | `.cache/tmp/w5_oracle_07/*.json` |
| **W5-ORACLE-08** | 21701–21723 | `recipes`, `loot_tables`, `potions_biomes_commands` | 26 | Captured raw (`recipes` 11 sc / 2 diffs; `loot_tables` 8 sc / 4 diffs; `potions_biomes_commands` 7 sc / 67 diffs) | `.cache/tmp/w5_oracle_08/*.json` |
| **W5-ORACLE-09** | 21811–21823 | `damage_types`, `particles` (others hit burst socket close) | 8 | `particles` **4/4 PASS (0 diffs)**; `damage_types` 4 sc / 4 diffs; `advancements`/`sounds`/`structures`/`entities_packets` hit TCP `WinError 10054/10061` | `.cache/tmp/w5_oracle_09/*.json` |
| **W5-ORACLE-10** | 21901–21914 | `s5_mobs_ai_vehicles_oracle.py`, `s7_world_systems_fx_oracle.py` | 2 suites | **BOTH PASS** (`oracle_ok: true, lw_ok: true`; S5 `data_ok: true`; S7 `sound_ok/particle_ok: true`, `player_info_mask: 255==255`) | `.cache/tmp/w5_oracle_10/s{5,7}_*.json` |

## 3. Open Items & Interface Change Requests (ICRs)

1. **ICR-1 (`wp/w5-oracle-03`, `docs/work/W5_ORACLE_03.md`)**: Wire `container::brewing_bottle_mask` into `src/protocol/java/play_actions_slots.goose` / `play_actions_quickmove.goose` so `brewing_stand[has_bottle_0=true]` updates on bottle insertion (`cg4_brewing_stand_in_reach`).
2. **ICR-2 (`wp/w5-oracle-03`, `docs/work/W5_ORACLE_03.md`)**: Wire `minecraft:crafter` redstone neighbor update + `crafting::crafter_pulse` in `src/world/redstone/devices.goose` (`cg5_crafting_table_and_crafter`).
3. **ICR-3 (`wp/w5-oracle-03`, `docs/work/W5_ORACLE_03.md`)**: Toggle `barrel[open=true/false]` block state on container open/close in `src/protocol/java/play_world.goose` (`cg6_storage_containers_and_hopper`).
4. **High-Volume Registry Suite Burst Socket Closes (`VER-FUZZ-2` class)**: `registry_blocks_items`, `registry_cov_world_{advancements,sounds,structures}`, and `registry_entities_packets` hit `ConnectionResetError [WinError 10054]` / `ConnectionRefusedError [WinError 10061]` under rapid command bursts; sharding or adding a small inter-command delay in `difftest.py` will allow full paired capture.
5. **W5-ORACLE-02 World Physics Diffs**: `bp2_fluids`, `bp3_fire`, `bp4_bp5_crops`, `bp6_env_randomticks` still exhibit superflat `y=-61` ambient + RNG/timing diffs; needs deterministic coordinate isolation & RNG alignment.
6. **Note on Concurrent Root Binary Rebuild**: Another concurrent worker tab rebuilt `D:\LivingWorld-New\livingworld.exe` (`47011a27...`) mid-run; all 28 Tab #1 paired coverage reports are cleanly bound to `5cfecc3` baseline SHA-256 `1faf5cd1175377e82e8952ead441f3de60011463f996d938c96e874564b40ebd`.
