// Comprehensive edition-agnostic right-click functional block interaction engine (Java 26.3 & Bedrock 1.26.66).
// Covers: Note Block (pitch + instrument), Cake & Candle Cakes, Composter, Cauldron (water/lava/powder snow),
// Campfire & Soul Campfire, Candles, Respawn Anchor, Bell, Jukebox, Dragon Egg, Sweet Berry Bush, Cave Vines,
// Beehive & Bee Nest, End Portal Frame, Flower Pot & Potted Plants, Lectern, Chiseled Bookshelf, Redstone Ore,
// Hoe tilling, Shovel pathing, Axe log stripping & copper de-waxing, Honeycomb copper waxing, and Workstation menus.
//
// Public invariants:
// - Edition-agnostic part-1 block handlers and note-block instrument lookup (air/unrecognized blocks default to `"harp"`).
namespace interact;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import world.world;
import world.redstone;

import world.interact.functional_types;

fn note_block_instrument_for_below(below_id: u16) -> const u8[:], const u8[:] {
    if blocks::is_air_like(below_id) { return "harp", "note.harp"; }
    var bn: u8[>..] = [];
    blocks::append_name(below_id, bn);
    if bn == "minecraft:gold_block" { return "bell", "note.bell"; }
    if bn == "minecraft:clay" || bn == "minecraft:honeycomb_block" || str_has_prefix(bn, "minecraft:infested_") {
        return "flute", "note.flute";
    }
    if bn == "minecraft:packed_ice" { return "chime", "note.chime"; }
    if str_has_suffix(bn, "_wool") { return "guitar", "note.guitar"; }
    if bn == "minecraft:bone_block" { return "xylophone", "note.xylophone"; }
    if bn == "minecraft:iron_block" { return "iron_xylophone", "note.iron_xylophone"; }
    if bn == "minecraft:soul_sand" { return "cow_bell", "note.cow_bell"; }
    if bn == "minecraft:pumpkin" { return "didgeridoo", "note.didgeridoo"; }
    if bn == "minecraft:emerald_block" { return "bit", "note.bit"; }
    if bn == "minecraft:hay_block" { return "banjo", "note.banjo"; }
    if bn == "minecraft:glowstone" { return "pling", "note.pling"; }
    if bn == "minecraft:sand" || bn == "minecraft:red_sand" || bn == "minecraft:gravel" || str_has_suffix(bn, "_concrete_powder") {
        return "snare", "note.snare";
    }
    if bn == "minecraft:glass"
        || str_has_suffix(bn, "_glass")
        || str_has_suffix(bn, "_glass_pane")
        || bn == "minecraft:glass_pane"
        || bn == "minecraft:sea_lantern"
        || bn == "minecraft:beacon" {
        return "hat", "note.hat";
    }
    if str_has_suffix(bn, "_planks")
        || str_has_suffix(bn, "_log")
        || str_has_suffix(bn, "_wood")
        || str_has_suffix(bn, "_fence")
        || str_has_suffix(bn, "_fence_gate")
        || bn == "minecraft:crafting_table"
        || bn == "minecraft:bookshelf"
        || bn == "minecraft:chiseled_bookshelf"
        || bn == "minecraft:chest"
        || bn == "minecraft:trapped_chest"
        || bn == "minecraft:barrel"
        || bn == "minecraft:jukebox"
        || bn == "minecraft:note_block"
        || bn == "minecraft:campfire"
        || bn == "minecraft:soul_campfire"
        || bn == "minecraft:lectern"
        || bn == "minecraft:composter"
        || bn == "minecraft:beehive"
        || bn == "minecraft:bee_nest" {
        return "bass", "note.bass";
    }
    if bn == "minecraft:stone"
        || bn == "minecraft:cobblestone"
        || bn == "minecraft:deepslate"
        || bn == "minecraft:cobbled_deepslate"
        || bn == "minecraft:granite"
        || bn == "minecraft:diorite"
        || bn == "minecraft:andesite"
        || bn == "minecraft:obsidian"
        || bn == "minecraft:bedrock"
        || bn == "minecraft:netherrack"
        || bn == "minecraft:blackstone"
        || bn == "minecraft:basalt"
        || bn == "minecraft:tuff"
        || bn == "minecraft:calcite"
        || bn == "minecraft:end_stone"
        || bn == "minecraft:furnace"
        || bn == "minecraft:blast_furnace"
        || bn == "minecraft:smoker"
        || bn == "minecraft:dispenser"
        || bn == "minecraft:dropper"
        || bn == "minecraft:observer"
        || str_has_suffix(bn, "_bricks")
        || str_has_suffix(bn, "_ore")
        || str_has_suffix(bn, "_terracotta")
        || str_has_suffix(bn, "_concrete")
        || str_has_suffix(bn, "_sandstone") {
        return "basedrum", "note.bd";
    }
    return "harp", "note.harp";
}

