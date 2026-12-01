// Java 26.3 crop, plant, farmland, sapling, and copper oxidation random-tick parity.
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

fn is_farmland_maintaining_crop(name: const u8[:]) -> bool {
    return is_crop_name(name) || is_stem_name(name) ||
           name == "minecraft:attached_melon_stem" ||
           name == "minecraft:attached_pumpkin_stem" ||
           name == "minecraft:torchflower_crop" ||
           name == "minecraft:pitcher_crop";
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
    if aok && blocks::is_solid(above) {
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
    world::set_block(w, x, y, z, attached_id as u16);
    return true;
}

// Vanilla SugarCaneBlock & CactusBlock: 16-tick age (0..15) counter + max height 3.
fn tick_sugar_cane_or_cactus(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> bool {
    let is_cane = is_sugar_cane_state(id);
    let is_cac = is_cactus_state(id);
    if !is_cane && !is_cac { return false; }
    let base_id = if is_cane { blocks::SUGAR_CANE } else { blocks::CACTUS };

    let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
    if !aok || !blocks::is_air_like(above) { return false; }

    var h: i32 = 1;
    while h < 3 {
        let below, bok = world::get_block_if_loaded(w, x, y - h, z);
        let same = if is_cane { is_sugar_cane_state(below) } else { is_cactus_state(below) };
        if !bok || !same { break; }
        h++;
    }
    if h >= 3 { return false; }

    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    let cur_age = parse_int_prop(st, "age=", 0);
    if cur_age >= 15 {
        if is_cane || !is_cactus_crowded_at(w, x, y + 1, z) {
            world::set_block(w, x, y + 1, z, base_id);
        }
        world::set_block(w, x, y, z, base_id);
        return true;
    }
    let next_id, ok = advance_crop_age(id, 15);
    if ok && next_id != id {
        world::set_block(w, x, y, z, next_id);
        return true;
    }
    return false;
}

fn is_bamboo_state(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:bamboo";
}

fn make_bamboo_state(age: i32, leaves: const u8[:], stage: i32) -> i32 {
    var st: u8[>..] = [];
    format(st, "minecraft:bamboo[age=", age, ",leaves=", leaves, ",stage=", stage, "]");
    return blocks::id_by_state_str(st);
}

// Vanilla BambooSaplingBlock.randomTick.
fn tick_bamboo_sapling(w: world::World&, r: rng&, x: i32, y: i32, z: i32) -> bool {
    if r.rand_int(3) != 0 { return false; }
    let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
    if !aok || !blocks::is_air_like(above) { return false; }
    if effective_light(w, x, y + 1, z) < 9 { return false; }
    let top_id = make_bamboo_state(0, "small", 0);
    let bot_id = make_bamboo_state(0, "none", 0);
    if top_id < 0 || bot_id < 0 { return false; }
    world::set_block(w, x, y + 1, z, top_id as u16);
    world::set_block(w, x, y, z, bot_id as u16);
    return true;
}

// Vanilla BambooStalkBlock.randomTick: stage=0, 1/3 chance, light>=9, max height 12..16, leaf/age progression.
fn tick_bamboo(w: world::World&, r: rng&, x: i32, y: i32, z: i32, id: u16) -> bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    let cur_stage = parse_int_prop(st, "stage=", 0);
    if cur_stage != 0 { return false; }
    if r.rand_int(3) != 0 { return false; }
    let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
    if !aok || !blocks::is_air_like(above) { return false; }
    if effective_light(w, x, y + 1, z) < 9 { return false; }

    var below_cnt: i32 = 0;
    while below_cnt < 16 {
        let b, bok = world::get_block_if_loaded(w, x, y - below_cnt - 1, z);
        if !bok || !is_bamboo_state(b) { break; }
        below_cnt++;
    }
    let total_h = below_cnt + 1;
    if total_h >= 16 { return false; }

    var new_age = parse_int_prop(st, "age=", 0);
    if new_age == 0 && total_h >= 3 {
        new_age = 1;
    }

    var top_has_large = false;
    if below_cnt >= 1 {
        let b1, b1ok = world::get_block_if_loaded(w, x, y - 1, z);
        if b1ok && is_bamboo_state(b1) {
            var st1: u8[>..] = [];
            blocks::append_canonical_state(b1, st1);
            if !has_sub(st1, "leaves=none") {
                top_has_large = true;
                let b1_age = parse_int_prop(st1, "age=", 0);
                let b1_upd = make_bamboo_state(b1_age, "small", 0);
                if b1_upd >= 0 {
                    world::set_block(w, x, y - 1, z, b1_upd as u16);
                }
                if below_cnt >= 2 {
                    let b2, b2ok = world::get_block_if_loaded(w, x, y - 2, z);
                    if b2ok && is_bamboo_state(b2) {
                        var st2: u8[>..] = [];
                        blocks::append_canonical_state(b2, st2);
                        let b2_age = parse_int_prop(st2, "age=", 0);
                        let b2_upd = make_bamboo_state(b2_age, "none", 0);
                        if b2_upd >= 0 {
                            world::set_block(w, x, y - 2, z, b2_upd as u16);
                        }
                    }
                }
            }
        }
    }

    let new_stage: i32 = if (total_h >= 11 && r.rand_int(4) == 0) || total_h >= 15 { 1 } else { 0 };
    let top_leaves = if top_has_large { "large" } else { "small" };
    let top_id = make_bamboo_state(new_age, top_leaves, new_stage);
    if top_id < 0 { return false; }
    world::set_block(w, x, y + 1, z, top_id as u16);
    return true;
}

// Vanilla NetherWartBlock.randomTick: age 0..3, 1/10 chance, no light check.
fn tick_nether_wart(w: world::World&, r: rng&, x: i32, y: i32, z: i32, id: u16) -> bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    let cur_age = parse_int_prop(st, "age=", 0);
    if cur_age >= 3 { return false; }
    if r.rand_int(10) != 0 { return false; }
    let next_id, ok = advance_crop_age(id, 3);
    if ok && next_id != id {
        world::set_block(w, x, y, z, next_id);
        return true;
    }
    return false;
}

