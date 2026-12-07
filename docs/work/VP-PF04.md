# VP-PF04: Chunkgen Throughput, Caching & SteelMC C/FFI Bridge Overhead Audit

- **Work Package**: `VP-PF04` (Agent `PF04`)
- **Status**: `audited` (read-only audit; no source files modified; no build/run invoked)
- **Scope Audited**:
  - `src/native/lw_steel_bridge.c` (1,405 lines)
  - `src/world/worldgen/*.goose` (14 files, 4,172 lines)
  - Cross-referenced callers & lookup helpers: `src/native/data/lw_block_table_26_3.c`, `src/world/terrain/overworld.goose`, `src/world/terrain/async_gen.goose`

---

## 1. Verified Strengths

- **Zero-heap-allocation SWG1 decoder (`src/native/lw_steel_bridge.c:840-952`)**: Uses fixed stack palettes (`bpal[4096]`, `biome_pal[64]`, lines `862-863`), strict bounds checks (`LW_STEEL_MAX_SWG1_BYTES`, `LW_STEEL_MAX_SECTIONS`), and fast single-entry palette fills (`888-897`, `926-927`).
- **Thread-affinity & bounded timeout isolation (`lw_steel_bridge.c:150-393, 450-583`)**: Dedicated 8 MiB-stack worker threads (`LW_STEEL_WORKER_STACK_BYTES`) satisfy Rust/Rayon stack depth and thread-affinity, backed by a 3-failure / 30 s circuit breaker (`416-430`).
- **Zero-allocation fixed arenas in Goose worldgen**: `DensityGraph` (`density.goose:65-70`), `PerlinNoise` (`noise.goose:39-41`), and `SplineArena` (`spline.goose:27-30`) use inline bounded arrays with no dynamic heap allocations; `features.goose:73-111` caches log state IDs once (`g_feat_logs_init`).
- **O(log N) canonical state & biome lookups (`lw_block_table_26_3.c:36319-36344, 36846-36859`)**: FNV-1a 64-bit hash binary search over 35,723 states and sorted binary search over 67 biomes (no linear table scans).

---

## 2. SteelMC C/FFI Bridge Findings (`src/native/lw_steel_bridge.c`)

1. **Global Spinlock Held Across Full Sync FFI Generation & Decode (`lw_steel_bridge.c:135-141, 964-1001`)** — *Critical*
   - On Windows (`_WIN32`), `lw_steel_lock` (`135-141`), `lw_w_lock` (`236-241`), and `lw_a_lock` (`1115-1120`) are `InterlockedCompareExchange` busy-wait spinlocks (`Sleep(0)`).
   - `lw_steel_generate_chunk` (`964-1001`) holds `lw_steel_lock()` for the **entire** `lw_steel_dispatch_timed(LW_STEEL_OP_GEN, ...)` wait (up to 30 s) plus `lw_steel_decode_swg1` and `g_fn_buf_free`. Any concurrent caller to `lw_steel_async_submit`, `lw_steel_async_poll`, `lw_steel_ctx_generate_chunk`, or `lw_steel_available` burns CPU spinning on `g_steel_spin`.
   - `lw_steel_ctx_generate_chunk` (`1025-1029, 1056-1058`) also acquires `lw_steel_lock()` twice per chunk just to read function pointers/circuit state and reset `g_steel_fail_streak`, serializing multi-worker contexts unnecessarily.

2. **SWG1 Decoding Executes on the 20 Hz Tick Thread Instead of the Async Worker (`lw_steel_bridge.c:1180-1220, 1334-1371`; `async_gen.goose:408-455`)** — *High*
   - `lw_steel_async_worker_main` enqueues raw `SteelBuffer` payloads into `g_a_done` (`1213`) without decoding. `lw_steel_async_poll` (`1355`) then runs `lw_steel_decode_swg1` synchronously on the caller (tick) thread.
   - Additionally, `async_gen_step_nonblocking` (`async_gen.goose:412-422`) zero-initializes a **193.5 KiB** stack buffer (`tmp_blocks[98304]` + `tmp_biomes[1536]`) on **every tick** where `q.inflight.len > 0` *before* calling `steel_async_poll`—even when `steel_async_poll` immediately returns `0` (nothing ready).
   - After decode, both `overworld.goose:458-461` and `async_gen.goose:439-443` perform redundant full-chunk passes: `steel_validate_decoded_chunk` (`overworld.goose:151-177`, 98,304 block + 1,536 biome scan even though C resolvers already emit valid IDs), `load_from_flat_blocks`, `load_from_flat_biomes`, and `recompute_heightmap`.

