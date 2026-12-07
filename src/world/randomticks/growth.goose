// Java 26.3 crop, plant, farmland, sapling, kelp, and copper oxidation random-tick parity.
//
// Public invariants:
// - All neighbor reads use `get_block_if_loaded_dim` within dimension-aware Y bounds (`chunk::dim_min_y..=dim_max_y`)
//   so growth ticks never trigger unloaded chunk generation or out-of-bounds writes.
// - Sugar cane and cactus cap natural vertical growth at height `3` (`age` 0..15); bamboo sapling requires light `>= 9`;
//   kelp grows upward into water (`age` 0..25, 14% per random tick).
namespace randomticks;

import std;
import gameplay.blocks;
import world.chunk;
import world.world;
import world.randomticks.helpers;

import world.randomticks.growth_crops;

fn tick_sugar_cane_or_cactus_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, id: u16) -> bool {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if y < min_y || y >= max_y { return false; }

    let is_cane = is_sugar_cane_state(id);
    let is_cac = is_cactus_state(id);
    if !is_cane && !is_cac { return false; }
    let base_id = if is_cane { blocks::SUGAR_CANE } else { blocks::CACTUS };

    let above, aok = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !aok || !blocks::is_air_like(above) { return false; }

    var h: i32 = 1;
    while h < 3 && y - h >= min_y {
        let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - h, z);
        let same = if is_cane { is_sugar_cane_state(below) } else { is_cactus_state(below) };
        if !bok || !same { break; }
        h++;
    }
    if h >= 3 { return false; }

    g_rt_state_buf.clear();
    blocks::append_canonical_state(id, g_rt_state_buf);
    let cur_age = parse_int_prop(g_rt_state_buf, "age=", 0);
    if cur_age >= 15 {
        if is_cane || !is_cactus_crowded_at_dim(w, dim, x, y + 1, z) {
            world::set_block_dim(w, dim, x, y + 1, z, base_id);
        }
        world::set_block_dim(w, dim, x, y, z, base_id);
        return true;
    }
    let next_id, ok = advance_crop_age(id, 15);
    if ok && next_id != id {
        world::set_block_dim(w, dim, x, y, z, next_id);
        return true;
    }
    return false;
}

fn is_bamboo_state(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    g_rt_name_buf.clear();
    blocks::append_name(id, g_rt_name_buf);
    return g_rt_name_buf == "minecraft:bamboo";
}

fn make_bamboo_state(age: i32, leaves: const u8[:], stage: i32) -> i32 {
    g_rt_out_buf.clear();
    format(g_rt_out_buf, "minecraft:bamboo[age=", age, ",leaves=", leaves, ",stage=", stage, "]");
    return blocks::id_by_state_str(g_rt_out_buf);
}

// Vanilla BambooSaplingBlock.randomTick.
fn tick_bamboo_sapling_dim(w: world::World&, dim: i32, r: rng&, x: i32, y: i32, z: i32) -> bool {
    if y < chunk::dim_min_y(dim) || y >= chunk::dim_max_y(dim) { return false; }
    if r.rand_int(3) != 0 { return false; }
    let above, aok = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !aok || !blocks::is_air_like(above) { return false; }
    if effective_light_dim(w, dim, x, y + 1, z) < 9 { return false; }
    let top_id = make_bamboo_state(0, "small", 0);
    let bot_id = make_bamboo_state(0, "none", 0);
    if top_id < 0 || bot_id < 0 { return false; }
    world::set_block_dim(w, dim, x, y + 1, z, top_id as u16);
    world::set_block_dim(w, dim, x, y, z, bot_id as u16);
    return true;
}

fn bamboo_leaves_from_state(st: const u8[:]) -> const u8[:] {
    if has_sub(st, "leaves=large") { return "large"; }
    if has_sub(st, "leaves=small") { return "small"; }
    return "none";
}

