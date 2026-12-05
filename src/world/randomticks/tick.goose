// Random tick per-block execution and Overworld loaded-chunk driver.
//
// Public invariants:
// - Strictly loaded-chunk-only: `tick_block_collect_drops` and all neighbor checks use `get_block_if_loaded`.
// - Preserves exact vanilla RNG draw count/order when reusing sampled states; grass/mycelium spread requires light `>= 9`.
namespace randomticks;

import std;
import os;
import gameplay.blocks;
import world.chunk;
import world.world;
import world.fire;
import world.randomticks.helpers;
import world.randomticks.grass;
import world.randomticks.growth;

import world.randomticks.tick_helpers;

var g_rt_unused_drops: LeafDrop[>..] = [];

fn tick_block_collect_drops(w: world::World&, r: rng&, x: i32, y: i32, z: i32, out_drops: LeafDrop[>..]&) {
    let id, ok = world::get_block_if_loaded(w, x, y, z);
    if !ok { return; }
    tick_block_state_collect_drops(w, r, x, y, z, id, out_drops);
}

// The driver already knows the loaded chunk. Reuse its sampled state without
// another world lookup; retain exactly the same random draws and mutations.
fn tick_block_state_collect_drops(w: world::World&, r: rng&, x: i32, y: i32, z: i32, id: u16, out_drops: LeafDrop[>..]&) {
    if id == blocks::STONE || id == blocks::DIRT || id == blocks::BEDROCK || blocks::is_air_like(id) { return; }

    if is_spreading_snowy_dirt(id) {
        let _ = tick_spreading_snowy_dirt_world_dim(w, world::DIM_OVERWORLD, x, y, z, id);
    } else if blocks::is_leaves(id) {
        // Decay unsupported non-persistent leaves (distance == 7 && !persistent) and emit vanilla loot drops.
        let _ = try_decay_leaf_dim(w, world::DIM_OVERWORLD, r, x, y, z, out_drops);
    } else if id == blocks::WATER {
        // Cold-biome water source freezing into ice (exposed to sky, block_light < 10, adjacent non-water edge)
        let cx = world::floor_div16(x);
        let cz = world::floor_div16(z);
        let cidx = world::find_chunk(w, cx, cz);
        if cidx >= 0 {
            let biome = chunk::get_biome_3d(w.chunks[cidx], x - cx * 16, y, z - cz * 16);
            if is_cold_biome(biome) && world::get_block_light_if_loaded(w, x, y, z) < 10 {
                let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
                if aok && blocks::is_air_like(above) && is_exposed_to_sky(w, x, y + 1, z) {
                    let dx4: i32[4] = [1, -1, 0, 0];
                    let dz4: i32[4] = [0, 0, 1, -1];
                    var has_edge = false;
                    for d in 4 {
                        let nb, nok = world::get_block_if_loaded(w, x + dx4[d], y, z + dz4[d]);
                        if nok && !blocks::is_water(nb) {
                            has_edge = true;
                            break;
                        }
                    }
                    if has_edge {
                        world::set_block(w, x, y, z, blocks::ICE);
                    }
                }
            }
        }
    } else if id == blocks::ICE {
        // Vanilla IceBlock.randomTick: block light > 11 - opacity (11 - 1 = 10 -> >= 11).
        let opacity = blocks::light_opacity(id) as i32;
        let bl = block_light_with_fallback_dim(w, world::DIM_OVERWORLD, x, y, z);
        if bl > 11 - opacity {
            world::set_block(w, x, y, z, blocks::WATER);
        }
    } else if is_snow_layer(id) {
        // Vanilla SnowLayerBlock.randomTick: block light > 11 melts all snow layer depths (1..8) to air.
        let bl = block_light_with_fallback_dim(w, world::DIM_OVERWORLD, x, y, z);
        if bl > 11 {
            world::set_block(w, x, y, z, blocks::AIR);
            let _ = sync_snowy_dirt_dim(w, world::DIM_OVERWORLD, x, y - 1, z);
        }
    } else if tick_growth_block(w, r, x, y, z) {
        return;
    } else {
        g_rt_dispatch_name.clear();
        blocks::append_name(id, g_rt_dispatch_name);
        if g_rt_dispatch_name == "minecraft:fire" || g_rt_dispatch_name == "minecraft:soul_fire" {
            // Vanilla Java 26.3: fire ticks exclusively via scheduled TICK_KIND_FIRE ticks (30 + nextInt(10)).
            return;
        } else if g_rt_dispatch_name == "minecraft:brown_mushroom" || g_rt_dispatch_name == "minecraft:red_mushroom" {
            if effective_light(w, x, y + 1, z) >= 13 { return; }
            if r.rand_int(25) != 0 { return; }
            let nx = x + (r.rand_int(5) as i32) - 2;
            let ny = y + (r.rand_int(3) as i32) - 1;
            let nz = z + (r.rand_int(5) as i32) - 2;
            let nb, nb_ok = world::get_block_if_loaded(w, nx, ny, nz);
            if !nb_ok || !blocks::is_air_like(nb) { return; }
            let below, bok = world::get_block_if_loaded(w, nx, ny - 1, nz);
            if !bok { return; }
            g_rt_name_buf.clear();
            blocks::append_name(below, g_rt_name_buf);
            if is_mushroom_soil(g_rt_name_buf) {
                world::set_block(w, nx, ny, nz, id);
            }
        } else if is_sculk_block(g_rt_dispatch_name) {
            // Vanilla 26.3: sculk blocks do not random-tick (spread occurs only via sculk_catalyst charges).
            return;
        } else if g_rt_dispatch_name == "minecraft:budding_amethyst" {
            let _ = try_grow_amethyst_bud_dim(w, world::DIM_OVERWORLD, r, x, y, z);
        } else if g_rt_dispatch_name == "minecraft:vine" {
            let _ = try_spread_vine_dim(w, world::DIM_OVERWORLD, r, x, y, z, id);
        } else if g_rt_dispatch_name == "minecraft:weeping_vines" || g_rt_dispatch_name == "minecraft:twisting_vines" || g_rt_dispatch_name == "minecraft:cave_vines" {
            let _ = try_grow_vine_head_dim(w, world::DIM_OVERWORLD, r, x, y, z, id, g_rt_dispatch_name);
        }
    }
}