3. **Zero Cross-Chunk Palette Resolution Cache in SWG1 Decoder (`lw_steel_bridge.c:870-883, 912-921`; `lw_block_table_26_3.c:36468-36496, 36846-36859`)** — *High*
   - Every section of every chunk re-resolves every palette string (`minecraft:stone`, `minecraft:deepslate`, `minecraft:water[level=0]`, etc.) via `lw_block_resolve_swg1_state` (prefix scan + block-name binary search + FNV-1a + 35,723-entry hash binary search) and `lw_biome_id_by_name_raw` (96-byte normalization + binary search calling `strlen` per probe).
   - A small fixed-size open-addressed FNV-1a cache (e.g., 512–1,024 entries, zero heap allocation) in `lw_steel_bridge.c` would eliminate >95% of repeated string resolutions per chunk.

4. **Async Worker Concurrency, Cache Clamping & Context Recycling Overhead (`lw_steel_bridge.c:709-717, 1074-1075, 1143-1156`; `overworld.goose:30, 220-231, 470-476`)** — *Medium*
   - **Single async thread + 1 Rayon worker**: `lw_steel_async_exec_one` hardcodes `lw_steel_normalize_workers(1u)` (`1154`), ignoring `LW_WORLDGEN_WORKERS` and host cores; only one `g_a_thread` processes `g_a_pend[64]`.
   - **Cache floor mismatch (`4 -> 64`)**: Both `lw_steel_async_exec_one` (`1154`, passes `4u`) and `overworld.goose:231` (passes `4`, comment at `220` claims 8-chunk cache) are silently clamped up to `64` chunks by `lw_steel_normalize_cache` (`713-715`), inflating native halo RSS vs. intended budget.
   - **512-chunk cold-restart cliff**: Both `LW_STEEL_ASYNC_RECYCLE = 512u` (`1075, 1143-1147`) and `STEEL_EPOCH_RECYCLE_CHUNKS = 512` (`overworld.goose:30, 470-476`) tear down and recreate `SteelContext` (and its Rayon pool + halo cache) every 512 chunks, causing periodic latency spikes.

5. **Per-Call Environment Parsing & Unbounded `ctx` Calls (`lw_steel_bridge.c:395-414, 977, 1035-1039`; `async_gen.goose:458`; `overworld.goose:190, 204`)** — *Low*
   - `lw_steel_timeout_ms()` calls `getenv("LW_STEEL_TIMEOUT_MS")` and re-parses ASCII digits on every chunk generation; Goose callers similarly re-query `env("LW_WORLDGEN")` and `env("LW_WORLDGEN_DETERMINISTIC")` per tick/chunk.
   - `lw_steel_ctx_generate_chunk` (`1035-1039`) invokes `f_gen` directly on the caller thread and only detects timeouts *post-hoc* (`t1 - t0 >= timeout_ms`), so a stalled Rust call cannot be preempted.

---

## 3. Worldgen Subsystem Findings (`src/world/worldgen/`)

1. **Unmemoized Recursive `DensityGraph` & Eager Spline Coordinate Sampling (`src/world/worldgen/density.goose:264-440`)** — *High*
   - `df_sample_ref` (`264-436`) performs pure recursive evaluation with no `Cache2D`, `FlatCache`, `CacheOnce`, or 4×8×4 cell trilinear interpolation; shared DAG nodes (e.g., continentalness/erosion/weirdness) are recomputed on every edge.
   - `DF_SPLINE` (`391-398`) eagerly evaluates **all** registered `g.spline_coord_nodes` (up to 32) on every spline node hit, even when a spline only depends on 1–3 inputs.

2. **Per-Block 289-Chunk Tunnel Re-Simulation in Carvers (`src/world/worldgen/carver.goose:209-464`)** — *High (Latent)*
   - `carver_is_carved_at` (`424-452`) loops over a `17 × 17 = 289` neighbor chunk window (`CARVER_NEIGHBOR_RADIUS = 8`) and re-seeds + re-traces all cave, extra-cave, and canyon tunnels (with `sin`/`cos` per step in `carver_trace_tunnel_hits`, `248-262`) on **every single block query**.
   - Currently `overworld.goose:361` only calls `carver_replacement_state`, so this does not run in production fallback today, but wiring `carver_apply_at` per block would cause an O(chunks × blocks × 289 × steps) throughput collapse instead of chunk-level tunnel-to-chunk carving.

