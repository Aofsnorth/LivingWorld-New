// Bounded, non-blocking asynchronous SteelMC Overworld chunk generation queue prototype.
//
// Design & Goose Compatibility Notes:
// - Goose's `thread_fn` / `thread_spawn` requires an external C compiler (`goose build`) and is
//   not supported by the in-process TinyCC backend used by `goose run tests/run_tests.goose`.
// - `src/native/lw_steel_bridge.c` currently owns a single unsynchronized global `SteelContext*`.
// - To stay 100% compatible with both `goose run` and `goose build`, keep 0 heap allocations on
//   the 20 Hz hot path, and preserve 0-diff determinism against synchronous `generate_overworld`,
//   this queue implements:
//     1. Flat request/metadata structs (`ChunkGenRequest`, `AsyncGenMeta`) ready for Goose typed
//        queues (`qput`/`qget`/`qpoll`) once `lw_steel_bridge.c` supports per-worker contexts.
//     2. Bounded pending & completed queues with deduplication, cancellation, and backpressure.
//     3. Time-budgeted, non-blocking tick stepping (`async_gen_step_budgeted`) that caps per-tick
//        work to protect the 20 Hz (50 ms) tick loop.
//     4. Deterministic scheduling & drain order: `(priority asc, seq asc)`.
//     5. Zero-leak sparse section ownership transfer via `chunk::release_sections`.
namespace terrain;

import std;
import os;
import gameplay.blocks;
import world.chunk;
import world.terrain.overworld;
import world.terrain.dimensions;

const ASYNC_GEN_DEFAULT_MAX_PENDING:   i32 = 128;
const ASYNC_GEN_HARD_MAX_PENDING:      i32 = 512;
const ASYNC_GEN_DEFAULT_MAX_COMPLETED: i32 = 64;
const ASYNC_GEN_HARD_MAX_COMPLETED:    i32 = 256;

const ASYNC_ENQUEUE_OK:        u8 = 1;
const ASYNC_ENQUEUE_DUPLICATE: u8 = 2;
const ASYNC_ENQUEUE_FULL:      u8 = 3;

// Reusable module-level scratch buffers for non-blocking background SteelMC chunk polling
// (VP-PF03/04: eliminates 193.5 KiB call-stack allocation and per-tick memset overhead).
var g_async_poll_blocks: u16[98304] = [0; 98304];
var g_async_poll_biomes: u8[1536]   = [0; 1536];
var g_async_det_cached:  i8         = -1;

fn async_gen_deterministic_mode() -> bool {
    if g_async_det_cached < 0 {
        var det_buf: u8[>..] = [];
        let det = env("LW_WORLDGEN_DETERMINISTIC", det_buf) && (det_buf == "1" || det_buf == "true");
        g_async_det_cached = if det { 1 } else { 0 };
    }
    return g_async_det_cached == 1;
}

// Flat request record (no references/slices; compatible with Goose typed queues).
struct ChunkGenRequest {
    seq:      u64 = 0,
    seed:     i64 = 0,
    cx:       i32 = 0,
    cz:       i32 = 0,
    priority: i32 = 0,
    dim:      i32 = 0,
}

// Flat completion metadata returned alongside each polled chunk.
struct AsyncGenMeta {
    seq:          u64  = 0,
    seed:         i64  = 0,
    cx:           i32  = 0,
    cz:           i32  = 0,
    priority:     i32  = 0,
    used_steelmc: bool = false,
    gen_ns:       i64  = 0,
    dim:          i32  = 0,
}

struct ChunkGenCompleted {
    meta:       AsyncGenMeta = AsyncGenMeta {},
    chunk_data: chunk::Chunk = chunk::Chunk {},
}

struct AsyncGenStats {
    pending:             i32 = 0,
    completed:           i32 = 0,
    total_enqueued:      u64 = 0,
    total_deduped:       u64 = 0,
    total_rejected_full: u64 = 0,
    total_cancelled:     u64 = 0,
    total_generated:     u64 = 0,
    total_drained:       u64 = 0,
    total_gen_ns:        i64 = 0,
}

