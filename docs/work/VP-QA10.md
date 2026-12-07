---
wp: VP-QA10
agent: QA10
squad: 9
role: Independent QA — Final Parity Rubric & Honest Gap Audit
date: 2026-12-06
baseline_head: 3fee7e9
status: done
owned_paths:
  - docs/work/VP-QA10.md
---

# VP-QA10 — Independent Final Parity Rubric & Honest Gap Audit

Read-only synthesis across all **72** existing peer `docs/work/VP-*.md` reports (`VP-MASTER-ROSTER.md` baseline `3fee7e9`), `docs/PARITY.md`, `docs/BLOCKERS.md`, and `docs/RISK_REGISTER.md`. Per mission rules, no source files were edited and no `goose build`, `goose run`, or `server.jar` executions were performed.

## 1. Executive Verdict — Honest Readiness Assessment

**Verdict: NOT READY to claim 1:1 Vanilla Java `26.3` (Protocol `777` / DataVersion `5023`) or Bedrock `26.66` (Protocol `2225` / BDS `1.26.66.1`) parity.**

- **Strict Parity Certified Count**: **`0 / 46,955`** (`docs/PARITY.md:17,22`; `docs/BLOCKERS.md:33`). Static registry reference coverage (`46,955 / 46,955 = 100.00%`) is **`97.95%` (`45,990`) auto-generated metadata references** (`docs/work/VP-QA02.md:10,33`); executable `block_state` steps cover only `2,090 / 35,723` (`5.85%`, `docs/work/VP-QA01.md:18-21`), and `88 / 95` static Java `26.3` registries in `registries.json` are untracked (`docs/work/VP-QA02.md:45-58`).
- **Mission Audit Completion (`VP-WAVE-1`)**: **`73 / 100` WPs** have reports (including `VP-QA10`). **27 WPs remain unsubmitted**: Squad 5 (`VP-MB01, MB04, MB06, MB09`), Squad 6 (`VP-PL01, PL04, PL05, PL07, PL08, PL09, PL10`), Squad 7 (`VP-WS02, WS03, WS05, FX09`), Squad 9 (`VP-QA07, QA09`), and all of Squad 10 (`VP-PF01..PF10`).
- **Verification Currency**: All `VP-*` working-tree code fixes are **unbuilt and untested** under `goose build` / `run_ci.py` (prohibited in worker lanes). Consolidated 60-scenario live Java `26.3` oracle evidence (`45/60` 0-diff, `259` diffs) dates back to Wave 15 (`580053d`, `docs/BLOCKERS.md:14,32`), `docs/ORACLE_DIFFS*.md` dates to `2026-11-29` (`docs/work/VP-QA03.md:27`), and `docs/FUZZ_REPORT.md` records only a `2026-12-03` **dry-run** (`0` live runs, `docs/work/VP-QA05.md:17-18`).

---

## 2. Independent Final Parity Rubric (5-Tier Evidence Hierarchy)

Claims in `docs/PARITY.md` and release notes must strictly distinguish these tiers:

| Tier | Label | Required Evidence | Current Status |
|---|---|---|---|
| **T0** | Static Reference | Mentioned in `coverage_references` or generated registry shard | `46,955 / 46,955` (`100.00%`) — **not parity evidence** (`VP-QA01.md:16-30`, `VP-QA02.md:10`) |
| **T1** | Unit / Local Invariant | Goose unit tests (`run_ci.py`) & headless Bedrock fixtures (`7/7`) pass on current `HEAD` | Strong locally (`18/18` CI prior to `VP-*` edits; `VP-*` edits **unbuilt**) |
| **T2** | Paired Runtime Observed | Live paired Java `26.3` / LW wire packet observed with build SHA-256 provenance | `2,923 / 46,955` (`6.23%`, `BLOCKERS.md:15`, `RISK_REGISTER.md:10`); Wave 18 sweeps not persisted as JSON (`VP-QA01.md:36-38`) |
| **T3** | Deterministic Behavioral Parity | `0` diffs across lockstep state, vitals, inventory, containers, entities, and decoded wire feedback (sound/particle/metadata/animation) | `45/60` on `580053d`; `5/10` on `.cache/vp_w1_core.json` (`VP-QA03.md:45-53`); major comparator blind spots (`VP-QA04.md:15-20`) |
| **T4** | Strict 1:1 Vanilla Parity Certified | T3 + strict raw packet/tick/RNG parity, 100% Overworld chunk SHA-256, online auth, native Anvil/LevelDB persistence, live BDS `1.26.66.1` diffs, manual retail GUI sign-off, and exclusive perf/soak gates | **`0` certified** (`docs/PARITY.md:17,22`) |

