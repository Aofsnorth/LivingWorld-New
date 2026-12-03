# LivingWorld-New Engineering Standards — Vanilla Oracle, Differential Testing, Verification & Performance

> Part of the [LivingWorld-New Engineering Constitution](../../AGENTS.md). Sections 27–33: Vanilla oracle infrastructure, differential testing & evidence integrity, testing strategy, registry traceability, performance engineering, benchmark methodology, and soak testing.

---

## 27. Vanilla Oracle Infrastructure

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

---

## 28. Differential Testing and Evidence Integrity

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

### 28.7 No whitelist expansion

Do not expand the normalization whitelist without explicit owner authorization.

A failing comparison does not justify changing the acceptance contract.

### 28.8 Comparator integrity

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

## 29. Comprehensive Testing Strategy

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
| Mutation or negative control | Test effectiveness |
| Security | Trust boundaries and abuse resistance |
| Performance | Resource and latency behavior |
| Soak | Long-duration reliability |
| Cross-platform | Platform differences |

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

---

## 30. Registry Coverage and Traceability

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

---

## 31. Performance Engineering Principles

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

---

## 32. Rigorous Benchmark Methodology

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

### 32.11 Diagnostic proxies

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

---

## 33. Soak Testing and Operational Stability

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
