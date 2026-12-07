---
wp: VP-QA10R
agent: QA10R
squad: 9
role: Independent QA — Wave-2 Pre-Check Addendum & Honest Gap Refresh
date: 2026-12-06
baseline_head: 3fee7e9
status: done
owned_paths:
  - docs/work/VP-QA10-W2-ADDENDUM.md
---

# VP-QA10 Wave-2 Addendum — Core Oracle Delta, P0/P1 Refresh & G1–G7 Gate Readiness

Read-only addendum to [`docs/work/VP-QA10.md`](VP-QA10.md) comparing `.cache/vp_w1_core.json` against `.cache/vp_w2_core_pre.json` and incorporating the **18 newly landed Wave-1 audit reports** (`VP-PF01/03/04/05/08/09/10`, `VP-PL01/04/05/07/10`, `VP-MB06/09`, `VP-WS02/03/05`, `VP-QA07`) plus the Wave-2 baseline in [`docs/work/VP-WAVE-2-ROSTER.md`](VP-WAVE-2-ROSTER.md). Per strict audit rules, no source or test files were modified and no `goose build`, `goose run`, `goose test`, `server.jar`, `run_ci.py`, `git commit`, or `git push` commands were executed.

---

## 1. Executive Delta Verdict (Wave 1 → Wave 2 Pre-Check)

**Verdict: STILL NOT READY to claim 1:1 Vanilla Java `26.3` (Protocol `777` / DataVersion `5023`) or Bedrock `26.66` (Protocol `2225` / BDS `1.26.66.1`) parity.**

- **Strict Parity Certified Count (`T4`)**: Remains **`0 / 46,955`** (`docs/PARITY.md:17,22`; `docs/BLOCKERS.md:33`).
- **Wave-1 Roster Closure**: Improved from **`73 / 100`** (`VP-QA10.md:20`) to **`91 / 100`** (`+18` reports). **9 Wave-1 WPs remain unsubmitted**: `VP-FX09`, `VP-MB01`, `VP-MB04`, `VP-PF02`, `VP-PF06`, `VP-PF07`, `VP-PL08`, `VP-PL09`, and `VP-QA09` (all scheduled in `VP-WAVE-2-ROSTER.md` Tab 1).
- **Pre-Wave Build & Static Gates**: Prime Orchestrator verified `goose check` (`0` errors), cleaned all `76` redundant `as` cast warnings across `21` `.goose` files, built `.cache/lw_prime_check.exe` (`8,485,376` bytes, SHA-256 `a6a700a4...`), regenerated `tools/codegen/generated_module_index.json` (`519` `.goose` files, `sha256=0679fb955a48`), and passed `check_deps.py`, `check_governance.py`, `wp_status.py --check-ownership`, and `run_ci.py --only-py-tests` (`VP-WAVE-2-ROSTER.md:11-21`). Full Goose unit/standalone suites (`79` suites) and all Wave-2 edits remain pending post-Wave-2 integration.
- **Core Oracle Headline vs. Substance**: Live Java `26.3` `core_scenarios.json` improved from **`5 / 10` 0-diff (`54` diffs)** in `.cache/vp_w1_core.json` to **`7 / 10` 0-diff (`59` diffs)** in `.cache/vp_w2_core_pre.json`. This genuinely closes **`P0-05` (`OD-01` Creative >100 block²/tick snap-back)**, eliminating `5` cascade diffs, **but** exposes two test-validity issues: (a) **`100%` (`59 / 59`)** of remaining diffs are fluid carryover from an uncontained `lava_and_water_cobblestone` scenario (`+9` wall-clock jitter diffs), and (b) `furnace_open_and_smelt` and `chest_open_and_sync` now pass `0-diff` **vacuously** because both servers reject the `124`-block jump and keep the player at `y=-60`, out of reach of the `y=64` containers.
- **New P0 Engineering Findings Surfaced Since `VP-QA10`**: Newly landed Squad 10 audits (`VP-PF03`, `VP-PF08`, `VP-PF09`) uncovered a **Critical** 8-byte stack OOB write in `lw_png_decode_rgba` (`PF08-01`), High native crypto/memory defects (`PF08-02..04`), **P0** stack-frame hazards (`3.03 MiB` `PeerRetx{}`, `~534 KiB` `dtls_reset_slot`, `193.5–195.6 KiB` Overworld gen), and a guaranteed `release.yml` build failure (`tools/packconvert.goose` / `tools/worldstat.goose`).