fn tick_block_dim_collect_drops(
    w:         world::World&,
    dim:       i32,
    r:         rng&,
    x:         i32,
    y:         i32,
    z:         i32,
    out_drops: LeafDrop[>..]&,
) {
    if dim == world::DIM_OVERWORLD {
        tick_block_collect_drops(w, r, x, y, z, out_drops);
        return;
    }
    let id, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok || blocks::is_air_like(id) { return; }
    if is_spreading_snowy_dirt(id) {
        let _ = tick_spreading_snowy_dirt_world_dim(w, dim, x, y, z, id);
    } else if blocks::is_leaves(id) {
        let _ = try_decay_leaf_dim(w, dim, r, x, y, z, out_drops);
    } else if id == blocks::ICE {
        let opacity = blocks::light_opacity(id) as i32;
        let bl = block_light_with_fallback_dim(w, dim, x, y, z);
        if bl > 11 - opacity {
            let melted = if dim == world::DIM_NETHER { blocks::AIR } else { blocks::WATER };
            world::set_block_dim(w, dim, x, y, z, melted);
        }
    } else if is_snow_layer(id) {
        let bl = block_light_with_fallback_dim(w, dim, x, y, z);
        if bl > 11 {
            world::set_block_dim(w, dim, x, y, z, blocks::AIR);
            let _ = sync_snowy_dirt_dim(w, dim, x, y - 1, z);
        }
    } else {
        g_rt_dispatch_name.clear();
        blocks::append_name(id, g_rt_dispatch_name);
        if is_sculk_block(g_rt_dispatch_name) {
            return;
        } else if g_rt_dispatch_name == "minecraft:nether_wart" {
            g_rt_state_buf.clear();
            blocks::append_canonical_state(id, g_rt_state_buf);
            let cur_age = parse_int_prop(g_rt_state_buf, "age=", 0);
            if cur_age < 3 && r.rand_int(10) == 0 {
                let next_id, ok_nw = advance_crop_age(id, 3);
                if ok_nw && next_id != id {
                    world::set_block_dim(w, dim, x, y, z, next_id);
                }
            }
        } else if g_rt_dispatch_name == "minecraft:budding_amethyst" {
            let _ = try_grow_amethyst_bud_dim(w, dim, r, x, y, z);
        } else if g_rt_dispatch_name == "minecraft:vine" {
            let _ = try_spread_vine_dim(w, dim, r, x, y, z, id);
        } else if g_rt_dispatch_name == "minecraft:weeping_vines" || g_rt_dispatch_name == "minecraft:twisting_vines" || g_rt_dispatch_name == "minecraft:cave_vines" {
            let _ = try_grow_vine_head_dim(w, dim, r, x, y, z, id, g_rt_dispatch_name);
        } else if copper_oxidation_stage(g_rt_dispatch_name) >= 0 {
            let _ = try_oxidize_copper_dim(w, dim, r, x, y, z, id, g_rt_dispatch_name);
        }
    }
}

