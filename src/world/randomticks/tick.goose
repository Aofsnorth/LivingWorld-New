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
import world.randomticks.growth;

import world.randomticks.tick_helpers;

const GRASS_SPREAD_ATTEMPTS:  i32 = 4;
const GRASS_SPREAD_MIN_LIGHT: u8  = 9;

fn is_spreading_snowy_dirt(id: u16) -> bool {
    return id == blocks::GRASS_BLOCK || id == blocks::GRASS_BLOCK - 1 ||
           id == blocks::MYCELIUM || id == blocks::MYCELIUM - 1;
}

fn try_spread_grass_target_dim(w: world::World&, dim: i32, spread_base: u16, nx: i32, ny: i32, nz: i32) -> bool {
    let nb, nb_ok = world::get_block_if_loaded_dim(w, dim, nx, ny, nz);
    if !(nb_ok && nb == blocks::DIRT && can_propagate_grass_at_dim(w, dim, nx, ny, nz)) {
        return false;
    }
    var snowy = false;
    if ny < chunk::MAX_Y {
        let nabove, na_ok = world::get_block_if_loaded_dim(w, dim, nx, ny + 1, nz);
        if !na_ok { return false; }
        snowy = is_snowy_top(nabove);
    }
    let placed = if snowy { spread_base - 1 } else { spread_base };
    world::set_block_dim(w, dim, nx, ny, nz, placed);
    return true;
}

// Vanilla Java 26.3 SpreadingSnowyDirtBlock.randomTick:
// 1. If !canBeGrass -> decay to DIRT and return (-1) without consuming RNG.
// 2. If getMaxLocalRawBrightness(pos.above()) < 9 -> return (0) without consuming RNG.
// 3. Otherwise perform exactly 4 spread attempts consuming (dx, dy, dz) =
//    (nextInt(3) - 1, nextInt(5) - 3, nextInt(3) - 1) in order without short-circuiting.
fn tick_spreading_snowy_dirt_dim(
    w:   world::World&,
    dim: i32,
    r:   rng&,
    x:   i32,
    y:   i32,
    z:   i32,
    id:  u16,
) -> i32 {
    if !can_be_grass_at_dim(w, dim, x, y, z) {
        world::set_block_dim(w, dim, x, y, z, blocks::DIRT);
        return -1;
    }
    if max_local_raw_brightness_dim(w, dim, x, y + 1, z) < GRASS_SPREAD_MIN_LIGHT {
        return 0;
    }
    let is_mycel = id == blocks::MYCELIUM || id == blocks::MYCELIUM - 1;
    let spread_base = if is_mycel { blocks::MYCELIUM } else { blocks::GRASS_BLOCK };
    var spread_count: i32 = 0;
    for _ in GRASS_SPREAD_ATTEMPTS {
        let nx = x + (r.rand_int(3) as i32) - 1;
        let ny = y + (r.rand_int(5) as i32) - 3;
        let nz = z + (r.rand_int(3) as i32) - 1;
        if try_spread_grass_target_dim(w, dim, spread_base, nx, ny, nz) {
            spread_count++;
        }
    }
    return spread_count;
}