---

## 3. Classified Remaining Parity Gaps (`P0` / `P1` / `P2`)

### P0 — Release & Core Parity Blockers

| ID | Gap & Evidence (`file:line`) | Impact |
|---|---|---|
| **P0-01** | **Missing Java Online-Mode Encryption & Mojang Auth Handshake** (`docs/work/VP-NET01.md:29-33`, `VP-NET10.md:49-51`; `src/protocol/java/handshake.goose:433-558`) | `SB_LOGIN_HELLO` jumps straight to `CB_LOGIN_FINISHED`; `s.online_mode` never triggers `CB_LOGIN_HELLO`, RSA/AES-CFB8, or `verify_mojang_has_joined`. Blocks real online Java `26.3` clients. |
| **P0-02** | **Official BDS `1.26.66.1` Authenticated NetherNet Login (`packetId: 1`)** (`docs/BLOCKERS.md:9,24`, `docs/RISK_REGISTER.md:8` [`RSK-01`], `VP-F03.md:61`, `VP-QA03.md:78`) | External auth blocker (requires licensed Xbox Live / PlayFab `GameServerToken`). Zero automated live BDS `1.26.66.1` gameplay diffs exist. |
| **P0-03** | **Overworld Worldgen Exact Parity (`RSK-02`)** (`docs/BLOCKERS.md:10,25`, `docs/RISK_REGISTER.md:9`, `VP-QA03.md:79`, `VP-WG02.md:30-31`, `VP-WG05.md:31`) | `steel_bridge.dll` yields `99.6833%` block-state agreement (`15/125` exact chunks) and lacks Nether/End exports; pure-Goose lacks full `DensityGraph` nodes and Jigsaw piece assembly. |
| **P0-04** | **`keepInventory` Gamerule Unwired & Missing Death Drops/XP** (`docs/work/VP-PL06.md:63`; `src/command/state/gamerule.goose:21`) | `keep_inventory` (default `false`) is never read on death; inventory/armor/offhand/XP are not dropped on death, breaking core Survival rules. |
| **P0-05** | **Creative-Mode 124-Block Jump Accepted (Anticheat Divergence)** (`docs/work/VP-QA03.md:77`, `VP-F05.md:27`; `src/protocol/java/play_world_move.goose:327`) | `>100 block²/tick` snap-back is restricted to Survival/Adventure; Vanilla Java `26.3` snaps back in Creative too (`5` cascade diffs in `.cache/vp_w1_core.json`). |
| **P0-06** | **Non-Vanilla Persistence & Missing World/Entity/BE Round-Trip** (`docs/work/VP-WS06.md:20-26`, `VP-FX10.md:24-35`, `VP-QA08.md:33,44`) | `LWR2` v5/v6 + `level.json` persist blocks + `u8` biomes only (no block entities, entities, scheduled ticks, or lighting; no `DataVersion` in player JSON; `convert.goose` cannot parse real Vanilla Anvil `.mca`). |
| **P0-07** | **Comparator Blind Spots & Disconnected `difftest_core.py`** (`docs/work/VP-QA04.md:15-18,56-59,75`, `VP-QA01.md:16-30`, `VP-QA02.md:10,70`) | `difftest_core.py` has `0` live imports; `diff_snapshots()` ignores `raw_packets`, `pos`, `entities`, `containers`, sounds, particles, and animations; `damage_feedback.py` skips hurt sound `cat/xyz/vol/pitch/seed` and all particles/animations; `COVERAGE_REPORT.md` conflates metadata references (`97.95%`) with executable coverage. |
| **P0-08** | **Fuzzer Crash Blindness & State Leakage** (`docs/work/VP-QA05.md:54-64`, `VP-QA06.md:28-30`; `tools/difftest/fuzzer.py:720-722,1079-1080,1113,1185-1230`) | `lw_proc` pipes `stdout`/`stderr` to `DEVNULL`, does not auto-restart on crash, defaults `isolate_state=False` in standalone mode, and `_issue_signature` matches field-name intersection only. |
| **P0-09** | **Persistence Crash-Recovery & Player Disk Tests Missing** (`docs/work/VP-QA08.md:29-33,44-48,55-56`) | Zero fault-injection tests for non-mutating corrupt v5/v6 chunk decode, region quarantine, `.tmp` recovery, `save/load_player_by_uuid`, or `EnderItems`/Absorption reload invariants. |
| **P0-10** | **Unverified `VP-*` Working-Tree Edits & Missing 27/100 Audits** (`docs/work/VP-MASTER-ROSTER.md`, `docs/BLOCKERS.md:18-19`) | Dozens of `VP-*` code edits remain unbuilt; Squad 10 (`VP-PF01..10`), 7 Squad 6 WPs, 4 Squad 5 WPs, 4 Squad 7 WPs, and `VP-QA07/QA09` are unsubmitted; manual retail Java/Bedrock GUI smoke (`MANUAL_SMOKE_TEST.md`) and independent crypto review (`BLOCKERS.md:19`) remain open. |

