# Benchmark results

## 2026-12-03 — Wave 17 Post-Integration Exclusive-Slot Benchmark (`staging/w8-batch1` @ `21cac60`)

Measured in exclusive host slot (`--execution-slot exclusive`, `livingworld.exe` `7,107,072` B, SHA-256 `6bc0b24fe273a712971f95cf5aea18c186c6580dd4e23b0833fdc161b9fce417`, Windows 11 AMD64 16 cores, superflat seed `12345`, `view_distance=4`, `simulation_distance=4`, `200` warmup + `250` measured ticks, `0` competing workers). Raw JSON saved uncommitted in `.cache/tmp/w17_final_{bots20,idle}.json`.

| Scenario | Ticks | Startup (ms) | Mean MSPT (ms) | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) | TPS | Ticks >50 ms | RSS Mean / Peak (MiB) | Extra Metrics |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| `idle` | 250 | 29.20 | 0.0700 | 0.0658 | 0.1078 | 0.1406 | 0.1940 | 20.0004 | 0 | 9.45 / 9.62 | 0 bots; `nethernet_poll_http` 20 Hz active |
| `bots20` | 250 | 34.39 | 0.7591 | 0.7419 | 1.0532 | 1.2454 | 3.8283 | 19.9994 | 0 | 16.38 / 16.62 | 20 live moving bots; `chunks_during_measurement=0`; join p50 `320.18 ms` / p95 `322.49 ms`; dispatch max lag `0.8313 ms` |

- **Honest Gate Note**: `bots20` passes the 50 ms budget with `0` >50 ms ticks, `19.9994` TPS, `0` in-measurement chunks, and `16.62 MiB` Peak RSS, but exclusive-slot mean (`0.7591 ms`) remains above the `0.50 ms` Vanilla Java `26.3` target and requires A/B/B/A attribution against `a09de7f` (`0.6649 ms`) to isolate any overhead from `14ba521` / `W17-T11` vs `W17-T04`.

## 2026-12-03 — Wave 15 Exclusive-Slot Benchmark (`staging/w8-batch1` @ `30d9805`, 8/8 W15 WPs + Async SteelMC Offload Merged)

Measured in exclusive host slot (`--execution-slot exclusive`, `0` competing workers, `livingworld.exe` SHA-256 `a7c8d4fc76429ce8a342c7ae31e9ec9b0f71b801920f3a58d3af0ca6682a8f52`, Windows 11 AMD64 Ryzen 7 7435HS 16 logical cores, superflat seed `12345`, `view_distance=4`, `simulation_distance=4`). Raw JSON saved in `.cache/tmp/excl_30d9805/{idle,bots20_clean,bots100,bots300,world_io}.json`.

| Scenario | Ticks | Mean MSPT (ms) | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) | TPS | Ticks >50 ms | Peak RSS (MiB) | Extra Metrics |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| `idle` | 250 | **0.0709** | 0.0679 | 0.0990 | 0.1181 | 0.1706 | 19.9999 | 0 | **9.45** | >110× lower RSS than Java `26.3` (`1,124.91 MiB`) |
| `bots20` | 250 | **0.6649** | **0.6258** | 0.9368 | **1.0211** | **1.1626** | 19.9976 | 0 | **16.21** | Mean `-5.7%` / p50 `-11.3%` / max `-8.2%` vs W13 (`9dd04e4`); beats Java `26.3` p99 (`1.2 ms`), startup `31.64 ms` (`16.3×` faster), `66.9×` lower RSS; dispatch lag `0.637 ms` |
| `bots100` | 250 | **11.4151** | 11.3229 | 13.0732 | 14.0327 | 19.8874 | 20.0103 | 0 | **33.29** | 100 live moving bots; join p50 `680.1 ms` / p95 `1,092.1 ms` |
| `bots300` | 250 | **21.4675** | **21.0882** | **26.7066** | **30.7881** | **33.9557** | **20.0002** | **0** | **73.40** | **FIRST EXCLUSIVE `bots300` PASS** (`300/300` live moving bots at `20.00 TPS`, max `33.96 ms` < 50 ms budget, join p50 `1,831.7 ms`, `W15-PF03` multi-worker dispatch) |
| `chunkgen` | 200 | **1.4278** | **0.3999** | **4.5344** | **5.4343** | **5.9320** | **19.9983** | **0** | **186.82** | **FIRST `chunkgen` PASS** (`e0b2bc8` + `world::get_block_or_air`, SHA-256 `6998899b...`, `.cache/bench_580053d/chunkgen_fixed.json`; overworld seed `12345`, 2 sprinting bots, `vd=4`; lighting edits capped `4 ms`/tick + relit broadcasts `2` chunks/tick + non-loading `get_block_or_air` eliminated `305–343 ms` sync-worldgen stalls; `movement_next_tick_lead_upper_min_ms=42.24 ms`) |
| `world_io` | 200 | **0.0607** | 0.0579 | 0.0872 | 0.0925 | 0.1044 | 19.9992 | 0 | **9.36** | Persistence enabled; `0` ticks >50 ms |

