# Bug-Hunter Round 1 Baseline (`W14-10`)

> **Honest Campaign Status**: This document records the initial **build-free foundation baseline** for [`plan/Bug-Hunter.md`](../../plan/Bug-Hunter.md) produced alongside **Vanilla Parity Wave 14** at commit `3fee7e9`. Only `1 / 100` logical agent assignments (`W14-10`) has executed to seed the persistent database [`docs/work/bugs.json`](bugs.json) with already-verified open items. The full 100-agent Round 1 discovery wave remains **gated** behind the entry criteria in [`PLAN-AUDIT-BUG-HUNTER.md`](PLAN-AUDIT-BUG-HUNTER.md) (Vanilla Parity Wave 14 build/CI closure, exclusive benchmark/soak slot, and native C99 sanitizer/fuzzer enablement).

## Authoritative Sources & Scope Notes

- **Canonical Plan & Audit**: [`plan/Bug-Hunter.md`](../../plan/Bug-Hunter.md) (§§3, 4, 5, 10, 11, 12, 16, 17) and [`PLAN-AUDIT-BUG-HUNTER.md`](PLAN-AUDIT-BUG-HUNTER.md).
- **Persistent Database**: [`docs/work/bugs.json`](bugs.json) (`schema_version: 1.0.0`, 17 required record fields = 15 §12 mandatory fields + `repro_signature` + `root_cause_signature`, 9-state §5 pipeline + off-pipeline `blocked` quarantine).
- **Live Java 26.3 Oracle Evidence**: `.cache/tmp/core_oracle_w12_lockstep.json` (Java 26.3, protocol `777`, `server.jar` SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, candidate SHA-256 `5d037c54268337851fcb8c8a49b0df989313a61ab7f9e1444b48f5a020082566`, `10/10` scenarios executed, `0` suite errors, `3` diffs across `2` scenarios, `8/10` clean `0`-diff) cross-checked against non-lockstep `.cache/tmp/core_oracle_w12.json`.
- **Deferred Parity & Risk Registers**: [`VP-WAVE-12-PLAN.md`](VP-WAVE-12-PLAN.md) (§4), W13 ICRs, [`docs/RISK_REGISTER.md`](../RISK_REGISTER.md), [`docs/BEDROCK_LOGIN_EVIDENCE.md`](../BEDROCK_LOGIN_EVIDENCE.md), [`docs/WORLDGEN_PARITY_REPORT.md`](../WORLDGEN_PARITY_REPORT.md), and [`docs/PERF_LOG.md`](../PERF_LOG.md).
- **Excluded (Already Resolved / Not Open Bugs)**:
  - `src/world/worldgen/noise.goose:54-68` already implements `fade_f64` / `lerp_f64` / `grad_dot_f64`; excluded from seeding.
  - Non-lockstep `zombie_vs_player` 1-tick gravity timing delta (`64.0` vs `63.92` in `.cache/tmp/core_oracle_w12.json`) resolves under `--tick-lockstep`; excluded from seeding.

## Squad Mapping (Squads 01–10 / Agents 001–100)

| Squad | Agent IDs | Domain (`plan/Bug-Hunter.md` §3) | Seeded | Records |
|---|---|---|---:|---|
| `SQ01` | `001–010` | Java protocol | 2 | `BH-R1-004` (`P1`), `BH-R1-010` (`P3`) |
| `SQ02` | `011–020` | Bedrock protocol | 1 | `BH-R1-014` (`P1`, `blocked` / `RSK-01`) |
| `SQ03` | `021–030` | World and storage | 2 | `BH-R1-012` (`P3`), `BH-R1-015` (`P1`, `blocked` / `RSK-02`) |
| `SQ04` | `031–040` | Blocks and simulation | 2 | `BH-R1-003` (`P3`, `suspected`), `BH-R1-011` (`P2`) |
| `SQ05` | `041–050` | Entities and AI | 2 | `BH-R1-007` (`P2`), `BH-R1-008` (`P2`) |
| `SQ06` | `051–060` | Player mechanics | 1 | `BH-R1-005` (`P2`) |
| `SQ07` | `061–070` | Gameplay systems | 3 | `BH-R1-001` (`P1`), `BH-R1-002` (`P1`), `BH-R1-009` (`P2`) |
| `SQ08` | `071–080` | Security and correctness | 2 | `BH-R1-006` (`P2`), `BH-R1-013` (`P2`) |
| `SQ09` | `081–090` | Performance and stability | 1 | `BH-R1-016` (`P2`, `blocked` / `RSK-04`) |
| `SQ10` | `091–100` | Independent quality assurance | 0 | Reserved for §10 independent verification (`verification_agent != fix_agent`) |
| **Total** | **`001–100`** | **10 Squads** | **16** | **12 active confirmed + 3 blocked confirmed + 1 suspected + 0 hypotheses** |

