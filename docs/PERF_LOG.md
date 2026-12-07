# Performance change log

## 2026-12-06 — VP-Wave-1 (`100/100` WPs) & VP-Wave-2 Audit Checkpoint (No New Runtime Benchmarks)

- **Audit & Ledger Restoration (`VP-PF01`, `VP-PF10`, `VP-W3-10`)**:
  - Completed `100/100` `VP-Wave-1` audit WPs (`docs/work/VP-MASTER-ROSTER.md`), including performance methodology (`docs/work/VP-PF01.md`), memory/stack layout (`docs/work/VP-PF03.md`), network throughput (`docs/work/VP-PF05.md`), native C/FFI security (`docs/work/VP-PF08.md`), CI reliability (`docs/work/VP-PF09.md`), docs/governance sync (`docs/work/VP-PF10.md`), and Wave-2 pre-check QA addendum (`docs/work/VP-QA10-W2-ADDENDUM.md`).
  - Restored canonical results ledger [`bench/RESULTS.md`](../bench/RESULTS.md) and corrected reverse-chronological ordering below (moving the `2026-12-04` Wave 19 entry above `2026-12-03`).
- **Honest Freshness & `G7` Gate Status**:
  - **Zero new exclusive-slot MSPT, RSS, or soak runs** have been executed since Wave 19 (`ebf8909`, `2026-12-04`). All active Wave-2/Wave-3 fixes (including `VP-PF03` stack-frame elimination and `VP-PF05` TX/compression/SCTP fixes) await exclusive-slot A/B/B/A verification on the immutable post-Wave-2/3 release commit.
  - `RSK-04` (`bots20` mean `0.7276 ms` vs `0.50 ms` Vanilla Java `26.3` target) and Gate **`G7`** remain **OPEN / FAIL**.

## 2026-12-04 — Wave 19 Integrated Exclusive Benchmark (`staging/w19-integration` `2d1e118` → `main` `ebf8909`)

Exclusive-slot `tools/bench/bench_mspt.py` (`--execution-slot exclusive`, 250 measured ticks after 200 warmup ticks, zero competing worker tabs):
- `idle`: mean `0.0568 ms`, p50 `0.0549 ms`, p95 `0.0737 ms`, p99 `0.0895 ms`, max `0.1005 ms`, `20.0005` effective TPS, `0` ticks > 50 ms (`-18.8%` vs `21cac60` `0.0700 ms`).
- `bots20`: mean `0.7276 ms`, p50 `0.7563 ms`, p95 `0.9115 ms`, p99 `0.9781 ms`, max `1.0606 ms`, `20.0000` effective TPS, `0` ticks > 50 ms (`-4.1%` vs `21cac60` `0.7591 ms`; p99 beats Vanilla Java `26.3` `1.20 ms`, mean remains above `0.50 ms` target).

## 2026-12-03 — Wave 15–16 Exclusive-Slot Breakthroughs (`bots300` & `chunkgen` FIRST PASS, `staging/w8-batch1` @ `30d9805..34a3503`)

- **Wave 15 Exclusive-Slot `bench_mspt.py` Suite (`30d9805`, `livingworld.exe` SHA-256 `a7c8d4fc...`, `bench/RESULTS.md`)**:
  - **`idle`**: mean `0.0709 ms`, p50 `0.0679 ms`, p95 `0.0990 ms`, p99 `0.1181 ms`, max `0.1706 ms`, `19.9999` TPS, `0` ticks `>50 ms`, Peak RSS **`9.45 MiB`** (`>110×` lower RSS than Java `26.3` `1,124.91 MiB`).
  - **`bots20`**: mean **`0.6649 ms`** (`-5.7%` vs W13 `0.7054 ms`), p50 `0.6258 ms` (`-11.3%`), p95 `0.9368 ms`, p99 **`1.0211 ms`** (beats Vanilla Java `26.3` `1.20 ms`), max `1.1626 ms`, `19.9976` TPS, `0` ticks `>50 ms`, Peak RSS **`16.21 MiB`** (`66.9×` lower than Java `1,083.79 MiB`), startup `31.64 ms` (`16.3×` faster).
  - **`bots100`**: mean `11.4151 ms`, p95 `13.0732 ms`, p99 `14.0327 ms`, max `19.8874 ms`, `20.0103` TPS, `0` ticks `>50 ms`, Peak RSS `33.29 MiB`.
  - **`bots300` (FIRST EXCLUSIVE PASS — `W15-PF03`)**: mean **`21.4675 ms`**, p50 `21.0882 ms`, p95 `26.7066 ms`, p99 `30.7881 ms`, max **`33.9557 ms`** (`< 50 ms` budget), **`20.0002` TPS**, `0` ticks `>50 ms`, Peak RSS **`73.40 MiB`** (`300/300` live moving bots).
  - **`world_io`**: mean `0.0607 ms`, p95 `0.0872 ms`, p99 `0.0925 ms`, `0` ticks `>50 ms`, Peak RSS `9.36 MiB`.