### P1 — Deterministic Gameplay, Protocol & Crossplay Divergences

| ID | Gap & Evidence (`file:line`) |
|---|---|
| **P1-01** | **Status Effect Refresh/Upgrade Not Re-Synced & Missing Bedrock 1.21+ Effects** (`docs/work/VP-NET09.md:17-26,47-48`; `src/protocol/crossplay/sync_player_state.goose:176-225`, `entities_effects.goose:27-37`): `synced_effect_mask` suppresses `UpdateMobEffect`/`MobEffect(MODIFY=2)` on upgraded/extended effects; Bedrock Absorption mid-effect branch is empty; Java effects `33..39` map to `0`. |
| **P1-02** | **Empty Block-Entity Network NBT in Java Chunks** (`docs/work/VP-NET03.md:28-29`; `src/protocol/java_packets/chunks.goose:358-361`): `Chunk` lacks per-block-entity NBT payloads (signs, banners, skulls, spawners, chests, campfires, decorated pots). |
| **P1-03** | **Bedrock Single-Block Waterlogging Layer-1 Missing** (`docs/work/VP-NET07.md:36-37`, `VP-NET08.md:34`; `src/protocol/bedrock_packets/chunks_block_actors.goose:170-179`): `encode_update_block` writes layer 0 only, omitting layer-1 liquid updates. |
| **P1-04** | **Bedrock Login Disconnect Dropped Under UDP Loss** (`docs/work/VP-NET06.md:19,42`; `src/protocol/bedrock/handshake.goose:67-76,138`): Sets `active = false` immediately after `send_reliable` without a `pending_disconnect` flush window. |
| **P1-05** | **Container `open_windows` Over-Opening & Double-Chest / Shulker Gaps** (`docs/work/VP-QA03.md:80`, `VP-CI01.md:61`): Extra `OpenScreen (type=2)` in dense bursts (`9 vs 11`, `3 vs 5`); shulker nesting & 9×6 double-chest UI gaps. |
| **P1-06** | **Advancement Reward XP Missing on `/give`** (`docs/work/VP-QA03.md:81`; `W15-P02.md:44,58`): `23` diffs in `registry_items_s2.json` (`xp_level` ref `11` vs cand `0`). |
| **P1-07** | **Redstone, Sculk Sensor, Stonecutter & Mending Gaps** (`docs/work/VP-BP06.md:30-42`, `VP-BP07.md:22,34`, `VP-CI06.md:27`, `VP-CI09.md:28-35`): Missing QC air-gap wakeup, dot/cross wire toggle, `sculk_sensor`/`calibrated_sculk_sensor`, `crafter` comparator output, `stonecutter` recipe matching, and odd-durability Mending XP / orb pickup wiring. |
| **P1-08** | **Fire Spread Lockstep Divergence (`bp3_fire.json`)** (`docs/work/VP-QA03.md:83`; `W18-T05.md:75-81`): `3` diffs under `--tick-lockstep` due to `Level` scheduled-tick RNG stream mismatch (`VP-WG01.md` primitives not yet wired). |
| **P1-09** | **Respawn & Gamerule Gaps (`immediate_respawn`, `respawn_forced`, Spawn Invuln)** (`docs/work/VP-PL06.md:64-66`): `immediate_respawn` unread; `Player` lacks `respawn_forced`/`respawn_angle`; spawn invulnerability `20t` vs Vanilla `60t`. |
| **P1-10** | **Entity Cramming, Mob Spawn Caps & 30-Species Registry Ceiling** (`docs/work/VP-PL02.md:40`, `VP-MB08.md:70-80`): Missing `maxEntityCramming` (`24`, `6.0` HP), `SPAWN_CAT_*` (`AXOLOTLS`/`WATER_AMBIENT`/etc.), per-player `LocalMobCapCalculator`, `time_since_rest` insomnia tracker, and 5-tick vs 1-tick spawn cadence. |
| **P1-11** | **Java Codec & Feedback Harness Gaps** (`docs/work/VP-NET02.md:45-46`, `VP-QA04.md:60-66`, `VP-QA02.md:71-73`): Missing UTF-8 validation/caps in `codec::read_string`; `damage_feedback.py` drops `SetHealth` `food`/`saturation`, single-field `0x09` metadata only, `--damage-types` blocked on LW, `cactus` clock mismatch; `88/95` registries and new Goose tests missing from `COVERAGE_REPORT.md`. |
| **P1-12** | **Unrefreshed Live Fuzzing & High-Risk Mutation Coverage** (`docs/work/VP-QA05.md:65-67`, `VP-QA06.md:46-48`): `docs/FUZZ_REPORT.md` is dry-run only; `fuzzer.py` lacks redstone, pistons, fluids, explosions, full container modes (`2..6`, `-999`), parabolic jumps, multi-client, and Bedrock fuzzing. |

