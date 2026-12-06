// Starlight-style 3x3 cross-chunk full skylight and blocklight recomputation.
//
// Public invariants:
// - Bounds-checks `grid[4]` and all 8 neighbor slots against `chunks.len`; clears reusable BFS queues before each pass.
// - Pure-air sections above `col_start_sec` are filled to uniform `sky=15` in O(1); returns true iff `light_fingerprint` changed.
namespace light;

import std;
import gameplay.blocks;
import world.chunk;
import world.light.core;

// Starlight-style 3x3 cross-chunk 3D lighting for center chunk `grid[4]`.
// Returns true if center chunk's sky or block light changed.
fn recompute_3x3(chunks: chunk::Chunk[>..]&, grid: i64[9], has_skylight: bool) -> bool {
    let cs: chunk::Chunk[:] = chunks;
    let center_idx = grid[4];
    if center_idx < 0 || center_idx >= cs.len { return false; }
    let center_dim = cs[center_idx].dim;
    var mutated_nb: u16 = 0;

    let before_fp = light_fingerprint(cs[center_idx]);

    // 1. Skylight pass
    g_sky_q.clear();
    if !has_skylight {
        chunk::clear_sky_light(cs[center_idx]);
    } else {
        // Compute max_surface across center chunk + cardinal neighbor borders so overhangs always receive horizontal sky light.
        var max_surface: i32 = chunk::MIN_Y;
        for i in 256 {
            let h = cs[center_idx].heightmap[i] as i32;
            if h > max_surface { max_surface = h; }
        }
        let ni_w = grid[1];
        if ni_w >= 0 && ni_w < cs.len && cs[ni_w].dim == center_dim {
            for lz in 16 {
                let h = cs[ni_w].heightmap[lz * 16 + 15] as i32;
                if h > max_surface { max_surface = h; }
            }
        }
        let ni_e = grid[7];
        if ni_e >= 0 && ni_e < cs.len && cs[ni_e].dim == center_dim {
            for lz in 16 {
                let h = cs[ni_e].heightmap[lz * 16 + 0] as i32;
                if h > max_surface { max_surface = h; }
            }
        }
        let ni_n = grid[3];
        if ni_n >= 0 && ni_n < cs.len && cs[ni_n].dim == center_dim {
            for lx in 16 {
                let h = cs[ni_n].heightmap[15 * 16 + lx] as i32;
                if h > max_surface { max_surface = h; }
            }
        }
        let ni_s = grid[5];
        if ni_s >= 0 && ni_s < cs.len && cs[ni_s].dim == center_dim {
            for lx in 16 {
                let h = cs[ni_s].heightmap[0 * 16 + lx] as i32;
                if h > max_surface { max_surface = h; }
            }
        }
        let scan_top = if max_surface + 2 < chunk::MAX_Y { max_surface + 2 } else { chunk::MAX_Y };
        let scan_top_sec = (scan_top - chunk::MIN_Y) >> 4;

        // Find highest section containing any light-attenuating block so pure-air sky sections
        // above both geometry and scan_top are filled to sky=15 in O(1).
        var highest_op_sec: i32 = -1;
        var hs:             i32 = chunk::SECTIONS - 1;
        while hs >= 0 {
            let uni, ublk = chunk::is_section_uniform_block(cs[center_idx], hs);
            if !uni || blocks::light_opacity(ublk) > 0 {
                highest_op_sec = hs;
                break;
            }
            hs--;
        }
        let col_start_sec = if highest_op_sec > scan_top_sec { highest_op_sec } else { scan_top_sec };
        for s in chunk::SECTIONS {
            if s > col_start_sec {
                chunk::set_section_sky_light(cs[center_idx], s, 15);
            } else {
                chunk::set_section_sky_light(cs[center_idx], s, 0);
            }
        }

        // Direct vertical skylight pass on center chunk: starts at top of col_start_sec and breaks at sky==0.
        // Track per-column lowest sky==15 and sky>1 heights so BFS seeding skips fully open-sky interior cells.
        var col_sky15_bot: i32[256] = [321; 256];
        var col_lit_bot:   i32[256] = [321; 256];
        let col_start_y = chunk::MIN_Y + col_start_sec * 16 + 15;
        for lz in 16 {
            for lx in 16 {
                let col_i = lz * 16 + lx;
                var sky: i32 = 15;
                var y = col_start_y;
                var idx = chunk::block_index(lx as i32, col_start_y, lz as i32);
                while y >= chunk::MIN_Y {
                    let op = blocks::light_opacity(chunk::get_block_idx(cs[center_idx], idx)) as i32;
                    if op >= 15 {
                        break;
                    } else if op > 0 {
                        sky -= op;
                        if sky <= 0 { break; }
                    } else if sky < 15 {
                        sky -= 1;
                        if sky <= 0 { break; }
                    }
                    chunk::set_sky_light_idx(cs[center_idx], idx, sky as u8);
                    if sky == 15 {
                        col_sky15_bot[col_i] = y;
                    }
                    if sky > 1 {
                        col_lit_bot[col_i] = y;
                    }
                    y--;
                    idx -= 256;
                }
            }
        }
        // Seed only exposure-edge / non-15 skylight cells into BFS: a sky==15 cell whose 4 horizontal
        // neighbors all already have sky>=14 (or sky==15 in-chunk) can never raise any neighbor.
        let has_w = ni_w >= 0 && ni_w < cs.len && cs[ni_w].dim == center_dim;
        let has_e = ni_e >= 0 && ni_e < cs.len && cs[ni_e].dim == center_dim;
        let has_n = ni_n >= 0 && ni_n < cs.len && cs[ni_n].dim == center_dim;
        let has_s = ni_s >= 0 && ni_s < cs.len && cs[ni_s].dim == center_dim;
        for lz in 16 {
            for lx in 16 {
                let col_i = lz * 16 + lx;
                let bot = col_lit_bot[col_i];
                if bot > scan_top { continue; }
                let self_sky15_bot = col_sky15_bot[col_i];
                var max_adj_non15: i32 = self_sky15_bot - 1;
                if lx > 0 {
                    let nb = col_sky15_bot[col_i - 1] - 1;
                    if nb > max_adj_non15 { max_adj_non15 = nb; }
                }
                if lx < 15 {
                    let nb = col_sky15_bot[col_i + 1] - 1;
                    if nb > max_adj_non15 { max_adj_non15 = nb; }
                }
                if lz > 0 {
                    let nb = col_sky15_bot[col_i - 16] - 1;
                    if nb > max_adj_non15 { max_adj_non15 = nb; }
                }
                if lz < 15 {
                    let nb = col_sky15_bot[col_i + 16] - 1;
                    if nb > max_adj_non15 { max_adj_non15 = nb; }
                }
                let seed_top = if max_adj_non15 < scan_top { max_adj_non15 } else { scan_top };
                var y = seed_top;
                while y >= bot {
                    let sl = if y >= self_sky15_bot {
                        15 as u8
                    } else {
                        chunk::get_sky_light_idx(cs[center_idx], chunk::block_index(lx as i32, y, lz as i32))
                    };
                    if sl > 1 {
                        g_sky_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: sl });
                    }
                    y--;
                }
                let check_w = lx == 0 && has_w;
                let check_e = lx == 15 && has_e;
                let check_n = lz == 0 && has_n;
                let check_s = lz == 15 && has_s;
                if check_w || check_e || check_n || check_s {
                    var by = if seed_top + 1 > bot { seed_top + 1 } else { bot };
                    while by <= scan_top {
                        var need = false;
                        if check_w && chunk::get_sky_light_idx(cs[ni_w], chunk::block_index(15, by, lz as i32)) < 14 {
                            need = true;
                        }
                        if !need && check_e && chunk::get_sky_light_idx(cs[ni_e], chunk::block_index(0, by, lz as i32)) < 14 {
                            need = true;
                        }
                        if !need && check_n && chunk::get_sky_light_idx(cs[ni_n], chunk::block_index(lx as i32, by, 15)) < 14 {
                            need = true;
                        }
                        if !need && check_s && chunk::get_sky_light_idx(cs[ni_s], chunk::block_index(lx as i32, by, 0)) < 14 {
                            need = true;
                        }
                        if need {
                            g_sky_q.push(LightNode { x: lx as i16, y: by as i16, z: lz as i16, level: 15 });
                        }
                        by++;
                    }
                }
            }
        }
        // Seed skylight from the 4 cardinal neighbor borders into center chunk (skip uniform dark sections)
        // West neighbor (gx=0, gz=1 -> grid[1]), border x=-1 (lx=15)
        if ni_w >= 0 && ni_w < cs.len && cs[ni_w].dim == center_dim {
            for s in (scan_top_sec + 1) {
                let uni, uv = chunk::is_section_uniform_light(cs[ni_w], s);
                if uni && ((uv >> 4) & 0x0F) <= 1 { continue; }
                let sec_base_y = chunk::MIN_Y + s * 16;
                let max_dy = if sec_base_y + 15 <= scan_top { 16 } else { (scan_top - sec_base_y) + 1 };
                for dy in max_dy {
                    let y = sec_base_y + dy;
                    for lz in 16 {
                        let sl = chunk::get_sky_light_idx(cs[ni_w], chunk::block_index(15, y, lz as i32));
                        if sl > 1 { g_sky_q.push(LightNode { x: -1, y: y as i16, z: lz as i16, level: sl }); }
                    }
                }
            }
        }
        // East neighbor (gx=2, gz=1 -> grid[7]), border x=16 (lx=0)
        if ni_e >= 0 && ni_e < cs.len && cs[ni_e].dim == center_dim {
            for s in (scan_top_sec + 1) {
                let uni, uv = chunk::is_section_uniform_light(cs[ni_e], s);
                if uni && ((uv >> 4) & 0x0F) <= 1 { continue; }
                let sec_base_y = chunk::MIN_Y + s * 16;
                let max_dy = if sec_base_y + 15 <= scan_top { 16 } else { (scan_top - sec_base_y) + 1 };
                for dy in max_dy {
                    let y = sec_base_y + dy;
                    for lz in 16 {
                        let sl = chunk::get_sky_light_idx(cs[ni_e], chunk::block_index(0, y, lz as i32));
                        if sl > 1 { g_sky_q.push(LightNode { x: 16, y: y as i16, z: lz as i16, level: sl }); }
                    }
                }
            }
        }
        // North neighbor (gx=1, gz=0 -> grid[3]), border z=-1 (lz=15)
        if ni_n >= 0 && ni_n < cs.len && cs[ni_n].dim == center_dim {
            for s in (scan_top_sec + 1) {
                let uni, uv = chunk::is_section_uniform_light(cs[ni_n], s);
                if uni && ((uv >> 4) & 0x0F) <= 1 { continue; }
                let sec_base_y = chunk::MIN_Y + s * 16;
                let max_dy = if sec_base_y + 15 <= scan_top { 16 } else { (scan_top - sec_base_y) + 1 };
                for dy in max_dy {
                    let y = sec_base_y + dy;
                    for lx in 16 {
                        let sl = chunk::get_sky_light_idx(cs[ni_n], chunk::block_index(lx as i32, y, 15));
                        if sl > 1 { g_sky_q.push(LightNode { x: lx as i16, y: y as i16, z: -1, level: sl }); }
                    }
                }
            }
        }
        // South neighbor (gx=1, gz=2 -> grid[5]), border z=16 (lz=0)
        if ni_s >= 0 && ni_s < cs.len && cs[ni_s].dim == center_dim {
            for s in (scan_top_sec + 1) {
                let uni, uv = chunk::is_section_uniform_light(cs[ni_s], s);
                if uni && ((uv >> 4) & 0x0F) <= 1 { continue; }
                let sec_base_y = chunk::MIN_Y + s * 16;
                let max_dy = if sec_base_y + 15 <= scan_top { 16 } else { (scan_top - sec_base_y) + 1 };
                for dy in max_dy {
                    let y = sec_base_y + dy;
                    for lx in 16 {
                        let sl = chunk::get_sky_light_idx(cs[ni_s], chunk::block_index(lx as i32, y, 0));
                        if sl > 1 { g_sky_q.push(LightNode { x: lx as i16, y: y as i16, z: 16, level: sl }); }
                    }
                }
            }
        }

        var head: i64 = 0;
        while head < g_sky_q.len {
            let cur = g_sky_q[head];
            head++;
            if cur.level <= 1 { continue; }
            for d in 6 {
                let nx = cur.x + DX6[d];
                let ny = cur.y + DY6[d];
                let nz = cur.z + DZ6[d];
                if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
                let slot, nci, nlx, nlz = nb_resolve_slot(grid, nx, nz);
                if nci < 0 || nci >= cs.len || cs[nci].dim != center_dim { continue; }
                let nidx = chunk::block_index(nlx, ny, nlz);
                let op = blocks::light_opacity(chunk::get_block_idx(cs[nci], nidx));
                if op >= 15 { continue; }
                let loss = if d == 3 && cur.level == 15 && op == 0 { 0 as u8 } else { step_loss(op) };
                if cur.level <= loss { continue; }
                let next_lvl = cur.level - loss;
                if chunk::try_raise_sky_light_idx(cs[nci], nidx, next_lvl) {
                    if nci != center_idx {
                        mutated_nb |= (1 as u16) << (slot as u16);
                    }
                    if next_lvl > 1 {
                        g_sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
                    }
                }
            }
        }
    }

    // 2. Blocklight pass across 3x3
    g_blk_q.clear();
    chunk::clear_block_light(cs[center_idx]);

    // Seed emitters in center chunk (skip uniform non-emitting sections; direct section scan for dense)
    for s in chunk::SECTIONS {
        let uni, ublk = chunk::is_section_uniform_block(cs[center_idx], s);
        let base_y = chunk::MIN_Y + s * 16;
        let sec_base = (s as i64) * 4096;
        if uni {
            let em = blocks::light_emission(ublk);
            if em == 0 { continue; }
            for j in 4096 {
                chunk::set_block_light_idx(cs[center_idx], sec_base + j, em);
                let dy = ((j >> 8) & 15) as i32;
                let lz = ((j >> 4) & 15) as i32;
                let lx = (j & 15) as i32;
                g_blk_q.push(LightNode { x: lx as i16, y: (base_y + dy) as i16, z: lz as i16, level: em });
            }
        } else {
            for j in 4096 {
                let em = blocks::light_emission(chunk::get_section_block_at(cs[center_idx], s, j));
                if em > 0 {
                    chunk::set_block_light_idx(cs[center_idx], sec_base + j, em);
                    let dy = ((j >> 8) & 15) as i32;
                    let lz = ((j >> 4) & 15) as i32;
                    let lx = (j & 15) as i32;
                    g_blk_q.push(LightNode { x: lx as i16, y: (base_y + dy) as i16, z: lz as i16, level: em });
                }
            }
        }
    }
    // Seed existing blocklight from 4 cardinal neighbor borders into center chunk (skip uniform dark sections)
    let bi_w = grid[1];
    if bi_w >= 0 && bi_w < cs.len && cs[bi_w].dim == center_dim {
        for s in chunk::SECTIONS {
            let uni, uv = chunk::is_section_uniform_light(cs[bi_w], s);
            if uni && (uv & 0x0F) <= 1 { continue; }
            let base_y = chunk::MIN_Y + s * 16;
            for dy in 16 {
                let y = base_y + (dy as i32);
                for lz in 16 {
                    let bl = chunk::get_block_light_idx(cs[bi_w], chunk::block_index(15, y, lz as i32));
                    if bl > 1 { g_blk_q.push(LightNode { x: -1, y: y as i16, z: lz as i16, level: bl }); }
                }
            }
        }
    }
    let bi_e = grid[7];
    if bi_e >= 0 && bi_e < cs.len && cs[bi_e].dim == center_dim {
        for s in chunk::SECTIONS {
            let uni, uv = chunk::is_section_uniform_light(cs[bi_e], s);
            if uni && (uv & 0x0F) <= 1 { continue; }
            let base_y = chunk::MIN_Y + s * 16;
            for dy in 16 {
                let y = base_y + (dy as i32);
                for lz in 16 {
                    let bl = chunk::get_block_light_idx(cs[bi_e], chunk::block_index(0, y, lz as i32));
                    if bl > 1 { g_blk_q.push(LightNode { x: 16, y: y as i16, z: lz as i16, level: bl }); }
                }
            }
        }
    }
    let bi_n = grid[3];
    if bi_n >= 0 && bi_n < cs.len && cs[bi_n].dim == center_dim {
        for s in chunk::SECTIONS {
            let uni, uv = chunk::is_section_uniform_light(cs[bi_n], s);
            if uni && (uv & 0x0F) <= 1 { continue; }
            let base_y = chunk::MIN_Y + s * 16;
            for dy in 16 {
                let y = base_y + (dy as i32);
                for lx in 16 {
                    let bl = chunk::get_block_light_idx(cs[bi_n], chunk::block_index(lx as i32, y, 15));
                    if bl > 1 { g_blk_q.push(LightNode { x: lx as i16, y: y as i16, z: -1, level: bl }); }
                }
            }
        }
    }
    let bi_s = grid[5];
    if bi_s >= 0 && bi_s < cs.len && cs[bi_s].dim == center_dim {
        for s in chunk::SECTIONS {
            let uni, uv = chunk::is_section_uniform_light(cs[bi_s], s);
            if uni && (uv & 0x0F) <= 1 { continue; }
            let base_y = chunk::MIN_Y + s * 16;
            for dy in 16 {
                let y = base_y + (dy as i32);
                for lx in 16 {
                    let bl = chunk::get_block_light_idx(cs[bi_s], chunk::block_index(lx as i32, y, 0));
                    if bl > 1 { g_blk_q.push(LightNode { x: lx as i16, y: y as i16, z: 16, level: bl }); }
                }
            }
        }
    }

    var bhead: i64 = 0;
    while bhead < g_blk_q.len {
        let cur = g_blk_q[bhead];
        bhead++;
        if cur.level <= 1 { continue; }
        for d in 6 {
            let nx = cur.x + DX6[d];
            let ny = cur.y + DY6[d];
            let nz = cur.z + DZ6[d];
            if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
            let slot, nci, nlx, nlz = nb_resolve_slot(grid, nx, nz);
            if nci < 0 || nci >= cs.len || cs[nci].dim != center_dim { continue; }
            let nidx = chunk::block_index(nlx, ny, nlz);
            let op = blocks::light_opacity(chunk::get_block_idx(cs[nci], nidx));
            if op >= 15 { continue; }
            let loss = step_loss(op);
            if cur.level <= loss { continue; }
            let next_lvl = cur.level - loss;
            if chunk::try_raise_block_light_idx(cs[nci], nidx, next_lvl) {
                if nci != center_idx {
                    mutated_nb |= (1 as u16) << (slot as u16);
                }
                if next_lvl > 1 {
                    g_blk_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
                }
            }
        }
    }

    if mutated_nb != 0 {
        for s in 9 {
            if s == 4 { continue; }
            if (mutated_nb & ((1 as u16) << (s as u16))) == 0 { continue; }
            let gidx = grid[s];
            if gidx >= 0 && gidx < cs.len && gidx != center_idx && cs[gidx].dim == center_dim {
                chunk::compact_light_sections(cs[gidx]);
                cs[gidx].light_dirty = true;
            }
        }
    }
    chunk::compact_light_sections(cs[center_idx]);
    cs[center_idx].light_dirty = false;
    return light_fingerprint(cs[center_idx]) != before_fp;
}