fn note_block_pitch(note: i32) -> f32 {
    return pow(2.0, (note - 12) / 12.0) as f32;
}

// --- Composter item classifier & vanilla Java 26.3 probabilities ----------------------------

fn composter_chance(iname: const u8[:]) -> f32 {
    if iname.len == 0 { return 0.0; }
    // 100% tier
    if iname == "minecraft:cake" || iname == "minecraft:pumpkin_pie" { return 1.0; }
    // 85% tier
    if iname == "minecraft:baked_potato"
        || iname == "minecraft:bread"
        || iname == "minecraft:cookie"
        || iname == "minecraft:hay_block"
        || iname == "minecraft:flowering_azalea"
        || iname == "minecraft:nether_wart_block"
        || iname == "minecraft:warped_wart_block" {
        return 0.85;
    }
    // 65% tier
    if iname == "minecraft:apple"
        || iname == "minecraft:beetroot"
        || iname == "minecraft:carrot"
        || iname == "minecraft:cocoa_beans"
        || iname == "minecraft:fern"
        || iname == "minecraft:large_fern"
        || iname == "minecraft:lily_pad"
        || iname == "minecraft:melon"
        || iname == "minecraft:moss_block"
        || iname == "minecraft:brown_mushroom"
        || iname == "minecraft:red_mushroom"
        || iname == "minecraft:potato"
        || iname == "minecraft:pumpkin"
        || iname == "minecraft:carved_pumpkin"
        || iname == "minecraft:wheat"
        || iname == "minecraft:big_dripleaf"
        || iname == "minecraft:dandelion"
        || iname == "minecraft:poppy"
        || iname == "minecraft:blue_orchid"
        || iname == "minecraft:allium"
        || iname == "minecraft:azure_bluet"
        || iname == "minecraft:oxeye_daisy"
        || iname == "minecraft:cornflower"
        || iname == "minecraft:lily_of_the_valley"
        || iname == "minecraft:sunflower"
        || iname == "minecraft:lilac"
        || iname == "minecraft:rose_bush"
        || iname == "minecraft:peony"
        || str_has_suffix(iname, "_tulip")
        || str_has_suffix(iname, "_flower")
        || str_has_suffix(iname, "_roots") {
        return 0.65;
    }
    // 50% tier
    if iname == "minecraft:cactus"
        || iname == "minecraft:dried_kelp_block"
        || iname == "minecraft:melon_slice"
        || iname == "minecraft:sugar_cane"
        || iname == "minecraft:tall_grass"
        || iname == "minecraft:vine" {
        return 0.5;
    }
    // 30% tier
    if str_has_suffix(iname, "_seeds")
        || str_has_suffix(iname, "_leaves")
        || str_has_suffix(iname, "_sapling")
        || str_has_suffix(iname, "_petals")
        || iname == "minecraft:dried_kelp"
        || iname == "minecraft:kelp"
        || iname == "minecraft:seagrass"
        || iname == "minecraft:short_grass"
        || iname == "minecraft:moss_carpet"
        || iname == "minecraft:sweet_berries"
        || iname == "minecraft:glow_berries"
        || iname == "minecraft:small_dripleaf" {
        return 0.3;
    }
    return 0.0;
}