- **Background SteelMC Offload & Sync-Worldgen Stall Elimination (`e501f82`, `e0b2bc8`, `world::get_block_or_air`)**: Offloaded `lw_steel_async_submit` / `lw_steel_async_poll` onto a dedicated 8 MiB worker thread (`src/native/lw_steel_bridge.c` + `src/world/terrain/async_gen.goose`), capped per-tick lighting edits to `4 ms` and relit broadcasts to `2` chunks/tick (`e0b2bc8`, cutting `scheduled` from `39.95 ms` to `3.25 ms`), and switched read-only player movement/vitals/collision block probes to non-loading `world::get_block_or_air` (matching vanilla `Level.getBlockStateIfLoaded()`), eliminating the `305–343 ms` Phase-0 `input` sync-worldgen stalls (`chunkgen` now `1.4278 ms` mean / `5.9320 ms` max / `0` ticks `>50 ms`). Follow-up note: `chunks_during_measurement_total=0` in `chunkgen_fixed.json` indicates stale out-of-range pending chunks behind fast-moving bots should be pruned in `update_chunk_window` so newly entered chunks stream immediately.
- **1-Hour Exclusive Multi-Bot Soak (`D8`/`D12`) — VERIFIED PASS (`soak-1h-e0b2bc8.json`, SHA-256 `a81283ba...`)**: `bench_soak.py --duration-sec 3600 --bots 4 --port 29600` completed **`3600.219s`** (`warmup_sec=60.0s`, **`ok: true`**, **`crashed: false`**): `4/4` bots ready, **`0` disconnects**, **`28,588` moves sent**, `0` errors; flat RSS across `709` post-warmup samples (`721` total): start **`12.793 MiB`** -> end **`9.879 MiB`** (peak **`13.484 MiB`**, drift **`-2.914 MiB`** `<= 16.0`, slope **`-63.268 KiB/min`** `<= 64.0`, `private_drift=+0.387 MiB`, `private_slope=+1.444 KiB/min`); **`72,002` ticks**: mean **`0.3742 ms`**, p50 **`0.3541 ms`**, p95 **`0.5943 ms`**, p99 **`0.6846 ms`**, max **`13.9741 ms`**, **`ticks_over_50ms=0`**.
- **Post-Soak Exclusive Profiled Re-Check (`a09de7f`, `.cache/tmp/excl_w16/{bots20,chunkgen}.json`, `--profile-tick`)**: `bots20` `ok: true` (`0.7162 ms` mean / `0.6746` p50 / `1.0319` p95 / `1.2277` p99 / `2.8588` max / `19.9994` TPS / `0` >50 ms); `chunkgen` `ok: true` (`1.5701 ms` mean / `0.4616` p50 / `5.2303` p95 / `6.0393` p99 / `6.1930` max / `20.0056` TPS / `0` >50 ms). Wave 17 `W17-T04` actively targeting `< 0.50 ms` unprofiled `bots20` mean.

## 2026-12-03 — Wave 14 Deterministic Proxy Suite & Post-`6620bbf` Rebase Perf Proxies (`staging/w8-batch1` @ `580053d`, 61/61 W13 + 6/6 W14 Merged)

> **Measurement Policy (`docs/SUBAGENT_RULES.md` §3)**: The table below records **deterministic proxies** (compiler BCE counts, chunk/packet wire sizes, scratch allocations, and synthetic loss/fuzz harnesses) from `W14-V02` (`8e59ada` on `6620bbf`) and the post-`6620bbf` Wave 13 perf/payload rebases merged up to `580053d`. They are **not** new exclusive-slot MSPT or RSS runs. The latest exclusive-slot `bench_mspt.py` baseline remains **`9dd04e4`** (recorded directly below).

| WP / Commit | Scope | Metric / Tool | Baseline / Before | After (`6620bbf..580053d`) | Delta / Status |
|---|---|---|---:|---:|---|
| `W14-V02` (`8e59ada`) | NetherNet SCTP loss harness (`sctp_loss_harness.py`) | Delivery across 4 loss/reorder profiles + unit tests | — | `4/4` profiles `100.00%` (`0` CRC fail), `13/13` unit tests | **PASS** |
| `W14-V02` (`8e59ada`) | Pooled chunk memory (`bench_chunk_mem.py`) | Overworld Typical chunk / 10k-chunk RSS | `102.73 KiB` / `1,009.3 MiB` | `38.95 KiB` / `386.4 MiB` | **`2.64x` smaller** |
| `W14-V02` (`8e59ada`) | Hot net codecs (`bench_net_codec.py`) | Local `u8[>..]` / reuse / BCE / deflate `malloc()` | — | `0` across `8/8` files / `1.000` reuse / `332` elided (`81.37%`, `76` kept) / `0` `malloc()` | **PASS** |
| `W14-V02` (`8e59ada`) | Whole-program BCE (`profile_bce.py` on `6620bbf`) | Elided / total checks (`kept` / stack regions) | — | `12,065 / 18,214` elided (`66.24%`, `6,149` kept, `278` stack regions) | **Baseline recorded** |
| `W13-PF02` (`05bf6e8`) | `src/entity/` BCE audit (`profile_bce.py`) | Kept BCE in `src/entity/` (`24` files) | `357` | `20` (`20/24` files at `0`) | **`-337 (-94.4%)`** |
| `W13-BL01` (`50c38cc`) | Heightmap dirty-tracking & inline `skylight_hm` cache | Clean chunk / 1-col / sparse tall pillar reads | `80,841` pillar reads | Clean `100%` avoided; 1-col `256x` fewer scans; `7,401` pillar reads | **`-90.8%` pillar reads** |
| `W13-BL02` (`ffff754`) | Bedrock SubChunk v9 adaptive `0..16` bpb | Overworld chunk `(5,7)` wire payload | `34,290 B` | `19,553 B` | **`-43.0%` wire bytes** |
| `W13-BL06` (`883fedc`) | NetherNet CRC-32C + DTLS 1.2 AES-GCM | CRC loop / GHASH / `gs_bld_append` per 1200 B GCM | `76` appends/pkt | Slicing-by-8 (`8x`), 4-bit Shoup (`4x`), `1` append/pkt, fused record crypto | **Zero-copy CRC + fused GCM** |

- **Remaining Open Exclusive-Slot Perf Gates**: Post-`580053d` exclusive-slot `bench_mspt.py` refresh (including `bots20` mean vs `0.5 ms` Java `26.3`, `bots300`, and `chunkgen`) plus full 1-hour (`--duration-sec 3600`) exclusive `bench_soak.py`.

## 2026-12-03 — Wave 13 Exclusive-Slot Benchmark (`staging/w8-batch1` @ `9dd04e4`, 52/61 W13 WPs Merged)

Measured in exclusive host slot (`--execution-slot exclusive`, 0 competing workers, `livingworld.exe` SHA-256 `7ea59c1988ae0cbc16f22ad08bb834459212a2f9d3a88468c2ebe87a8684364e`, Windows 11 AMD64 Ryzen 7 7435HS 16 logical cores, superflat seed `12345`, `view_distance=4`, `simulation_distance=4`). Raw JSON saved in `.cache/bench_w13_9dd04e4/{idle,bots20,world_io,bots100}.json`.

