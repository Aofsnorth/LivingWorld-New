---
wp: VP-QA03
agent: QA03
squad: 9
role: Independent QA — Gameplay Diff Scenarios & Open Diffs Audit
date: 2026-12-06
baseline_head: 3fee7e9
status: done
owned_paths:
  - docs/work/VP-QA03.md
---

# VP-QA03 — Gameplay Diff Scenarios & Open Diffs Audit

Read-only audit of `docs/ORACLE_DIFFS*.md`, `docs/BLOCKERS.md`, `tools/difftest/`, post-Wave-9 oracle reports (`W11`, `W15`, `W17`, `W18`), `.cache/vp_w1_core.json`, and all `39` peer `docs/work/VP-*.md` reports (`40` files incl. `VP-MASTER-ROSTER.md`). Per mission rules, no `goose build`, `goose run`, `server.jar`, or source-file edits were performed.

---

## 1. `tools/difftest/` Scenario & Harness Inventory

- **Python harnesses/tests**: `60` top-level `*.py` files in `tools/difftest/`.
- **Scenario JSONs (`tools/difftest/scenarios/*.json`)**: **`65` files / `423` total scenarios** *(note: `docs/BLOCKERS.md:33` archived snapshot lists `64` files / `417` scenarios, stale by `+1` file / `+6` scenarios since `W17-T02` added `regression_w17_use_item_on.json`)*.

| Category | Files | Scenarios | Notes |
| --- | ---: | ---: | --- |
| Canonical 14-file gameplay suite (`W11` / `W15-P01`) | `14` | `60` | `bp1` (5), `bp2` (6), `bp3` (4), `bp4_bp5` (4), `bp6` (6), `bp7` (5), `bp8` (7), `bp9_bp10` (3), `bp11` (8), `bp12_14` (3), `biomes_weather_world` (3), `combat_mobs` (1), `player_spawn_inventory` (4), `s5_mobs_ai_vehicles` (1) |
| Other gameplay & feedback suites | `10` | `36` | `core_scenarios` (10), `cg1_cg10_containers_workstations` (9), `block_physics` (3), `containers_crafting` (3), `enchant_anvil_brewing` (3), `player_damage_feedback` (3), `redstone_pistons` (2), `crossplay_smoke` (1), `player_drowning_feedback` (1), `player_effect_feedback` (1) |
| Registry coverage suites (`registry_*.json`) | `20` | `301` | Static coverage `46,955 / 46,955` (`100.00%`) |
| Minimized fuzz artifacts (`fuzz_*_min.json`) | `10` | `10` | `1` scenario each |
| Regression suites (`regression_*.json`) | `11` | `16` | Includes `regression_w17_use_item_on.json` (`6` scenarios) |
| **Total** | **`65`** | **`423`** | Only `1/96` gameplay scenarios (`bp8_pistons.json`) declares explicit `"bounds"` |

---

## 2. Staleness Audit of `docs/ORACLE_DIFFS*.md` (All Dated `2026-11-29`)

All 7 files reflect **Wave 6 / Wave 9** snapshots (`12/26` scenarios at 0 diffs, **`649` raw diffs**) and predate `HEAD 3fee7e9` (Wave 104i) by 95+ waves:

