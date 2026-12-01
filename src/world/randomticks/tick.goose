// Random tick per-block execution and Overworld loaded-chunk driver.
namespace randomticks;

import std;
import os;
import gameplay.blocks;
import gameplay.item;
import gameplay.loot;
import world.chunk;
import world.weather;
import world.world;
import world.randomticks.helpers;
import world.randomticks.growth;

const MAX_PENDING_LEAVES:         i64 = 2048;
const RANDOM_TICK_WORK_BUDGET_NS: i64 = 4000000; // 4ms hard cap per tick
const DEFAULT_SIM_DISTANCE:       i32 = 8;       // 8-chunk Chebyshev radius around online players

struct PlayerChunk {
    cx: i32 = 0,
    cz: i32 = 0,
}

var g_pending_leaves: PendingLeaf[>..] = [];
var g_rt_cursor:      i64              = 0;

fn clear_pending_leaves() {
    g_pending_leaves.clear();
}

// Attempt to decay a single non-persistent leaf block in any dimension if no log is within 6 blocks.
// Uses gameplay::loot for exact vanilla sapling (5% / jungle 2.5%), stick (2% x1-2), and apple (0.5% oak/dark_oak) drops.
fn try_decay_leaf_dim(
    w:         world::World&,
    dim:       i32,
    r:         rng&,
    x:         i32,
    y:         i32,
    z:         i32,
    out_drops: LeafDrop[>..]&,
) -> bool {
    let id, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok || !blocks::is_leaves(id) { return false; }
    if is_persistent_leaf(id) { return false; }
    if has_nearby_log_dim(w, dim, x, y, z) { return false; }

    var rolled: item::ItemStack[>..] = [];
    loot::eval_leaf_decay_loot(id, r, rolled);
    for &ds in rolled {
        if !item::is_empty(ds) {
            out_drops.push(LeafDrop { x: x, y: y, z: z, item_id: ds.item_id, count: ds.count });
        }
    }
    world::set_block_dim(w, dim, x, y, z, blocks::AIR);
    return true;
}

// Vanilla leaf decay runs strictly via randomTickSpeed (3 random positions per 4096-block section per tick);
// log break no longer enqueues leaves for accelerated decay.
fn notify_log_broken(w: world::World&, dim: i32, sx: i32, sy: i32, sz: i32) {
    let _ = w;
    let _ = dim;
    let _ = sx;
    let _ = sy;
    let _ = sz;
}

// Gradually decay queued unsupported leaves with natural vanilla-like staggering.
fn tick_pending_leaves(w: world::World&, r: rng&, budget: i32, out_drops: LeafDrop[>..]&) {
    var checks = budget;
    if checks <= 0 || g_pending_leaves.len == 0 { return; }
    while checks > 0 && g_pending_leaves.len > 0 {
        checks--;
        let idx = r.rand_int(g_pending_leaves.len);
        let pl = g_pending_leaves[idx];
        // Stagger decay so canopy disappears gradually over ~5-15s rather than all in one tick.
        if r.rand_int(3) != 0 { continue; }
        let _ = try_decay_leaf_dim(w, pl.dim, r, pl.x, pl.y, pl.z, out_drops);
        let last = g_pending_leaves.len - 1;
        if idx != last {
            g_pending_leaves[idx] = g_pending_leaves[last];
        }
        let _ = g_pending_leaves.pop();
    }
}

fn tick_block_collect_drops(w: world::World&, r: rng&, x: i32, y: i32, z: i32, out_drops: LeafDrop[>..]&) {
    let id, ok = world::get_block_if_loaded(w, x, y, z);
    if !ok { return; }
    tick_block_state_collect_drops(w, r, x, y, z, id, out_drops);
}

