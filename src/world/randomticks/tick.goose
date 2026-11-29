// Random tick per-block execution and Overworld loaded-chunk driver.
namespace randomticks;

import std;
import gameplay.blocks;
import gameplay.item;
import world.chunk;
import world.weather;
import world.world;
import world.randomticks.helpers;
import world.randomticks.growth;

fn tick_block_collect_drops(w: world::World&, r: rng&, x: i32, y: i32, z: i32, out_drops: LeafDrop[>..]&) {
    let id, ok = world::get_block_if_loaded(w, x, y, z);
    if !ok || blocks::is_air_like(id) { return; }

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
        // Decay unsupported leaves (> 6 blocks from any log) and emit sapling/stick/apple drops
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        if !has_sub(st, "persistent=true") {
            if !has_nearby_log(w, x, y, z) {
                var lname: u8[>..] = [];
                blocks::append_name(id, lname);
                // 5% sapling drop
                if r.rand_int(20) == 0 {
                    let sap = leaf_sapling_item_id(lname);
                    if sap != item::ITEM_AIR {
                        out_drops.push(LeafDrop { x: x, y: y, z: z, item_id: sap, count: 1 });
                    }
                }
                // 2% stick drop
                if r.rand_int(50) == 0 {
                    let stick = item::id_by_name("minecraft:stick");
                    if stick != item::ITEM_AIR {
                        out_drops.push(LeafDrop { x: x, y: y, z: z, item_id: stick, count: 1 });
                    }
                }
                // 0.5% apple drop for oak & dark oak leaves
                if (has_sub(lname, "oak_leaves")) && r.rand_int(200) == 0 {
                    let apple = item::id_by_name("minecraft:apple");
                    if apple != item::ITEM_AIR {
                        out_drops.push(LeafDrop { x: x, y: y, z: z, item_id: apple, count: 1 });
                    }
                }
                world::set_block(w, x, y, z, blocks::AIR);
            }
        }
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

fn tick_world_collect_drops(w: world::World&, r: rng&, speed: i32, out_drops: LeafDrop[>..]&) {
    let sp = if speed > 0 { speed } else { DEFAULT_RANDOM_TICK_SPEED };
    let nchunks = w.chunks.len;
    for ci in nchunks {
        if w.chunks[ci].dim != world::DIM_OVERWORLD { continue; }
        let cx = w.chunks[ci].cx;
        let cz = w.chunks[ci].cz;
        for sec in chunk::SECTIONS {
            let unif, ublk = chunk::is_section_uniform_block(w.chunks[ci], sec);
            if unif && blocks::is_air_like(ublk) { continue; }
            for _ in sp {
                let lx = r.rand_int(16) as i32;
                let ly = chunk::MIN_Y + sec * 16 + (r.rand_int(16) as i32);
                let lz = r.rand_int(16) as i32;
                tick_block_collect_drops(w, r, cx * 16 + lx, ly, cz * 16 + lz, out_drops);
            }
        }
    }
}

fn tick_world(w: world::World&, r: rng&, speed: i32) {
    var unused: LeafDrop[>..] = [];
    tick_world_collect_drops(w, r, speed, unused);
}