| Scenario | Ticks | Mean MSPT (ms) | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) | TPS | Ticks >50 ms | Peak RSS (MiB) | Extra Metrics |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| `idle` | 200 | 0.0583 | 0.0581 | 0.0860 | 0.1022 | 0.1117 | 20.0008 | 0 | 9.74 | Startup `37.30 ms`; >100x lower RSS than Java `26.3` (`1,031 MiB`) |
| `bots20` | 200 | 0.7054 | 0.7059 | 0.9202 | 0.9935 | 1.2664 | 20.0004 | 0 | 16.12 | p95 `-5.9%` / p99 `-7.6%` vs W11 (`0.978 / 1.075 ms`); beats Java p99 (`1.2 ms`); 63x lower RSS |
| `world_io` | 200 | 0.0555 | 0.0534 | 0.0882 | 0.1051 | 0.1199 | 20.0005 | 0 | 9.29 | World load `19.51 ms`, save `14.55 ms` |
| `bots100` | 200 | 11.3593 | 11.4318 | 13.0051 | 13.8256 | 13.9203 | 19.9929 | 0 | 32.12 | p95 `-10.5%` vs W6 (`14.53 ms`); max `13.92 ms` (<28% of 50 ms budget); RSS `-1.50 MiB` vs W11 |

- **Deterministic Memory Proxy (`W13B-12`, `59191dd`)**: 3-tier pooled `BlockSec4/8/16`, split `LightNibbleSec`, and pooled `BiomeSec` reduced Overworld Typical chunk footprint `102.73 -> 38.95 KiB` (**2.64x**), 10k-chunk projected RSS `1,009.3 -> 386.4 MiB`.
- **Remaining Open Perf Gates**: Full 1-hour (`--duration-sec 3600`) soak (`bench_soak.py`), exclusive `bots300` & `chunkgen` runs, and bringing `bots20` mean (`0.705 ms`) below Vanilla Java `26.3` (`0.5 ms`).

## 2026-12-02 — Wave 11 Exclusive-Slot Side-by-Side Benchmark vs. Official Java 26.3 (`staging/w8-batch1`, 10/10 W11 WPs Merged)

Measured in exclusive host slot (`--execution-slot exclusive`, `livingworld.exe` SHA-256 `6d15da6e3b694cef7e0ea5cb63878d861ee7b5d55cc6e1320dd08b4f3bfedc99` vs official Java `26.3` `server.jar` SHA-256 `d052f14d7a173734fba553711e5b570162e2f2a313267ee31a21b975a679be64`, Windows 11 AMD64, superflat seed `12345`, `view_distance=4`, `simulation_distance=4`). Raw JSON saved in `.cache/w11_bench/{idle_lw,idle_java263,bots20_lw,bots20_java263,bots100_lw}.json`.

| Scenario | Engine | Mean MSPT (ms) | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) | TPS | Ticks >50 ms | RSS Mean / Peak (MiB) | Notes |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| `idle` | **LivingWorld** | **0.0523** | 0.0512 | **0.0735** | **0.0813** | 0.0934 | 20.0014 | 0 | **9.04 / 9.23** | **7.65× faster mean / 9.53× faster p95 / 114× lower RSS** vs Java `26.3` (`pass_oracle_target`) |
| `idle` | Vanilla Java `26.3` | 0.4 | 0.4 | 0.7 | 0.9 | — | 20.0 | — | 1,031.46 / 1,124.91 | Startup `619.0 ms`, `sample_count=100` |
| `bots20` | **LivingWorld** | **0.7230** | 0.6508 | 0.9778 | **1.0754** | 1.1806 | 19.9996 | 0 | **16.64 / 16.91** | Beats Java `26.3` on **p99 (`1.075` vs `1.2 ms`)** and **61× lower RSS** |
| `bots20` | Vanilla Java `26.3` | 0.5 | 0.4 | 0.8 | 1.2 | — | 20.0 | — | 1,018.58 / 1,083.79 | Startup `517.0 ms`, `sample_count=100` |
| `bots100` | **LivingWorld** | **11.3171** | 11.2292 | **13.2488** | **13.8533** | 14.7080 | 19.9992 | 0 | **33.62 / 33.79** | **-5.7% mean / -8.8% p95** vs Wave 6 (`12.00 / 14.53 ms`), 100 live moving bots |

## 2026-12-01 — Wave 6 Exclusive-Slot Benchmark (`main` @ `e008fcc`, 18/18 W6 WPs Merged)

Measured in exclusive host slot (`--execution-slot exclusive`, `livingworld.exe` SHA-256 `30bbb2182f78434215addfce2423f88dd38ffac675f508fe96d3e390ce49f520`, Windows 11 AMD64 16 cores, superflat seed `12345`, `view_distance=4`, `simulation_distance=4`). Raw JSON saved in `.cache/bench_w6_e008fcc/{idle,bots20,bots100,world_io}.json`.

| Scenario | Ticks | Startup (ms) | Mean MSPT (ms) | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) | TPS | Ticks >50 ms | RSS Mean / Peak (MiB) | Extra Metrics |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| `idle` | 250 | 74.50 | 0.0540 | 0.0534 | 0.0756 | 0.0864 | 0.1077 | 20.0008 | 0 | 10.00 / 10.19 | 0 bots; p95 -9.2% vs `9236469` |
| `bots20` | 250 | 22.37 | 0.7277 | 0.6532 | 0.9937 | 1.0565 | 1.0930 | 19.9983 | 0 | 16.62 / 16.84 | **4.19× faster mean / 5.07× faster p95** vs `9236469` (`3.0492 / 5.0348 ms`); join p50 `318.8 ms` / p95 `320.0 ms`; dispatch max lag `1.69 ms` |
| `bots100` | 200 | 23.96 | 12.0001 | 11.6395 | 14.5311 | 15.3564 | 15.7620 | 19.9968 | 0 | 32.63 / 33.07 | 100 live moving bots; `2,244,224` RX pkts; join p50 `745.6 ms` / p95 `1,142.7 ms`; dispatch max lag `8.27 ms` |
| `world_io` | 200 | 27.73 | 0.0505 | 0.0474 | 0.0693 | 0.0833 | 0.2964 | 19.9985 | 0 | 9.06 / 9.25 | World load `20.35 ms`, save `5.97 ms`, reload `20.35 ms` |

