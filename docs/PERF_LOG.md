# Performance change log

## 2026-12-01 — Coalesced multi-recipient Java TX broadcast (`transport.goose`)

- **`src/protocol/java/transport.goose`**: Removed redundant per-recipient `flush_tx(c)` inside `broadcast_play_except` when `play_cnt >= 2` (both compressed and uncompressed paths); packets coalesce in each connection's `tx_buf` and flush once per connection at the end of `poll()` / `tick_once()` (`flush_all_tx`), cutting `O(N^2)` Winsock `send()` syscalls (`~9,900/tick` at 100 players) down to `O(N)` (`100/tick`) with identical wire bytes and sending tick.
- **Measured `bots100` Impact (`livingworld.exe`, 100 live Java `26.3` bots, ticks `223–262`, exclusive slot)**:
  - Tick `261` (100-bot movement burst): **`129.11 ms` (baseline `fa5a9e9`) → `54.73 ms` (`38ec819`) → `12.72 ms`** (**-90.1% total, 10.15× faster**; **-76.8% / 4.30×** from TX coalescing alone).
  - Steady ticks `223–262` with `100` online players: **`7.56–12.72 ms`** (**0 ticks > 13 ms**, <26% of the 50 ms 20-TPS budget).
  - Note: `bench_mspt.py`'s Python client-side dispatch loop lagged `41.7 ms` sending across 100 sockets (`next-tick lead -34.885 ms`) even though server `work_ns` stayed at `12.72 ms`.
- **Verification**: `goose format`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `check_deps.py` (`257` files, `1,394` edges, `0` cycles), `goose run tests/run_tests.goose` (`=== ALL TESTS PASSED ===`), `goose build` PASS.

## 2026-12-01 — `mobspawn::spawn_tick` & `nbt.goose` hot-path optimization (`4323cdd`, `38ec819`)

- **`src/protocol/nbt.goose` (`4323cdd`, `ICR-NET-02`)**: Replaced per-call local `u8[>..]` scratch buffers (`cerr`, `snbt_buf`) with module-level reusable buffers (`g_nbt_cerr`, `g_nbt_snbt_buf`). `tools/bench/bench_net_codec.py` deterministic proxy improved from `local_u8=2, reuse=0.0` to **`local_u8=0, reuse=1.0`** (`test_area12_ws6_nbt_persistence` PASS).
- **`src/entity/mobspawn.goose` (`38ec819`)**: Added early-out when both hostile and passive caps are full, switched `for p in pmgr.players` value-copy to zero-copy `for &p in pmgr.players`, and deduplicated player chunks via reusable `g_spawn_seen_cx`/`g_spawn_seen_cz` buffers.
- **Measured `bots100` Impact (`livingworld.exe`, 100 live Java `26.3` bots, ticks `223–262`)**:
  - Periodic 5-tick `mobspawn` spike (`ticks 227, 232, 237, 242, 247, 252, 257, 262`): **`38.2–46.1 ms` → `8.2–10.0 ms`** (**-78%**, ~4.5× faster; eliminated completely).
  - First movement-burst tick (`tick 261`): **`129.1 ms` → `54.7 ms`** (**-57.6%**, 2.36× faster; steady ticks `6.9–11.5 ms`). Note: tick `261` still exceeded the 50 ms single-tick lead bound (`-33.14 ms`), so `bots100` full movement completion remains open for further O(N²) broadcast/position-sync optimization.

## 2026-11-30 — Measured tick-phase optimization

Added opt-in phase telemetry for input, scheduled, random, player, entity and tail work, validated by the harness as an exact partition of every measured tick. Baseline input+random accounted for about 70.5% of mean tick work. Replace repeated loaded-chunk lookup for the sampled block with a direct state read, skip three inert canonical states before name allocation, and bulk-append bounded Java transmission bytes. Matched diagnostic runs show random mean -15.94% and input mean -4.24%; no per-function attribution. Unprofiled A/B/B/A final: mean -4.15%/-0.91%, p50 -0.51%/-1.18%, p95 -3.96%/+0.39%, p99 -8.66%/+2.77%, max -57.30%/+6.31%, no deadline misses. Client dispatch max lag +17.31%/-6.62%. Full gate remains failed; raw data, all metrics and limitations in bench/RESULTS.md. Retain real wire/oracle regressions, do not remove packet work to improve timing.

## 2026-11-30 — 20 Hz hot-path optimization pass

Replaced string-comparing `blocks::props(id).name == "minecraft:fire"` in `is_fire_state` with O(1) cached `blocks::default_state_id(id)` comparison; unified per-player column `world::get_block` reads across `tick_player_motion` and `tick_player_environment` (`tick_player_motion_and_environment`); added `pending_players` fast-path gate to `AdvancementStore`; added `s.peers.len == 0` early-return, zero-copy `Player&`/`Mob&` refs, and empty-entity trig skip in `src/protocol/bedrock/session.goose`; guarded `sync_attack_cooldown_hud` in `src/server/server_loop.goose`. Fresh 2-bot 400-tick movement run (`.cache/bench-opt-after.json`): `effective_tps 19.9999`, `mean 0.315017 ms`, `p50 0.29725 ms` (below both prior A1/A2 baselines), `p95 0.422325 ms`, `p99 0.470198 ms`, `max 0.5579 ms`, `0` ticks >50 ms. See `bench/RESULTS.md`.

## 2026-11-30 — Drowning lifecycle and CPU capture

Immediate-baseline two-bot movement A/B/B/A (400 measured ticks each): p95 -2.83%/+5.14%, p99 +1.34%/+4.26%, max +6.73%/-32.10%. Full 5% gate remains failed. Separate WPR CPU ETL saved and validated by tracerpt (zero lost events), but no function-level symbol attribution on this host; no speculative hot-path optimization is justified from these counts. See `bench/RESULTS.md`. Active drowning/heal and same-scenario vanilla performance remain unmeasured.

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