3. **Per-Block Positional RNG Factory Rebuilding in Surface Gradients (`src/world/worldgen/surface.goose:45-77`)** — *Medium*
   - `surface_should_place_bedrock_floor` (`45-60`) and `surface_should_place_deepslate` (`63-77`) rebuild `legacy_from_seed` → `legacy_fork_positional` → `legacy_pos_from_hash` → `legacy_fork_positional` on every block `(x, y, z)` instead of caching the positional factory per world/chunk.

4. **7-Pass Dense Scan in Leaf Distance Recomputation (`src/world/worldgen/features.goose:155-224`; `overworld.goose:443`)** — *Medium*
   - `recompute_chunk_leaf_distances(c, SEA_LEVEL, 150)` executes up to 7 full passes over `16 × 16 × 88 = 22,528` blocks (up to 157,696 `chunk::get_block` calls per fallback chunk), including air-only sections/columns, instead of skipping empty sections or running a sparse leaf-seeded BFS.

5. **String Fallback in Section Random-Tick Counting & 4x Heightmap Scans (`src/world/worldgen/pipeline.goose:82-243`)** — *Medium*
   - `compute_section_counts` (`175-196`) invokes `is_random_tickable` (`131-173`) per block; any block outside the ~27 fast-path IDs formats its canonical name (`blocks::append_name`) and runs up to ~35 string comparisons/substring scans (`82-129`). A 4.4 KiB bitset LUT over `35,723` states would make this O(1).
   - The 4 heightmap helpers (`199-243`) each scan `MAX_Y` (319) down to `MIN_Y` (-64) independently per column instead of sharing a single top-down pass or skipping empty sections.

6. **Repeated Table/Noise Rebuilds & Uncached Outer-End / Structure Queries (`climate.goose`, `end.goose`, `nether_end.goose`, `structures.goose`)** — *Low-Medium*
   - `climate.goose:146-158`: `select_nether_biome_climate` reconstructs `nether_biome_points()` (35 `climate_quantize` calls) on every Nether biome lookup (`dimensions_nether.goose:58-59`).
   - `end.goose:55-95`: `end_island_simplex` consumes 17,292 LCG steps on each construction (no cached handle), and `end_island_height_value` runs a `25 × 25 = 625`-cell `simplex_sample_2d` loop per query without caching.
   - `nether_end.goose:24-56`: `end_spikes_for_seed` recomputes shuffle + 10 `cos`/`sin` calls per End chunk (`dimensions_end.goose:217`).
   - `structures.goose:246-263`: `has_structure_in_chunk_radius` probes all `(2*radius + 1)^2` chunks (e.g., 441 iterations for radius 10) instead of checking only the overlapping grid regions `(rx, rz)`.

---

## 4. Prioritized Optimization Recommendations

1. **Offload `lw_steel_decode_swg1` to the async worker thread + add a fixed 512–1,024-entry FNV-1a state/biome cache** (`lw_steel_bridge.c:840-952, 1213, 1355`), and check queue non-empty before zeroing 193.5 KiB stack buffers in `async_gen.goose:408-422`.
2. **Replace `InterlockedCompareExchange` spinlocks with `SRWLOCK`/`CRITICAL_SECTION` and drop `lw_steel_lock` before blocking on worker dispatch** (`lw_steel_bridge.c:135-141, 964-1001`); use atomics for circuit-breaker reads in `lw_steel_ctx_generate_chunk` (`1025-1058`).
3. **Align `lw_steel_normalize_cache` floor (`709-717`) with caller intent** and allow configurable worker count / higher recycle threshold on the async lane (`1075, 1154`).
4. **Add 2D/once/4×8×4 interpolation caching to `DensityGraph`** (`density.goose:264-440`), **make `nether_biome_points` a pre-quantized `const`** (`climate.goose:91-158`), **replace `is_random_tickable_name` with a state-ID bitset** (`pipeline.goose:131-173`), and **convert `carver.goose` to chunk-pass carving** before wiring it into live chunkgen.