---

## 2. Exact Comparison: `.cache/vp_w1_core.json` vs `.cache/vp_w2_core_pre.json`

### 2.1 Provenance & Runner Configuration

| Field | `.cache/vp_w1_core.json` (Wave 1) | `.cache/vp_w2_core_pre.json` (Wave 2 Pre) | Delta |
|---|---|---|---|
| `java_oracle_sha1` | `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c` | `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c` | Identical (`mc-26.3/server.jar`) |
| `livingworld_sha256` | `be6217bcab8d6d2835d2005e5fb8befc6e5f05dbbd5ed83466f983f2ed062e3b` | `a6a700a4afefd0d998e65f819f47c2750a16df065028394746a8126b00f02ebd` | Rebuilt (`.cache/lw_prime_check.exe`) |
| `oracle.port` / `boot_seconds` | `20020` / `0.733 s` | `25566` / `0.561 s` | `-0.172 s` boot |
| `oracle.frozen` / `tick_lockstep.enabled` | `false` / `false` | `false` / `false` | Both asynchronous wall-clock |
| `isolation` flags | `spawn_mobs_disabled=true`, `random_tick_speed_zero=false`, `weather_cycle_disabled=true`, `entities_cleared=true` | Identical | No inter-scenario block reset |
| **0-Diff Scenarios** | **`5 / 10`** (`50%`) | **`7 / 10`** (`70%`) | **`+2` scenarios** |
| **Total Diffs** | **`54`** | **`59`** | **`+5` net diffs** (`-5` `OD-01` fixed, `+10` fluid jitter; see breakdown) |

### 2.2 Scenario-by-Scenario Diff Breakdown

| # | Scenario | Area | W1 Diffs | W2-Pre Diffs | Delta | Root Cause / Exact Delta Analysis |
|---|---|---|---:|---:|---:|---|
| 1 | `login_move_and_chunk_load` | `1_java_protocol` | `0` | `0` | `0` | **Behavior improved**: LW `pos` changed `[1.5, 64.0, 1.5]` → `[0.5, -60.0, 0.5]`, now matching Vanilla snap-back (`y=-60.0`) on the `124`-block jump (`OD-01` closed). Comparator ignores `pos` (`VP-QA04.md:15-18`), so both reported `0` diffs. |
| 2 | `sand_falling_on_torch` | `4_block_physics` | `0` | `0` | `0` | Identical `block_updates` (`4,64,4: 4926`, `4,66,4: 0`) and falling-sand entity type `52` at `[4.5, 66.0, 4.5]`. |
| 3 | `lava_and_water_cobblestone` | `4_block_physics` | `0` | `0` | `0` | Both runs placed uncontained water at `(8,64,4)` (`89`) and lava at `(10,64,4)` (`4925`), triggering a cascading water column (`97`) down `y=63..56` that leaks into scenarios 4–10. |
| 4 | `furnace_open_and_smelt` | `6_containers` | `2` | **`0`** | **`-2`** | **Resolved (`OD-01` fix, vacuous pass)**: W1 diffs were `block[2,65,2]: None vs 0` and `open_windows: [] vs [{window_id: 1, type: 14}]`. In W2-pre, both servers stay at `y=-60.0`, so `interact(2,64,2)` is out of reach on both (`open_windows: []`). |
| 5 | `chest_open_and_sync` | `6_containers` | `2` | **`0`** | **`-2`** | **Resolved (`OD-01` fix, vacuous pass)**: W1 diffs were `block[3,65,2]: None vs 0` and `open_windows: [] vs [{window_id: 1, type: 2}]`. In W2-pre, both servers stay at `y=-60.0` (`open_windows: []`). |
| 6 | `piston_chain_and_redstone` | `5_redstone` | `0` | `0` | `0` | Clean 0-diff in both runs. |
| 7 | `enchant_at_15_bookshelves` | `7_items_enchants_xp` | `0` | `0` | `0` | Clean 0-diff in both runs (note: `interact(6,64,6)` also out of reach at `y=-60.0` on both servers). |
| 8 | `anvil_combine` | `6_containers` | `23` | `25` | **`+2`** | W1 `OD-01` diff `block[7,65,2]: None vs 0` **fixed (`-1`)**. Remaining **`25 / 25`** W2-pre diffs are fluid carryover at `x∈[7..9], y∈[58..62], z∈[3..5]` (`0`, `90`, `91`, `92`) vs `22` fluid diffs in W1 (`+3` jitter). |
| 9 | `zombie_vs_player` | `10_combat_mobs` | `17` | `20` | **`+3`** | **`20 / 20`** W2-pre diffs are fluid carryover at `x∈[7..9], y∈[56..60], z∈[3..5]` (`0`, `90`, `91`, `92`), up from `17` fluid diffs in W1 (`+3` jitter). |
| 10 | `crop_growth_ticks` | `4_block_physics` | `10` | `14` | **`+4`** | **`14 / 14`** W2-pre diffs are fluid carryover at `x∈[7..9], y∈[56..58], z∈[3..5]` (`0`, `90`), up from `10` fluid diffs in W1 (`+4` jitter). |
| **Total** | **10 scenarios** | — | **`54`** | **`59`** | **`+5`** | **`5` `OD-01` diffs eliminated (`-5`); fluid carryover jitter shifted `49 → 59` (`+10`). Zero gameplay diffs in `anvil_combine`, `zombie_vs_player`, or `crop_growth_ticks` themselves.** |

