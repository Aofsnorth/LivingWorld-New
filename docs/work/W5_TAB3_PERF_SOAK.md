# Wave 5 Worker Tab #3 — Performance, BCE/Zero-Alloc & Soak Harness Report (`W5-PERF-01..05`)

- **Baseline**: `main @ 5cfecc3`
- **Exclusive Targets**: Java `26.3` (protocol `777`, data version `5023`, data pack `121.0`) & Bedrock `26.66` (`1.26.66`, protocol `2225`)
- **Measurement Policy**: All numbers below are **deterministic proxies** or **shared-load harness smoke runs** — none are claimed as exclusive-slot MSPT baselines. The Orchestrator runs the exclusive `bench_mspt.py` and 3600s `bench_soak.py` slot on `main` after merging these branches.

---

## 1. Branch & Gate Summary

| WP | Branch | Commit(s) | Ports | Owned Paths Modified | 5 Goose Gates | Harness / Difftest |
|---|---|---|---|---|---|---|
| **W5-PERF-01** | `wp/W5-PERF-01` | `7bab60f` | `23000–23099` | `src/world/{chunk,light/*,redstone/*}` (8 files) | **5/5 PASS** | `profile_bce.py` PASS, 0 regressions |
| **W5-PERF-02** | `wp/W5-PERF-02` | `7097439` | `23100–23199` | `src/protocol/{java,bedrock}/*` (7 files) | **5/5 PASS** | `bench_net_codec.py --run-goose` PASS, 0 regressions |
| **W5-PERF-03** | `wp/W5-PERF-03` | `8416a7e` | `23200–23299` | `src/entity/{mob,villager}/*` (8 files) | **5/5 PASS** | `bench_chunk_mem.py` audit + entity layout PASS |
| **W5-PERF-04** | `wp/W5-PERF-04` | `b7432c5`, `844f3da` | `23300–23399` | `tools/bench/bench_mspt.py` (1 file) | **5/5 PASS** | `--self-test` PASS + live `bots100` smoke PASS |
| **W5-PERF-05** | `wp/W5-PERF-05` | `050d460` | `23400–23499` | `tools/bench/bench_soak.py`, `docs/work/PERF-SOAK.md` | **5/5 PASS** | `--self-test` PASS + live 60s `--bots 4` smoke PASS |

*(Note: No file overlap across any of the 5 branches — zero merge conflicts expected among `W5-PERF-01..05`.)*

---

## 2. Detailed Per-WP Deterministic Proxies (Before vs. After)

### W5-PERF-01 — Hot-Kernel BCE Elimination (`wp/W5-PERF-01 @ 7bab60f`)
- **Changes**:
  - `src/world/chunk.goose`: hoisted section-pool `assert`s outside 4096-element loops, switched heightmap/biome indexing to linear math, added `checkfree fn` on hot accessors.
  - `src/world/light/{incremental,recompute_3x3}.goose`: bound immutable `chunk::Chunk[:]` slice `cs` and proved `center_idx`/`ni`/`nci < cs.len`.
  - `src/world/redstone/{types,propagate,pistons,components,devices}.goose`: merged `g_rs_flag_cache` + `g_rs_kind_cache` into single packed `u16[>..]` `g_rs_cache` (-184 kept checks, -1 global stack), proved `has_sub`/`find_wire_idx`/`str_has_suffix` as `checkfree fn`, added slice bounds proofs for piston push arrays and torch burnout buffers.
- **Deterministic BCE Proxy (`tools/bench/profile_bce.py --entry livingworld.goose`)**:
  - **Owned 12 files total**: `367 kept / 721 elided` → **`0 kept / 884 elided`** (**-367 kept, -100.0%**)
    - `redstone/types.goose`: `211 → 0`; `chunk.goose`: `69 → 0`; `redstone/pistons.goose`: `22 → 0`; `light/recompute_3x3.goose`: `22 → 0`; `redstone/propagate.goose`: `20 → 0`; `light/incremental.goose`: `19 → 0`; `redstone/components.goose`: `3 → 0`; `redstone/devices.goose`: `1 → 0`.
  - **`src/world` subsystem**: `513 → 146` kept (-367).
  - **Whole program (`livingworld.goose`)**: `4750 → 4383` kept (`4450 → 4093` index, `300 → 290` slice); global data stacks `147 → 146` (-1).

