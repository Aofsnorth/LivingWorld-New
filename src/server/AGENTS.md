# `src/server/` — Scoped Agent Guidelines (Tick Loop, Hotpath & Orchestration)

> Scoped invariants for `src/server/` only. Inherit all repository-wide rules from [`../../AGENTS.md`](../../AGENTS.md). For full tick-order and benchmark methodology, read [`../../docs/standards/04-simulation-gameplay-and-persistence.md`](../../docs/standards/04-simulation-gameplay-and-persistence.md) and [`../../docs/standards/06-testing-oracle-and-performance.md`](../../docs/standards/06-testing-oracle-and-performance.md).

## 1. Subsystem Scope & Composition Root

`src/server/` is the top-level orchestration layer (`server.goose`, `server_loop.goose`, `tick_world.goose`, `tick_players.goose`, `tick_boss_raid.goose`, `tick_state.goose`, `extension_host.goose`, `tui.goose`).

- **Sole composition root**: `src/server/` may compose `core`, `plugin`, `gameplay`, `world`, `entity`, `command`, and `protocol`. Lower layers MUST NEVER import `src/server/`.
- **Orchestration only**: Keep authoritative gameplay rules in `gameplay/`, `world/`, `entity/`, and `command/`. Limit `src/server/` to tick scheduling, queue draining (e.g., pending boss/falling summons), cross-edition fan-out, lifecycle, and TUI/host supervision.

## 2. Local High-Hazard Invariants

### 2.1 Single Authoritative Tick Loop (`20 TPS` / `50 ms` Budget)

- Maintain one fixed `20 TPS` (`50 ms`) authoritative simulation loop in `server_loop.goose`.
- Preserve deterministic phase ordering across world ticks (`tick_world.goose`), player/entity updates (`tick_players.goose`), boss/raid & spawner ticks (`tick_boss_raid.goose`), and post-tick cross-edition sync (`tick_state.goose`).
- NEVER introduce edition-specific simulation forks (Java vs. Bedrock) inside tick phases; both editions MUST observe the same authoritative state transitions.
- Never run blocking network/disk I/O or unbounded catch-up loops on the tick thread.

### 2.2 Hotpath & MSPT Performance Budgets

Protect the established MSPT budgets on every tick-loop or sync change:

| Workload | Budget / Target | Reference Baseline |
|---|---|---|
| `idle` | Zero drift / minimal overhead | Measured via `bench_mspt.py` |
| `bots20` | `< 0.50 ms` MSPT | `0.3805 ms` |
| `bots300` | `< 20 ms` MSPT, `0` ticks `> 50 ms` | Measured via `bench_mspt.py` |

- Keep per-tick paths zero-allocation where feasible; reuse scratch buffers and avoid redundant copying or accidental $O(N^2)$ player/entity scans.
- Capture comparable before/after baselines with `tools/bench/bench_mspt.py` whenever modifying hotpath tick scheduling, spatial sync, or packet fan-out.

### 2.3 Cross-Edition Fan-Out Discipline

- Broadcast state deltas (sounds, particles, entity metadata/health, boss-bar updates) to both Java 26.3 and Bedrock 26.66 observers using vanilla distance culling and dirty-state deduplication.
- Flush TX queues cleanly after tick synchronization so neither edition observes torn state or redundant per-tick packet storms.

### 2.4 Windows Binary Operational Safety

- **Never overwrite a live binary**: On Windows, NEVER run `goose build -o livingworld.exe livingworld.goose` concurrently with any process executing `./livingworld.exe` (causes file-lock failures or corrupted test runs).
- For parallel validation or CI runs, build to an isolated temporary path (default behavior of `tools/cli/run_ci.py --out-bin`).

## 3. Local Verification Commands

Run after any edit in `src/server/`:

```bash
# Layer DAG & edition-isolation check
python tools/cli/check_deps.py --root .

# MSPT hotpath benchmark (before/after on hotpath changes)
python -X utf8 tools/bench/bench_mspt.py --help

# Unified CI gate (builds to a temp scratch binary by default)
python -X utf8 tools/cli/run_ci.py
```