### 2.3 Scenario Isolation & Harness Validity Issues Identified

1. **Uncontained Fluid Carryover (`59 / 59` W2-pre diffs)**:
   - Both `.cache/vp_w1_core.json` and `.cache/vp_w2_core_pre.json` ran without `--tick-lockstep` (`tick_lockstep.enabled: false`) and without clearing/isolating blocks between scenarios. The uncontained water column spawned at `(8,64,4)` during scenario 3 (`lava_and_water_cobblestone`) continued flowing down through `y=56..25` across scenarios 4–10, producing asynchronous phase-shifted `block_updates` (`0`, `90`, `91`, `92`).
   - **Working-tree status**: `tools/difftest/scenarios/core_scenarios.json` has since been updated in the working tree (`10` lines changed) to enclose `lava_and_water_cobblestone` in a stone basin at `[20..26, 63..64, 4..8]` with `"bounds": {"min": [19, 62, 3], "max": [27, 66, 9]}` (`water` at `22,64,6`, `lava` at `24,64,6`). This updated scenario file has **not** yet been re-run against the live Java `26.3` oracle.
2. **Vacuous Container / Enchantment Passes Due to `y=-60` Spawn**:
   - Because `core_scenarios.json` runs on `minecraft:flat` (spawn at `y=-60.0`) and `login_move_and_chunk_load` attempts a single `124`-block move to `[1.5, 64.0, 1.5]` that **both** Vanilla Java `26.3` and LivingWorld now reject, the client remains at `y=-60.0` for all subsequent scenarios.
   - Consequently, `interact` steps at `(2,64,2)` (`furnace_open_and_smelt`), `(3,64,2)` (`chest_open_and_sync`), `(6,64,6)` (`enchant_at_15_bookshelves`), and `(7,64,2)` (`anvil_combine`) are `>120` blocks out of reach on **both** servers (`open_windows: []`). These scenarios currently verify `OD-01` movement rejection, **not** live container opening/syncing. To yield valid T3 evidence, scenarios 4, 5, 7, and 8 must `/tp @s` into reach before `interact` (and run under `--tick-lockstep --scope-scenario-bounds`).

---

## 3. Refreshed 5-Tier Parity Rubric (`T0–T4`)

