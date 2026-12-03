# LivingWorld-New Flaky & Nondeterministic Test Tracker (`D14` §22.2)

- **Baseline Commit:** `2d33fde` (`staging/w8-batch1`)
- **Last Verified:** `2026-12-03`
- **Policy:** Never silently retry flaky failures or weaken assertions. Every nondeterministic test is reproduced, root-caused, classified, and tracked here until resolved. Quarantined items never count as passing acceptance criteria.

## Active Tracked Nondeterminism / Environment Sensitivity

| ID | Suite / Scenario | Classification | Observed Symptom & Root Cause | Status & Next Action |
| --- | --- | --- | --- | --- |
| `FLK-01` | `W15-P01` 60-scenario live Java `26.3` oracle (`grass/dirt`, `ice-melt`, `fire`, `anvil/regen`) | Unfrozen Tick / Random-Tick RNG Drift (`255/259` residual diffs) | When running without `/tick freeze` + `/tick step` lockstep, random-tick block updates (`grass_block`↔`dirt`, ice melt, fire spread) diverge in tick timing between JVM oracle and LivingWorld | **Open** — Enforce `/tick freeze` + deterministic `/tick step` alignment in `tools/difftest/difftest.py` and verify random-tick RNG call order |
| `FLK-02` | `W15-P03` `fuzzer.py --use-oracle --shrink` (`sc0000`, `sc0005`, `sc0008`, `sc0012` & Cluster 1–2 carryover) | Shared Persistent World State Across Scenarios | `_prepare_lw_workdir` sets `persistence: true` while `fuzzer.py` reuses a single live server pair across 20 scenarios and shrinker evaluations without resetting mutated coordinates (`(3,-60,3)`) or player inventories | **Implemented (`ee8fce8`) — Pending Post-Soak Live Oracle Re-Verification** (`_build_isolation_reset_commands` per-scenario `/clear`, `/xp set`, `/tp`, `/fill`, `/kill`, `/time`, `/weather` + buffer clear wired into `tools/difftest/fuzzer.py`; `--dry-run --shrink` verified) |
| `FLK-03` | `tools/bench/bench_mspt.py` under concurrent host load | Shared-Host CPU Contention | Running `bots20`/`bots100`/`bots300` while parallel workers or JVM oracles run causes false p95/p99 spikes (`6.58 ms` vs `1.02 ms` exclusive) | **Mitigated** — Enforce exclusive-slot benchmarking (`bench/RESULTS.md`); never record shared-host runs as baselines |
| `FLK-04` | `test_bedrock_subchunk_enc` & `test_bedrock_chunk_queue` (historical Wave 14 CI) | Deterministic Drift (NOT Flaky) | Outdated v9 fixed-width expectation post-`W13-BL02` + duplicate dead `fn main()` in namespaced module | **Resolved (`c463b67`)** — Both deterministic failures fixed permanently |