### W5-PERF-02 — Net Codec & Multi-Player TX Optimization (`wp/W5-PERF-02 @ 7097439`)
- **Changes**:
  - Eliminated all remaining local `u8[>..]` scratch allocations in `src/protocol/java/transport.goose` (`3 → 0`, reuse `0.7 → 1.0`), `src/protocol/java/poll.goose` (`5 → 0`, reuse `0.444 → 1.0`), and `src/protocol/bedrock/poll.goose` (`5 → 0`).
  - Replaced O(N) `pop()` loops (`shift_pop`) with `.resize(keep)` in `java/transport.goose` (`[49] → []`), `java/poll.goose` (`[161] → []`), and `java/chunks.goose` (`[194] → []`).
  - Optimized multi-player TX for `bots100`/`bots300`: added `broadcast_play_nearby` (pre-frame once + coalesce TX across all 10 nearby-sound loops), shared single `frame_compressed_into` pass in `send_observers_then_owner` and `broadcast_chunk_update` for `>= 2` recipients, and pre-framed periodic `KeepAlive` once into `g_ka_pkt`.
  - Added reusable 20 Hz movement scratch buffers in `java/play_world.goose` and `bedrock/play_movement.goose`, and elided 3 kept bounds checks in `bedrock/raknet.goose` (`19k → 16k`).
- **Deterministic Codec Proxy (`tools/bench/bench_net_codec.py --run-goose`)**:
  - `index_elided`: `6683/11133 → 6706/11157`; `main_data_stacks`: `79 → 79`; `main_global_stacks`: `147 → 153` (+6 reusable 20 Hz movement buffers).
  - Native `src/native/lw_net.c` deflate (out of scope): unchanged (`393,216 B`, `3 mallocs/call`).

### W5-PERF-03 — Chunk & Entity Memory Footprint (`wp/W5-PERF-03 @ 8416a7e`)
- **Changes**:
  - Pooled `MobEntity.path` (`Waypoint[..48]`, 577 B) into `mob::Store` (`paths: MobPath[>..]`, LIFO `path_free`, `path_slot: i32 = -1`) and narrowed 15 internal `i32` mob counters (`i8`/`u8`/`i16`).
  - Narrowed `Villager` `GossipEntry` counters from `i32 → u8` (vanilla range `0..200`).
- **Deterministic Memory Proxy (Goose packed structs & `tools/bench/bench_chunk_mem.py`)**:
  - `MobEntity`: **`941 B → 336 B`** (**-605 B / -64.3%, 2.80×**; +577 B pooled only while actively pathing).
  - `Villager`: **`818 B → 578 B`** (**-240 B / -29.3%, 1.42×**).
  - `bench_chunk_mem.py` (unedited `chunk.goose` owned by W5-PERF-01): Chunk header `2,767 B`, Overworld Typical `102.73 KiB` (`105,199 B`), projected RSS `16.0 / 106.3 / 1009.3 MiB` for `100 / 1k / 10k` chunks.

### W5-PERF-04 — `tools/bench/bench_mspt.py` Client Dispatch Hardening (`wp/W5-PERF-04`)
- **Root Cause of 41.7 ms `bots100` Lag**: Spawning 100–300 per-bot OS threads polling with `settimeout(0.01)` + O(N) `del rx_buf[:total_len]` per packet + 2 separate `sendall()` calls per bot caused severe CPython GIL contention during tick-boundary movement dispatch.
- **Changes**:
  - Added `BotSelectorPool` + `SelectorBotSlot`: bounded parallel login (`<= 16` workers), sharded non-blocking `selectors.DefaultSelector` RX threads (max 60 sockets/thread → 2 threads for `bots100`, 5 for `bots300`), O(1) cursor-based `drain_nonblocking` skipping unneeded broadcast packet copies, coalesced 29-byte `send_move_coalesced` (`MovePlayerPos` + `ClientTickEnd`), and a brief `_dispatching` GIL-yield guard during tick-boundary TX dispatch.
