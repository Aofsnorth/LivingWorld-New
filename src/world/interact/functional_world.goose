// Comprehensive edition-agnostic right-click functional block interaction engine (Java 26.3 & Bedrock 1.26.66).
// Covers: Note Block (pitch + instrument), Cake & Candle Cakes, Composter, Cauldron (water/lava/powder snow),
// Campfire & Soul Campfire, Candles, Respawn Anchor, Bell, Jukebox, Dragon Egg, Sweet Berry Bush, Cave Vines,
// Beehive & Bee Nest, End Portal Frame, Flower Pot & Potted Plants, Lectern, Chiseled Bookshelf, Redstone Ore,
// Hoe tilling, Shovel pathing, Axe log stripping & copper de-waxing, Honeycomb copper waxing, and Workstation menus.
//
// Public invariants:
// - Edition-agnostic part-2 block handlers (cauldrons `0..3`, campfires, candles, anchors, bells, dragon egg) returning
//   structured `InteractResult` state transitions and dual Java/Bedrock sound identifiers.
namespace interact;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import world.world;
import world.redstone;

import world.interact.functional_types;

fn interact_functional_blocks_part2(
    w:          world::World&,
    dim:        i32,
    x:          i32,
    y:          i32,
    z:          i32,
    cur:        u16,
    bname:      const u8[:],
    held_item:  u16,
    iname:      const u8[:],
    is_igniter: bool,
    is_shovel:  bool,
) -> InteractResult {
    var res = InteractResult {};
    // 4. Cauldrons (empty, water, lava, powder snow; levels 0..3)
    if bname == "minecraft:cauldron"
        || bname == "minecraft:water_cauldron"
        || bname == "minecraft:lava_cauldron"
        || bname == "minecraft:powder_snow_cauldron" {
        // Bucket fill/replace works on any cauldron variant in vanilla Java 26.3
        if iname == "minecraft:water_bucket" {
            let ns = blocks::id_by_state_str("minecraft:water_cauldron[level=3]");
            if ns >= 0 {
                world::set_block_dim(w, dim, x, y, z, ns as u16);
                res.handled = true;
                res.block_changed = true;
                res.new_state = ns as u16;
                res.replace_held_id = item::id_by_name("minecraft:bucket");
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.bucket.empty", "bucket.empty_water", 1.0, 1.0);
                return res;
            }
        } else if iname == "minecraft:lava_bucket" {
            let ns = blocks::id_by_name("minecraft:lava_cauldron");
            if ns != blocks::AIR {
                world::set_block_dim(w, dim, x, y, z, ns);
                res.handled = true;
                res.block_changed = true;
                res.new_state = ns;
                res.replace_held_id = item::id_by_name("minecraft:bucket");
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.bucket.empty_lava", "bucket.empty_lava", 1.0, 1.0);
                return res;
            }
        } else if iname == "minecraft:powder_snow_bucket" {
            let ns = blocks::id_by_state_str("minecraft:powder_snow_cauldron[level=3]");
            if ns >= 0 {
                world::set_block_dim(w, dim, x, y, z, ns as u16);
                res.handled = true;
                res.block_changed = true;
                res.new_state = ns as u16;
                res.replace_held_id = item::id_by_name("minecraft:bucket");
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.bucket.empty_powder_snow", "bucket.empty_powder_snow", 1.0, 1.0);
                return res;
            }
        }
    }
    if bname == "minecraft:cauldron" {
        if iname == "minecraft:potion" {
            let ns = blocks::id_by_state_str("minecraft:water_cauldron[level=1]");
            if ns >= 0 {
                world::set_block_dim(w, dim, x, y, z, ns as u16);
                res.handled = true;
                res.block_changed = true;
                res.new_state = ns as u16;
                res.replace_held_id = item::id_by_name("minecraft:glass_bottle");
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.bottle.empty", "bucket.empty_water", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }
    if bname == "minecraft:water_cauldron" {
        let lvl = redstone::get_prop_int(cur, "level", 1);
        if iname == "minecraft:bucket" && lvl == 3 {
            let empty_c = blocks::id_by_name("minecraft:cauldron");
            world::set_block_dim(w, dim, x, y, z, empty_c);
            res.handled = true;
            res.block_changed = true;
            res.new_state = empty_c;
            res.replace_held_id = item::id_by_name("minecraft:water_bucket");
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:item.bucket.fill", "bucket.fill_water", 1.0, 1.0);
            return res;
        } else if iname == "minecraft:glass_bottle" && lvl >= 1 {
            var next_st: u16 = blocks::id_by_name("minecraft:cauldron");
            if lvl > 1 {
                let ns, ok = redstone::set_prop_int(cur, "level", lvl - 1);
                if ok { next_st = ns; }
            }
            world::set_block_dim(w, dim, x, y, z, next_st);
            res.handled = true;
            res.block_changed = true;
            res.new_state = next_st;
            res.replace_held_id = item::id_by_name("minecraft:potion");
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:item.bottle.fill", "bucket.fill_water", 1.0, 1.0);
            return res;
        } else if iname == "minecraft:potion" && lvl < 3 {
            let ns, ok = redstone::set_prop_int(cur, "level", lvl + 1);
            if ok {
                world::set_block_dim(w, dim, x, y, z, ns);
                res.handled = true;
                res.block_changed = true;
                res.new_state = ns;
                res.replace_held_id = item::id_by_name("minecraft:glass_bottle");
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.bottle.empty", "bucket.empty_water", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }
    if bname == "minecraft:lava_cauldron" {
        if iname == "minecraft:bucket" {
            let empty_c = blocks::id_by_name("minecraft:cauldron");
            world::set_block_dim(w, dim, x, y, z, empty_c);
            res.handled = true;
            res.block_changed = true;
            res.new_state = empty_c;
            res.replace_held_id = item::id_by_name("minecraft:lava_bucket");
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:item.bucket.fill_lava", "bucket.fill_lava", 1.0, 1.0);
            return res;
        }
        return res;
    }
    if bname == "minecraft:powder_snow_cauldron" {
        let lvl = redstone::get_prop_int(cur, "level", 1);
        if iname == "minecraft:bucket" && lvl == 3 {
            let empty_c = blocks::id_by_name("minecraft:cauldron");
            world::set_block_dim(w, dim, x, y, z, empty_c);
            res.handled = true;
            res.block_changed = true;
            res.new_state = empty_c;
            res.replace_held_id = item::id_by_name("minecraft:powder_snow_bucket");
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:item.bucket.fill_powder_snow", "bucket.fill_powder_snow", 1.0, 1.0);
            return res;
        }
        return res;
    }

    // 5. Campfire & Soul Campfire
    if bname == "minecraft:campfire" || bname == "minecraft:soul_campfire" {
        let lit = redstone::get_prop_bool(cur, "lit");
        let wl = redstone::get_prop_bool(cur, "waterlogged");
        if lit && is_shovel {
            let next, ok = redstone::set_bool_prop(cur, "lit", false);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                set_result_sound(res, "minecraft:block.fire.extinguish", "random.fizz", 0.5, 2.0);
                return res;
            }
        } else if iname == "minecraft:water_bucket" {
            if dim == world::DIM_NETHER {
                res.handled = true;
                res.replace_held_id = item::id_by_name("minecraft:bucket");
                set_result_sound(res, "minecraft:block.fire.extinguish", "random.fizz", 0.5, 2.0);
                return res;
            }
            if lit || !wl {
                var next = cur;
                var changed = false;
                if lit {
                    let st_unlit, ok_l = redstone::set_bool_prop(next, "lit", false);
                    if ok_l {
                        next = st_unlit;
                        changed = true;
                    }
                }
                if !wl {
                    let st_wl, ok_w = redstone::set_bool_prop(next, "waterlogged", true);
                    if ok_w {
                        next = st_wl;
                        changed = true;
                    }
                }
                if changed {
                    world::set_block_dim(w, dim, x, y, z, next);
                    res.handled = true;
                    res.block_changed = true;
                    res.new_state = next;
                    res.replace_held_id = item::id_by_name("minecraft:bucket");
                    if lit {
                        set_result_sound(res, "minecraft:block.fire.extinguish", "random.fizz", 0.5, 2.0);
                    } else {
                        set_result_sound(res, "minecraft:item.bucket.empty", "bucket.empty_water", 1.0, 1.0);
                    }
                    return res;
                }
            }
        } else if !lit && !wl && is_igniter {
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
        return res;
    }

    // 6. Candles (light, extinguish, stack 1..4)
    if bname == "minecraft:candle" || str_has_suffix(bname, "_candle") {
        let lit = redstone::get_prop_bool(cur, "lit");
        let wl = redstone::get_prop_bool(cur, "waterlogged");
        if !lit && !wl && is_igniter {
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
        } else if lit && held_item == item::ITEM_AIR {
            let next, ok = redstone::set_bool_prop(cur, "lit", false);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                set_result_sound(res, "minecraft:block.candle.extinguish", "extinguish.candle", 1.0, 1.0);
                return res;
            }
        } else if iname == bname {
            let cnt = redstone::get_prop_int(cur, "candles", 1);
            if cnt < 4 {
                let next, ok = redstone::set_prop_int(cur, "candles", cnt + 1);
                if ok {
                    world::set_block_dim(w, dim, x, y, z, next);
                    res.handled = true;
                    res.block_changed = true;
                    res.new_state = next;
                    res.consume_held = true;
                    set_result_sound(res, "minecraft:block.candle.place", "use.candle", 1.0, 1.0);
                    return res;
                }
            }
        }
        return res;
    }

    // 7. Respawn Anchor (parity with interact_respawn_anchor_dim: explode outside Nether)
    if bname == "minecraft:respawn_anchor" {
        let ch = redstone::get_prop_int(cur, "charges", 0);
        if iname == "minecraft:glowstone" && ch < 4 {
            let next, ok = redstone::set_prop_int(cur, "charges", ch + 1);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:block.respawn_anchor.charge", "respawn_anchor.charge", 1.0, 1.0);
                return res;
            }
            return res;
        }
        if ch > 0 {
            if dim != world::DIM_NETHER {
                world::set_block_dim(w, dim, x, y, z, blocks::AIR);
                res.handled = true;
                res.block_changed = true;
                res.new_state = blocks::AIR;
                res.trigger_explosion = true;
                res.explosion_power = 5.0;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:entity.generic.explode", "random.explode", 4.0, 1.0);
                return res;
            }
            res.handled = true;
            res.set_respawn = true;
            res.chat_message = copy_str64("Respawn point set");
            set_result_sound(res, "minecraft:block.respawn_anchor.set_spawn", "respawn_anchor.set_spawn", 1.0, 1.0);
            return res;
        }
        return res;
    }

    // 8. Bell
    if bname == "minecraft:bell" {
        res.handled = true;
        set_result_sound(res, "minecraft:block.bell.use", "block.bell.hit", 2.0, 1.0);
        return res;
    }

    // 9. Jukebox
    if bname == "minecraft:jukebox" {
        let has_rec = redstone::get_prop_bool(cur, "has_record");
        if !has_rec && str_has_prefix(iname, "minecraft:music_disc_") {
            let next, ok = redstone::set_bool_prop(cur, "has_record", true);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                store_jukebox_disc_dim(dim, x, y, z, held_item);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:block.note_block.harp", "note.harp", 1.0, 1.0);
                return res;
            }
        } else if has_rec {
            let next, ok = redstone::set_bool_prop(cur, "has_record", false);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                let disc = take_jukebox_disc_dim(dim, x, y, z);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.give_item_id = disc;
                res.give_item_count = 1;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:block.lever.click", "random.click", 0.5, 0.8);
                return res;
            }
        }
        return res;
    }

    // 10. Dragon Egg teleport
    if cur == blocks::DRAGON_EGG || bname == "minecraft:dragon_egg" {
        let min_y: i32 = if dim == world::DIM_OVERWORLD { -64 } else { 0 };
        let max_y: i32 = if dim == world::DIM_NETHER { 127 } else if dim == world::DIM_END { 255 } else { 319 };
        for attempt in 64 {
            let h1 = ((w.age as! u64) * 6364136223846793005 + (attempt as u64) * 1442695040888963407 + ((x ^ z) as! u64)) ^ (y as! u64);
            let dx = ((h1 % 31) as i32) - 15;
            let dy = (((h1 >> 8) % 15) as i32) - 7;
            let dz = (((h1 >> 16) % 31) as i32) - 15;
            if dx == 0 && dy == 0 && dz == 0 { continue; }
            let tx = x + dx;
            let ty = y + dy;
            let tz = z + dz;
            if ty < min_y || ty > max_y { continue; }
            let target_blk, loaded = world::get_block_if_loaded_dim(w, dim, tx, ty, tz);
            if loaded && blocks::is_air_like(target_blk) {
                world::set_block_dim(w, dim, x, y, z, blocks::AIR);
                world::set_block_dim(w, dim, tx, ty, tz, blocks::DRAGON_EGG);
                res.handled = true;
                res.block_changed = true;
                res.new_state = blocks::AIR;
                res.has_second_block = true;
                res.second_x = tx;
                res.second_y = ty;
                res.second_z = tz;
                res.second_state = blocks::DRAGON_EGG;
                set_result_sound(res, "minecraft:entity.enderman.teleport", "mob.endermen.portal", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }

    return res;
}