// Vanilla CocoaBlock.randomTick: age 0..2, 1/5 chance, preserves facing.
fn tick_cocoa(w: world::World&, r: rng&, x: i32, y: i32, z: i32, id: u16) -> bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    let cur_age = parse_int_prop(st, "age=", 0);
    if cur_age >= 2 { return false; }
    if r.rand_int(5) != 0 { return false; }
    let next_id, ok = advance_crop_age(id, 2);
    if ok && next_id != id {
        world::set_block(w, x, y, z, next_id);
        return true;
    }
    return false;
}

// Vanilla SweetBerryBushBlock.randomTick: age 0..3, 1/5 chance, light >= 9 above.
fn tick_sweet_berry_bush(w: world::World&, r: rng&, x: i32, y: i32, z: i32, id: u16) -> bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    let cur_age = parse_int_prop(st, "age=", 0);
    if cur_age >= 3 { return false; }
    if r.rand_int(5) != 0 { return false; }
    if effective_light(w, x, y + 1, z) < 9 { return false; }
    let next_id, ok = advance_crop_age(id, 3);
    if ok && next_id != id {
        world::set_block(w, x, y, z, next_id);
        return true;
    }
    return false;
}

// Vanilla WeatheringCopper stage classifier:
// Returns 0 (unaffected), 1 (exposed), 2 (weathered), 3 (oxidized), or -1 (non-weathering / waxed).
fn copper_oxidation_stage(name: const u8[:]) -> i32 {
    if !has_sub(name, "copper") || str_starts_with(name, "minecraft:waxed_") { return -1; }
    if name == "minecraft:copper_ore" || name == "minecraft:deepslate_copper_ore" ||
       name == "minecraft:raw_copper_block" || name == "minecraft:copper_torch" ||
       name == "minecraft:copper_wall_torch" {
        return -1;
    }
    if str_starts_with(name, "minecraft:exposed_") { return 1; }
    if str_starts_with(name, "minecraft:weathered_") { return 2; }
    if str_starts_with(name, "minecraft:oxidized_") { return 3; }
    return 0;
}

// Maps any unwaxed weathering copper state to its next oxidation stage while preserving blockstate properties.
fn next_copper_oxidation_state(id: u16) -> u16, bool {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    let stage = copper_oxidation_stage(name);
    if stage < 0 || stage >= 3 { return id, false; }

    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    let br = find_sub(st, "[");

    var next_st: u8[>..] = [];
    if name == "minecraft:copper_block" {
        next_st.append("minecraft:exposed_copper");
    } else if name == "minecraft:exposed_copper" {
        next_st.append("minecraft:weathered_copper");
    } else if name == "minecraft:weathered_copper" {
        next_st.append("minecraft:oxidized_copper");
    } else if stage == 0 {
        next_st.append("minecraft:exposed_");
        next_st.append(name[10..]);
    } else if stage == 1 {
        next_st.append("minecraft:weathered_");
        next_st.append(name[18..]);
    } else {
        next_st.append("minecraft:oxidized_");
        next_st.append(name[20..]);
    }
    if br >= 0 {
        next_st.append(st[br..]);
    }
    let nid = blocks::id_by_state_str(next_st);
    if nid >= 0 { return nid as u16, true; }
    return id, false;
}