| Tier | Label | Wave-1 Baseline (`VP-QA10.md`) | Wave-2 Pre-Check Status (`2026-12-06`) |
|---|---|---|---|
| **T0** | Static Reference | `46,955 / 46,955` (`100.00%`, `97.95%` auto-gen metadata) | Unchanged (`46,955 / 46,955`) — **not parity evidence** |
| **T1** | Unit / Local Invariant | `VP-*` edits unbuilt | **Partially refreshed**: `goose check` `0` errors, `0` cast warnings, `lw_prime_check.exe` builds, static gates + `--only-py-tests` PASS (`VP-WAVE-2-ROSTER.md:11-21`). Full `79`-suite Goose unit/standalone CI and Wave-2 edits pending post-wave run. |
| **T2** | Paired Runtime Observed | `2,923 / 46,955` (`6.23%`) | Unchanged (`2,923 / 46,955`); no new persisted full-registry JSON sweep yet. |
| **T3** | Deterministic Behavioral Parity | `45/60` (`580053d`); `5/10` core (`vp_w1_core.json`) | `core_scenarios.json` **`7/10`** (`vp_w2_core_pre.json`, `OD-01` fixed; `59` fluid-carryover diffs + vacuous `y=-60` container interacts); full `60`-scenario suite still stale (`580053d`). |
| **T4** | Strict 1:1 Vanilla Parity Certified | **`0 / 46,955`** | **`0 / 46,955`** — blocked by internal P0/P1 defects + external blockers (`RSK-01`, `RSK-02`, manual GUI sign-off, 3rd-party crypto review). |

---

## 4. Refreshed `P0` / `P1` Findings Matrix

### 4.1 `P0` — Release & Core Parity Blockers (Delta vs `VP-QA10.md`)

