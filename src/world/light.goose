// Starlight-style 3D skylight & blocklight propagation engine.
// Supports both standalone single-chunk lighting and 3x3 cross-chunk neighborhood lighting
// using the full 35,723-state blocks::light_opacity and blocks::light_emission tables.
namespace light;

import std;
import gameplay.blocks;
import world.chunk;

struct LightNode {
    x:     i16, // local to center chunk (-16..31 in 3x3 mode, 0..15 in single mode)
    y:     i16,
    z:     i16,
    level: u8,
}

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

// Single-chunk 3D skylight (column pass + horizontal/upward BFS into caves/overhangs).
fn compute_skylight(c: chunk::Chunk&) {
    var queue: LightNode[>..] = [];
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
                }
                chunk::set_sky_light_idx(c, idx, sky as u8);
                if sky > 1 && y <= c.heightmap[lz * 16 + lx] + 1 {
                    queue.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: sky as u8 });
                }
                y--;
            }
        }
    }

    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    var head: i64 = 0;
    while head < queue.len {
        let cur = queue[head];
        head++;
        if cur.level <= 1 { continue; }
        let cx_i = cur.x as i32;
        let cy_i = cur.y as i32;
        let cz_i = cur.z as i32;
        if chunk::get_sky_light_idx(c, chunk::block_index(cx_i, cy_i, cz_i)) > cur.level { continue; }
        for d in 6 {
            let nx = cx_i + dx6[d];
            let ny = cy_i + dy6[d];
            let nz = cz_i + dz6[d];
            if !chunk::in_bounds(nx, ny, nz) { continue; }
            let nidx = chunk::block_index(nx, ny, nz);
            let op = blocks::light_opacity(chunk::get_block_idx(c, nidx));
            if op >= 15 { continue; }
            let loss = if d == 3 && cur.level == 15 && op == 0 { 0 as u8 } else { step_loss(op) };
            if cur.level <= loss { continue; }
            let next_lvl = cur.level - loss;
            if chunk::get_sky_light_idx(c, nidx) < next_lvl {
                chunk::set_sky_light_idx(c, nidx, next_lvl);
                queue.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
            }
        }
    }
}

fn compute_blocklight(c: chunk::Chunk&) {
    var queue: LightNode[>..] = [];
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
                        queue.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: em });
                    }
                }
            }
        }
    }

    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    var head: i64 = 0;
    while head < queue.len {
        let cur = queue[head];
        head++;
        if cur.level <= 1 { continue; }
        let cx_i = cur.x as i32;
        let cy_i = cur.y as i32;
        let cz_i = cur.z as i32;
        if chunk::get_block_light_idx(c, chunk::block_index(cx_i, cy_i, cz_i)) > cur.level { continue; }
        for d in 6 {
            let nx = cx_i + dx6[d];
            let ny = cy_i + dy6[d];
            let nz = cz_i + dz6[d];
            if !chunk::in_bounds(nx, ny, nz) { continue; }
            let nidx = chunk::block_index(nx, ny, nz);
            let op = blocks::light_opacity(chunk::get_block_idx(c, nidx));
            if op >= 15 { continue; }
            let loss = step_loss(op);
            if cur.level <= loss { continue; }
            let next_lvl = cur.level - loss;
            if chunk::get_block_light_idx(c, nidx) < next_lvl {
                chunk::set_block_light_idx(c, nidx, next_lvl);
                queue.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
            }
        }
    }
}

fn recompute_all(c: chunk::Chunk&) {
    compute_skylight(c);
    compute_blocklight(c);
    chunk::compact_light_sections(c);
    c.light_dirty = false;
}

// Helper for 3x3 neighborhood coordinate mapping: local (-16..31) -> (grid_slot 0..8, lx 0..15, lz 0..15).
fn nb_resolve(grid: i64[9], rx: i32, rz: i32) -> i64, i32, i32 {
    if rx < -16 || rx >= 32 || rz < -16 || rz >= 32 { return -1, 0, 0; }
    let gx: i32 = if rx < 0 { 0 } else if rx < 16 { 1 } else { 2 };
    let gz: i32 = if rz < 0 { 0 } else if rz < 16 { 1 } else { 2 };
    let ci = grid[gx * 3 + gz];
    if ci < 0 { return -1, 0, 0; }
    let lx = rx - (gx - 1) * 16;
    let lz = rz - (gz - 1) * 16;
    return ci, lx, lz;
}

