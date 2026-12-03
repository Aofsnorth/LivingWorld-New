# W8-PARITY-ADV-01 — `world_advancements.json` & `entities_packets.json` Diff Root-Cause Audit & ICRs

- **Branch / Worktree**: `wp/w8-parity-adv-01` (`.cache/wt_w8/W8-PARITY-ADV-01`)
- **Ports**: `28800-28899`
- **Owned Paths**:
  - `src/command/advancement.goose`
  - `src/command/advancement_store.goose`
  - `src/command/cmd_player.goose`
  - `docs/work/W8-PARITY-ADV-01.md`
- **Inputs Audited**:
  - `.cache/w7_cov_b/world_advancements.json` (33 scenarios, 26 with diffs, **49 total diffs**)
  - `.cache/w7_cov_b/entities_packets.json` (13 scenarios, 7 with diffs, **33 total diffs**)
  - Oracle JAR SHA-1: `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c` (Java `26.3`, Protocol `777`)
  - Candidate SHA-256: `30bbb2182f78434215addfce2423f88dd38ffac675f508fe96d3e390ce49f520`

---

## 1. Complete Diff Breakdown (82 / 82 Diffs Accounted For)

Across all **46 scenarios** (`33 + 13`), there are **0 non-block diffs** and **0 XP mismatches** (`logged_in`, `health`, `food`, `xp_level`, `xp_total`, `chunks_received_gt0`, and `open_windows` matched 100%). Every single one of the **82 diffs** is a `block[x,y,z]` update present on Vanilla (`reference`) and absent on LivingWorld (`candidate: null`):

| Report | Category | Scenarios | Diffs | Block State(s) (`blocks.goose`) | Root Cause |
| :--- | :--- | ---: | ---: | :--- | :--- |
| `world_advancements.json` | Ambient sheep grazing (`y=-61`) | 21 | 30 | `10` (`DIRT`) | Vanilla oracle runs with `spawn_mobs=true` (35–107 entities in superflat) while `_prepare_lw_workdir` (`difftest.py:920`) sets `spawnMobs: false`; vanilla sheep eat grass (`9 -> 10`). |
| `world_advancements.json` | Random-tick grass spread (`y=-61`) | 13 | 19 | `9` (`GRASS_BLOCK`) | Vanilla oracle leaves `random_tick_speed=3` (default); dirt grazed in earlier scenarios regrows to grass (`10 -> 9`). |
| `entities_packets.json` | `/summon falling_block` landing (`batch_2`) | 1 | 1 | `121` (`SAND`) at `4,-60,4` | `summon minecraft:falling_block 4 64 4` lands as sand on vanilla; LivingWorld rejects `falling_block` in `cmd_world.goose:279` (`Unknown mob`). |
| `entities_packets.json` | `/summon snow_golem` snow trail (`batch_4`) | 1 | 16 | `8589` (`SNOW[layers=1]` at `y=-60`) + `8` (`GRASS_BLOCK[snowy=true]` at `y=-61`) | `summon minecraft:snow_golem 4 64 2` leaves snow trails on vanilla; LivingWorld rejects `snow_golem` in `cmd_world.goose:279` and `golem::tick_snow_golem_trail` (`golem.goose:172`) is unwired. |
| `entities_packets.json` | Ambient sheep grazing (`batch_4`) | 1 | 1 | `10` (`DIRT`) at `-51,-61,-70` | Same `spawn_mobs=true` harness mismatch as `world_advancements.json`. |
| `entities_packets.json` | Cross-scenario leaked `snow_golem` (`protocol_777_handshake_serverbound`, `status_clientbound`) | 2 | 8 | `8589` (`y=-60`) + `8` (`y=-61`) | The `snow_golem` summoned in `batch_4` persists across subsequent `protocol_777_*` scenarios in the shared vanilla server (`difftest.py:1136-1265` never clears entities). |
| `entities_packets.json` | Cross-scenario crater grass regrowth (`protocol_777_status_clientbound`, `status_serverbound`, `login_clientbound`, `play_serverbound`) | 4 | 7 | `9` (`GRASS_BLOCK`) at `y=-62` | Random-tick grass spread onto exposed `y=-62` dirt inside craters blasted by `tnt`/`tnt_minecart`/`wither`/`wither_skull` from `batch_4`. |
| **TOTAL** | | **33 / 46** | **82** | | **65 harness isolation/gamerule diffs + 17 unowned `/summon` & mob-AI parity diffs** |

### Owned-Path Assessment
- `src/command/advancement.goose`, `src/command/advancement_store.goose`, and `src/command/cmd_player.goose` caused **0 of the 82 diffs**.
- All 5 gameplay advancement tabs (`story`, `nether`, `end`, `adventure`, `husbandry`; 126 advancements) matched Vanilla XP totals (`xp_level=43, xp_total=3590` by `story`) with 0 diffs. No code edits were made to owned `.goose` files to avoid unmotivated churn.

---

## 2. Interface Change Requests (Unowned Files)

### `ICR-W8-ADV-01` — Difftest Harness Oracle Gamerules & Per-Scenario Entity Cleanup (Fixes 65 / 82 Diffs)
- **Target files**:
  - `tools/difftest/difftest.py:1097-1109` (post-`oracle.start()` initialization)
  - `tools/difftest/difftest.py:1136-1140` (per-scenario loop prelude)
  - `tools/oracle/run_java_oracle.py:286-324` (optional `server.properties` parity)