// Vanilla ChangeOverTimeBlock.getChanceModifier (4-block Manhattan neighborhood scan):
// - Any less-oxidized unwaxed copper within Manhattan distance <= 4 blocks oxidation (returns 0.0).
// - f = (higher + 1) / (higher + same + 1); chance = f * f * (stage == 0 ? 0.75 : 1.0).
fn copper_oxidation_chance(w: world::World&, x: i32, y: i32, z: i32, my_stage: i32) -> f32 {
    if my_stage < 0 || my_stage >= 3 { return 0.0; }
    var same_cnt:   i32 = 0;
    var higher_cnt: i32 = 0;
    var dy:         i32 = -4;
    while dy <= 4 {
        let ady = if dy < 0 { -dy } else { dy };
        let rem_y = 4 - ady;
        var dz: i32 = -rem_y;
        while dz <= rem_y {
            let adz = if dz < 0 { -dz } else { dz };
            let rem_z = rem_y - adz;
            var dx: i32 = -rem_z;
            while dx <= rem_z {
                if dx != 0 || dy != 0 || dz != 0 {
                    let nb, ok = world::get_block_if_loaded(w, x + dx, y + dy, z + dz);
                    if ok && !blocks::is_air_like(nb) {
                        var nb_name: u8[>..] = [];
                        blocks::append_name(nb, nb_name);
                        let ns = copper_oxidation_stage(nb_name);
                        if ns >= 0 {
                            if ns < my_stage { return 0.0; }
                            if ns > my_stage {
                                higher_cnt++;
                            } else {
                                same_cnt++;
                            }
                        }
                    }
                }
                dx++;
            }
            dz++;
        }
        dy++;
    }
    let f = ((higher_cnt + 1) as f32) / (higher_cnt + same_cnt + 1);
    let modifier: f32 = if my_stage == 0 { 0.75 } else { 1.0 };
    return f * f * modifier;
}

// Vanilla ChangeOverTimeBlock.changeOverTime: 0.05688889F (64/1125) pre-roll then neighborhood chance.
fn tick_copper_oxidation(w: world::World&, r: rng&, x: i32, y: i32, z: i32, bname: const u8[:], id: u16) -> bool {
    let stage = copper_oxidation_stage(bname);
    if stage < 0 || stage >= 3 { return false; }
    if r.rand_int(1125) >= 64 { return false; }
    let chance = copper_oxidation_chance(w, x, y, z, stage);
    if chance <= 0.0 { return false; }
    let roll = (r.rand_int(1000000) as f32) / 1000000.0;
    if roll >= chance { return false; }
    let next_id, ok = next_copper_oxidation_state(id);
    if ok && next_id != id {
        world::set_block(w, x, y, z, next_id);
        return true;
    }
    return false;
}

// Unified BP4+BP5 random-tick dispatcher for farmland, crops, stems, cane/cactus, bamboo,
// nether wart, cocoa, sweet berries, saplings, and weathering copper.
// Returns true if the block was recognized as a BP4/BP5 block type.
fn tick_growth_block(w: world::World&, r: rng&, x: i32, y: i32, z: i32) -> bool {
    let id, ok = world::get_block_if_loaded(w, x, y, z);
    if !ok || blocks::is_air_like(id) { return false; }

    if is_farmland_state(id) {
        let _ = tick_farmland(w, x, y, z);
        return true;
    }
    if is_sugar_cane_state(id) || is_cactus_state(id) {
        let _ = tick_sugar_cane_or_cactus(w, x, y, z, id);
        return true;
    }

    var bname: u8[>..] = [];
    blocks::append_name(id, bname);

    if is_crop_name(bname) || is_stem_name(bname) {
        let _ = tick_crop(w, r, x, y, z, bname, id);
        return true;
    }
    if bname == "minecraft:bamboo_sapling" {
        let _ = tick_bamboo_sapling(w, r, x, y, z);
        return true;
    }
    if bname == "minecraft:bamboo" {
        let _ = tick_bamboo(w, r, x, y, z, id);
        return true;
    }
    if bname == "minecraft:nether_wart" {
        let _ = tick_nether_wart(w, r, x, y, z, id);
        return true;
    }
    if bname == "minecraft:cocoa" {
        let _ = tick_cocoa(w, r, x, y, z, id);
        return true;
    }
    if bname == "minecraft:sweet_berry_bush" {
        let _ = tick_sweet_berry_bush(w, r, x, y, z, id);
        return true;
    }
    if is_growable_sapling(bname) {
        let _ = tick_sapling(w, r, x, y, z, bname, id);
        return true;
    }
    if copper_oxidation_stage(bname) >= 0 {
        let _ = tick_copper_oxidation(w, r, x, y, z, bname, id);
        return true;
    }
    return false;
}