- **Lighting Budget Cap & Sync-Worldgen Stall Elimination (`e0b2bc8`, `ca6951b` — FIRST `chunkgen` PASS)**:
  - Capped per-tick lighting edits to `4 ms` (`src/world/world/lighting.goose`) and relit broadcasts to `2` chunks/tick (`src/world/world/scheduler.goose`, `src/protocol/crossplay/blocks.goose`).
  - Added non-loading `world::get_block_or_air` (`src/world/world/blocks.goose`, `play_world_move.goose`, `vitals*.goose`), eliminating `305–343 ms` Phase-0 `input` sync-worldgen stalls.
  - Exclusive `chunkgen` (`ca6951b`, 200 ticks, overworld seed `12345`, 2 sprinting bots, `vd=4`): mean **`1.4278 ms`**, p50 `0.3999 ms`, p95 `4.5344 ms`, p99 `5.4343 ms`, max **`5.9320 ms`**, **`19.9983` TPS**, **`0` ticks `>50 ms`**, Peak RSS `186.82 MiB`.
- **Wave 16 Hot-Path Follow-Ups (`624c8bd`, `34a3503`) — Pending Post-Soak Exclusive Re-Bench**:
  - `624c8bd`: Reused module-level anticheat `g_ac_outs` buffer on 20 Hz move/attack hot paths (`src/gameplay/anticheat/engine.goose`).
  - `34a3503`: Added `prune_stale_async_chunks` on Java chunk-window crossings (`src/protocol/java/chunks.goose`, `src/protocol/java/play_world_move.goose`).
- **1-Hour Exclusive Multi-Bot Soak (`D8`/`D12`) — PASS (`soak-1h-e0b2bc8.json`, SHA-256 `a81283bac24585f4112eab741a2bf4e23d3a89f5ebab4413ae6f341b417e3de7`)**: `bench_soak.py --duration-sec 3600 --bots 4 --port 29600` completed **`3600.219s`** (`ok: true`, `crashed: false`, `4/4` bots ready, `0` disconnects, `28,588` moves sent, `0` errors); **`72,002` ticks** at mean **`0.3742 ms`**, p50 **`0.3541 ms`**, p95 **`0.5943 ms`**, p99 **`0.6846 ms`**, max **`13.9741 ms`**, **`0` ticks `>50 ms`**; flat RSS across `709` post-warmup samples (`12.793 -> 9.879 MiB`, peak **`13.484 MiB`**, drift **`-2.914 MiB`**, slope **`-63.268 KiB/min`**, `private_drift=+0.387 MiB`, `private_slope=+1.444 KiB/min`).
- **Post-Soak Exclusive Profiled Re-Check (`a09de7f`, `--profile-tick`, `.cache/tmp/excl_w16/{bots20,chunkgen}.json`)**: `bots20` `0.7162 ms` mean / `1.0319` p95 / `1.2277` p99 / `19.9994` TPS / `0` >50 ms; `chunkgen` `1.5701 ms` mean / `5.2303` p95 / `6.1930` max / `20.0056` TPS / `0` >50 ms. (`W17-T04` actively targeting `< 0.50 ms` unprofiled `bots20` mean.)

## 2026-12-03 — Wave 11–14 Exclusive-Slot Baselines & Deterministic Proxies (`f8af5ec`, `9dd04e4`, `580053d`)

