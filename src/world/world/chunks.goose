// World Manager chunk loading, generation, LWR2 persistence, unloading, eviction,
// and bounded asynchronous SteelMC chunk generation wiring (ICR-BS06-02).
//
// Public invariants:
// - `w.chunk_index` maps `pack_chunk_key(dim, cx, cz)` -> index in `w.chunks`; `ensure_chunk_dim` loads persisted LWR2
//   chunks before generating new terrain and relights loaded chunks in 3x3 mode.
// - `schedule_initial_chunk_springs` caps queued fluid ticks at `64` per freshly generated chunk.
// - Async Overworld generation (`request_chunk_async` -> `tick_async_chunk_gen` -> `drain_async_chunks_budgeted`)
//   preserves deterministic `(priority asc, seq asc)` order and shares `finalize_generated_chunk` with sync
//   `ensure_chunk_dim`, guaranteeing 0-diff worldgen, lighting, and initial fluid tick parity.
namespace world;

import std;
import os;
import dictionary;
import gameplay.blocks;
import world.chunk;
import world.terrain;
import world.persistence;
import world.world.types;
import world.world.scheduler;
import world.world.lighting;

const CHUNK_ASYNC_ALREADY_LOADED:      u8  = 0;
const CHUNK_ASYNC_SYNC_FALLBACK:       u8  = 4;
const ASYNC_CHUNK_GEN_MAX_STEP_TICK:   i32 = 1;
const ASYNC_CHUNK_GEN_STEP_BUDGET_NS:  i64 = 3000000; // 3 ms per 20 Hz tick (ICR-BS06-02: 2-4 ms)
const ASYNC_CHUNK_GEN_MAX_DRAIN_TICK:  i32 = 1;
const ASYNC_CHUNK_GEN_DRAIN_BUDGET_NS: i64 = 2000000; // 2 ms per 20 Hz tick for 3x3 relight + spring scan

// Module-owned async chunk generation queue (Goose v1 disallows nested owning `root struct` fields).
var g_async_chunk_gen = terrain::AsyncChunkGenQueue {};
var g_async_chunk_gen_inited: bool = false;

fn ensure_async_chunk_gen_ready() {
    if !g_async_chunk_gen_inited {
        terrain::async_gen_init(
            g_async_chunk_gen,
            terrain::ASYNC_GEN_DEFAULT_MAX_PENDING,
            terrain::ASYNC_GEN_DEFAULT_MAX_COMPLETED,
        );
        g_async_chunk_gen_inited = true;
    }
}

fn init_async_chunk_gen(max_pending: i32, max_completed: i32) {
    terrain::async_gen_init(g_async_chunk_gen, max_pending, max_completed);
    g_async_chunk_gen_inited = true;
}

// Gracefully drains/releases all undrained pooled chunk sections and resets the async queue.
fn shutdown_async_chunk_gen() {
    terrain::async_gen_reset(g_async_chunk_gen);
    g_async_chunk_gen_inited = false;
    terrain::release_steel_if_idle(0);
}

fn async_chunk_gen_has_work() -> bool {
    return terrain::async_gen_has_work(g_async_chunk_gen);
}

fn async_chunk_gen_stats() -> terrain::AsyncGenStats {
    return terrain::async_gen_stats(g_async_chunk_gen);
}

// Submits a non-blocking async chunk generation request for an Overworld chunk.
// Returns `CHUNK_ASYNC_ALREADY_LOADED` if loaded, `CHUNK_ASYNC_SYNC_FALLBACK` for Nether/End/superflat
// (callers may generate those via `ensure_chunk_dim`), or `terrain::ASYNC_ENQUEUE_{OK,DUPLICATE,FULL}`.
fn request_chunk_dim_async(w: World&, dim: i32, cx: i32, cz: i32, priority: i32) -> u8 {
    if find_chunk_dim(w, dim, cx, cz) >= 0 {
        return CHUNK_ASYNC_ALREADY_LOADED;
    }
    if dim != DIM_OVERWORLD || w.is_superflat {
        return CHUNK_ASYNC_SYNC_FALLBACK;
    }
    ensure_async_chunk_gen_ready();
    return terrain::async_gen_enqueue_dim(g_async_chunk_gen, w.seed, dim, cx, cz, priority);
}