fn tick_block(w: world::World&, r: rng&, x: i32, y: i32, z: i32) {
    g_rt_unused_drops.clear();
    tick_block_collect_drops(w, r, x, y, z, g_rt_unused_drops);
}

fn is_chunk_near_any_player(cx: i32, cz: i32, centers: const PlayerChunk[:], sim_dist: i32) -> bool {
    for i in centers.len {
        let dx = cx - centers[i].cx;
        let dz = cz - centers[i].cz;
        let adx = if dx < 0 { -dx } else { dx };
        let adz = if dz < 0 { -dz } else { dz };
        if adx <= sim_dist && adz <= sim_dist {
            return true;
        }
    }
    return false;
}

fn tick_chunk_sections_collect_drops(
    w:         world::World&,
    r:         rng&,
    ci:        i64,
    dim:       i32,
    cx:        i32,
    cz:        i32,
    tick_mask: u32,
    speed:     i32,
    t_start:   i64,
    out_drops: LeafDrop[>..]&,
) {
    let cx16 = cx * 16;
    let cz16 = cz * 16;
    var sec_mask = tick_mask;
    var sec: i32 = 0;
    var exhausted = false;
    while sec_mask != 0 {
        if (sec_mask & 0x0F) == 0 {
            sec_mask = sec_mask >> 4;
            sec += 4;
            continue;
        }
        if (sec_mask & 1) != 0 {
            let sec_y0 = chunk::MIN_Y + sec * 16;
            for sample in speed {
                // High operator-configured speeds must not bypass the
                // existing per-tick work budget inside a single section.
                if speed > 64 && (sample & 63) == 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
                    exhausted = true;
                    break;
                }
                let lx, ly_off, lz = next_section_lcg_pos(g_lcg_rand_value);
                let wy = sec_y0 + ly_off;
                let wx = cx16 + lx;
                let wz = cz16 + lz;
                if dim == world::DIM_OVERWORLD && ci >= 0 && ci < w.chunks.len {
                    let id = chunk::get_section_block_at(w.chunks[ci], sec, ((ly_off as i64) << 8) | ((lz as i64) << 4) | lx);
                    if id == 0 || id == blocks::STONE || id == blocks::DIRT || id == blocks::BEDROCK || blocks::is_air_like(id) {
                        continue;
                    }
                    if is_spreading_snowy_dirt(id) {
                        let _ = tick_spreading_snowy_dirt_world_in_chunk_dim(w, world::DIM_OVERWORLD, ci, cx16, cz16, wx, wy, wz, id);
                    } else {
                        tick_block_state_collect_drops(w, r, wx, wy, wz, id, out_drops);
                    }
                } else {
                    tick_block_dim_collect_drops(w, dim, r, wx, wy, wz, out_drops);
                }
            }
            if exhausted { break; }
        }
        sec_mask = sec_mask >> 1;
        sec++;
    }
}

