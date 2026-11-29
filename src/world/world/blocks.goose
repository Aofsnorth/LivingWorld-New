// World Manager block queries, block mutation with lava/gravity/fluid hooks, and safe spawn search.
namespace world;

import std;
import gameplay.blocks;
import world.chunk;
import world.terrain;
import world.world.types;
import world.world.scheduler;
import world.world.chunks;

// Non-loading multi-dimension block read: never triggers chunk generation.
fn get_block_if_loaded_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u16, bool {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return blocks::AIR, false; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk_dim(w, dim, cx, cz);
    if idx < 0 { return blocks::AIR, false; }
    return chunk::get_block(w.chunks[idx], x - cx * 16, y, z - cz * 16), true;
}

fn get_block_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u16 {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return blocks::AIR; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk_dim(w, dim, cx, cz);
    let lx = x - cx * 16;
    let lz = z - cz * 16;
    return chunk::get_block(w.chunks[idx], lx, y, lz);
}

fn get_block(w: World&, x: i32, y: i32, z: i32) -> u16 {
    return get_block_dim(w, DIM_OVERWORLD, x, y, z);
}

// Non-loading block read: returns (state, loaded). Used by randomticks/mobspawn so they never trigger chunkgen.
fn get_block_if_loaded(w: World&, x: i32, y: i32, z: i32) -> u16, bool {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return blocks::AIR, false; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk(w, cx, cz);
    if idx < 0 { return blocks::AIR, false; }
    return chunk::get_block(w.chunks[idx], x - cx * 16, y, z - cz * 16), true;
}

fn get_sky_light_if_loaded(w: World&, x: i32, y: i32, z: i32) -> u8 {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return 15; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk(w, cx, cz);
    if idx < 0 { return 15; }
    return chunk::get_sky_light_idx(w.chunks[idx], chunk::block_index(x - cx * 16, y, z - cz * 16));
}

fn get_block_light_if_loaded(w: World&, x: i32, y: i32, z: i32) -> u8 {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return 0; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk(w, cx, cz);
    if idx < 0 { return 0; }
    return chunk::get_block_light_idx(w.chunks[idx], chunk::block_index(x - cx * 16, y, z - cz * 16));
}

fn set_block_dim_raw(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16) -> bool {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return false; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk_dim(w, dim, cx, cz);
    let lx = x - cx * 16;
    let lz = z - cz * 16;
    let old_state = chunk::get_block(w.chunks[idx], lx, y, lz);
    if old_state == state { return false; }

    chunk::set_block(w.chunks[idx], lx, y, lz, state);
    let bc = BlockChange { dim: dim, x: x, y: y, z: z, old_state: old_state, new_state: state };
    w.block_changes.push(bc);

    // Queue incremental cross-chunk darkness-BFS + propagation-BFS light edit
    if blocks::light_opacity(old_state) != blocks::light_opacity(state)
        || blocks::light_emission(old_state) != blocks::light_emission(state) {
        w.pending_light_edits.push(bc);
    }

    if blocks::has_gravity(state) {
        schedule_tick(w, dim, x, y, z, 2, TICK_KIND_GRAVITY, 0);
    } else if (blocks::is_air_like(state) || blocks::is_fluid(state) || blocks::is_replaceable(state) || !blocks::is_solid(state))
        && y + 1 <= chunk::MAX_Y {
        let above = get_block_dim(w, dim, x, y + 1, z);
        if blocks::has_gravity(above) {
            schedule_tick(w, dim, x, y + 1, z, 2, TICK_KIND_GRAVITY, 0);
        }
    }

    // Schedule fluid ticks for this cell and any loaded adjacent water/lava cells.
    let self_fdelay = fluid_tick_delay(dim, state);
    if self_fdelay > 0 {
        schedule_tick(w, dim, x, y, z, self_fdelay, TICK_KIND_FLUID, 0);
    }
    let fdx: i32[6] = [1, -1, 0, 0, 0, 0];
    let fdy: i32[6] = [0, 0, 1, -1, 0, 0];
    let fdz: i32[6] = [0, 0, 0, 0, 1, -1];
    for d in 6 {
        let nx = x + fdx[d];
        let ny = y + fdy[d];
        let nz = z + fdz[d];
        let nb, ok_nb = get_block_if_loaded_dim(w, dim, nx, ny, nz);
        if ok_nb {
            let ndelay = fluid_tick_delay(dim, nb);
            if ndelay > 0 {
                schedule_tick(w, dim, nx, ny, nz, ndelay, TICK_KIND_FLUID, 0);
            }
        }
    }
    return true;
}

