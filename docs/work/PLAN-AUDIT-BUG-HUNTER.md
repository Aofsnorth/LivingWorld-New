# Plan Audit & Phased Execution Blueprint: `plan/Bug-Hunter.md`

- **Document ID**: `PLAN-AUDIT-BUG-HUNTER`
- **Auditor**: Agent `W3-03` (`S24`, lane `sub_28` — read-only audit)
- **Date**: `2026-12-06` (`Asia/Jakarta`, UTC+7)
- **Baseline HEAD**: `main` @ `3fee7e941a60ae4be3fcb2c3d3bb164863729e3b` (`3fee7e9`, `docs(readme): sync wave 104i status`)
- **Source Plan**: `plan/Bug-Hunter.md` (554 lines, 16,146 bytes)
- **Strict Sequencing Rule**: **`plan/Bug-Hunter.md` MUST execute strictly AFTER `plan/Vanilla-Parity.md` reaches closure on `main`.**
- **Mode**: Read-only code & plan audit (no source/test files modified; no `goose build`, `goose run`, `goose test`, `server.jar`, `run_ci.py`, or `git commit` executed).

---

## 1. Executive Verdict & Sequencing Gate

| Dimension | Verdict | Evidence |
|---|---|---|
| **Campaign Execution Progress** | **`0%` executed** (`0` rounds) | No `docs/BUGS*`, `docs/CAMPAIGN*`, or persistent bug DB exists; `plan/Bug-Hunter.md` was added on `2026-12-06` and has not been started. |
| **Foundational Infrastructure Readiness** | **`~55%` ready** | Governance (`AGENTS.md`, `docs/ORCHESTRATOR_SQUADS.md`, `docs/SUBAGENT_RULES.md`, `docs/OWNERSHIP.md`), `79` `tests/test_*.goose`, `17` `tools/difftest/test_*.py`, `6` `tools/cli/test_*.py`, `65` scenario JSON suites, `fuzzer.py`, `difftest.py`, `worldgen_diff.py`, and `103` `docs/work/VP-*.md` audit reports exist. |
| **Readiness to Launch Round 1 Today** | **`BLOCKED` (Do NOT start yet)** | Must wait until `plan/Vanilla-Parity.md` Wave 2 lands on `main` AND P0 comparator/CI/security blind spots (`VP-QA09`, `VP-PF08`, `VP-PF09`, `VP-QA10`) are closed. |

### Why `Bug-Hunter.md` Must Run Strictly AFTER `Vanilla-Parity.md`
1. **Active Wave-2 Churn**: `VP-WAVE-2-ROSTER.md` dispatches 100 subagents across all core subsystems (`src/native/`, `src/protocol/`, `src/entity/`, `src/world/`, `src/gameplay/`, `src/command/`, `src/server/`). Launching an autonomous bug-hunting loop concurrently would collide with Wave-2 file ownership and file hundreds of duplicate bugs against already-assigned `VP-*` work packages.
2. **Unbuilt Baseline**: Per `VP-QA10.md`, working-tree edits from Wave 1/Wave 2 are unbuilt and unverified until Prime Orchestrator runs the exclusive `goose build` / `run_ci.py` / Java `26.3` oracle verification gate.
3. **False-Green Comparators**: Per `VP-QA09.md`, `tools/difftest/` currently has P0 comparator blind spots (`difftest.py:diff_snapshots()` ignores `pos`, `entities`, `containers`, `saturation`, `xp_total`, `chat_messages`, `disconnected_reason`; `worldgen_diff.py` exits `0` at 0% parity; `fuzzer.py` silently attaches to stale port listeners; `damage_feedback.py --check-feedback` skips cross-trace diffing). Running `Bug-Hunter.md` Squad 10 verification on top of false-green comparators would produce unreliable `CLOSED` verdicts.
4. **Missing Native Sanitizers & Persistent DB**: `PLAN-AUDIT-CRYPTO-CHANGER.md` confirms **0 sanitizers** (`ASan`/`UBSan`/`TSan`/`MSan`) and **0 libFuzzer/AFL** harnesses in CI, and no machine-readable bug database (§12) exists yet.

