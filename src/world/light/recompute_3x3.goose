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

// Seed darkness BFS into a cardinal neighbor border for skylight cells that previously depended on center.
fn seed_border_sky_darkness(
    cs:             chunk::Chunk[:],
    center_idx:     i64,
    nb_idx:         i64,
    nb_slot:        i32,
    border_top:     i32,
    border_top_sec: i32,
    c_fixed:        i32,
    n_fixed:        i32,
    nb_rel:         i16,
    vary_z:         bool,
    mutated_nb:     u16&,
) {
    for s in (border_top_sec + 1) {
        let c_uni, c_sky = chunk::is_section_uniform_sky(cs[center_idx], s);
        if c_uni && c_sky <= 1 { continue; }
        let n_uni, n_sky = chunk::is_section_uniform_sky(cs[nb_idx], s);
        if n_uni && (n_sky == 0 || (c_uni && n_sky >= c_sky)) { continue; }
        let sec_base_y = chunk::MIN_Y + s * 16;
        let max_dy = if sec_base_y + 15 <= border_top { 16 } else { (border_top - sec_base_y) + 1 };
        for dy in max_dy {
            let y = sec_base_y + dy;
            for k in 16 {
                let clx = if vary_z { c_fixed } else { k as i32 };
                let clz = if vary_z { k as i32 } else { c_fixed };
                let old_c = chunk::get_sky_light_idx(cs[center_idx], chunk::block_index(clx, y, clz));
                if old_c <= 1 { continue; }
                let nlx = if vary_z { n_fixed } else { k as i32 };
                let nlz = if vary_z { k as i32 } else { n_fixed };
                let nidx = chunk::block_index(nlx, y, nlz);
                let nb_l = chunk::get_sky_light_idx(cs[nb_idx], nidx);
                if nb_l > 0 && nb_l < old_c {
                    chunk::set_sky_light_idx(cs[nb_idx], nidx, 0);
                    mutated_nb |= (1 as u16) << (nb_slot as u16);
                    let rx: i16 = if vary_z { nb_rel } else { k as i16 };
                    let rz: i16 = if vary_z { k as i16 } else { nb_rel };
                    g_rem_q.push(LightNode { x: rx, y: y as i16, z: rz, level: nb_l });
                    if y == chunk::MAX_Y {
                        let top_op = blocks::light_opacity(chunk::get_block_idx(cs[nb_idx], nidx));
                        if top_op < 15 {
                            g_emit_q.push(LightNode { x: rx, y: y as i16, z: rz, level: 15 - top_op });
                        }
                    }
                }
            }
        }
    }
}

