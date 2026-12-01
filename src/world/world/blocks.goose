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

fn set_block_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16) {
    if !set_block_dim_raw(w, dim, x, y, z, state) { return; }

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

// ============================================================================
// Shared Vanilla Block Placement Validation Helpers (Java + Bedrock)
// ============================================================================

fn place_str_ends_with(s: const u8[:], suf: const u8[:]) -> bool {
    if suf.len == 0 || s.len < suf.len { return false; }
    return s[s.len - suf.len..s.len] == suf;
}

fn place_str_has_sub(s: const u8[:], sub: const u8[:]) -> bool {
    if sub.len == 0 { return true; }
    if s.len < sub.len { return false; }
    var i: i64 = 0;
    while i + sub.len <= s.len {
        if s[i..i + sub.len] == sub { return true; }
        i++;
    }
    return false;
}

fn get_sky_light_if_loaded_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    if dim == DIM_NETHER || dim == DIM_END { return 0; }
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return 15; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk_dim(w, dim, cx, cz);
    if idx < 0 { return 15; }
    return chunk::get_sky_light_idx(w.chunks[idx], chunk::block_index(x - cx * 16, y, z - cz * 16));
}

fn get_block_light_if_loaded_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return 0; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk_dim(w, dim, cx, cz);
    if idx < 0 { return 0; }
    return chunk::get_block_light_idx(w.chunks[idx], chunk::block_index(x - cx * 16, y, z - cz * 16));
}

fn is_farmland_block(id: u16) -> bool {
    return id >= blocks::FARMLAND && id <= blocks::FARMLAND + 7;
}

fn is_sugar_cane_block(id: u16) -> bool {
    return id >= blocks::SUGAR_CANE && id < blocks::SUGAR_CANE + 16;
}

fn is_cactus_block(id: u16) -> bool {
    return id >= blocks::CACTUS && id < blocks::CACTUS + 16;
}

// Vanilla valid soil for saplings, propagules, azaleas, flowers, grasses, ferns, bushes, and sweet berries.
fn is_valid_soil_block(id: u16) -> bool {
    if id == blocks::DIRT || id == blocks::GRASS_BLOCK || is_farmland_block(id) {
        return true;
    }
    if blocks::is_air_like(id) || !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:dirt"
        || name == "minecraft:grass_block"
        || name == "minecraft:podzol"
        || name == "minecraft:coarse_dirt"
        || name == "minecraft:rooted_dirt"
        || name == "minecraft:moss_block"
        || name == "minecraft:pale_moss_block"
        || name == "minecraft:mud"
        || name == "minecraft:muddy_mangrove_roots"
        || name == "minecraft:farmland";
}

fn is_terracotta_name(name: const u8[:]) -> bool {
    return name == "minecraft:terracotta" || place_str_ends_with(name, "_terracotta");
}

fn is_sapling_or_azalea_name(name: const u8[:]) -> bool {
    if name == "minecraft:mangrove_propagule"
        || name == "minecraft:azalea"
        || name == "minecraft:flowering_azalea" {
        return true;
    }
    if place_str_ends_with(name, "_sapling")
        && name != "minecraft:bamboo_sapling"
        && !place_str_has_sub(name, "potted_") {
        return true;
    }
    return false;
}

fn is_crop_block_name(name: const u8[:]) -> bool {
    return name == "minecraft:wheat"
        || name == "minecraft:carrots"
        || name == "minecraft:potatoes"
        || name == "minecraft:beetroots"
        || name == "minecraft:melon_stem"
        || name == "minecraft:pumpkin_stem"
        || name == "minecraft:attached_melon_stem"
        || name == "minecraft:attached_pumpkin_stem"
        || name == "minecraft:torchflower_crop"
        || name == "minecraft:pitcher_crop";
}

