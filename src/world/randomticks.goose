// Vanilla random tick engine (randomTickSpeed = 3 per section per tick):
// grass light-gated survival/spread, leaf decay (6-block log BFS), snow/ice melting,
// farmland hydration/dehydration, fire spread/extinguish, crop/cactus/cane/mushroom growth.
// Strict loaded-chunk-only guard: never triggers new chunk generation.
namespace randomticks;

import std;
import gameplay.blocks;
import gameplay.item;
import world.chunk;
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
    if has_sub(leaf_name, "oak_leaves") { return item::id_by_name("minecraft:oak_sapling"); }
    if has_sub(leaf_name, "birch_leaves") { return item::id_by_name("minecraft:birch_sapling"); }
    if has_sub(leaf_name, "spruce_leaves") { return item::id_by_name("minecraft:spruce_sapling"); }
    if has_sub(leaf_name, "jungle_leaves") { return item::id_by_name("minecraft:jungle_sapling"); }
    if has_sub(leaf_name, "acacia_leaves") { return item::id_by_name("minecraft:acacia_sapling"); }
    if has_sub(leaf_name, "cherry_leaves") { return item::id_by_name("minecraft:cherry_sapling"); }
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
           name == "minecraft:bookshelf" || name == "minecraft:hay_block" || name == "minecraft:bamboo" ||
           name == "minecraft:dried_kelp_block" || name == "minecraft:bamboo_block";
}

fn is_crop_name(name: const u8[:]) -> bool {
    return name == "minecraft:wheat" || name == "minecraft:carrots" ||
           name == "minecraft:potatoes" || name == "minecraft:beetroots";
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

    if id == blocks::GRASS_BLOCK {
        let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
        if !aok { return; }
        let light_above = effective_light(w, x, y + 1, z);
        if blocks::light_opacity(above) >= 15 || blocks::is_fluid(above) || light_above < 4 {
            world::set_block(w, x, y, z, blocks::DIRT);
            return;
        }
        // Spread grass only when light >= 9
        if light_above >= 9 {
            for _ in 4 {
                let nx = x + (r.rand_int(3) as i32) - 1;
                let ny = y + (r.rand_int(5) as i32) - 3;
                let nz = z + (r.rand_int(3) as i32) - 1;
                let nb, nb_ok = world::get_block_if_loaded(w, nx, ny, nz);
                if nb_ok && nb == blocks::DIRT {
                    let nabove, na_ok = world::get_block_if_loaded(w, nx, ny + 1, nz);
                    if na_ok && blocks::light_opacity(nabove) < 15 && !blocks::is_fluid(nabove) && effective_light(w, nx, ny + 1, nz) >= 4 {
                        world::set_block(w, nx, ny, nz, blocks::GRASS_BLOCK);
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
    } else if id == blocks::FARMLAND {
        if !has_nearby_water(w, x, y, z) {
            let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
            if aok {
                var aname: u8[>..] = [];
                blocks::append_name(above, aname);
                if !is_crop_name(aname) {
                    world::set_block(w, x, y, z, blocks::DIRT);
                }
            }
        }
    } else if id == blocks::SUGAR_CANE || id == blocks::CACTUS {
        let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
        if aok && blocks::is_air_like(above) {
            var h: i32 = 1;
            while h < 3 {
                let below, bok = world::get_block_if_loaded(w, x, y - h, z);
                if !bok || below != id { break; }
                h++;
            }
            if h < 3 && r.rand_int(4) == 0 {
                world::set_block(w, x, y + 1, z, id);
            }
        }
    } else {
        var bname: u8[>..] = [];
        blocks::append_name(id, bname);
        if is_crop_name(bname) {
            if effective_light(w, x, y + 1, z) < 9 { return; }
            let below, bok = world::get_block_if_loaded(w, x, y - 1, z);
            if !bok { return; }
            var below_name: u8[>..] = [];
            blocks::append_name(below, below_name);
            if below_name != "minecraft:farmland" { return; }
            if r.rand_int(3) != 0 { return; }
            let max_age: i32 = if bname == "minecraft:beetroots" { 3 } else { 7 };
            let next_crop, ok_crop = advance_crop_age(id, max_age);
            if ok_crop && next_crop != id {
                world::set_block(w, x, y, z, next_crop);
            }
        } else if bname == "minecraft:fire" || bname == "minecraft:soul_fire" {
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
            if r.rand_int(5) == 0 {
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
