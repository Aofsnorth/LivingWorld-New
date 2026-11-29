// Random tick constants, drop/BFS types, block/biome predicates, and neighborhood queries.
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

struct LeafNode {
    x:    i32,
    y:    i32,
    z:    i32,
    dist: u8,
}

struct PendingLeaf {
    dim: i32,
    x:   i32,
    y:   i32,
    z:   i32,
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
    if has_sub(leaf_name, "flowering_azalea_leaves") { return item::id_by_name("minecraft:flowering_azalea"); }
    if has_sub(leaf_name, "azalea_leaves") { return item::id_by_name("minecraft:azalea"); }
    if has_sub(leaf_name, "mangrove_leaves") { return item::id_by_name("minecraft:mangrove_propagule"); }
    return item::ITEM_AIR;
}

fn is_persistent_leaf(id: u16) -> bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    return has_sub(st, "persistent=true");
}

fn is_log_block(id: u16) -> bool {
    if id == blocks::OAK_LOG { return true; }
    if blocks::is_air_like(id) || !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_sub(name, "_log") || has_sub(name, "_wood") || has_sub(name, "_stem") || has_sub(name, "_hyphae");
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

// Bounded 6-block BFS checking whether a leaf block is connected to a log within 6 blocks.
fn has_nearby_log_dim(w: world::World&, dim: i32, sx: i32, sy: i32, sz: i32) -> bool {
    var q: LeafNode[>..] = [];
    q.push(LeafNode { x: sx, y: sy, z: sz, dist: 0 });
    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    var head: i64 = 0;
    while head < q.len && head < 512 {
        let cur = q[head];
        head++;
        if cur.dist >= 6 { continue; }
        for d in 6 {
            let nx = cur.x + dx6[d];
            let ny = cur.y + dy6[d];
            let nz = cur.z + dz6[d];
            let nb, ok = world::get_block_if_loaded_dim(w, dim, nx, ny, nz);
            if !ok { return true; } // unloaded neighbor: assume supported to avoid false decay
            if is_log_block(nb) { return true; }
            if blocks::is_leaves(nb) && cur.dist + 1 < 6 && q.len < 512 {
                var seen = false;
                for &prev in q {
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

fn has_nearby_log(w: world::World&, sx: i32, sy: i32, sz: i32) -> bool {
    return has_nearby_log_dim(w, world::DIM_OVERWORLD, sx, sy, sz);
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