// Seed darkness BFS into a cardinal neighbor border for blocklight cells that previously depended on center.
fn seed_border_block_darkness(
    cs:         chunk::Chunk[:],
    center_idx: i64,
    nb_idx:     i64,
    nb_slot:    i32,
    c_fixed:    i32,
    n_fixed:    i32,
    nb_rel:     i16,
    vary_z:     bool,
    mutated_nb: u16&,
) {
    for s in chunk::SECTIONS {
        let c_uni, c_uv = chunk::is_section_uniform_light(cs[center_idx], s);
        let c_bl = c_uv & 0x0F;
        if c_uni && c_bl <= 1 { continue; }
        let n_uni, n_uv = chunk::is_section_uniform_light(cs[nb_idx], s);
        let n_bl = n_uv & 0x0F;
        if n_uni && (n_bl == 0 || (c_uni && n_bl >= c_bl)) { continue; }
        let base_y = chunk::MIN_Y + s * 16;
        for dy in 16 {
            let y = base_y + (dy as i32);
            for k in 16 {
                let clx = if vary_z { c_fixed } else { k as i32 };
                let clz = if vary_z { k as i32 } else { c_fixed };
                let old_c = chunk::get_block_light_idx(cs[center_idx], chunk::block_index(clx, y, clz));
                if old_c <= 1 { continue; }
                let nlx = if vary_z { n_fixed } else { k as i32 };
                let nlz = if vary_z { k as i32 } else { n_fixed };
                let nidx = chunk::block_index(nlx, y, nlz);
                let nb_l = chunk::get_block_light_idx(cs[nb_idx], nidx);
                if nb_l > 0 && nb_l < old_c {
                    chunk::set_block_light_idx(cs[nb_idx], nidx, 0);
                    mutated_nb |= (1 as u16) << (nb_slot as u16);
                    let rx: i16 = if vary_z { nb_rel } else { k as i16 };
                    let rz: i16 = if vary_z { k as i16 } else { nb_rel };
                    g_rem_q.push(LightNode { x: rx, y: y as i16, z: rz, level: nb_l });
                    let nem = blocks::light_emission(chunk::get_block_idx(cs[nb_idx], nidx));
                    if nem > 0 {
                        g_emit_q.push(LightNode { x: rx, y: y as i16, z: rz, level: nem });
                    }
                }
            }
        }
    }
}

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
        let has_w = ni_w >= 0 && ni_w < cs.len && cs[ni_w].dim == center_dim;
        let has_e = ni_e >= 0 && ni_e < cs.len && cs[ni_e].dim == center_dim;
        let has_n = ni_n >= 0 && ni_n < cs.len && cs[ni_n].dim == center_dim;
        let has_s = ni_s >= 0 && ni_s < cs.len && cs[ni_s].dim == center_dim;

        // Find highest section containing any light-attenuating block in center or non-15 skylight
        // in cardinal neighbors so pure-air sky sections above geometry are filled to sky=15 in O(1)
        // while stale heightmaps never truncate skylight BFS seeding.
        var highest_op_sec: i32 = -1;
        var hs:             i32 = chunk::SECTIONS - 1;
        while hs >= 0 {
            let uni, ublk = chunk::is_section_uniform_block(cs[center_idx], hs);
            if !uni || blocks::light_opacity(ublk) > 0 {
                highest_op_sec = hs;
                break;
            }
            if has_w {
                let suni, usky = chunk::is_section_uniform_sky(cs[ni_w], hs);
                if !suni || usky < 15 { highest_op_sec = hs; break; }
            }
            if has_e {
                let suni, usky = chunk::is_section_uniform_sky(cs[ni_e], hs);
                if !suni || usky < 15 { highest_op_sec = hs; break; }
            }
            if has_n {
                let suni, usky = chunk::is_section_uniform_sky(cs[ni_n], hs);
                if !suni || usky < 15 { highest_op_sec = hs; break; }
            }
            if has_s {
                let suni, usky = chunk::is_section_uniform_sky(cs[ni_s], hs);
                if !suni || usky < 15 { highest_op_sec = hs; break; }
            }
            hs--;
        }
        let col_start_sec = if highest_op_sec > scan_top_sec { highest_op_sec } else { scan_top_sec };
        let col_start_y = chunk::MIN_Y + col_start_sec * 16 + 15;
        let any_hm_dirty = chunk::is_heightmap_dirty(cs[center_idx])
            || (has_w && chunk::is_heightmap_dirty(cs[ni_w]))
            || (has_e && chunk::is_heightmap_dirty(cs[ni_e]))
            || (has_n && chunk::is_heightmap_dirty(cs[ni_n]))
            || (has_s && chunk::is_heightmap_dirty(cs[ni_s]));
        let border_top = if col_start_sec > scan_top_sec || any_hm_dirty { col_start_y } else { scan_top };
        let border_top_sec = (border_top - chunk::MIN_Y) >> 4;

        // Clear stale skylight in neighboring chunks that previously depended on center chunk's borders
        // before clearing center and seeding surviving neighbor skylight back in (prevents ghost skylight).
        g_rem_q.clear();
        g_emit_q.clear();
        if has_w { seed_border_sky_darkness(cs, center_idx, ni_w, 1, border_top, border_top_sec, 0, 15, -1, true, mutated_nb); }
        if has_e { seed_border_sky_darkness(cs, center_idx, ni_e, 7, border_top, border_top_sec, 15, 0, 16, true, mutated_nb); }
        if has_n { seed_border_sky_darkness(cs, center_idx, ni_n, 3, border_top, border_top_sec, 0, 15, -1, false, mutated_nb); }
        if has_s { seed_border_sky_darkness(cs, center_idx, ni_s, 5, border_top, border_top_sec, 15, 0, 16, false, mutated_nb); }
        var srhead: i64 = 0;
        while srhead < g_rem_q.len {
            let cur = g_rem_q[srhead];
            srhead++;
            if cur.level == 0 { continue; }
            for d in 6 {
                let nx = cur.x + DX6[d];
                let ny = cur.y + DY6[d];
                let nz = cur.z + DZ6[d];
                if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
                let slot, nci, nlx, nlz = nb_resolve_slot(grid, nx, nz);
                if nci < 0 || nci >= cs.len || nci == center_idx || cs[nci].dim != center_dim { continue; }
                let nidx = chunk::block_index(nlx, ny, nlz);
                let nl = chunk::get_sky_light_idx(cs[nci], nidx);
                if nl == 0 { continue; }
                if nl < cur.level {
                    chunk::set_sky_light_idx(cs[nci], nidx, 0);
                    mutated_nb |= (1 as u16) << (slot as u16);
                    g_rem_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                    if ny == chunk::MAX_Y {
                        let top_op = blocks::light_opacity(chunk::get_block_idx(cs[nci], nidx));
                        if top_op < 15 {
                            g_emit_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: 15 - top_op });
                        }
                    }
                } else {
                    g_sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                }
            }
        }
        for emn in g_emit_q {
            let slot, nci, nlx, nlz = nb_resolve_slot(grid, emn.x, emn.z);
            if nci >= 0 && nci < cs.len && cs[nci].dim == center_dim {
                let nidx = chunk::block_index(nlx, emn.y, nlz);
                if chunk::try_raise_sky_light_idx(cs[nci], nidx, emn.level) && nci != center_idx {
                    mutated_nb |= (1 as u16) << (slot as u16);
                }
                if emn.level > 1 {
                    g_sky_q.push(emn);
                }
            }
        }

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
        for lz in 16 {
            for lx in 16 {
                let col_i = lz * 16 + lx;
                let bot = col_lit_bot[col_i];
                if bot > col_start_y { continue; }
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
                let seed_top = if max_adj_non15 < col_start_y { max_adj_non15 } else { col_start_y };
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
                    while by <= border_top {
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
        if has_w {
            for s in (border_top_sec + 1) {
                let uni, usky = chunk::is_section_uniform_sky(cs[ni_w], s);
                if uni && usky <= 1 { continue; }
                let sec_base_y = chunk::MIN_Y + s * 16;
                let max_dy = if sec_base_y + 15 <= border_top { 16 } else { (border_top - sec_base_y) + 1 };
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
        if has_e {
            for s in (border_top_sec + 1) {
                let uni, usky = chunk::is_section_uniform_sky(cs[ni_e], s);
                if uni && usky <= 1 { continue; }
                let sec_base_y = chunk::MIN_Y + s * 16;
                let max_dy = if sec_base_y + 15 <= border_top { 16 } else { (border_top - sec_base_y) + 1 };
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
        if has_n {
            for s in (border_top_sec + 1) {
                let uni, usky = chunk::is_section_uniform_sky(cs[ni_n], s);
                if uni && usky <= 1 { continue; }
                let sec_base_y = chunk::MIN_Y + s * 16;
                let max_dy = if sec_base_y + 15 <= border_top { 16 } else { (border_top - sec_base_y) + 1 };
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
        if has_s {
            for s in (border_top_sec + 1) {
                let uni, usky = chunk::is_section_uniform_sky(cs[ni_s], s);
                if uni && usky <= 1 { continue; }
                let sec_base_y = chunk::MIN_Y + s * 16;
                let max_dy = if sec_base_y + 15 <= border_top { 16 } else { (border_top - sec_base_y) + 1 };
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
            let cci, clx, clz = nb_resolve(grid, cur.x, cur.z);
            if cci < 0 || cci >= cs.len || cs[cci].dim != center_dim { continue; }
            if chunk::get_sky_light_idx(cs[cci], chunk::block_index(clx, cur.y, clz)) != cur.level { continue; }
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
    g_rem_q.clear();
    g_emit_q.clear();

    // Clear stale blocklight in neighboring chunks that previously depended on center chunk's borders
    // before clearing center and seeding surviving neighbor blocklight back in (prevents ghost blocklight).
    let bi_w = grid[1];
    let has_bw = bi_w >= 0 && bi_w < cs.len && cs[bi_w].dim == center_dim;
    let bi_e = grid[7];
    let has_be = bi_e >= 0 && bi_e < cs.len && cs[bi_e].dim == center_dim;
    let bi_n = grid[3];
    let has_bn = bi_n >= 0 && bi_n < cs.len && cs[bi_n].dim == center_dim;
    let bi_s = grid[5];
    let has_bs = bi_s >= 0 && bi_s < cs.len && cs[bi_s].dim == center_dim;

    if has_bw { seed_border_block_darkness(cs, center_idx, bi_w, 1, 0, 15, -1, true, mutated_nb); }
    if has_be { seed_border_block_darkness(cs, center_idx, bi_e, 7, 15, 0, 16, true, mutated_nb); }
    if has_bn { seed_border_block_darkness(cs, center_idx, bi_n, 3, 0, 15, -1, false, mutated_nb); }
    if has_bs { seed_border_block_darkness(cs, center_idx, bi_s, 5, 15, 0, 16, false, mutated_nb); }

    var brhead: i64 = 0;
    while brhead < g_rem_q.len {
        let cur = g_rem_q[brhead];
        brhead++;
        if cur.level == 0 { continue; }
        for d in 6 {
            let nx = cur.x + DX6[d];
            let ny = cur.y + DY6[d];
            let nz = cur.z + DZ6[d];
            if ny < chunk::MIN_Y || ny > chunk::MAX_Y { continue; }
            let slot, nci, nlx, nlz = nb_resolve_slot(grid, nx, nz);
            if nci < 0 || nci >= cs.len || nci == center_idx || cs[nci].dim != center_dim { continue; }
            let nidx = chunk::block_index(nlx, ny, nlz);
            let nl = chunk::get_block_light_idx(cs[nci], nidx);
            if nl == 0 { continue; }
            if nl < cur.level {
                chunk::set_block_light_idx(cs[nci], nidx, 0);
                mutated_nb |= (1 as u16) << (slot as u16);
                g_rem_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                let nem = blocks::light_emission(chunk::get_block_idx(cs[nci], nidx));
                if nem > 0 {
                    g_emit_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nem });
                }
            } else {
                g_blk_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
            }
        }
    }
    for emn in g_emit_q {
        let slot, nci, nlx, nlz = nb_resolve_slot(grid, emn.x, emn.z);
        if nci >= 0 && nci < cs.len && cs[nci].dim == center_dim {
            let nidx = chunk::block_index(nlx, emn.y, nlz);
            if chunk::try_raise_block_light_idx(cs[nci], nidx, emn.level) && nci != center_idx {
                mutated_nb |= (1 as u16) << (slot as u16);
            }
            if emn.level > 1 {
                g_blk_q.push(emn);
            }
        }
    }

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
    if has_bw {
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
    if has_be {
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
    if has_bn {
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
    if has_bs {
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
        let cci, clx, clz = nb_resolve(grid, cur.x, cur.z);
        if cci < 0 || cci >= cs.len || cs[cci].dim != center_dim { continue; }
        if chunk::get_block_light_idx(cs[cci], chunk::block_index(clx, cur.y, clz)) != cur.level { continue; }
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