### P2 — Stochastic Variance, Defense-in-Depth & Backlog

| ID | Gap & Evidence (`file:line`) |
|---|---|
| **P2-01** | **Random-Tick & Strict Raw Wire/RNG Parity** (`docs/work/VP-QA03.md:85-86`, `docs/BLOCKERS.md:14-16`): `249/259` (`96.1%`) of W15 60-scenario diffs are stochastic random-tick/ice/anvil RNG; `381` drowning / `210` contact strict raw window diffs remain. |
| **P2-02** | **Hardcoded 24-Section Column & Overworld Sky-Light Mask in Java Chunks** (`docs/work/VP-NET03.md:30-34`; `src/protocol/java_packets/chunks.goose:364-416`): Emits 24 sections + `0x03FFFFFE` sky light even for Nether/End. |
| **P2-03** | **Auth/Transport Defense-in-Depth** (`docs/work/VP-NET01.md:34-38`, `VP-NET06.md:31,43-44`, `VP-NET10.md:39-48`): Deterministic `sessionId` (`uuid ^ 0xA5`), predictable SCTP cookie (`local_tag ^ remote_tag ^ 0x4C574E4E`), `alg: "none"`/empty-sig/omitted `nbf`/`exp` in offline JWT parse, Config `KeepAlive` echoes unknown IDs, DNS rebinding in SkinBridge (`VP-NET09.md:43`). |
| **P2-04** | **Bedrock Codec & Crossplay Minor Gaps** (`docs/work/VP-NET07.md:20,35`, `VP-NET09.md:49`, `VP-FX08.md:35`, `docs/BLOCKERS.md:17`): `StartGame` hardcoded generator/difficulty/truncating `x as i32`, `subchunk_enc` `pal_len == 0` hazard, sound mapping `422/1,991` events, optional P3 `ICR-BS07-05` packets, Bedrock `26.66` coverage matrix (`VP-QA02.md:74`). |
| **P2-05** | **Perf Re-Verification & Doc Drift** (`docs/BLOCKERS.md:13`, `docs/RISK_REGISTER.md:11` [`RSK-04`], `VP-QA03.md:89`): Reconcile `bots20` mean (`0.3805 ms` in `PARITY.md:14` vs `0.7276 ms` in `BLOCKERS.md:13` / `RISK_REGISTER.md:11`) on current `HEAD`; refresh `ORACLE_DIFFS*.md`, `BLOCKERS.md`, `RISK_REGISTER.md`, and `COVERAGE_REPORT.md`. |