- **Problem**: `_prepare_lw_workdir` (`tools/difftest/difftest.py:920`) disables LivingWorld mob spawning (`spawnMobs: false`), while `JavaOracleServer` boots Vanilla 26.3 with default `spawn_mobs=true`, `random_tick_speed=3`, and `mob_griefing=true`. Additionally, the scenario loop (`difftest.py:1136-1265`) reuses a single persistent server across all scenarios without clearing non-player entities, leaking `batch_4`'s `snow_golem` and explosion craters into `protocol_777_*`.
- **Requested change**:
  1. In `tools/difftest/difftest.py:1097-1109`, immediately after `oracle.start()` (unless a scenario explicitly opts in to mob spawning/random ticks), issue `gamerule spawn_mobs false`, `gamerule random_tick_speed 0`, and `kill @e[type=!minecraft:player]` on `oracle` (matching `contact_motion_fixture.py:85-87` and `worldgen_diff.py:523-526`).
  2. In `tools/difftest/difftest.py:1136-1140`, before starting each scripted scenario when `sc_idx > 0`, execute `kill @e[type=!minecraft:player]` on both `oracle` and LivingWorld so summoned entities from earlier scenarios (e.g. `snow_golem`, `wither`, `tnt`) cannot mutate blocks during subsequent scenarios.

### `ICR-W8-ADV-02` — `/summon minecraft:falling_block` Support (Fixes 1 / 82 Diffs: `batch_2` `block[4,-60,4]=121`)
- **Target files**:
  - `src/command/cmd_world.goose:272-327` (`cmd == "summon"`)
  - `src/protocol/java/play_actions_chat.goose:124-126` (`SummonMob` handler)
  - `src/server/tick_players.goose:72` & `src/protocol/bedrock/play_commands.goose:118`
- **Problem**: `cmd_world.goose:279` routes all `/summon` names exclusively through `mob::resolve_species_from_name(...)`, rejecting `minecraft:falling_block` with `"Unknown mob"`.
- **Requested change**: Recognize `falling_block` (with default block state `blocks::SAND` = `121`) in `cmd_world.goose:279-326` and spawn it into `g_falling` (`falling::spawn_falling_block`) in `play_actions_chat.goose:124-126` (and console/Bedrock `SummonMob` dispatchers) so `tick_falling_blocks_phase` lands it and broadcasts `SAND` (`121`).

### `ICR-W8-ADV-03` — `/summon minecraft:snow_golem` & `tick_snow_golem_trail` Wiring (Fixes 16 / 82 Diffs: `batch_4`)
- **Target files**:
  - `src/command/cmd_world.goose:279-292` (and `src/entity/mob/*` species registry)
  - `src/entity/mob/golem.goose:172` (`tick_snow_golem_trail`, currently unreferenced anywhere in `src/`)
  - `src/server/tick_world.goose` / mob tick loop
- **Problem**: `snow_golem` is rejected by `mob::resolve_species_from_name` in `cmd_world.goose:279`, and `golem::tick_snow_golem_trail` (`src/entity/mob/golem.goose:172`) is never invoked during server ticks.
- **Requested change**: Register `snow_golem` in `mob::resolve_species_from_name` / `spawn_by_name` and invoke `golem::tick_snow_golem_trail` during mob movement ticks (respecting `mob_griefing`), broadcasting both `blocks::SNOW` (`8589`) at `y` and snowy `GRASS_BLOCK` (`8`) at `y - 1`.

### `ICR-W8-ADV-04` — Recipe Advancements (`minecraft:recipes/*`, Coverage Follow-Up)
- **Target files**:
  - `src/command/cmd_player_meta.goose:217-235`
  - `src/protocol/java_packets/advancements.goose:41-124`
- **Problem**: `W7_TAB3_RUNTIME_COV_B.md` reports `126 / 1,866` (`6.75%`) observed advancements because the 1,740 `minecraft:recipes/*` advancements in `registry_cov_world_advancements_recipes_01..28` are rejected as `"Unknown advancement"` at `cmd_player_meta.goose:217-222` (causing 0 snapshot diffs, since recipe advancements grant 0 XP, but leaving 1,740 recipe advancement IDs unobserved in `update_advancements`).
- **Requested change**: Accept valid `minecraft:recipes/*` advancement IDs in `cmd_player_meta.goose:217-235` and emit minimal `CB_PLAY_UPDATE_ADVANCEMENTS` entries for granted recipe advancements in `java_packets/advancements.goose`.

---

## 3. Verification

Run inside `D:\LivingWorld-New\.cache\wt_w8\W8-PARITY-ADV-01` (`wp/w8-parity-adv-01`):
- `goose format --check src tests tools livingworld.goose` — PASS
- `goose check livingworld.goose` — PASS
- `goose check tests/run_tests.goose` — PASS
- `goose run tests/run_tests.goose` — PASS
- `goose run tests/test_area11_commands.goose` — PASS
- `goose build -o livingworld.exe livingworld.goose` — PASS (binary removed before commit)
- `python -X utf8 tools/cli/check_deps.py` — PASS
