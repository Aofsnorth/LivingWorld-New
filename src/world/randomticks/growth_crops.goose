// Java 26.3 crop, plant, farmland, sapling, and copper oxidation random-tick parity.
//
// Public invariants:
// - Pure crop/farmland helpers: `farmland_moisture` spans `[0..7]` (`0` for non-farmland); `parse_int_prop` returns
//   `fallback` on missing or non-numeric properties.
// - Dry farmland never reverts beneath `#maintains_farmland`; fence gates and `moving_piston` do not trample farmland.
namespace randomticks;

import std;
import gameplay.blocks;
import world.chunk;
import world.weather;
import world.world;
import world.randomticks.helpers;

fn str_starts_with(hay: const u8[:], pre: const u8[:]) -> bool {
    if pre.len == 0 || hay.len < pre.len { return false; }
    return hay[0..pre.len] == pre;
}

fn find_sub(hay: const u8[:], needle: const u8[:]) -> i64 {
    if needle.len == 0 || hay.len < needle.len { return -1; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return i; }
        i++;
    }
    return -1;
}

fn parse_int_prop(st: const u8[:], key_eq: const u8[:], fallback: i32) -> i32 {
    let pos = find_sub(st, key_eq);
    if pos < 0 { return fallback; }
    var i = pos + key_eq.len;
    if i >= st.len { return fallback; }
    var val:    i32 = 0;
    var digits: i32 = 0;
    while i < st.len {
        let ch = st[i];
        if ch < 48 || ch > 57 { break; }
        val = val * 10 + (ch - 48);
        digits++;
        i++;
    }
    if digits == 0 { return fallback; }
    return val;
}

fn is_farmland_state(id: u16) -> bool {
    return id >= blocks::FARMLAND && id <= blocks::FARMLAND + 7;
}

fn farmland_moisture(id: u16) -> i32 {
    if !is_farmland_state(id) { return 0; }
    return id - blocks::FARMLAND;
}

fn is_stem_name(name: const u8[:]) -> bool {
    return name == "minecraft:melon_stem" || name == "minecraft:pumpkin_stem";
}

// Vanilla BlockTags.MAINTAINS_FARMLAND (Java 26.3): dry farmland beneath these never reverts to dirt.
fn is_farmland_maintaining_crop(name: const u8[:]) -> bool {
    return is_crop_name(name) || is_stem_name(name) ||
           name == "minecraft:attached_melon_stem" ||
           name == "minecraft:attached_pumpkin_stem" ||
           name == "minecraft:torchflower_crop" ||
           name == "minecraft:torchflower" ||
           name == "minecraft:pitcher_crop" ||
           name == "minecraft:pitcher_plant";
}

// Vanilla FarmBlock.canSurvive: solid blocks above turn farmland to dirt, except fence gates and moving pistons.
fn is_farmland_solid_blocker(id: u16) -> bool {
    if !blocks::is_solid(id) { return false; }
    var aname: u8[>..] = [];
    blocks::append_name(id, aname);
    if ends_with(aname, "_fence_gate") || aname == "minecraft:moving_piston" {
        return false;
    }
    return true;
}

fn is_fruit_soil(name: const u8[:]) -> bool {
    return name == "minecraft:farmland" || name == "minecraft:dirt" ||
           name == "minecraft:coarse_dirt" || name == "minecraft:rooted_dirt" ||
           name == "minecraft:grass_block" || name == "minecraft:podzol" ||
           name == "minecraft:mycelium" || name == "minecraft:moss_block" ||
           name == "minecraft:pale_moss_block" || name == "minecraft:mud" ||
           name == "minecraft:muddy_mangrove_roots";
}

fn block_matches_name(w: world::World&, x: i32, y: i32, z: i32, expected: const u8[:]) -> bool {
    let nb, ok = world::get_block_if_loaded(w, x, y, z);
    if !ok || blocks::is_air_like(nb) { return false; }
    var nname: u8[>..] = [];
    blocks::append_name(nb, nname);
    return nname == expected;
}