---

## 4. Cross-WP Handoffs & Inter-Component Requests (ICRs)

| Handoff / ICR | Source WP | Target Owner / Files | Action Required |
|---|---|---|---|
| `ICR-VP-PL06-01..05` | `VP-PL06` (`:63-71`) | `src/entity/player/types.goose`, `vitals_spawn.goose`, `command/state/gamerule.goose`, `bedrock/play_movement.goose` | Wire `keepInventory` drops/XP, `immediate_respawn`, `respawn_forced`/`respawn_angle`, `60t` spawn invuln, world-aware Bedrock respawn, `wb.warning_time * 20`. |
| `ICR-PL02-01..04` | `VP-PL02` (`:83-86`) | `protocol/{java,bedrock}/play_*`, `server_loop.goose`, `mob/brain.goose`, `vitals_{env,damage}.goose` | Wire anticheat movement/Creative snap-back (`OD-01`), posture `player_eye_height`, `spatial::Body` height, and entity cramming (`24` / `6.0` HP). |
| `HO-NET01-AUTH` | `VP-NET01` (`:29-33`), `VP-NET10` (`:49-51`) | `src/protocol/java/handshake.goose` + `src/core/auth/crypto.goose` | Wire `CB_LOGIN_HELLO`, `SB_LOGIN_KEY` (RSA-1024 + AES-128-CFB8), and `verify_mojang_has_joined` when `s.online_mode == true`. |
| `HO-NET07-NET08` | `VP-NET08` (`:34`), `VP-NET07` (`:36-37`) | `src/protocol/bedrock_packets/chunks_block_actors.goose` + `crossplay/blocks.goose` | Emit companion layer-1 `UpdateBlock` for waterlogged block state changes. |
| `HO-MB07-SERVER` | `VP-MB07` (`:100-106`) | `src/server/tick_boss_raid.goose` (`:197, 233`) | Fix Ender Dragon boss bar color/flags and Wither spawn-invuln bar progress (`1.0 - invuln/220.0`). |
| `HO-WG03-WG07-WG09` | `VP-WG03` (`:56`), `VP-WG07` (`:59,63`) | `src/world/terrain/{noise,overworld,dimensions_nether,dimensions_end}.goose`, `entity/boss/dragon.goose` | Cut over terrain generators to audited `worldgen/{biome,end,carver,surface}` primitives & End island erosion/gateways. |
| `HO-WS06-NET03-FX10` | `VP-WS06` (`:20-26`), `VP-NET03` (`:28-29`), `VP-FX10` (`:24-27`) | `src/world/{chunk,persistence,convert}*`, `java_packets/chunks.goose` | Add chunk block-entity NBT storage, Anvil `.mca` / `level.dat` parity, and `DataVersion 5023` in player saves. |
| `HO-F04-QA04-QA05` | `VP-F04`, `VP-QA04` (`:75`), `VP-QA05` (`:63-67`) | `tools/difftest/{difftest,damage_feedback,fuzzer,coverage_report,runtime_coverage}.py` | Wire `difftest_core.py` into live runners, decode sound/particle/metadata/chunk-palette fields, split coverage tiers, and fix fuzzer crash logs/isolation/shrinker signature. |