- **Verification**:
  - `--self-test`: **PASS** — deterministic `selector_dispatch_self_test`: `bots100: 0.961 ms` (2 selector threads), `bots300: 1.806 ms` (5 selector threads).
  - **Live `bots100` shared-load smoke** (ports `23300/23301`, 200 measured ticks + 150 warmup): **`ok: true`**, `240/240` scheduled dispatches validated, **`movement_dispatch_max_lag_ms: 10.918 ms`** (down from **`41.7 ms`** — **3.82× reduction**), `2,249,598` RX packets drained cleanly, `0` late dispatches.

### W5-PERF-05 — `tools/bench/bench_soak.py` Multi-Bot Soak & `docs/work/PERF-SOAK.md` (`wp/W5-PERF-05 @ 050d460`)
- **Changes**:
  - Added `--bots N` and `--move-interval-sec` (`SoakBotPool` + `SoakJavaBot` using sharded `DefaultSelector` + coalesced movement TX, protocol `777`), `bots` report section, and fixed `config.yml` generation to use LivingWorld's actual `java.port`/`bedrock.port`/`world.type` keys.
  - Extended `--self-test` to validate `LW_BENCH work_ns` regex parsing and `--bots` schema.
  - Documented exact exclusive 3600s multi-bot soak command in `docs/work/PERF-SOAK.md`.
- **Verification**:
  - `--self-test`: **PASS** (`self_rss_mib: 24.11`, `flat_slope_kib_per_min: 0.176`, `leak_slope_kib_per_min: 2048.0`, `work_ns_parsed_count: 5`, `bots_flag_supported: true`).
  - **Live 60s `--bots 4` shared-load smoke** (port `23400`, `warmup=10s`, `interval=2s`): **`ok: true`**, `crashed: false`, `4/4` bots ready, `0` disconnected, `472` moves sent, `1201` `LW_BENCH work_ns` ticks (`ticks_over_50ms: 0`), `rss_drift_mib: +0.012 MiB` (`rss_slope: -37.116 KiB/min`), `private_drift_mib: -0.051 MiB` (`private_slope: -87.970 KiB/min`).

---

## 3. Open Interface Change Requests (ICRs)

1. **ICR-01 (`src/world/chunk.goose` + `src/world/light/*`, from W5-PERF-03)**: Replace direct `BlockSection` (8,192 B), combined `LightSection` (4,096 B), and inline `biomes: u8[1536]` with paletted block sections (4/8/16-bit), split 4-bit `LightNibble` pools, and pooled `BiomeSec` (`u8[64]`). Projected savings: **-1,192 B/chunk header** and **-65,310 B/chunk** on Overworld Typical (`105,199 B → 39,889 B`, **2.64×**; **-622.9 MiB** at 10k chunks).
2. **ICR-02 (`src/entity/player/types.goose` + `src/protocol/{java,bedrock}/*`, from W5-PERF-03)**: Pool `Player` skin/cape buffers (`skin_rgba`, `cape_rgba`, `skin_tex_val`, `skin_tex_sig`, 26,632 B total) into `player::Manager` indexed by `skin_slot: i32 = -1`. Projected savings: **-26,628 B per `Player`** (`28,021 B → 1,393 B`, **20.1×**; **-7.99 MiB** at 300 bots).
3. **Optional Native Note (`src/native/lw_net.c`, from W5-PERF-02)**: `lw_deflate_raw_buf` allocates `393,216 B` across 3 `malloc` calls per invocation; reusable thread-local deflate state would eliminate per-call native heap churn.
