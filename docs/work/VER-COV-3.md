# VER-COV-3 — Registry Coverage Closure Report (World, Protocol & FX Registries)

- **Subagent**: S9-VER-COV-3 (Squad 9, Subagent #8)
- **Branch / Worktree**: `wp/s9-ver-cov-3` (`.cache/worktrees/s9_ver_cov_3`)
- **Base Commit**: `836d04f` (`main`)
- **Target**: Minecraft: Java Edition `26.3` (`Protocol 777`, `Data Version 5023`, `Data Pack 121.0`)
- **Port Range Used**: `28700-28799` (exclusively `28700-28702` and `28710-28712`)
- **Owned Paths Modified**:
  - `tools/difftest/scenarios/registry_cov_world_structures.json`
  - `tools/difftest/scenarios/registry_cov_world_advancements.json`
  - `tools/difftest/scenarios/registry_cov_world_particles.json`
  - `tools/difftest/scenarios/registry_cov_world_sounds.json`
  - `tools/difftest/scenarios/registry_cov_world_damage_types.json`
  - `docs/work/VER-COV-3.md`

---

## 1. Strict Separation of Static References vs. Runtime Oracle Verification

> **Honesty Rule**: Static scenario references are a prerequisite for execution planning only. They are **NOT** oracle-verified coverage and **NOT** strict parity certification. Entries are only counted as runtime-observed when `tools/difftest/runtime_coverage.py` validates paired raw Java 26.3 wire captures with verified `java_oracle_sha1` and `livingworld_sha256` provenance.

### VER-COV-3 Scope Summary (9 Categories = 4,670 / 46,955 Total Inventory)

| Registry | Total (MC 26.3) | Static Before | Static After | Static Delta | Unit Test Refs | Paired Runtime Obs (`runtime_coverage.py`) | Strict Parity Certified |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `entity_type` | 161 | 161 (100.00%) | 161 (100.00%) | +0 | 36 | 0 / 161 (0.00%) | 0 |
| `biome` | 67 | 67 (100.00%) | 67 (100.00%) | +0 | 22 | 0 / 67 (0.00%) | 0 |
| `structure` | 52 | 0 (0.00%) | 52 (100.00%) | +52 | 0 | 0 / 52 (0.00%) | 0 |
| `advancement` | 1,866 | 0 (0.00%) | 1,866 (100.00%) | +1,866 | 0 | 0 / 1,866 (0.00%) | 0 |
| `command` | 94 | 94 (100.00%) | 94 (100.00%) | +0 | 31 | 0 / 94 (0.00%) | 0 |
| `packet` | 260 | 260 (100.00%) | 260 (100.00%) | +0 | 40 | 8 / 260 (3.08%) | 0 |
| `particle` | 128 | 1 (0.78%) | 128 (100.00%) | +127 | 0 | 0 / 128 (0.00%) | 0 |
| `sound` | 1,991 | 4 (0.20%) | 1,991 (100.00%) | +1,987 | 0 | 1 / 1,991 (0.05%) | 0 |
| `damage_type` | 51 | 4 (7.84%) | 51 (100.00%) | +47 | 0 | 1 / 51 (1.96%) | 0 |
| **VER-COV-3 Subtotal** | **4,670** | **591 (12.66%)** | **4,670 (100.00%)** | **+4,079** | **129** | **10 / 4,670 (0.21%)** | **0** |
| *Full Repo Total (17 regs)* | *46,955* | *3,664 (7.80%)* | *7,743 (16.49%)* | *+4,079* | *-* | *11 / 46,955 (0.02%)* | *0* |

*(Note: The 11th paired runtime observation in the full repo total is `mob_effect: minecraft:instant_health`, outside VER-COV-3's 9 categories.)*

---

## 2. Deterministic Scenario Suite Expansion (`tools/difftest/scenarios/registry_cov_world_*.json`)

All 5 newly generated scenario files are deterministic (sorted canonical IDs from `.cache/mc-26.3/generated/`, fixed `seed: 12345`), validated against `tools/difftest/coverage_report.py` with zero unknown-entry errors:

| File | Registry Covered | Scenarios | Entries Mapped | Command Pattern |
| --- | --- | ---: | ---: | --- |
| `registry_cov_world_structures.json` | `structure` | 4 | 52 / 52 | `locate structure <id>` (batches of 16) |
| `registry_cov_world_advancements.json` | `advancement` | 33 | 1,866 / 1,866 | `advancement grant @s only <id>` + `advancement revoke @s everything` (grouped by category prefix, batches of 64) |
| `registry_cov_world_particles.json` | `particle` | 4 | 128 / 128 | `particle <id>[snbt] ~ ~2 ~ 0 0 0 0 1 force @s` (batches of 32; explicit MC 26.3 SNBT options for all 15 parameterized particles: `block`, `block_crumble`, `block_marker`, `dust`, `dust_color_transition`, `dust_pillar`, `entity_effect`, `falling_dust`, `flash`, `item`, `sculk_charge`, `shriek`, `tinted_leaves`, `trail`, `vibration`) |
| `registry_cov_world_sounds.json` | `sound` | 40 | 1,991 / 1,991 | `playsound <id> master @s ~ ~ ~ 1 1` (grouped by sound prefix, batches of 64) |
| `registry_cov_world_damage_types.json` | `damage_type` | 4 | 51 / 51 | `gamemode survival @s` -> `effect give @s minecraft:instant_health 1 10 true` -> `damage @s 1 <id>` -> `gamemode creative @s` (batches of 16) |
| **Total New** | **5 registries** | **85** | **4,088** | *(closes all 4,079 previously uncovered entries in VER-COV-3 scope)* |

### Pre-Existing Static Coverage Audit (Already 100% Static in `main`)
- `entity_type` (161/161): Covered in `tools/difftest/scenarios/registry_entities_packets.json` (`summon <entity>` batches).
- `packet` (260/260): Covered in `tools/difftest/scenarios/registry_entities_packets.json` (packet inventory declarations + login/play actions).
- `biome` (67/67) & `command` (94/94): Covered in `tools/difftest/scenarios/registry_potions_biomes_commands.json` (`locate biome <id>` and command inventory batches).

---

## 3. Live Paired Oracle Execution Evidence (Ports `28700-28799`)

### Provenance
- **Official Java 26.3 Oracle**: `.cache/mc-26.3/server.jar` (`java_oracle_sha1 = 33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)
- **LivingWorld Candidate**: Built from `wp/s9-ver-cov-3` (`836d04f`) (`livingworld_sha256 = 1d353645739242de829d09a3243f230faedcfb7dabbabfb7b9771b31bdf9287f`)

### Run A — Two-Client Raw Packet Capture (`player_effect_feedback.json`, Ports `28700-28702`)
- **Command**: `python tools/difftest/difftest.py --scenario tools/difftest/scenarios/player_effect_feedback.json --edition java --mode both --use-oracle --lw-bin .cache/tmp/VER-COV-3/livingworld.exe --lw-port 28700 --bedrock-port 28701 --vanilla-port 28702 --out .cache/tmp/VER-COV-3/runtime_effect.json`
- **Validated via**: `python tools/difftest/coverage_report.py --scenarios-dir .cache/worktrees/s9_ver_cov_3/tools/difftest/scenarios --runtime-report .cache/tmp/VER-COV-3/runtime_effect.json --runtime-binary .cache/tmp/VER-COV-3/livingworld.exe`
- **Result**: `rejected: []`, `executions: 1`, `oracle_observations: 13`, `candidate_observations: 14`, `paired_observations: 11 / 46,955`, `strict_window_differences: 4` (`damage.owner`, `damage.observer`, `instant_health.owner`, `instant_health.observer`), `strict_parity_certified_entries: 0`.
- **Observed on Both (VER-COV-3 categories)**:
  - `packet` (8): `play/clientbound/minecraft:block_update`, `minecraft:damage_event`, `minecraft:remove_mob_effect`, `minecraft:set_entity_data`, `minecraft:set_health`, `minecraft:set_time`, `minecraft:sound`, `minecraft:update_mob_effect`
  - `damage_type` (1): `minecraft:cactus`
  - `sound` (1): `minecraft:entity.player.hurt`
- **Observed Diffs (Why Strict Parity = 0)**: LivingWorld emitted extra `minecraft:system_chat` and `minecraft:waypoint` packets during setup/damage windows and omitted `minecraft:set_entity_motion` on cactus contact.

### Run B — Representative Multi-Registry Scripted Paired Run (Ports `28710-28712`)
- **Scenario**: `.cache/tmp/VER-COV-3/ver_cov_3_live_rep.json` (`ver_cov_3_live_rep_world_registries`) exercising `summon minecraft:pig`, `summon minecraft:cow`, `locate biome minecraft:plains`, `locate structure minecraft:village_plains`, `advancement grant/revoke`, `particle` (`flame`, `block{block_state:"minecraft:stone"}`, `dust{color:[1.0,0.0,0.0],scale:1.0}`), `playsound minecraft:entity.player.levelup`, and `damage @s 1 minecraft:cactus`.
- **Result**: `exitCode: 0`, `total_diffs: 0` in coarse scripted snapshot mode (`logged_in: true`, `chunks_received_gt0: true`, both servers spawned `minecraft:pig` type `101` at `[2.5, 64.0, 2.5]` and `minecraft:cow` type `30` at `[4.5, 64.0/63.92, 2.5]`).
- **Caveat**: Scripted mode compares coarse bot state snapshots only and does **not** record raw wire packets or verify command feedback (`level_particles`, `sound`, `update_advancements`, `damage_event`, `system_chat`). Therefore, Run B is NOT counted as runtime-observed by `runtime_coverage.py` and does NOT certify parity.

---

## 4. Interface Change Requests (ICRs) — Tool Gaps Outside Owned Paths

Because `tools/difftest/*.py` is outside VER-COV-3's owned paths (`tools/difftest/scenarios/**`, `docs/work/VER-COV-3.md`), the following tool gaps are logged as ICRs for Squad 1 / Integrator:

1. **ICR-VER-COV-3-01 (`tools/difftest/runtime_coverage.py`)**: Expand `DRIVERS` and raw clientbound packet decoders beyond `{damage_event, sound, update_mob_effect, remove_mob_effect}` to decode:
   - `minecraft:add_entity` -> `entity_type`
   - `minecraft:level_particles` -> `particle`
   - `minecraft:update_advancements` -> `advancement`
   - `minecraft:level_chunk_with_light` biome palettes -> `biome`
   - `minecraft:commands` command graph -> `command`
   - `minecraft:system_chat` locate responses -> `structure`
2. **ICR-VER-COV-3-02 (`tools/difftest/difftest.py`)**: Add optional raw packet capture (`--capture-raw`) with `java_oracle_sha1` + `livingworld_sha256` provenance to the `scripted` driver so `registry_cov_world_*.json` suites can produce `runtime_coverage.py`-eligible paired runtime evidence instead of coarse snapshots only.
3. **ICR-VER-COV-3-03 (`tools/difftest/coverage_report.py`)**: Extend `scan_scenarios()` command parsing to extract `structure` (`locate structure`), `advancement` (`advancement grant/revoke`), `particle` (`particle`), `sound` (`playsound`), and `damage_type` (`damage`) directly from `steps[].cmd` in addition to `coverage_references`.

---

## 5. Pre-Commit Verification Gate

All 5 mandatory Goose verification commands passed on `wp/s9-ver-cov-3` (`GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\VER-COV-3\goose_home`):
1. `goose format --check src tests tools livingworld.goose` — PASS
2. `goose check livingworld.goose` — PASS
3. `goose check tests/run_tests.goose` — PASS
4. `goose run tests/run_tests.goose` — PASS
5. `goose build -o .cache/tmp/VER-COV-3/livingworld.exe livingworld.goose` — PASS (4,306,432 bytes, SHA256 `1d353645739242de829d09a3243f230faedcfb7dabbabfb7b9771b31bdf9287f`)