// Starlight-style 3x3 cross-chunk 3D lighting for center chunk `grid[4]`.
// Returns true if center chunk's sky or block light changed.
fn recompute_3x3(chunks: chunk::Chunk[>..]&, grid: i64[9], has_skylight: bool) -> bool {
    let center_idx = grid[4];
    if center_idx < 0 { return false; }

    let before_fp = light_fingerprint(chunks[center_idx]);

    // 1. Skylight pass
    var sky_q: LightNode[>..] = [];
    if !has_skylight {
        chunk::clear_sky_light(chunks[center_idx]);
    } else {
        // Direct vertical skylight pass on center chunk
        var max_surface: i32 = chunk::MIN_Y;
        for lz in 16 {
            for lx in 16 {
                let h = chunks[center_idx].heightmap[lz * 16 + lx] as i32;
                if h > max_surface { max_surface = h; }
                var sky: i32 = 15;
                var y = chunk::MAX_Y;
                while y >= chunk::MIN_Y {
                    let idx = chunk::block_index(lx as i32, y, lz as i32);
                    let op = blocks::light_opacity(chunk::get_block_idx(chunks[center_idx], idx)) as i32;
                    if op >= 15 {
                        sky = 0;
                    } else if op > 0 {
                        sky -= op;
                        if sky < 0 { sky = 0; }
                    }
                    chunk::set_sky_light_idx(chunks[center_idx], idx, sky as u8);
                    if sky > 1 && y <= h + 1 {
                        sky_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: sky as u8 });
                    }
                    y--;
                }
            }
        }
        // Seed skylight from the 4 cardinal neighbor borders into center chunk
        let scan_top = if max_surface + 2 < chunk::MAX_Y { max_surface + 2 } else { chunk::MAX_Y };
        // West neighbor (gx=0, gz=1 -> grid[1]), border x=-1 (lx=15)
        if grid[1] >= 0 {
            let ni = grid[1];
            var y = chunk::MIN_Y;
            while y <= scan_top {
                for lz in 16 {
                    let sl = chunk::get_sky_light_idx(chunks[ni], chunk::block_index(15, y, lz as i32));
                    if sl > 1 { sky_q.push(LightNode { x: -1, y: y as i16, z: lz as i16, level: sl }); }
                }
                y++;
            }
        }
        // East neighbor (gx=2, gz=1 -> grid[7]), border x=16 (lx=0)
        if grid[7] >= 0 {
            let ni = grid[7];
            var y = chunk::MIN_Y;
            while y <= scan_top {
                for lz in 16 {
                    let sl = chunk::get_sky_light_idx(chunks[ni], chunk::block_index(0, y, lz as i32));
                    if sl > 1 { sky_q.push(LightNode { x: 16, y: y as i16, z: lz as i16, level: sl }); }
                }
                y++;
            }
        }
        // North neighbor (gx=1, gz=0 -> grid[3]), border z=-1 (lz=15)
        if grid[3] >= 0 {
            let ni = grid[3];
            var y = chunk::MIN_Y;
            while y <= scan_top {
                for lx in 16 {
                    let sl = chunk::get_sky_light_idx(chunks[ni], chunk::block_index(lx as i32, y, 15));
                    if sl > 1 { sky_q.push(LightNode { x: lx as i16, y: y as i16, z: -1, level: sl }); }
                }
                y++;
            }
        }
        // South neighbor (gx=1, gz=2 -> grid[5]), border z=16 (lz=0)
        if grid[5] >= 0 {
            let ni = grid[5];
            var y = chunk::MIN_Y;
            while y <= scan_top {
                for lx in 16 {
                    let sl = chunk::get_sky_light_idx(chunks[ni], chunk::block_index(lx as i32, y, 0));
                    if sl > 1 { sky_q.push(LightNode { x: lx as i16, y: y as i16, z: 16, level: sl }); }
                }
                y++;
            }
        }

        let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
        let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
        let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
        var head: i64 = 0;
        while head < sky_q.len {
            let cur = sky_q[head];
            head++;
            if cur.level <= 1 { continue; }
            for d in 6 {
                let nx = cur.x + dx6[d];
                let ny = cur.y + dy6[d];
                let nz = cur.z + dz6[d];
                if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
                let nci, nlx, nlz = nb_resolve(grid, nx, nz);
                if nci < 0 { continue; }
                let nidx = chunk::block_index(nlx, ny, nlz);
                let op = blocks::light_opacity(chunk::get_block_idx(chunks[nci], nidx));
                if op >= 15 { continue; }
                let loss = if d == 3 && cur.level == 15 && op == 0 { 0 as u8 } else { step_loss(op) };
                if cur.level <= loss { continue; }
                let next_lvl = cur.level - loss;
                if chunk::get_sky_light_idx(chunks[nci], nidx) < next_lvl {
                    chunk::set_sky_light_idx(chunks[nci], nidx, next_lvl);
                    sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
                }
            }
        }
    }

    // 2. Blocklight pass across 3x3
    var blk_q: LightNode[>..] = [];
    chunk::clear_block_light(chunks[center_idx]);

    // Seed emitters in center chunk (skip uniform non-emitting sections)
    for s in chunk::SECTIONS {
        let uni, ublk = chunk::is_section_uniform_block(chunks[center_idx], s);
        if uni && blocks::light_emission(ublk) == 0 { continue; }
        let base_y = chunk::MIN_Y + s * 16;
        for dy in 16 {
            let y = base_y + (dy as i32);
            for lz in 16 {
                for lx in 16 {
                    let idx = chunk::block_index(lx as i32, y, lz as i32);
                    let em = blocks::light_emission(chunk::get_block_idx(chunks[center_idx], idx));
                    if em > 0 {
                        chunk::set_block_light_idx(chunks[center_idx], idx, em);
                        blk_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: em });
                    }
                }
            }
        }
    }
    // Seed existing blocklight from 4 cardinal neighbor borders into center chunk
    if grid[1] >= 0 {
        let ni = grid[1];
        for y_off in chunk::HEIGHT {
            let y = chunk::MIN_Y + y_off;
            for lz in 16 {
                let bl = chunk::get_block_light_idx(chunks[ni], chunk::block_index(15, y, lz as i32));
                if bl > 1 { blk_q.push(LightNode { x: -1, y: y as i16, z: lz as i16, level: bl }); }
            }
        }
    }
    if grid[7] >= 0 {
        let ni = grid[7];
        for y_off in chunk::HEIGHT {
            let y = chunk::MIN_Y + y_off;
            for lz in 16 {
                let bl = chunk::get_block_light_idx(chunks[ni], chunk::block_index(0, y, lz as i32));
                if bl > 1 { blk_q.push(LightNode { x: 16, y: y as i16, z: lz as i16, level: bl }); }
            }
        }
    }
    if grid[3] >= 0 {
        let ni = grid[3];
        for y_off in chunk::HEIGHT {
            let y = chunk::MIN_Y + y_off;
            for lx in 16 {
                let bl = chunk::get_block_light_idx(chunks[ni], chunk::block_index(lx as i32, y, 15));
                if bl > 1 { blk_q.push(LightNode { x: lx as i16, y: y as i16, z: -1, level: bl }); }
            }
        }
    }
    if grid[5] >= 0 {
        let ni = grid[5];
        for y_off in chunk::HEIGHT {
            let y = chunk::MIN_Y + y_off;
            for lx in 16 {
                let bl = chunk::get_block_light_idx(chunks[ni], chunk::block_index(lx as i32, y, 0));
                if bl > 1 { blk_q.push(LightNode { x: lx as i16, y: y as i16, z: 16, level: bl }); }
            }
        }
    }

    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    var bhead: i64 = 0;
    while bhead < blk_q.len {
        let cur = blk_q[bhead];
        bhead++;
        if cur.level <= 1 { continue; }
        for d in 6 {
            let nx = cur.x + dx6[d];
            let ny = cur.y + dy6[d];
            let nz = cur.z + dz6[d];
            if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
            let nci, nlx, nlz = nb_resolve(grid, nx, nz);
            if nci < 0 { continue; }
            let nidx = chunk::block_index(nlx, ny, nlz);
            let op = blocks::light_opacity(chunk::get_block_idx(chunks[nci], nidx));
            if op >= 15 { continue; }
            let loss = step_loss(op);
            if cur.level <= loss { continue; }
            let next_lvl = cur.level - loss;
            if chunk::get_block_light_idx(chunks[nci], nidx) < next_lvl {
                chunk::set_block_light_idx(chunks[nci], nidx, next_lvl);
                blk_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
            }
        }
    }

    chunk::compact_light_sections(chunks[center_idx]);
    chunks[center_idx].light_dirty = false;
    return light_fingerprint(chunks[center_idx]) != before_fp;
}