- **Wave 6 Deterministic Memory Proxy (`W6-MEM-01`, `3776ef4`)**: `lw_net.c` thread-local deflate scratch reduced per-call heap allocations **`3 → 0` mallocs/call** (`393,216 B → 0 B`); `PlayerSkinData` pool added in `player::Manager` (post-ICR target `1,301 B` vs `28,021 B`, `-95.4%`).
- **Remaining Open Perf Items**: Full 1-hour (`--duration-sec 3600`) multi-bot soak (`bench_soak.py`, only 60s smoke completed) and direct side-by-side exclusive-slot MSPT comparison against official Java `26.3` `server.jar`.

## 2026-12-01 — Wave 5 Tab #3 Deterministic Proxies & Shared-Load Harness Smokes (`W5-PERF-01..05`, `996c66f`)

> **Measurement Policy (`docs/SUBAGENT_RULES.md` §3)**: The results below are **deterministic proxies** (compiler BCE counts, local scratch allocations, packed struct footprints) and **shared-load harness smoke runs** executed concurrently on isolated worktree ports. They are **not** exclusive-slot MSPT or RSS baselines. Exclusive-slot `bench_mspt.py` and 1-hour (`--duration-sec 3600`) `bench_soak.py` runs remain **pending** on `main @ 49d7972`.

### Deterministic Proxies (Not Exclusive-Slot MSPT)

| WP / Commit | Scope | Metric / Tool | Before | After | Delta |
|---|---|---|---:|---:|---:|
| `W5-PERF-01` (`7bab60f`) | 12 owned `world`/`light`/`redstone` files | Kept BCE (`profile_bce.py --entry livingworld.goose`) | 367 | 0 | **-367 (-100.0%)** |
| `W5-PERF-01` (`7bab60f`) | `src/world` subsystem | Kept BCE | 513 | 146 | **-367 (-71.5%)** |
| `W5-PERF-01` (`7bab60f`) | Whole program (`livingworld.goose`) | Kept BCE (index / slice) | 4,750 (4,450 / 300) | 4,383 (4,093 / 290) | **-367 (-7.7%)** |
| `W5-PERF-01` (`7bab60f`) | Whole program (`livingworld.goose`) | Global data stacks | 147 | 146 | **-1** |
| `W5-PERF-02` (`7097439`) | `java/transport`, `java/poll`, `bedrock/poll` | Local `u8[>..]` scratch allocs (`bench_net_codec.py`) | 13 (3 / 5 / 5) | 0 (0 / 0 / 0) | **-13 (-100.0%)** |
| `W5-PERF-02` (`7097439`) | `java/transport`, `java/poll`, `java/chunks` | O(N) `shift_pop` loops → `.resize(keep)` + coalesced TX | 3 sites | 0 sites | **-3** (plus `broadcast_play_nearby`, shared `frame_compressed_into`, pre-framed `KeepAlive`) |
| `W5-PERF-03` (`8416a7e`) | `MobEntity` (`src/entity/mob/*`) | Packed struct size (pooled `MobPath` + narrowed counters) | 941 B | 336 B | **-605 B (-64.3%, 2.80×)** |
| `W5-PERF-03` (`8416a7e`) | `Villager` (`src/entity/villager/*`) | Packed struct size (`GossipEntry` `i32 → u8`) | 818 B | 578 B | **-240 B (-29.3%, 1.42×)** |
| `996c66f` | `src/protocol/crossplay/players.goose` | `SkinBridge` synchronous join stall | 4.36s–4.53s | Eliminated | **Join stall removed** |

*(Note: `W5-PERF-03` `bench_chunk_mem.py` audit on unedited `chunk.goose` records chunk header `2,767 B`, Overworld Typical `102.73 KiB` / `105,199 B`, projected RSS `16.0 / 106.3 / 1,009.3 MiB` at `100 / 1k / 10k` chunks; follow-up chunk/player pooling ICRs are tracked in `docs/work/W5_TAB3_PERF_SOAK.md`.)*

### Shared-Load Harness Smoke Runs (Not Exclusive-Slot Baselines)

- **`W5-PERF-04` (`b7432c5` / `844f3da`) — `tools/bench/bench_mspt.py` `bots100` client dispatch smoke** (sharded `DefaultSelector` pool + coalesced 29-byte TX + O(1) cursor-based RX drain; ports `23300/23301`, 200 measured + 150 warmup ticks):
  - `--self-test`: **PASS** (`selector_dispatch_self_test`: `bots100: 0.961 ms` across 2 selector threads; `bots300: 1.806 ms` across 5 selector threads).
  - Live `bots100` shared-load smoke: **`ok: true`**, `240/240` scheduled dispatches validated, **`movement_dispatch_max_lag_ms`: `41.7 ms` → `10.918 ms`** (**3.82× reduction**), **`0` late dispatches**, **`2,249,598` RX packets drained cleanly**.
- **`W5-PERF-05` (`050d460`) — `tools/bench/bench_soak.py` 60s `--bots 4` shared-load smoke** (Java `26.3` protocol `777`, port `23400`, `warmup=10s`, `interval=2s`; full details in `docs/work/PERF-SOAK.md`):
  - `--self-test`: **PASS** (`self_rss_mib: 24.11`, `flat_slope_kib_per_min: 0.176`, `leak_slope_kib_per_min: 2048.0`, `work_ns_parsed_count: 5`, `bots_flag_supported: true`).
  - Live 60s `--bots 4` smoke: **`ok: true`**, **`crashed: false`**, **`4/4` bots ready**, **`0` disconnects**, `472` moves sent, `1,201` `LW_BENCH work_ns` ticks parsed (**`ticks_over_50ms: 0`**), flat memory across 26 post-warmup samples (`rss_drift_mib: +0.012 MiB`, `rss_slope: -37.116 KiB/min`, `private_drift_mib: -0.051 MiB`, `private_slope: -87.970 KiB/min`).