// The driver already knows the loaded chunk. Reuse its sampled state without
// another world lookup; retain exactly the same random draws and mutations.
fn tick_block_state_collect_drops(w: world::World&, r: rng&, x: i32, y: i32, z: i32, id: u16, out_drops: LeafDrop[>..]&) {
    if id == blocks::STONE || id == blocks::DIRT || id == blocks::BEDROCK || blocks::is_air_like(id) { return; }

    let is_grass = id == blocks::GRASS_BLOCK || id == blocks::GRASS_BLOCK - 1;
    let is_mycel = id == blocks::MYCELIUM || id == blocks::MYCELIUM - 1;
    if is_grass || is_mycel {
        let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
        if !aok { return; }
        let light_above = effective_light(w, x, y + 1, z);
        if blocks::light_opacity(above) >= 15 || blocks::is_fluid(above) || light_above < 4 {
            world::set_block(w, x, y, z, blocks::DIRT);
            return;
        }
        // Spread grass/mycelium only when light >= 9
        if light_above >= 9 {
            let spread_id = if is_mycel { blocks::MYCELIUM } else { blocks::GRASS_BLOCK };
            for _ in 4 {
                let nx = x + (r.rand_int(3) as i32) - 1;
                let ny = y + (r.rand_int(5) as i32) - 3;
                let nz = z + (r.rand_int(3) as i32) - 1;
                let nb, nb_ok = world::get_block_if_loaded(w, nx, ny, nz);
                if nb_ok && nb == blocks::DIRT {
                    let nabove, na_ok = world::get_block_if_loaded(w, nx, ny + 1, nz);
                    if na_ok && blocks::light_opacity(nabove) < 15 && !blocks::is_fluid(nabove) && effective_light(w, nx, ny + 1, nz) >= 4 {
                        world::set_block(w, nx, ny, nz, spread_id);
                    }
                }
            }
        }
    } else if blocks::is_leaves(id) {
        // Decay unsupported non-persistent leaves (> 6 blocks from any log) and emit vanilla loot drops.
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
        if world::get_block_light_if_loaded(w, x, y, z) >= 11 {
            world::set_block(w, x, y, z, blocks::WATER);
            return;
        }
        let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
        let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
        let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
        for d in 6 {
            let nb, nb_ok = world::get_block_if_loaded(w, x + dx6[d], y + dy6[d], z + dz6[d]);
            if nb_ok && blocks::light_emission(nb) >= 11 {
                world::set_block(w, x, y, z, blocks::WATER);
                return;
            }
        }
    } else if id == blocks::SNOW {
        if world::get_block_light_if_loaded(w, x, y, z) >= 12 {
            world::set_block(w, x, y, z, blocks::AIR);
        }
    } else if id >= blocks::FARMLAND && id <= blocks::FARMLAND + 7 {
        let moisture = (id - blocks::FARMLAND) as i32;
        let raining_here = w.weather_state.phase != weather::Phase.Clear && is_exposed_to_sky(w, x, y + 1, z);
        if has_nearby_water(w, x, y, z) || raining_here {
            if moisture < 7 {
                world::set_block(w, x, y, z, blocks::FARMLAND + 7);
            }
        } else if moisture > 0 {
            world::set_block(w, x, y, z, blocks::FARMLAND + ((moisture - 1) as u16));
        } else {
            let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
            if aok {
                var aname: u8[>..] = [];
                blocks::append_name(above, aname);
                if !is_crop_name(aname) {
                    world::set_block(w, x, y, z, blocks::DIRT);
                }
            }
        }
    } else if is_sugar_cane_state(id) || is_cactus_state(id) {
        let is_cane = is_sugar_cane_state(id);
        let base_id = if is_cane { blocks::SUGAR_CANE } else { blocks::CACTUS };
        let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
        if aok && blocks::is_air_like(above) {
            var h: i32 = 1;
            while h < 3 {
                let below, bok = world::get_block_if_loaded(w, x, y - h, z);
                let same = if is_cane { is_sugar_cane_state(below) } else { is_cactus_state(below) };
                if !bok || !same { break; }
                h++;
            }
            if h < 3 && (is_cane || !is_cactus_crowded_at(w, x, y + 1, z)) && r.rand_int(4) == 0 {
                world::set_block(w, x, y + 1, z, base_id);
            }
        }
    } else {
        var bname: u8[>..] = [];
        blocks::append_name(id, bname);
        if is_crop_name(bname) {
            let l0 = effective_light(w, x, y, z);
            let l1 = effective_light(w, x, y + 1, z);
            let light = if l0 > l1 { l0 } else { l1 };
            if light < 9 { return; }
            let below, bok = world::get_block_if_loaded(w, x, y - 1, z);
            if !bok || below < blocks::FARMLAND || below > blocks::FARMLAND + 7 { return; }
            let moisture = (below - blocks::FARMLAND) as i32;
            let chance: i64 = if moisture > 0 { 2 } else { 6 };
            if r.rand_int(chance) != 0 { return; }
            let max_age: i32 = if bname == "minecraft:beetroots" { 3 } else { 7 };
            let next_crop, ok_crop = advance_crop_age(id, max_age);
            if ok_crop && next_crop != id {
                world::set_block(w, x, y, z, next_crop);
            }
        } else if is_growable_sapling(bname) {
            let l0 = effective_light(w, x, y, z);
            let l1 = effective_light(w, x, y + 1, z);
            let light = if l0 > l1 { l0 } else { l1 };
            if light < 9 { return; }
            if r.rand_int(7) != 0 { return; }
            var st: u8[>..] = [];
            blocks::append_canonical_state(id, st);
            if has_sub(st, "stage=0") {
                var next_st: u8[>..] = [];
                format(next_st, bname, "[stage=1]");
                let nid = blocks::id_by_state_str(next_st);
                if nid >= 0 {
                    world::set_block(w, x, y, z, nid as u16);
                }
            } else {
                let _ = try_grow_sapling_tree(w, r, x, y, z, bname);
            }
        } else if bname == "minecraft:fire" || bname == "minecraft:soul_fire" {
            let is_soul = bname == "minecraft:soul_fire";
            let below_fire, bf_ok = world::get_block_if_loaded(w, x, y - 1, z);
            let infiniburn = bf_ok && (if is_soul { is_soul_fire_base(below_fire) } else { is_infiniburn_block(below_fire) });
            // Rain extinguishes non-infiniburn fire exposed to the sky.
            if !is_soul && !infiniburn && w.weather_state.phase != weather::Phase.Clear && is_exposed_to_sky(w, x, y, z) {
                world::set_block(w, x, y, z, blocks::AIR);
                return;
            }
            if !is_soul {
                let fire_id = blocks::id_by_name("minecraft:fire");
                if fire_id != blocks::AIR {
                    for _ in 4 {
                        let nx = x + (r.rand_int(3) as i32) - 1;
                        let ny = y + (r.rand_int(3) as i32) - 1;
                        let nz = z + (r.rand_int(3) as i32) - 1;
                        let nb, nb_ok = world::get_block_if_loaded(w, nx, ny, nz);
                        if !nb_ok || !blocks::is_air_like(nb) { continue; }
                        let below, bok = world::get_block_if_loaded(w, nx, ny - 1, nz);
                        if !bok { continue; }
                        var below_name: u8[>..] = [];
                        blocks::append_name(below, below_name);
                        if is_flammable(below_name) && r.rand_int(20) < 3 {
                            world::set_block(w, nx, ny, nz, fire_id);
                        }
                    }
                }
            }
            if !infiniburn && r.rand_int(5) == 0 {
                world::set_block(w, x, y, z, blocks::AIR);
            }
        } else if bname == "minecraft:brown_mushroom" || bname == "minecraft:red_mushroom" {
            if effective_light(w, x, y + 1, z) >= 13 { return; }
            if r.rand_int(25) != 0 { return; }
            let nx = x + (r.rand_int(5) as i32) - 2;
            let ny = y + (r.rand_int(3) as i32) - 1;
            let nz = z + (r.rand_int(5) as i32) - 2;
            let nb, nb_ok = world::get_block_if_loaded(w, nx, ny, nz);
            if !nb_ok || !blocks::is_air_like(nb) { return; }
            let below, bok = world::get_block_if_loaded(w, nx, ny - 1, nz);
            if !bok { return; }
            var below_name: u8[>..] = [];
            blocks::append_name(below, below_name);
            if is_mushroom_soil(below_name) {
                world::set_block(w, nx, ny, nz, id);
            }
        }
    }
}