fn request_chunk_async(w: World&, cx: i32, cz: i32, priority: i32) -> u8 {
    return request_chunk_dim_async(w, DIM_OVERWORLD, cx, cz, priority);
}

fn cancel_chunk_dim_async(w: World&, dim: i32, cx: i32, cz: i32) -> bool {
    return terrain::async_gen_cancel_dim(g_async_chunk_gen, w.seed, dim, cx, cz);
}

fn cancel_chunk_async(w: World&, cx: i32, cz: i32) -> bool {
    return cancel_chunk_dim_async(w, DIM_OVERWORLD, cx, cz);
}

fn is_chunk_pending_dim_async(w: World&, dim: i32, cx: i32, cz: i32) -> bool {
    return terrain::async_gen_has_inflight_dim(g_async_chunk_gen, w.seed, dim, cx, cz);
}

fn is_chunk_pending_async(w: World&, cx: i32, cz: i32) -> bool {
    return is_chunk_pending_dim_async(w, DIM_OVERWORLD, cx, cz);
}

// Schedule fluid ticks for exposed natural water/lava springs in freshly generated chunks.
fn schedule_initial_chunk_springs(w: World&, dim: i32, idx: i64, cx: i32, cz: i32) {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    var queued: i32 = 0;
    for sec in chunk::SECTIONS {
        if queued >= 64 { return; }
        let is_uni, _ = chunk::is_section_uniform_block(w.chunks[idx], sec);
        if is_uni { continue; }
        let base_y = chunk::MIN_Y + sec * 16;
        if base_y + 15 < min_y || base_y > max_y { continue; }
        for dy in 16 {
            let wy = base_y + (dy as i32);
            if wy < min_y || wy > max_y { continue; }
            for lz in 16 {
                for lx in 16 {
                    let b = chunk::get_block(w.chunks[idx], lx as i32, wy, lz as i32);
                    let is_w = b == blocks::WATER;
                    let is_l = b == blocks::LAVA;
                    if !is_w && !is_l { continue; }
                    var exposed = false;
                    if wy > min_y {
                        let below = chunk::get_block(w.chunks[idx], lx as i32, wy - 1, lz as i32);
                        if blocks::is_air_like(below) { exposed = true; }
                    }
                    if !exposed && (wy > terrain::SEA_LEVEL || is_l) {
                        if lx > 0 && blocks::is_air_like(chunk::get_block(w.chunks[idx], (lx as i32) - 1, wy, lz as i32)) { exposed = true; }
                        else if lx < 15 && blocks::is_air_like(chunk::get_block(w.chunks[idx], (lx as i32) + 1, wy, lz as i32)) { exposed = true; }
                        else if lz > 0 && blocks::is_air_like(chunk::get_block(w.chunks[idx], lx as i32, wy, (lz as i32) - 1)) { exposed = true; }
                        else if lz < 15 && blocks::is_air_like(chunk::get_block(w.chunks[idx], lx as i32, wy, (lz as i32) + 1)) { exposed = true; }
                    }
                    if exposed {
                        let delay: i64 = if is_w { 5 } else if dim == DIM_NETHER { 10 } else { 30 };
                        schedule_tick(w, dim, cx * 16 + (lx as i32), wy, cz * 16 + (lz as i32), delay, TICK_KIND_FLUID, 0);
                        queued++;
                        if queued >= 64 { return; }
                    }
                }
            }
        }
    }
}

// Shared post-generation finalization (dimension tag, 3x3 relighting, initial spring scan)
// used identically by sync `ensure_chunk_dim` and async `drain_async_chunks_budgeted`.
fn finalize_generated_chunk(w: World&, dim: i32, idx: i64, cx: i32, cz: i32) {
    w.chunks[idx].dim = dim;
    let _ = relight_chunk_3x3(w, dim, cx, cz);
    if !w.is_superflat && dim != DIM_END {
        schedule_initial_chunk_springs(w, dim, idx, cx, cz);
    }
}

