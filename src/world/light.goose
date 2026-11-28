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

// Single-chunk 3D skylight (column pass + horizontal/upward BFS into caves/overhangs).
fn compute_skylight(c: chunk::Chunk&) {
    g_sky_q.clear();
    var max_surface: i32 = chunk::MIN_Y;
    for i in 256 {
        let h = c.heightmap[i] as i32;
        if h > max_surface { max_surface = h; }
    }
    let seed_top = if max_surface + 1 < chunk::MAX_Y { max_surface + 1 } else { chunk::MAX_Y };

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
                if sky > 1 && y <= seed_top {
                    g_sky_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: sky as u8 });
                }
                y--;
            }
        }
    }

    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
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

    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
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
                g_blk_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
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

// Starlight-style 3x3 cross-chunk 3D lighting for center chunk `grid[4]`.
// Returns true if center chunk's sky or block light changed.
fn recompute_3x3(chunks: chunk::Chunk[>..]&, grid: i64[9], has_skylight: bool) -> bool {
    let center_idx = grid[4];
    if center_idx < 0 { return false; }

    let before_fp = light_fingerprint(chunks[center_idx]);

    // 1. Skylight pass
    g_sky_q.clear();
    if !has_skylight {
        chunk::clear_sky_light(chunks[center_idx]);
    } else {
        // Compute max_surface across center chunk + cardinal neighbor borders so overhangs always receive horizontal sky light.
        var max_surface: i32 = chunk::MIN_Y;
        for i in 256 {
            let h = chunks[center_idx].heightmap[i] as i32;
            if h > max_surface { max_surface = h; }
        }
        if grid[1] >= 0 {
            let ni = grid[1];
            for lz in 16 {
                let h = chunks[ni].heightmap[lz * 16 + 15] as i32;
                if h > max_surface { max_surface = h; }
            }
        }
        if grid[7] >= 0 {
            let ni = grid[7];
            for lz in 16 {
                let h = chunks[ni].heightmap[lz * 16 + 0] as i32;
                if h > max_surface { max_surface = h; }
            }
        }
        if grid[3] >= 0 {
            let ni = grid[3];
            for lx in 16 {
                let h = chunks[ni].heightmap[15 * 16 + lx] as i32;
                if h > max_surface { max_surface = h; }
            }
        }
        if grid[5] >= 0 {
            let ni = grid[5];
            for lx in 16 {
                let h = chunks[ni].heightmap[0 * 16 + lx] as i32;
                if h > max_surface { max_surface = h; }
            }
        }
        let scan_top = if max_surface + 2 < chunk::MAX_Y { max_surface + 2 } else { chunk::MAX_Y };

        // Direct vertical skylight pass on center chunk
        for lz in 16 {
            for lx in 16 {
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
                    if sky > 1 && y <= scan_top {
                        g_sky_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: sky as u8 });
                    }
                    y--;
                }
            }
        }
        // Seed skylight from the 4 cardinal neighbor borders into center chunk
        // West neighbor (gx=0, gz=1 -> grid[1]), border x=-1 (lx=15)
        if grid[1] >= 0 {
            let ni = grid[1];
            var y = chunk::MIN_Y;
            while y <= scan_top {
                for lz in 16 {
                    let sl = chunk::get_sky_light_idx(chunks[ni], chunk::block_index(15, y, lz as i32));
                    if sl > 1 { g_sky_q.push(LightNode { x: -1, y: y as i16, z: lz as i16, level: sl }); }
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
                    if sl > 1 { g_sky_q.push(LightNode { x: 16, y: y as i16, z: lz as i16, level: sl }); }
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
                    if sl > 1 { g_sky_q.push(LightNode { x: lx as i16, y: y as i16, z: -1, level: sl }); }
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
                    if sl > 1 { g_sky_q.push(LightNode { x: lx as i16, y: y as i16, z: 16, level: sl }); }
                }
                y++;
            }
        }

        let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
        let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
        let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
        var head: i64 = 0;
        while head < g_sky_q.len {
            let cur = g_sky_q[head];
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
                    g_sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
                }
            }
        }
    }

    // 2. Blocklight pass across 3x3
    g_blk_q.clear();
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
                        g_blk_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: em });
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
                if bl > 1 { g_blk_q.push(LightNode { x: -1, y: y as i16, z: lz as i16, level: bl }); }
            }
        }
    }
    if grid[7] >= 0 {
        let ni = grid[7];
        for y_off in chunk::HEIGHT {
            let y = chunk::MIN_Y + y_off;
            for lz in 16 {
                let bl = chunk::get_block_light_idx(chunks[ni], chunk::block_index(0, y, lz as i32));
                if bl > 1 { g_blk_q.push(LightNode { x: 16, y: y as i16, z: lz as i16, level: bl }); }
            }
        }
    }
    if grid[3] >= 0 {
        let ni = grid[3];
        for y_off in chunk::HEIGHT {
            let y = chunk::MIN_Y + y_off;
            for lx in 16 {
                let bl = chunk::get_block_light_idx(chunks[ni], chunk::block_index(lx as i32, y, 15));
                if bl > 1 { g_blk_q.push(LightNode { x: lx as i16, y: y as i16, z: -1, level: bl }); }
            }
        }
    }
    if grid[5] >= 0 {
        let ni = grid[5];
        for y_off in chunk::HEIGHT {
            let y = chunk::MIN_Y + y_off;
            for lx in 16 {
                let bl = chunk::get_block_light_idx(chunks[ni], chunk::block_index(lx as i32, y, 0));
                if bl > 1 { g_blk_q.push(LightNode { x: lx as i16, y: y as i16, z: 16, level: bl }); }
            }
        }
    }

    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    var bhead: i64 = 0;
    while bhead < g_blk_q.len {
        let cur = g_blk_q[bhead];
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
                g_blk_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
            }
        }
    }

    chunk::compact_light_sections(chunks[center_idx]);
    chunks[center_idx].light_dirty = false;
    return light_fingerprint(chunks[center_idx]) != before_fp;
}