// Bounded non-blocking chunk generation queue owning reusable growable buffers.
root struct AsyncChunkGenQueue {
    max_pending:         i32                     = ASYNC_GEN_DEFAULT_MAX_PENDING,
    max_completed:       i32                     = ASYNC_GEN_DEFAULT_MAX_COMPLETED,
    next_seq:            u64                     = 1,
    pending:             ChunkGenRequest[>..<]   = [],
    inflight:            ChunkGenRequest[>..<]   = [],
    completed:           ChunkGenCompleted[>..<] = [],
    total_enqueued:      u64                     = 0,
    total_deduped:       u64                     = 0,
    total_rejected_full: u64                     = 0,
    total_cancelled:     u64                     = 0,
    total_generated:     u64                     = 0,
    total_drained:       u64                     = 0,
    total_gen_ns:        i64                     = 0,
}

fn clamp_i32_range(v: i32, lo: i32, hi: i32) -> i32 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

// Initializes (or re-initializes) queue bounds and releases any undrained completed chunk sections.
fn async_gen_init(q: AsyncChunkGenQueue&, max_pending: i32, max_completed: i32) {
    async_gen_reset(q);
    let mp = if max_pending <= 0 { ASYNC_GEN_DEFAULT_MAX_PENDING } else { max_pending };
    let mc = if max_completed <= 0 { ASYNC_GEN_DEFAULT_MAX_COMPLETED } else { max_completed };
    q.max_pending = clamp_i32_range(mp, 1, ASYNC_GEN_HARD_MAX_PENDING);
    q.max_completed = clamp_i32_range(mc, 1, ASYNC_GEN_HARD_MAX_COMPLETED);
    q.next_seq = 1;
    q.total_enqueued = 0;
    q.total_deduped = 0;
    q.total_rejected_full = 0;
    q.total_cancelled = 0;
    q.total_generated = 0;
    q.total_drained = 0;
    q.total_gen_ns = 0;
}

// Releases all pooled block/light sections held by undrained completed chunks and clears queues.
fn async_gen_reset(q: AsyncChunkGenQueue&) {
    for i in q.completed.len {
        chunk::release_sections(q.completed[i].chunk_data);
    }
    q.completed.clear();
    q.inflight.clear();
    q.pending.clear();
    blocks::steel_async_reset();
}

fn async_gen_pending_count(q: AsyncChunkGenQueue&) -> i32 {
    return q.pending.len as i32;
}

fn async_gen_completed_count(q: AsyncChunkGenQueue&) -> i32 {
    return q.completed.len as i32;
}

fn async_gen_has_work(q: AsyncChunkGenQueue&) -> bool {
    return q.pending.len > 0 || q.inflight.len > 0 || q.completed.len > 0;
}

fn async_gen_stats(q: AsyncChunkGenQueue&) -> AsyncGenStats {
    return AsyncGenStats {
        pending:             q.pending.len as i32,
        completed:           q.completed.len as i32,
        total_enqueued:      q.total_enqueued,
        total_deduped:       q.total_deduped,
        total_rejected_full: q.total_rejected_full,
        total_cancelled:     q.total_cancelled,
        total_generated:     q.total_generated,
        total_drained:       q.total_drained,
        total_gen_ns:        q.total_gen_ns,
    };
}

fn async_gen_find_pending_dim(q: AsyncChunkGenQueue&, seed: i64, dim: i32, cx: i32, cz: i32) -> i64 {
    for i in q.pending.len {
        if q.pending[i].seed == seed && q.pending[i].dim == dim && q.pending[i].cx == cx && q.pending[i].cz == cz {
            return i;
        }
    }
    return -1;
}

fn async_gen_find_pending(q: AsyncChunkGenQueue&, seed: i64, cx: i32, cz: i32) -> i64 {
    return async_gen_find_pending_dim(q, seed, 0, cx, cz);
}

