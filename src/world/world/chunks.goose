// World Manager chunk loading, generation, LWR2 persistence, unloading, and eviction.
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

// Schedule fluid ticks for exposed natural water/lava springs in freshly generated chunks.
fn schedule_initial_chunk_springs(w: World&, dim: i32, idx: i64, cx: i32, cz: i32) {
    var queued: i32 = 0;
    for sec in chunk::SECTIONS {
        if queued >= 64 { return; }
        let is_uni, _ = chunk::is_section_uniform_block(w.chunks[idx], sec);
        if is_uni { continue; }
        let base_y = chunk::MIN_Y + sec * 16;
        for dy in 16 {
            let wy = base_y + (dy as i32);
            for lz in 16 {
                for lx in 16 {
                    let b = chunk::get_block(w.chunks[idx], lx as i32, wy, lz as i32);
                    let is_w = b == blocks::WATER;
                    let is_l = b == blocks::LAVA;
                    if !is_w && !is_l { continue; }
                    var exposed = false;
                    if wy > chunk::MIN_Y {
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

fn ensure_chunk_dim(w: World&, dim: i32, cx: i32, cz: i32) -> i64 {
    let existing = find_chunk_dim(w, dim, cx, cz);
    if existing >= 0 { return existing; }

    let idx = w.chunks.len;
    w.chunks.push(chunk::Chunk { dim: dim, cx: cx, cz: cz });
    let _ = insert(w.chunk_index, pack_chunk_key(dim, cx, cz), idx);

    var dim_dir: u8[>..] = [];
    dimension_dir(w, dim, dim_dir);

    if w.persistence_on && persistence::load_chunk_file(dim_dir, cx, cz, w.chunks[idx]) {
        w.chunks[idx].dim = dim;
        let _ = relight_chunk_3x3(w, dim, cx, cz);
        return idx;
    }

    if dim == DIM_NETHER {
        terrain::generate_nether(w.chunks[idx], w.seed, cx, cz);
    } else if dim == DIM_END {
        terrain::generate_end(w.chunks[idx], w.seed, cx, cz);
    } else if w.is_superflat {
        terrain::generate_superflat(w.chunks[idx], cx, cz);
    } else {
        terrain::generate_overworld(w.chunks[idx], w.seed, cx, cz);
    }
    w.chunks[idx].dim = dim;
    let _ = relight_chunk_3x3(w, dim, cx, cz);
    if !w.is_superflat && dim != DIM_END {
        schedule_initial_chunk_springs(w, dim, idx, cx, cz);
    }
    return idx;
}

fn ensure_chunk(w: World&, cx: i32, cz: i32) -> i64 {
    return ensure_chunk_dim(w, DIM_OVERWORLD, cx, cz);
}

fn save_dirty_chunks(w: World&) -> i64 {
    if !w.persistence_on { return 0; }
    let _ = make_dir(w.save_dir);
    var saved:   i64     = 0;
    var dim_dir: u8[>..] = [];
    for &c in w.chunks {
        if c.dirty {
            dim_dir.clear();
            dimension_dir(w, c.dim, dim_dir);
            if persistence::save_chunk_file(dim_dir, c) {
                saved++;
            }
        }
    }
    return saved;
}

// Attempts at most `max_chunks` dirty writes, resuming the sweep on the next call if needed.
// Failed chunks remain dirty and are retried on the next autosave sweep.
fn save_dirty_chunks_budgeted(w: World&, max_chunks: i64, budget_ns: i64) -> i64, bool {
    if !w.persistence_on { return 0, false; }
    let start_ns = clock_ns();
    var saved:     i64     = 0;
    var attempted: i64     = 0;
    var dim_dir:   u8[>..] = [];
    while w.autosave_chunk_cursor < w.chunks.len {
        let idx = w.autosave_chunk_cursor;
        if w.chunks[idx].dirty {
            if attempted >= max_chunks || (attempted > 0 && (clock_ns() - start_ns) >= budget_ns) {
                return saved, true;
            }
            if attempted == 0 { let _ = make_dir(w.save_dir); }
            dim_dir.clear();
            dimension_dir(w, w.chunks[idx].dim, dim_dir);
            attempted++;
            if persistence::save_chunk_file(dim_dir, w.chunks[idx]) {
                saved++;
            }
        }
        w.autosave_chunk_cursor++;
    }
    w.autosave_chunk_cursor = 0;
    return saved, false;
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

// Budgeted chunk eviction: attempts at most `max_chunks`, retaining any failed writes in memory.
fn evict_far_chunks_budgeted(
    w:          World&,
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
    while w.eviction_chunk_cursor < w.chunks.len {
        let i = w.eviction_chunk_cursor;
        let dx = abs_i32(w.chunks[i].cx - center_cx);
        let dz = abs_i32(w.chunks[i].cz - center_cz);
        if dx <= max_dist && dz <= max_dist {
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