// Bit-exact Vanilla Java 26.3 LegacyRandomSource (48-bit LCG) variant of SpreadingSnowyDirtBlock.randomTick.
fn tick_spreading_snowy_dirt_java_rng_dim(
    w:   world::World&,
    dim: i32,
    jr:  fire::JavaRng&,
    x:   i32,
    y:   i32,
    z:   i32,
    id:  u16,
) -> i32 {
    if !can_be_grass_at_dim(w, dim, x, y, z) {
        world::set_block_dim(w, dim, x, y, z, blocks::DIRT);
        return -1;
    }
    if max_local_raw_brightness_dim(w, dim, x, y + 1, z) < GRASS_SPREAD_MIN_LIGHT {
        return 0;
    }
    let is_mycel = id == blocks::MYCELIUM || id == blocks::MYCELIUM - 1;
    let spread_base = if is_mycel { blocks::MYCELIUM } else { blocks::GRASS_BLOCK };
    var spread_count: i32 = 0;
    for _ in GRASS_SPREAD_ATTEMPTS {
        let nx = x + fire::java_rng_next_int(jr, 3) - 1;
        let ny = y + fire::java_rng_next_int(jr, 5) - 3;
        let nz = z + fire::java_rng_next_int(jr, 3) - 1;
        if try_spread_grass_target_dim(w, dim, spread_base, nx, ny, nz) {
            spread_count++;
        }
    }
    return spread_count;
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

    if is_spreading_snowy_dirt(id) {
        let _ = tick_spreading_snowy_dirt_dim(w, world::DIM_OVERWORLD, r, x, y, z, id);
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
        var bname: u8[>..] = [];
        blocks::append_name(id, bname);
        if bname == "minecraft:fire" || bname == "minecraft:soul_fire" {
            var jrng = fire::java_rng_from_seed(r.rand_int(2147483647) ^ w.age);
            let rules = fire::FireRules { do_fire_tick: true, fire_spread_radius_around_player: -1 };
            let empty_players: fire::PlayerPos[>..] = [];
            var ignited_tnt: fire::IgnitedTnt[>..] = [];
            let _ = fire::tick_fire_block(w, world::DIM_OVERWORLD, x, y, z, jrng, rules, empty_players, ignited_tnt);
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
        } else if is_sculk_block(bname) {
            // Vanilla 26.3: sculk blocks do not random-tick (spread occurs only via sculk_catalyst charges).
            return;
        } else if bname == "minecraft:budding_amethyst" {
            let _ = try_grow_amethyst_bud_dim(w, world::DIM_OVERWORLD, r, x, y, z);
        } else if bname == "minecraft:vine" {
            let _ = try_spread_vine_dim(w, world::DIM_OVERWORLD, r, x, y, z, id);
        } else if bname == "minecraft:weeping_vines" || bname == "minecraft:twisting_vines" || bname == "minecraft:cave_vines" {
            let _ = try_grow_vine_head_dim(w, world::DIM_OVERWORLD, r, x, y, z, id, bname);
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
        let _ = tick_spreading_snowy_dirt_dim(w, dim, r, x, y, z, id);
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
        var bname: u8[>..] = [];
        blocks::append_name(id, bname);
        if is_sculk_block(bname) {
            return;
        } else if bname == "minecraft:nether_wart" {
            var st: u8[>..] = [];
            blocks::append_canonical_state(id, st);
            let cur_age = parse_int_prop(st, "age=", 0);
            if cur_age < 3 && r.rand_int(10) == 0 {
                let next_id, ok_nw = advance_crop_age(id, 3);
                if ok_nw && next_id != id {
                    world::set_block_dim(w, dim, x, y, z, next_id);
                }
            }
        } else if bname == "minecraft:budding_amethyst" {
            let _ = try_grow_amethyst_bud_dim(w, dim, r, x, y, z);
        } else if bname == "minecraft:vine" {
            let _ = try_spread_vine_dim(w, dim, r, x, y, z, id);
        } else if bname == "minecraft:weeping_vines" || bname == "minecraft:twisting_vines" || bname == "minecraft:cave_vines" {
            let _ = try_grow_vine_head_dim(w, dim, r, x, y, z, id, bname);
        } else if copper_oxidation_stage(bname) >= 0 {
            let _ = try_oxidize_copper_dim(w, dim, r, x, y, z, id, bname);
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
    if speed <= 0 { return; }
    let t_start = clock_ns();
    let nchunks = w.chunks.len;
    if nchunks == 0 || centers.len == 0 { return; }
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
                for sample in speed {
                    // High operator-configured speeds must not bypass the
                    // existing per-tick work budget inside a single section.
                    if speed > 64 && (sample & 63) == 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
                        exhausted = true;
                        break;
                    }
                    let lx, ly_off, lz = next_section_lcg_pos(g_lcg_rand_value);
                    let wy = chunk::MIN_Y + sec * 16 + ly_off;
                    let wx = cx * 16 + lx;
                    let wz = cz * 16 + lz;
                    tick_block_dim_collect_drops(w, dim, r, wx, wy, wz, out_drops);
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
    if speed <= 0 { return; }
    let t_start = clock_ns();
    let nchunks = w.chunks.len;
    if nchunks == 0 { return; }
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
            for sample in speed {
                if speed > 64 && (sample & 63) == 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
                    exhausted = true;
                    break;
                }
                let lx, ly_off, lz = next_section_lcg_pos(g_lcg_rand_value);
                let wy = chunk::MIN_Y + sec * 16 + ly_off;
                let wx = cx * 16 + lx;
                let wz = cz * 16 + lz;
                tick_block_dim_collect_drops(w, dim, r, wx, wy, wz, out_drops);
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