// Vanilla BambooStalkBlock.randomTick: stage=0, 1/3 chance, light>=9, max height 12..16, leaf/age progression.
fn tick_bamboo_dim(w: world::World&, dim: i32, r: rng&, x: i32, y: i32, z: i32, id: u16) -> bool {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if y < min_y || y >= max_y { return false; }

    g_rt_bamboo_st.clear();
    blocks::append_canonical_state(id, g_rt_bamboo_st);
    let cur_stage = parse_int_prop(g_rt_bamboo_st, "stage=", 0);
    if cur_stage != 0 { return false; }
    if r.rand_int(3) != 0 { return false; }
    let above, aok = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !aok || !blocks::is_air_like(above) { return false; }
    if effective_light_dim(w, dim, x, y + 1, z) < 9 { return false; }

    var below_cnt: i32 = 0;
    while below_cnt < 16 && y - below_cnt - 1 >= min_y {
        let b, bok = world::get_block_if_loaded_dim(w, dim, x, y - below_cnt - 1, z);
        if !bok || !is_bamboo_state(b) { break; }
        below_cnt++;
    }
    let total_h = below_cnt + 1;
    if total_h >= 16 { return false; }

    var new_age = parse_int_prop(g_rt_bamboo_st, "age=", 0);
    if new_age == 0 && total_h >= 3 {
        new_age = 1;
    }

    // Vanilla BambooStalkBlock.growBamboo: total_h >= 1 always yields at least small leaves;
    // promotes to large leaves when the block directly below already carries leaves.
    var top_leaves_kind: i32 = 1; // 1=small, 2=large
    if below_cnt >= 1 {
        let b1, b1ok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if b1ok && is_bamboo_state(b1) {
            g_rt_aux_buf.clear();
            blocks::append_canonical_state(b1, g_rt_aux_buf);
            if !has_sub(g_rt_aux_buf, "leaves=none") {
                top_leaves_kind = 2;
                if below_cnt >= 2 {
                    let b2, b2ok = world::get_block_if_loaded_dim(w, dim, x, y - 2, z);
                    if b2ok && is_bamboo_state(b2) {
                        let b1_age = if new_age == 1 { 1 } else { parse_int_prop(g_rt_aux_buf, "age=", 0) };
                        let b1_upd = make_bamboo_state(b1_age, "small", 0);
                        if b1_upd >= 0 {
                            world::set_block_dim(w, dim, x, y - 1, z, b1_upd as u16);
                        }
                        g_rt_aux_buf.clear();
                        blocks::append_canonical_state(b2, g_rt_aux_buf);
                        let b2_age = if new_age == 1 { 1 } else { parse_int_prop(g_rt_aux_buf, "age=", 0) };
                        let b2_upd = make_bamboo_state(b2_age, "none", 0);
                        if b2_upd >= 0 {
                            world::set_block_dim(w, dim, x, y - 2, z, b2_upd as u16);
                        }
                    }
                }
            }
        }
    }

    let new_stage: i32 = if (total_h >= 11 && r.rand_int(4) == 0) || total_h >= 15 { 1 } else { 0 };
    let top_leaves = if top_leaves_kind == 2 { "large" } else { "small" };
    let top_id = make_bamboo_state(new_age, top_leaves, new_stage);
    if top_id < 0 { return false; }
    world::set_block_dim(w, dim, x, y + 1, z, top_id as u16);

    // Vanilla BambooStalkBlock.updateShape: placing an age=1 (thick) stalk cascades age=1 downward.
    if new_age == 1 {
        var k: i32 = 0;
        while k <= below_cnt {
            let cy = y - k;
            let cb, cok = world::get_block_if_loaded_dim(w, dim, x, cy, z);
            if !cok || !is_bamboo_state(cb) { break; }
            g_rt_aux_buf.clear();
            blocks::append_canonical_state(cb, g_rt_aux_buf);
            if parse_int_prop(g_rt_aux_buf, "age=", 0) == 0 {
                let c_leaves = bamboo_leaves_from_state(g_rt_aux_buf);
                let c_stage = parse_int_prop(g_rt_aux_buf, "stage=", 0);
                let thick_id = make_bamboo_state(1, c_leaves, c_stage);
                if thick_id >= 0 && thick_id as u16 != cb {
                    world::set_block_dim(w, dim, x, cy, z, thick_id as u16);
                }
            }
            k++;
        }
    }
    return true;
}

// Vanilla KelpBlock.randomTick: age 0..25, 14% chance, grows upward into water and converts current head to kelp_plant.
fn tick_kelp_dim(w: world::World&, dim: i32, r: rng&, x: i32, y: i32, z: i32, id: u16) -> bool {
    if y < chunk::dim_min_y(dim) || y >= chunk::dim_max_y(dim) { return false; }
    g_rt_state_buf.clear();
    blocks::append_canonical_state(id, g_rt_state_buf);
    let cur_age, aok = parse_uint_after(g_rt_state_buf, "age=");
    if !aok || cur_age >= 25 { return false; }
    if r.rand_int(100) >= 14 { return false; }
    let above, ab_ok = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !ab_ok || above < blocks::WATER || above > blocks::WATER + 15 { return false; }
    let plant_id = blocks::id_by_name("minecraft:kelp_plant");
    if plant_id == blocks::AIR { return false; }
    g_rt_out_buf.clear();
    format(g_rt_out_buf, "minecraft:kelp[age=", cur_age + 1, "]");
    let head_id = blocks::id_by_state_str(g_rt_out_buf);
    if head_id < 0 { return false; }
    world::set_block_dim(w, dim, x, y, z, plant_id);
    world::set_block_dim(w, dim, x, y + 1, z, head_id as u16);
    return true;
}

