// Vanilla random tick engine (randomTickSpeed = 3 per section per tick):
// grass light-gated survival/spread, leaf decay (6-block log BFS), snow/ice melting,
// farmland hydration/dehydration, fire spread/extinguish, crop/cactus/cane/mushroom growth.
// Strict loaded-chunk-only guard: never triggers new chunk generation.
namespace randomticks;

import std;
import gameplay.blocks;
import gameplay.item;
import world.chunk;
import world.weather;
import world.world;

const DEFAULT_RANDOM_TICK_SPEED: i32 = 3;

struct LeafDrop {
    x:       i32,
    y:       i32,
    z:       i32,
    item_id: u16,
    count:   u8,
}

fn leaf_sapling_item_id(leaf_name: const u8[:]) -> u16 {
    if has_sub(leaf_name, "dark_oak_leaves") { return item::id_by_name("minecraft:dark_oak_sapling"); }
    if has_sub(leaf_name, "pale_oak_leaves") { return item::id_by_name("minecraft:pale_oak_sapling"); }
    if has_sub(leaf_name, "oak_leaves") { return item::id_by_name("minecraft:oak_sapling"); }
    if has_sub(leaf_name, "birch_leaves") { return item::id_by_name("minecraft:birch_sapling"); }
    if has_sub(leaf_name, "spruce_leaves") { return item::id_by_name("minecraft:spruce_sapling"); }
    if has_sub(leaf_name, "jungle_leaves") { return item::id_by_name("minecraft:jungle_sapling"); }
    if has_sub(leaf_name, "acacia_leaves") { return item::id_by_name("minecraft:acacia_sapling"); }
    if has_sub(leaf_name, "cherry_leaves") { return item::id_by_name("minecraft:cherry_sapling"); }
    if has_sub(leaf_name, "poplar_leaves") { return item::id_by_name("minecraft:poplar_sapling"); }
    if has_sub(leaf_name, "mangrove_leaves") { return item::id_by_name("minecraft:mangrove_propagule"); }
    return item::ITEM_AIR;
}

fn has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn ends_with(hay: const u8[:], suf: const u8[:]) -> bool {
    if suf.len == 0 || hay.len < suf.len { return false; }
    return hay[hay.len - suf.len..hay.len] == suf;
}

fn is_log_block(id: u16) -> bool {
    if id == blocks::OAK_LOG { return true; }
    if blocks::is_air_like(id) || !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_sub(name, "_log") || has_sub(name, "_wood") || has_sub(name, "_stem");
}

fn is_flammable(name: const u8[:]) -> bool {
    if name == "minecraft:target" || name == "minecraft:cave_vines" { return false; }
    return has_sub(name, "_planks") || has_sub(name, "_slab") || has_sub(name, "_log") ||
           has_sub(name, "_wood") || has_sub(name, "_leaves") || has_sub(name, "_wool") ||
           has_sub(name, "_carpet") || has_sub(name, "_fence") ||
           name == "minecraft:bookshelf" || name == "minecraft:hay_block" || name == "minecraft:bamboo" ||
           name == "minecraft:dried_kelp_block" || name == "minecraft:bamboo_block" ||
           name == "minecraft:straw_bed" || name == "minecraft:red_shrub" ||
           name == "minecraft:short_grass" || name == "minecraft:tall_grass" ||
           name == "minecraft:vine" || name == "minecraft:tnt" ||
           name == "minecraft:coal_block" || name == "minecraft:composter" ||
           name == "minecraft:lectern" || name == "minecraft:scaffolding" ||
           name == "minecraft:moss_block" || name == "minecraft:moss_carpet";
}