| Report (`file:line`) | Suite | Wave | Scenarios (0-Diff) | Raw Diffs | Current Status & Evidence |
| --- | --- | :---: | :---: | ---: | --- |
| `docs/ORACLE_DIFFS.md:20-21,77-88` | `core_scenarios.json` | W9 | `2 / 10` | `515` (`508` fluid + `7` non-fluid) | **Superseded** by `.cache/vp_w1_core.json` (`2026-12-06`): `5/10` 0-diff, **`54` diffs** (`5` snap-back cascade + `49` unscoped fluid). Lava/water (`0` diffs) & `y=-60` superflat floor (`SUPERFLAT_SPAWN_Y=-60`) resolved. |
| `docs/ORACLE_DIFFS_PHYSICS.md:14,47-88` | `block_physics.json` | **W6** | `0 / 3` | `124` (`121` fluid + `3` non-fluid) | **Stale (never updated past W6)**; `bp1`–`bp6` now replace it in the 60-scenario suite (`W15-P01`). |
| `docs/ORACLE_DIFFS_REDSTONE.md:14,43-55` | `redstone_pistons.json` | W9 | `1 / 2` | `6` | **Packet-visibility gap resolved**: `difftest.py:516` now decodes `section_blocks_update` (`0x56`). *Doc typo*: cites `CB 0x52` (`ORACLE_DIFFS.md:21`, `ORACLE_DIFFS_REDSTONE.md:43,55`), which in Java `26.3` `packets.json` is `minecraft:resource_pack_push` (`82`); `section_blocks_update` is **`0x56` (`86`)**. |
| `docs/ORACLE_DIFFS_PLAYER.md:14,46-72` | `player_spawn_inventory.json` | W9 | `3 / 4` | `3` | **Resolved** (`4/4` 0-diff in `W17-T01` wall-clock & `W18-T05` `--tick-lockstep`). Adjacent `y+1` `UseItemOn` air resync & `next_container_window_id` (`src/protocol/java/play_world_place.goose:57`) are implemented. |
| `docs/ORACLE_DIFFS_CONTAINERS.md:14,38-44` | `containers_crafting.json` | W9 | `2 / 3` | `1` | **Resolved** (`3/3` 0-diff in `W17-T02`), though scenario still leaves player out of reach of `y=64` (never exercises open GUI/smelting). |
| `docs/ORACLE_DIFFS_COMBAT.md:14,43` | `combat_mobs.json` | W9 | `1 / 1` | `0` | Still `0` diffs (`W15-P01`), though zombie spawns at `y=64` with player at `y=-60` (no actual melee contact). |
| `docs/ORACLE_DIFFS_ENCHANT.md:14,32-56` | `enchant_anvil_brewing.json` | W9 | `3 / 3` | `0` | `0` diffs, but all `interact` steps are out of reach (`y=64` vs `-60`) and `difftest.py` compares slot count only (`containers["0"]=46`), not item/component NBT. |

---

## 3. Canonical 60-Scenario Suite & Active Live Oracle Evidence

1. **60-Scenario Live Oracle Baseline (`docs/work/W15-P01.md:24-54`, commit `580053d`, `2026-12-03`)**:
   - **`45 / 60` (`75.0%`) 0-diff PASS**, `46 / 60` 0-block-diff, **`259` total diffs** (`257` block + `2` health + `0` food; `-16.7%` vs `W11`'s `311`, `-89.3%` vs Wave 7's `2,417`).
   - Exact count verification in `W15-P01.md:49-54`: `230` grass/dirt RNG + `2` vine/sculk air teardown (`73+46+45+24+20+2+13+4+3+2 = 232`, mislabeled as `230` in heading) + `17` ice-melt RNG + `6` fire RNG + `2` anvil/vitals + `1` stray air (`block[10,65,36]`) + `1` `/effect clear @s` health (`20.0` vs `24.0`) = **`259`**.
   - **100% 0-diff suites**: `5_redstone` (`18/18`), `bp7_support` (`5/5`), `bp12_14_interact` (`3/3`), `biomes_weather_world` (`3/3`), `combat_mobs` (`1/1`), `s5_mobs_ai_vehicles` (`1/1`).
   - **Unrefreshed post-Wave-15**: No consolidated 60-scenario live oracle run has been recorded since `580053d` (Wave 15 -> Wave 104i).
2. **Latest Focused Run — `.cache/vp_w1_core.json` (`2026-12-06`, `core_scenarios.json`, unfrozen, unscoped, `livingworld_sha256: be6217bc...`)**:
   - **`5 / 10` 0-diff PASS, `54` total diffs** (`0` diffs in scenarios 1, 2, 3, 6, 7).
   - **`5` snap-back cascade diffs**: `furnace_open_and_smelt` (`open_windows`: `[]` vs `[1:14]`, `block[2,65,2]`: `None` vs `0`), `chest_open_and_sync` (`open_windows`: `[]` vs `[1:2]`, `block[3,65,2]`: `None` vs `0`), and `anvil_combine` (`block[7,65,2]`: `None` vs `0`). *(Note: `VP-F05.md:27-29` grouped `block[7,65,2]` under the 50 fluid diffs; exact split is `5` snap-back + `49` fluid.)*
   - **`49` unscoped fluid carryover diffs** (`x=7..9, y=56..62, z=3..5` from scenario 3): `anvil_combine` (`22`), `zombie_vs_player` (`17`), `crop_growth_ticks` (`10`).