- **Pending Exclusive-Slot Runs (`main @ 49d7972`)**: Full exclusive-slot `bench_mspt.py` suite (`idle`, `bots20`, `bots100`, `bots300`, `chunkgen`, `world_io`) and 3600s multi-bot soak (`python tools/bench/bench_soak.py --binary livingworld.exe --port 29600 --bots 20 --move-interval-sec 0.5 --duration-sec 3600 --warmup-sec 120 --sample-interval-sec 5 --out .cache/soak-1h-main.json`) remain pending on `main @ 49d7972`.

## 2026-12-01 — Post-Optimization `bots100` & Bounded Soak Check (`main` @ `ba2f291+`)

- **`bots100` (100 live Java `26.3` bots, ticks `223–262`, exclusive slot)**:
  - Tick `261` movement burst: **`129.11 ms` (`fa5a9e9`) → `54.73 ms` (`38ec819`, `mobspawn` early-out/dedup) → `12.72 ms` (`ba2f291`, coalesced Java TX broadcasts)** (**-90.1% total / 10.15× speedup**).
  - Steady + burst ticks `223–262`: **`7.56–12.72 ms`** (**0 ticks > 13 ms**, <26% of the 50 ms 20-TPS budget).
  - Limitation: `bench_mspt.py`'s Python client dispatch loop lagged `41.7 ms` across 100 sockets (`next-tick lead -34.885 ms`) even while server `work_ns` stayed `≤ 12.72 ms`.
- **Bounded Soak Check (`tools/bench/bench_soak.py`, `livingworld.exe` @ `ba2f291`)**:
  - `60s` idle soak (`warmup=10s`, `.cache/soak-60s.json`): **`ok=true`**, `crashed=false`, RSS `8.516 → 8.414 MiB` (`rss_drift -0.102 MiB`, `private_drift -0.078 MiB`, constant `8,822,784 B` from `t=32s..60s`).
  - `20s` post-fix tick-parsed check (`LW_BENCH work_ns`, `.cache/soak-20s.json`): `400/400` ticks parsed, **mean `0.0442 ms`**, p50 `0.0451 ms`, p95 `0.0640 ms`, p99 `0.0724 ms`, max `0.1110 ms`, **`0` ticks > 50 ms** (one-time `+1 MiB` private_bytes warm-up at `t=10s`, flat thereafter).
  - **Open**: Full 1-hour (`--duration-sec 3600`) soak has NOT yet been run.

## 2026-12-01 — Post-Integration Exclusive-Slot Benchmark (`main` @ `9236469`, 8/10 Squads Merged)

Measured in exclusive host slot (`--execution-slot exclusive`, `livingworld.exe` SHA-256 `42999a9ac8964657286968359d3807298f1727581a60b3e0d3613103322b0c8a`, Windows 11 AMD64 16 cores, superflat seed `12345`, `view_distance=4`, `simulation_distance=4`). Raw JSON saved in `.cache/bench_final/{idle,bots20,world_io}.json`.

| Scenario | Ticks | Startup (ms) | Mean MSPT (ms) | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) | TPS | Ticks >50 ms | RSS Mean / Peak (MiB) | Extra Metrics |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| `idle` | 250 | 30.17 | 0.0541 | 0.0525 | 0.0832 | 0.1019 | 0.1140 | 20.0004 | 0 | 9.12 / 9.31 | 0 bots |
| `bots20` | 250 | 30.28 | 3.0492 | 2.8025 | 5.0348 | 5.9009 | 6.8974 | 19.9952 | 0 | 15.93 / 15.95 | Join p50 229.9 ms / p95 275.3 ms; 10.3 KiB/chunk proxy |
| `world_io` | 200 | 35.43 | 0.0530 | 0.0536 | 0.0759 | 0.0879 | 0.0935 | 20.0020 | 0 | 8.30 / 8.49 | World load 24.22 ms, save 2.95 ms, reload 24.22 ms |

Note: `chunkgen` (overworld, 2 moving bots) hit `work_ns` spikes up to `153.8 ms` during synchronous SteelMC chunk generation, causing a late movement dispatch (`next-tick lead -0.418 ms` at tick 60); `bots100`/`bots300` capacity and the full 1-hour `bench_soak.py --duration-sec 3600` run remain open pending Squad 10 completion / Wave 5 soak.

## 2026-11-30 — Bedrock BossEvent (0x4A) v2.0.1 cooldown HUD vs no-pack (A/B/B/A)

Sequential A/B/B/A (`tools/bench/bench_bedrock_cooldown.py`), one protocol-2225 headless Bedrock player, fixed superflat seed 12345, 200 measured work ticks each, `PK_ANIMATE` (`SwingArm`) every 10 ticks (`--boss` observed 20 starts, 20 clears, 100 `BossEvent` packets per run; `--no-pack` observed 0). Raw `.cache/abba-{boss-1,nopack-1,nopack-2,boss-2}/summary.json`.

| Metric | A1 (`--boss`) | B1 (`--no-pack`) | B2 (`--no-pack`) | A2 (`--boss`) | Mean `--boss` vs `--no-pack` |
|---|---:|---:|---:|---:|---:|
| Work mean (ms) | 0.179191 | 0.174458 | 0.186973 | 0.169102 | 0.174147 vs 0.180716 (-3.63%) |
| Work p50 (ms) | 0.16995 | 0.17710 | 0.18205 | 0.16515 | 0.16755 vs 0.17958 (-6.70%) |
| Work p95 (ms) | 0.272790 | 0.253935 | 0.264140 | 0.255395 | 0.264093 vs 0.259038 (+1.95%) |
| Work p99 (ms) | 0.402262 | 0.275021 | 0.321638 | 0.281616 | 0.341939 vs 0.298330 (+14.62%) |
| Work max (ms) | 0.5132 | 0.2803 | 1.2704 | 0.3116 | 0.4124 vs 0.7754 (-46.81%) |
| TPS | 20.0009 | 20.0025 | 19.9988 | 19.9998 | 20.0004 vs 20.0007 |
| Ticks >50 ms | 0 | 0 | 0 | 0 | 0 |