fn tick_block(w: world::World&, r: rng&, x: i32, y: i32, z: i32) {
    var unused: LeafDrop[>..] = [];
    tick_block_collect_drops(w, r, x, y, z, unused);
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

fn tick_world_near_players_collect_drops(
    w:         world::World&,
    r:         rng&,
    speed:     i32,
    centers:   const PlayerChunk[:],
    sim_dist:  i32,
    out_drops: LeafDrop[>..]&,
) {
    let t_start = clock_ns();
    let nchunks = w.chunks.len;
    if nchunks == 0 || centers.len == 0 || speed <= 0 { return; }
    let sp = speed;
    let radius = if sim_dist > 0 { sim_dist } else { DEFAULT_SIM_DISTANCE };
    if g_rt_cursor >= nchunks { g_rt_cursor = 0; }
    var scanned: i64 = 0;
    var ci = g_rt_cursor;
    while scanned < nchunks {
        if scanned > 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
            break;
        }
        let dim = w.chunks[ci].dim;
        let cx = w.chunks[ci].cx;
        let cz = w.chunks[ci].cz;
        if is_chunk_near_any_player(cx, cz, centers, radius) {
            var exhausted = false;
            for sec in chunk::SECTIONS {
                let unif, ublk = chunk::is_section_uniform_block(w.chunks[ci], sec);
                if unif && blocks::is_air_like(ublk) { continue; }
                for sample in sp {
                    // High operator-configured speeds must not bypass the
                    // existing per-tick work budget inside a single section.
                    if sp > 64 && (sample & 63) == 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
                        exhausted = true;
                        break;
                    }
                    let lx = r.rand_int(16) as i32;
                    let ly = chunk::MIN_Y + sec * 16 + (r.rand_int(16) as i32);
                    let lz = r.rand_int(16) as i32;
                    let wx = cx * 16 + lx;
                    let wz = cz * 16 + lz;
                    if dim == world::DIM_OVERWORLD {
                        let id = chunk::get_block(w.chunks[ci], lx, ly, lz);
                        tick_block_state_collect_drops(w, r, wx, ly, wz, id, out_drops);
                    } else {
                        let _ = try_decay_leaf_dim(w, dim, r, wx, ly, wz, out_drops);
                    }
                }
                if exhausted { break; }
            }
        }
        ci++;
        if ci >= nchunks { ci = 0; }
        scanned++;
    }
    g_rt_cursor = ci;
}