fn tick_world_near_players_collect_drops(
    w:         world::World&,
    r:         rng&,
    speed:     i32,
    centers:   const PlayerChunk[:],
    sim_dist:  i32,
    out_drops: LeafDrop[>..]&,
) {
    if speed <= 0 { return; }
    let nchunks = w.chunks.len;
    if nchunks == 0 || centers.len == 0 { return; }
    let t_start = clock_ns();
    let radius = if sim_dist > 0 { sim_dist } else { DEFAULT_SIM_DISTANCE };

    // Deduplicate player chunk centers and compute an O(1) bounding box once per tick.
    var uniq_cx:  i32[64] = [0; 64];
    var uniq_cz:  i32[64] = [0; 64];
    var uniq_len: i32     = 0;
    var uniq_overflow = false;
    var min_cx = centers[0].cx;
    var max_cx = min_cx;
    var min_cz = centers[0].cz;
    var max_cz = min_cz;
    for i in centers.len {
        let pcx = centers[i].cx;
        let pcz = centers[i].cz;
        if pcx < min_cx { min_cx = pcx; }
        if pcx > max_cx { max_cx = pcx; }
        if pcz < min_cz { min_cz = pcz; }
        if pcz > max_cz { max_cz = pcz; }
        if !uniq_overflow {
            var seen = false;
            for ui in uniq_len {
                if uniq_cx[ui] == pcx && uniq_cz[ui] == pcz {
                    seen = true;
                    break;
                }
            }
            if !seen {
                if uniq_len < 64 {
                    uniq_cx[uniq_len] = pcx;
                    uniq_cz[uniq_len] = pcz;
                    uniq_len++;
                } else {
                    uniq_overflow = true;
                }
            }
        }
    }
    let bb_min_cx = min_cx - radius;
    let bb_max_cx = max_cx + radius;
    let bb_min_cz = min_cz - radius;
    let bb_max_cz = max_cz + radius;

    if g_rt_cursor >= nchunks { g_rt_cursor = 0; }
    var scanned: i64 = 0;
    var ci = g_rt_cursor;
    while scanned < nchunks {
        if scanned > 0 && (scanned & 7) == 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
            break;
        }
        if ci < 0 || ci >= w.chunks.len { break; }
        let tick_mask = w.chunks[ci].tickable_mask;
        if tick_mask != 0 {
            let cx = w.chunks[ci].cx;
            let cz = w.chunks[ci].cz;
            if cx >= bb_min_cx && cx <= bb_max_cx && cz >= bb_min_cz && cz <= bb_max_cz {
                var near = false;
                if uniq_len == 1 && !uniq_overflow {
                    near = true;
                } else if !uniq_overflow {
                    for ui in uniq_len {
                        let dx = cx - uniq_cx[ui];
                        let dz = cz - uniq_cz[ui];
                        let adx = if dx < 0 { -dx } else { dx };
                        let adz = if dz < 0 { -dz } else { dz };
                        if adx <= radius && adz <= radius {
                            near = true;
                            break;
                        }
                    }
                } else {
                    near = is_chunk_near_any_player(cx, cz, centers, radius);
                }
                if near {
                    let dim = w.chunks[ci].dim;
                    tick_chunk_sections_collect_drops(w, r, ci, dim, cx, cz, tick_mask, speed, t_start, out_drops);
                }
            }
        }
        ci++;
        if ci >= nchunks { ci = 0; }
        scanned++;
    }
    g_rt_cursor = ci;
}

fn tick_world_collect_drops(w: world::World&, r: rng&, speed: i32, out_drops: LeafDrop[>..]&) {
    if speed <= 0 { return; }
    let nchunks = w.chunks.len;
    if nchunks == 0 { return; }
    let t_start = clock_ns();
    if g_rt_cursor >= nchunks { g_rt_cursor = 0; }
    var scanned: i64 = 0;
    var ci = g_rt_cursor;
    while scanned < nchunks {
        if scanned > 0 && (scanned & 7) == 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
            break;
        }
        if ci < 0 || ci >= w.chunks.len { break; }
        let tick_mask = w.chunks[ci].tickable_mask;
        if tick_mask != 0 {
            let dim = w.chunks[ci].dim;
            let cx = w.chunks[ci].cx;
            let cz = w.chunks[ci].cz;
            tick_chunk_sections_collect_drops(w, r, ci, dim, cx, cz, tick_mask, speed, t_start, out_drops);
        }
        ci++;
        if ci >= nchunks { ci = 0; }
        scanned++;
    }
    g_rt_cursor = ci;
}

fn tick_world(w: world::World&, r: rng&, speed: i32) {
    var unused: LeafDrop[>..] = [];
    tick_world_collect_drops(w, r, speed, unused);
}
