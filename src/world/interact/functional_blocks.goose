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
    if bn == "minecraft:sand"
        || bn == "minecraft:red_sand"
        || bn == "minecraft:gravel"
        || bn == "minecraft:suspicious_sand"
        || bn == "minecraft:suspicious_gravel"
        || str_has_suffix(bn, "_concrete_powder") {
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
    if bn != "minecraft:nether_brick_fence"
        && (str_has_suffix(bn, "_planks")
            || str_has_suffix(bn, "_log")
            || str_has_suffix(bn, "_wood")
            || str_has_suffix(bn, "_stem")
            || str_has_suffix(bn, "_hyphae")
            || str_has_suffix(bn, "_fence")
            || str_has_suffix(bn, "_fence_gate")
            || bn == "minecraft:bamboo_block"
            || bn == "minecraft:stripped_bamboo_block"
            || bn == "minecraft:bamboo_mosaic"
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
            || bn == "minecraft:bee_nest"
            || bn == "minecraft:cartography_table"
            || bn == "minecraft:fletching_table"
            || bn == "minecraft:loom"
            || bn == "minecraft:smithing_table"
            || bn == "minecraft:daylight_detector"
            || bn == "minecraft:brown_mushroom_block"
            || bn == "minecraft:red_mushroom_block") {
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
        || bn == "minecraft:crying_obsidian"
        || bn == "minecraft:bedrock"
        || bn == "minecraft:netherrack"
        || bn == "minecraft:blackstone"
        || str_has_suffix(bn, "_blackstone")
        || bn == "minecraft:basalt"
        || bn == "minecraft:polished_basalt"
        || bn == "minecraft:smooth_basalt"
        || bn == "minecraft:tuff"
        || bn == "minecraft:calcite"
        || bn == "minecraft:end_stone"
        || bn == "minecraft:furnace"
        || bn == "minecraft:blast_furnace"
        || bn == "minecraft:smoker"
        || bn == "minecraft:dispenser"
        || bn == "minecraft:dropper"
        || bn == "minecraft:observer"
        || bn == "minecraft:crafter"
        || bn == "minecraft:stonecutter"
        || bn == "minecraft:ender_chest"
        || bn == "minecraft:enchanting_table"
        || bn == "minecraft:respawn_anchor"
        || bn == "minecraft:magma_block"
        || bn == "minecraft:dripstone_block"
        || bn == "minecraft:prismarine"
        || bn == "minecraft:dark_prismarine"
        || bn == "minecraft:quartz_block"
        || bn == "minecraft:smooth_quartz"
        || bn == "minecraft:purpur_block"
        || bn == "minecraft:purpur_pillar"
        || bn == "minecraft:nether_brick_fence"
        || bn == "minecraft:bricks"
        || bn == "minecraft:terracotta"
        || bn == "minecraft:sandstone"
        || str_has_suffix(bn, "_bricks")
        || str_has_suffix(bn, "_ore")
        || str_has_suffix(bn, "_terracotta")
        || str_has_suffix(bn, "_concrete")
        || str_has_suffix(bn, "_sandstone") {
        return "basedrum", "note.bd";
    }
    return "harp", "note.harp";
}

fn note_block_mob_head_above(above_id: u16) -> const u8[:], const u8[:], const u8[:], bool {
    if blocks::is_air_like(above_id) { return "", "", "", false; }
    var an: u8[>..] = [];
    blocks::append_name(above_id, an);
    if an == "minecraft:zombie_head" {
        return "zombie", "minecraft:block.note_block.imitate.zombie", "mob.zombie.say", true;
    }
    if an == "minecraft:skeleton_skull" {
        return "skeleton", "minecraft:block.note_block.imitate.skeleton", "mob.skeleton.say", true;
    }
    if an == "minecraft:creeper_head" {
        return "creeper", "minecraft:block.note_block.imitate.creeper", "mob.creeper.say", true;
    }
    if an == "minecraft:dragon_head" {
        return "dragon", "minecraft:block.note_block.imitate.ender_dragon", "mob.enderdragon.growl", true;
    }
    if an == "minecraft:wither_skeleton_skull" {
        return "wither_skeleton", "minecraft:block.note_block.imitate.wither_skeleton", "mob.wither.ambient", true;
    }
    if an == "minecraft:piglin_head" {
        return "piglin", "minecraft:block.note_block.imitate.piglin", "mob.piglin.ambient", true;
    }
    return "", "", "", false;
}

fn note_block_pitch(note: i32) -> f32 {
    let clamped = if note < 0 { 0 } else if note > 24 { 24 } else { note };
    return pow(2.0, (clamped - 12) / 12.0) as f32;
}

// --- Composter item classifier & vanilla Java 26.3 probabilities ----------------------------

fn composter_chance(iname: const u8[:]) -> f32 {
    if iname.len == 0 { return 0.0; }
    // 100% tier
    if iname == "minecraft:cake" || iname == "minecraft:pumpkin_pie" { return 1.0; }
    // 85% tier (checked before `_flower` suffix so torchflower stays 85%)
    if iname == "minecraft:baked_potato"
        || iname == "minecraft:bread"
        || iname == "minecraft:cookie"
        || iname == "minecraft:hay_block"
        || iname == "minecraft:flowering_azalea"
        || iname == "minecraft:nether_wart_block"
        || iname == "minecraft:warped_wart_block"
        || iname == "minecraft:torchflower"
        || iname == "minecraft:pitcher_plant" {
        return 0.85;
    }
    // Non-compostable suffix-exception overrides (must precede 65% `_flower` / `_roots` checks)
    if iname == "minecraft:chorus_flower" || iname == "minecraft:muddy_mangrove_roots" {
        return 0.0;
    }
    // 30% suffix-exception overrides (must precede 65% `_flower` / `_roots` checks)
    if iname == "minecraft:cactus_flower"
        || iname == "minecraft:mangrove_roots"
        || iname == "minecraft:hanging_roots" {
        return 0.3;
    }
    // 65% tier
    if iname == "minecraft:apple"
        || iname == "minecraft:azalea"
        || iname == "minecraft:beetroot"
        || iname == "minecraft:carrot"
        || iname == "minecraft:cocoa_beans"
        || iname == "minecraft:fern"
        || iname == "minecraft:large_fern"
        || iname == "minecraft:lily_pad"
        || iname == "minecraft:melon"
        || iname == "minecraft:moss_block"
        || iname == "minecraft:pale_moss_block"
        || iname == "minecraft:brown_mushroom"
        || iname == "minecraft:red_mushroom"
        || iname == "minecraft:brown_mushroom_block"
        || iname == "minecraft:red_mushroom_block"
        || iname == "minecraft:mushroom_stem"
        || iname == "minecraft:crimson_fungus"
        || iname == "minecraft:warped_fungus"
        || iname == "minecraft:nether_wart"
        || iname == "minecraft:shroomlight"
        || iname == "minecraft:sea_pickle"
        || iname == "minecraft:spore_blossom"
        || iname == "minecraft:wither_rose"
        || iname == "minecraft:open_eyeblossom"
        || iname == "minecraft:closed_eyeblossom"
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
    // 50% tier (checked before `_leaves` suffix so flowering_azalea_leaves stays 50%)
    if iname == "minecraft:cactus"
        || iname == "minecraft:dried_kelp_block"
        || iname == "minecraft:flowering_azalea_leaves"
        || iname == "minecraft:glow_lichen"
        || iname == "minecraft:melon_slice"
        || iname == "minecraft:nether_sprouts"
        || iname == "minecraft:sugar_cane"
        || iname == "minecraft:tall_grass"
        || iname == "minecraft:tall_dry_grass"
        || iname == "minecraft:twisting_vines"
        || iname == "minecraft:weeping_vines"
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
        || iname == "minecraft:short_dry_grass"
        || iname == "minecraft:bush"
        || iname == "minecraft:firefly_bush"
        || iname == "minecraft:leaf_litter"
        || iname == "minecraft:wildflowers"
        || iname == "minecraft:moss_carpet"
        || iname == "minecraft:pale_moss_carpet"
        || iname == "minecraft:pale_hanging_moss"
        || iname == "minecraft:mangrove_propagule"
        || iname == "minecraft:pitcher_pod"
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
    if lvl < 0 || lvl >= 7 { return res; }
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
    // 1. Note Block: increment note 0..24, update instrument from mob head above or block below, play if unblocked
    if bname == "minecraft:note_block" {
        let cur_note = redstone::get_prop_int(cur, "note", 0);
        let next_note = if cur_note < 0 || cur_note >= 24 { 0 } else { cur_note + 1 };
        let above = world::get_block_dim(w, dim, x, y + 1, z);
        let mh_inst, mh_jsnd, mh_bsnd, is_mob_head = note_block_mob_head_above(above);
        let below = world::get_block_dim(w, dim, x, y - 1, z);
        let below_inst, below_bsnd = note_block_instrument_for_below(below);
        let inst = if is_mob_head { mh_inst } else { below_inst };
        var updated = cur;
        if !is_mob_head {
            let s1, ok1 = redstone::set_prop_int(updated, "note", next_note);
            if ok1 { updated = s1; }
        }
        let s2, ok2 = redstone::set_prop_str(updated, "instrument", inst);
        if ok2 { updated = s2; }
        if updated != cur {
            world::set_block_dim(w, dim, x, y, z, updated);
            res.block_changed = true;
            res.new_state = updated;
        }
        if is_mob_head {
            set_result_sound(res, mh_jsnd, mh_bsnd, 3.0, 1.0);
        } else if blocks::is_air_like(above) {
            var jsnd: u8[>..] = [];
            format(jsnd, "minecraft:block.note_block.", below_inst);
            set_result_sound(res, jsnd, below_bsnd, 3.0, note_block_pitch(next_note));
        }
        res.handled = true;
        res.trigger_redstone = true;
        return res;
    }

    // 2. Cake & Candle Cakes
    if bname == "minecraft:cake" {
        let bites = redstone::get_prop_int(cur, "bites", 0);
        let cur_bites = if bites < 0 { 0 } else { bites };
        // Place candle on uneaten cake
        if cur_bites == 0 && (iname == "minecraft:candle" || str_has_suffix(iname, "_candle")) {
            var cc_name: u8[>..] = [];
            format(cc_name, iname, "_cake[lit=false]");
            let cc_id = blocks::id_by_state_str(cc_name);
            if cc_id >= 0 {
                let cc_state = cc_id as u16;
                world::set_block_dim(w, dim, x, y, z, cc_state);
                res.handled = true;
                res.block_changed = true;
                res.new_state = cc_state;
                res.consume_held = true;
                set_result_sound(res, "minecraft:block.cake.add_candle", "use.candle", 1.0, 1.0);
                return res;
            }
        }
        if player_food < 20 || creative {
            var next_st: u16 = blocks::AIR;
            if cur_bites < 6 {
                let nb, ok = redstone::set_prop_int(cur, "bites", cur_bites + 1);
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
                    set_result_sound(res, "minecraft:item.firecharge.use", "mob.ghast.fireball", 1.0, 1.0);
                } else {
                    set_result_sound(res, "minecraft:item.flintandsteel.use", "fire.ignite", 1.0, 1.0);
                }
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
        if !is_igniter && (player_food < 20 || creative) {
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
            res.trigger_redstone = true;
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
        } else if lvl >= 0 && lvl < 7 && is_compostable_item(iname) {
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