// Incremental cross-chunk Darkness-BFS + Propagation-BFS relight for a single block change at
// local (lx, y, lz) in center chunk `grid[4]`. Eliminates ghost light across chunk borders.
// Sets bit `slot` (0..8) in `touched_mask` for every chunk whose light changed.
fn relight_block_change_3x3(
    chunks:       chunk::Chunk[>..]&,
    grid:         i64[9],
    lx:           i32,
    y:            i32,
    lz:           i32,
    old_state:    u16,
    new_state:    u16,
    has_skylight: bool,
    touched_mask: u16&,
) -> bool {
    touched_mask = 0;
    let center_idx = grid[4];
    if center_idx < 0 || !chunk::in_bounds(lx, y, lz) { return false; }

    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];

    let cidx = chunk::block_index(lx, y, lz);
    let old_op = blocks::light_opacity(old_state);
    let new_op = blocks::light_opacity(new_state);
    let new_em = blocks::light_emission(new_state);

    // 1. Blocklight darkness-BFS + re-propagation across 3x3
    g_rem_q.clear();
    g_blk_q.clear();
    g_emit_q.clear();

    let old_bl = chunk::get_block_light_idx(chunks[center_idx], cidx);
    if old_bl > 0 && (new_em < old_bl || new_op > old_op) {
        chunk::set_block_light_idx(chunks[center_idx], cidx, 0);
        touched_mask |= (1 as u16) << 4;
        g_rem_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: old_bl });

        var rhead: i64 = 0;
        while rhead < g_rem_q.len {
            let cur = g_rem_q[rhead];
            rhead++;
            if cur.level == 0 { continue; }
            for d in 6 {
                let nx = cur.x + dx6[d];
                let ny = cur.y + dy6[d];
                let nz = cur.z + dz6[d];
                if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
                let slot, nci, nlx, nlz = nb_resolve_slot(grid, nx, nz);
                if nci < 0 { continue; }
                let nidx = chunk::block_index(nlx, ny, nlz);
                let nl = chunk::get_block_light_idx(chunks[nci], nidx);
                if nl == 0 { continue; }
                if nl < cur.level {
                    chunk::set_block_light_idx(chunks[nci], nidx, 0);
                    touched_mask |= (1 as u16) << (slot as u16);
                    g_rem_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                    let nem = blocks::light_emission(chunk::get_block_idx(chunks[nci], nidx));
                    if nem > 0 {
                        g_emit_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nem });
                    }
                } else {
                    g_blk_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                }
            }
        }
    }

    // Re-seed any surviving emitters inside the cleared region
    for emn in g_emit_q {
        let slot, nci, nlx, nlz = nb_resolve_slot(grid, emn.x, emn.z);
        if nci >= 0 {
            let nidx = chunk::block_index(nlx, emn.y, nlz);
            if chunk::get_block_light_idx(chunks[nci], nidx) < emn.level {
                chunk::set_block_light_idx(chunks[nci], nidx, emn.level);
                touched_mask |= (1 as u16) << (slot as u16);
            }
            g_blk_q.push(emn);
        }
    }

    if new_em > 0 {
        if chunk::get_block_light_idx(chunks[center_idx], cidx) < new_em {
            chunk::set_block_light_idx(chunks[center_idx], cidx, new_em);
            touched_mask |= (1 as u16) << 4;
        }
        g_blk_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: new_em });
    }

    // If cell became more transparent (or stayed non-opaque), seed from its 6 neighbors
    if new_op < 15 {
        for d in 6 {
            let nx = lx + dx6[d];
            let ny = y + dy6[d];
            let nz = lz + dz6[d];
            if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
            let nci, nlx, nlz = nb_resolve(grid, nx, nz);
            if nci < 0 { continue; }
            let nl = chunk::get_block_light_idx(chunks[nci], chunk::block_index(nlx, ny, nlz));
            if nl > 1 {
                g_blk_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
            }
        }
    }

    var bhead: i64 = 0;
    while bhead < g_blk_q.len {
        let cur = g_blk_q[bhead];
        bhead++;
        if cur.level <= 1 { continue; }
        for d in 6 {
            let nx = cur.x + dx6[d];
            let ny = cur.y + dy6[d];
            let nz = cur.z + dz6[d];
            if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
            let slot, nci, nlx, nlz = nb_resolve_slot(grid, nx, nz);
            if nci < 0 { continue; }
            let nidx = chunk::block_index(nlx, ny, nlz);
            let op = blocks::light_opacity(chunk::get_block_idx(chunks[nci], nidx));
            if op >= 15 { continue; }
            let loss = step_loss(op);
            if cur.level <= loss { continue; }
            let next_lvl = cur.level - loss;
            if chunk::get_block_light_idx(chunks[nci], nidx) < next_lvl {
                chunk::set_block_light_idx(chunks[nci], nidx, next_lvl);
                touched_mask |= (1 as u16) << (slot as u16);
                g_blk_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
            }
        }
    }

    // 2. Skylight darkness-BFS + re-propagation across 3x3 (Overworld only)
    if has_skylight && old_op != new_op {
        g_rem_q.clear();
        g_sky_q.clear();

        let old_sl = chunk::get_sky_light_idx(chunks[center_idx], cidx);
        let above_sl: u8 = if y >= chunk::MAX_Y {
            15
        } else {
            chunk::get_sky_light_idx(chunks[center_idx], chunk::block_index(lx, y + 1, lz))
        };

        if new_op > old_op {
            // Opacity increased: remove skylight starting at (lx, y, lz) and propagating darkness.
            if old_sl > 0 {
                chunk::set_sky_light_idx(chunks[center_idx], cidx, 0);
                touched_mask |= (1 as u16) << 4;
                g_rem_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: old_sl });

                var srhead: i64 = 0;
                while srhead < g_rem_q.len {
                    let cur = g_rem_q[srhead];
                    srhead++;
                    if cur.level == 0 { continue; }
                    for d in 6 {
                        let nx = cur.x + dx6[d];
                        let ny = cur.y + dy6[d];
                        let nz = cur.z + dz6[d];
                        if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
                        let slot, nci, nlx, nlz = nb_resolve_slot(grid, nx, nz);
                        if nci < 0 { continue; }
                        let nidx = chunk::block_index(nlx, ny, nlz);
                        let nl = chunk::get_sky_light_idx(chunks[nci], nidx);
                        if nl == 0 { continue; }
                        // Direct sunlight column (level 15 moving downward) also clears level 15 below.
                        let should_clear = (nl < cur.level) || (d == 3 && cur.level == 15 && nl == 15);
                        if should_clear {
                            chunk::set_sky_light_idx(chunks[nci], nidx, 0);
                            touched_mask |= (1 as u16) << (slot as u16);
                            g_rem_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                        } else {
                            g_sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                        }
                    }
                }
            }
            // If new block is semi-transparent (e.g. leaves/water), re-seed from above & neighbors
            if new_op < 15 {
                if above_sl > new_op {
                    let filtered = above_sl - new_op;
                    chunk::set_sky_light_idx(chunks[center_idx], cidx, filtered);
                    touched_mask |= (1 as u16) << 4;
                    g_sky_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: filtered });
                }
                for d in 6 {
                    let nx = lx + dx6[d];
                    let ny = y + dy6[d];
                    let nz = lz + dz6[d];
                    if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
                    let nci, nlx, nlz = nb_resolve(grid, nx, nz);
                    if nci < 0 { continue; }
                    let nl = chunk::get_sky_light_idx(chunks[nci], chunk::block_index(nlx, ny, nlz));
                    if nl > 1 {
                        g_sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                    }
                }
            }
        } else {
            // Opacity decreased (e.g. breaking a roof block): restore direct skylight column + flood from neighbors.
            if above_sl == 15 && new_op == 0 {
                var cy = y;
                while cy >= chunk::MIN_Y {
                    let idx_col = chunk::block_index(lx, cy, lz);
                    let col_op = blocks::light_opacity(chunk::get_block_idx(chunks[center_idx], idx_col));
                    if col_op > 0 { break; }
                    if chunk::get_sky_light_idx(chunks[center_idx], idx_col) < 15 {
                        chunk::set_sky_light_idx(chunks[center_idx], idx_col, 15);
                        touched_mask |= (1 as u16) << 4;
                    }
                    g_sky_q.push(LightNode { x: lx as i16, y: cy as i16, z: lz as i16, level: 15 });
                    cy--;
                }
            } else if above_sl > new_op && new_op < 15 {
                let filtered = above_sl - step_loss(new_op);
                if chunk::get_sky_light_idx(chunks[center_idx], cidx) < filtered {
                    chunk::set_sky_light_idx(chunks[center_idx], cidx, filtered);
                    touched_mask |= (1 as u16) << 4;
                }
                g_sky_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: filtered });
            }
            for d in 6 {
                let nx = lx + dx6[d];
                let ny = y + dy6[d];
                let nz = lz + dz6[d];
                if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
                let nci, nlx, nlz = nb_resolve(grid, nx, nz);
                if nci < 0 { continue; }
                let nl = chunk::get_sky_light_idx(chunks[nci], chunk::block_index(nlx, ny, nlz));
                if nl > 1 {
                    g_sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                }
            }
        }

        var shead: i64 = 0;
        while shead < g_sky_q.len {
            let cur = g_sky_q[shead];
            shead++;
            if cur.level <= 1 { continue; }
            for d in 6 {
                let nx = cur.x + dx6[d];
                let ny = cur.y + dy6[d];
                let nz = cur.z + dz6[d];
                if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
                let slot, nci, nlx, nlz = nb_resolve_slot(grid, nx, nz);
                if nci < 0 { continue; }
                let nidx = chunk::block_index(nlx, ny, nlz);
                let op = blocks::light_opacity(chunk::get_block_idx(chunks[nci], nidx));
                if op >= 15 { continue; }
                let loss = if d == 3 && cur.level == 15 && op == 0 { 0 as u8 } else { step_loss(op) };
                if cur.level <= loss { continue; }
                let next_lvl = cur.level - loss;
                if chunk::get_sky_light_idx(chunks[nci], nidx) < next_lvl {
                    chunk::set_sky_light_idx(chunks[nci], nidx, next_lvl);
                    touched_mask |= (1 as u16) << (slot as u16);
                    g_sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
                }
            }
        }
    }

    // Compact any touched chunk light sections
    for s in 9 {
        if (touched_mask & ((1 as u16) << (s as u16))) != 0 && grid[s] >= 0 {
            chunk::compact_light_sections(chunks[grid[s]]);
            chunks[grid[s]].light_dirty = false;
        }
    }
    chunks[center_idx].light_dirty = false;
    return touched_mask != 0;
}