fn tick_world_collect_drops(w: world::World&, r: rng&, speed: i32, out_drops: LeafDrop[>..]&) {
    let t_start = clock_ns();
    let nchunks = w.chunks.len;
    if nchunks == 0 || speed <= 0 { return; }
    let sp = speed;
    if g_rt_cursor >= nchunks { g_rt_cursor = 0; }
    var scanned: i64 = 0;
    var ci = g_rt_cursor;
    while scanned < nchunks {
        if scanned > 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
            break;
        }
        let dim = w.chunks[ci].dim;
        let cx = w.chunks[ci].cx;
        let cz = w.chunks[ci].cz;
        var exhausted = false;
        for sec in chunk::SECTIONS {
            let unif, ublk = chunk::is_section_uniform_block(w.chunks[ci], sec);
            if unif && blocks::is_air_like(ublk) { continue; }
            for sample in sp {
                if sp > 64 && (sample & 63) == 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
                    exhausted = true;
                    break;
                }
                let lx = r.rand_int(16) as i32;
                let ly = chunk::MIN_Y + sec * 16 + (r.rand_int(16) as i32);
                let lz = r.rand_int(16) as i32;
                let wx = cx * 16 + lx;
                let wz = cz * 16 + lz;
                if dim == world::DIM_OVERWORLD {
                    let id = chunk::get_block(w.chunks[ci], lx, ly, lz);
                    tick_block_state_collect_drops(w, r, wx, ly, wz, id, out_drops);
                } else {
                    let _ = try_decay_leaf_dim(w, dim, r, wx, ly, wz, out_drops);
                }
            }
            if exhausted { break; }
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