// Vanilla NetherWartBlock.randomTick: age 0..3, 1/10 chance, no light check.
fn tick_nether_wart_dim(w: world::World&, dim: i32, r: rng&, x: i32, y: i32, z: i32, id: u16) -> bool {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) { return false; }
    g_rt_state_buf.clear();
    blocks::append_canonical_state(id, g_rt_state_buf);
    let cur_age = parse_int_prop(g_rt_state_buf, "age=", 0);
    if cur_age >= 3 { return false; }
    if r.rand_int(10) != 0 { return false; }
    let next_id, ok = advance_crop_age(id, 3);
    if ok && next_id != id {
        world::set_block_dim(w, dim, x, y, z, next_id);
        return true;
    }
    return false;
}

// Vanilla CocoaBlock.randomTick: age 0..2, 1/5 chance, preserves facing.
fn tick_cocoa_dim(w: world::World&, dim: i32, r: rng&, x: i32, y: i32, z: i32, id: u16) -> bool {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) { return false; }
    g_rt_state_buf.clear();
    blocks::append_canonical_state(id, g_rt_state_buf);
    let cur_age = parse_int_prop(g_rt_state_buf, "age=", 0);
    if cur_age >= 2 { return false; }
    if r.rand_int(5) != 0 { return false; }
    let next_id, ok = advance_crop_age(id, 2);
    if ok && next_id != id {
        world::set_block_dim(w, dim, x, y, z, next_id);
        return true;
    }
    return false;
}

// Vanilla SweetBerryBushBlock.randomTick: age 0..3, 1/5 chance, light >= 9 above.
fn tick_sweet_berry_bush_dim(w: world::World&, dim: i32, r: rng&, x: i32, y: i32, z: i32, id: u16) -> bool {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) { return false; }
    g_rt_state_buf.clear();
    blocks::append_canonical_state(id, g_rt_state_buf);
    let cur_age = parse_int_prop(g_rt_state_buf, "age=", 0);
    if cur_age >= 3 { return false; }
    if r.rand_int(5) != 0 { return false; }
    if effective_light_dim(w, dim, x, y + 1, z) < 9 { return false; }
    let next_id, ok = advance_crop_age(id, 3);
    if ok && next_id != id {
        world::set_block_dim(w, dim, x, y, z, next_id);
        return true;
    }
    return false;
}

// Maps any unwaxed weathering copper state to its next oxidation stage while preserving blockstate properties.
fn next_copper_oxidation_state(id: u16) -> u16, bool {
    g_rt_name_buf.clear();
    blocks::append_name(id, g_rt_name_buf);
    let stage = copper_oxidation_stage(g_rt_name_buf);
    if stage < 0 || stage >= 3 { return id, false; }

    g_rt_state_buf.clear();
    blocks::append_canonical_state(id, g_rt_state_buf);
    let br = find_sub(g_rt_state_buf, "[");

    g_rt_out_buf.clear();
    if g_rt_name_buf == "minecraft:copper_block" {
        g_rt_out_buf.append("minecraft:exposed_copper");
    } else if g_rt_name_buf == "minecraft:exposed_copper" {
        g_rt_out_buf.append("minecraft:weathered_copper");
    } else if g_rt_name_buf == "minecraft:weathered_copper" {
        g_rt_out_buf.append("minecraft:oxidized_copper");
    } else if stage == 0 {
        g_rt_out_buf.append("minecraft:exposed_");
        g_rt_out_buf.append(g_rt_name_buf[10..]);
    } else if stage == 1 {
        g_rt_out_buf.append("minecraft:weathered_");
        g_rt_out_buf.append(g_rt_name_buf[18..]);
    } else {
        g_rt_out_buf.append("minecraft:oxidized_");
        g_rt_out_buf.append(g_rt_name_buf[20..]);
    }
    if br >= 0 {
        g_rt_out_buf.append(g_rt_state_buf[br..]);
    }
    let nid = blocks::id_by_state_str(g_rt_out_buf);
    if nid >= 0 { return nid as u16, true; }
    return id, false;
}