fn async_gen_find_completed_dim(q: AsyncChunkGenQueue&, seed: i64, dim: i32, cx: i32, cz: i32) -> i64 {
    for i in q.completed.len {
        if q.completed[i].meta.seed == seed && q.completed[i].meta.dim == dim && q.completed[i].meta.cx == cx && q.completed[i].meta.cz == cz {
            return i;
        }
    }
    return -1;
}

fn async_gen_find_completed(q: AsyncChunkGenQueue&, seed: i64, cx: i32, cz: i32) -> i64 {
    return async_gen_find_completed_dim(q, seed, 0, cx, cz);
}

fn async_gen_find_inflight_dim(q: AsyncChunkGenQueue&, seed: i64, dim: i32, cx: i32, cz: i32) -> i64 {
    for i in q.inflight.len {
        if q.inflight[i].seed == seed && q.inflight[i].dim == dim && q.inflight[i].cx == cx && q.inflight[i].cz == cz {
            return i;
        }
    }
    return -1;
}

fn async_gen_find_inflight(q: AsyncChunkGenQueue&, seed: i64, cx: i32, cz: i32) -> i64 {
    return async_gen_find_inflight_dim(q, seed, 0, cx, cz);
}

fn async_gen_take_inflight_coords_dim(q: AsyncChunkGenQueue&, seed: i64, dim: i32, cx: i32, cz: i32) -> ChunkGenRequest, bool {
    for i in q.inflight.len {
        if q.inflight[i].seed == seed && q.inflight[i].dim == dim && q.inflight[i].cx == cx && q.inflight[i].cz == cz {
            let req = q.inflight[i];
            var j = i;
            while j + 1 < q.inflight.len {
                q.inflight[j] = q.inflight[j + 1];
                j++;
            }
            let _ = q.inflight.pop();
            return req, true;
        }
    }
    return ChunkGenRequest {}, false;
}

fn async_gen_take_inflight_coords(q: AsyncChunkGenQueue&, seed: i64, cx: i32, cz: i32) -> ChunkGenRequest, bool {
    return async_gen_take_inflight_coords_dim(q, seed, 0, cx, cz);
}

fn async_gen_has_inflight_dim(q: AsyncChunkGenQueue&, seed: i64, dim: i32, cx: i32, cz: i32) -> bool {
    return async_gen_find_pending_dim(q, seed, dim, cx, cz) >= 0 || async_gen_find_inflight_dim(q, seed, dim, cx, cz) >= 0 || async_gen_find_completed_dim(q, seed, dim, cx, cz) >= 0;
}

fn async_gen_has_inflight(q: AsyncChunkGenQueue&, seed: i64, cx: i32, cz: i32) -> bool {
    return async_gen_has_inflight_dim(q, seed, 0, cx, cz);
}

// Strict deterministic ordering: lower priority first, then lower submission sequence number.
fn async_gen_comes_before(p_a: i32, seq_a: u64, p_b: i32, seq_b: u64) -> bool {
    if p_a != p_b { return p_a < p_b; }
    return seq_a < seq_b;
}

// Non-blocking request enqueue with dimension-scoped deduplication and bounded backpressure.
// If the same `(seed, dim, cx, cz)` is already pending with a worse priority, upgrades its priority in place.
fn async_gen_enqueue_dim(q: AsyncChunkGenQueue&, seed: i64, dim: i32, cx: i32, cz: i32, priority: i32) -> u8 {
    let pend_idx = async_gen_find_pending_dim(q, seed, dim, cx, cz);
    if pend_idx >= 0 {
        if priority < q.pending[pend_idx].priority {
            q.pending[pend_idx].priority = priority;
        }
        q.total_deduped++;
        return ASYNC_ENQUEUE_DUPLICATE;
    }
    if async_gen_find_inflight_dim(q, seed, dim, cx, cz) >= 0 || async_gen_find_completed_dim(q, seed, dim, cx, cz) >= 0 {
        q.total_deduped++;
        return ASYNC_ENQUEUE_DUPLICATE;
    }
    let cap = if q.max_pending > 0 { q.max_pending as i64 } else { ASYNC_GEN_DEFAULT_MAX_PENDING as i64 };
    if q.pending.len >= cap {
        q.total_rejected_full++;
        return ASYNC_ENQUEUE_FULL;
    }
    let seq = q.next_seq;
    q.next_seq++;
    q.pending.push(ChunkGenRequest { seq: seq, seed: seed, cx: cx, cz: cz, priority: priority, dim: dim });
    q.total_enqueued++;
    return ASYNC_ENQUEUE_OK;
}