3. **Post-W15 Focused Lockstep & Fuzz Runs (`W17-T01`, `W17-T02`, `W17-T03`, `W17-T11`, `W18-T05`)**:
   - `player_spawn_inventory.json`: **`4/4` PASS (`0` diffs)** under `--tick-lockstep` (`W18-T05:57-66`, verifying `2d33fde` & `W17-T11`).
   - `UseItemOn` Cluster 1–2 regressions + `containers_crafting.json`: **`12/12` PASS (`0` diffs)** (`W17-T02:56-63`).
   - `bp2_fluids.json`: **`6/6` PASS (`0` diffs)** under `--tick-lockstep` (`W17-T03:74`).
   - `bp3_fire.json`: **`2/4` PASS (`3` diffs)** under `--tick-lockstep` (`W18-T05:75-81`).
   - `fuzzer.py --use-oracle --shrink`: `seed=1701` (`20×100t`) **`20/20` PASS** (`W18-T05:89-92`); dense `seed=42` (`10×1000t`) **`0/10` PASS** (`2` container `open_windows` mismatches `9 vs 11` and `3 vs 5`, plus `+6` Y-drift fixed in `W18-T04`).

---

## 4. Classified Open Diffs & Cross-Reference to Earlier `VP-*` Reports

Severity rubric: **P0** blocks strict release/oracle gate or core simulation parity; **P1** deterministic gameplay/protocol divergence; **P2** stochastic RNG/timing divergence or harness blind spot; **P3** stale docs / optional backlog.