fn is_compostable_item(iname: const u8[:]) -> bool {
    return composter_chance(iname) > 0.0;
}

// Advances a composter at level=7 to ready level=8 (called after vanilla 20-tick delay).
fn composter_ready_tick_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    var bname: u8[>..] = [];
    blocks::append_name(cur, bname);
    if bname != "minecraft:composter" { return false; }
    if redstone::get_prop_int(cur, "level", 0) != 7 { return false; }
    let next, ok = redstone::set_prop_int(cur, "level", 8);
    if !ok { return false; }
    world::set_block_dim(w, dim, x, y, z, next);
    return true;
}

fn composter_ready_tick(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return composter_ready_tick_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Probabilistic vanilla Java 26.3 composter fill using `composter_chance(iname)`.
fn composter_try_fill_rng_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, held_item: u16, r: rng&) -> InteractResult {
    var res = InteractResult {};
    let cur = world::get_block_dim(w, dim, x, y, z);
    var bname: u8[>..] = [];
    blocks::append_name(cur, bname);
    if bname != "minecraft:composter" { return res; }
    let lvl = redstone::get_prop_int(cur, "level", 0);
    if lvl >= 7 { return res; }
    var iname: u8[>..] = [];
    if held_item != item::ITEM_AIR { item::append_name(held_item, iname); }
    let chance = composter_chance(iname);
    if chance <= 0.0 { return res; }
    res.handled = true;
    res.consume_held = true;
    let roll = (r.rand_int(10000) as f32) / 10000.0;
    if lvl == 0 || roll < chance {
        let next_lvl = lvl + 1;
        let next, ok = redstone::set_prop_int(cur, "level", next_lvl);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            res.block_changed = true;
            res.new_state = next;
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:block.composter.fill_success", "block.composter.fill_success", 1.0, 1.0);
        }
    } else {
        set_result_sound(res, "minecraft:block.composter.fill", "block.composter.fill", 1.0, 1.0);
    }
    return res;
}

fn composter_try_fill_rng(w: world::World&, x: i32, y: i32, z: i32, held_item: u16, r: rng&) -> InteractResult {
    return composter_try_fill_rng_dim(w, world::DIM_OVERWORLD, x, y, z, held_item, r);
}

// --- Jukebox & Lectern tracking + Comparator signal helpers ---------------------------------