// Vanilla CropBlock.getGrowthSpeed(Block, BlockGetter, BlockPos):
// - Base speed f = 1.0
// - 3x3 farmland below: +1.0 dry / +3.0 hydrated (moisture > 0); non-center cells divided by 4.0
// - Same-crop row penalty: if both N/S and E/W have same crop, OR any diagonal has same crop, f /= 2.0
fn crop_growth_speed(w: world::World&, x: i32, y: i32, z: i32, crop_name: const u8[:]) -> f32 {
    var f:  f32 = 1.0;
    var dx: i32 = -1;
    while dx <= 1 {
        var dz: i32 = -1;
        while dz <= 1 {
            var g: f32 = 0.0;
            let below, bok = world::get_block_if_loaded(w, x + dx, y - 1, z + dz);
            if bok && is_farmland_state(below) {
                g = 1.0;
                if farmland_moisture(below) > 0 {
                    g = 3.0;
                }
            }
            if dx != 0 || dz != 0 {
                g = g / 4.0;
            }
            f = f + g;
            dz++;
        }
        dx++;
    }

    let same_ew = block_matches_name(w, x - 1, y, z, crop_name) ||
                  block_matches_name(w, x + 1, y, z, crop_name);
    let same_ns = block_matches_name(w, x, y, z - 1, crop_name) ||
                  block_matches_name(w, x, y, z + 1, crop_name);
    if same_ew && same_ns {
        f = f / 2.0;
    } else {
        let same_diag = block_matches_name(w, x - 1, y, z - 1, crop_name) ||
                        block_matches_name(w, x + 1, y, z - 1, crop_name) ||
                        block_matches_name(w, x + 1, y, z + 1, crop_name) ||
                        block_matches_name(w, x - 1, y, z + 1, crop_name);
        if same_diag {
            f = f / 2.0;
        }
    }
    return f;
}

// Vanilla CropBlock.randomTick bound: (int)(25.0F / f) + 1; grows when nextInt(bound) == 0.
fn crop_growth_bound(speed: f32) -> i64 {
    if speed <= 0.0 { return 26; }
    let inv = (25.0 / speed) as i32;
    return inv + 1;
}

fn turn_farmland_to_dirt(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let id, ok = world::get_block_if_loaded(w, x, y, z);
    if !ok || !is_farmland_state(id) { return false; }
    world::set_block(w, x, y, z, blocks::DIRT);
    return true;
}

// Vanilla FarmBlock.fallOn trampling: turns farmland to dirt when fall_distance > 0.5 and mob_griefing allows.
fn trample_farmland(
    w:             world::World&,
    r:             rng&,
    x:             i32,
    y:             i32,
    z:             i32,
    fall_distance: f32,
    mob_griefing:  bool,
) -> bool {
    if !mob_griefing || fall_distance <= 0.5 { return false; }
    let id, ok = world::get_block_if_loaded(w, x, y, z);
    if !ok || !is_farmland_state(id) { return false; }
    let roll = (r.rand_int(10000) as f32) / 10000.0;
    if roll < fall_distance - 0.5 {
        world::set_block(w, x, y, z, blocks::DIRT);
        return true;
    }
    return false;
}

// Vanilla FarmBlock.randomTick: 4-block horizontal water radius / rain hydration, drying 7->0->dirt, solid-above -> dirt.
fn tick_farmland(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let id, ok = world::get_block_if_loaded(w, x, y, z);
    if !ok || !is_farmland_state(id) { return false; }
    let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
    if aok && is_farmland_solid_blocker(above) {
        world::set_block(w, x, y, z, blocks::DIRT);
        return true;
    }
    let moisture = farmland_moisture(id);
    let raining_here = w.weather_state.phase != weather::Phase.Clear && is_exposed_to_sky(w, x, y + 1, z);
    if has_nearby_water(w, x, y, z) || raining_here {
        if moisture < 7 {
            world::set_block(w, x, y, z, blocks::FARMLAND + 7);
        }
        return true;
    }
    if moisture > 0 {
        world::set_block(w, x, y, z, blocks::FARMLAND + ((moisture - 1) as u16));
        return true;
    }
    if aok {
        var aname: u8[>..] = [];
        blocks::append_name(above, aname);
        if !is_farmland_maintaining_crop(aname) {
            world::set_block(w, x, y, z, blocks::DIRT);
        }
    }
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

fn tick_sapling(w: world::World&, r: rng&, x: i32, y: i32, z: i32, sapling_name: const u8[:], id: u16) -> bool {
    if effective_light(w, x, y + 1, z) < 9 { return false; }
    if r.rand_int(7) != 0 { return false; }
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    if has_sub(st, "stage=0") {
        var next_st: u8[>..] = [];
        format(next_st, sapling_name, "[stage=1]");
        let nid = blocks::id_by_state_str(next_st);
        if nid >= 0 {
            world::set_block(w, x, y, z, nid as u16);
            return true;
        }
        return false;
    }
    return try_grow_sapling_tree(w, r, x, y, z, sapling_name);
}

fn advance_crop_age(id: u16, max_age: i32) -> u16, bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    var cur_age: i32 = 0;
    while cur_age < max_age {
        var old_p: u8[>..] = [];
        format(old_p, "age=", cur_age);
        let pos = find_sub(st, old_p);
        if pos >= 0 {
            let after_idx = pos + old_p.len;
            let is_exact = after_idx >= st.len || st[after_idx] < 48 || st[after_idx] > 57;
            if is_exact {
                var new_p: u8[>..] = [];
                format(new_p, "age=", cur_age + 1);
                var next: u8[>..] = [];
                next.append(st[..pos]);
                next.append(new_p);
                next.append(st[after_idx..]);
                let nid = blocks::id_by_state_str(next);
                if nid >= 0 { return nid as u16, true; }
                return id, false;
            }
        }
        cur_age++;
    }
    return id, false;
}