## Round 1 Entry-Gate Checklist

| Gate | Status | Notes |
|---|---|---|
| Persistent `bugs.json` schema + 17 required fields | **Done (`W14-10`)** | Validated by `tools/cli/bug_db.py validate` (`0` errors) |
| Deduplication check (`repro_signature`, `root_cause_signature`) | **Done (`W14-10`)** | Validated by `tools/cli/bug_db.py dedup-check` (`0` collisions) |
| 9-state lifecycle + `blocked` quarantine + §10 verifier isolation | **Done (`W14-10`)** | Covered by `tools/cli/test_bug_db.py` (`unittest`) |
| Vanilla Parity Wave 14 `goose build` + `run_ci.py` gate | **Pending** | Exclusive Prime Orchestrator slot required after build-free W14 workers finish |
| Exclusive `bots20 --abba` + 1h soak re-baseline | **Pending** | Tracked under `BH-R1-016` (`RSK-04`) |
| Full 100-agent Round 1A launch | **Gated** | Launches only after Wave 14 parity closure |

## Generated Round 1 Summary (`bug_db.py report`)

The section below is generated directly from `py -X utf8 tools/cli/bug_db.py report docs/work/bugs.json`.

<!-- BEGIN:BUG_DB_REPORT -->
### Bug-Hunter Campaign Round 1 Summary

- **Round Identifier**: `R1` (schema `1.0.0`)
- **Baseline Commit**: `3fee7e9`
- **Last Updated (UTC)**: `2026-12-07T00:35:00Z`
- **Agents Assigned / Executed**: `100` logical assignments / `1` executed
- **Targets**: java: `26.3 (Protocol 777, DataVersion 5023)`; bedrock: `26.66 / 1.26.66 (Protocol 2225, BDS 1.26.66.1)`
- **Campaign Status**: Round 1 persistent DB baseline initialized in parallel with Vanilla Parity Wave 14 (build-free seeding of verified open items only; full 100-agent Round 1 discovery gated behind Vanilla Parity closure per PLAN-AUDIT-BUG-HUNTER.md §4).

### Bucket & Severity Overview

| Bucket | Count |
|---|---:|
| `confirmed` (active) | 12 |
| `confirmed` (`blocked`) | 3 |
| `suspected` | 1 |
| `hypotheses` | 0 |
| **Total** | **16** |

| Severity | Total | Outstanding (Non-Closed) |
|---|---:|---:|
| `P0` | 0 | 0 |
| `P1` | 5 | 5 |
| `P2` | 8 | 8 |
| `P3` | 3 | 3 |
| `P4` | 0 | 0 |

### Confirmed Defects (Active)

