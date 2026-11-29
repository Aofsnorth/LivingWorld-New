// Starlight-style lighting core types, reusable BFS scratch queues, fingerprinting, and 3x3 resolution.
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

fn step_loss(opacity: u8) -> u8 {
    return if opacity < 1 { 1 } else { opacity };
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
                j += 4;
            }
        }
    }
    return h;
}

// Helper for 3x3 neighborhood coordinate mapping: local (-16..31) -> (grid_slot 0..8, chunk_idx, lx 0..15, lz 0..15).
fn nb_resolve_slot(grid: i64[9], rx: i32, rz: i32) -> i32, i64, i32, i32 {
    if rx < -16 || rx >= 32 || rz < -16 || rz >= 32 { return -1, -1, 0, 0; }
    let gx: i32 = if rx < 0 { 0 } else if rx < 16 { 1 } else { 2 };
    let gz: i32 = if rz < 0 { 0 } else if rz < 16 { 1 } else { 2 };
    let slot = gx * 3 + gz;
    let ci = grid[slot];
    if ci < 0 { return -1, -1, 0, 0; }
    let lx = rx - (gx - 1) * 16;
    let lz = rz - (gz - 1) * 16;
    return slot, ci, lx, lz;
}

fn nb_resolve(grid: i64[9], rx: i32, rz: i32) -> i64, i32, i32 {
    let _, ci, lx, lz = nb_resolve_slot(grid, rx, rz);
    return ci, lx, lz;
}