// Drains up to `max_drain` completed async chunks within `budget_ns` in deterministic
// `(priority asc, seq asc)` order, installing them into `w` with 3x3 relighting and spring scans.
fn drain_async_chunks_budgeted(w: World&, max_drain: i32, budget_ns: i64) -> i32 {
    if max_drain <= 0 || terrain::async_gen_completed_count(g_async_chunk_gen) == 0 {
        return 0;
    }
    let start_ns = clock_ns();
    var installed: i32     = 0;
    var dim_dir:   u8[>..] = [];
    while installed < max_drain && terrain::async_gen_completed_count(g_async_chunk_gen) > 0 {
        if installed > 0 && budget_ns > 0 && (clock_ns() - start_ns) >= budget_ns {
            break;
        }
        var c = chunk::Chunk {};
        var meta = terrain::AsyncGenMeta {};
        if !terrain::async_gen_poll(g_async_chunk_gen, c, meta) {
            break;
        }
        // Discard stale-seed, non-Overworld (async worker only generates Overworld), superflat,
        // or already-loaded chunks without leaking sparse section pool slots.
        let dim = meta.dim;
        if meta.seed != w.seed || dim != DIM_OVERWORLD || w.is_superflat || find_chunk_dim(w, dim, meta.cx, meta.cz) >= 0 {
            chunk::release_sections(c);
            continue;
        }
        if w.persistence_on {
            dim_dir.clear();
            dimension_dir(w, dim, dim_dir);
            var loaded = chunk::Chunk {};
            if persistence::load_chunk_file(dim_dir, meta.cx, meta.cz, loaded) {
                chunk::release_sections(c);
                loaded.dim = dim;
                let idx = w.chunks.len;
                w.chunks.push(loaded);
                let _ = insert(w.chunk_index, pack_chunk_key(dim, meta.cx, meta.cz), idx);
                w.last_chunk_idx = -1;
                let _ = relight_chunk_3x3(w, dim, meta.cx, meta.cz);
                installed++;
                continue;
            }
            chunk::release_sections(loaded);
        }
        c.dim = dim;
        let idx = w.chunks.len;
        w.chunks.push(c);
        let _ = insert(w.chunk_index, pack_chunk_key(dim, meta.cx, meta.cz), idx);
        w.last_chunk_idx = -1;
        finalize_generated_chunk(w, dim, idx, meta.cx, meta.cz);
        installed++;
    }
    return installed;
}

// Bounded per-tick async chunkgen step + deterministic drain into `w`.
// Returns the number of newly installed chunks in `w` on this tick.
fn tick_async_chunk_gen(
    w:               World&,
    max_step:        i32,
    step_budget_ns:  i64,
    max_drain:       i32,
    drain_budget_ns: i64,
) -> i32 {
    if !async_chunk_gen_has_work() { return 0; }
    if max_step > 0 && terrain::async_gen_pending_count(g_async_chunk_gen) > 0 {
        let _ = terrain::async_gen_step_budgeted(g_async_chunk_gen, max_step, step_budget_ns);
    }
    return drain_async_chunks_budgeted(w, max_drain, drain_budget_ns);
}

fn tick_async_chunk_gen_default(w: World&) -> i32 {
    if !async_chunk_gen_has_work() { return 0; }
    let _ = terrain::async_gen_step_nonblocking(
        g_async_chunk_gen,
        ASYNC_CHUNK_GEN_MAX_STEP_TICK,
        ASYNC_CHUNK_GEN_STEP_BUDGET_NS,
    );
    return drain_async_chunks_budgeted(w, ASYNC_CHUNK_GEN_MAX_DRAIN_TICK, ASYNC_CHUNK_GEN_DRAIN_BUDGET_NS);
}