---

## 2. Section-by-Section Audit of `plan/Bug-Hunter.md` vs Current Repo State

| Plan Section | Requirement | Current Repo Status | Verified Gaps & `VP-*.md` Cross-References |
|---|---|---|---|
| **§1 Repo Initialization** (`L11-24`) | Read `AGENTS.md`, `ORCHESTRATOR_SQUADS.md`, `SUBAGENT_RULES.md`, `OWNERSHIP.md`, ADRs; establish test/perf baseline; verify against active source | **`PARTIAL` (65%)** | All 4 governance docs exist (`docs/OWNERSHIP.md` refreshed Dec 6). However, `VP-QA10.md` flags stale `docs/ORACLE_DIFFS*.md` (Nov 29), dry-run-only `docs/FUZZ_REPORT.md` (Dec 3), and conflicting `bots20` MSPT figures (`0.3805 ms` vs `0.7276 ms`). |
| **§2–§3 100 Subagents / 10 Squads** (`L26-163`) | 100 distinct identities across 10 squads (Java, Bedrock, World/Storage, Blocks/Sim, Entities/AI, Player, Gameplay, Security, Perf/Stability, Independent QA) | **`READY` (Design Proven)** | `docs/ORCHESTRATOR_SQUADS.md` and `docs/work/VP-WAVE-2-ROSTER.md` already prove 100-slot wave scheduling with disjoint ownership and port ranges (`20000–29999`). Note taxonomy delta: `Bug-Hunter.md` separates Java (Squad 01) and Bedrock (Squad 02), adds dedicated Security (Squad 08), and keeps Independent QA (Squad 10). |
| **§4, §18 Infinite Campaign Loop** (`L165-204`, `L515-541`) | Continuous Round 1 -> Round N loop with checkpoint/resume | **`MISSING` (0%)** | No campaign loop driver, round state file, or checkpoint/resume manifest exists. |
| **§5 Mandatory Bug-Fixing Pipeline** (`L206-226`) | 9-state lifecycle (`DISCOVERED -> ... -> INDEPENDENTLY VERIFIED -> INTEGRATED -> CLOSED`) | **`MISSING` (0%)** | Not yet mechanized; `tools/cli/wp_status.py` tracks work packages, not bug lifecycle states or verification signatures. |
| **§6–§7 Discovery Methods & Depth Escalation L1–L10** (`L228-281`) | Static, fuzz, property, differential, concurrency, fault injection, save/load, soak, CPU/mem profiling | **`PARTIAL` (40%)** | Exists: `79` Goose suites, `65` difftest JSON suites, `fuzzer.py`, `worldgen_diff.py`, `sctp_loss_harness.py`, `security_recovery_verify.py`, `bench/`. Missing/Broken: live fuzzer runs (`VP-QA05.md`), comparator blind spots (`VP-QA09.md`), persistence crash-recovery/quarantine fault tests (`VP-QA08.md`), C99 sanitizers & libFuzzer (`PLAN-AUDIT-CRYPTO-CHANGER.md`). |
| **§8 Patch Isolation** (`L283-305`) | Unique agent IDs, worktrees/branches, temp dirs, ports, zero file collisions | **`PARTIAL` (70%)** | Port ranges and ownership rules are codified in `docs/SUBAGENT_RULES.md` §4 & `docs/ORCHESTRATOR_SQUADS.md`. In practice on Windows 16 GB RAM, concurrent `goose build` / `server.jar` OOMs/races, so Prime Orchestrator serializes builds/oracles (`VP-WAVE-2-ROSTER.md`). |
| **§9 Strict Engineering Rules** (`L307-328`) | No disabled tests, no swallowed errors, no fabricated numbers, root-cause fixes | **`PARTIAL` (60%)** | Codified in `AGENTS.md` §6, but `VP-QA09.md` found silent `except Exception: pass` in `difftest.py` packet decoders/cleanup and `worldgen_diff.py` biome registry parsing; `VP-PF09.md` found silent `SkipTest` in `test_crypto_native.py`. |
| **§10 Independent Verification** (`L330-350`) | Fix author != verifier; Squad 10 reproduces, reviews, runs regression + alt inputs + perf check | **`PARTIAL` (50%)** | `VP-QA01..QA10` established the independent QA pattern, but no automated verifier handoff queue or pre/post reproduction artifact schema exists. |
| **§11 Severity Classification** (`L352-394`) | P0–P4 taxonomy | **`READY` (100%)** | Directly aligns with `VP-QA10.md` (P0–P2) and `VP-PF08.md` (Critical/High/Medium/Low). |
| **§12 Persistent Bug Database** (`L396-428`) | Durable machine-readable DB with 15 required fields, root-cause dedup, confirmed/suspected/hypothesis separation | **`MISSING` (0%)** | No `bugs.json` / `bugs.jsonl` or schema validator exists in the repo. |
| **§13 Adaptive Resource Management** (`L430-452`) | Wave throttling for host CPU/RAM/ports/compiler memory | **`READY` (85%)** | Proven by `VP-WAVE-2-ROSTER.md` (light read/edit waves in parallel; exclusive Prime Orchestrator slot for builds, CI, oracles, and benchmarks). |
| **§14 Anti-Stagnation Protocol** (`L454-472`) | Track lowest coverage, defect clusters, repeated root causes, escalate after 3 empty rounds | **`PARTIAL` (30%)** | `coverage_report.py` + `runtime_coverage.py` exist, but `VP-QA09.md` & `VP-QA02.md` show `coverage_report.py` inflates static coverage via cross-registry regex and comments and lacks `88/95` registries. |
| **§15 Integration Gates** (`L474-490`) | Compile, unit, integration, pre/post regression, independent verify, perf <= 5% regression | **`PARTIAL` (55%)** | `VP-PF09.md` found CI skips 3 `run_ci.py` gates (`check_test_registration`, `check_generated_provenance`, `check_compatibility_matrix_drift`), `release.yml` has broken CLI paths, and TinyCC crash fallback misses `134`/`138`/`0xC0000005`. |
| **§16–§17 Metrics & Round Reporting** (`L492-513`) | 16 continuous metrics + concise persisted round report | **`MISSING` (0%)** | No automated metrics collector or round report template exists. |

