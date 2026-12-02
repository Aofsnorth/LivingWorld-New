// World Manager block queries, block mutation with lava/gravity/fluid/observer/support hooks,
// and safe spawn search.
namespace world;

import std;
import gameplay.blocks;
import world.chunk;
import world.terrain;
import world.world.types;
import world.world.scheduler;
import world.world.chunks;
import world.world.support;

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

fn update_bubble_column_at(w: World&, dim: i32, x: i32, y: i32, z: i32) {
    // Walk down through water/bubble column blocks to find the supporting block.
    var base_y = y;
    while base_y > chunk::MIN_Y {
        let cur, ok_c = get_block_if_loaded_dim(w, dim, x, base_y, z);
        if !ok_c { return; }
        if cur == blocks::WATER || blocks::is_bubble_column(cur) {
            base_y--;
        } else {
            break;
        }
    }
    let base, ok_b = get_block_if_loaded_dim(w, dim, x, base_y, z);
    if !ok_b { return; }

    let desired: u16 = if base == blocks::SOUL_SAND {
        blocks::BUBBLE_COLUMN_UP
    } else if base == blocks::MAGMA_BLOCK {
        blocks::BUBBLE_COLUMN_DRAG
    } else {
        blocks::WATER
    };

    var cy = base_y + 1;
    while cy <= chunk::MAX_Y {
        let blk, ok_u = get_block_if_loaded_dim(w, dim, x, cy, z);
        if !ok_u { break; }
        if desired != blocks::WATER {
            if blk == blocks::WATER || blocks::is_bubble_column(blk) {
                if blk != desired {
                    let _ = set_block_dim_raw(w, dim, x, cy, z, desired);
                }
                cy++;
            } else {
                break;
            }
        } else {
            if blocks::is_bubble_column(blk) {
                let _ = set_block_dim_raw(w, dim, x, cy, z, blocks::WATER);
                cy++;
            } else {
                break;
            }
        }
    }
}

fn is_snowy_top_state(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    if (id >= blocks::SNOW && id <= blocks::SNOW + 7) || id == blocks::SNOW_BLOCK { return true; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:powder_snow";
}

// Vanilla SnowyDirtBlock.updateShape: sync snowy=true/false on grass_block, mycelium,
// and podzol directly below (x, y, z) whenever the block above changes.
fn sync_snowy_dirt_below_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, above: u16) {
    if y <= chunk::MIN_Y { return; }
    let below, ok = get_block_if_loaded_dim(w, dim, x, y - 1, z);
    if !ok { return; }
    let is_grass = below == blocks::GRASS_BLOCK || below == blocks::GRASS_BLOCK - 1;
    let is_mycel = below == blocks::MYCELIUM || below == blocks::MYCELIUM - 1;
    var is_podzol = false;
    if !is_grass && !is_mycel {
        if blocks::is_air_like(below) || below == blocks::STONE || below == blocks::DIRT || below == blocks::BEDROCK {
            return;
        }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        if bname == "minecraft:podzol" {
            is_podzol = true;
        } else {
            return;
        }
    }
    let want_snowy = is_snowy_top_state(above);
    var target: u16 = below;
    if is_grass {
        target = if want_snowy { blocks::GRASS_BLOCK - 1 } else { blocks::GRASS_BLOCK };
    } else if is_mycel {
        target = if want_snowy { blocks::MYCELIUM - 1 } else { blocks::MYCELIUM };
    } else if is_podzol {
        let tid = blocks::id_by_state_str(
            if want_snowy { "minecraft:podzol[snowy=true]" } else { "minecraft:podzol[snowy=false]" },
        );
        if tid >= 0 {
            target = tid as u16;
        }
    }
    if target != below {
        let _ = set_block_dim_raw(w, dim, x, y - 1, z, target);
        let _ = trigger_adjacent_observers_dim(w, dim, x, y - 1, z);
    }
}

fn set_block_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16) {
    let old_state, _ = get_block_if_loaded_dim(w, dim, x, y, z);
    if !set_block_dim_raw(w, dim, x, y, z, state) { return; }

    // Notify observers watching (x, y, z) in exact vanilla WEST, EAST, DOWN, UP, NORTH, SOUTH order.
    let _ = trigger_adjacent_observers_dim(w, dim, x, y, z);

    // Vanilla SnowyDirtBlock.updateShape on (x, y - 1, z) when block above changes.
    sync_snowy_dirt_below_dim(w, dim, x, y, z, state);

    // Update Soul Sand / Magma Block bubble columns above or at this cell.
    if state == blocks::SOUL_SAND || state == blocks::MAGMA_BLOCK || state == blocks::WATER || blocks::is_bubble_column(state) {
        update_bubble_column_at(w, dim, x, y, z);
    } else {
        if y < chunk::MAX_Y {
            let above, ok_a = get_block_if_loaded_dim(w, dim, x, y + 1, z);
            if ok_a && (above == blocks::WATER || blocks::is_bubble_column(above)) {
                update_bubble_column_at(w, dim, x, y + 1, z);
            }
        }
    }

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
        let order = neighbor_update_order();
        for d in 6 {
            let off = order[d];
            let nx = x + off.dx;
            let ny = y + off.dy;
            let nz = z + off.dz;
            let nb, ok_nb = get_block_if_loaded_dim(w, dim, nx, ny, nz);
            if ok_nb && is_lava_state(nb) {
                let _ = try_react_lava_at(w, dim, nx, ny, nz);
            }
        }
    }

    // Queue vanilla BlockBehaviour.canSurvive cascade for the next world tick so immediate
    // drop-collecting callers (play_world_break / cascade_support_break_collect) still run first.
    if !blocks::is_air_like(old_state) {
        let support_capable = blocks::is_solid(old_state)
            || is_sugar_cane_block(old_state)
            || is_cactus_block(old_state)
            || blocks::is_water(old_state);
        let same_block = blocks::default_state_id(old_state) == blocks::default_state_id(state);
        if support_capable && !same_block {
            queue_support_check_dim(dim, x, y, z, false);
        }
    } else if blocks::is_solid(state) || is_lava_state(state) || is_cactus_block(state) {
        queue_support_check_dim(dim, x, y, z, true);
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

// Refresh the landing height at an already selected world spawn column.
fn safe_respawn_y(w: World&, x: i32, z: i32, fallback: f64) -> f64 {
    let top = surface_y(w, x, z);
    if is_valid_spawn_surface(get_block(w, x, top, z))
        && !blocks::is_solid(get_block(w, x, top + 1, z))
        && !blocks::is_solid(get_block(w, x, top + 2, z)) {
        return top + 1;
    }
    return fallback;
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
