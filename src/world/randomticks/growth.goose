// Sapling-to-tree growth and crop age advancement helpers.
namespace randomticks;

import std;
import gameplay.blocks;
import world.chunk;
import world.world;
import world.randomticks.helpers;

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