---

## 5. Concrete Pass/Fail Gates Required Before Claiming Java `26.3` / Bedrock `26.66` Parity

Every gate below is **binary PASS/FAIL** and must be verified on a **single immutable release commit SHA** with provenance-bound logs:

| Gate | Requirement (Pass Criterion) | Current |
|---|---|---|
| **G1 — Build, CI & Roster Closure** | `goose build` clean; `python tools/cli/run_ci.py` `100%` PASS (incl. all `VP-*` edits & new `VP-QA08` persistence/fault tests); `check_deps.py` `0` cycles/violations; `100/100` `VP-*` WPs closed. | **FAIL** (`73/100` WPs; `VP-*` edits unbuilt) |
| **G2 — Java `26.3` Gameplay Oracle Suite** | `60/60` scenarios `0` deterministic diffs under `--tick-lockstep --scope-scenario-bounds`; `core_scenarios.json` `10/10` (`OD-01` fixed); `bp3_fire.json` `4/4`; `registry_items_s2` XP `0` diffs; `5/5` combat/fall/respawn/drowning/effect suites PASS. | **FAIL** (`45/60` on stale `580053d`; `5/10` core; `2/4` fire) |
| **G3 — Wire Feedback & Coverage Integrity** | `difftest_core.py` wired into live runners; `damage_feedback.py` validates full sound (`cat/xyz/vol/pitch/seed`), `SetHealth` (`food`/`saturation`), multi-field metadata, and particles/animations; `COVERAGE_REPORT.md` splits Static vs Executable vs Strict Oracle; paired runtime JSON artifact persisted covering all 17 + missing core registries. | **FAIL** (`0` strict certified; comparator blind spots) |
| **G4 — Live Differential Fuzzing** | `>= 1,000` `livingworld-only` + `>= 200` `--use-oracle` fuzz scenarios across expanded categories (redstone, pistons, fluids, full containers, combat) with `0` crashes, `0` unshrunk divergences, `isolate_state=True`, captured logs, refreshed `docs/FUZZ_REPORT.md`. | **FAIL** (`docs/FUZZ_REPORT.md` is dry-run only) |
| **G5 — Worldgen & Persistence Parity** | Overworld `100%` chunk block-state & 3D biome parity against Java `26.3` (closing `RSK-02`), Nether/End `0` diffs; save/reload round-trip verified for blocks, block entities, entities, tickets, `DataVersion 5023` player/level saves, and corrupt-file quarantine. | **FAIL** (`99.6833%` Overworld; LWR2 blocks-only) |
| **G6 — Protocol, Crossplay & Auth** | Java `26.3` online-mode encryption + Mojang `hasJoined` E2E PASS (`VP-NET01`); Bedrock `26.66` (`2225`) `7/7` E2E PASS + effect refresh/layer-1 waterlogging fixed; live authenticated BDS `1.26.66.1` parity probe PASS (`RSK-01`, or explicitly scoped out of claim if external auth unavailable); independent crypto review documented (`BLOCKERS.md:19`). | **FAIL** (`VP-NET01` unimplemented; `RSK-01` open; crypto review open) |
| **G7 — Performance, Soak & Retail GUI** | Exclusive-slot A/B/B/A on release SHA: `bots20` mean `< 0.50 ms`, `bots300` `< 25 ms` (`0` ticks `> 50 ms`), 1-hour multi-bot soak `0` crashes/leaks; manual retail Java `26.3` + Bedrock `26.66` GUI smoke test signed off (`docs/MANUAL_SMOKE_TEST.md`). | **FAIL** (needs release-SHA refresh & manual GUI sign-off) |

---

## 6. Verification Notes

- Read-only audit: zero source, test, or tool files modified; only `docs/work/VP-QA10.md` written.
- Zero `goose build`, `goose run`, or `server.jar` invocations executed.