fn is_plant_ground_name(name: const u8[:]) -> bool {
    return name == "minecraft:short_grass"
        || name == "minecraft:tall_grass"
        || name == "minecraft:fern"
        || name == "minecraft:large_fern"
        || name == "minecraft:bush"
        || name == "minecraft:firefly_bush"
        || name == "minecraft:red_shrub"
        || name == "minecraft:sweet_berry_bush"
        || name == "minecraft:dandelion"
        || name == "minecraft:poppy"
        || name == "minecraft:blue_orchid"
        || name == "minecraft:allium"
        || name == "minecraft:azure_bluet"
        || name == "minecraft:red_tulip"
        || name == "minecraft:orange_tulip"
        || name == "minecraft:white_tulip"
        || name == "minecraft:pink_tulip"
        || name == "minecraft:oxeye_daisy"
        || name == "minecraft:cornflower"
        || name == "minecraft:lily_of_the_valley"
        || name == "minecraft:torchflower"
        || name == "minecraft:closed_eyeblossom"
        || name == "minecraft:open_eyeblossom"
        || name == "minecraft:sunflower"
        || name == "minecraft:lilac"
        || name == "minecraft:rose_bush"
        || name == "minecraft:peony"
        || name == "minecraft:pink_petals"
        || name == "minecraft:wildflowers"
        || name == "minecraft:pitcher_plant";
}

// Returns true for full-cube sturdy solid blocks (rejects slabs unless double, stairs, fences, walls,
// leaves, glass, doors, trapdoors, carpets, panes, partial blocks, air, and fluids).
fn is_full_solid_block(id: u16) -> bool {
    if !blocks::is_solid(id) || blocks::is_air_like(id) || blocks::is_fluid(id) || blocks::is_leaves(id) {
        return false;
    }
    if id == blocks::STONE || id == blocks::DIRT || id == blocks::GRASS_BLOCK || id == blocks::COBBLESTONE
        || id == blocks::OAK_PLANKS || id == blocks::BEDROCK || id == blocks::SAND || id == blocks::RED_SAND
        || id == blocks::GRAVEL || id == blocks::OAK_LOG || id == blocks::OBSIDIAN || id == blocks::NETHERRACK
        || id == blocks::DEEPSLATE || id == blocks::SNOW_BLOCK || id == blocks::CRAFTING_TABLE
        || id == blocks::FURNACE || id == blocks::FURNACE_LIT || id == blocks::GLOWSTONE
        || id == blocks::END_STONE || id == blocks::MYCELIUM || id == blocks::SOUL_SAND
        || id == blocks::MAGMA_BLOCK {
        return true;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:sea_lantern" || name == "minecraft:jack_o_lantern" {
        return true;
    }
    if place_str_ends_with(name, "_slab") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return place_str_has_sub(st, "type=double");
    }
    if name == "minecraft:snow" {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return place_str_has_sub(st, "layers=8");
    }
    if place_str_ends_with(name, "_stairs")
        || place_str_ends_with(name, "_fence")
        || place_str_ends_with(name, "_fence_gate")
        || place_str_ends_with(name, "_wall")
        || place_str_ends_with(name, "_door")
        || place_str_ends_with(name, "_trapdoor")
        || place_str_ends_with(name, "_pane")
        || place_str_ends_with(name, "_bed")
        || place_str_ends_with(name, "_carpet")
        || place_str_ends_with(name, "_pressure_plate")
        || place_str_ends_with(name, "_button")
        || place_str_ends_with(name, "_sign")
        || place_str_ends_with(name, "_banner")
        || place_str_ends_with(name, "_head")
        || place_str_ends_with(name, "_skull")
        || place_str_ends_with(name, "_glass")
        || place_str_ends_with(name, "_candle")
        || place_str_ends_with(name, "_anvil")
        || place_str_ends_with(name, "_chest")
        || place_str_ends_with(name, "_campfire")
        || place_str_ends_with(name, "_lantern")
        || place_str_ends_with(name, "_torch")
        || place_str_ends_with(name, "_rail")
        || place_str_ends_with(name, "_cauldron")
        || place_str_ends_with(name, "_bars")
        || place_str_ends_with(name, "_chain") {
        return false;
    }
    if name == "minecraft:glass"
        || name == "minecraft:tinted_glass"
        || name == "minecraft:ice"
        || name == "minecraft:frosted_ice"
        || name == "minecraft:cactus"
        || name == "minecraft:farmland"
        || name == "minecraft:dirt_path"
        || name == "minecraft:chest"
        || name == "minecraft:ender_chest"
        || name == "minecraft:trapped_chest"
        || name == "minecraft:enchanting_table"
        || name == "minecraft:anvil"
        || name == "minecraft:brewing_stand"
        || name == "minecraft:cauldron"
        || name == "minecraft:hopper"
        || name == "minecraft:composter"
        || name == "minecraft:lectern"
        || name == "minecraft:grindstone"
        || name == "minecraft:stonecutter"
        || name == "minecraft:bell"
        || name == "minecraft:campfire"
        || name == "minecraft:cake"
        || name == "minecraft:flower_pot"
        || name == "minecraft:iron_bars"
        || name == "minecraft:chain"
        || name == "minecraft:scaffolding"
        || name == "minecraft:end_rod"
        || name == "minecraft:lightning_rod"
        || name == "minecraft:pointed_dripstone"
        || name == "minecraft:amethyst_cluster"
        || name == "minecraft:large_amethyst_bud"
        || name == "minecraft:medium_amethyst_bud"
        || name == "minecraft:small_amethyst_bud"
        || name == "minecraft:dragon_egg"
        || name == "minecraft:beacon"
        || name == "minecraft:conduit"
        || name == "minecraft:daylight_detector"
        || name == "minecraft:decorated_pot"
        || name == "minecraft:bamboo"
        || name == "minecraft:azalea"
        || name == "minecraft:flowering_azalea"
        || name == "minecraft:big_dripleaf"
        || name == "minecraft:sniffer_egg"
        || name == "minecraft:turtle_egg"
        || name == "minecraft:sea_pickle"
        || name == "minecraft:chorus_plant"
        || name == "minecraft:chorus_flower"
        || name == "minecraft:end_portal_frame"
        || name == "minecraft:barrier" {
        return false;
    }
    return true;
}

