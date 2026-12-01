# REL-GATE — Final 10-Point Done-When Release Gate Audit

> Audited: 2026-12-01 against `D:\LivingWorld-New` (HEAD `836d04f` + current working tree & Squad 10 isolated worktrees).

## 10-Point Done-When Scorecard

| # | Gate Criterion | Status | Verified Evidence |
|---|---|---|---|
| 1 | **Zero old-version grep** (`1.26.40`, `2193`, `26.50`, etc.) | **FAIL (1 hit)** | `src/protocol/bedrock_packets/handshake_login.goose:107: codec::write_string(body, "1.26.40");` (tracked in F13 / Squad 8). |
| 2 | **Java 26.3/777 & Bedrock 26.66/2225 E2E** | **PARTIAL** | Headless Java 777 & Bedrock 2225 RakNet/Cereal/BossEvent smoke pass; official BDS 1.26.66.1 live Login remains blocked (NetherNet auth control) & retail 26.66 visual check awaits manual user test. |
| 3 | **Hard DAG 0 cycles & 0 edition violations** | **PASS** | `python tools/cli/check_deps.py --json`: `228` `.goose` files, `1,299` internal edges, `0` violations, `0` cycles. |
| 4 | **Mandatory 5-Command Goose Gate** | **PASS (isolated) / PORT-COLLISION (main)** | `goose format --check` (PASS, 1.59s), `goose check livingworld.goose` (PASS, 7.16s), `goose check tests/run_tests.goose` (PASS, 9.09s). Isolated worktrees `wp/s10-perf-tick` & `wp/s10-perf-spatial` pass all 5 commands including `run_tests` & `build`. On main working tree during 100-agent swarm, `test_server.goose:206` hit UDP bind contention on port `39432` and `goose build` timed out at 55s under heavy CPU contention. |
| 5 | **Python CLI & Difftest Unit Tests** | **PASS (39/39)** | `tools/cli`: `6/6 PASS` (0.076s); `tools/difftest`: `33/33 PASS` (0.101s). Note: `tools/cli/run_ci.py` needs `-s tools/cli` & `-s tools/difftest` (top-level `-s tools` finds 0 tests without `__init__.py`). |
| 6 | **Registry Coverage (100% of 46,955 entries)** | **FAIL (Open)** | Static references `3,664 / 46,955` (`43,291` uncovered); runtime paired observations `24 / 46,955` (`0` strict-certified). Tracked by Squad 9 (`VER-COV`). |
| 7 | **Performance (<=5% A/B/B/A) & 1-Hour Soak** | **FAIL (Pending Exclusive Slot)** | `bench_mspt.py` (7/7 PASS) and `bench_soak.py` (self-test PASS + 12s live smoke RSS flat `8.60 -> 8.45 MiB`) ready. Exclusive main A/B/B/A & 3600s soak pending idle window after Wave 4 merge. |
| 8 | **Git Hygiene & Forbidden Files** | **WARN** | `AGENTS.md` is `9,491 B` (`< 13.5 KB` limit). `packs/` currently contains `livingworld_bedrock_boss_cooldown.mcpack` (gitignored, but `AGENTS.md` specifies empty `packs/` for default config). Main working tree has 11 staged + 119 modified files. |
| 9 | **Docs Sync** | **PASS** | `AGENTS.md`, `PROGRESS.md`, `BLOCKERS.md`, `PERF_LOG.md`, `bench/RESULTS.md`, and `docs/work/{F10,PERF,REL}*.md` updated with grounded evidence. |
| 10 | **Open P0/P1 Blockers Inventory** | **OPEN** | (a) `handshake_login.goose:107` `"1.26.40"`, (b) BDS 1.26.66.1 NetherNet authenticated Login oracle, (c) SteelMC Overworld 492/500 chunk leaf/flora residual delta (`99.7229%`), (d) strict per-tick motion/sound RNG parity, (e) exclusive-slot perf & 1h soak certification. |

## Release Verdict
**NOT YET READY FOR FINAL RELEASE TAG** — Gates 1, 2 (BDS/retail), 6, 7, and 10 remain open. All Squad 10 engineering optimizations, harnesses, and audit tooling are verified and ready for Wave 4 merge queue integration.