fn is_infiniburn_block(id: u16) -> bool {
    if id == blocks::NETHERRACK { return true; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:netherrack" || name == "minecraft:magma_block";
}

fn is_soul_fire_base(id: u16) -> bool {
    if id == blocks::SOUL_SAND { return true; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:soul_sand" || name == "minecraft:soul_soil";
}

fn is_exposed_to_sky(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let cx = world::floor_div16(x);
    let cz = world::floor_div16(z);
    let idx = world::find_chunk(w, cx, cz);
    if idx < 0 { return false; }
    let mb = chunk::motion_blocking_y(w.chunks[idx], x - cx * 16, z - cz * 16);
    return y > mb;
}

fn is_cold_biome(biome_id: u8) -> bool {
    var bname: u8[>..] = [];
    blocks::append_biome_name(biome_id, bname);
    return has_sub(bname, "snowy_") || has_sub(bname, "frozen_") ||
           has_sub(bname, "ice_spikes") || has_sub(bname, "grove") ||
           has_sub(bname, "jagged_peaks");
}

fn is_crop_name(name: const u8[:]) -> bool {
    return name == "minecraft:wheat" || name == "minecraft:carrots" ||
           name == "minecraft:potatoes" || name == "minecraft:beetroots";
}

fn is_growable_sapling(name: const u8[:]) -> bool {
    if !ends_with(name, "_sapling") { return false; }
    if name == "minecraft:bamboo_sapling" || has_sub(name, "potted_") { return false; }
    return true;
}

fn sapling_wood_blocks(sapling_name: const u8[:]) -> u16, u16 {
    if sapling_name == "minecraft:birch_sapling" {
        return blocks::id_by_name("minecraft:birch_log"), blocks::id_by_state_str("minecraft:birch_leaves[distance=1,persistent=false,waterlogged=false]") as u16;
    }
    if sapling_name == "minecraft:spruce_sapling" {
        return blocks::id_by_name("minecraft:spruce_log"), blocks::id_by_state_str("minecraft:spruce_leaves[distance=1,persistent=false,waterlogged=false]") as u16;
    }
    if sapling_name == "minecraft:jungle_sapling" {
        return blocks::id_by_name("minecraft:jungle_log"), blocks::id_by_state_str("minecraft:jungle_leaves[distance=1,persistent=false,waterlogged=false]") as u16;
    }
    if sapling_name == "minecraft:acacia_sapling" {
        return blocks::id_by_name("minecraft:acacia_log"), blocks::id_by_state_str("minecraft:acacia_leaves[distance=1,persistent=false,waterlogged=false]") as u16;
    }
    if sapling_name == "minecraft:dark_oak_sapling" {
        return blocks::id_by_name("minecraft:dark_oak_log"), blocks::id_by_state_str("minecraft:dark_oak_leaves[distance=1,persistent=false,waterlogged=false]") as u16;
    }
    if sapling_name == "minecraft:cherry_sapling" {
        return blocks::id_by_name("minecraft:cherry_log"), blocks::id_by_state_str("minecraft:cherry_leaves[distance=1,persistent=false,waterlogged=false]") as u16;
    }
    if sapling_name == "minecraft:poplar_sapling" {
        return blocks::id_by_name("minecraft:poplar_log"), blocks::id_by_state_str("minecraft:orange_poplar_leaves[distance=1,persistent=false,waterlogged=false]") as u16;
    }
    if sapling_name == "minecraft:pale_oak_sapling" {
        return blocks::id_by_name("minecraft:pale_oak_log"), blocks::id_by_state_str("minecraft:pale_oak_leaves[distance=1,persistent=false,waterlogged=false]") as u16;
    }
    let oak_l = blocks::id_by_state_str("minecraft:oak_leaves[distance=1,persistent=false,waterlogged=false]");
    return blocks::OAK_LOG, if oak_l >= 0 { oak_l as u16 } else { blocks::OAK_LEAVES };
}

fn try_grow_sapling_tree(w: world::World&, r: rng&, x: i32, y: i32, z: i32, sapling_name: const u8[:]) -> bool {
    let trunk_h: i32 = 4 + (r.rand_int(2) as i32); // 4 or 5 blocks
    if y + trunk_h + 2 > chunk::MAX_Y { return false; }
    // Verify vertical clearance along trunk
    var dy: i32 = 1;
    while dy <= trunk_h + 1 {
        let b, ok = world::get_block_if_loaded(w, x, y + dy, z);
        if !ok || (!blocks::is_air_like(b) && !blocks::is_leaves(b)) { return false; }
        dy++;
    }
    let log_id, leaf_id = sapling_wood_blocks(sapling_name);
    if log_id == blocks::AIR { return false; }

    // Turn grass below trunk to dirt
    let below, bok = world::get_block_if_loaded(w, x, y - 1, z);
    if bok && below == blocks::GRASS_BLOCK {
        world::set_block(w, x, y - 1, z, blocks::DIRT);
    }

    // Place leaf canopy (2 layers of radius 2, top 2 layers of radius 1)
    var ly: i32 = trunk_h - 2;
    while ly <= trunk_h + 1 {
        let rad: i32 = if ly >= trunk_h { 1 } else { 2 };
        var dz: i32 = -rad;
        while dz <= rad {
            var dx: i32 = -rad;
            while dx <= rad {
                if !(ly == trunk_h + 1 && dx != 0 && dz != 0) {
                    let cur, cok = world::get_block_if_loaded(w, x + dx, y + ly, z + dz);
                    if cok && blocks::is_air_like(cur) {
                        world::set_block(w, x + dx, y + ly, z + dz, leaf_id);
                    }
                }
                dx++;
            }
            dz++;
        }
        ly++;
    }

    // Place trunk
    for ty in trunk_h {
        world::set_block(w, x, y + ty, z, log_id);
    }
    return true;
}

fn is_sugar_cane_state(id: u16) -> bool {
    return id >= blocks::SUGAR_CANE && id < blocks::SUGAR_CANE + 16;
}

fn is_cactus_state(id: u16) -> bool {
    return id >= blocks::CACTUS && id < blocks::CACTUS + 16;
}

fn is_cactus_crowded_at(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];
    for d in 4 {
        let nb, ok = world::get_block_if_loaded(w, x + dx4[d], y, z + dz4[d]);
        if !ok { return true; }
        if blocks::is_solid(nb) || is_cactus_state(nb) { return true; }
    }
    return false;
}

fn is_mushroom_soil(name: const u8[:]) -> bool {
    return name == "minecraft:dirt" || name == "minecraft:podzol" || name == "minecraft:mycelium" ||
           name == "minecraft:crimson_nylium" || name == "minecraft:warped_nylium" ||
           name == "minecraft:coarse_dirt" || name == "minecraft:grass_block";
}

fn advance_crop_age(id: u16, max_age: i32) -> u16, bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    var cur_age: i32 = 0;
    while cur_age < max_age {
        var old_p: u8[>..] = [];
        format(old_p, "age=", cur_age);
        var pos: i64 = -1;
        var i:   i64 = 0;
        while i + old_p.len <= st.len {
            if st[i..i + old_p.len] == old_p {
                pos = i;
                break;
            }
            i++;
        }
        if pos >= 0 {
            var new_p: u8[>..] = [];
            format(new_p, "age=", cur_age + 1);
            var next: u8[>..] = [];
            next.append(st[..pos]);
            next.append(new_p);
            next.append(st[pos + old_p.len..]);
            let nid = blocks::id_by_state_str(next);
            if nid >= 0 { return nid as u16, true; }
            return id, false;
        }
        cur_age++;
    }
    return id, false;
}