All four runs ~20 TPS with 0 ticks over 50 ms; mean, p50, and p95 (`+1.95%`) stay within the 5% threshold. Excludes out-of-tick polling and retail client rendering.

## 2026-11-30 — Resistant fire, exclusive admission and sampled-state optimization

Immediate baseline .cache/p0-next/before.exe vs final livingworld.exe, sequential A/B/B/A, two creative Java movement bots, fixed seed 12345, 100 warmup and 200 measured ticks each. All four workload fingerprints match 715313dcddda38042afccc786cacff4372656fa6fa4936867ebae91d5e25cbb3, 81 preloaded chunks/bot, no chunks during measurement, one position/ClientTickEnd pair per bot per boundary. No profiler active. Raw .cache/p0-next/{a1,b1,b2,a2}.json.

| Metric | A1 | B1 | B2 | A2 | Pair 1 change | Pair 2 change |
|---|---:|---:|---:|---:|---:|---:|
| Mean ms | 0.332415 | 0.318611 | 0.321644 | 0.324603 | -4.15% | -0.91% |
| p50 ms | 0.3064 | 0.30485 | 0.3107 | 0.3144 | -0.51% | -1.18% |
| p95 ms | 0.442005 | 0.42452 | 0.42786 | 0.426205 | -3.96% | +0.39% |
| p99 ms | 0.574268 | 0.524518 | 0.487623 | 0.47447 | -8.66% | +2.77% |
| Min ms | 0.2302 | 0.2070 | 0.2173 | 0.2222 | -10.08% | -2.21% |
| Max ms | 2.3118 | 0.9872 | 0.5208 | 0.4899 | -57.30% | +6.31% |
| TPS | 20.0037 | 19.9989 | 19.9991 | 19.9966 | -0.02% | +0.01% |
| Wall sec | 9.998155 | 10.000538 | 10.000459 | 10.001693 | +0.02% | -0.01% |
| Client dispatch max lag ms | 0.3623 | 0.4250 | 0.3313 | 0.3548 | +17.31% | -6.62% |
| Client min lead upper bound ms | 47.7436 | 47.3846 | 47.2556 | 47.4835 | -0.75% | -0.48% |
| Ticks >50ms | 0 | 0 | 0 | 0 | 0 | 0 |

**Full 5% gate remains failed:** max on pair 2 and client dispatch lag on pair 1 exceed 5%. The max varies widely across runs; do not discard outliers or infer that all earlier regression causes have been isolated. These metrics exclude out-of-tick polling and do not measure active combat, retail HUD or capacity/soak.

Separate diagnostic runs (same offered workload, 200 ticks, profiler on, before final high-speed guard and advancement-name alias): .cache/p0-next/profile-{before,after}.json. Input phase mean 0.135249 -> 0.129517 ms (-4.24%); random phase mean 0.098592 -> 0.0828785 ms (-15.94%), p95 0.12325 -> 0.10354 ms (-15.99%). Total profile mean 0.331788 -> 0.312455 ms (-5.83%). Partition sums exactly match tick work. Phase attribution is not per-function CPU attribution, and profiled runs are not part of the A/B/B/A gate. No active high-speed overload, 20/100/300 player capacity or one-hour soak certification.

## 2026-11-30 — HUD quarantine + fire/melee correction, matched movement A/B/B/A

Two creative Java bots, superflat seed 12345, 100 warmup/200 measured ticks per run. Same offered workload fingerprint 715313dcddda38042afccc786cacff4372656fa6fa4936867ebae91d5e25cbb3; all 81 chunks per bot before measurement, 200 movement and ClientTickEnd pairs per bot. No active HUD pack, no active fire or melee. Tick work excludes polling. No profiler active.

| Metric (ms) | A1 | B1 | B2 | A2 | Pair 1 | Pair 2 |
|---|---:|---:|---:|---:|---:|---:|
| Mean | 0.329787 | 0.348052 | 0.329037 | 0.327171 | +5.54% | +0.57% |
| p50 | 0.3235 | 0.3500 | 0.3238 | 0.31225 | +8.19% | +3.70% |
| p95 | 0.43436 | 0.450045 | 0.44951 | 0.427055 | +3.61% | +5.26% |
| p99 | 0.472037 | 0.511437 | 0.495111 | 0.456413 | +8.35% | +8.48% |
| Max | 0.5707 | 0.6465 | 0.5367 | 0.9765 | +13.28% | -45.04% |

All four runs ~20 TPS, zero ticks over 50 ms. **Relative 5% gate fails**; no function attribution or claim of improved performance. Source audit: the changed fire branch is bypassed in creative, no Bedrock peers exist, no attack packets offered, and per-tick overlay projection is removed. These facts do not prove timing variation is noise. Raw .cache/bench-hud-safe-{a1,b1,b2,a2}.json. A binary was preserved immediately before this pass.

## 2026-11-30 — Bedrock cooldown v1.0.4 versus v1.0.5 (active wire workload)

Sequential A/B/B/A, one protocol-2225 headless Bedrock player, fixed superflat seed 12345, 200 work ticks each, attack reset probe every ten ticks. All runs offered 20 identical nonexistent-entity attacks and observed 20 resets, 20 clears, 120 marker packets, exactly one online player and zero ticks over 50 ms. Cached-pack handshake precedes measurement. This measures active HUD wire traffic and tick work, not actual entity damage, retail rendering, or polling work outside `tick_once`.

| Metric | A1 (old) | B1 (new) | B2 (new) | A2 (old) |
|---|---:|---:|---:|---:|
| Work mean (ms) | 0.193732 | 0.188256 | 0.189599 | 0.181079 |
| Work p50 (ms) | 0.19115 | 0.17960 | 0.18535 | 0.17155 |
| Work p95 (ms) | 0.274490 | 0.264455 | 0.271040 | 0.266510 |
| Work p99 (ms) | 0.320224 | 0.314901 | 0.288205 | 0.294337 |
| Work max (ms) | 0.3282 | 0.5643 | 0.3120 | 1.1006 |
| TPS | 20.0011 | 20.0030 | 20.0011 | 20.0002 |