| ID | Gap & Evidence (`file:line`) | Status vs `VP-QA10` | Wave-2 Owner / External Blocker |
|---|---|---|---|
| **P0-01** | **Java Online-Mode Encryption & Mojang Auth Handshake** (`VP-NET01.md:29-33`, `src/protocol/java/handshake.goose:433-558`) | **OPEN** | Tab 4 `S26` (`HO-NET01-AUTH`) |
| **P0-02** | **Official BDS `1.26.66.1` Authenticated NetherNet Login (`packetId: 1`)** (`docs/BLOCKERS.md:9`, `docs/RISK_REGISTER.md:8` [`RSK-01`]) | **OPEN (External)** | **External blocker (`RSK-01`)**: requires licensed Xbox Live / PlayFab `GameServerToken` |
| **P0-03** | **Overworld Worldgen Exact Parity (`RSK-02`)** (`docs/BLOCKERS.md:10`, `docs/RISK_REGISTER.md:9`: `99.6833%` block states, `15/125` exact chunks) | **OPEN (External/Upstream)** | **External/Upstream blocker (`RSK-02`)**: `steel_bridge.dll` Overworld-only / pure-Goose `DensityGraph` + Jigsaw incomplete |
| **P0-04** | **`keepInventory` Gamerule Unwired & Missing Death Drops/XP** (`VP-PL06.md:63`, `src/command/state/gamerule.goose:21`) | **OPEN** | Tab 6 `S47` (`ICR-VP-PL06`) |
| **P0-05** | **Creative-Mode 124-Block Jump Accepted (`OD-01`)** (`src/protocol/java/play_world_move.goose:327`) | **RESOLVED** | Verified in `.cache/vp_w2_core_pre.json`: LW snaps back to `y=-60.0`, clearing all `5` `OD-01` cascade diffs |
| **P0-06** | **Non-Vanilla Persistence & Missing World/Entity/BE Round-Trip** (`VP-WS06.md:20-26`, `VP-FX10.md:24-35`, `VP-QA08.md:33,44`) | **OPEN** | Wave-2 persistence/world WPs (needs `LWR2`/Anvil BE+entity+`DataVersion 5023` parity) |
| **P0-07** | **Comparator Blind Spots & Disconnected `difftest_core.py`** (`VP-QA04.md:15-18,56-59,75`, `VP-QA01.md:16-30`, `VP-QA02.md:10,70`) | **OPEN** | Wave-2 QA harness WPs |
| **P0-08** | **Fuzzer Crash Blindness & State Leakage** (`VP-QA05.md:54-64`, `VP-QA06.md:28-30`, `tools/difftest/fuzzer.py:720-722,1079-1080`) | **OPEN** | Wave-2 QA fuzzer WPs |
| **P0-09** | **Persistence Crash-Recovery & Player Disk Tests Missing** (`VP-QA08.md:29-33,44-48,55-56`) | **OPEN** | Wave-2 QA persistence test WPs |
| **P0-10** | **Unverified Working-Tree Edits, Remaining `9/100` Wave-1 Audits & Human Sign-Offs** (`VP-WAVE-2-ROSTER.md`, `docs/BLOCKERS.md:18-19`) | **IMPROVED (`91/100`), STILL OPEN** | Tab 1 closes remaining `9` WPs; Prime Orchestrator runs post-Wave-2 build/CI/oracle; **External**: manual GUI walkthrough + 3rd-party crypto review |
| **P0-11** *(NEW)* | **Native C FFI ABI Stack OOB & High Crypto/Memory Defects** (`VP-PF08.md:10-22`): `PF08-01` **Critical** guaranteed 8-byte stack OOB write in `lw_png_decode_rgba` (`lw_outbuf` 24B vs 32B), `PF08-02` High uninitialized `free(ob.data)` in `lw_net.c`, `PF08-03` High non-constant-time RSA-1024 `bn_mod_exp`/`bn_mod_2n` in `lw_crypto_asym.c`, `PF08-04` High negative-len stack underflow in `lw_sha256_hex` (`lw_net_transport.c`) | **NEW — OPEN** | Prime Orchestrator created `src/native/lw_outbuf.h`; Tab 2 `S11–S18` fixing `PF08-01..12` |
| **P0-12** *(NEW)* | **Bedrock & Worldgen Call-Stack Overflow Hazards** (`VP-PF03.md:13-14,49-53`): `ensure_peer_buffers()` (`3.03 MiB` `PeerRetx{}`), `dtls_reset_slot()` (`~534 KiB` incl. `dummy = SctpAssoc{}`), `async_gen_step_nonblocking()` (`195.6 KiB`), `generate_overworld()` (`193.5 KiB`) on Windows 1 MiB default stack | **NEW — OPEN** | Tab 5 `S37–S38` (Bedrock/DTLS); Worldgen stack scratch pending |
| **P0-13** *(NEW)* | **Guaranteed Cross-Platform Release Failure & CI Blind Spots** (`VP-PF09.md:18-55`): `.github/workflows/release.yml:135-136,150-151` references removed `tools/packconvert.goose` & `tools/worldstat.goose`; `ci.yml` lacks `setup-python` / Mojang cache; `run_ci.py:296` misses TinyCC exit codes `134`, `138`, `0xC0000005` | **NEW — OPEN** | Tab 2 `S19–S20` |

### 4.2 `P1` — New & Updated Deterministic Gameplay, Protocol & Harness Divergences

All `12` existing `P1-01..P1-12` items from `VP-QA10.md` remain **OPEN** until Wave-2 fixes are merged and verified on an immutable commit (with Tab 1 `S04`, Tab 4 `S28–S35`, Tab 5 `S36/S39/S42–S45`, Tab 6 `S46–S50`, and Tab 7 `S51–S56` actively targeting `P1-01..P1-09`). Three new `P1` items are added from newly landed reports and the Wave-2 pre-check:

