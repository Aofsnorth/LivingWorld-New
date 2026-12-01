# W6-ORACLE-RECAP-01 — Live Paired Java 26.3 Oracle Verification Report

## 1. Execution Metadata

- **Work Package**: `W6-ORACLE-RECAP-01`
- **Baseline Commit**: `c0cff80` (`main`)
- **Branch**: `wp/w6-oracle-recap-01`
- **Target Oracle**: Official Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`)
- **Candidate Binary**: `livingworld.exe` built from `c0cff80` using isolated `GOOSE_HOME` (`5,927,424` bytes, SHA-256 `82e4783ec0811191df17d127e1491e34a5764a054195597f92b7da73250ee79d`)
- **Port Allocation**: `25400-25499` (strictly isolated, sequential execution, at most 1 Java 26.3 JVM active at any time)
- **JVM Memory Throttle**: `-Xmx512M -Xms512M` enforced on every `JavaOracleServer` invocation via an in-scratch wrapper (`run_fixture_512m.py` patching `JavaOracleServer.__init__` `memory="512M"` without modifying unowned repository files)
- **Tick Agent**: `.cache/java-tick-agent/tick-agent.jar`
- **Date**: 2026-12-01

## 2. Summary Results (6/7 PASS, 1/7 FAIL)

| # | Fixture (`tools/difftest/`) | Status | Diff Count | Oracle (s) | Candidate (s) | Notes |
|---|---|---|---|---:|---:|---|
| 1 | `melee_combat_fixture.py` | **PASS** | `0` | 36.85 | 14.52 | Built-in `--compare` passed across all 3 cases (`unarmed_full`, `iron_sword_full`, `iron_sword_weak`). |
| 2 | `fall_damage_fixture.py` | **PASS** | `0` | 76.56 | 22.46 | Structured comparison across `safe_3`, `small_5`, `big_9` (HP, damage events, hurt anims, sounds, metadata, motion) matched 100%. |
| 3 | `fatal_fall_fixture.py` | **PASS** | `0` | 28.41 | 263.20 | Structured comparison on `fatal_25` (`final_hp=0.0`, full owner & observer packet timelines, sounds, entity events, combat kill, remove_entities) matched 100%. |
| 4 | `absorption_physical_fixture.py` | **PASS** | `0` | 26.15 | 12.08 | Built-in `--compare` passed across all 4 phases (`grant`, `hit_absorbed`, `hit_deplete`, `clear_after`). |
| 5 | `respawn_lifecycle_fixture.py` | **FAIL** | `2` | 28.51 | 13.35 | Built-in `--compare` failed (`rc=1`): candidate emits 1 extra `minecraft:rotate_head` to observer during respawn (`oracle=0`, `candidate=1`), altering `respawn.observer.timeline_order`. |
| 6 | `s5_mobs_ai_vehicles_oracle.py` | **PASS** | `0` (gate) | 40.70 (paired) | — | `oracle_ok=true`, `lw_ok=true`, `jar_data_audit.data_ok=true` (161 entity types, 19 piglin barter entries / weight 469 incl. `dried_ghast`, 109 entity loot tables, 68 trade sets, 15 hero gift tables). |
| 7 | `s7_world_systems_fx_oracle.py` | **PASS** | `0` (gate) | 54.90 (paired) | — | `oracle_ok=true`, `lw_ok=true`, `sound_event_count=1991`, `particle_type_count=128`, `level.dat DataVersion=5023`, `player_info_mask=0xFF` on both oracle and candidate. |

## 3. Exact Commands Executed

### Build Candidate Binary (Isolated `GOOSE_HOME`)
```powershell
$env:GOOSE_HOME = "D:\LivingWorld-New\.cache\tmp\lw\W6-ORACLE-RECAP-01\goose_home"
goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-ORACLE-RECAP-01\livingworld.exe livingworld.goose
```

### Sequential Fixture Execution (`-Xmx512M -Xms512M`, Ports `25400-25499`)

All fixtures reading `.cache/mc-26.3/generated/reports/packets.json` relative to CWD were executed with `cwd=D:\LivingWorld-New`, invoking the worktree script paths under `D:\LivingWorld-New\.cache\wt_active\W6-ORACLE-RECAP-01\tools\difftest\` and the freshly built scratch binary.

1. **`melee_combat_fixture.py`** (ports `25400` oracle, `25402` candidate):
   ```bash
   python -B -X utf8 <scratch>/run_fixture_512m.py <wt>/tools/difftest/melee_combat_fixture.py --agent <repo>/.cache/java-tick-agent/tick-agent.jar --port 25400 --out-dir <scratch>/melee_combat_fixture-oracle
   python -B -X utf8 <wt>/tools/difftest/melee_combat_fixture.py --binary <scratch>/livingworld.exe --port 25402 --out-dir <scratch>/melee_combat_fixture-candidate
   python -B -X utf8 <wt>/tools/difftest/melee_combat_fixture.py --compare <scratch>/melee_combat_fixture-oracle <scratch>/melee_combat_fixture-candidate
   ```
2. **`fall_damage_fixture.py`** (ports `25410..25414` oracle, `25420..25424` candidate):
   ```bash
   python -B -X utf8 <scratch>/run_fixture_512m.py <wt>/tools/difftest/fall_damage_fixture.py --agent <repo>/.cache/java-tick-agent/tick-agent.jar --port 25410 --out-dir <scratch>/fall_damage_fixture-oracle
   python -B -X utf8 <wt>/tools/difftest/fall_damage_fixture.py --binary <scratch>/livingworld.exe --port 25420 --out-dir <scratch>/fall_damage_fixture-candidate
   ```
3. **`fatal_fall_fixture.py`** (ports `25430` oracle, `25432` candidate):
   ```bash
   python -B -X utf8 <scratch>/run_fixture_512m.py <wt>/tools/difftest/fatal_fall_fixture.py --agent <repo>/.cache/java-tick-agent/tick-agent.jar --port 25430 --out-dir <scratch>/fatal_fall_fixture-oracle
   python -B -X utf8 <wt>/tools/difftest/fatal_fall_fixture.py --binary <scratch>/livingworld.exe --port 25432 --out-dir <scratch>/fatal_fall_fixture-candidate
   ```
4. **`absorption_physical_fixture.py`** (ports `25440` oracle, `25442` candidate):
   ```bash
   python -B -X utf8 <scratch>/run_fixture_512m.py <wt>/tools/difftest/absorption_physical_fixture.py --agent <repo>/.cache/java-tick-agent/tick-agent.jar --port 25440 --out-dir <scratch>/absorption_physical_fixture-oracle
   python -B -X utf8 <wt>/tools/difftest/absorption_physical_fixture.py --binary <scratch>/livingworld.exe --port 25442 --out-dir <scratch>/absorption_physical_fixture-candidate
   python -B -X utf8 <wt>/tools/difftest/absorption_physical_fixture.py --compare <scratch>/absorption_physical_fixture-oracle <scratch>/absorption_physical_fixture-candidate
   ```
5. **`respawn_lifecycle_fixture.py`** (ports `25450` oracle, `25452` candidate):
   ```bash
   python -B -X utf8 <scratch>/run_fixture_512m.py <wt>/tools/difftest/respawn_lifecycle_fixture.py --agent <repo>/.cache/java-tick-agent/tick-agent.jar --port 25450 --out-dir <scratch>/respawn_lifecycle_fixture-oracle
   python -B -X utf8 <wt>/tools/difftest/respawn_lifecycle_fixture.py --binary <scratch>/livingworld.exe --port 25452 --out-dir <scratch>/respawn_lifecycle_fixture-candidate
   python -B -X utf8 <wt>/tools/difftest/respawn_lifecycle_fixture.py --compare <scratch>/respawn_lifecycle_fixture-oracle <scratch>/respawn_lifecycle_fixture-candidate
   ```
6. **`s5_mobs_ai_vehicles_oracle.py`** (ports `25460/25462/25464/25466`):
   ```bash
   python -B -X utf8 <scratch>/run_fixture_512m.py tools/difftest/s5_mobs_ai_vehicles_oracle.py --binary <scratch>/livingworld.exe --oracle-port 25460 --lw-port 25462 --bedrock-port 25464 --http-port 25466 --out <scratch>/s5_mobs_ai_vehicles_oracle-report.json
   ```
7. **`s7_world_systems_fx_oracle.py`** (ports `25470/25472/25474/25476`, `cwd=D:\LivingWorld-New`):
   ```bash
   python -B -X utf8 <scratch>/run_fixture_512m.py <wt>/tools/difftest/s7_world_systems_fx_oracle.py --binary <scratch>/livingworld.exe --oracle-port 25470 --lw-port 25472 --bedrock-port 25474 --http-port 25476 --out <scratch>/s7-report-fixed.json
   ```

## 4. Per-Fixture Details & SHA-256 Trace Hashes

### 4.1 `melee_combat_fixture.py` — PASS (`0` diffs)
- `unarmed_full`: `hp=20.0->19.0`, `kb=[[0.399988, 0.360801, 0.0]]`, `sounds=['minecraft:entity.player.attack.strong']`.
- `iron_sword_full`: `hp=20.0->14.0 (dmg=6.0)`, `sounds=['minecraft:entity.player.attack.sweep']`, `particles=[('minecraft:sweep_attack', 0), ('minecraft:damage_indicator', 3)]`.
- `iron_sword_weak`: `hp=20.0->18.61 (dmg=1.39)`, `sounds=['minecraft:entity.player.attack.weak']`.
- **Trace Hashes (SHA-256)**:
  - Oracle `summary.json`: `f718370afa9de0bbeb8065dbf57bdb6dd99582c403c7d7656e07145f3879a434`
  - Candidate `summary.json`: `a2e31b1cd003d417ecfa4e585ac11f891eb5cbc9e546491da8339bb35e2fb39d`

### 4.2 `fall_damage_fixture.py` — PASS (`0` diffs)
- `safe_3`: `final_hp=20.0`, `owner_dmg=0`, `obs_sounds=[]`, `owner_meta=[]`, `owner_motion=0`.
- `small_5`: `final_hp=18.0`, `owner_dmg=1`, `obs_sounds=['minecraft:entity.player.small_fall', 'minecraft:block.stone.fall', 'minecraft:entity.player.hurt']`, `owner_meta=['090341900000ff']`, `owner_motion=1`.
- `big_9`: `final_hp=14.0`, `owner_dmg=1`, `obs_sounds=['minecraft:entity.player.big_fall', 'minecraft:block.stone.fall', 'minecraft:entity.player.hurt']`, `owner_meta=['090341600000ff']`, `owner_motion=1`.
- **Trace Hashes (SHA-256)**:
  - Oracle `all_results.json`: `738d8c1b5f1b7a89bcf71d225da3f4bbf3fa6637ad40f6364f8acaf38e6e9592`
  - Oracle `safe_3/summary.json`: `936477a83eb60df00254ea0efd90c504dc769b4c4a674f63dbb8f850ded3b35a`
  - Oracle `small_5/summary.json`: `a8a7a092af8284a09fe3c0f62fb18a7c5e5842672ecc07ca3a2d77075f61c172`
  - Oracle `big_9/summary.json`: `8274118719f6b9a6e2b3f3009131daaa91b3a42a5c180158646467dfcc4fef53`
  - Candidate `all_results.json`: `131aac2485db1c110f03990fca0719aa4e46d19a3b2bc0a8d91819df4a8052ad`
  - Candidate `safe_3/summary.json`: `2d748524ceeed8b9dfe587b882e13c4b106bfacb4f681ccf38a681c61294db34`
  - Candidate `small_5/summary.json`: `fb1ef2a2366bffb3847c48344f7c53faa129042b3a73b11a069a939dedac7e52`
  - Candidate `big_9/summary.json`: `b24549b332ae428889ba0eb93b9a264d093b313ec4664d1077e7b23278782aab`

### 4.3 `fatal_fall_fixture.py` — PASS (`0` diffs)
- `fatal_25`: `final_hp=0.0` on both oracle and candidate.
- Identical owner packet sequence: `['minecraft:damage_event', 'minecraft:player_combat_kill', 'minecraft:system_chat', 'minecraft:entity_event', 'minecraft:set_entity_data', 'minecraft:set_entity_motion', 'minecraft:set_health', 'minecraft:entity_event']`.
- Identical observer packet sequence: `['minecraft:sound', 'minecraft:sound', 'minecraft:damage_event', 'minecraft:sound', 'minecraft:system_chat', 'minecraft:entity_event', 'minecraft:set_entity_data', 'minecraft:set_entity_motion', 'minecraft:entity_event', 'minecraft:remove_entities']`.
- **Trace Hashes (SHA-256)**:
  - Oracle `all_results.json`: `e294be6b73d6924a41b919cd50035b9ee6589fbcb1f778450641e1eb59b14dcf`
  - Oracle `fatal_25/summary.json`: `217aca3458caad5fcf09ec5362efb82593721ef766dcecbc41dc853dd6eaeb23`
  - Oracle `fatal_25/raw_records.json`: `5c40b70441426eaf6a18f643b3f6aeb7674f30929def55534bff62e118a72376`
  - Candidate `all_results.json`: `bc0b8791bf41cdb8582667236703691850536be3abb4cc7c334c0a1d1afc9880`
  - Candidate `fatal_25/summary.json`: `a0fcb7b9340b07d5eb6dbaef2351cef4f615354681a5680b3ad1041485cc4ea2`
  - Candidate `fatal_25/raw_records.json`: `c230c4360f4f5d625539a373ecbd60570998f0712c299685475688a05e97add9`

### 4.4 `absorption_physical_fixture.py` — PASS (`0` diffs)
- All 4 phases (`grant`, `hit_absorbed`, `hit_deplete`, `clear_after`) passed both per-run contract validation and `--compare` (`COMPARISON PASSED: oracle and candidate match across all 4 phases.`).
- **Trace Hashes (SHA-256)**:
  - Oracle `summary.json`: `17c735505fca553ebb0f5fe4ebe336bed087738f6c77cc70345f3d2e51db806b`
  - Candidate `summary.json`: `b862a8d619c0f7c14b15264d31529ce080ca5b5bd0337f72e4df67c07fedf4aa`

### 4.5 `respawn_lifecycle_fixture.py` — FAIL (`2` diffs)
- `death.owner`, `death.observer`, `respawn.owner`, HP (`0.0 -> 20.0`), food (`20`), saturation (`5.0`), and `pos_after_respawn=[0.5, 100.0, 0.5]` all matched.
- **Exact Parity Diffs Reported by `--compare` (`rc=1`)**:
  1. `respawn.observer.timeline_order`:
     - Oracle: `['minecraft:add_entity', 'minecraft:set_entity_data', 'minecraft:update_attributes', 'minecraft:move_entity_pos', 'minecraft:set_entity_data', 'minecraft:update_attributes', 'minecraft:entity_position_sync', 'minecraft:set_time']`
     - Candidate: `['minecraft:add_entity', 'minecraft:set_entity_data', 'minecraft:update_attributes', 'minecraft:move_entity_pos', 'minecraft:set_entity_data', 'minecraft:update_attributes', 'minecraft:entity_position_sync', 'minecraft:rotate_head', 'minecraft:set_time']`
  2. `respawn.observer.rotate_head_count`: `oracle=0`, `candidate=1`.
- **Trace Hashes (SHA-256)**:
  - Oracle `all_results.json`: `eb6cc0d2e5d76c6645733e7c4e5059195d0d2e21133b6f4102e4dba37f9a1125`
  - Oracle `death_to_respawn/summary.json`: `9918e718c63b84b7cbbd61958d931258228e733c70753cab7bc7a21bcfa2115e`
  - Oracle `death_to_respawn/raw_records.json`: `cc994cbd51238e75775a5a7be0b19ee50474c61244eaa597bb47e1faff630dbd`
  - Candidate `all_results.json`: `55b01cb13146c3b06993e9bedefaee1f049e3f1144cdb85da969b7513f3cb6d6`
  - Candidate `death_to_respawn/summary.json`: `bbed100a12ee8207dd74fb7263488d040d5aa2c4c9f2338bfea1f634f507edec`
  - Candidate `death_to_respawn/raw_records.json`: `1dec6c34d2734b8ab4ed1426b355d178cd0e57174a85a0990419ea70e675f36a`

### 4.6 `s5_mobs_ai_vehicles_oracle.py` — PASS (`rc=0`)
- `oracle_ok=true`, `lw_ok=true`, `oracle_total_packets=6053`, `lw_total_packets=2467`.
- `jar_data_audit`: `entity_type_count=161`, `piglin_barter_entries=19` (total weight `469`, `dried_ghast=true`), `entity_loot_table_count=109`, `trade_set_count=68`, `hero_gift_table_count=15`, `data_ok=true`.
- Tracked packet counts `[oracle, lw]`: `add_entity=[100, 21]`, `set_entity_data=[207, 13]`, `update_attributes=[138, 0]`, `move_entity_pos=[1649, 0]`, `move_entity_pos_rot=[112, 0]`, `rotate_head=[276, 1013]`, `boss_event=[1, 0]`, `remove_entities=[21, 12]`, `block_update=[4, 3]`, `entity_event=[33, 25]`, `system_chat=[37, 35]`.
- **Report Hash (SHA-256)**: `ef5ae068a5da293ab6b5f29e31c9f5ba2690d4dc091aa105d6780f008b0cc77e`

### 4.7 `s7_world_systems_fx_oracle.py` — PASS (`rc=0`)
- `oracle_ok=true`, `lw_ok=true`.
- `registries`: `sound_event_count=1991 (sound_ok=true)`, `particle_type_count=128 (particle_ok=true)`.
- `oracle_level_dat`: `exists=true`, `data_version=5023`, `mca_count=0`.
- `oracle_player_info_mask=255 (0xFF)`, `lw_player_info_mask=255 (0xFF)`.
- Tracked packet counts `[oracle, lw]`: `set_time=[10, 9]`, `game_event=[69, 72]`, `level_chunk_with_light=[213, 81]`, `player_info_update=[2, 1]`, `initialize_border=[1, 0]`, `set_border_size=[1, 0]`, `set_objective=[0, 0]`, `boss_event=[0, 0]`, `set_title_text=[1, 0]`, `sound=[0, 32]`, `level_particles=[0, 0]`, `set_entity_data=[87, 1]`.
- **Report Hash (SHA-256)**: `2040f5b50439877ce08c1c1be8d136072b4836cc1806ded5b08dbeb6ae9ce284`

## 5. Regressions, Caveats & Blockers

1. **Regression in `respawn_lifecycle_fixture.py` (2 diffs on `c0cff80`)**:
   - During post-respawn entity sync to an observer, LivingWorld emits an extra `minecraft:rotate_head` packet right after `minecraft:entity_position_sync` (`oracle=0`, `candidate=1`).
   - Not fixed in this WP because owned paths are restricted strictly to `docs/work/W6-ORACLE-RECAP-01.md`; requires a follow-up fix in the respawn/entity-tracking broadcast path.
2. **Worktree CWD Resolution for `.cache/mc-26.3/generated/reports/packets.json`**:
   - The 5 physical fixtures (`melee_combat`, `fall_damage`, `fatal_fall`, `absorption_physical`, `respawn_lifecycle`) and `s7_world_systems_fx_oracle.py` (via `difftest.py`) load `.cache/mc-26.3/generated/reports/packets.json` relative to CWD. Running inside an isolated git worktree without `.cache/mc-26.3` caused immediate `FileNotFoundError` (for the 5 fixtures) or empty packet name resolution (`0` counts in `s7`). Running with `cwd=D:\LivingWorld-New` while invoking the worktree scripts and isolated scratch binary/output paths resolved this cleanly.
3. **`fatal_fall_fixture.py` Candidate Settle Duration**:
   - Candidate capture took `263.20s` because `next_boundary()` hits its per-step wait timeout on post-death settle ticks after the dead victim stops emitting `LW_DAMAGE_STATE`. All post-death packets were captured and matched the oracle with `0` diffs.

## 6. CI Gate Verification

Command:
```bash
python -X utf8 tools/cli/run_ci.py --goose-home D:\LivingWorld-New\.cache\tmp\lw\W6-ORACLE-RECAP-01\goose_home
```

Result: **OVERALL: PASS** (`exitCode=0`, `189.35s`):
- `[PASS] goose_format (1.62s)`
- `[PASS] goose_check_main (8.757s)`
- `[PASS] goose_check_tests (10.833s)`
- `[PASS] dag_check (1.107s)`
- `[PASS] goose_test_suite (49.17s)`
- `[PASS] goose_build (56.842s)`
- `[PASS] gen_indexes_check (0.137s)`
- `[PASS] py_tests:tools/cli (7.408s)`
- `[PASS] py_tests:tools/codegen (3.295s)`
- `[PASS] py_tests:tools/difftest (0.406s)`
- `[PASS] py_tests:tools/oracle (10.713s)`
- `[PASS] old_version_grep (0.144s)`