// Enqueues an Overworld (`dim = 0`) chunk generation request (legacy wrapper).
fn async_gen_enqueue(q: AsyncChunkGenQueue&, seed: i64, cx: i32, cz: i32, priority: i32) -> u8 {
    return async_gen_enqueue_dim(q, seed, 0, cx, cz, priority);
}

// Cancels a pending chunk generation request for `(seed, dim, cx, cz)` (e.g., player moved out of view distance).
fn async_gen_cancel_dim(q: AsyncChunkGenQueue&, seed: i64, dim: i32, cx: i32, cz: i32) -> bool {
    let idx = async_gen_find_pending_dim(q, seed, dim, cx, cz);
    if idx < 0 { return false; }
    var i = idx;
    while i + 1 < q.pending.len {
        q.pending[i] = q.pending[i + 1];
        i++;
    }
    let _ = q.pending.pop();
    q.total_cancelled++;
    return true;
}

// Cancels a pending Overworld (`dim = 0`) chunk generation request (legacy wrapper).
fn async_gen_cancel(q: AsyncChunkGenQueue&, seed: i64, cx: i32, cz: i32) -> bool {
    return async_gen_cancel_dim(q, seed, 0, cx, cz);
}

// Removes and returns the highest-priority pending request in deterministic (priority, seq) order.
fn async_gen_pop_next_pending(q: AsyncChunkGenQueue&) -> ChunkGenRequest, bool {
    if q.pending.len == 0 {
        return ChunkGenRequest {}, false;
    }
    var best: i64 = 0;
    for i in 1..q.pending.len {
        if async_gen_comes_before(
            q.pending[i].priority,
            q.pending[i].seq,
            q.pending[best].priority,
            q.pending[best].seq,
        ) {
            best = i;
        }
    }
    let req = q.pending[best];
    var i = best;
    while i + 1 < q.pending.len {
        q.pending[i] = q.pending[i + 1];
        i++;
    }
    let _ = q.pending.pop();
    return req, true;
}

// Inserts a completed chunk into `q.completed` maintaining deterministic (priority asc, seq asc) order.
fn async_gen_insert_completed(q: AsyncChunkGenQueue&, item: ChunkGenCompleted) {
    let n = q.completed.len;
    q.completed.push(item);
    var pos = n;
    while pos > 0 {
        let prev = pos - 1;
        if async_gen_comes_before(
            q.completed[pos].meta.priority,
            q.completed[pos].meta.seq,
            q.completed[prev].meta.priority,
            q.completed[prev].meta.seq,
        ) {
            let tmp = q.completed[prev];
            q.completed[prev] = q.completed[pos];
            q.completed[pos] = tmp;
            pos = prev;
        } else {
            break;
        }
    }
}