fn is_sturdy_top_support(id: u16) -> bool {
    if is_full_solid_block(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:hopper" || name == "minecraft:scaffolding" { return true; }
    if place_str_ends_with(name, "_slab") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return place_str_has_sub(st, "type=top") || place_str_has_sub(st, "type=double");
    }
    if place_str_ends_with(name, "_stairs") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return place_str_has_sub(st, "half=top");
    }
    if place_str_ends_with(name, "_trapdoor") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return place_str_has_sub(st, "half=top") && place_str_has_sub(st, "open=false");
    }
    return false;
}

fn is_sturdy_bottom_support(id: u16) -> bool {
    if is_full_solid_block(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if place_str_ends_with(name, "_slab") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return place_str_has_sub(st, "type=bottom") || place_str_has_sub(st, "type=double");
    }
    if place_str_ends_with(name, "_stairs") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return place_str_has_sub(st, "half=bottom");
    }
    if place_str_ends_with(name, "_trapdoor") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return place_str_has_sub(st, "half=bottom") && place_str_has_sub(st, "open=false");
    }
    return false;
}

fn is_center_top_support(id: u16) -> bool {
    if is_sturdy_top_support(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return place_str_ends_with(name, "_fence")
        || place_str_ends_with(name, "_wall")
        || place_str_ends_with(name, "_anvil")
        || name == "minecraft:anvil"
        || place_str_ends_with(name, "_glass")
        || name == "minecraft:glass"
        || name == "minecraft:tinted_glass"
        || name == "minecraft:iron_bars"
        || name == "minecraft:chain"
        || name == "minecraft:end_rod"
        || name == "minecraft:lightning_rod";
}

fn is_center_bottom_support(id: u16) -> bool {
    if is_sturdy_bottom_support(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return place_str_ends_with(name, "_fence")
        || place_str_ends_with(name, "_wall")
        || place_str_ends_with(name, "_glass")
        || name == "minecraft:glass"
        || name == "minecraft:tinted_glass"
        || name == "minecraft:iron_bars"
        || name == "minecraft:chain"
        || name == "minecraft:end_rod"
        || name == "minecraft:lightning_rod";
}

fn is_full_side_support(id: u16) -> bool {
    return is_full_solid_block(id);
}

fn state_facing_xz(st: const u8[:]) -> i32, i32, bool {
    if place_str_has_sub(st, "facing=north") { return 0, -1, true; }
    if place_str_has_sub(st, "facing=south") { return 0, 1, true; }
    if place_str_has_sub(st, "facing=west") { return -1, 0, true; }
    if place_str_has_sub(st, "facing=east") { return 1, 0, true; }
    return 0, 0, false;
}

// Validates vanilla block placement support rules (soil, farmland, water, sand, light, supporting faces).
// `face` is the clicked face (0=DOWN, 1=UP, 2=NORTH, 3=SOUTH, 4=WEST, 5=EAST, or -1 if unspecified).
fn can_place_block_support_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16, face: i32) -> bool {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return false; }
    if blocks::is_air_like(state) { return true; }

    var name: u8[>..] = [];
    blocks::append_name(state, name);
    let below = if y > chunk::MIN_Y { get_block_dim(w, dim, x, y - 1, z) } else { blocks::AIR };
    let above = if y < chunk::MAX_Y { get_block_dim(w, dim, x, y + 1, z) } else { blocks::AIR };

    // 1. Saplings, mangrove propagules, and azaleas -> valid soil only
    if is_sapling_or_azalea_name(name) {
        return y > chunk::MIN_Y && is_valid_soil_block(below);
    }

    // 2. Bamboo -> valid soil, sand, red_sand, gravel, or bamboo
    if name == "minecraft:bamboo" || name == "minecraft:bamboo_sapling" {
        if y <= chunk::MIN_Y { return false; }
        if is_valid_soil_block(below) || below == blocks::SAND || below == blocks::RED_SAND || below == blocks::GRAVEL {
            return true;
        }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return bname == "minecraft:bamboo" || bname == "minecraft:bamboo_sapling";
    }

    // 3. Crops -> farmland only
    if is_crop_block_name(name) {
        return y > chunk::MIN_Y && is_farmland_block(below);
    }

    // 4. Nether wart -> soul_sand only
    if name == "minecraft:nether_wart" {
        return y > chunk::MIN_Y && below == blocks::SOUL_SAND;
    }

    // 5. Sugar cane -> sugar_cane OR (soil/sand/mud adjacent to water)
    if name == "minecraft:sugar_cane" {
        if y <= chunk::MIN_Y { return false; }
        if is_sugar_cane_block(below) { return true; }
        let soil_ok = (is_valid_soil_block(below) && !is_farmland_block(below))
            || below == blocks::SAND
            || below == blocks::RED_SAND;
        if !soil_ok { return false; }
        let dx4: i32[4] = [1, -1, 0, 0];
        let dz4: i32[4] = [0, 0, 1, -1];
        for d in 4 {
            let nb = get_block_dim(w, dim, x + dx4[d], y - 1, z + dz4[d]);
            if is_water_state(nb) { return true; }
            var nname: u8[>..] = [];
            blocks::append_name(nb, nname);
            if nname == "minecraft:frosted_ice" { return true; }
        }
        return false;
    }

    // 6. Cactus -> sand/red_sand/cactus only, and no solid/lava/cactus horizontal neighbor
    if name == "minecraft:cactus" {
        if y <= chunk::MIN_Y { return false; }
        if below != blocks::SAND && below != blocks::RED_SAND && !is_cactus_block(below) {
            return false;
        }
        let dx4: i32[4] = [1, -1, 0, 0];
        let dz4: i32[4] = [0, 0, 1, -1];
        for d in 4 {
            let nb = get_block_dim(w, dim, x + dx4[d], y, z + dz4[d]);
            if blocks::is_solid(nb) || is_lava_state(nb) || is_cactus_block(nb) {
                return false;
            }
        }
        return true;
    }

    // 7. Lily pad -> on top of water or ice, into air
    if name == "minecraft:lily_pad" {
        if y <= chunk::MIN_Y { return false; }
        let existing = get_block_dim(w, dim, x, y, z);
        if !blocks::is_air_like(existing) { return false; }
        if (blocks::is_water(below) && !blocks::is_waterlogged(below)) || below == blocks::ICE {
            return true;
        }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return bname == "minecraft:frosted_ice";
    }

    // 8. Mushrooms -> full solid block + (mycelium/podzol/nylium OR light < 13)
    if name == "minecraft:brown_mushroom" || name == "minecraft:red_mushroom" {
        if y <= chunk::MIN_Y || !is_full_solid_block(below) { return false; }
        if below == blocks::MYCELIUM { return true; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        if bname == "minecraft:podzol"
            || bname == "minecraft:crimson_nylium"
            || bname == "minecraft:warped_nylium" {
            return true;
        }
        let sky = get_sky_light_if_loaded_dim(w, dim, x, y, z);
        let blk = get_block_light_if_loaded_dim(w, dim, x, y, z);
        let raw_light = if sky > blk { sky } else { blk };
        return raw_light < 13;
    }

    // 9. Dead bush / dry grass / wither rose / nether roots & fungi / general flowers & foliage
    if name == "minecraft:dead_bush" || name == "minecraft:short_dry_grass" || name == "minecraft:tall_dry_grass" {
        if y <= chunk::MIN_Y { return false; }
        if below == blocks::SAND || below == blocks::RED_SAND || is_valid_soil_block(below) { return true; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return is_terracotta_name(bname);
    }
    if name == "minecraft:wither_rose" {
        if y <= chunk::MIN_Y { return false; }
        if is_valid_soil_block(below) || below == blocks::NETHERRACK || below == blocks::SOUL_SAND { return true; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return bname == "minecraft:soul_soil";
    }
    if name == "minecraft:crimson_fungus"
        || name == "minecraft:warped_fungus"
        || name == "minecraft:crimson_roots"
        || name == "minecraft:warped_roots"
        || name == "minecraft:nether_sprouts" {
        if y <= chunk::MIN_Y { return false; }
        if is_valid_soil_block(below) || below == blocks::MYCELIUM { return true; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return bname == "minecraft:crimson_nylium"
            || bname == "minecraft:warped_nylium"
            || bname == "minecraft:soul_soil";
    }
    if is_plant_ground_name(name) {
        if y <= chunk::MIN_Y || !is_valid_soil_block(below) { return false; }
        if blocks::is_double_plant(state) {
            return y < chunk::MAX_Y && blocks::is_replaceable(above);
        }
        return true;
    }

    // 10. Wall torches -> sturdy full side face behind facing
    if name == "minecraft:wall_torch"
        || name == "minecraft:soul_wall_torch"
        || name == "minecraft:redstone_wall_torch"
        || name == "minecraft:copper_wall_torch" {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return is_full_side_support(sup);
    }

    // 11. Floor torches -> center top support below
    if name == "minecraft:torch"
        || name == "minecraft:soul_torch"
        || name == "minecraft:redstone_torch"
        || name == "minecraft:copper_torch" {
        return y > chunk::MIN_Y && is_center_top_support(below);
    }

    // 12. Lanterns -> center bottom support when hanging, center top support when standing
    if (name == "minecraft:lantern" || name == "minecraft:soul_lantern" || place_str_ends_with(name, "_lantern"))
        && name != "minecraft:sea_lantern"
        && name != "minecraft:jack_o_lantern" {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        if place_str_has_sub(st, "hanging=true") {
            return y < chunk::MAX_Y && is_center_bottom_support(above);
        }
        return y > chunk::MIN_Y && is_center_top_support(below);
    }

    // 13. Redstone wire, repeaters, comparators, rails -> sturdy full top face below
    if name == "minecraft:redstone_wire"
        || name == "minecraft:repeater"
        || name == "minecraft:comparator"
        || name == "minecraft:rail"
        || name == "minecraft:powered_rail"
        || name == "minecraft:detector_rail"
        || name == "minecraft:activator_rail" {
        return y > chunk::MIN_Y && is_sturdy_top_support(below);
    }

    // 14. Carpets -> non-air, non-fluid block below
    if place_str_ends_with(name, "_carpet") {
        return y > chunk::MIN_Y && !blocks::is_air_like(below) && !blocks::is_fluid(below);
    }

    // 15. Pressure plates -> center top support below
    if place_str_ends_with(name, "_pressure_plate") {
        return y > chunk::MIN_Y && is_center_top_support(below);
    }

    // 16. Doors -> sturdy top support below + replaceable cell above
    if place_str_ends_with(name, "_door") && !place_str_ends_with(name, "_trapdoor") {
        return y > chunk::MIN_Y && y < chunk::MAX_Y
            && is_sturdy_top_support(below)
            && blocks::is_replaceable(above);
    }

    // 17. Beds -> replaceable head cell in facing direction
    if place_str_ends_with(name, "_bed") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let head_blk = get_block_dim(w, dim, x + fdx, y, z + fdz);
        return blocks::is_replaceable(head_blk);
    }

    // 18. Levers and buttons -> sturdy supporting face matching floor/ceiling/wall
    if name == "minecraft:lever" || place_str_ends_with(name, "_button") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        if place_str_has_sub(st, "face=floor") {
            return y > chunk::MIN_Y && is_sturdy_top_support(below);
        }
        if place_str_has_sub(st, "face=ceiling") {
            return y < chunk::MAX_Y && is_sturdy_bottom_support(above);
        }
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return is_full_side_support(sup);
    }

    // 19. Ladders -> wall-only, full sturdy side face behind facing
    if name == "minecraft:ladder" {
        if face == 0 || face == 1 { return false; }
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return is_full_side_support(sup);
    }

    // 20. Signs and banners -> valid supporting block
    if place_str_ends_with(name, "_wall_hanging_sign") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let s1 = get_block_dim(w, dim, x + fdz, y, z + fdx);
        let s2 = get_block_dim(w, dim, x - fdz, y, z - fdx);
        return blocks::is_solid(s1) || blocks::is_solid(s2);
    }
    if place_str_ends_with(name, "_hanging_sign") {
        return y < chunk::MAX_Y && is_center_bottom_support(above);
    }
    if place_str_ends_with(name, "_wall_sign") || place_str_ends_with(name, "_wall_banner") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return blocks::is_solid(sup);
    }
    if place_str_ends_with(name, "_sign") || place_str_ends_with(name, "_banner") {
        return y > chunk::MIN_Y && blocks::is_solid(below);
    }

    // 21. Vines -> adjacent full side support, or full solid / vine above
    if name == "minecraft:vine" {
        if y < chunk::MAX_Y {
            if is_full_side_support(above) { return true; }
            var aname: u8[>..] = [];
            blocks::append_name(above, aname);
            if aname == "minecraft:vine" { return true; }
        }
        let dx4: i32[4] = [1, -1, 0, 0];
        let dz4: i32[4] = [0, 0, 1, -1];
        for d in 4 {
            let nb = get_block_dim(w, dim, x + dx4[d], y, z + dz4[d]);
            if is_full_side_support(nb) { return true; }
        }
        return false;
    }

    // 22. Snow layers -> sturdy top support below (not ice, packed_ice, or barrier)
    if name == "minecraft:snow" {
        if y <= chunk::MIN_Y { return false; }
        if below == blocks::ICE { return false; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        if bname == "minecraft:packed_ice" || bname == "minecraft:barrier" { return false; }
        if bname == "minecraft:honey_block" || bname == "minecraft:mud" || below == blocks::SOUL_SAND {
            return true;
        }
        return is_sturdy_top_support(below);
    }

    return true;
}

fn can_place_block_support(w: World&, x: i32, y: i32, z: i32, state: u16, face: i32) -> bool {
    return can_place_block_support_dim(w, DIM_OVERWORLD, x, y, z, state, face);
}