fn ensure_chunk_dim(w: World&, dim: i32, cx: i32, cz: i32) -> i64 {
    let existing = find_chunk_dim(w, dim, cx, cz);
    if existing >= 0 { return existing; }

    let idx = w.chunks.len;
    w.chunks.push(chunk::Chunk { dim: dim, cx: cx, cz: cz });
    let _ = insert(w.chunk_index, pack_chunk_key(dim, cx, cz), idx);
    w.last_chunk_idx = -1;

    var dim_dir: u8[>..] = [];
    dimension_dir(w, dim, dim_dir);

    if w.persistence_on {
        if persistence::load_chunk_file(dim_dir, cx, cz, w.chunks[idx]) {
            if dim == DIM_OVERWORLD {
                let _ = terrain::async_gen_cancel_dim(g_async_chunk_gen, w.seed, dim, cx, cz);
            }
            w.chunks[idx].dim = dim;
            let _ = relight_chunk_3x3(w, dim, cx, cz);
            return idx;
        }
        chunk::release_sections(w.chunks[idx]);
    }

    if dim == DIM_NETHER {
        terrain::generate_nether(w.chunks[idx], w.seed, cx, cz);
    } else if dim == DIM_END {
        terrain::generate_end(w.chunks[idx], w.seed, cx, cz);
    } else if w.is_superflat {
        terrain::generate_superflat(w.chunks[idx], cx, cz);
    } else {
        var ready_meta = terrain::AsyncGenMeta {};
        if !terrain::async_gen_take_completed_dim(g_async_chunk_gen, w.seed, dim, cx, cz, w.chunks[idx], ready_meta) {
            let _ = terrain::async_gen_cancel_dim(g_async_chunk_gen, w.seed, dim, cx, cz);
            terrain::generate_overworld(w.chunks[idx], w.seed, cx, cz);
        }
    }
    finalize_generated_chunk(w, dim, idx, cx, cz);
    return idx;
}

fn ensure_chunk(w: World&, cx: i32, cz: i32) -> i64 {
    return ensure_chunk_dim(w, DIM_OVERWORLD, cx, cz);
}

fn chunk_region_coord(c: i32) -> i32 {
    return persistence::floor_div32(c);
}

fn flush_dirty_indices_batched(w: World&, dirty: const i64[:]) -> i64 {
    if dirty.len == 0 { return 0; }
    var done: u8[>..] = [];
    for _ in dirty.len { done.push(0); }
    var group:   i64[>..] = [];
    var dim_dir: u8[>..]  = [];
    var saved:   i64      = 0;
    for i in dirty.len {
        if done[i] != 0 { continue; }
        let base_idx = dirty[i];
        let dim = w.chunks[base_idx].dim;
        let rx = chunk_region_coord(w.chunks[base_idx].cx);
        let rz = chunk_region_coord(w.chunks[base_idx].cz);
        group.clear();
        group.push(base_idx);
        done[i] = 1;
        var j = i + 1;
        while j < dirty.len {
            if done[j] == 0 {
                let ci = dirty[j];
                if w.chunks[ci].dim == dim
                    && chunk_region_coord(w.chunks[ci].cx) == rx
                    && chunk_region_coord(w.chunks[ci].cz) == rz
                {
                    group.push(ci);
                    done[j] = 1;
                }
            }
            j++;
        }
        dim_dir.clear();
        dimension_dir(w, dim, dim_dir);
        saved += persistence::save_region_chunks_batch(dim_dir, w.chunks, group);
    }
    return saved;
}

fn save_dirty_chunks(w: World&) -> i64 {
    if !w.persistence_on { return 0; }
    var dirty: i64[>..] = [];
    for i in w.chunks.len {
        if w.chunks[i].dirty {
            dirty.push(i);
        }
    }
    if dirty.len == 0 { return 0; }
    let _ = make_dir(w.save_dir);
    return flush_dirty_indices_batched(w, dirty);
}