fn async_gen_complete_sync_req(q: AsyncChunkGenQueue&, req: ChunkGenRequest) -> bool {
    if req.dim != 0 && req.dim != -1 && req.dim != 1 {
        q.total_cancelled++;
        return false;
    }
    let t0 = clock_ns();
    let steel_active = if req.dim == 0 { ensure_steel_ready(req.seed) } else { false };
    var entry = ChunkGenCompleted {
        meta: AsyncGenMeta {
            seq:          req.seq,
            seed:         req.seed,
            cx:           req.cx,
            cz:           req.cz,
            priority:     req.priority,
            used_steelmc: steel_active,
            gen_ns:       0,
            dim:          req.dim,
        },
        chunk_data: chunk::Chunk { dim: req.dim, cx: req.cx, cz: req.cz },
    };
    if req.dim == 0 {
        generate_overworld(entry.chunk_data, req.seed, req.cx, req.cz);
    } else if req.dim == -1 {
        generate_nether(entry.chunk_data, req.seed, req.cx, req.cz);
    } else {
        generate_end(entry.chunk_data, req.seed, req.cx, req.cz);
    }
    let elapsed = clock_ns() - t0;
    entry.meta.gen_ns = if elapsed > 0 { elapsed } else { 0 };
    async_gen_insert_completed(q, entry);
    q.total_generated++;
    q.total_gen_ns += entry.meta.gen_ns;
    return true;
}

// Time-budgeted, non-blocking tick step: generates up to `max_chunks` pending chunks within
// `budget_ns` nanoseconds without overflowing `max_completed`. Returns number of chunks generated.
fn async_gen_step_budgeted(q: AsyncChunkGenQueue&, max_chunks: i32, budget_ns: i64) -> i32 {
    if max_chunks <= 0 || q.pending.len == 0 { return 0; }
    let comp_cap = if q.max_completed > 0 {
        q.max_completed as i64
    } else {
        ASYNC_GEN_DEFAULT_MAX_COMPLETED as i64
    };
    let start_ns = clock_ns();
    var done: i32 = 0;
    while done < max_chunks && q.pending.len > 0 && q.completed.len < comp_cap {
        if done > 0 && budget_ns > 0 && (clock_ns() - start_ns) >= budget_ns {
            break;
        }
        let req, ok = async_gen_pop_next_pending(q);
        if !ok { break; }
        if async_gen_complete_sync_req(q, req) {
            done++;
        }
    }
    return done;
}