- **Wave 11 Exclusive Side-by-Side vs Java `26.3` (`f8af5ec`)**: `idle` `0.0523 ms` mean / `9.04 MiB` RSS vs Java `0.4 ms` / `1,031.46 MiB` (`7.65×` faster, `114×` lower RSS); `bots20` `0.7230 ms` mean / `1.0754 ms` p99 / `16.64 MiB` RSS vs Java `0.5 ms` mean / `1.2 ms` p99 / `1,018.58 MiB` (`61×` lower RSS, faster p99); `bots100` `11.3171 ms` mean / `13.2488 ms` p95 / `33.62 MiB` RSS.
- **Wave 13–14 Memory, BCE, Payload & Crypto Wins (`9dd04e4..580053d`)**:
  - `W13B-12` (`59191dd`): 3-tier pooled `BlockSec4/8/16`, split `LightNibbleSec`, pooled `BiomeSec` — Overworld Typical chunk **`102.73 → 38.95 KiB` (`2.64×`)**, 10k-chunk RSS `1,009.3 → 386.4 MiB`.
  - `W13-PF02` (`05bf6e8`): `src/entity/` kept BCE **`357 → 20` (`-94.4%`, `20/24` files at `0`)**.
  - `W13-BL01` (`50c38cc`): Heightmap dirty-tracking + inline `skylight_hm` cache (`-90.8%` sparse pillar reads).
  - `W13-BL02` (`ffff754`): Adaptive `0..16` bpb Bedrock SubChunk v9 (`-43.0%` wire payload on `(5,7)`: `34,290 → 19,553 B`).
  - `W13-BL06` (`883fedc`): Slicing-by-8 CRC-32C + AES-128 T-tables + 4-bit Shoup GHASH + fused DTLS GCM (`76 → 1` `gs_bld_append`/pkt).

## 2026-12-01 — Wave 6 Exclusive-Slot Benchmark & `lw_net.c` Zero-Malloc Deflate (`main` @ `e008fcc`)

- **`W6-MEM-01` (`3776ef4`) — Deflate & player memory**: Replaced per-call `malloc`/`free` inside `src/c/lw_net.c` zlib deflate with thread-local scratch (`3 → 0` mallocs/call, `393,216 B → 0 B`); added pooled `PlayerSkinData` storage in `player::Manager` (5-file protocol callsite migration tracked as follow-up ICR).
- **Exclusive-Slot `bench_mspt.py` Suite (`main` @ `e008fcc`, `livingworld.exe` SHA-256 `30bbb2182f78434215addfce2423f88dd38ffac675f508fe96d3e390ce49f520`)**:
  - **`idle`**: mean `0.0540 ms`, p95 `0.0756 ms` (-9.2% vs `9236469`), `0` ticks `>50 ms`, `20.0008` TPS, RSS `10.00 / 10.19 MiB`.
  - **`bots20`**: mean **`0.7277 ms`** (down from `3.0492 ms` on `9236469`, **4.19× faster**), p95 **`0.9937 ms`** (down from `5.0348 ms`, **5.07× faster**), max `1.0930 ms`, `0` ticks `>50 ms`, `19.9983` TPS, RSS `16.62 / 16.84 MiB`.
  - **`bots100`**: mean **`12.0001 ms`**, p95 **`14.5311 ms`**, max `15.7620 ms` (<32% of 50 ms budget), `0` ticks `>50 ms`, `19.9968` TPS, `2,244,224` RX packets, dispatch max lag `8.27 ms`, RSS `32.63 / 33.07 MiB`.
  - **`world_io`**: mean `0.0505 ms`, p95 `0.0693 ms`, world load `20.35 ms`, save `5.97 ms`, reload `20.35 ms`, RSS `9.06 / 9.25 MiB`.
- **Remaining Open**: Full 1-hour (`--duration-sec 3600`) soak (`bench_soak.py`) and exclusive-slot side-by-side comparison vs official Java `26.3` `server.jar`. See `bench/RESULTS.md`.

## 2026-12-01 — Wave 5 Tab #3 deterministic perf wins & shared-load harness smokes (`W5-PERF-01..05`, `996c66f`)