// Attempts at most `max_chunks` dirty writes grouped by region (1 atomic write per region),
// resuming the sweep on the next call if needed. Failed chunks remain dirty for retry.
fn save_dirty_chunks_budgeted(w: World&, max_chunks: i64, budget_ns: i64) -> i64, bool {
    if !w.persistence_on || max_chunks <= 0 { return 0, false; }
    let start_ns = clock_ns();
    var pending: i64[>..] = [];
    var more = false;
    while w.autosave_chunk_cursor < w.chunks.len {
        let idx = w.autosave_chunk_cursor;
        if w.chunks[idx].dirty {
            if pending.len >= max_chunks {
                more = true;
                break;
            }
            pending.push(idx);
        }
        w.autosave_chunk_cursor++;
    }
    if !more {
        w.autosave_chunk_cursor = 0;
    }
    if pending.len == 0 {
        return 0, more;
    }
    let _ = make_dir(w.save_dir);
    var done: u8[>..] = [];
    for _ in pending.len { done.push(0); }
    var group:          i64[>..] = [];
    var dim_dir:        u8[>..]  = [];
    var saved:          i64      = 0;
    var flushed_groups: i64      = 0;
    for i in pending.len {
        if done[i] != 0 { continue; }
        if flushed_groups > 0 && (clock_ns() - start_ns) >= budget_ns {
            more = true;
            let rem_idx = pending[i];
            if w.autosave_chunk_cursor == 0 || rem_idx < w.autosave_chunk_cursor {
                w.autosave_chunk_cursor = rem_idx;
            }
            break;
        }
        let base_idx = pending[i];
        let dim = w.chunks[base_idx].dim;
        let rx = chunk_region_coord(w.chunks[base_idx].cx);
        let rz = chunk_region_coord(w.chunks[base_idx].cz);
        group.clear();
        group.push(base_idx);
        done[i] = 1;
        var j = i + 1;
        while j < pending.len {
            if done[j] == 0 {
                let ci = pending[j];
                if w.chunks[ci].dim == dim
                    && chunk_region_coord(w.chunks[ci].cx) == rx
                    && chunk_region_coord(w.chunks[ci].cz) == rz
                {
                    group.push(ci);
                    done[j] = 1;
                }
            }
            j++;
        }
        dim_dir.clear();
        dimension_dir(w, dim, dim_dir);
        saved += persistence::save_region_chunks_batch(dim_dir, w.chunks, group);
        flushed_groups++;
    }
    return saved, more;
}

// Saves (if dirty & persistence_on), releases pooled sections, and unloads a specific chunk.
fn unload_chunk_dim(w: World&, dim: i32, cx: i32, cz: i32) -> bool {
    let idx = find_chunk_dim(w, dim, cx, cz);
    if idx < 0 { return false; }
    if w.persistence_on && w.chunks[idx].dirty {
        let _ = make_dir(w.save_dir);
        var dim_dir: u8[>..] = [];
        dimension_dir(w, dim, dim_dir);
        if !persistence::save_chunk_file(dim_dir, w.chunks[idx]) { return false; }
    }
    remove_loaded_chunk(w, idx);
    return true;
}

fn remove_loaded_chunk(w: World&, idx: i64) {
    if idx < 0 || idx >= w.chunks.len { return; }
    chunk::release_sections(w.chunks[idx]);
    let key = pack_chunk_key(w.chunks[idx].dim, w.chunks[idx].cx, w.chunks[idx].cz);
    let _ = remove(w.chunk_index, key);
    let last_idx = w.chunks.len - 1;
    if idx != last_idx {
        w.chunks[idx] = w.chunks[last_idx];
        let moved_key = pack_chunk_key(w.chunks[idx].dim, w.chunks[idx].cx, w.chunks[idx].cz);
        let _ = insert(w.chunk_index, moved_key, idx);
        // A swap can move an unvisited chunk behind an incremental sweep's cursor.
        if idx < w.autosave_chunk_cursor && last_idx >= w.autosave_chunk_cursor {
            w.autosave_chunk_cursor = idx;
        }
        if idx < w.eviction_chunk_cursor && last_idx >= w.eviction_chunk_cursor {
            w.eviction_chunk_cursor = idx;
        }
    }
    let _ = w.chunks.pop();
    w.autosave_chunk_cursor = min(w.autosave_chunk_cursor, w.chunks.len);
    w.eviction_chunk_cursor = min(w.eviction_chunk_cursor, w.chunks.len);
    w.last_chunk_idx = -1;
}

