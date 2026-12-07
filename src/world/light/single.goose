// Standalone single-chunk 3D skylight and blocklight propagation.
//
// Public invariants:
// - Operates strictly within `[0..15]` X/Z and `[MIN_Y..MAX_Y]` Y; clears reusable `g_sky_q`/`g_blk_q` before each pass.
// - Downward sky=15 propagation through opacity-0 blocks incurs 0 attenuation; all other steps incur `>= 1`.
namespace light;

import std;
import gameplay.blocks;
import world.chunk;
import world.light.core;

// Single-chunk 3D skylight (column pass + horizontal/upward BFS into caves/overhangs).
fn compute_skylight(c: chunk::Chunk&) {
    g_sky_q.clear();
    var max_surface: i32 = chunk::MIN_Y;
    for i in 256 {
        let h = c.heightmap[i] as i32;
        if h > max_surface { max_surface = h; }
    }
    var seed_top = if max_surface + 1 < chunk::MAX_Y { max_surface + 1 } else { chunk::MAX_Y };
    // Cover non-uniform / attenuating sections even when `heightmap` is stale after `set_block`.
    var hs: i32 = chunk::SECTIONS - 1;
    while hs >= 0 {
        let uni, ublk = chunk::is_section_uniform_block(c, hs);
        if !uni || blocks::light_opacity(ublk) > 0 {
            let sec_top = chunk::MIN_Y + hs * 16 + 15;
            if sec_top > seed_top && (chunk::is_heightmap_dirty(c) || hs > ((seed_top - chunk::MIN_Y) >> 4)) {
                seed_top = if sec_top < chunk::MAX_Y { sec_top } else { chunk::MAX_Y };
            }
            break;
        }
        hs--;
    }

    for lz in 16 {
        for lx in 16 {
            var sky: i32 = 15;
            var y = chunk::MAX_Y;
            while y >= chunk::MIN_Y {
                let idx = chunk::block_index(lx as i32, y, lz as i32);
                let op = blocks::light_opacity(chunk::get_block_idx(c, idx)) as i32;
                if op >= 15 {
                    sky = 0;
                } else if op > 0 {
                    sky -= op;
                    if sky < 0 { sky = 0; }
                } else if sky > 0 && sky < 15 {
                    sky -= 1;
                }
                chunk::set_sky_light_idx(c, idx, sky as u8);
                if sky > 1 && y <= seed_top {
                    g_sky_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: sky as u8 });
                }
                y--;
            }
        }
    }

    var head: i64 = 0;
    while head < g_sky_q.len {
        let cur = g_sky_q[head];
        head++;
        if cur.level <= 1 { continue; }
        let cx_i = cur.x as i32;
        let cy_i = cur.y as i32;
        let cz_i = cur.z as i32;
        if chunk::get_sky_light_idx(c, chunk::block_index(cx_i, cy_i, cz_i)) > cur.level { continue; }
        for d in 6 {
            let nx = cx_i + DX6[d];
            let ny = cy_i + DY6[d];
            let nz = cz_i + DZ6[d];
            if !chunk::in_bounds(nx, ny, nz) { continue; }
            let nidx = chunk::block_index(nx, ny, nz);
            let op = blocks::light_opacity(chunk::get_block_idx(c, nidx));
            if op >= 15 { continue; }
            let loss = if d == 3 && cur.level == 15 && op == 0 { 0 as u8 } else { step_loss(op) };
            if cur.level <= loss { continue; }
            let next_lvl = cur.level - loss;
            if chunk::get_sky_light_idx(c, nidx) < next_lvl {
                chunk::set_sky_light_idx(c, nidx, next_lvl);
                g_sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
            }
        }
    }
}

fn compute_blocklight(c: chunk::Chunk&) {
    g_blk_q.clear();
    chunk::clear_block_light(c);
    for s in chunk::SECTIONS {
        let uni, ublk = chunk::is_section_uniform_block(c, s);
        if uni && blocks::light_emission(ublk) == 0 { continue; }
        let base_y = chunk::MIN_Y + s * 16;
        for dy in 16 {
            let y = base_y + (dy as i32);
            for lz in 16 {
                for lx in 16 {
                    let idx = chunk::block_index(lx as i32, y, lz as i32);
                    let em = blocks::light_emission(chunk::get_block_idx(c, idx));
                    if em > 0 {
                        chunk::set_block_light_idx(c, idx, em);
                        g_blk_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: em });
                    }
                }
            }
        }
    }

    var head: i64 = 0;
    while head < g_blk_q.len {
        let cur = g_blk_q[head];
        head++;
        if cur.level <= 1 { continue; }
        let cx_i = cur.x as i32;
        let cy_i = cur.y as i32;
        let cz_i = cur.z as i32;
        if chunk::get_block_light_idx(c, chunk::block_index(cx_i, cy_i, cz_i)) > cur.level { continue; }
        for d in 6 {
            let nx = cx_i + DX6[d];
            let ny = cy_i + DY6[d];
            let nz = cz_i + DZ6[d];
            if !chunk::in_bounds(nx, ny, nz) { continue; }
            let nidx = chunk::block_index(nx, ny, nz);
            let op = blocks::light_opacity(chunk::get_block_idx(c, nidx));
            if op >= 15 { continue; }
            let loss = step_loss(op);
            if cur.level <= loss { continue; }
            let next_lvl = cur.level - loss;
            if chunk::get_block_light_idx(c, nidx) < next_lvl {
                chunk::set_block_light_idx(c, nidx, next_lvl);
                g_blk_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
            }
        }
    }
}

fn recompute_all(c: chunk::Chunk&) {
    if c.dim == 0 {
        compute_skylight(c);
    } else {
        chunk::clear_sky_light(c);
    }
    compute_blocklight(c);
    chunk::compact_light_sections(c);
    c.light_dirty = false;
}