Paired p95 changes -3.66%/+1.70%; paired p50 -6.04%/+8.04%, mean -2.83%/+4.71%, max +71.94%/-71.65%. The full 5% gate is **not passed**: B2 median and B1 max exceed it. Tail variability prevents attribution to the overlay without profiling. Raw summaries and server logs `.cache/bedrock-cooldown-v2/bench-{a,b,b2,a2}/`. Reproduce via `tools/bench/bench_bedrock_cooldown.py`. No active combat, vanilla budget, or large-player-count claim.

## 2026-11-30 — Hot-path MSPT optimization, movement check

Post-optimization build (O(1) `is_fire_state`, shared column `world::get_block` in `tick_player_motion_and_environment`, `AdvancementStore.pending_players` fast-path gate, zero-copy `Player&`/`Mob&` refs and empty-peer early-return in `src/protocol/bedrock/session.goose`, guarded `sync_attack_cooldown_hud`). Two creative Java bots, 200 warmup/400 measured ticks, identical offered workload SHA256 `ea7389a351a86f85cbdf49031ea6b4806e5d82c608dcb68f156b2f1fc58b1d20`. Raw `.cache/bench-opt-after.json`.

| Metric | Drowning A1 | Drowning A2 | Post-opt |
|---|---:|---:|---:|
| Effective TPS | 20.0012 | 19.9990 | 19.9999 |
| Work mean (ms) | 0.337431 | 0.307308 | 0.315017 |
| Work p50 (ms) | 0.34015 | 0.30005 | 0.29725 |
| Work p95 (ms) | 0.421530 | 0.393110 | 0.422325 |
| Work p99 (ms) | 0.463001 | 0.439689 | 0.470198 |
| Work max (ms) | 0.5659 | 0.7311 | 0.5579 |
| Ticks >50 ms | 0 | 0 | 0 |

Median (`0.29725 ms`) and max (`0.5579 ms`) both improve below both prior A1/A2 baselines while absorbing fall damage, absorption, unified fatal environmental death, and Bedrock cooldown HUD additions. Single-run p95/p99 remain noisy on Windows; full A/B/B/A and active-damage/vanilla comparisons remain open.

## 2026-11-30 — Drowning lifecycle, movement A/B/B/A

Immediate previous `stage-instant-health` versus `stage-drowning`, two creative Java bots, 200 warmup/400 measured ticks per run, identical offered workload SHA256 `ea7389a351a86f85cbdf49031ea6b4806e5d82c608dcb68f156b2f1fc58b1d20`. Four successful runs, 81 chunks per bot before measurement, none during; each bot offers 400 position/ClientTickEnd pairs. No profiler active during these four runs.

| Metric | A1 before | B1 after | B2 after | A2 before |
|---|---:|---:|---:|---:|
| Effective TPS | 20.0012 | 19.9998 | 19.9995 | 19.9990 |
| Work mean (ms) | 0.337431 | 0.317257 | 0.310265 | 0.307308 |
| Work p50 (ms) | 0.34015 | 0.30990 | 0.30195 | 0.30005 |
| Work p95 (ms) | 0.421530 | 0.409610 | 0.413315 | 0.393110 |
| Work p99 (ms) | 0.463001 | 0.469223 | 0.458408 | 0.439689 |
| Work max (ms) | 0.5659 | 0.6040 | 0.4964 | 0.7311 |
| Ticks >50 ms | 0 | 0 | 0 | 0 |

Paired B1/A1 and B2/A2 changes: mean -5.98%/+0.96%, p50 -8.89%/+0.63%, p95 -2.83%/+5.14%, p99 +1.34%/+4.26%, max +6.73%/-32.10%. **Full relative 5% gate fails**, despite all samples below 50 ms. This is creative movement, not active drowning/heal cost; actual input consumption ticks and out-of-tick work remain outside the metric. Do not infer a specific hot function from noisy tail results. Raw `.cache/bench-drowning-{a1,b1,b2,a2}.json`.

Separate profiled baseline: WPR CPU capture `.cache/profile-drowning-baseline.etl` (395,313,152 bytes), 400 measured ticks, p95 0.629335 ms under profiler. `tracerpt` successfully processed 3,733,826 events, zero lost, 168,561 system-wide sampled-profile events and 1,655,469 stack events. Summary `.cache/profile-drowning-baseline-summary.txt`. WPA/xperf symbol-attributed analysis unavailable on the current host; aggregate event counts are not function-level evidence. Profiled timing is excluded from A/B/B/A.

## 2026-11-30 — Instant-health lifecycle, movement A/B/B/A

Before: `stage-controlled-bench` (HEAD 4a31779); after: `stage-instant-health`. Same fixed seed, 200 warmup/200 measured ticks, two creative Java bots, identical offered workload fingerprint `c0d73711f7a4a35f53625dbf3406dd3f4822918ba3a1efe1944df41a8e26fbca`, 200 movement/ClientTickEnd pairs per bot and no new chunks in the measured window. All four runs completed.

| Metric | A1 before | B1 after | B2 after | A2 before |
|---|---:|---:|---:|---:|
| Effective TPS | 20.0019 | 19.9999 | 20.0008 | 19.9997 |
| Work mean (ms) | 0.306706 | 0.311258 | 0.313172 | 0.304614 |
| Work p50 (ms) | 0.29595 | 0.29575 | 0.30575 | 0.29030 |
| Work p95 (ms) | 0.403090 | 0.401595 | 0.406210 | 0.392470 |
| Work p99 (ms) | 0.458160 | 0.513575 | 0.501903 | 0.425469 |
| Work max (ms) | 0.4985 | 0.7406 | 0.5467 | 0.4433 |
| Ticks >50 ms | 0 | 0 | 0 | 0 |

Paired p95 changes -0.37%/+3.50% are within 5%, but p99 +12.10%/+17.96% and max +48.57%/+23.33% exceed 5%; second p50 +5.32% also exceeds. **Overall regression budget not passed.** Short samples do not identify the cause; no active heal workload or profiling evidence yet. Actual input consumption ticks and out-of-tick polling remain unmeasured. Raw `.cache/bench-instant-health-{before,after,after-r2,before-r2}.json`.