// Non-blocking background SteelMC tick step for the 20 Hz server loop:
// polls completed SWG1 buffers from `lw_steel_bridge.c`'s background worker thread
// and submits new pending chunks without ever blocking the tick thread on Rust worldgen.
// Falls back to `async_gen_step_budgeted` when running in pure-Goose fallback mode.
fn async_gen_step_nonblocking(q: AsyncChunkGenQueue&, max_chunks: i32, budget_ns: i64) -> i32 {
    if max_chunks <= 0 || (q.pending.len == 0 && q.inflight.len == 0) {
        return 0;
    }
    if worldgen_backend_name() != "steelmc-native" {
        if q.inflight.len > 0 {
            blocks::steel_async_reset();
            for i in q.inflight.len {
                let req = q.inflight[i];
                if async_gen_find_pending_dim(q, req.seed, req.dim, req.cx, req.cz) < 0
                    && async_gen_find_completed_dim(q, req.seed, req.dim, req.cx, req.cz) < 0 {
                    q.pending.push(req);
                }
            }
            q.inflight.clear();
        }
        return async_gen_step_budgeted(q, max_chunks, budget_ns);
    }
    let comp_cap = if q.max_completed > 0 {
        q.max_completed as i64
    } else {
        ASYNC_GEN_DEFAULT_MAX_COMPLETED as i64
    };
    let start_ns = clock_ns();
    var done: i32 = 0;

    // 1. Poll any already-completed background SteelMC chunks (non-blocking).
    if q.inflight.len > 0 && q.completed.len < comp_cap {
        var coords: i32[2] = [0; 2];
        while done < max_chunks && q.inflight.len > 0 && q.completed.len < comp_cap {
            if done > 0 && budget_ns > 0 && (clock_ns() - start_ns) >= budget_ns {
                break;
            }
            let t0 = clock_ns();
            let st = blocks::steel_async_poll(coords, g_async_poll_blocks, g_async_poll_biomes);
            if st == 0 { break; }
            let expected_seed = q.inflight[0].seed;
            let req, found = async_gen_take_inflight_coords_dim(q, expected_seed, 0, coords[0], coords[1]);
            if !found { continue; }
            var entry = ChunkGenCompleted {
                meta: AsyncGenMeta {
                    seq:          req.seq,
                    seed:         req.seed,
                    cx:           req.cx,
                    cz:           req.cz,
                    priority:     req.priority,
                    used_steelmc: false,
                    gen_ns:       0,
                    dim:          req.dim,
                },
                chunk_data: chunk::Chunk { dim: req.dim, cx: req.cx, cz: req.cz },
            };
            if st > 0 && steel_validate_decoded_chunk(g_async_poll_blocks, g_async_poll_biomes) {
                chunk::load_from_flat_blocks(entry.chunk_data, g_async_poll_blocks);
                chunk::load_from_flat_biomes(entry.chunk_data, g_async_poll_biomes);
                chunk::recompute_heightmap(entry.chunk_data);
                entry.chunk_data.generated = true;
                entry.chunk_data.dirty = false;
                entry.chunk_data.light_dirty = true;
                entry.meta.used_steelmc = true;
            } else {
                generate_overworld_fallback(entry.chunk_data, req.seed, req.cx, req.cz);
                entry.meta.used_steelmc = false;
            }
            let elapsed = clock_ns() - t0;
            entry.meta.gen_ns = if elapsed > 0 { elapsed } else { 0 };
            async_gen_insert_completed(q, entry);
            q.total_generated++;
            q.total_gen_ns += entry.meta.gen_ns;
            done++;
        }
    }

    // 2. Submit highest-priority pending requests to the C background worker (non-blocking).
    let det = async_gen_deterministic_mode();
    while q.pending.len > 0 && q.inflight.len < 16 {
        let req, ok = async_gen_pop_next_pending(q);
        if !ok { break; }
        // Native SteelMC background worker generates Overworld (dim == 0) terrain only;
        // generate Nether/End requests synchronously within the tick budget instead of dropping them.
        if req.dim == -1 || req.dim == 1 {
            let over_budget = done > 0 && budget_ns > 0 && (clock_ns() - start_ns) >= budget_ns;
            if done >= max_chunks || q.completed.len >= comp_cap || over_budget {
                q.pending.push(req);
                break;
            }
            if async_gen_complete_sync_req(q, req) {
                done++;
            }
            continue;
        }
        if req.dim != 0 {
            q.total_cancelled++;
            continue;
        }
        // Keep `q.inflight` single-seed so FIFO `steel_async_poll` completions match `seed` unambiguously.
        if q.inflight.len > 0 && q.inflight[0].seed != req.seed {
            q.pending.push(req);
            break;
        }
        if blocks::steel_async_submit(req.seed, req.cx, req.cz, det) {
            q.inflight.push(req);
        } else {
            q.pending.push(req);
            break;
        }
    }
    return done;
}

// Non-blocking poll: pops the next completed chunk in deterministic (priority asc, seq asc) order.
// Transfers sparse section pool ownership into `out_chunk` (releasing any prior sections on `out_chunk`).
fn async_gen_poll(q: AsyncChunkGenQueue&, out_chunk: chunk::Chunk&, out_meta: AsyncGenMeta&) -> bool {
    if q.completed.len == 0 { return false; }
    chunk::release_sections(out_chunk);
    out_chunk = q.completed[0].chunk_data;
    out_meta = q.completed[0].meta;
    var i: i64 = 0;
    while i + 1 < q.completed.len {
        q.completed[i] = q.completed[i + 1];
        i++;
    }
    let _ = q.completed.pop();
    q.total_drained++;
    return true;
}

