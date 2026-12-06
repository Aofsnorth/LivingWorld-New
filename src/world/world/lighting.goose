// World Manager 3x3 cross-chunk lighting dispatch and dirty light processing.
//
// Public invariants:
// - Relight passes assemble a 3x3 neighbor index grid (`grid[4]` = center) and require `grid[4] >= 0`; skylight is
//   enabled strictly for `DIM_OVERWORLD`.
// - `process_dirty_light` drains incremental `pending_light_edits` in FIFO order bounded by `max_chunks * 32` per call.
namespace world;

import std;
import os;
import world.light;
import world.world.types;
import world.world.scheduler;

const LIGHT_EDIT_BUDGET_NS:        i64 = 4000000; // 4 ms cap per tick so cascading fluid/explosion relights never stall 20 Hz MSPT
const LIGHT_EDIT_COMPACT_MIN_HEAD: i64 = 1024;

// O(1) FIFO read cursor over `World.pending_light_edits` with amortized half-compaction.
var g_light_edit_head:      i64         = 0;
var g_light_edit_prev_len:  i64         = 0;
var g_light_edit_last_done: BlockChange = BlockChange {};

fn same_light_edit(a: BlockChange, b: BlockChange) -> bool {
    return a.dim == b.dim && a.x == b.x && a.y == b.y && a.z == b.z
        && a.old_state == b.old_state && a.new_state == b.new_state;
}

fn relight_chunk_3x3(w: World&, dim: i32, cx: i32, cz: i32) -> bool {
    var grid:      i64[9]  = [-1; 9];
    var was_dirty: bool[9] = [false; 9];
    var dx:        i32     = -1;
    while dx <= 1 {
        var dz: i32 = -1;
        while dz <= 1 {
            let slot = (dx + 1) * 3 + (dz + 1);
            if slot >= 0 && slot < 9 {
                let gi = find_chunk_dim(w, dim, cx + dx, cz + dz);
                grid[slot] = gi;
                if gi >= 0 && gi < w.chunks.len {
                    was_dirty[slot] = w.chunks[gi].light_dirty;
                }
            }
            dz++;
        }
        dx++;
    }
    if grid[4] < 0 { return false; }
    let has_sky = dim == DIM_OVERWORLD;
    let changed = light::recompute_3x3(w.chunks, grid, has_sky);
    // Queue neighbors newly marked `light_dirty` by `recompute_3x3` for client light sync only
    // (never re-enqueue into `w.dirty_light` to avoid infinite cross-chunk relight loops) and
    // restore `light_dirty = false` when the neighbor had no pre-existing pending relight.
    var gdx: i32 = -1;
    while gdx <= 1 {
        var gdz: i32 = -1;
        while gdz <= 1 {
            let slot = (gdx + 1) * 3 + (gdz + 1);
            if slot >= 0 && slot < 9 && slot != 4 {
                let gi = grid[slot];
                if gi >= 0 && gi < w.chunks.len && w.chunks[gi].light_dirty && !was_dirty[slot] {
                    push_relit_unique(w, dim, cx + gdx, cz + gdz);
                    w.chunks[gi].light_dirty = false;
                }
            }
            gdz++;
        }
        gdx++;
    }
    return changed;
}

fn relight_block_edit_3x3(w: World&, bc: BlockChange) -> bool {
    let cx = floor_div16(bc.x);
    let cz = floor_div16(bc.z);
    var grid: i64[9] = [-1; 9];
    var dx:   i32    = -1;
    while dx <= 1 {
        var dz: i32 = -1;
        while dz <= 1 {
            grid[(dx + 1) * 3 + (dz + 1)] = find_chunk_dim(w, bc.dim, cx + dx, cz + dz);
            dz++;
        }
        dx++;
    }
    if grid[4] < 0 { return false; }
    let has_sky = bc.dim == DIM_OVERWORLD;
    let lx = bc.x - cx * 16;
    let lz = bc.z - cz * 16;
    var touched: u16 = 0;
    let changed = light::relight_block_change_3x3(w.chunks, grid, lx, bc.y, lz, bc.old_state, bc.new_state, has_sky, touched);
    if changed {
        var gdx: i32 = -1;
        while gdx <= 1 {
            var gdz: i32 = -1;
            while gdz <= 1 {
                let slot = (gdx + 1) * 3 + (gdz + 1);
                if (touched & ((1 as u16) << (slot as u16))) != 0 {
                    push_relit_unique(w, bc.dim, cx + gdx, cz + gdz);
                }
                gdz++;
            }
            gdx++;
        }
    }
    return changed;
}

fn process_dirty_light_budgeted(w: World&, max_chunks: i32, budget_ns: i64) -> i32 {
    var processed: i32 = 0;
    let use_time_budget = budget_ns > 0;
    let t_start: i64 = if use_time_budget { clock_ns() } else { 0 };
    var did_work = false;
    // 1. Process incremental block-change light edits in FIFO order (O(1) cursor + amortized compaction)
    if w.pending_light_edits.len > 0 {
        if g_light_edit_head > 0 {
            if w.pending_light_edits.len < g_light_edit_prev_len
                || g_light_edit_head >= w.pending_light_edits.len
                || !same_light_edit(w.pending_light_edits[g_light_edit_head - 1], g_light_edit_last_done) {
                g_light_edit_head = 0;
                g_light_edit_prev_len = 0;
            }
        }
        let edit_budget: i64 = (if max_chunks > 0 { max_chunks } else { 4 }) * 32;
        var consumed: i64 = 0;
        while g_light_edit_head < w.pending_light_edits.len && consumed < edit_budget {
            if use_time_budget && consumed > 0 && (clock_ns() - t_start) >= budget_ns {
                break;
            }
            let bc = w.pending_light_edits[g_light_edit_head];
            if relight_block_edit_3x3(w, bc) {
                processed++;
            }
            g_light_edit_last_done = bc;
            g_light_edit_head++;
            consumed++;
            did_work = true;
        }
        if g_light_edit_head >= w.pending_light_edits.len {
            w.pending_light_edits.clear();
            g_light_edit_head = 0;
            g_light_edit_prev_len = 0;
        } else if g_light_edit_head >= LIGHT_EDIT_COMPACT_MIN_HEAD
            && g_light_edit_head * 2 >= w.pending_light_edits.len {
            let rem = w.pending_light_edits.len - g_light_edit_head;
            for i in rem {
                w.pending_light_edits[i] = w.pending_light_edits[g_light_edit_head + i];
            }
            for _ in g_light_edit_head {
                let _ = w.pending_light_edits.pop();
            }
            g_light_edit_head = 0;
            g_light_edit_prev_len = w.pending_light_edits.len;
        } else {
            g_light_edit_prev_len = w.pending_light_edits.len;
        }
    } else if g_light_edit_head != 0 {
        g_light_edit_head = 0;
        g_light_edit_prev_len = 0;
    }
    // 2. Process any full-chunk dirty light requests
    var chunk_done: i32 = 0;
    while w.dirty_light.len > 0 && chunk_done < max_chunks {
        if use_time_budget && (did_work || chunk_done > 0) && (clock_ns() - t_start) >= budget_ns {
            break;
        }
        let item = w.dirty_light.pop();
        if relight_chunk_3x3(w, item.dim, item.cx, item.cz) {
            push_relit_unique(w, item.dim, item.cx, item.cz);
        }
        chunk_done++;
        processed++;
    }
    return processed;
}

fn process_dirty_light(w: World&, max_chunks: i32) -> i32 {
    return process_dirty_light_budgeted(w, max_chunks, 0);
}