| ID | Sev | Open Diff / Gap (`file:line` & Count) | Root Cause Class | Earlier Wave / `VP-*` Status |
| --- | :---: | --- | --- | --- |
| **OD-01** | **P0** | Creative-mode 124-block single-packet jump accepted by LW (`[1.5,64.0,1.5]`), rejected by Vanilla (`[6.5,-60.0,5.5]`): **`5` diffs** in `.cache/vp_w1_core.json` (`core_scenarios.json:8,43,54,97`) | **Deterministic Protocol / Anticheat**: `src/protocol/java/play_world_move.goose:327` restricts `>100 block²/tick` snap-back to `GM_SURVIVAL \|\| GM_ADVENTURE`; Vanilla Java `26.3` also snaps back in Creative on dedicated servers | **OPEN** (identified in `VP-F05.md:27`; `VP-PL01`/`VP-PL02` not yet written) |
| **OD-02** | **P0** | Official BDS `1.26.66.1` NetherNet `Login (packetId: 1)` rejects synthetic offline payloads (`docs/BLOCKERS.md:9,138-156`, `6` attempts) | **External Auth Blocker (`RSK-01`)**: Requires licensed Xbox Live / PlayFab `GameServerToken` | **OPEN** (tooling hardened in `VP-F03.md`, local BDS absent & auth external) |
| **OD-03** | **P0** | Overworld worldgen block-state parity: `99.6833%` (`15/125` exact chunks, `BLOCKERS.md:10`) / `99.7229%` (`8/500`, `BLOCKERS.md:122-128`) | **Upstream FFI (`RSK-02`)**: Prebuilt `steel_bridge.dll` lacks 100% chunk SHA-256 and Nether/End exports | **OPEN** (`VP-WG01..WG10` fixed pure-Goose noise/biomes/carvers/structures/SWG1 `min_y` & `worldgen_diff.py` 26.3 gamerules; awaiting build/cutover) |
| **OD-04** | **P1** | Dense 200-action container `open_windows` over-opening: `9 vs 11` (`sc0000`) and `3 vs 5` (`sc0008`) (`docs/work/W18-T05.md:113-116`) | **Deterministic Protocol**: LW emits extra `OpenScreen` (`type=2`) during rapid/occluded bursts where Vanilla suppresses opens | **OPEN** (`VP-CI01` / `VP-NET*` not yet written; `VP-F08.md` fixed fuzzer `active_window_id` & bounds, pending live rerun) |
| **OD-05** | **P1** | Advancement reward XP missing on `/give`: **`23` diffs** in `registry_items_s2.json` (`xp_level` ref `11` vs cand `0`, `W15-P02.md:44,58`) | **Deterministic Gameplay**: LW does not grant Vanilla advancement XP rewards when inventory triggers item advancements | **OPEN** (`VP-PL09` not yet written; `VP-CI09.md` audited `experience.goose` only) |
| **OD-06** | **P1** | Unscoped fluid carryover in shared world: **`49` diffs** in `.cache/vp_w1_core.json` (down from `508` in W9) + `1` stray air `block[10,65,36]` in `bp2_waterlogging_outflow` (`W15-P01.md:53`) | **Harness Isolation + Wall-Clock Timing**: `core_scenarios.json` run without `--scope-scenario-bounds` or `--tick-lockstep` and drops fluid in mid-air (`y=64`) over `y=-60` floor | **OPEN (harness usage)** (`VP-BP03.md` fixed `dim_min_y`; `VP-F06.md` fixed `tick_lockstep.py` stale-`0` ACK; `core_scenarios.json` untouched) |
| **OD-07** | **P1** | `bp3_fire.json` fire spread/burnout divergence under deterministic `--tick-lockstep`: **`3` diffs** (`W18-T05.md:75-81`: `4,64,5`, `3,64,4`, `4,65,4`; `6` diffs in `W15-P01.md:51`) | **RNG Stream Seeding / Order**: `FireBlock` formulas match (`VP-BP04.md`), but scheduled-tick RNG stream differs from Vanilla `Level` independent RNG | **OPEN** (`VP-BP04.md` confirmed formulas; `VP-WG01.md` added full `LegacyRandomSource` + `Xoroshiro128++` API, not yet wired to match `Level` stream seeding) |
| **OD-08** | **P1** | Static subsystem parity gaps discovered by `VP-*` audits (not yet caught by existing 60 scenarios) | **Deterministic Gameplay Gaps**: Missing `sculk_sensor`/`calibrated_sculk_sensor` & `crafter` comparator output (`VP-BP07.md:30,41`); `redstone` QC air-gap wakeup, step-up wire guard, dot/cross toggle, dust-to-sensor connections (`VP-BP06.md:10-42`); missing `stonecutter` recipe matching (`VP-CI06.md:27`); odd-durability Mending XP & orb pickup wiring (`VP-CI09.md:28-35`) | **OPEN** (other bugs **FIXED in working tree**, awaiting build: `VP-BP03` `dim_min_y`, `VP-BP07` daylight 20t, `VP-BP08` conduit/grindstone/copper_chest/shelf immovable, `VP-BP09` sapling sky-darkness light, `VP-BP10` rooted_dirt & copper scrape, `VP-CI04` dry-foliage fuel & 40-item nugget recycling, `VP-CI05` weighted enchant rolling) |
| **OD-09** | **P2** | Random-tick RNG stream variance in 60-scenario suite: **`249 / 259` (`96.1%`)** (`230` grass/dirt + `2` vine/sculk air + `17` ice melt, `W15-P01.md:49-50`) + `1` anvil 25% degrade (`W15-P01.md:52`) | **Stochastic RNG Parity**: Independent per-level/chunk RNG seed & section-tick selection order (`docs/BLOCKERS.md:76`) | **OPEN** (`VP-BP09.md` verified grass/ice/crop/copper math; `VP-BP05.md` verified anvil degrade math; RNG stream alignment unresolved) |
| **OD-10** | **P2** | Strict raw packet-order, runtime EID & sound-pitch/seed parity across physical contact/fire/drowning/effect fixtures (`docs/BLOCKERS.md:14-16,75-115`) | **Strict Raw Wire Parity**: `0` strict-certified; `381` drowning / `210` contact / `4` instant_health raw window diffs | **OPEN** (deferred to `VP-QA04` deep audit; `VP-F05.md` fixed `damage_feedback.py` fire/water registry lookup & `damage_per_hit=2.0`) |
| **OD-11** | **P2** | `difftest.py` comparator blind spots (`tools/difftest/difftest.py:510-578,956-993`) & out-of-reach legacy scenarios | **Harness Coverage**: `diff_snapshots` does not compare `pos`, `entities`, `window_id`, `xp_total`, container per-slot items/components, or `0x11` `container_close` / `0x4E` `remove_entities`; `containers_crafting`, `enchant_anvil_brewing`, `combat_mobs` stay out of reach (`y=-60` vs `y=64`) | **PARTIALLY FIXED**: `VP-F05.md` tightened `open_windows` to ordered `type` list (`difftest.py:983-992`), 4-token `tp` bounds, & mob/weather isolation; `VP-F04.md` fixed `difftest_core.py` tuples/NaN/ddmin; `VP-F06.md` added decoders to `java_bot.py` & fixed `tick_lockstep.py`. Unwired gaps (`0x11`, `0x4E`, `0x08` try/except, item NBT, entities, `pos`) remain **OPEN** |
| **OD-12** | **P2** | Unrefreshed live paired verification: 60-scenario suite (`580053d`), full 17-registry paired sweep (`2,923 / 46,955` = `6.23%`), & `1,000`-scenario `--use-oracle` fuzz (`BLOCKERS.md:14-16`, `W15-P02.md:21-33`) | **Verification Currency**: No full re-run after Wave 15 -> Wave 104i or current `VP-*` working-tree edits | **OPEN** (`VP-F07.md` fixed `smithing_trim`, `DataComponentPatch`, `sound_entity` decoders; awaiting orchestrator exclusive lock) |
| **OD-13** | **P3** | Stale docs & minor backlog: 7 `docs/ORACLE_DIFFS*.md` (`2026-11-29`, `CB 0x52` typo), `docs/BLOCKERS.md` (`2026-12-03 @ be4614c`, `64/417` count), optional Bedrock P3 `ICR-BS07-05` (`BLOCKERS.md:17`), manual GUI smoke & crypto review (`BLOCKERS.md:18-19`), `bots20` mean `0.7276` vs `0.50 ms` (`BLOCKERS.md:13`) | **Doc Drift / Non-Gameplay** | **OPEN** (owned by docs-sync / perf / security WPs) |