// Extracts a specific already-completed `(seed, dim, cx, cz)` chunk if present in `q.completed`,
// transferring sparse section pool ownership to `out_chunk` so callers (e.g. `ensure_chunk_dim`)
// reuse completed async terrain without regenerating it.
fn async_gen_take_completed_dim(
    q:         AsyncChunkGenQueue&,
    seed:      i64,
    dim:       i32,
    cx:        i32,
    cz:        i32,
    out_chunk: chunk::Chunk&,
    out_meta:  AsyncGenMeta&,
) -> bool {
    let idx = async_gen_find_completed_dim(q, seed, dim, cx, cz);
    if idx < 0 { return false; }
    chunk::release_sections(out_chunk);
    out_chunk = q.completed[idx].chunk_data;
    out_meta = q.completed[idx].meta;
    var i = idx;
    while i + 1 < q.completed.len {
        q.completed[i] = q.completed[i + 1];
        i++;
    }
    let _ = q.completed.pop();
    q.total_drained++;
    return true;
}

// Extracts an already-completed Overworld (`dim = 0`) chunk (legacy wrapper).
fn async_gen_take_completed(
    q:         AsyncChunkGenQueue&,
    seed:      i64,
    cx:        i32,
    cz:        i32,
    out_chunk: chunk::Chunk&,
    out_meta:  AsyncGenMeta&,
) -> bool {
    return async_gen_take_completed_dim(q, seed, 0, cx, cz, out_chunk, out_meta);
}

// Drains up to `max_drain` completed chunks in deterministic order into caller-owned arrays.
fn async_gen_drain_into(
    q:          AsyncChunkGenQueue&,
    max_drain:  i32,
    out_chunks: chunk::Chunk[>..]&,
    out_metas:  AsyncGenMeta[>..]&,
) -> i32 {
    if max_drain <= 0 { return 0; }
    var drained: i32 = 0;
    while drained < max_drain && q.completed.len > 0 {
        var c = chunk::Chunk {};
        var m = AsyncGenMeta {};
        if !async_gen_poll(q, c, m) { break; }
        out_chunks.push(c);
        out_metas.push(m);
        drained++;
    }
    return drained;
}

// Byte-for-byte / block-for-block equality check across all 98,304 blocks, 1,536 3D biomes,
// and 512 heightmap entries (WORLD_SURFACE + MOTION_BLOCKING).
fn chunks_exact_equal(a: chunk::Chunk&, b: chunk::Chunk&) -> bool {
    if a.dim != b.dim || a.cx != b.cx || a.cz != b.cz { return false; }
    if a.generated != b.generated || a.dirty != b.dirty || a.light_dirty != b.light_dirty {
        return false;
    }
    for i in 256 {
        if a.heightmap[i] != b.heightmap[i] { return false; }
        if a.motion_blocking[i] != b.motion_blocking[i] { return false; }
    }
    for i in chunk::BIOME_COUNT {
        if chunk::get_biome_cell(a, i) != chunk::get_biome_cell(b, i) { return false; }
    }
    for idx in chunk::CHUNK_VOLUME {
        if chunk::get_block_idx(a, idx) != chunk::get_block_idx(b, idx) {
            return false;
        }
    }
    return true;
}

// Deterministic FNV-1a 64-bit hash over all blocks, 3D biomes, and heightmaps of a chunk.
fn chunk_content_hash(c: chunk::Chunk&) -> u64 {
    var h: u64 = 14695981039346656037;
    let prime: u64 = 1099511628211;
    for idx in chunk::CHUNK_VOLUME {
        let st = chunk::get_block_idx(c, idx) as u64;
        h = (h ^ (st & 0xFF)) * prime;
        h = (h ^ ((st >> 8) & 0xFF)) * prime;
    }
    for i in chunk::BIOME_COUNT {
        h = (h ^ chunk::get_biome_cell(c, i)) * prime;
    }
    for i in 256 {
        let ws = (c.heightmap[i] as! u16) as u64;
        let mb = (c.motion_blocking[i] as! u16) as u64;
        h = (h ^ (ws & 0xFF)) * prime;
        h = (h ^ ((ws >> 8) & 0xFF)) * prime;
        h = (h ^ (mb & 0xFF)) * prime;
        h = (h ^ ((mb >> 8) & 0xFF)) * prime;
    }
    return h;
}
