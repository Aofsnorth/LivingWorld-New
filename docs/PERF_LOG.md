# Performance change log

## 2026-11-29 — Work-only telemetry

`--bench-metrics` emits every tick's measured `tick_once` work duration and separate monotonic end timestamp. The harness rejects missing/noncontiguous telemetry, missing bots, missing chunks and insufficient movement. Two-bot results and limitations are in `bench/RESULTS.md`. Adaptive sub-tick polling is enabled for bounded benchmark runs; its cost is excluded from work MSPT. The earlier wall-clock fallback is removed, and the 5% regression gate remains open.

## 2026-11-29 — Java nonlethal cactus damage feedback

The adapter now builds reusable packet batches for owner, nearby observers and other connections. The previous duplicate hurt animations are removed for accepted nonlethal cactus hits. Simulation RNG is not consumed by audio seed generation; the exact vanilla sound RNG remains unresolved.

Existing idle benchmark, fixed seed 12345, superflat, 200 ticks and two batches: before p50/p95/p99 49.4626/49.4656/49.4659 ms; after 49.4366/49.4512/49.4525 ms. Both measured 20.06 effective TPS. These are wall-clock tick intervals, not actual tick work MSPT; they provide only a limited idle smoke check. No throughput, load, RSS or vanilla performance budget is established by these numbers. See `bench/RESULTS.md`.