- **Measurement Policy (`docs/SUBAGENT_RULES.md` §3)**: All figures below are **deterministic proxies** (BCE counts, local scratch allocations, struct sizes) or **shared-load harness smoke runs** — **not** exclusive-slot MSPT/RSS baselines. Full exclusive-slot `bench_mspt.py` and 3600s `bench_soak.py` runs remain **pending** on `main @ 49d7972`.
- **`W5-PERF-01` (`7bab60f`) — Hot-kernel BCE elimination (`src/world/{chunk,light/*,redstone/*}`)**: Eliminated **`367 → 0`** kept bounds checks across 12 owned world/light/redstone files (**-100.0%**; `884` elided). `src/world` subsystem dropped **`513 → 146`** kept checks; whole program (`livingworld.goose`) dropped **`4,750 → 4,383`** (`4,450 → 4,093` index, `300 → 290` slice); global data stacks **`147 → 146`** (-1 via packed `u16[>..]` `g_rs_cache`).
- **`W5-PERF-02` (`7097439`) — Net codec & multi-player TX (`src/protocol/{java,bedrock}/*`)**: Eliminated **`13 → 0`** local `u8[>..]` scratch allocations across `java/transport` (`3 → 0`, reuse `0.7 → 1.0`), `java/poll` (`5 → 0`, reuse `0.444 → 1.0`), and `bedrock/poll` (`5 → 0`); replaced O(N) `shift_pop` loops with `.resize(keep)` in `java/transport`, `java/poll`, and `java/chunks`; added coalesced multi-player TX (`broadcast_play_nearby`, shared single `frame_compressed_into` pass in `send_observers_then_owner` / `broadcast_chunk_update` for `>= 2` recipients, pre-framed periodic `KeepAlive` in `g_ka_pkt`); elided 3 kept bounds checks in `bedrock/raknet.goose`.
- **`W5-PERF-03` (`8416a7e`) — Entity memory footprint (`src/entity/{mob,villager}/*`)**: Reduced `MobEntity` **`941 → 336 B`** (**-64.3%, 2.80×**) by pooling `MobPath` (`+577 B` allocated only while actively pathing) and narrowing 15 internal counters; reduced `Villager` **`818 → 578 B`** (**-29.3%, 1.42×**) by narrowing `GossipEntry` counters (`i32 → u8`).
- **`996c66f` — `SkinBridge` synchronous join stall**: Eliminated the `4.36s–4.53s` synchronous join stall in `src/protocol/crossplay/players.goose` (alongside Java `UseItemOn` / `/setblock` fixes).
- **`W5-PERF-04` (`b7432c5` / `844f3da`) — `tools/bench/bench_mspt.py` client dispatch hardening**: Replaced per-bot polling threads with a sharded non-blocking `DefaultSelector` pool (`BotSelectorPool`, max 60 sockets/thread), coalesced 29-byte TX (`MovePlayerPos` + `ClientTickEnd`), and O(1) cursor-based RX drain. In live `bots100` shared-load smoke (200 measured + 150 warmup ticks), reduced `movement_dispatch_max_lag_ms` from **`41.7 ms` → `10.918 ms`** (**3.82×**, `0` late dispatches, `240/240` scheduled dispatches validated, `2,249,598` RX packets drained cleanly).
- **`W5-PERF-05` (`050d460`) — `tools/bench/bench_soak.py` multi-bot soak harness (`docs/work/PERF-SOAK.md`)**: Added `--bots N` / `--move-interval-sec` (`SoakBotPool`, Java `26.3` protocol `777`) and fixed generated `config.yml` keys. Live 60s `--bots 4` shared-load smoke (`warmup=10s`, `interval=2s`): **`ok: true`**, `crashed: false`, `4/4` bots ready, `0` disconnects, `ticks_over_50ms: 0` (`1,201` ticks parsed), flat RSS (`rss_drift_mib: +0.012 MiB`, `rss_slope: -37.116 KiB/min`, `private_drift_mib: -0.051 MiB`, `private_slope: -87.970 KiB/min`).
- **Pending**: Exclusive-slot `bench_mspt.py` (`idle`, `bots20`, `bots100`, `bots300`, `chunkgen`, `world_io`) and 3600s `--bots 20` `bench_soak.py` run on `main @ 49d7972`. See `bench/RESULTS.md` and `docs/work/W5_TAB3_PERF_SOAK.md`.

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