---

## 3. Known Pre-Existing Defects Already Cataloged in `VP-*.md` (Do Not Re-Discover in Round 1)

Before `Bug-Hunter.md` Round 1 begins, any unresolved items from the following verified `VP-*` audits should be **imported directly into the initial bug database** (with status `TRIAGED` or `CLOSED` after Wave 2 verification) so squads do not duplicate Wave 1/2 work:

- **Native C / Crypto Security (`docs/work/VP-PF08.md`, `docs/work/PLAN-AUDIT-CRYPTO-CHANGER.md`)**:
  - `PF08-01` (Critical: `lw_outbuf` 24B vs 32B stack OOB in `lw_png.c` / `lw_net.c` — targeted in Wave 2 S11/S12).
  - `PF08-02` (High: uninitialized `ob.data` `free()` in `lw_net.c` — targeted in Wave 2 S12).
  - `PF08-03` (High: secret-dependent branches in RSA-1024 `bn_mod_exp` / `bn_mod_2n` in `lw_crypto_asym.c` — targeted in Wave 2 S13).
  - `PF08-04` (High: `lw_sha256_hex` negative `data.len` stack underflow & NULL guards in `lw_net_transport.c` — verified present in Wave 2 S14).
  - `PF08-05..12` (Medium/Low: WinHTTP redirects/OOM, raw `SteelContext*` FFI pointer, Bedrock JWT/OIDC pinning, `lw_random_bytes` silent fail, PNG CRC/Adler, strict base64url — targeted in Wave 2 S15–S18).
  - `CRYPTO-01` (`mbedtls` migration `0%`, `lw_crypto_backend.h` unused, 0 sanitizers/libFuzzer).