| Bug ID | Sev | Status | Module | Ref | Summary |
|---|---|---|---|---|---|
| `BH-R1-001` | `P1` | `root_cause_identified` | `protocol.java.play_world_interact` | `core_oracle_w12_lockstep:enchant_at_15_bookshelves` | Enchanting Table open omits initial CB_PLAY_SET_CONTENT (38 slots) |
| `BH-R1-002` | `P1` | `root_cause_identified` | `protocol.java.play_world_interact` | `core_oracle_w12_lockstep:anvil_combine` | Anvil and generic workstations omit initial CB_PLAY_SET_CONTENT (39 slots) |
| `BH-R1-004` | `P1` | `root_cause_identified` | `protocol.java.handshake` | `ICR-PL08-01` | Java login handshake lacks IP-ban enforcement (`peer_ip` missing on `JavaConn`) |
| `BH-R1-005` | `P2` | `root_cause_identified` | `protocol.crossplay.reach` | `ICR-PL02-02` | Pose-aware block reach not wired at 18 protocol call sites |
| `BH-R1-006` | `P2` | `root_cause_identified` | `protocol.java.play_world_place` | `ICR-PL08-03` | Duplicate Java spawn protection logic & missing Bedrock spawn protection SSoT |
| `BH-R1-007` | `P2` | `root_cause_identified` | `entity.combat_sim` | `VP-PL04` | Missing `PROJ_ENDER_PEARL` and `PROJ_WIND_CHARGE` projectile kinds |
| `BH-R1-008` | `P2` | `root_cause_identified` | `entity.boss.dragon` | `ICR-W13-04-01` | Ender Dragon boss fight hardcodes exit podium Y (64/68) instead of dynamic `end_exit_podium_y... |
| `BH-R1-009` | `P2` | `root_cause_identified` | `command.handlers.world_border` | `VP-WS07` | `/data` command missing `block`, `entity`, and `modify` operations |
| `BH-R1-011` | `P2` | `root_cause_identified` | `world.weather` | `VP-WS01` | `WeatherState::tick` not aligned with `VanillaWeatherCycle` |
| `BH-R1-013` | `P2` | `root_cause_identified` | `server.extension_host` | `W13-02->W13-01` | W13 IPC sidecar `rt.sidecars` auto-spawn wiring incomplete (`W13-02` -> `W13-01`) |
| `BH-R1-010` | `P3` | `root_cause_identified` | `protocol.java_packets.damage_feedback` | `VP-FX09` | Parameterized particle payloads emit static defaults in `encode_level_particles_full` |
| `BH-R1-012` | `P3` | `root_cause_identified` | `world.convert` | `VP-FX10` | Missing native GZip (type 1) and LZ4 (type 4) Java Anvil chunk decompression |

### Open Critical Issues (P0 / P1 Active)

- **`BH-R1-001` (`P1`, `root_cause_identified`)**: Enchanting Table open omits initial CB_PLAY_SET_CONTENT (38 slots) (`src/protocol/java/play_world_interact.goose:312-314`)
- **`BH-R1-002` (`P1`, `root_cause_identified`)**: Anvil and generic workstations omit initial CB_PLAY_SET_CONTENT (39 slots) (`src/protocol/java/play_world_interact.goose:380-396`)
- **`BH-R1-004` (`P1`, `root_cause_identified`)**: Java login handshake lacks IP-ban enforcement (`peer_ip` missing on `JavaConn`) (`src/protocol/java/types.goose:32`)

### Suspected Defects

| Bug ID | Sev | Status | Module | Summary |
|---|---|---|---|---|
| `BH-R1-003` | `P3` | `reproduced` | `tools.difftest.isolation` | Stochastic grass-to-dirt randomTick decay under bookshelves in `enchant_at_15_bookshelves` |

### Unverified Hypotheses

_None recorded (zero speculative entries seeded)._

### Verified Fixes

_0 fixes verified in this baseline snapshot._

### Blocked Tasks

| Bug ID | Sev | Ref | Module | Blocker Reason |
|---|---|---|---|---|
| `BH-R1-014` | `P1` | `RSK-01` | `protocol.bedrock.oracle` | RSK-01 external auth blocker: requires licensed Xbox Live / PlayFab GameServerToken for official BDS 1.26.66.1 live oracle login. |
| `BH-R1-015` | `P1` | `RSK-02` | `world.worldgen.steel_bridge` | RSK-02 upstream dependency blocker: requires updated upstream SteelMC steel_bridge.dll (Overworld 99.6833% / 15-of-125 chunk hashes; missing Nether+End exports). |
| `BH-R1-016` | `P2` | `RSK-04` | `server.perf.tick_latency` | RSK-04 host-exclusivity blocker: requires quiet exclusive Prime Orchestrator benchmark window after active worker waves finish and build gate passes. |

### Regression Results

Live Java 26.3 lockstep oracle (.cache/tmp/core_oracle_w12_lockstep.json): 10/10 scenarios executed, 0 suite errors, 3 total diffs across 2 scenarios (enchant_at_15_bookshelves: 2 diffs [BH-R1-001, BH-R1-003]; anvil_combine: 1 diff [BH-R1-002]; 8/10 clean 0-diff). Full post-W13/W14 goose build and run_ci.py gate pending exclusive Prime Orchestrator slot.

### Performance Measurements

Historical bots20 mean MSPT diverged (0.3805 ms at 678be9b vs 0.7276 ms at 2d1e118; target < 0.50 ms — tracked as blocked BH-R1-016 / RSK-04). 1h soak at e0b2bc8 passed (3600.219 s, 0 crashes, RSS 12.793 -> 9.879 MiB).

### Continuous Metrics (§16)

| Metric | Value |
|---|---|
| `confirmed_bugs_discovered` | 15 |
| `bugs_reproduced` | 13 |
| `bugs_fixed` | 0 |
| `bugs_independently_verified` | 0 |
| `bugs_reopened` | 0 |
| `outstanding_p0_p4` | P0:0, P1:5, P2:8, P3:3, P4:0 |
| `regression_tests_added` | 0 |
| `coverage_improvements` | Baseline: 2,923 / 46,955 persisted paired runtime entries (RSK-03); static-vs-runtime split preserved |
| `fuzzing_executions` | 0 |
| `distinct_failure_signatures` | 16 |
| `memory_consumption` | 1h soak RSS 12.793 -> 9.879 MiB (e0b2bc8 baseline; post-W14 re-soak pending) |
| `tick_latency_percentiles` | bots20 historical mean 0.3805 ms (678be9b) vs 0.7276 ms (2d1e118); post-W8 --abba pending (RSK-04) |
| `cpu_usage` | not_measured (exclusive benchmark slot required on 8C/15.7GB host) |
| `crash_frequency` | 0 crashes in 3600.219 s e0b2bc8 soak; live W14 soak pending |
| `agent_utilization` | 1 / 100 logical assignments (W14-10 foundation seeding only; Wave 1A 90-agent discovery pending entry gate) |
| `blocked_tasks` | 3 |

### Next-Round Investigation Priorities

1. Close P1 live Java 26.3 oracle container-sync diffs BH-R1-001 (Enchanting Table 38-slot CB_PLAY_SET_CONTENT) and BH-R1-002 (Anvil/workstations 39-slot CB_PLAY_SET_CONTENT).
2. Isolate randomTickSpeed=0 in difftest oracle harness to verify and clear suspected BH-R1-003 (grass decay under bookshelves in enchant_at_15_bookshelves).
3. Close P1 Java IP-ban gap BH-R1-004 (ICR-PL08-01 peer_ip capture on JavaConn).
4. Wire deferred P2 parity/runtime gaps (BH-R1-005..009, BH-R1-011, BH-R1-013) after Vanilla Parity Wave 14 passes exclusive build/CI gate.
5. Run exclusive post-Wave-8 bots20 --abba re-benchmark (BH-R1-016 / RSK-04) and enable native C99 ASan/UBSan + libFuzzer before full 100-agent Round 1A launch.
<!-- END:BUG_DB_REPORT -->

## CLI Quick Reference

```powershell
py -X utf8 tools/cli/bug_db.py validate docs/work/bugs.json
py -X utf8 tools/cli/bug_db.py dedup-check docs/work/bugs.json
py -X utf8 tools/cli/bug_db.py stats docs/work/bugs.json
py -X utf8 tools/cli/bug_db.py report docs/work/bugs.json --out docs/work/BUG-HUNTER-R1-SUMMARY.md
py -X utf8 tools/cli/test_bug_db.py -v
```
