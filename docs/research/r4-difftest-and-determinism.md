# Research Cluster R4: Deterministic Simulation, Differential Testing & Failure Minimization

> Date Opened: `2026-12-01`. Ideas and architectural principles only; zero code copied.

## Opened Primary Sources

1. **Deterministic Simulation Testing — Unmesh Joshi (martinfowler.com)**
   - **URL**: [https://martinfowler.com/articles/deterministic-simulation-testing.html](https://martinfowler.com/articles/deterministic-simulation-testing.html)
   - **Date Opened**: `2026-12-01`
   - **Key Findings**:
     - Identifies the four primary sources of nondeterminism: wall clocks, thread scheduling, network timing, and disk I/O timing — plus internal hazards like unseeded PRNGs and unordered hash-map iteration.
     - Enforces an explicit architectural seam (`Tickable`, simulated clock/network/disk) and six strict coding rules: no direct system clock calls, no unseeded randomness, no direct thread/future spawning inside simulation core, no direct I/O, no unordered collection iteration, and no cross-thread callbacks into the tick thread.
     - Emphasizes automated static architectural fitness functions (e.g., dependency checks) alongside runtime invariants.
   - **Decision Supported**: Directly underpins LivingWorld-New's tick-driven simulation (`src/world/`, `src/entity/`), seeded vanilla-exact RNG streams, `tools/cli/check_deps.py` static DAG fitness function, and the rule that off-tick workers communicate only via typed queues drained on the tick thread.

2. **Diving into FoundationDB's Simulation Framework — Pierre Zemb**
   - **URL**: [https://pierrezemb.fr/posts/diving-into-foundationdb-simulation/](https://pierrezemb.fr/posts/diving-into-foundationdb-simulation/)
   - **Date Opened**: `2026-12-01`
   - **Key Findings**:
     - Runs the real production server code (never mocks) inside a single-threaded deterministic event loop, verifying correctness via three complementary patterns: (1) Reference Implementation comparison, (2) Operation Logging, and (3) Invariant Tracking.
     - Uses seeded PRNGs (`deterministicRandom()`) so any failure discovered during high-volume fuzzing is 100% reproducible from its seed.
   - **Decision Supported**: Validates LivingWorld-New's **oracle differential testing** methodology (`tools/oracle/` + `tools/difftest/difftest.py`), where real Java `26.3` `server.jar` serves as the Reference Implementation oracle and every fuzz scenario is deterministically replayable by `(scenario, seed, version)`.

3. **Delta Debugging — Prof. Andreas Zeller (Saarland University)**
   - **URL**: [https://www.st.cs.uni-saarland.de/dd/](https://www.st.cs.uni-saarland.de/dd/)
   - **Date Opened**: `2026-12-01`
   - **Key Findings**:
     - Formalizes the `ddmin` algorithm (Zeller & Hildebrandt, IEEE TSE 2002; Zeller, ESEC/FSE 1999) to automatically simplify a large failing input or action sequence (e.g., 95 user actions -> 3 actions) into a 1-minimal failing reproducer using only an automated pass/fail test oracle.
   - **Decision Supported**: Directly implemented as `minimize_steps_ddmin()` in `tools/difftest/difftest_core.py` (WP F7) so long failing fuzz/difftest traces automatically shrink to minimal regression scenarios before bug-fixing.
