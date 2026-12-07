// Incremental cross-chunk Darkness-BFS + Propagation-BFS relighting on single block edits.
//
// Public invariants:
// - Validates `grid[4]` and `chunk::in_bounds_dim(center_dim, lx, y, lz)` before mutating; short-circuits when
//   `old_state`/`new_state` have identical light opacity and emission.
// - Clamps blocklight and skylight BFS propagation to `[chunk::dim_min_y(center_dim)..chunk::dim_max_y(center_dim)]`.
// - Reuses cleared global BFS queues and sets bit `slot` (`0..8`) in `touched_mask` for every chunk whose light changed.
namespace light;

import std;
import gameplay.blocks;
import world.chunk;
import world.light.core;

// Hard upper bound for incremental 3x3 BFS queues (> 48 * 48 * 384 = 884,736 cells).
const MAX_LIGHT_BFS_QUEUE: i64 = 1048576;

fn clamp_light_level(v: u8) -> u8 {
    return if v > 15 { 15 } else { v };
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
    let cs: chunk::Chunk[:] = chunks;
    let center_idx = grid[4];
    if center_idx < 0 || center_idx >= cs.len { return false; }
    let center_dim = cs[center_idx].dim;
    if !chunk::in_bounds_dim(center_dim, lx, y, lz) { return false; }
    let min_y = chunk::dim_min_y(center_dim);
    let max_y = chunk::dim_max_y(center_dim);

    // Fast path: identical state or identical opacity+emission cannot alter sky or block light.
    // Preserve `light_dirty` in case a full-chunk relight is still pending.
    if old_state == new_state {
        return false;
    }
    let old_op = clamp_light_level(blocks::light_opacity(old_state));
    let new_op = clamp_light_level(blocks::light_opacity(new_state));
    let old_em = clamp_light_level(blocks::light_emission(old_state));
    let new_em = clamp_light_level(blocks::light_emission(new_state));
    if old_op == new_op && old_em == new_em {
        return false;
    }

    let cidx = chunk::block_index(lx, y, lz);

    // 1. Blocklight darkness-BFS + re-propagation across 3x3
    g_rem_q.clear();
    g_blk_q.clear();
    g_emit_q.clear();

    let old_bl = chunk::get_block_light_idx(cs[center_idx], cidx);
    if old_bl > 0 && (new_em < old_bl || new_op > old_op) {
        chunk::set_block_light_idx(cs[center_idx], cidx, 0);
        touched_mask |= (1 as u16) << 4;
        g_rem_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: old_bl });

        var rhead: i64 = 0;
        while rhead < g_rem_q.len && rhead < MAX_LIGHT_BFS_QUEUE {
            let cur = g_rem_q[rhead];
            rhead++;
            if cur.level == 0 { continue; }
            for d in 6 {
                let nx = cur.x + DX6[d];
                let ny = cur.y + DY6[d];
                let nz = cur.z + DZ6[d];
                if ny < min_y || ny > max_y { continue; }
                let slot, nci, nlx, nlz = nb_resolve_slot(grid, nx, nz);
                if nci < 0 || nci >= cs.len || cs[nci].dim != center_dim { continue; }
                let nidx = chunk::block_index(nlx, ny, nlz);
                let nl = chunk::get_block_light_idx(cs[nci], nidx);
                if nl == 0 { continue; }
                if nl < cur.level {
                    chunk::set_block_light_idx(cs[nci], nidx, 0);
                    touched_mask |= (1 as u16) << (slot as u16);
                    if g_rem_q.len < MAX_LIGHT_BFS_QUEUE {
                        g_rem_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                    }
                    let nem = clamp_light_level(blocks::light_emission(chunk::get_block_idx(cs[nci], nidx)));
                    if nem > 0 && g_emit_q.len < MAX_LIGHT_BFS_QUEUE {
                        g_emit_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nem });
                    }
                } else if nl > 1 && g_blk_q.len < MAX_LIGHT_BFS_QUEUE {
                    g_blk_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                }
            }
        }
    }

    // Re-seed any surviving emitters inside the cleared region
    for emn in g_emit_q {
        if emn.y < min_y || emn.y > max_y { continue; }
        let slot, nci, nlx, nlz = nb_resolve_slot(grid, emn.x, emn.z);
        if nci >= 0 && nci < cs.len && cs[nci].dim == center_dim {
            let nidx = chunk::block_index(nlx, emn.y, nlz);
            if chunk::try_raise_block_light_idx(cs[nci], nidx, emn.level) {
                touched_mask |= (1 as u16) << (slot as u16);
            }
            if emn.level > 1 && g_blk_q.len < MAX_LIGHT_BFS_QUEUE {
                g_blk_q.push(emn);
            }
        }
    }

    if new_em > 0 {
        if chunk::try_raise_block_light_idx(cs[center_idx], cidx, new_em) {
            touched_mask |= (1 as u16) << 4;
        }
        if new_em > 1 && g_blk_q.len < MAX_LIGHT_BFS_QUEUE {
            g_blk_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: new_em });
        }
    }

    // If cell became more transparent (or stayed non-opaque), seed from its 6 neighbors
    if new_op < 15 {
        for d in 6 {
            let nx = lx + DX6[d];
            let ny = y + DY6[d];
            let nz = lz + DZ6[d];
            if ny < min_y || ny > max_y { continue; }
            let nci, nlx, nlz = nb_resolve(grid, nx, nz);
            if nci < 0 || nci >= cs.len || cs[nci].dim != center_dim { continue; }
            let nl = chunk::get_block_light_idx(cs[nci], chunk::block_index(nlx, ny, nlz));
            if nl > 1 && g_blk_q.len < MAX_LIGHT_BFS_QUEUE {
                g_blk_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
            }
        }
    }

    var bhead: i64 = 0;
    while bhead < g_blk_q.len && bhead < MAX_LIGHT_BFS_QUEUE {
        let cur = g_blk_q[bhead];
        bhead++;
        if cur.level <= 1 || cur.y < min_y || cur.y > max_y { continue; }
        let cci, clx, clz = nb_resolve(grid, cur.x, cur.z);
        if cci < 0 || cci >= cs.len || cs[cci].dim != center_dim { continue; }
        if chunk::get_block_light_idx(cs[cci], chunk::block_index(clx, cur.y, clz)) != cur.level { continue; }
        for d in 6 {
            let nx = cur.x + DX6[d];
            let ny = cur.y + DY6[d];
            let nz = cur.z + DZ6[d];
            if ny < min_y || ny > max_y { continue; }
            let slot, nci, nlx, nlz = nb_resolve_slot(grid, nx, nz);
            if nci < 0 || nci >= cs.len || cs[nci].dim != center_dim { continue; }
            let nidx = chunk::block_index(nlx, ny, nlz);
            let op = blocks::light_opacity(chunk::get_block_idx(cs[nci], nidx));
            if op >= 15 { continue; }
            let loss = step_loss(op);
            if cur.level <= loss { continue; }
            let next_lvl = cur.level - loss;
            if chunk::try_raise_block_light_idx(cs[nci], nidx, next_lvl) {
                touched_mask |= (1 as u16) << (slot as u16);
                if next_lvl > 1 && g_blk_q.len < MAX_LIGHT_BFS_QUEUE {
                    g_blk_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
                }
            }
        }
    }

    // 2. Skylight darkness-BFS + re-propagation across 3x3 (Overworld only)
    if has_skylight && old_op != new_op {
        g_rem_q.clear();
        g_sky_q.clear();
        g_emit_q.clear();

        let old_sl = chunk::get_sky_light_idx(cs[center_idx], cidx);
        let above_sl: u8 = if y >= max_y {
            15
        } else {
            chunk::get_sky_light_idx(cs[center_idx], cidx + 256)
        };

        if new_op > old_op {
            // Opacity increased: remove skylight starting at (lx, y, lz) and propagating darkness.
            if old_sl > 0 {
                chunk::set_sky_light_idx(cs[center_idx], cidx, 0);
                touched_mask |= (1 as u16) << 4;
                g_rem_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: old_sl });

                var srhead: i64 = 0;
                while srhead < g_rem_q.len && srhead < MAX_LIGHT_BFS_QUEUE {
                    let cur = g_rem_q[srhead];
                    srhead++;
                    if cur.level == 0 { continue; }
                    for d in 6 {
                        let nx = cur.x + DX6[d];
                        let ny = cur.y + DY6[d];
                        let nz = cur.z + DZ6[d];
                        if ny < min_y || ny > max_y { continue; }
                        let slot, nci, nlx, nlz = nb_resolve_slot(grid, nx, nz);
                        if nci < 0 || nci >= cs.len || cs[nci].dim != center_dim { continue; }
                        let nidx = chunk::block_index(nlx, ny, nlz);
                        let nl = chunk::get_sky_light_idx(cs[nci], nidx);
                        if nl == 0 { continue; }
                        // Direct sunlight column (level 15 moving downward) also clears level 15 below.
                        let should_clear = (nl < cur.level) || (d == 3 && cur.level == 15 && nl == 15);
                        if should_clear {
                            chunk::set_sky_light_idx(cs[nci], nidx, 0);
                            touched_mask |= (1 as u16) << (slot as u16);
                            if g_rem_q.len < MAX_LIGHT_BFS_QUEUE {
                                g_rem_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                            }
                            // Re-seed cleared non-opaque top cells from implicit sky=15 above world top.
                            if ny == max_y {
                                let top_op = clamp_light_level(blocks::light_opacity(chunk::get_block_idx(cs[nci], nidx)));
                                if top_op < 15 && g_emit_q.len < MAX_LIGHT_BFS_QUEUE {
                                    let top_sl = 15 - top_op;
                                    g_emit_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: top_sl });
                                }
                            }
                        } else if nl > 1 && g_sky_q.len < MAX_LIGHT_BFS_QUEUE {
                            g_sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                        }
                    }
                }
            }
            // Restore implicit world-top sky sources cleared by darkness BFS.
            for emn in g_emit_q {
                if emn.y < min_y || emn.y > max_y { continue; }
                let slot, nci, nlx, nlz = nb_resolve_slot(grid, emn.x, emn.z);
                if nci >= 0 && nci < cs.len && cs[nci].dim == center_dim {
                    let nidx = chunk::block_index(nlx, emn.y, nlz);
                    if chunk::try_raise_sky_light_idx(cs[nci], nidx, emn.level) {
                        touched_mask |= (1 as u16) << (slot as u16);
                    }
                    if emn.level > 1 && g_sky_q.len < MAX_LIGHT_BFS_QUEUE {
                        g_sky_q.push(emn);
                    }
                }
            }
            // If new block is semi-transparent (e.g. leaves/water), re-seed from live skylight above & neighbors
            if new_op < 15 {
                let cur_above_sl: u8 = if y >= max_y {
                    15
                } else {
                    chunk::get_sky_light_idx(cs[center_idx], cidx + 256)
                };
                let loss = step_loss(new_op);
                if cur_above_sl > loss {
                    let filtered = cur_above_sl - loss;
                    if chunk::try_raise_sky_light_idx(cs[center_idx], cidx, filtered) {
                        touched_mask |= (1 as u16) << 4;
                    }
                    if filtered > 1 && g_sky_q.len < MAX_LIGHT_BFS_QUEUE {
                        g_sky_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: filtered });
                    }
                }
                for d in 6 {
                    let nx = lx + DX6[d];
                    let ny = y + DY6[d];
                    let nz = lz + DZ6[d];
                    if ny < min_y || ny > max_y { continue; }
                    let nci, nlx, nlz = nb_resolve(grid, nx, nz);
                    if nci < 0 || nci >= cs.len || cs[nci].dim != center_dim { continue; }
                    let nl = chunk::get_sky_light_idx(cs[nci], chunk::block_index(nlx, ny, nlz));
                    if nl > 1 && g_sky_q.len < MAX_LIGHT_BFS_QUEUE {
                        g_sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                    }
                }
            }
        } else {
            // Opacity decreased (e.g. breaking a roof block): restore direct skylight column + flood from neighbors.
            if above_sl == 15 && new_op == 0 {
                var cy = y;
                var col_idx = cidx;
                while cy >= min_y {
                    let col_op = blocks::light_opacity(chunk::get_block_idx(cs[center_idx], col_idx));
                    if col_op >= 15 { break; }
                    if col_op > 0 {
                        let filtered = 15 - step_loss(col_op);
                        if chunk::try_raise_sky_light_idx(cs[center_idx], col_idx, filtered) {
                            touched_mask |= (1 as u16) << 4;
                        }
                        if filtered > 1 && g_sky_q.len < MAX_LIGHT_BFS_QUEUE {
                            g_sky_q.push(LightNode { x: lx as i16, y: cy as i16, z: lz as i16, level: filtered });
                        }
                        break;
                    }
                    if chunk::try_raise_sky_light_idx(cs[center_idx], col_idx, 15) {
                        touched_mask |= (1 as u16) << 4;
                    }
                    if g_sky_q.len < MAX_LIGHT_BFS_QUEUE {
                        g_sky_q.push(LightNode { x: lx as i16, y: cy as i16, z: lz as i16, level: 15 });
                    }
                    cy--;
                    col_idx -= 256;
                }
            } else if new_op < 15 {
                let loss = step_loss(new_op);
                if above_sl > loss {
                    let filtered = above_sl - loss;
                    if chunk::try_raise_sky_light_idx(cs[center_idx], cidx, filtered) {
                        touched_mask |= (1 as u16) << 4;
                    }
                    if filtered > 1 && g_sky_q.len < MAX_LIGHT_BFS_QUEUE {
                        g_sky_q.push(LightNode { x: lx as i16, y: y as i16, z: lz as i16, level: filtered });
                    }
                }
            }
            for d in 6 {
                let nx = lx + DX6[d];
                let ny = y + DY6[d];
                let nz = lz + DZ6[d];
                if ny < min_y || ny > max_y { continue; }
                let nci, nlx, nlz = nb_resolve(grid, nx, nz);
                if nci < 0 || nci >= cs.len || cs[nci].dim != center_dim { continue; }
                let nl = chunk::get_sky_light_idx(cs[nci], chunk::block_index(nlx, ny, nlz));
                if nl > 1 && g_sky_q.len < MAX_LIGHT_BFS_QUEUE {
                    g_sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: nl });
                }
            }
        }

        var shead: i64 = 0;
        while shead < g_sky_q.len && shead < MAX_LIGHT_BFS_QUEUE {
            let cur = g_sky_q[shead];
            shead++;
            if cur.level <= 1 || cur.y < min_y || cur.y > max_y { continue; }
            let cci, clx, clz = nb_resolve(grid, cur.x, cur.z);
            if cci < 0 || cci >= cs.len || cs[cci].dim != center_dim { continue; }
            if chunk::get_sky_light_idx(cs[cci], chunk::block_index(clx, cur.y, clz)) != cur.level { continue; }
            for d in 6 {
                let nx = cur.x + DX6[d];
                let ny = cur.y + DY6[d];
                let nz = cur.z + DZ6[d];
                if ny < min_y || ny > max_y { continue; }
                let slot, nci, nlx, nlz = nb_resolve_slot(grid, nx, nz);
                if nci < 0 || nci >= cs.len || cs[nci].dim != center_dim { continue; }
                let nidx = chunk::block_index(nlx, ny, nlz);
                let op = blocks::light_opacity(chunk::get_block_idx(cs[nci], nidx));
                if op >= 15 { continue; }
                let loss: u8 = if d == 3 && cur.level == 15 && op == 0 { 0 } else { step_loss(op) };
                if cur.level <= loss { continue; }
                let next_lvl = cur.level - loss;
                if chunk::try_raise_sky_light_idx(cs[nci], nidx, next_lvl) {
                    touched_mask |= (1 as u16) << (slot as u16);
                    if next_lvl > 1 && g_sky_q.len < MAX_LIGHT_BFS_QUEUE {
                        g_sky_q.push(LightNode { x: nx as i16, y: ny as i16, z: nz as i16, level: next_lvl });
                    }
                }
            }
        }
    }

    // Compact any touched chunk light sections; preserve `light_dirty` so pending full relights are not cleared.
    if touched_mask != 0 {
        for s in 9 {
            let gidx = grid[s];
            if (touched_mask & ((1 as u16) << (s as u16))) != 0 && gidx >= 0 && gidx < cs.len && cs[gidx].dim == center_dim {
                chunk::compact_light_sections(cs[gidx]);
            }
        }
    }
    return touched_mask != 0;
}
