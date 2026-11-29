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

// Shared 6-neighbor direction offsets (avoids per-call stack array init in BFS hot paths).
const DX6: i32[6] = [1, -1, 0, 0, 0, 0];
const DY6: i32[6] = [0, 0, 1, -1, 0, 0];
const DZ6: i32[6] = [0, 0, 0, 0, 1, -1];

fn step_loss(opacity: u8) -> u8 {
    return if opacity < 1 { 1 } else { opacity };
}

fn light_fingerprint(c: chunk::Chunk&) -> u64 {
    var h: u64 = 14695981039346656037;
    let prime: u64 = 1099511628211;
    for s in chunk::SECTIONS {
        let tag = c.light_secs[s];
        if tag < 0 {
            let uv = chunk::decode_uniform_light(tag) as u64;
            h = (h ^ uv ^ ((s as u64) << 8)) * prime;
        } else {
            var j: i64 = 0;
            while j < 4096 {
                let v: u64 = chunk::get_light_sec_at(tag, j);
                h = (h ^ v) * prime;
                j += 4;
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