struct LeafNode {
    x:    i32,
    y:    i32,
    z:    i32,
    dist: u8,
}

// Bounded 6-block BFS checking whether a leaf block is connected to a log within 6 blocks.
fn has_nearby_log(w: world::World&, sx: i32, sy: i32, sz: i32) -> bool {
    var q: LeafNode[>..] = [];
    q.push(LeafNode { x: sx, y: sy, z: sz, dist: 0 });
    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    var head: i64 = 0;
    while head < q.len && head < 256 {
        let cur = q[head];
        head++;
        if cur.dist >= 6 { continue; }
        for d in 6 {
            let nx = cur.x + dx6[d];
            let ny = cur.y + dy6[d];
            let nz = cur.z + dz6[d];
            let nb, ok = world::get_block_if_loaded(w, nx, ny, nz);
            if !ok { return true; } // unloaded neighbor: assume supported to avoid false decay
            if is_log_block(nb) { return true; }
            if blocks::is_leaves(nb) && cur.dist + 1 < 6 {
                var seen = false;
                for prev in q {
                    if prev.x == nx && prev.y == ny && prev.z == nz {
                        seen = true;
                        break;
                    }
                }
                if !seen {
                    q.push(LeafNode { x: nx, y: ny, z: nz, dist: cur.dist + 1 });
                }
            }
        }
    }
    return false;
}

fn has_nearby_water(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    var dz: i32 = -4;
    while dz <= 4 {
        var dx: i32 = -4;
        while dx <= 4 {
            var dy: i32 = 0;
            while dy <= 1 {
                let b, ok = world::get_block_if_loaded(w, x + dx, y + dy, z + dz);
                if ok && blocks::is_water(b) { return true; }
                dy++;
            }
            dx++;
        }
        dz++;
    }
    return false;
}

fn effective_light(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    let sl = world::get_sky_light_if_loaded(w, x, y, z);
    let bl = world::get_block_light_if_loaded(w, x, y, z);
    return if sl > bl { sl } else { bl };
}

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