// Vanilla CropBlock / BeetrootBlock / StemBlock randomTick.
fn tick_crop(w: world::World&, r: rng&, x: i32, y: i32, z: i32, bname: const u8[:], id: u16) -> bool {
    if effective_light(w, x, y, z) < 9 { return false; }
    let is_beet = bname == "minecraft:beetroots";
    let is_stem = is_stem_name(bname);
    if is_beet && r.rand_int(3) == 0 { return false; }

    let speed = crop_growth_speed(w, x, y, z, bname);
    let bound = crop_growth_bound(speed);
    if r.rand_int(bound) != 0 { return false; }

    if !is_stem {
        let max_age: i32 = if is_beet { 3 } else { 7 };
        let next_id, ok = advance_crop_age(id, max_age);
        if ok && next_id != id {
            world::set_block(w, x, y, z, next_id);
            return true;
        }
        return false;
    }

    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    let cur_age = parse_int_prop(st, "age=", 0);
    if cur_age < 7 {
        let next_id, ok = advance_crop_age(id, 7);
        if ok && next_id != id {
            world::set_block(w, x, y, z, next_id);
            return true;
        }
        return false;
    }

    // Mature stem (age=7): pick 1 of 4 cardinal directions to spawn melon/pumpkin and attach stem.
    let dir = r.rand_int(4) as i32;
    let dx4: i32[4] = [0, 0, -1, 1];
    let dz4: i32[4] = [-1, 1, 0, 0];
    let tx = x + dx4[dir];
    let tz = z + dz4[dir];
    let target, tok = world::get_block_if_loaded(w, tx, y, tz);
    if !tok || !blocks::is_air_like(target) { return false; }
    let soil, sok = world::get_block_if_loaded(w, tx, y - 1, tz);
    if !sok { return false; }
    var soil_name: u8[>..] = [];
    blocks::append_name(soil, soil_name);
    if !is_fruit_soil(soil_name) { return false; }

    let is_melon = bname == "minecraft:melon_stem";
    let fruit_id = blocks::id_by_name(if is_melon { "minecraft:melon" } else { "minecraft:pumpkin" });
    if fruit_id == blocks::AIR { return false; }

    var attached_st: u8[>..] = [];
    let attached_base = if is_melon { "minecraft:attached_melon_stem[facing=" } else { "minecraft:attached_pumpkin_stem[facing=" };
    if dir == 0 {
        format(attached_st, attached_base, "north]");
    } else if dir == 1 {
        format(attached_st, attached_base, "south]");
    } else if dir == 2 {
        format(attached_st, attached_base, "west]");
    } else {
        format(attached_st, attached_base, "east]");
    }
    let attached_id = blocks::id_by_state_str(attached_st);
    if attached_id < 0 { return false; }

    world::set_block(w, tx, y, tz, fruit_id);
    if is_farmland_state(soil) {
        let _ = turn_farmland_to_dirt(w, tx, y - 1, tz);
    }
    world::set_block(w, x, y, z, attached_id as u16);
    return true;
}

// Vanilla SugarCaneBlock & CactusBlock: 16-tick age (0..15) counter + max height 3.
