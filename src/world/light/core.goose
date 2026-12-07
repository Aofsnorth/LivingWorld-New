// Starlight-style lighting core types, reusable BFS scratch queues, fingerprinting, and 3x3 resolution.
//
// Public invariants:
// - Global BFS scratch queues (`g_sky_q`, `g_blk_q`, `g_rem_q`, `g_emit_q`) are reused via `clear()` on every pass
//   for allocation-free hot-path relighting (single-threaded simulation invariant).
// - Light levels are bounded to `[0..15]`; `step_loss` always returns `>= 1`; `DX6`/`DY6`/`DZ6` follow `DIR_EAST..DIR_NORTH`.
namespace light;

import std;
import world.chunk;

struct LightNode {
    x:     i16, // local to center chunk (-16..31 in 3x3 mode, 0..15 in single mode)
    y:     i16,
    z:     i16,
    level: u8,
}

// Reusable scratch queues for allocation-free BFS lighting hot paths.
var g_sky_q:  LightNode[>..<] = [];
var g_blk_q:  LightNode[>..<] = [];
var g_rem_q:  LightNode[>..<] = [];
var g_emit_q: LightNode[>..<] = [];

// Shared 6-neighbor direction offsets (avoids per-call stack array init in BFS hot paths).
const DX6: i32[6] = [1, -1, 0, 0, 0, 0];
const DY6: i32[6] = [0, 0, 1, -1, 0, 0];
const DZ6: i32[6] = [0, 0, 0, 0, 1, -1];

// Direction indices matching DX6/DY6/DZ6: 0=+X(East), 1=-X(West), 2=+Y(Up), 3=-Y(Down), 4=+Z(South), 5=-Z(North).
const DIR_EAST:  i32 = 0;
const DIR_WEST:  i32 = 1;
const DIR_UP:    i32 = 2;
const DIR_DOWN:  i32 = 3;
const DIR_SOUTH: i32 = 4;
const DIR_NORTH: i32 = 5;

fn step_loss(opacity: u8) -> u8 {
    return if opacity < 1 { 1 } else { opacity };
}

// Verifies cross-chunk border block & sky light remain within [0..15] across all 4 horizontal neighbors.
fn verify_border_pair(a_chunk: chunk::Chunk&, b_chunk: chunk::Chunk&, ax: i32, az: i32, bx: i32, bz: i32, vary_z: bool) -> bool {
    for s in chunk::SECTIONS {
        let base_y = chunk::MIN_Y + s * 16;
        for dy in 16 {
            let y = base_y + (dy as i32);
            for k in 16 {
                let lx_a = if vary_z { ax } else { k as i32 };
                let lz_a = if vary_z { k as i32 } else { az };
                let lx_b = if vary_z { bx } else { k as i32 };
                let lz_b = if vary_z { k as i32 } else { bz };
                let ia = chunk::block_index(lx_a, y, lz_a);
                let ib = chunk::block_index(lx_b, y, lz_b);
                if chunk::get_block_light_idx(a_chunk, ia) > 15 || chunk::get_block_light_idx(b_chunk, ib) > 15 { return false; }
                if chunk::get_sky_light_idx(a_chunk, ia) > 15 || chunk::get_sky_light_idx(b_chunk, ib) > 15 { return false; }
            }
        }
    }
    return true;
}

fn verify_border_integrity(chunks: chunk::Chunk[>..]&, grid: i64[9]) -> bool {
    let ci = grid[4];
    if ci < 0 || ci >= chunks.len { return true; }
    let cdim = chunks[ci].dim;
    let e = grid[7];
    if e >= 0 && e < chunks.len && chunks[e].dim == cdim && !verify_border_pair(chunks[ci], chunks[e], 15, 0, 0, 0, true) { return false; }
    let w = grid[1];
    if w >= 0 && w < chunks.len && chunks[w].dim == cdim && !verify_border_pair(chunks[ci], chunks[w], 0, 0, 15, 0, true) { return false; }
    let s = grid[5];
    if s >= 0 && s < chunks.len && chunks[s].dim == cdim && !verify_border_pair(chunks[ci], chunks[s], 0, 15, 0, 0, false) { return false; }
    let n = grid[3];
    if n >= 0 && n < chunks.len && chunks[n].dim == cdim && !verify_border_pair(chunks[ci], chunks[n], 0, 0, 0, 15, false) { return false; }
    return true;
}

fn light_fingerprint(c: chunk::Chunk&) -> u64 {
    var h: u64 = 14695981039346656037;
    let prime: u64 = 1099511628211;
    for s in chunk::SECTIONS {
        let uni, uv = chunk::is_section_uniform_light(c, s);
        if uni {
            h = (h ^ uv ^ ((s as u64) << 8)) * prime;
        } else {
            let base = (s as i64) * 4096;
            var j: i64 = 0;
            while j < 4096 {
                let v: u64 = chunk::get_light_idx(c, base + j);
                h = (h ^ v) * prime;
                j += 1;
            }
        }
    }
    return h;
}

// Helper for 3x3 neighborhood coordinate mapping: local (-16..31) -> (grid_slot 0..8, chunk_idx, lx 0..15, lz 0..15).
fn nb_resolve_slot(grid: i64[9], rx: i32, rz: i32) -> i32, i64, i32, i32 {
    if (rx | rz) >= 0 && (rx | rz) < 16 {
        let ci = grid[4];
        if ci < 0 { return -1, -1, 0, 0; }
        return 4, ci, rx, rz;
    }
    let sx = rx + 16;
    let sz = rz + 16;
    if sx < 0 || sx >= 48 || sz < 0 || sz >= 48 { return -1, -1, 0, 0; }
    let gx = sx >> 4;
    let gz = sz >> 4;
    let slot = gx * 3 + gz;
    let ci = grid[slot];
    if ci < 0 { return -1, -1, 0, 0; }
    return slot, ci, sx & 15, sz & 15;
}

fn nb_resolve(grid: i64[9], rx: i32, rz: i32) -> i64, i32, i32 {
    let _, ci, lx, lz = nb_resolve_slot(grid, rx, rz);
    return ci, lx, lz;
}
