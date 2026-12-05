# LivingWorld-New Engineering Standards — Vanilla Oracle, Differential Testing, Verification & Performance

> Part of the [LivingWorld-New Engineering Constitution V2](../../AGENTS.md). Sections 27–33: Vanilla oracle infrastructure & 7-tier parity reference hierarchy, differential testing & evidence integrity, risk-based testing strategy & server-mode verification, registry traceability & 10-level honest coverage taxonomy, performance engineering, benchmark methodology, and soak testing.
>
> **Enforcement Status Legend** (canonical 5-level taxonomy per [01-governance-and-agent-contract.md §1.2](./01-governance-and-agent-contract.md#12-normative-terminology-and-enforcement-status-taxonomy)): `[Automatically Enforced]` = verified mechanically by CI, compiler, dependency checker, or test/fuzz gate ([`tools/cli/run_ci.py`](../../tools/cli/run_ci.py), [`tools/cli/check_deps.py`](../../tools/cli/check_deps.py), [`tests/run_tests.goose`](../../tests/run_tests.goose)); `[Manually Verified]` = mandatory requirement enforced through code review, oracle inspection, diff audit, or documented evidence; `[Recommended]` = justified engineering default (`SHOULD` / `SHOULD NOT`); `[Optional]` = selective technique (`MAY`); `[Future Proposal]` = planned improvement not yet active or binding.

---

## 27. Vanilla Oracle Infrastructure `[Manually Verified]`

### 27.1 Authoritative reference binaries

Use:

- Official Java 26.3 server.
- Official BDS 1.26.66.1.

Verify applicable:

- Version.
- Binary identity.
- Hash.
- Startup output.
- Configuration.
- Protocol identity.

Do not substitute a third-party server and call it vanilla.

### 27.2 Java oracle control

Use the established `tools/oracle/` infrastructure.

Control:

- World seed.
- World type.
- Difficulty.
- Gamerules.
- Server properties.
- Player state.
- Initial inventory.
- Entity placement.
- Dimension.
- Tick schedule.
- Scripted actions.

Use `/tick freeze` and `/tick step` when appropriate.

### 27.3 Reference commands

Reference commands MAY establish controlled initial conditions.

Do not use commands that bypass the mechanic being verified.

For example, preparing a controlled environmental fixture is different from replacing physical damage with a command-induced damage event.

### 27.4 Bedrock oracle control

Use official BDS and the applicable target schemas.

Where exact tick control is unavailable:

- Design appropriate synchronization.
- Record observation uncertainty.
- Compare exact state where reproducible.
- Use authorized statistical methodology where necessary.

Do not claim deterministic equality when alignment remains unresolved.

### 27.5 Reference environment isolation

Use isolated:

- Server ports.
- World directories.
- Configuration.
- Process ownership.
- Capture directories.
- Temporary data.

Do not interfere with another worker's oracle processes.

### 27.6 Oracle assets

Do not commit official reference binaries or restricted assets.

Record reproducible acquisition instructions and permitted identity metadata.

### 27.7 7-Tier Parity Reference Hierarchy `[Manually Verified]`

When establishing or resolving vanilla behavior, consult evidence strictly in the following precedence order (higher tiers override lower tiers on conflict):

| Tier | Reference Source | Authoritative Role |
|---|---|---|
| Tier 1 | Official target-version servers | Live execution of official Java Edition 26.3 server and official BDS 1.26.66.1. |
| Tier 2 | Official registries and protocol schemas | Official target-version data generators, registry dumps, and protocol schemas. |
| Tier 3 | Reproducible differential captures | Version-pinned, hash-verified state and wire captures from `tools/oracle/` and `tools/difftest/`. |
| Tier 4 | Legally permissible research | Clean-room, legally permissible source or bytecode research when black-box observation alone cannot disambiguate internal mechanics. |
| Tier 5 | Verified technical documentation | Official specifications and independently verified technical protocol/mechanics documentation. |
| Tier 6 | Peer-reviewed literature | Peer-reviewed research and established engineering literature (e.g., deterministic simulation, fixed-timestep, networking, and systems engineering). |
| Tier 7 | Mature OSS secondary references | Mature open-source implementations used strictly as secondary cross-checks, never as primary vanilla authority. |

Never substitute another third-party server's behavior for official vanilla behavior without explicitly documenting the limitation and the evidence tier used.

---

## 28. Differential Testing and Evidence Integrity `[Manually Verified]` `[Automatically Enforced]`

### 28.1 Purpose

Differential testing establishes observable differences between the reference and candidate implementations under equivalent inputs.

It is not merely a mechanism for checking selected expected values.

### 28.2 Harness

Maintain the established `tools/difftest/` infrastructure.

Use actual reference execution.

Do not replace reference results with self-generated assumptions.

### 28.3 State comparison

Compare applicable:

- Blocks.
- Block states.
- Chunks.
- Lighting.
- Entity lifecycle.
- Entity position.
- Rotation.
- Velocity.
- Metadata.
- Attributes.
- Health.
- Absorption.
- Hunger.
- Saturation.
- Exhaustion.
- Experience.
- Effects.
- Inventory.
- Equipment.
- Containers.
- Gamerules.
- Scoreboards.
- Advancements.
- Tick ordering.
- Randomness.
- Damage and combat resolution.
- Client feedback.
- Commands.
- Persistence.

### 28.4 Wire comparison

Compare applicable:

- Packet identity.
- Packet fields.
- Raw representation.
- Relative ordering.
- Sending tick.
- Recipients.
- Unexpected packets.
- Missing packets.
- Animation.
- Sound.
- Particle.
- Motion.
- Metadata feedback.

### 28.5 Normalization whitelist

Only the following session-specific fields MAY be normalized under the existing authorized policy:

1. UUIDs.
2. Session-specific timestamps.
3. Keep-alive identifiers.
4. Player names.
5. Server brand.

Normalization MUST preserve relevant identity relationships and gameplay timing.

Do not interpret timestamps as authorization to remove tick timing.

### 28.6 Forbidden normalization

Never normalize away:

- Health differences.
- Position differences.
- Velocity differences.
- Damage intervals.
- Gameplay timers.
- Randomness differences.
- Inventory differences.
- Block-state differences.
- Registry differences.
- Entity lifecycle differences.
- Packet-order differences.
- Unexpected packets.
- Missing packets.
- Missing sound.
- Missing animation.
- Missing observer feedback.

### 28.7 No whitelist expansion `[Manually Verified]`

Do not expand the normalization whitelist without explicit owner authorization.

Never add ad-hoc diff filters, widen tolerances, or suppress observable differences merely to make comparison reports pass.

A failing comparison does not justify changing the acceptance contract; investigate the root cause of any suspected non-determinism before proposing a governed policy update.

### 28.8 Comparator integrity `[Automatically Enforced]` `[Manually Verified]`

Comparators MUST fail closed when:

- Required data is missing.
- Captures are incomplete.
- Inputs are mismatched.
- Scenario identity is inconsistent.
- Required packets are absent.
- Tick alignment is unresolved.
- Parsing fails.
- Evidence provenance cannot be established.

An empty capture is not a passing capture.

### 28.9 Anti-test manipulation

Forbidden:

- Deleting expected packets.
- Ignoring unexpected packets.
- Disabling failing scenarios.
- Weakening assertions.
- Increasing tolerances without authorization.
- Replacing oracle captures with fabricated expected data.
- Altering fixtures solely to avoid the defect.
- Reporting unrelated passing tests as evidence.
- Treating missing results as success.

### 28.10 Negative controls

For critical comparators, verify that intentional mismatches produce failures.

Examples of useful negative controls include:

- A missing packet.
- An altered health value.
- A different sending tick.
- A changed entity identity relationship.
- An incorrect block state.

Negative controls MUST remain isolated from production implementations.

### 28.11 Random-tick diagnostics

Diagnostic scenarios MAY disable random ticks when isolating unrelated behavior.

Such scenarios MUST NOT be counted as verification of random-tick behavior.

Record any gamerule changes that alter the reference execution.

### 28.12 Raw versus summarized evidence

Preserve access to raw evidence where legally and operationally appropriate.

Summaries MUST NOT conceal material differences.

Keep restricted or bulky raw captures local.

Commit permitted scenario definitions, trace hashes, comparator code, and reproducible evidence summaries.

### 28.13 Evidence provenance

Record:

- Scenario identifier.
- Reference binary identity.
- Reference version.
- Candidate revision.
- Candidate dirty-state status.
- Configuration.
- Seed.
- Initial state.
- Scripted actions.
- Tick schedule.
- Capture procedure.
- Comparator revision.
- Raw evidence location.
- Capture hashes where appropriate.
- Differences.
- Acceptance result.
- Limitations.

### 28.14 Closure rule

A difference is closed only when new applicable evidence demonstrates closure.

Do not mark a difference resolved because:

- Source code was changed.
- The hypothesized cause appears fixed.
- An unrelated test passes.
- The scenario was removed.
- A summary no longer mentions it.

---

## 29. Comprehensive Testing Strategy `[Automatically Enforced]` `[Manually Verified]`

### 29.1 Testing layers

Use appropriate combinations of:

| Layer | Purpose |
|---|---|
| Unit | Isolated logic and invariants |
| Integration | Interactions between real modules |
| End-to-end | Complete observable workflows |
| Regression | Confirmed defects |
| Property-based | General invariants |
| Differential | Reference comparison |
| Fuzz | Unexpected and malformed input |
| Golden fixtures | Regression stability against verified canonical payloads |
| Fault-injection | Error handling, recovery, and fail-closed resilience |
| Mutation or negative control | Test effectiveness |
| Security | Trust boundaries and abuse resistance |
| Performance | Resource and latency behavior |
| Persistence | Save/load fidelity and crash-safe state durability |
| Soak | Long-duration reliability |
| Cross-platform | Platform differences |
| Cross-edition | Java/Bedrock shared-simulation consistency |

One layer does not substitute for another when both are relevant.

### 29.2 Regression procedure

For confirmed defects, where practical:

1. Reproduce the defect.
2. Create a meaningful regression.
3. Demonstrate failure before correction.
4. Implement the root-cause fix.
5. Demonstrate success afterward.
6. Test related edge cases.
7. Verify no unintended regressions.

### 29.3 Meaningful assertions

Tests SHOULD verify observable contracts rather than blindly mirror the implementation.

Do not calculate expected results using the same potentially incorrect algorithm under test without independent evidence.

### 29.4 Boundary cases

Test relevant:

- Empty input.
- Minimum values.
- Maximum values.
- Invalid values.
- Signed boundaries.
- Integer conversion boundaries.
- Empty collections.
- Capacity limits.
- Chunk boundaries.
- Dimension boundaries.
- State transitions.
- Repeated operations.
- Overlapping operations.
- Failure recovery.

### 29.5 Property-based testing

Use generated inputs to verify appropriate invariants.

Examples include:

- Serialization properties.
- State transition invariants.
- Registry mapping consistency.
- Bounds safety.
- Reversible operations.
- Deterministic output under identical inputs.

Record failing seeds.

Preserve minimized reproducible counterexamples.

### 29.6 Fuzzing

Prioritize:

- Protocol parsers.
- VarInt decoding.
- NBT.
- Compression.
- Native boundaries.
- Inventory transactions.
- Command parsing.
- Persistence import.

Fuzzing MUST detect actual failures rather than merely count executed cases.

### 29.7 Differential fuzzing

Final project-wide differential fuzzing requires at least:

```text
1,000 scenarios × 5,000 ticks
```

Record:

- Seeds.
- Scenario definitions.
- Candidate revision.
- Reference revision.
- Workload.
- Failures.
- Reproduction information.

Require zero unexplained Java mismatches for final acceptance.

### 29.8 Test independence

Tests MUST NOT depend on accidental execution order or uncontrolled shared state.

Use isolated:

- Ports.
- Processes.
- World saves.
- Scratch directories.
- Configuration.
- Generated outputs.
- Capture directories.

### 29.9 Master test runner

Register relevant tests with:

`tests/run_tests.goose`

or the established standalone mechanism.

A test that is never executed is not meaningful verification coverage.

### 29.10 Standalone tests

Maintain standalone test registration in:

`tools/cli/run_ci.py`

Do not assume merely adding a test file makes it part of CI.

Verify the actual registration and execution behavior.

### 29.11 Scenario schema

Every differential scenario object in applicable JSON scenario arrays MUST include:

- A meaningful non-empty `name`.
- A non-empty `steps` array or non-empty `driver` string.

Validate other required scenario fields.

Syntactic validity does not prove semantic usefulness.

### 29.12 Flaky tests

Do not silently ignore flaky tests.

Investigate:

- Race conditions.
- Shared ports.
- Shared directories.
- Timing assumptions.
- Uncontrolled randomness.
- Order dependence.
- Platform differences.
- Incomplete synchronization.

Retries may support diagnosis but MUST NOT conceal instability.

### 29.13 Platform-specific failures

A failure on macOS, Linux, or Windows is an actual verification failure for that supported configuration.

Do not dismiss it merely because another platform passes.

### 29.14 Test changes

Do not delete or weaken tests solely because the implementation fails.

Obsolete tests MAY be replaced when:

- Their contract is genuinely superseded.
- The reason is documented.
- Equivalent or stronger coverage is preserved.
- The change is reviewed.

### 29.15 Risk-based testing and mandatory verification gates `[Automatically Enforced]` `[Manually Verified]`

Match test depth to actual engineering risk and blast radius:

- High-risk changes (simulation tick order, protocol wire codecs, cryptography, persistence, memory/FFI, and security boundaries) MUST combine targeted unit, integration, regression, and applicable differential, fuzz, or security checks.
- Documentation-only or non-runtime changes SHOULD use risk-proportional verification (e.g., link integrity, formatting, and governance checks) rather than running unrelated heavy performance experiments solely for appearance.
- Focused tests are encouraged during iterative development, but focused tests MUST NEVER replace mandatory final verification.
- Avoid redundant test executions only when equivalent coverage is demonstrably preserved and governing policy permits it.

Preserve and execute the mandatory repository verification gates before completion or merge:

```bash
goose format --check src tests tools livingworld.goose
goose check livingworld.goose
goose check tests/run_tests.goose
goose run tests/run_tests.goose
```

Platform-appropriate native build:

```bash
goose build -o livingworld.exe livingworld.goose   # Windows
goose build -o livingworld livingworld.goose       # Linux / macOS
```

Unified CI and automated governance checks:

```bash
python -X utf8 tools/cli/run_ci.py
python tools/cli/check_deps.py
python tools/codegen/gen_indexes.py --check
python -X utf8 tools/cli/wp_status.py --check-ownership
```

Verification integrity rules:

- Record real exit codes and actual observed outputs.
- Never ignore compiler warnings, disable architecture enforcement, or add blanket failure suppression.
- Never report historical CI results as current or claim verification for a materially different revision.
- Never treat an interrupted, timed-out, or skipped test as a passing test.

### 29.16 Server mode verification matrix (Java-only, Bedrock-only, Crossplay) `[Automatically Enforced]` `[Manually Verified]`

Every supported server mode MUST be verified using the repository's real Goose test suites and differential/smoke harnesses rather than assuming single-edition coverage generalizes across modes:

| Server Mode | Target Protocol / Reference | Goose Unit & Integration Suites | Differential & Smoke Harnesses |
|---|---|---|---|
| **Java-only** | Java Edition `26.3`, Protocol `777` (official Java `26.3` server) | [`tests/run_tests.goose`](../../tests/run_tests.goose), [`tests/test_area01_java_protocol.goose`](../../tests/test_area01_java_protocol.goose), [`tests/test_server_modes.goose`](../../tests/test_server_modes.goose), [`tests/test_area12_ws4_java_save.goose`](../../tests/test_area12_ws4_java_save.goose) | [`tools/difftest/java_bot.py`](../../tools/difftest/java_bot.py), [`tools/difftest/test_java_bot.py`](../../tools/difftest/test_java_bot.py), [`tools/difftest/server_mode_smoke.py`](../../tools/difftest/server_mode_smoke.py) |
| **Bedrock-only** | Bedrock Edition `26.66` (`1.26.66`), Protocol `2225` (official BDS `1.26.66.1`) | [`tests/test_area02_bedrock_protocol.goose`](../../tests/test_area02_bedrock_protocol.goose), [`tests/test_server_modes.goose`](../../tests/test_server_modes.goose), [`tests/test_area12_ws5_bedrock_save.goose`](../../tests/test_area12_ws5_bedrock_save.goose), [`tests/test_bedrock_chunk_queue.goose`](../../tests/test_bedrock_chunk_queue.goose), [`tests/test_bedrock_subchunk_enc.goose`](../../tests/test_bedrock_subchunk_enc.goose), [`tests/test_bedrock_dimension.goose`](../../tests/test_bedrock_dimension.goose), [`tests/test_bedrock_portal_loop.goose`](../../tests/test_bedrock_portal_loop.goose), [`tests/test_bedrock_session_coalesce.goose`](../../tests/test_bedrock_session_coalesce.goose) | [`tools/difftest/bedrock_bot.py`](../../tools/difftest/bedrock_bot.py), [`tools/difftest/bedrock_oracle_probe.py`](../../tools/difftest/bedrock_oracle_probe.py), [`tools/difftest/bedrock_nethernet_probe.py`](../../tools/difftest/bedrock_nethernet_probe.py), [`tools/difftest/bedrock_nethernet_game.py`](../../tools/difftest/bedrock_nethernet_game.py), [`tools/difftest/bedrock_pack_lifecycle.py`](../../tools/difftest/bedrock_pack_lifecycle.py), [`tools/difftest/bedrock_cooldown_fixture.py`](../../tools/difftest/bedrock_cooldown_fixture.py), [`tools/difftest/bedrock_version_fixture.py`](../../tools/difftest/bedrock_version_fixture.py), [`tools/difftest/server_mode_smoke.py`](../../tools/difftest/server_mode_smoke.py) |
| **Crossplay** | Simultaneous Java `26.3` + Bedrock `26.66` on the single authoritative simulation | [`tests/test_crossplay.goose`](../../tests/test_crossplay.goose), [`tests/test_area14_crossplay.goose`](../../tests/test_area14_crossplay.goose), [`tests/test_cross_edition_coexistence_e2e.goose`](../../tests/test_cross_edition_coexistence_e2e.goose), [`tests/test_server_modes.goose`](../../tests/test_server_modes.goose) | [`tools/difftest/crossplay_e2e_fixture.py`](../../tools/difftest/crossplay_e2e_fixture.py), [`tools/difftest/server_mode_smoke.py`](../../tools/difftest/server_mode_smoke.py) |

Changes affecting listener startup, edition isolation, player lifecycle, or cross-edition state synchronization MUST verify the corresponding mode suites above in addition to the unified CI gate (`python -X utf8 tools/cli/run_ci.py`).

---

## 30. Registry Coverage and Traceability `[Automatically Enforced]` `[Manually Verified]`

### 30.1 Required coverage categories

Track all applicable target registry entries for:

- Blocks.
- Items.
- Entities.
- Effects.
- Potions.
- Recipes.
- Loot tables.
- Advancements.
- Structures.
- Biomes.
- Commands.
- Packet types.
- Particles.
- Sounds.

Include additional target registries where required for meaningful acceptance.

### 30.2 Coverage mapping

Every applicable registry entry MUST map to at least one meaningful executable verification scenario.

A mapping must identify:

- Registry category.
- Canonical identity.
- Scenario.
- Tested behavior.
- Reference evidence.
- Candidate evidence.
- Acceptance status.

### 30.3 Coverage semantics

Distinguish:

- Registry presence.
- Schema coverage.
- Static reference coverage.
- Runtime observation.
- Behavioral verification.
- Strict differential verification.

Do not combine these categories into a misleading single percentage.

### 30.4 Runtime coverage

A runtime packet mentioning a registry entry does not necessarily prove the associated gameplay behavior is correct.

For example:

- A command being advertised does not prove command execution parity.
- An entity spawning does not prove AI parity.
- A particle identifier appearing does not prove correct timing.
- A potion identifier appearing does not prove effect lifecycle.
- A structure locator matching does not prove physical structure generation.

### 30.5 Coverage tooling

Preserve and improve the established runtime coverage infrastructure, including applicable:

`tools/difftest/runtime_coverage.py`

Do not modify its interpretation merely to inflate reported coverage.

### 30.6 Final coverage acceptance

Require 100% meaningful applicable registry-to-scenario traceability.

All completed-scope acceptance scenarios MUST satisfy their required verification contract.

Zero unexplained differences are permitted for verified scope.

### 30.7 10-Level Honest Coverage Taxonomy `[Manually Verified]`

Every feature, mechanic, and registry entry MUST be tracked using the following 10-level classification taxonomy without conflating levels:

| Level | Classification | Meaning and Evidence Standard |
|---|---|---|
| 1 | `Not implemented` | No production implementation exists for the target mechanic or registry entry. |
| 2 | `Implemented but untested` | Implementation exists in source, but no automated test verifies it. |
| 3 | `Unit-tested` | Isolated logic and local invariants pass unit tests only. |
| 4 | `Integration-tested` | Cross-module interactions pass integration tests without live vanilla oracle comparison. |
| 5 | `Oracle-observed` | Target behavior has been observed on the official Java 26.3 or BDS 1.26.66.1 oracle, but automated differential verification is not yet complete. |
| 6 | `Differentially verified` | Candidate output matches official oracle captures via `tools/difftest/` with zero unexplained differences within an explicitly defined scope (fully verified within that scope, not extrapolated beyond it). |
| 7 | `Partially verified` | Some sub-behaviors, edge cases, or editions pass verification while documented gaps or a **known mismatch** remain open. |
| 8 | `Blocked by external dependency` | Verification cannot proceed due to a documented external blocker (e.g., unavailable reference binary, external fixture, or platform/toolchain dependency). |
| 9 | `Known upstream limitation` | Behavior is bounded by a documented upstream Minecraft, BDS, protocol, or platform limitation rather than an unaddressed candidate defect. |
| 10 | `Deferred/Out of scope` | Explicitly deferred to a later milestone or formally designated out of scope by owner decision. |

Honest reporting rules:

- Never report 100% vanilla parity based on registry presence, unit tests, successful login, or isolated successful gameplay scenarios.
- Never collapse distinct taxonomy levels into a misleading single percentage.
- Preserve all project-level registry-coverage, differential-fuzzing (`1,000 scenarios × 5,000 ticks`), world-generation, and completion requirements.

---

## 31. Performance Engineering Principles `[Manually Verified]` `[Recommended]`

### 31.1 Performance objectives

LivingWorld-New aims to match or exceed applicable vanilla-server performance under equivalent workloads.

Optimize:

- Tick latency.
- Tail latency.
- CPU usage.
- Memory.
- Network processing.
- Packet throughput.
- Chunk processing.
- World generation.
- Entity simulation.
- Startup.
- Persistence.
- Long-running stability.

### 31.2 Profile before optimization

Performance is a measured property, not an assumption. Measure before optimizing, and never report an optimization as successful without before-and-after evidence.

Before substantial optimization:

1. Establish baseline.
2. Select representative workloads.
3. Profile actual execution.
4. Identify dominant bottlenecks.
5. Determine root cause.
6. Consider alternatives.
7. Implement the selected optimization.
8. Verify behavior.
9. Measure performance.
10. Report trade-offs.

### 31.3 No speculative optimization

Do not assume an implementation is faster because:

- It uses fewer source lines.
- It uses a different data structure.
- It uses threads.
- It avoids a function call.
- It uses native C.
- It has better theoretical complexity.

Measure the actual workload.

### 31.4 Algorithmic complexity

Document meaningful complexity characteristics of performance-critical algorithms.

Avoid:

- Unbounded scans.
- Unnecessary quadratic behavior.
- Repeated full-world traversal.
- Repeated full-chunk traversal.
- Repeated serialization of unchanged state.
- Per-recipient recomputation of shared payloads.
- Processing inactive entities unnecessarily.

### 31.5 Data locality

Evaluate:

- Array of structures.
- Structure of arrays.
- Contiguous storage.
- Cache behavior.
- Compact fields.
- Stable indexes.
- Hot/cold separation.

Prefer the layout that best satisfies measured requirements.

### 31.6 Avoid empty work

Where correctness permits, use:

- Dirty flags.
- Active-chunk tracking.
- Sleeping-entity tracking.
- Per-section counters.
- Incremental updates.
- Cached derived data.
- Bounded work queues.

Do not skip required behavior.

### 31.7 Cache correctness

Every cache MUST have:

- A key.
- Ownership.
- Validity conditions.
- Invalidation.
- Capacity.
- Lifecycle.
- Correctness verification.

A stale cache that improves performance is a defect.

### 31.8 Network efficiency

Avoid unnecessary:

- Packet construction.
- Encoding.
- Copying.
- Compression.
- Fan-out recomputation.
- Buffer growth.

Preserve exact required packet semantics.

### 31.9 Zero-allocation hotpath verification `[Manually Verified]` `[Recommended]`

Per-tick simulation loops, chunk iteration, entity AI/physics updates, packet encoding/decoding, and broadcast fan-out hotpaths MUST target zero per-tick heap allocations and zero avoidable temporary copies.

Verify allocation behavior on hotpaths by combining:

- Deterministic allocation counters and copy/work-item diagnostic proxies (see §32.11).
- Profiler allocation attribution and RSS/peak-memory tracking across warm-up, steady-state, and shutdown.
- Verification of resource initialization and clean teardown so long-running ticks do not exhibit allocator drift.

Never sacrifice required gameplay work to achieve lower allocation or latency numbers.

### 31.10 Risk-based performance verification `[Recommended]`

For documentation-only or non-runtime changes, apply risk-based verification rather than running unrelated performance benchmarks solely for appearance.

However, retain the existing mandatory pre-commit verification gate (see §29.15) unless explicitly authorized to change it.

---

## 32. Rigorous Benchmark Methodology `[Manually Verified]`

### 32.1 Benchmark identity

Every meaningful benchmark MUST record:

- Baseline commit.
- Candidate commit.
- Dirty-state status.
- Hardware.
- Operating system.
- Compiler.
- Build flags.
- Runtime configuration.
- Reference identity where applicable.
- World seed.
- Workload.
- Player count.
- Warm-up.
- Duration.
- Sample count.
- Run order.

### 32.2 Equivalent workload

Baseline and candidate MUST use equivalent:

- Seeds.
- World setup.
- Bot actions.
- Player counts.
- Simulation distances.
- View distances.
- Difficulty.
- Gamerules.
- Measurement windows.

Do not compare a candidate performing less required work against a fully active reference.

### 32.3 Representative workloads

Evaluate applicable:

- Idle server.
- 20 bot players.
- 100 bot players.
- 300 bot players.
- Movement.
- Combat.
- Building.
- Chunk generation.
- World loading.
- World saving.
- Network processing.
- Relevant environmental workloads.

Do not rely exclusively on idle benchmarks.

### 32.4 Exclusive measurement resources

Real performance acceptance requires exclusive access to the relevant measurement environment.

Do not benchmark concurrently with:

- Compilation.
- Another benchmark.
- Oracle captures.
- Competing load tests.
- Resource-intensive worker activity.

unless an explicitly defined experiment is measuring contention itself.

### 32.5 Balanced run order

For meaningful performance-sensitive changes, use balanced comparisons such as:

```text
A = previous verified baseline
B = candidate

A → B → B → A
```

Repeat or extend measurements when necessary.

Alternative balanced or randomized experimental designs MAY be used when justified.

### 32.6 Warm-up

Use appropriate warm-up.

Record:

- Warm-up duration.
- Excluded initialization.
- Measurement start.
- Measurement end.

Do not compare cold and warm executions unintentionally.

### 32.7 Required metrics

Measure relevant:

- Mean MSPT.
- Median MSPT.
- p95 MSPT.
- p99 MSPT.
- Maximum observed tick latency.
- TPS.
- CPU utilization.
- RSS or working-set memory.
- Peak memory.
- Memory per player.
- Memory per entity.
- Memory per loaded chunk.
- Chunk-generation throughput.
- Join latency.
- World-load latency.
- World-save latency.
- Packet throughput.
- Network bandwidth.
- Startup latency.

Do not report only averages when tail latency matters.

### 32.8 Measurement uncertainty

Report relevant:

- Sample size.
- Variability.
- Dispersion.
- Repeated measurements.
- Uncertainty.
- Experimental limitations.

A small difference within measurement noise is not a demonstrated improvement.

### 32.9 Outliers

Do not remove unfavorable samples without a predefined or justified rule.

Record excluded runs and their reasons.

Do not selectively publish the fastest result.

### 32.10 Benchmark validity

Ensure the workload was actually executed.

A benchmark MUST NOT pass when:

- Bots fail to connect.
- Workloads are not dispatched.
- Required ticks are missing.
- The target mechanic is inactive.
- Captures are incomplete.
- The measured server is not the intended revision.

### 32.11 Diagnostic proxies `[Optional]`

During parallel work, deterministic proxies MAY support local investigation:

- Operation counts.
- Copy counts.
- Allocation counts.
- Processed entities.
- Bytes.
- Work items.

These are not substitutes for final runtime MSPT, RSS, or throughput measurements.

### 32.12 Regression threshold

Performance-sensitive changes MUST NOT introduce a reproducible regression exceeding 5% against the previous verified main baseline in applicable primary metrics.

Define relevant metrics before interpreting results.

Higher latency generally indicates a regression.

Lower throughput generally indicates a regression.

Near-zero denominators and unstable metrics require an appropriate comparison method.

### 32.13 Regression response

If a regression exceeds the threshold:

1. Verify measurement validity.
2. Repeat under controlled conditions.
3. Profile the regression.
4. Identify the cause.
5. Implement compensating improvements where practical.
6. Revalidate correctness.
7. Repeat performance measurement.

Do not silently accept a confirmed regression.

### 32.14 Correctness versus performance

If a necessary exactness or security correction causes additional work:

- Preserve the correction.
- Investigate compensating optimization.
- Record the performance impact.
- Obtain an authorized exception if acceptance requires one.

Do not revert correct behavior merely to make a benchmark faster.

### 32.15 Performance documentation

Record relevant evidence using established:

- `bench/RESULTS.md`
- `docs/PERF_LOG.md`
- Applicable benchmark reports.

Tie every claim to the tested revision and workload.

Do not extrapolate one workload result to all server behavior.

### 32.16 Canonical MSPT/TPS/RSS baseline harness (`tools/bench/bench_mspt.py`) `[Manually Verified]`

Use `tools/bench/bench_mspt.py` as the canonical benchmark harness for capturing repeatable MSPT (mean, p50, p95, p99, max), TPS, and RSS memory baselines across revisions and workloads.

Baseline and candidate measurements produced via `tools/bench/bench_mspt.py` MUST:

- Satisfy equivalent workload, warm-up, exclusive-resource, and balanced run-order (`A → B → B → A`) requirements (§32.1–§32.6).
- Report dispersion, sample counts, and tail latencies rather than averages alone (§32.7–§32.9).
- Enforce the ≤5% primary-metric regression budget against the previous verified `main` baseline (§32.12–§32.14).
- Persist reproducible summaries tied to commit SHA, dirty-state status, and workload configuration in `bench/RESULTS.md` and `docs/PERF_LOG.md`.

---

## 33. Soak Testing and Operational Stability `[Manually Verified]`

### 33.1 Final soak requirement

Final project-wide acceptance requires a representative continuous soak test of at least one hour.

A 60-second smoke test does not satisfy this requirement.

### 33.2 Soak workloads

Use representative:

- Connected clients.
- Movement.
- Gameplay interactions.
- Chunk loading.
- World updates.
- Persistence.
- Network traffic.

Define the workload before execution.

### 33.3 Stability metrics

Monitor:

- Memory growth.
- Tick latency.
- Resource leaks.
- Queue growth.
- Connection stability.
- Error rates.
- World consistency.
- Persistence integrity.
- Native resource usage.

### 33.4 Shutdown verification

Verify graceful shutdown where applicable.

Ensure:

- Processes terminate.
- Required state is saved.
- External resources are released.
- Temporary data is handled correctly.
- Incomplete operations do not corrupt authoritative state.

### 33.5 Failure handling

A crash or resource exhaustion event MUST remain visible.

Do not restart a failed process repeatedly and describe the combined interval as one uninterrupted successful soak.