### Confirmed Previously Fixed (No Longer Open)
- **`/effect clear @s` `health` `20.0` vs `24.0`** (`W15-P01.md:54`, `W15-P02.md:41`): **FIXED** in `2d33fde`, verified `4/4` 0-diff in `W17-T01` & `W18-T05`.
- **`UseItemOn` Cluster 1–2 placement-on-open, blocked-chest, & AABB reach** (`W15-P03.md:67-86`): **FIXED** in `W17-T02` (`12/12` 0-diff).
- **`UseItemOn` adjacent `y+1` air resync & `window_id` increment** (`ORACLE_DIFFS_PLAYER.md:48-72`): **FIXED** (`play_world_place.goose:57`, confirmed in `.cache/vp_w1_core.json`).
- **Frozen player regen (`20.0` vs `18.5`) & frozen snap-back** (`W17-T03.md:76`): **FIXED** in `W17-T11`, verified `4/4` 0-diff in `W18-T05`.
- **Fuzzer `+6` Y-drift & `y-2` dirt reset** (`W18-T05.md:117-120`): **FIXED** in `W18-T04` (`tools/difftest/fuzzer.py:478-487`).
- **Bedrock `ICR-BS07-04`** (`BLOCKERS.md:17`): **FIXED** in `W15-P04` / `W17-T05` (`800db50`).
- **Superflat `y=4` vs `y=-60` floor** (`ORACLE_DIFFS.md:87`): **FIXED** (`SUPERFLAT_SPAWN_Y = -60`, `VP-WG09.md:10-19`; `VP-F02.md` added `"superflat" -> "minecraft:flat"` normalization).

---

## 5. Recommended Next Steps (Integration Gate)

1. **Fix `OD-01`** (`src/protocol/java/play_world_move.goose:327`): Align Creative-mode single-packet movement snap-back with Vanilla Java `26.3`, or update `core_scenarios.json:8` to use `/tp @s 1.5 64.0 1.5` once snap-back parity matches.
2. **Build & re-run the 60-scenario suite + `core_scenarios.json`** under Prime Orchestrator's exclusive lock with `--tick-lockstep --scope-scenario-bounds` after merging `VP-*` working-tree edits (`VP-F02..F09`, `VP-WG01..WG10`, `VP-BP03/07/08/09/10`, `VP-CI03/04/05`).
3. **Investigate `OD-04` (dense `open_windows`) & `OD-05` (`/give` advancement XP)**, then wire `VP-F06`'s remaining `difftest.py` gaps (`0x11`, `0x4E`, `pos`/slot checks).
4. **Regenerate all 7 `docs/ORACLE_DIFFS*.md` files** (fixing `CB 0x52` -> `0x56`) and reconcile `docs/BLOCKERS.md` against `HEAD`.
