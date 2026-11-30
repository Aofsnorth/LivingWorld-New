# PERF-CHUNK: Chunk Memory Layout, Async LWR2 IO & Chunkgen Worker Pool Audit

- **Work Package**: `PERF-CHUNK` (Squad 10 — Subagent #6)
- **Branch / Worktree**: `wp/s10-perf-chunk` (`.cache/worktrees/s10_perf_chunk`)
- **Audit Scope**: `src/world/chunk.goose`, `src/world/persistence/*`, `src/world/terrain/*`, `src/world/world/chunks.goose`, `src/world/world/types.goose`, `src/world/randomticks/tick.goose`, `src/world/light/recompute_3x3.goose`, `src/native/lw_steel_bridge.c`, `src/protocol/{java,bedrock}_packets/chunks.goose`, `src/server/server_loop.goose`
- **Ownership Notice**: `src/world/**` is owned by Squad 2/3/7 and was **not** modified. All code changes are specified as concrete Interface Change Requests (ICRs) in Section 7.
- **Calculator Tool**: `tools/bench/bench_chunk_mem.py` (reproduces all byte-size and RSS tables below).

---

## 1. Executive Summary

LivingWorld-New's sparse uniform-section pooling in `src/world/chunk.goose` already avoids allocating empty sky sections (~2.8x smaller than dense flat `u16[98304]` arrays), but **non-uniform sections remain unpaletted `u16[4096]` (8,192 B) and interleaved `u8[4096]` light (4,096 B)** with inline `u8[1536]` biomes and zero per-section block counters. At 10,000 loaded Overworld chunks, current steady-state RSS reaches **1,009.3 MiB** (~102.73 KiB/chunk) — **28.6% worse than Bedrock Dedicated Server (BDS 1.26.66, ~784.8 MiB)**.

Implementing **3-tier paletted block sections (4-bit / 8-bit / 16-bit)**, **split 2,048 B sky/block light nibble pools**, **pooled 64 B biome sections**, and **per-section `non_air_cnt` / `fluid_cnt` / `tickable_cnt` counters** cuts typical Overworld chunk memory from **102.73 KiB → 38.95 KiB (2.64× reduction)** and 10,000-chunk RSS from **1,009.3 MiB → 386.4 MiB** (**2.03× smaller than BDS**, **5.89× smaller than Vanilla Java 26.3**).

On the IO and generation paths, we identified three critical bottlenecks:
1. **O(N²) synchronous LWR2 region write amplification** in `persistence/chunks.goose:save_region_chunk` (reads, rebuilds, fsyncs, and atomically renames the entire 32×32 region file for *every single dirty chunk* on the 20 Hz tick thread).
2. **Synchronous full-region re-reads** per loaded chunk in `load_region_chunk_checked` and synchronous chunkgen capped at `MAX_NEW_CHUNKS_PER_TICK = 1` (`src/protocol/java/chunks.goose:12`).
3. **C FFI thread-safety blocker** in `src/native/lw_steel_bridge.c` (`static SteelContext *g_steel_ctx` is process-global; Goose's shared-nothing isolation does not protect C `static` globals) and **TinyCC TLS limitation** (`goose run` cannot execute `thread_fn`; worker pools must be isolated from `tests/run_tests.goose` so the 5-command pre-commit gate remains green).

---

## 2. Exact Struct Byte-Size Audit (Goose Packed Layout)

Per `C:\Dev\Goose\docs\reference.md` §8, Goose ordinary structs are **strictly packed with zero padding** unless explicit `pad` is declared. Fixed arrays `T[k]` store zero metadata (`k * sizeof(T)` bytes).

### 2.1 Current Layout (`src/world/chunk.goose`)

| Struct / Field | Type | Exact Size (B) | Notes |
|---|---|---:|---|
| `Chunk.dim, cx, cz` | `3 × i32` | 12 | Coordinates |
| `Chunk.dirty, generated, light_dirty` | `3 × bool` | 3 | State flags |
| `Chunk.block_secs` | `i32[24]` | 96 | `<0` uniform tag, `>=0` slot in `g_block_secs` |
| `Chunk.light_secs` | `i32[24]` | 96 | `<0` uniform tag, `>=0` slot in `g_light_secs` |
| `Chunk.heightmap` | `i16[256]` | 512 | `WORLD_SURFACE` |
| `Chunk.motion_blocking` | `i16[256]` | 512 | `MOTION_BLOCKING` |
| `Chunk.biomes` | `u8[1536]` | 1,536 | Uncompressed 24×4×4×4 inline even when uniform |
| **`sizeof(Chunk)` (Current)** | | **2,767** | Inline header per loaded chunk |
| `BlockSection` (`g_block_secs`) | `u16[4096]` | **8,192** | Unpaletted flat array for every non-uniform section |
| `LightSection` (`g_light_secs`) | `u8[4096]` | **4,096** | Interleaved sky+block nibbles; allocates 4 KiB even if block light is all-zero |
| `World.chunk_index` entry | `dictionary<i64,i64>` | ~32 | ~17 B slot @ ~55% load factor |

### 2.2 Target Layout (Paletted + Split-Light + Pooled-Biome + Counters)

| Struct / Field | Type | Exact Size (B) | Notes |
|---|---|---:|---|
| `Chunk.dim, cx, cz` | `3 × i32` | 12 | Coordinates |
| `Chunk.flags` (`dirty`, `generated`, `light_dirty`) | `3 × bool` | 3 | State flags |
| `Chunk.block_secs` | `i32[24]` | 96 | `<0` uniform; `>=0` bits `[30:29]` tier (`0`=4b, `1`=8b, `2`=16b), `[28:0]` pool slot |
| `Chunk.sky_secs` | `i32[24]` | 96 | `<0` uniform nibble `0..15`, `>=0` slot in `g_sky_secs` |
| `Chunk.blk_secs` | `i32[24]` | 96 | `<0` uniform nibble `0..15`, `>=0` slot in `g_blk_secs` |
| `Chunk.biome_secs` | `i32[24]` | 96 | `<0` uniform biome `(-tag-1)`, `>=0` slot in `g_biome_secs` |
| `Chunk.non_air_cnt` | `u16[24]` | 48 | O(1) non-air count per section (Java packet + empty skip) |
| `Chunk.fluid_cnt` | `u16[24]` | 48 | O(1) fluid count per section (Java 26.3 Protocol 777 header) |
| `Chunk.tickable_cnt` | `u16[24]` | 48 | O(1) random-tickable count (vanilla `tickingBlockCount`) |
| `Chunk.non_empty_mask, tickable_mask` | `2 × u32` | 8 | 24-bit section skip bitmasks |
| `Chunk.heightmap, motion_blocking` | `2 × i16[256]` | 1,024 | Unchanged |
| **`sizeof(Chunk)` (Target)** | | **1,575** | **43.1% smaller header** despite adding all 3 counter arrays |
| `BlockSec4` (`g_block_sec4`: ≤16 states) | `u8 + u16[16] + u64[256]` | **2,081** | **3.94× smaller** than 8,192 B (covers ~80–85% of Overworld sections) |
| `BlockSec8` (`g_block_sec8`: 17..256 states) | `u8 + u16[256] + u8[4096]` | **4,609** | **1.78× smaller** than 8,192 B (surface, villages, player builds) |
| `BlockSec16` (`g_block_sec16`: >256 states) | `u16[4096]` | **8,192** | Direct fallback (<0.1% of sections) |
| `LightNibbleSec` (`g_sky_secs`, `g_blk_secs`) | `u8[2048]` | **2,048** | **2.00× smaller**; block light stays 0 B in sunlit/dark sections |
| `BiomeSec` (`g_biome_secs`) | `u8[64]` | **64** | Allocated only for mixed-biome border sections (~2/chunk) |

---

## 3. Per-Chunk Footprint & RSS Projections (100 / 1,000 / 10,000 Chunks)

### 3.1 Exact Bytes per Loaded Chunk by World Profile

| World Profile | Non-Uniform Block Secs (4b/8b/16b) | Light Secs (Cur → Sky+Blk) | Current Bytes (KiB) | Target Bytes (KiB) | Savings |
|---|---|---|---:|---:|---:|
| Superflat (Classic) | 1 (1 / 0 / 0) | 2 → 1 + 0 | 19,183 B (18.73 KiB) | 5,736 B (5.60 KiB) | **3.34×** |
| Overworld Ocean | 9 (8 / 1 / 0) | 4 → 4 + 0 | 92,911 B (90.73 KiB) | 31,120 B (30.39 KiB) | **2.99×** |
| **Overworld Typical (Plains/Forest)** | **10 (8 / 2 / 0)** | **5 → 5 + 1** | **105,199 B (102.73 KiB)** | **39,889 B (38.95 KiB)** | **2.64×** |
| Overworld Dense (Mountain/Caves) | 12 (8 / 4 / 0) | 8 → 7 + 3 | 133,871 B (130.73 KiB) | 57,427 B (56.08 KiB) | **2.33×** |
| Nether (Y=0..127) | 8 (6 / 2 / 0) | 4 → 0 + 4 | 84,719 B (82.73 KiB) | 31,631 B (30.89 KiB) | **2.68×** |
| End Main Island | 5 (5 / 0 / 0) | 1 → 0 + 1 | 47,855 B (46.73 KiB) | 14,060 B (13.73 KiB) | **3.40×** |
| Worst-Case Full (24/24 direct) | 24 (0 / 0 / 24) | 24 → 24 + 24 | 297,711 B (290.73 KiB) | 298,055 B (291.07 KiB) | 1.00× |

### 3.2 Projected Process RSS (MiB) vs Vanilla Java 26.3 & BDS 1.26.66

Reference baselines for Overworld Typical chunks:
- **LivingWorld-New Idle Base**: `6.0 MiB` (`src/server/server.goose:118`); `+80 MiB` transient while SteelMC Rust halo cache is warm (released 3 s after idle via `terrain::release_steel_if_idle`).
- **BDS 1.26.66 (C++ native)**: ~`150 MiB` base + `~65 KiB/chunk` (paletted `u32` bit-packed SubChunks + nibble brightness).
- **Vanilla Java 26.3 (JVM + G1GC)**: ~`420 MiB` base + `~190 KiB/chunk` (`LevelChunk` + 24 `LevelChunkSection` + `PalettedContainer`/`BitStorage` + `DataLayer` + object headers & GC headroom).

| Loaded Chunks | LW-New Current (Idle Steel) | LW-New Current (Active Steel) | **LW-New Target (Idle Steel)** | BDS 1.26.66 (Ref) | Vanilla Java 26.3 (Ref) |
|---:|---:|---:|---:|---:|---:|
| **100** | 16.0 MiB | 96.0 MiB | **9.8 MiB** | 156.3 MiB | 438.6 MiB |
| **1,000** | 106.3 MiB | 186.3 MiB | **44.0 MiB** | 213.5 MiB | 605.5 MiB |
| **10,000** | **1,009.3 MiB** | 1,089.3 MiB | **386.4 MiB** | 784.8 MiB | 2,275.5 MiB |

> **Key Finding**: Current LivingWorld-New beats BDS at 100 and 1,000 chunks solely due to its tiny 6 MiB base, but **loses to BDS above ~5,000 chunks** because its per-chunk cost (102.73 KiB) is 1.58× higher than BDS (65 KiB). Target paletted storage (38.95 KiB/chunk) beats BDS at **all** chunk counts and stays under **400 MiB at 10,000 loaded chunks**.

---

## 4. Section Storage, Palette Density & Counter Audit

1. **Missing Non-Air / Fluid / Tickable Counters**:
   - `chunk::non_air_count()` (`src/world/chunk.goose:567`) currently scans up to `24 × 4,096 = 98,304` blocks on demand.
   - `java_packets::encode_chunk_data_with_light` (`src/protocol/java_packets/chunks.goose:113-220`) performs **three full 4,096-block passes** per non-uniform section: Pass 1 counts `non_air`, `fluid_cnt`, and block entities; Pass 2 linearly searches a growing `palette: i32[>..]` (O(4096 × P)); Pass 3 linearly searches `palette` again to bit-pack! With in-memory `BlockSec4`/`BlockSec8` + `non_air_cnt`/`fluid_cnt`, Passes 1–3 collapse into a **single direct palette remap + copy** (for `BlockSec4`, the 4-bit `u64[256]` words match Java's 4-bit `PalettedContainer` bit-for-bit after endian swap!).
   - `randomticks::tick_world_near_players_collect_drops` (`src/world/randomticks/tick.goose:336-355`) only skips uniform-air sections; it still executes 3 RNG draws + `get_block` calls per tick on underground stone/deepslate/ore sections (sections 0..7) that contain **zero** random-tickable blocks. Maintaining `tickable_cnt[24]` + `tickable_mask` (matching vanilla `LevelChunkSection.tickingBlockCount`) skips ~70–80% of section random-tick work in O(1) with **zero behavioral diff** (vanilla skips sections where `tickingBlockCount == 0` before drawing RNG).
   - `java_packets/chunks.goose:351-368` scans all 4,096 blocks of all 24 sections to compute `blk_mask` (`has_bl`) because sky and block light share `LightSection`. Splitting `sky_secs` and `blk_secs` makes `has_bl` an **O(1) tag check** (`c.blk_secs[s] >= 0 || decode_uniform_nibble(c.blk_secs[s]) > 0`).
2. **High-Water Pool Growth Without Trim**:
   - `g_block_secs` and `g_light_secs` are append-only `T[>..]` pools with LIFO freelists (`g_block_free`, `g_light_free`). When `evict_far_chunks` unloads hundreds of chunks, slots return to freelists but backing pages stay resident.
   - Adding `os::trim_memory()` (`C:\Dev\Goose\docs\stdlib.md` §os) after idle pool compaction or when `active == 0` releases physical pages back to the OS.
3. **Global Pool Coupling Blocks Worker Construction**:
   - Because `Chunk.block_secs` holds indices into global `g_block_secs`, a worker thread cannot directly populate a `Chunk` and send it to `main` (globals are thread-local copies in Goose `thread_fn`). Passing a **flat LWR2 v6 uncompressed byte buffer** (`u8[]`) across the queue cleanly decouples workers from main's section pools.

---

## 5. Async LWR2 v6 Disk IO Audit (`src/world/persistence/chunks.goose`)

### 5.1 Current Bottlenecks
1. **Main-Thread Blocking**: Both `load_chunk_file` (inside `ensure_chunk_dim`) and `save_chunk_file` (inside `save_dirty_chunks` and `evict_far_chunks`) execute synchronously on the 20 Hz simulation tick thread.
2. **O(N²) Region Write Amplification (`save_region_chunk`, lines 517–592)**:
   - Every single dirty chunk triggers: `read_file` (entire 3–8 MiB `.lwr` region) → `parse_lwr2_index` → `zlib_compress` → full region copy into `out: u8[>..]` → `write_file_atomic` (temp write + `fsync` + `rename` with Windows AV retry up to 1 s).
   - Saving 50 dirty chunks in one region performs **50 full region reads, 50 full region writes (~250 MiB), and 50 atomic fsync/renames** sequentially on the tick thread.
3. **O(N) Full-Region Re-Reads on Load (`load_region_chunk_checked`, lines 594–619)**:
   - Loading 100 chunks from one region reads the entire 3–8 MiB `.lwr` file 100 times from disk.
4. **Slow v6 Decode Path (`decode_chunk_v6_checked`, lines 295–335)**:
   - Calls `chunk::set_block_idx` 4,096 times per section (branching on uniform tag + pool lookup per block) and then scans all 24 sections again in `compact_block_sections`. With paletted sections, a v6 paletted section (`pal_len <= 16` or `<= 256`) can be copied **directly** into `BlockSec4` or `BlockSec8` without per-block hashing or `set_block_idx`.

### 5.2 Target Async IO Architecture (Goose `thread_fn` + Typed Queues)
- Spawn **1 dedicated IO worker** (`thread_fn io_worker()`) owning:
  - A bounded **4-region LRU raw/index cache** (~16–32 MiB cap) so burst loads from the same `r.<rx>.<rz>.lwr` hit RAM instead of re-reading disk 100×.
  - A **per-region dirty write buffer** that coalesces incoming `DiskSaveReq` items by `(dim_dir, rx, rz)` and flushes each dirty region with **one** `save_region_batch` atomic write per flush window (every 2 s or on shutdown barrier `DiskFlushReq`), cutting write amplification by **10–50×**.
  - All `net::zlib_compress` and `net::zlib_decompress` work executes on the IO worker, removing zlib CPU cost from the 20 Hz tick thread.
- Main thread never blocks on disk: `ensure_chunk_dim` transitions to a 2-phase async state machine (`Loading` → `Generating` → `Loaded`) while synchronous `ensure_chunk_dim` remains available for tests and immediate server startup.

---

## 6. Chunkgen Worker Pool Architecture (Goose Shared-Nothing Threads)

### 6.1 Verified Goose Concurrency Constraints (`reference.md` §22, `tutorial.md` §18)
1. **Shared-nothing `thread_fn`**: Each worker has isolated data stacks and its own copy of globals. Communication is strictly via typed queues (`qput`, `qget`, `qpoll`, `qlimit`) carrying **flat** values (no references or slices at any depth; variable-size `u8[]` payloads are allowed and copied contiguously).
2. **TinyCC Build-Mode Constraint**: `reference.md` §22 explicitly mandates: *"Programs with threads need a real C compiler (`goose build`), since the in-process TinyCC backend cannot place thread-local storage."*
   - **Actionable Rule**: `tests/run_tests.goose` runs under `goose run` (TinyCC) in the mandatory 5-command pre-commit gate. Therefore, `thread_fn` / `thread_spawn` MUST live in `src/server/async_workers.goose` (imported only by `livingworld.goose` / AOT `goose build`), while `src/world/` exposes pure flat-payload functions (`terrain::generate_to_v6`, `persistence::decode_v6_into_chunk`, `persistence::encode_v6_snapshot`) tested synchronously by `tests/run_tests.goose`.
3. **CRITICAL FFI Thread-Safety Bug in `src/native/lw_steel_bridge.c`**:
   - `lw_steel_bridge.c:60-71` stores `static SteelContext *g_steel_ctx` and unprotected `static bool g_steel_probed` as process-global C statics. Calling `steel_generate_chunk` from multiple Goose `thread_fn` workers simultaneously will race on `g_steel_ctx` and `LoadLibraryA`.
   - **Fix**: Either (a) expose handle-based C FFI (`lw_steel_ctx_create(...) -> u64`, `lw_steel_generate_chunk_ctx(u64, ...)`, `lw_steel_ctx_destroy(u64)`) with `InitOnceExecuteOnce`/`pthread_once` for DLL loading, OR (b) dedicate **1 SteelMC worker** (configured with `workers = min(4, hardware_threads() / 2)` inside Rust Rayon) + **N-1 pure-Goose workers** for Nether, End, Superflat, and fallback Overworld. Option (b) avoids multiplying SteelMC's 60–120 MiB Rust halo cache across N workers while still fully unblocking the 20 Hz tick thread!

### 6.2 Flat Queue Message Types & Memory Bounds (`qlimit`)

| Queue Message Type | Fields (Goose Packed) | Typical Size | `qlimit<T>` | Max Queue RAM |
|---|---|---:|---:|---:|
| `ChunkGenReq` | `dim: i32, cx: i32, cz: i32, seed: i64, is_superflat: bool, req_id: u64` | 29 B | 256 | 7.4 KiB |
| `ChunkGenResult` | `dim: i32, cx: i32, cz: i32, req_id: u64, ok: bool, v6_payload: u8[]` | ~38 KiB | 64 | ~2.4 MiB |
| `DiskLoadReq` | `dim: i32, cx: i32, cz: i32, req_id: u64, dim_dir: u8[..128]` | 149 B | 256 | 38.1 KiB |
| `DiskLoadResult` | `dim: i32, cx: i32, cz: i32, req_id: u64, found: bool, v6_payload: u8[]` | ~38 KiB | 64 | ~2.4 MiB |
| `DiskSaveReq` | `dim: i32, cx: i32, cz: i32, flush_barrier: bool, dim_dir: u8[..128], v6_payload: u8[]` | ~38 KiB | 128 | ~4.9 MiB |
| **Total Bounded Queue RAM** | | | | **~9.8 MiB max** |

### 6.3 Determinism & Difftest 0-Diff Invariant
- Workers run only pure, side-effect-free terrain generation (`terrain::generate_*` → flat LWR2 v6 payload) and disk IO/zlib.
- The main 20 Hz tick thread drains `qpoll<DiskLoadResult>()` and `qpoll<ChunkGenResult>()` at a fixed tick phase (budgeted to ≤4 ms/tick), installs chunks into `World.chunks` in deterministic `req_id` order, runs `relight_chunk_3x3` and `schedule_initial_chunk_springs` on the main thread, and never alters authoritative tick ordering.

---

## 7. Concrete Interface Change Requests (ICRs)

### ICR-1 (Squad 2 — `src/world/chunk.goose`): 3-Tier Paletted Sections, Split Light, Pooled Biomes & Section Counters
- **Replace** `BlockSection { u16[4096] }` with tiered pools `g_block_sec4` (`BlockSec4`, 2,081 B), `g_block_sec8` (`BlockSec8`, 4,609 B), and `g_block_sec16` (`BlockSec16`, 8,192 B), encoding tier in bits `[30:29]` of `Chunk.block_secs[s]` (`< 0` remains uniform). Auto-promote 4→8→16 on palette overflow in `set_block_idx`; demote on `compact_block_sections`.
- **Split** `LightSection { u8[4096] }` into `g_sky_secs` and `g_blk_secs` (`LightNibbleSec { data: u8[2048] }`), adding `Chunk.sky_secs: i32[24]` and `Chunk.blk_secs: i32[24]`.
- **Pool** `Chunk.biomes: u8[1536]` into `Chunk.biome_secs: i32[24]` + `g_biome_secs` (`BiomeSec { data: u8[64] }`).
- **Add** `non_air_cnt: u16[24]`, `fluid_cnt: u16[24]`, `tickable_cnt: u16[24]`, `non_empty_mask: u32`, `tickable_mask: u32` to `Chunk`, maintained incrementally in `try_set_block_idx` and bulk-initialized in `load_from_flat_blocks` / `decode_chunk_v6`.
- **Expose** O(1) read-only accessors for protocol & persistence: `section_non_air(c, s) -> u16`, `section_fluid_count(c, s) -> u16`, `section_tickable_count(c, s) -> u16`, `section_has_block_light(c, s) -> bool`, `section_palette_view(c, s)` so `java_packets/chunks.goose` and `persistence/chunks.goose` skip re-hashing and triple-scanning.

### ICR-2 (Squad 2 — `src/native/lw_steel_bridge.c` & `src/world/terrain/overworld.goose`): Thread-Safe SteelMC Handle API
- Guard `lw_steel_ensure_loaded()` with `InitOnceExecuteOnce` (Windows) / `pthread_once` (POSIX).
- Add handle-based FFI (`lw_steel_ctx_create`, `lw_steel_generate_chunk_ctx`, `lw_steel_ctx_destroy`) so a dedicated Goose `thread_fn` chunkgen worker owns its `SteelContext` cleanly without racing on static globals.
- Expose `terrain::generate_to_v6(dim, seed, is_superflat, cx, cz, out_v6: u8[>..]&) -> bool` for worker-thread generation into a flat v6 buffer (no access to main's `g_block_secs`).

### ICR-3 (Squad 7 — `src/world/persistence/chunks.goose` & `src/world/world/chunks.goose`): Batched Region IO & Async Hooks
- Add `persistence::save_region_batch(dim_dir, rx, rz, items: const RegionChunkBlob[:]) -> bool` that reads `r.<rx>.<rz>.lwr` **once**, merges all dirty chunks for that region in sorted `li` order, and calls `write_file_atomic` **once**.
- Add `persistence::load_region_cached(...)` using a worker-local 4-region LRU index/blob cache.
- Update `decode_chunk_v6_checked` to populate `BlockSec4`/`BlockSec8` directly from the v6 palette without per-block `set_block_idx` + `compact_block_sections`.
- Add `world::request_chunk_async` / `world::install_chunk_v6` / `world::snapshot_dirty_chunks_v6` hooks for the server's `thread_fn` workers while keeping synchronous `ensure_chunk_dim` intact for `tests/run_tests.goose` (TinyCC compatibility).
- Update `randomticks/tick.goose` to skip sections where `(c.tickable_mask & (1 << sec)) == 0`.
- Call `os::trim_memory()` in `server_loop.goose` after bulk chunk eviction when active pool utilization drops below 25% of high-water mark.

---

## 8. Verification & Reproducibility

Run the exact byte-size and RSS audit tool anytime:
```bash
python tools/bench/bench_chunk_mem.py
python tools/bench/bench_chunk_mem.py --json
```