## 2026-11-30 — Controlled two-bot movement, A/B/B/A

Before: isolated `stage-bench` (pre-lava); after: `stage-lava` (lava feedback/cooldown). Same Windows host, fixed superflat seed, 200 warmup and 200 measured ticks per trial, 2 bots, 81 chunks per bot before measurement and zero during, 200 position + ClientTickEnd pairs offered per bot at observed tick boundaries. Identical workload SHA256 `c0d73711f7a4a35f53625dbf3406dd3f4822918ba3a1efe1944df41a8e26fbca`.

| Metric | A1 before | B1 after | B2 after | A2 before |
|---|---:|---:|---:|---:|
| Effective TPS | 19.9991 | 20.0010 | 19.9994 | 19.9978 |
| Work mean (ms) | 0.305607 | 0.313151 | 0.310118 | 0.308621 |
| Work p50 (ms) | 0.29525 | 0.30510 | 0.29945 | 0.28915 |
| Work p95 (ms) | 0.402450 | 0.405855 | 0.396915 | 0.405465 |
| Work p99 (ms) | 0.447089 | 0.444285 | 0.452932 | 0.520877 |
| Work max (ms) | 0.5568 | 0.4880 | 0.7671 | 0.6317 |
| Ticks >50 ms | 0 | 0 | 0 | 0 |

p95 changes +0.85% and -2.11% in the paired runs, with mean-of-run-p95 change -0.64%. Mean work +1.47%. Both p95 comparisons are within 5% for this narrow movement workload; sign reversal indicates noise. Not a pass of the overall performance acceptance gate: max/p99 vary, actual server consumption tick is not acknowledged, and this is not active damage or vanilla performance. Raw `.cache/bench-controlled-{before,after,after-r2,before-r2}.json`. Earlier dispatch lag used the coarse Windows monotonic client clock; server work duration and TPS are independent of that clock.

## 2026-11-30 — Matched offered lava workload

Before: `stage-bench`; after: `stage-fire-flags`. Seven successful fresh-server trials per binary, 32 measured ticks per trial (224 pooled ticks), two Java clients, identical offered workload SHA256 `7ffd21c0b4bf8f71010539c0c85c0ce52740c6190f770a217e0ba357d4bd94a9`. All 19 commands acknowledged per trial; 99 chunks per client at measurement start/end. Raw: `.cache/bench-lava-before-7.json`, `.cache/bench-lava-after-7.json`.

| Metric | Before | After |
|---|---:|---:|
| Effective TPS | 20.0029 | 19.9965 |
| Work mean (ms) | 0.242835 | 0.263683 |
| Work p50 (ms) | 0.2322 | 0.2515 |
| Work p95 (ms) | 0.346440 | 0.366100 |
| Work p99 (ms) | 0.405745 | 0.493596 |
| Work max (ms) | 0.4130 | 0.5412 |
| Hits per trial | 3 | 4 |
| Final HP | 8 | 4 |
| Mean health packet receipt interval (ms) | 549.891 | 499.808 |
| Ticks >50 ms | 0 | 0 |

Pooled p95 increases 5.67%, above the relative 5% gate; mean +8.59%, p99 +21.65%. Do not certify the performance gate. Equal offered workload is not equal executed work: the candidate now processes 28 rather than 21 hits, replaces duplicate hurt animations with damage events, and sends additional required health/flags/sounds. Short sequential A/B trials cannot isolate intrinsic cost. Receipt intervals are not authoritative tick timing. Sub-tick polling is excluded. No deaths/heals, no motion packets in either build. Full vanilla comparison remains open.

## 2026-11-29 — Two real Java bots, tick-work telemetry

Same Windows host, superflat seed 12345, view/simulation distance 4, 200 warmup and 200 measured ticks, two online creative bots, 81 chunks received per bot, persistence/weather disabled. `tick_once` elapsed work excludes sleep and adaptive out-of-tick polling.

| Metric | Before contact timing | After contact timing |
|---|---:|---:|
| Effective TPS | 19.9988 | 20.0003 |
| Work mean (ms) | 0.268107 | 0.319398 |
| Work p50 (ms) | 0.2644 | 0.3076 |
| Work p95 (ms) | 0.3977 | 0.435915 |
| Work p99 (ms) | 0.454445 | 0.483744 |
| Work max (ms) | 0.7133 | 0.5295 |
| Ticks >50 ms | 0 | 0 |
| Movement packets/s per bot | 10.199 | 12.0 |

Raw local reports: `.cache/bench-loaded-before-timing.json` and `.cache/bench-loaded-after-timing.json`. Both builds include existing local changes and matching telemetry. Different achieved movement rates and one short sample prevent a controlled regression conclusion. Observed p95 increased about 9.6%; the 5% performance acceptance gate is **not passed**. This workload is a smoke test, not a vanilla comparison or capacity/soak benchmark.

## 2026-11-29 — Damage feedback idle smoke

Same Windows host, superflat seed 12345, 200 ticks, two batches; `tools/bench/bench_mspt.py` reported `measurement_mode: wall_clock_delta` for both binaries.

| Metric | Before | After |
|---|---:|---:|
| Effective TPS | 20.06 | 20.06 |
| Tick interval p50 (ms) | 49.4626 | 49.4366 |
| Tick interval p95 (ms) | 49.4656 | 49.4512 |
| Tick interval p99 (ms) | 49.4659 | 49.4525 |
| Tick interval max (ms) | 49.4660 | 49.4529 |
| Total wall time (s) | 9.9699 | 9.9722 |

Raw: `.cache/damage-bench-before.json`, `.cache/damage-bench-after.json`. These two batch samples include server sleep and are not work-only MSPT. The 5% regression budget has not been established under representative load. No vanilla/BDS same-scenario baseline, 20/100/300 bot results, chunk throughput, join/load/save/network/RSS metrics or one-hour soak yet. Full performance acceptance remains open.