// Saves & evicts chunks farther than `max_dist` from (center_cx, center_cz).
fn evict_far_chunks(w: World&, center_cx: i32, center_cz: i32, max_dist: i32) -> i64 {
    w.eviction_chunk_cursor = 0;
    let evicted, _ = evict_far_chunks_budgeted(w, center_cx, center_cz, max_dist, 1000000, 1000000000000);
    return evicted;
}

// Budgeted Overworld chunk eviction: keeps only `DIM_OVERWORLD` chunks within `max_dist` of
// `(center_cx, center_cz)` and attempts at most `max_chunks`, retaining failed writes in memory.
fn evict_far_chunks_budgeted(
    w:          World&,
    center_cx:  i32,
    center_cz:  i32,
    max_dist:   i32,
    max_chunks: i64,
    budget_ns:  i64,
) -> i64, bool {
    return evict_far_chunks_dim_budgeted(w, DIM_OVERWORLD, center_cx, center_cz, max_dist, max_chunks, budget_ns);
}

// Saves & evicts chunks outside `max_dist` from `(center_cx, center_cz)` in `center_dim`
// (chunks in other dimensions are also evicted, matching single-anchor multiplayer eviction).
fn evict_far_chunks_dim(w: World&, center_dim: i32, center_cx: i32, center_cz: i32, max_dist: i32) -> i64 {
    w.eviction_chunk_cursor = 0;
    let evicted, _ = evict_far_chunks_dim_budgeted(w, center_dim, center_cx, center_cz, max_dist, 1000000, 1000000000000);
    return evicted;
}

checkfree inline fn wwck_abs_diff_i64(a: i32, b: i32) -> i64 {
    let d = (a as i64) - b;
    return if d < 0 { -d } else { d };
}

// Budgeted dimension-aware chunk eviction: keeps only chunks in `center_dim` within `max_dist`
// of `(center_cx, center_cz)` and attempts at most `max_chunks`, retaining failed writes in memory.
fn evict_far_chunks_dim_budgeted(
    w:          World&,
    center_dim: i32,
    center_cx:  i32,
    center_cz:  i32,
    max_dist:   i32,
    max_chunks: i64,
    budget_ns:  i64,
) -> i64, bool {
    let start_ns = clock_ns();
    var evicted:   i64     = 0;
    var attempted: i64     = 0;
    var dim_dir:   u8[>..] = [];
    let max_dist64 = max_dist as i64;
    while w.eviction_chunk_cursor < w.chunks.len {
        let i = w.eviction_chunk_cursor;
        let dx = wwck_abs_diff_i64(w.chunks[i].cx, center_cx);
        let dz = wwck_abs_diff_i64(w.chunks[i].cz, center_cz);
        if w.chunks[i].dim == center_dim && dx <= max_dist64 && dz <= max_dist64 {
            w.eviction_chunk_cursor++;
            continue;
        }
        if attempted >= max_chunks || (attempted > 0 && (clock_ns() - start_ns) >= budget_ns) {
            return evicted, true;
        }
        attempted++;
        if w.persistence_on && w.chunks[i].dirty {
            let _ = make_dir(w.save_dir);
            dim_dir.clear();
            dimension_dir(w, w.chunks[i].dim, dim_dir);
            if !persistence::save_chunk_file(dim_dir, w.chunks[i]) {
                w.eviction_chunk_cursor++;
                continue;
            }
        }
        remove_loaded_chunk(w, i);
        evicted++;
    }
    w.eviction_chunk_cursor = 0;
    return evicted, false;
}