| ID | Gap & Evidence (`file:line`) | Wave-2 Target |
|---|---|---|
| **P1-13** *(NEW)* | **Java Silent TX Truncation & Bedrock Double-Compression / SCTP Ring Wrap** (`VP-PF05.md:12-13,34,42`): `transport_io.goose:236` drops TX bytes on full-buffer `EAGAIN` without `c.tx_error = true`; `RX_BUF_CAP` (`32773`) exceeds `JavaConn.rx_buf` (`32768`); Bedrock `sess_batch_push_*` decompresses and re-compresses `0xFE 0x00` packets; NetherNet `SCTP_RETX_SLOTS = 128 < 256` max single-message segments. | Tab 4 `S27`, Tab 5 `S39/S41` |
| **P1-14** *(NEW)* | **`AgeableMob.AGE_LOCKED` (+1) Metadata Index Shift (`ICR-VP-PL10-01`)** (`VP-PL10.md:36-40`): `Sheep.DATA_WOOL_ID` and `TamableAnimal.DATA_FLAGS_ID` are index `18` (not `17`) in Java `26.3`; pinned at `17` in `constants.goose:26-28` and `tests/test_area08_mobs.goose:1488,1495,1501`. | Tab 4 `S31` (atomic update) |
| **P1-15** *(NEW)* | **`core_scenarios.json` Isolation & Vacuous `y=-60` Container Interacts** (`.cache/vp_w2_core_pre.json`, `tools/difftest/scenarios/core_scenarios.json`): Fluid carryover accounts for `59/59` diffs in `vp_w2_core_pre.json` (basin fix in working tree unverified); `furnace_open_and_smelt`, `chest_open_and_sync`, `enchant_at_15_bookshelves`, and `anvil_combine` interact at `y=64` while player is snapped back at `y=-60`. | Prime Orchestrator / QA harness follow-up |

---

## 5. Refreshed `G1–G7` Gate Readiness Matrix

Every gate remains **binary PASS/FAIL** on a **single immutable post-Wave-2 release commit SHA**:

| Gate | Pass Criterion (Summary) | Wave-1 (`VP-QA10`) | Wave-2 Pre-Check (`2026-12-06`) | Key Delta & Remaining Blockers |
|---|---|---|---|---|
| **G1 — Build, CI & Roster Closure** | Clean `goose build`, `100%` `run_ci.py` PASS (all `79+` Goose suites + `VP-QA08` tests), `0` dep cycles, `release.yml` fixed, `100/100` Wave-1 WPs closed | **FAIL** (`73/100` WPs; unbuilt) | **FAIL** (`91/100` WPs; pre-wave build & `--only-py-tests` PASS) | Improved: `0` cast warnings, `lw_prime_check.exe` built, static gates green. Blocked by `9` remaining WPs, `P0-13` (`release.yml`/CI), and post-Wave-2 full `run_ci.py` run. |
| **G2 — Java `26.3` Gameplay Oracle Suite** | `60/60` 0-diff under `--tick-lockstep --scope-scenario-bounds`; `core_scenarios.json` `10/10` (non-vacuous); `bp3_fire.json` `4/4`; `registry_items_s2` XP `0` diffs; `5/5` combat/damage suites PASS | **FAIL** (`45/60` stale; `5/10` core) | **FAIL** (`45/60` stale; `7/10` core pre-check) | Improved: `P0-05` (`OD-01`) fixed (`5/10 → 7/10`). Blocked by `59` fluid-carryover diffs (re-run basin fix), vacuous `y=-60` container interacts (`P1-15`), `OD-05` XP, `bp3_fire`, and full `60`-scenario refresh. |
| **G3 — Wire Feedback & Coverage Integrity** | `difftest_core.py` wired; full sound/particle/metadata/SetHealth decoding; `COVERAGE_REPORT.md` splits T0/T1/T2/T3/T4; persisted paired runtime JSON | **FAIL** (`0` strict; blind spots) | **FAIL** (unchanged) | Comparator still ignores `pos` (hiding W1 `OD-01` in scenario 1), `raw_packets`, sounds, particles, animations; `2,923/46,955` (`6.23%`) T2 unchanged. |
| **G4 — Live Differential Fuzzing** | `>= 1,000` LW-only + `>= 200` `--use-oracle` expanded-category fuzz scenarios, `0` crashes/unshrunk diffs, `isolate_state=True`, refreshed `docs/FUZZ_REPORT.md` | **FAIL** (dry-run only) | **FAIL** (unchanged) | `docs/FUZZ_REPORT.md` remains `2026-12-03` dry-run; `P0-08` fuzzer crash-log/isolation fixes pending. |
| **G5 — Worldgen & Persistence Parity** | Overworld `100%` chunk & 3D biome parity (`RSK-02`), Nether/End `0` diffs; full BE/entity/tick/`DataVersion 5023` save/reload + corrupt-file quarantine tests | **FAIL** (`99.6833%` OW; LWR2 blocks-only) | **FAIL** (unchanged) | **External/Upstream blocker (`RSK-02`)** (`steel_bridge.dll` `99.6833%`, `15/125` exact chunks) + internal `P0-06`/`P0-09`. |
| **G6 — Protocol, Crossplay, Security & Auth** | Java online-mode E2E (`VP-NET01`), `PF08-01..12` native C/crypto fixes, Bedrock `2225` `7/7` E2E + effect/waterlog fixes, live BDS `1.26.66.1` probe (`RSK-01`), 3rd-party crypto review | **FAIL** (`VP-NET01`, `RSK-01`, crypto review) | **FAIL** (+ `P0-11` `PF08-01..04`, `P0-12` stack frames) | New native C/FFI security (`PF08-01` Critical stack OOB) and stack-frame (`VP-PF03`) defects actively being patched in Wave-2 Tabs 2/4/5. **External blockers**: `RSK-01` (Xbox Live/PlayFab token) and independent 3rd-party crypto review (`docs/BLOCKERS.md:19`). |
| **G7 — Performance, Soak & Retail GUI** | Exclusive A/B/B/A on release SHA (`bots20 < 0.50 ms`, `bots300 < 25 ms`, `0` >50 ms), 1h soak `0` crashes/leaks, manual retail Java `26.3` + Bedrock `26.66` GUI sign-off | **FAIL** (`bots20` `0.7276 ms`; GUI pending) | **FAIL** (unchanged) | `RSK-04` (`bots20` `0.7276 ms` vs `0.50 ms` target) requires post-Wave-2 exclusive benchmark; **External/Human blocker**: manual retail GUI walkthrough (`docs/MANUAL_SMOKE_TEST.md`, incl. Bedrock `v2.4.9` attachable grip check). |