// Vanilla ChangeOverTimeBlock.getChanceModifier (4-block Manhattan neighborhood scan):
// - Any less-oxidized unwaxed copper within Manhattan distance <= 4 blocks oxidation (returns 0.0).
// - f = (higher + 1) / (higher + same + 1); chance = f * f * (stage == 0 ? 0.75 : 1.0).
fn copper_oxidation_chance_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, my_stage: i32) -> f32 {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if my_stage < 0 || my_stage >= 3 || y < min_y || y > max_y { return 0.0; }
    var same_cnt:   i32 = 0;
    var higher_cnt: i32 = 0;
    var dy:         i32 = -4;
    while dy <= 4 {
        let ny = y + dy;
        if ny < min_y || ny > max_y {
            dy++;
            continue;
        }
        let ady = if dy < 0 { -dy } else { dy };
        let rem_y = 4 - ady;
        var dz: i32 = -rem_y;
        while dz <= rem_y {
            let adz = if dz < 0 { -dz } else { dz };
            let rem_z = rem_y - adz;
            var dx: i32 = -rem_z;
            while dx <= rem_z {
                if dx != 0 || dy != 0 || dz != 0 {
                    let nb, ok = world::get_block_if_loaded_dim(w, dim, x + dx, ny, z + dz);
                    if ok && !blocks::is_air_like(nb) {
                        g_rt_name_buf.clear();
                        blocks::append_name(nb, g_rt_name_buf);
                        let ns = copper_oxidation_stage(g_rt_name_buf);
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

fn copper_oxidation_chance(w: world::World&, x: i32, y: i32, z: i32, my_stage: i32) -> f32 {
    return copper_oxidation_chance_dim(w, world::DIM_OVERWORLD, x, y, z, my_stage);
}

// Vanilla ChangeOverTimeBlock.changeOverTime: 0.05688889F (64/1125) pre-roll then neighborhood chance.
fn tick_copper_oxidation_dim(w: world::World&, dim: i32, r: rng&, x: i32, y: i32, z: i32, bname: const u8[:], id: u16) -> bool {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) { return false; }
    let stage = copper_oxidation_stage(bname);
    if stage < 0 || stage >= 3 { return false; }
    if r.rand_int(COPPER_OXIDIZE_DEN) >= COPPER_OXIDIZE_NUM { return false; }
    let chance = copper_oxidation_chance_dim(w, dim, x, y, z, stage);
    if chance <= 0.0 { return false; }
    let roll = (r.rand_int(1000000) as f32) / 1000000.0;
    if roll >= chance { return false; }
    let next_id, ok = next_copper_oxidation_state(id);
    if ok && next_id != id {
        world::set_block_dim(w, dim, x, y, z, next_id);
        return true;
    }
    return false;
}

// Unified BP4+BP5 random-tick dispatcher for farmland, crops, stems, cane/cactus, bamboo,
// kelp, nether wart, cocoa, sweet berries, saplings, and weathering copper.
// Returns true if the block was recognized as a BP4/BP5 block type.
fn tick_growth_block_dim(w: world::World&, dim: i32, r: rng&, x: i32, y: i32, z: i32) -> bool {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) { return false; }
    let id, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok || blocks::is_air_like(id) { return false; }

    if is_farmland_state(id) {
        let _ = tick_farmland_dim(w, dim, x, y, z);
        return true;
    }
    if is_sugar_cane_state(id) || is_cactus_state(id) {
        let _ = tick_sugar_cane_or_cactus_dim(w, dim, x, y, z, id);
        return true;
    }

    g_rt_dispatch_name.clear();
    blocks::append_name(id, g_rt_dispatch_name);

    if is_crop_name(g_rt_dispatch_name) || is_stem_name(g_rt_dispatch_name) {
        let _ = tick_crop_dim(w, dim, r, x, y, z, g_rt_dispatch_name, id);
        return true;
    }
    if g_rt_dispatch_name == "minecraft:bamboo_sapling" {
        let _ = tick_bamboo_sapling_dim(w, dim, r, x, y, z);
        return true;
    }
    if g_rt_dispatch_name == "minecraft:bamboo" {
        let _ = tick_bamboo_dim(w, dim, r, x, y, z, id);
        return true;
    }
    if g_rt_dispatch_name == "minecraft:kelp" {
        let _ = tick_kelp_dim(w, dim, r, x, y, z, id);
        return true;
    }
    if g_rt_dispatch_name == "minecraft:nether_wart" {
        let _ = tick_nether_wart_dim(w, dim, r, x, y, z, id);
        return true;
    }
    if g_rt_dispatch_name == "minecraft:cocoa" {
        let _ = tick_cocoa_dim(w, dim, r, x, y, z, id);
        return true;
    }
    if g_rt_dispatch_name == "minecraft:sweet_berry_bush" {
        let _ = tick_sweet_berry_bush_dim(w, dim, r, x, y, z, id);
        return true;
    }
    if is_growable_sapling(g_rt_dispatch_name) {
        let _ = tick_sapling_dim(w, dim, r, x, y, z, g_rt_dispatch_name, id);
        return true;
    }
    if copper_oxidation_stage(g_rt_dispatch_name) >= 0 {
        let _ = tick_copper_oxidation_dim(w, dim, r, x, y, z, g_rt_dispatch_name, id);
        return true;
    }
    return false;
}

fn tick_growth_block(w: world::World&, r: rng&, x: i32, y: i32, z: i32) -> bool {
    return tick_growth_block_dim(w, world::DIM_OVERWORLD, r, x, y, z);
}