- **Memory & Protocol Stack/Transport Safety (`docs/work/VP-PF03.md`, `VP-PF05.md`)**:
  - `3.03 MiB` stack frame in `src/protocol/bedrock/types.goose:ensure_peer_buffers()` and `~534 KiB` stack frame in `dtls_reset_slot()` (targeted in Wave 2 S37/S38).
  - `tx_append` overflow & `RX_BUF_CAP` mismatch in `transport_io.goose`; Bedrock `sess_batch_push_*` double-compression; predictable SCTP cookies (targeted in Wave 2 S27/S39/S41).
- **CI & Tooling Reliability (`docs/work/VP-PF09.md`, `docs/work/VP-QA09.md`, `docs/work/VP-QA08.md`)**:
  - Broken `release.yml` CLI paths, 3 skipped `run_ci.py` gates in CI, TinyCC exit-code blind spots (targeted in Wave 2 S19/S20).
  - `tools/difftest/` false-green comparators (`worldgen_diff.py:1044`, `difftest.py:diff_snapshots()`, `fuzzer.py:1230`, `damage_feedback.py:492-498`) and missing negative-control suites (`test_worldgen_diff.py`, `test_coverage_report.py`).
  - Missing persistence crash-recovery, non-mutating corrupt decode, region quarantine, and player UUID disk round-trip tests (`VP-QA08.md`).
- **Remaining Parity Blockers (`docs/work/VP-QA10.md`)**:
  - `P0-01` Java online-mode RSA/AES-CFB8 + Mojang auth (Wave 2 S26), `P0-02` BDS `1.26.66.1` external Xbox Live/PlayFab token (`RSK-01`), `P0-03` Overworld `steel_bridge.dll` `99.6833%` (`RSK-02`), `P0-04` `keepInventory` drops (Wave 2 S47), `P0-06` Vanilla Anvil/entity/BE persistence.

---

## 4. Hard Entry Gate (Prerequisites Before Launching `Bug-Hunter.md`)

Do **not** start `Bug-Hunter.md` Phase 0 until all 6 exit criteria of `Vanilla-Parity.md` Wave 2 are green on `main`:

1. **Wave 2 Integrated & Green**: Prime Orchestrator merges Wave 2 edits and passes `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `run_ci.py` (all 79 Goose suites + Python suites), and `goose build`.
2. **P0 Security & Stack Frames Closed**: `PF08-01..04` and Bedrock `3.03 MiB` / `534 KiB` stack-frame fixes (`VP-PF03`) are verified compiled and tested.
3. **False-Green Comparators Fixed (`VP-QA09`)**:
   - `difftest.py` fails on `ok == False`, empty suites, and expands `diff_snapshots()` (`pos`, `entities`, `containers`, `saturation`, `xp_total`, `disconnected_reason`).
   - `worldgen_diff.py` enforces parity thresholds and rejects OOB palette indices.
   - `fuzzer.py` refuses silent port fallback and isolates `--use-oracle`.
   - `damage_feedback.py --check-feedback` invokes `compare_contact_traces()`.
4. **CI Gate Parity Fixed (`VP-PF09`)**: `release.yml` paths fixed, `--only-static-checks` wired in `ci.yml`, TinyCC crash codes expanded (`134`, `138`, `0xC0000005`), and C99 crypto harnesses run on all 3 OSes.
5. **Fresh Post-Wave-2 Baseline**: Fresh `core_scenarios.json` + 60-scenario Java `26.3` oracle run, fresh `bots20` MSPT/RSS exclusive benchmark, and first real (non-dry-run) `fuzzer.py` run recorded.
6. **External Blockers Explicitly Quarantined**: `RSK-01` (BDS token) and `RSK-02` (upstream `steel_bridge.dll`) logged in the bug DB as `BLOCKED_EXTERNAL` so agents do not spin on them.

---

## 5. Phased Execution Blueprint (Post-`Vanilla-Parity.md`)

### Phase 0 — Campaign Infrastructure & Sanitizer Enablement (1 Wave, 5–8 Agents)
Build the missing machinery required by `Bug-Hunter.md` §§12, 15, 16, 17 before dispatching 100 hunters:
1. **Persistent Bug Database (`docs/work/bug_hunter/bugs.jsonl` + `campaign_state.json`)**:
   - Implement a small Python CLI (`tools/cli/bug_db.py`) enforcing the 15 mandatory fields from §12 (`bug_id`, `discovery_agent`, `round`, `severity`, `module`, `locations`, `repro`, `expected`, `actual`, `root_cause`, `fix_commit`, `regression_test`, `verifier_agent`, `verification_evidence`, `status`) and root-cause/signature deduplication.
   - Separate records by `record_type`: `confirmed`, `suspected`, `hypothesis`, `blocked_external`.
   - Seed with any unclosed `VP-*` findings remaining after `Vanilla-Parity.md`.
2. **Native C99 Sanitizer & Fuzz Harnesses (Closing `PLAN-AUDIT-CRYPTO-CHANGER` / `VP-PF08`)**:
   - Add an `ASan + UBSan` Linux CI job compiling all `src/native/*.c` harnesses (`lw_crypto`, `lw_dtls_crypto`, `lw_net`, `lw_png`, `lw_net_transport`, `lw_ext_bridge`, `lw_steel_bridge`).
   - Add `LLVMFuzzerTestOneInput` targets for untrusted wire/file parsers (Java VarInt/NBT/packet codecs, Bedrock RakNet/DTLS/SCTP, PNG decoder, LWR2 chunk decoder, JWT/base64url).
3. **Round Metrics & Reporting Script (`tools/cli/bug_round_report.py`)**:
   - Emits concise per-round reports (`docs/work/bug_hunter/ROUND_NNN.md`) tracking all 16 metrics in §16.

### Phase 1 — Round 1: High-Hazard Discovery & Stabilization (100 Logical Agents in 4 Resource-Aware Waves)
Respect host 16 GB RAM and exclusive build/oracle serialization (same proven model as `VP-WAVE-2-ROSTER.md`):
- **Wave 1A — Discovery Read-Only (Squads 01–09, 90 agents in 3–4 sub-waves of 25)**:
  - Each agent executes Level 1–2 inspection (uncovered branches, error paths, boundary values, state-machine invariants) on its assigned 1-of-100 domain from `Bug-Hunter.md` §3, emitting structured candidate entries into its lane report (no concurrent builds or file edits).
  - Priority focus areas from `VP-*` audits:
    - **Squad 01 (Java)**: Online-mode handshake edge cases, truncated/oversized packets, container desync under rapid clicks.
    - **Squad 02 (Bedrock)**: RakNet/NetherNet fragmentation under loss (`sctp_loss_harness.py`), subchunk encoding edge cases, OIDC/JWT boundary inputs.
    - **Squad 03 (World/Storage)**: LWR2 v5/v6 corrupt decode, crash-recovery `.tmp` / quarantine (`VP-QA08`), dimension transitions, chunk unload races.
    - **Squad 04 (Blocks/Sim)**: Redstone/piston order-of-update cycles, fluid/fire lockstep determinism, block-entity persistence.
    - **Squad 05–07 (Entities/Player/Gameplay)**: Entity cramming, death/respawn/keepInventory edge cases, item duplication across containers/crafting/trading/anvil, command permission escalation.
    - **Squad 08 (Security)**: C99 FFI bounds/leaks (`src/native/*.c`), integer overflows, DoS amplification (packet floods, decompression bombs, unbounded queues).
    - **Squad 09 (Perf/Stability)**: Hot-path allocations, tick latency spikes (`p95`/`p99`), large entity/chunk stress, 1h soak readiness.
- **Wave 1B — Triage & Deduplication (Prime Orchestrator + Squad 10 Lead)**:
  - Ingest all Wave 1A findings into `bugs.jsonl`, deduplicate by root cause + failure signature, assign `P0–P4`, and drop anything already fixed or `BLOCKED_EXTERNAL`.
- **Wave 1C — Isolated Fixing (Disjoint Ownership Waves)**:
  - Dispatch fix agents strictly on disjoint files/worktrees for confirmed `P0` -> `P1` -> `P2` defects, each writing a failing regression test first (`docs/SUBAGENT_RULES.md` §4).
- **Wave 1D — Independent Verification & Integration (Squad 10 + Prime Orchestrator)**:
  - Different Squad 10 verifier agent reviews each patch against §10's 8-step checklist.
  - Prime Orchestrator runs the exclusive integration gate (`goose format --check`, `goose check`, `run_ci.py`, `ASan/UBSan`, Java `26.3` oracle diff, and exclusive `bench/` A/B/B/A check ensuring `<= 5%` perf regression).
  - Persist `ROUND_001.md` and update `campaign_state.json`.

### Phase 2 — Round 2: Adversarial, Cross-System & Stateful Testing (Escalation Levels 3–6)
Rotate discovery methods (§6) away from static inspection toward automated dynamic discovery:
- **Live Differential Fuzzing**: Run `tools/difftest/fuzzer.py --use-oracle --shrink` (1,000+ scenarios × 5,000 ticks) with redstone, pistons, fluids, explosions, and malformed wire packets; commit all minimized regressions under `tools/difftest/scenarios/fuzz_regressions/`.
- **Persistence & Crash-Recovery Fault Injection**: Run simulated mid-write crashes, truncated LWR2/player files, and repeated quarantine collisions (`VP-QA08`).
- **Network Chaos & Concurrency**: Run `sctp_loss_harness.py` under packet drop/reorder/duplication, multi-client race scenarios (simultaneous container access, simultaneous block break/place, simultaneous login/disconnect).
- **Exclusive Soak & Perf Regression**: Run `bots20` / `bots100` / `bots300` and 1-hour soak tests on the exclusive bench slot to catch slow memory leaks and tail-latency drift.

### Phase 3 — Round N: Continuous Depth Escalation & Anti-Stagnation (Levels 7–10)
- After every round, run §14 Anti-Stagnation analysis: rank lowest-coverage modules (using **runtime** `runtime_coverage.py` rather than inflated static counts), defect clusters, and repeated root causes.
- Escalate through Level 7 (architectural invariants & hidden assumptions), Level 8 (independent re-audits of previously closed P0/P1 fixes), Level 9 (variant hunting across structurally similar modules—e.g. every C99 FFI slice check, every container click mode, every packet decoder), and Level 10 (new automated property/replay/fuzz harnesses).
- Persist checkpoint cleanly whenever execution limits are reached (§18) so the next session resumes from `campaign_state.json` without restarting from zero.

---

## 6. Summary of Risks & Guardrails

- **Risk 1 — Premature Launch**: Starting `Bug-Hunter.md` before `Vanilla-Parity.md` Wave 2 closes guarantees merge conflicts and duplicate triage overhead. **Guardrail**: Enforce §4 Entry Gate strictly.
- **Risk 2 — Host Resource Exhaustion**: Running >1 concurrent `goose build`, `server.jar`, or soak benchmark on 16 GB RAM causes OOM/flaky timeouts. **Guardrail**: Keep all discovery/edit lanes build-free; serialize builds, oracles, and benchmarks through Prime Orchestrator.
- **Risk 3 — False-Green Closure**: Closing bugs without pre-fix reproduction or on blind comparators violates `Bug-Hunter.md` §5 and §9. **Guardrail**: Require `VP-QA09` comparator hardening before Round 1 and enforce Squad 10 independent reproduction evidence in `bugs.jsonl`.