---

## 6. External & Human Sign-Off Blockers (Cannot Be Closed by Autonomous Code Edits Alone)

Even after all 100 Wave-2 subagents land and Prime Orchestrator passes `G1–G4` and internal `G5–G7` items, **4 external/human blockers** prevent an unqualified T4 "1:1 Vanilla Parity Certified" claim unless explicitly closed or scoped out of the release claim:

1. **`RSK-01` — Official BDS `1.26.66.1` Authenticated NetherNet Login** (`docs/BLOCKERS.md:9`, `docs/RISK_REGISTER.md:8`): Requires a licensed, service-authenticated Xbox Live / PlayFab `GameServerToken`. Headless Bedrock fixtures (`7/7`) verify LW protocol invariants (`T1`), not live BDS `1.26.66.1` diffs.
2. **`RSK-02` — Upstream `steel_bridge.dll` Overworld Parity (`99.6833%`, `15/125` Exact Chunks)** (`docs/BLOCKERS.md:10`, `docs/RISK_REGISTER.md:9`): Exact `100%` Overworld chunk SHA-256 parity requires either upstream SteelMC updates (plus Nether/End FFI exports) or full pure-Goose `DensityGraph` + Jigsaw parity cutover.
3. **Manual Retail Client GUI Walkthrough** (`docs/BLOCKERS.md:18`, `docs/MANUAL_SMOKE_TEST.md`): Requires a human operator on retail Java `26.3` and Bedrock `26.66` clients (including `BossEvent 0x4A` cooldown HUD and `v2.4.9` attachable grip visual verification).
4. **Independent 3rd-Party Cryptographic Review** (`docs/BLOCKERS.md:19`): Required before production online-mode / NetherNet security sign-off, even after `PF08-01..12` fixes land.

---

## 7. Verification Notes

- Read-only audit: only `docs/work/VP-QA10-W2-ADDENDUM.md` written; zero source, test, or workflow files modified.
- Zero `goose build`, `goose run`, `goose test`, `server.jar`, `run_ci.py`, `git commit`, or `git push` commands executed.
