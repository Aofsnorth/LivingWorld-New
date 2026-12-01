# REL-MQ — Merge Queue Runner & Dependency-Order Integration Plan

## 1. Tooling Audit (`tools/cli/merge_queue.py` & `tools/cli/run_ci.py`)
- **Verified**: `python tools/cli/merge_queue.py status` executes cleanly (`Merge queue is empty.`).
- **Mechanism**: `merge_queue.py` supports `create`, `submit`, `status`, `merge [--dry-run]`, and `remove`, persisting state in `.cache/merge_queue.json`. On `merge`, it runs `git merge --no-ff`, bounces on conflict (`bounced_conflict`), runs `tools/cli/run_ci.py`, and reverts with `git reset --hard HEAD~1` on CI failure (`bounced_ci`).
- **Identified Gaps (ICRs for Squad 1 / `tools/cli/`)**:
  1. **ICR-MQ-01 (`tools/cli/run_ci.py:104`)**: `unittest discover -s tools -p test_*.py` ran **0 tests (exit 5)** because `tools/` has no `__init__.py`. Running `-s tools/cli` (6/6 PASS) and `-s tools/difftest` (33/33 PASS) finds all 39 tests. Fix `run_ci.py` to discover `tools/cli` and `tools/difftest` explicitly.
  2. **ICR-MQ-02 (`tools/cli/merge_queue.py`)**: Add `--depends-on` topological sort for batch wave merging and dirty-tree preflight check (`git status --porcelain`) before attempting `git merge --no-ff` so an uncommitted `main` working tree never causes an accidental rollback or clobber.
  3. **ICR-MQ-03 (`tests/test_server.goose:206`)**: Hardcoded Bedrock UDP test port `39432` can collide when multiple CI/worktree runs execute concurrently; parameterize or retry ephemeral port binding in test fixtures.

## 2. Active Branches Ahead of `main` (11 of 112 local branches)
Audited via `git for-each-ref` + `git rev-list --count main..<branch>`:
| Wave / Priority | Branch | Commits Ahead | Integration Order & Notes |
|---|---|---:|---|
| 0 (Pre-existing) | `fix/java-punch-cooldown` | 1 | Isolated Java punch reset (`719c795`); merge first after clean `main` baseline |
| 1 / Squad 8 | `wp/s8-f2-bedrock-handshake` | 1 | Bedrock 26.66/2225 Cereal handshake; 5/5 Goose gate green |
| 1 / Squad 8 | `wp/s8-f2-bedrock-nethernet` | 1 | Bedrock NetherNet transport |
| 1 / Squad 8 | `wp/s8-f2-bedrock-play` | 1 | Bedrock play packets |
| 3 / Squad 7 | `wp/ws1-time-weather` | 1 | World time/weather systems |
| 3 / Squad 7 | `wp/ws7-hud-score` | 1 | World HUD/scoreboard |
| 4 / Squad 10 | `wp/s10-f10` | 1 | Hardened `tools/bench/bench_mspt.py` + `docs/work/F10.md` |
| 4 / Squad 10 | `wp/s10-perf-spatial` | 1 | `src/entity/spatial.goose` (60.5x–69.5x speedup, 0 kept BCE, 5/5 gate green) |
| 4 / Squad 10 | `wp/s10-perf-tick` | 1 | `src/server/server_loop.goose` (zero-copy/dirty-flag guards, 5/5 gate green) |
| 4 / Squad 10 | `wp/s10-perf-net` | 1 | `docs/work/PERF-NET.md` + `tools/bench/bench_net_codec.py` |
| 4 / Squad 10 | `wp/s10-perf-chunk` | 1 | `docs/work/PERF-CHUNK.md` + `tools/bench/bench_chunk_mem.py` |

## 3. Bounce & Integration Protocol
1. Snapshot/commit or stash the current dirty `main` working tree (11 staged + 119 modified files) before running `merge_queue.py merge`.
2. Merge in strict wave order: **Foundation/Protocol (Wave 1) -> World/Gameplay/Entity (Wave 3) -> Perf & Bench (Wave 4)**.
3. After each batch: run all 5 Goose gates + `tools/cli/check_deps.py` + `tools/cli` & `tools/difftest` unit tests + difftest regressions; bounce any failing branch cleanly.
4. Once `main` is quiet, run the exclusive bench slot (`bench_mspt.py` A/B/B/A + `bench_soak.py --duration-sec 3600`).