// Vanilla LiquidBlock.shouldSpreadLiquid: immediate lava reaction on placement or neighbor change.
// Checks the 5 non-DOWN neighbors (UP, +X, -X, +Z, -Z):
// - Adjacent/above water (or waterlogged block): lava source -> OBSIDIAN, flowing lava -> COBBLESTONE.
// - Below is soul_soil + adjacent/above blue_ice: lava -> BASALT.
fn try_react_lava_at(w: World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur, ok = get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok || !is_lava_state(cur) { return false; }

    let dx5: i32[5] = [0, 1, -1, 0, 0];
    let dy5: i32[5] = [1, 0, 0, 0, 0];
    let dz5: i32[5] = [0, 0, 0, 1, -1];
    for d in 5 {
        let nb, nok = get_block_if_loaded_dim(w, dim, x + dx5[d], y + dy5[d], z + dz5[d]);
        if nok && is_water_state(nb) {
            let result = if cur == blocks::LAVA { blocks::OBSIDIAN } else { blocks::COBBLESTONE };
            let _ = set_block_dim_raw(w, dim, x, y, z, result);
            return true;
        }
    }

    if y > chunk::MIN_Y {
        let below, bok = get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if bok && below != blocks::AIR {
            let soul_soil = blocks::id_by_name("minecraft:soul_soil");
            if soul_soil != blocks::AIR && below == soul_soil {
                let blue_ice = blocks::id_by_name("minecraft:blue_ice");
                if blue_ice != blocks::AIR {
                    for d in 5 {
                        let nb, nok = get_block_if_loaded_dim(w, dim, x + dx5[d], y + dy5[d], z + dz5[d]);
                        if nok && nb == blue_ice {
                            let basalt = blocks::id_by_name("minecraft:basalt");
                            if basalt != blocks::AIR {
                                let _ = set_block_dim_raw(w, dim, x, y, z, basalt);
                                return true;
                            }
                        }
                    }
                }
            }
        }
    }
    return false;
}

fn set_block_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16) {
    if !set_block_dim_raw(w, dim, x, y, z, state) { return; }

    // Immediate Vanilla LiquidBlock.onPlace / neighborChanged lava reactions.
    if is_lava_state(state) {
        let _ = try_react_lava_at(w, dim, x, y, z);
    } else if is_water_state(state) {
        // Water placed at (x, y, z) is UP/+X/-X/+Z/-Z relative to lava at (DOWN, -X, +X, -Z, +Z).
        let rdx: i32[5] = [0, 1, -1, 0, 0];
        let rdy: i32[5] = [-1, 0, 0, 0, 0];
        let rdz: i32[5] = [0, 0, 0, 1, -1];
        for d in 5 {
            let _ = try_react_lava_at(w, dim, x + rdx[d], y + rdy[d], z + rdz[d]);
        }
    } else if state != blocks::AIR {
        // Only check basalt reactions when an adjacent loaded cell is actually lava.
        let adx: i32[6] = [1, -1, 0, 0, 0, 0];
        let ady: i32[6] = [0, 0, 1, -1, 0, 0];
        let adz: i32[6] = [0, 0, 0, 0, 1, -1];
        for d in 6 {
            let nx = x + adx[d];
            let ny = y + ady[d];
            let nz = z + adz[d];
            let nb, ok_nb = get_block_if_loaded_dim(w, dim, nx, ny, nz);
            if ok_nb && is_lava_state(nb) {
                let _ = try_react_lava_at(w, dim, nx, ny, nz);
            }
        }
    }
}

fn set_block(w: World&, x: i32, y: i32, z: i32, state: u16) {
    set_block_dim(w, DIM_OVERWORLD, x, y, z, state);
}

fn surface_y_dim(w: World&, dim: i32, x: i32, z: i32) -> i32 {
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk_dim(w, dim, cx, cz);
    return chunk::surface_y(w.chunks[idx], x - cx * 16, z - cz * 16);
}

fn surface_y(w: World&, x: i32, z: i32) -> i32 {
    return surface_y_dim(w, DIM_OVERWORLD, x, z);
}

fn is_valid_spawn_surface(top: u16) -> bool {
    if blocks::is_air_like(top) || blocks::is_fluid(top) { return false; }
    if top == blocks::ICE || top == blocks::CACTUS || top == blocks::LAVA || top == blocks::WATER { return false; }
    return blocks::is_solid(top);
}

// Compute safe dry spawn once and cache it. Accepts any valid non-water/non-ice solid surface > SEA_LEVEL.
fn find_safe_spawn(w: World&) -> i32, f64, i32 {
    if w.spawn_computed {
        return w.spawn_x, w.spawn_y, w.spawn_z;
    }
    if w.is_superflat {
        w.spawn_x = 0;
        w.spawn_y = terrain::SUPERFLAT_SPAWN_Y;
        w.spawn_z = 0;
        w.spawn_computed = true;
        return w.spawn_x, w.spawn_y, w.spawn_z;
    }
    var r: i32 = 0;
    while r <= 256 {
        var dz = -r;
        while dz <= r {
            var dx = -r;
            while dx <= r {
                if abs_i32(dx) == r || abs_i32(dz) == r {
                    let sy = surface_y(w, dx, dz);
                    let top = get_block(w, dx, sy, dz);
                    if sy > terrain::SEA_LEVEL && is_valid_spawn_surface(top) {
                        let feet = get_block(w, dx, sy + 1, dz);
                        let head = get_block(w, dx, sy + 2, dz);
                        if !blocks::is_solid(feet) && !blocks::is_solid(head) {
                            w.spawn_x = dx;
                            w.spawn_y = sy + 1;
                            w.spawn_z = dz;
                            w.spawn_computed = true;
                            return w.spawn_x, w.spawn_y, w.spawn_z;
                        }
                    }
                }
                dx += 8;
            }
            dz += 8;
        }
        r += 8;
    }
    let sy0 = surface_y(w, 0, 0);
    w.spawn_x = 0;
    w.spawn_y = sy0 + 1;
    w.spawn_z = 0;
    w.spawn_computed = true;
    return w.spawn_x, w.spawn_y, w.spawn_z;
}