fn interact_functional_blocks_part1(
    w:           world::World&,
    dim:         i32,
    x:           i32,
    y:           i32,
    z:           i32,
    cur:         u16,
    bname:       const u8[:],
    held_item:   u16,
    iname:       const u8[:],
    player_food: i32,
    creative:    bool,
    is_igniter:  bool,
) -> InteractResult {
    var res = InteractResult {};
    // 1. Note Block: increment note 0..24, update instrument from block below, play pitched note
    if bname == "minecraft:note_block" {
        let cur_note = redstone::get_prop_int(cur, "note", 0);
        let next_note = (cur_note + 1) % 25;
        let below = world::get_block_dim(w, dim, x, y - 1, z);
        let inst, b_inst = note_block_instrument_for_below(below);
        var updated = cur;
        let s1, ok1 = redstone::set_prop_int(updated, "note", next_note);
        if ok1 { updated = s1; }
        let s2, ok2 = redstone::set_prop_str(updated, "instrument", inst);
        if ok2 { updated = s2; }
        if updated != cur {
            world::set_block_dim(w, dim, x, y, z, updated);
            res.block_changed = true;
            res.new_state = updated;
        }
        var jsnd: u8[>..] = [];
        format(jsnd, "minecraft:block.note_block.", inst);
        set_result_sound(res, jsnd, b_inst, 3.0, note_block_pitch(next_note));
        res.handled = true;
        res.trigger_redstone = true;
        return res;
    }

    // 2. Cake & Candle Cakes
    if bname == "minecraft:cake" {
        let bites = redstone::get_prop_int(cur, "bites", 0);
        // Place candle on uneaten cake
        if bites == 0 && (iname == "minecraft:candle" || str_has_suffix(iname, "_candle")) {
            var cc_name: u8[>..] = [];
            format(cc_name, iname, "_cake[lit=false]");
            let cc_id = blocks::id_by_state_str(cc_name);
            if cc_id >= 0 {
                world::set_block_dim(w, dim, x, y, z, cc_id as u16);
                res.handled = true;
                res.block_changed = true;
                res.new_state = cc_id as u16;
                res.consume_held = true;
                set_result_sound(res, "minecraft:block.cake.add_candle", "use.candle", 1.0, 1.0);
                return res;
            }
        }
        if player_food < 20 || creative {
            var next_st: u16 = blocks::AIR;
            if bites < 6 {
                let nb, ok = redstone::set_prop_int(cur, "bites", bites + 1);
                if ok { next_st = nb; }
            }
            world::set_block_dim(w, dim, x, y, z, next_st);
            res.handled = true;
            res.block_changed = true;
            res.new_state = next_st;
            res.add_food = 2;
            res.add_saturation = 0.4;
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:entity.generic.eat", "random.eat", 1.0, 1.0);
            return res;
        }
        return res;
    }
    if str_has_suffix(bname, "candle_cake") {
        let lit = redstone::get_prop_bool(cur, "lit");
        if !lit && is_igniter {
            let next, ok = redstone::set_bool_prop(cur, "lit", true);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                if iname == "minecraft:fire_charge" {
                    res.consume_held = true;
                }
                set_result_sound(res, "minecraft:item.flintandsteel.use", "fire.ignite", 1.0, 1.0);
                return res;
            }
        }
        if lit && held_item == item::ITEM_AIR {
            let next, ok = redstone::set_bool_prop(cur, "lit", false);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                set_result_sound(res, "minecraft:block.candle.extinguish", "extinguish.candle", 1.0, 1.0);
                return res;
            }
        }
        if player_food < 20 || creative {
            let cake1 = blocks::id_by_state_str("minecraft:cake[bites=1]");
            let next_st = if cake1 >= 0 { cake1 as u16 } else { blocks::AIR };
            world::set_block_dim(w, dim, x, y, z, next_st);
            // Return the candle item (strip trailing "_cake")
            var cname: u8[>..] = [];
            if bname.len > 5 { cname.append(bname[..bname.len - 5]); }
            let cid = item::id_by_name(cname);
            res.handled = true;
            res.block_changed = true;
            res.new_state = next_st;
            res.add_food = 2;
            res.add_saturation = 0.4;
            if cid != item::ITEM_AIR {
                res.give_item_id = cid;
                res.give_item_count = 1;
            }
            set_result_sound(res, "minecraft:entity.generic.eat", "random.eat", 1.0, 1.0);
            return res;
        }
        return res;
    }

    // 3. Composter (levels 0..8, bonemeal pop at 8)
    if bname == "minecraft:composter" {
        let lvl = redstone::get_prop_int(cur, "level", 0);
        if lvl == 8 {
            let next, ok = redstone::set_prop_int(cur, "level", 0);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.give_item_id = item::id_by_name("minecraft:bone_meal");
                res.give_item_count = 1;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:block.composter.empty", "block.composter.empty", 1.0, 1.0);
                return res;
            }
        } else if lvl == 7 {
            let next, ok = redstone::set_prop_int(cur, "level", 8);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:block.composter.ready", "block.composter.ready", 1.0, 1.0);
                return res;
            }
        } else if lvl < 7 && is_compostable_item(iname) {
            let next_lvl = if lvl + 1 >= 7 { 8 } else { lvl + 1 };
            let next, ok = redstone::set_prop_int(cur, "level", next_lvl);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                res.trigger_redstone = true;
                if next_lvl == 8 {
                    set_result_sound(res, "minecraft:block.composter.ready", "block.composter.ready", 1.0, 1.0);
                } else {
                    set_result_sound(res, "minecraft:block.composter.fill_success", "block.composter.fill_success", 1.0, 1.0);
                }
                return res;
            }
        }
        return res;
    }

    return res;
}
