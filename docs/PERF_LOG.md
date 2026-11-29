# Performance change log

## 2026-11-30 — Instant-health lifecycle

Two-client controlled movement A/B/B/A, immediately preceding build vs instant-health snapshot: p95 -0.37%/+3.50%, p99 +12.10%/+17.96%, max +48.57%/+23.33%. The full 5% gate fails; the extra lifecycle scan and any other cause have not been isolated by profiling. No claim that active heal overhead is measured. Preserve the oracle-correct feedback; investigate with a longer/profiled matched workload rather than dropping required packets. See `bench/RESULTS.md`.

## 2026-11-30 — Matched offered movement load

The benchmark schedules exactly one movement and ClientTickEnd pair per bot per observed tick boundary and verifies the workload fingerprint. A/B/B/A on two live clients produces p95 0.402450/0.405855/0.396915/0.405465 ms (paired +0.85%/-2.11%). This resolves the earlier unmatched offered-load comparison for this specific movement workload only. It does not acknowledge actual server packet consumption tick, establish active-damage cost or pass full vanilla/capacity/soak acceptance. See `bench/RESULTS.md` for raw reports and limitations.

## 2026-11-30 — Matched offered lava load

Seven 32-tick fresh-server trials per binary compare pre-lava and fire-flag builds with identical offered fixture and command schedule. Pooled p95 0.346440 -> 0.366100 ms (+5.67%); relative 5% gate fails. Actual hits increase from 21 to 28 because cadence changes; mandatory feedback also increases. Cannot isolate a per-hit regression from this result. See `bench/RESULTS.md` and raw local reports; no parity or capacity acceptance claim.

## 2026-11-29 — Work-only telemetry

`--bench-metrics` emits every tick's measured `tick_once` work duration and separate monotonic end timestamp. The harness rejects missing/noncontiguous telemetry, missing bots, missing chunks and insufficient movement. Two-bot results and limitations are in `bench/RESULTS.md`. Adaptive sub-tick polling is enabled for bounded benchmark runs; its cost is excluded from work MSPT. The earlier wall-clock fallback is removed, and the 5% regression gate remains open.

## 2026-11-29 — Java nonlethal cactus damage feedback

The adapter now builds reusable packet batches for owner, nearby observers and other connections. The previous duplicate hurt animations are removed for accepted nonlethal cactus hits. Simulation RNG is not consumed by audio seed generation; the exact vanilla sound RNG remains unresolved.

Existing idle benchmark, fixed seed 12345, superflat, 200 ticks and two batches: before p50/p95/p99 49.4626/49.4656/49.4659 ms; after 49.4366/49.4512/49.4525 ms. Both measured 20.06 effective TPS. These are wall-clock tick intervals, not actual tick work MSPT; they provide only a limited idle smoke check. No throughput, load, RSS or vanilla performance budget is established by these numbers. See `bench/RESULTS.md`.
