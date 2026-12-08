// Comprehensive edition-agnostic right-click functional block interaction engine (Java 26.3 & Bedrock 1.26.66).
// Covers: Note Block (pitch + instrument), Cake & Candle Cakes, Composter, Cauldron (water/lava/powder snow),
// Campfire & Soul Campfire, Candles, Respawn Anchor, Bell, Jukebox, Dragon Egg, Sweet Berry Bush, Cave Vines,
// Beehive & Bee Nest, End Portal Frame, Flower Pot & Potted Plants, Lectern, Chiseled Bookshelf, Redstone Ore,
// Hoe tilling, Shovel pathing, Axe log stripping & copper de-waxing, Honeycomb copper waxing, and Workstation menus.
//
// Public invariants:
// - Edition-agnostic part-3 harvest/tool handlers (berries, beehives with 5-block campfire check, hoe/shovel/axe/wax)
//   using symbolic `blocks::*` and `item::*` lookups with zero hardcoded state IDs.
namespace interact;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import world.world;
import world.redstone;

import world.interact.functional_types;
import world.interact.functional_doors;

fn wift_is_copper_or_rod(bname: const u8[:]) -> bool {
    if bname == "minecraft:copper_ore"
        || bname == "minecraft:deepslate_copper_ore"
        || bname == "minecraft:raw_copper_block"
        || bname == "minecraft:copper_torch"
        || bname == "minecraft:copper_wall_torch" {
        return false;
    }
    return redstone::has_sub(bname, "copper") || redstone::has_sub(bname, "lightning_rod");
}

fn wift_sync_copper_door_partner(
    w:           world::World&,
    dim:         i32,
    x:           i32,
    y:           i32,
    z:           i32,
    cur:         u16,
    bname:       const u8[:],
    target_name: const u8[:],
    res:         InteractResult&,
) {
    if !str_has_suffix(bname, "_door") { return; }
    var cur_state: u8[>..] = [];
    blocks::append_canonical_state(cur, cur_state);
    let is_lower = redstone::has_sub(cur_state, "half=lower");
    let is_upper = !is_lower && redstone::has_sub(cur_state, "half=upper");
    if !is_lower && !is_upper { return; }
    if (is_lower && y >= 319) || (is_upper && y <= -64) { return; }
    let other_y = if is_lower { y + 1 } else { y - 1 };
    if other_y < -64 || other_y > 319 { return; }
    let other = world::get_block_dim(w, dim, x, other_y, z);
    var other_name: u8[>..] = [];
    blocks::append_name(other, other_name);
    if other_name != bname { return; }
    var other_state: u8[>..] = [];
    blocks::append_canonical_state(other, other_state);
    let want_half: const u8[:] = if is_lower { "half=upper" } else { "half=lower" };
    if !redstone::has_sub(other_state, want_half) { return; }
    let onext, ook = swap_block_base_name(other, target_name);
    if ook {
        world::set_block_dim(w, dim, x, other_y, z, onext);
        res.has_second_block = true;
        res.second_x = x;
        res.second_y = other_y;
        res.second_z = z;
        res.second_state = onext;
    }
}

fn interact_functional_blocks_part3(
    w:         world::World&,
    dim:       i32,
    x:         i32,
    y:         i32,
    z:         i32,
    cur:       u16,
    bname:     const u8[:],
    held_item: u16,
    iname:     const u8[:],
    creative:  bool,
    is_shovel: bool,
    is_axe:    bool,
) -> InteractResult {
    var res = InteractResult {};
    // 11. Sweet Berry Bush harvest
    if bname == "minecraft:sweet_berry_bush" {
        let age = redstone::get_prop_int(cur, "age", 0);
        if age == 2 && iname == "minecraft:bone_meal" { return res; }
        if age >= 2 {
            let next, ok = redstone::set_prop_int(cur, "age", 1);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.give_item_id = item::id_by_name("minecraft:sweet_berries");
                res.give_item_count = if age == 3 { 3 } else { 2 };
                set_result_sound(res, "minecraft:block.sweet_berry_bush.pick_berries", "block.sweet_berry_bush.pick", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }

    // 12. Cave Vines (glow berries) harvest
    if bname == "minecraft:cave_vines" || bname == "minecraft:cave_vines_plant" {
        if redstone::get_prop_bool(cur, "berries") {
            let next, ok = redstone::set_bool_prop(cur, "berries", false);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.give_item_id = item::id_by_name("minecraft:glow_berries");
                res.give_item_count = 1;
                set_result_sound(res, "minecraft:block.cave_vines.pick_berries", "pick_berries.cave_vines", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }

    // 13. Beehive & Bee Nest honey harvest (with vanilla 5-block lit campfire smoke check)
    if bname == "minecraft:beehive" || bname == "minecraft:bee_nest" {
        let hlvl = redstone::get_prop_int(cur, "honey_level", 0);
        if hlvl == 5 {
            var has_campfire = false;
            var dy: i32 = 1;
            while dy <= 5 {
                if y < -64 + dy { break; }
                let cy = y - dy;
                let cb = world::get_block_dim(w, dim, x, cy, z);
                var cname: u8[>..] = [];
                blocks::append_name(cb, cname);
                if (cname == "minecraft:campfire" || cname == "minecraft:soul_campfire") && redstone::get_prop_bool(cb, "lit") {
                    has_campfire = true;
                    break;
                }
                if blocks::is_solid(cb) && cname != "minecraft:hay_block" && !str_has_suffix(cname, "_carpet") {
                    break;
                }
                dy++;
            }
            if iname == "minecraft:shears" {
                let next, ok = redstone::set_prop_int(cur, "honey_level", 0);
                if ok {
                    world::set_block_dim(w, dim, x, y, z, next);
                    res.handled = true;
                    res.block_changed = true;
                    res.new_state = next;
                    res.give_item_id = item::id_by_name("minecraft:honeycomb");
                    res.give_item_count = 3;
                    res.anger_bees = !has_campfire && !creative;
                    res.safely_harvested_honey = has_campfire;
                    set_result_sound(res, "minecraft:block.beehive.shear", "block.beehive.shear", 1.0, 1.0);
                    return res;
                }
            } else if iname == "minecraft:glass_bottle" {
                let next, ok = redstone::set_prop_int(cur, "honey_level", 0);
                if ok {
                    world::set_block_dim(w, dim, x, y, z, next);
                    res.handled = true;
                    res.block_changed = true;
                    res.new_state = next;
                    res.replace_held_id = item::id_by_name("minecraft:honey_bottle");
                    res.anger_bees = !has_campfire && !creative;
                    res.safely_harvested_honey = has_campfire;
                    set_result_sound(res, "minecraft:item.bottle.fill", "bucket.fill_water", 1.0, 1.0);
                    return res;
                }
            }
        }
        return res;
    }

    // 14. End Portal Frame eye insertion
    if bname == "minecraft:end_portal_frame" {
        if !redstone::get_prop_bool(cur, "eye") && iname == "minecraft:ender_eye" {
            let next, ok = redstone::set_bool_prop(cur, "eye", true);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                set_result_sound(res, "minecraft:block.end_portal_frame.fill", "block.end_portal_frame.fill", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }

    // 15. Flower Pot & Potted Plants
    if bname == "minecraft:flower_pot" && iname.len > 10 && str_has_prefix(iname, "minecraft:") {
        var potted_name: u8[>..] = [];
        format(potted_name, "minecraft:potted_", iname[10..]);
        let pid = blocks::id_by_name(potted_name);
        if pid != blocks::AIR {
            world::set_block_dim(w, dim, x, y, z, pid);
            res.handled = true;
            res.block_changed = true;
            res.new_state = pid;
            res.consume_held = true;
            set_result_sound(res, "minecraft:block.grass.place", "dig.grass", 1.0, 1.0);
            return res;
        }
        return res;
    }
    if str_has_prefix(bname, "minecraft:potted_") && bname.len > 17 {
        let empty_pot = blocks::id_by_name("minecraft:flower_pot");
        if empty_pot != blocks::AIR {
            var plant_item: u8[>..] = [];
            format(plant_item, "minecraft:", bname[17..]);
            let iid = item::id_by_name(plant_item);
            world::set_block_dim(w, dim, x, y, z, empty_pot);
            res.handled = true;
            res.block_changed = true;
            res.new_state = empty_pot;
            if iid != item::ITEM_AIR {
                res.give_item_id = iid;
                res.give_item_count = 1;
            }
            set_result_sound(res, "minecraft:block.grass.break", "dig.grass", 1.0, 1.0);
            return res;
        }
    }

    // 16. Lectern (place / take exact book item)
    if bname == "minecraft:lectern" {
        let has_book = redstone::get_prop_bool(cur, "has_book");
        if !has_book && (iname == "minecraft:writable_book" || iname == "minecraft:written_book") {
            let next, ok = redstone::set_bool_prop(cur, "has_book", true);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                store_lectern_book_dim(dim, x, y, z, held_item);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.book.put", "item.book.put", 1.0, 1.0);
                return res;
            }
        } else if has_book && held_item == item::ITEM_AIR {
            let next, ok = redstone::set_bool_prop(cur, "has_book", false);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                let book_id = take_lectern_book_dim(dim, x, y, z);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.give_item_id = book_id;
                res.give_item_count = 1;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.book.page_turn", "item.book.page_turn", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }

    // 16b. Beds
    if str_has_suffix(bname, "_bed") {
        return interact_bed(w, dim, x, y, z);
    }

    // 17. Chiseled Bookshelf (insert / pickup books in slots 0..5)
    if bname == "minecraft:chiseled_bookshelf" {
        if is_book_item(iname) {
            for si in 6 {
                var key: u8[>..] = [];
                format(key, "slot_", si, "_occupied");
                if !redstone::get_prop_bool(cur, key) {
                    let next, ok = redstone::set_bool_prop(cur, key, true);
                    if ok {
                        world::set_block_dim(w, dim, x, y, z, next);
                        res.handled = true;
                        res.block_changed = true;
                        res.new_state = next;
                        res.consume_held = true;
                        res.trigger_redstone = true;
                        set_result_sound(res, "minecraft:block.chiseled_bookshelf.insert", "insert.chiseled_bookshelf", 1.0, 1.0);
                        return res;
                    }
                }
            }
        } else if held_item == item::ITEM_AIR {
            var si: i32 = 5;
            while si >= 0 {
                var key: u8[>..] = [];
                format(key, "slot_", si, "_occupied");
                if redstone::get_prop_bool(cur, key) {
                    let next, ok = redstone::set_bool_prop(cur, key, false);
                    if ok {
                        world::set_block_dim(w, dim, x, y, z, next);
                        res.handled = true;
                        res.block_changed = true;
                        res.new_state = next;
                        res.give_item_id = item::id_by_name("minecraft:book");
                        res.give_item_count = 1;
                        res.trigger_redstone = true;
                        set_result_sound(res, "minecraft:block.chiseled_bookshelf.pickup", "pickup.chiseled_bookshelf", 1.0, 1.0);
                        return res;
                    }
                }
                si--;
            }
        }
        return res;
    }

    // 18. Redstone Ore glow activation
    if bname == "minecraft:redstone_ore" || bname == "minecraft:deepslate_redstone_ore" {
        if !redstone::get_prop_bool(cur, "lit") {
            let next, ok = redstone::set_bool_prop(cur, "lit", true);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                return res;
            }
        }
        return res;
    }

    // 19. Tool-on-Block Functional Interactions (Hoe till, Shovel path, Axe strip/de-wax/scrape, Honeycomb wax)
    if held_item != item::ITEM_AIR && item::is_hoe(held_item) {
        if bname == "minecraft:rooted_dirt" {
            world::set_block_dim(w, dim, x, y, z, blocks::DIRT);
            res.handled = true;
            res.block_changed = true;
            res.new_state = blocks::DIRT;
            let roots_id = item::id_by_name("minecraft:hanging_roots");
            if roots_id != item::ITEM_AIR {
                res.give_item_id = roots_id;
                res.give_item_count = 1;
            }
            set_result_sound(res, "minecraft:item.hoe.till", "use.gravel", 1.0, 1.0);
            return res;
        }
        let above = if y >= 319 { blocks::AIR } else { world::get_block_dim(w, dim, x, y + 1, z) };
        if blocks::is_air_like(above) {
            if bname == "minecraft:dirt" || bname == "minecraft:grass_block" || bname == "minecraft:dirt_path" {
                world::set_block_dim(w, dim, x, y, z, blocks::FARMLAND);
                res.handled = true;
                res.block_changed = true;
                res.new_state = blocks::FARMLAND;
                set_result_sound(res, "minecraft:item.hoe.till", "use.gravel", 1.0, 1.0);
                return res;
            } else if bname == "minecraft:coarse_dirt" {
                world::set_block_dim(w, dim, x, y, z, blocks::DIRT);
                res.handled = true;
                res.block_changed = true;
                res.new_state = blocks::DIRT;
                set_result_sound(res, "minecraft:item.hoe.till", "use.gravel", 1.0, 1.0);
                return res;
            }
        }
    }
    if is_shovel {
        let above = if y >= 319 { blocks::AIR } else { world::get_block_dim(w, dim, x, y + 1, z) };
        if blocks::is_air_like(above)
            && (bname == "minecraft:grass_block"
                || bname == "minecraft:dirt"
                || bname == "minecraft:coarse_dirt"
                || bname == "minecraft:podzol"
                || bname == "minecraft:mycelium"
                || bname == "minecraft:rooted_dirt") {
                let path_id = blocks::id_by_name("minecraft:dirt_path");
                if path_id != blocks::AIR {
                    world::set_block_dim(w, dim, x, y, z, path_id);
                    res.handled = true;
                    res.block_changed = true;
                    res.new_state = path_id;
                    set_result_sound(res, "minecraft:item.shovel.flatten", "use.grass", 1.0, 1.0);
                    return res;
                }
            }
    }
    if is_axe {
        if is_strippable_wood(bname) && str_has_prefix(bname, "minecraft:") && bname.len > 10 {
            var stripped: u8[>..] = [];
            format(stripped, "minecraft:stripped_", bname[10..]);
            let next, ok = swap_block_base_name(cur, stripped);
            if ok && next != cur {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                set_result_sound(res, "minecraft:item.axe.strip", "use.wood", 1.0, 1.0);
                return res;
            }
        } else if str_has_prefix(bname, "minecraft:waxed_") && bname.len > 16 {
            var unwaxed: u8[>..] = [];
            format(unwaxed, "minecraft:", bname[16..]);
            let next, ok = swap_block_base_name(cur, unwaxed);
            if ok && next != cur {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                wift_sync_copper_door_partner(w, dim, x, y, z, cur, bname, unwaxed, res);
                set_result_sound(res, "minecraft:item.axe.wax_off", "copper.wax.off", 1.0, 1.0);
                return res;
            }
        } else if wift_is_copper_or_rod(bname) {
            var scraped: u8[>..] = [];
            if str_has_prefix(bname, "minecraft:oxidized_") && bname.len > 19 {
                format(scraped, "minecraft:weathered_", bname[19..]);
            } else if str_has_prefix(bname, "minecraft:weathered_") && bname.len > 20 {
                format(scraped, "minecraft:exposed_", bname[20..]);
            } else if bname == "minecraft:exposed_copper" {
                scraped.append("minecraft:copper_block");
            } else if str_has_prefix(bname, "minecraft:exposed_") && bname.len > 18 {
                format(scraped, "minecraft:", bname[18..]);
            }
            if scraped.len > 0 {
                let next, ok = swap_block_base_name(cur, scraped);
                if ok && next != cur {
                    world::set_block_dim(w, dim, x, y, z, next);
                    res.handled = true;
                    res.block_changed = true;
                    res.new_state = next;
                    wift_sync_copper_door_partner(w, dim, x, y, z, cur, bname, scraped, res);
                    set_result_sound(res, "minecraft:item.axe.scrape", "scrape", 1.0, 1.0);
                    return res;
                }
            }
        }
    }
    if iname == "minecraft:honeycomb"
        && str_has_prefix(bname, "minecraft:")
        && !str_has_prefix(bname, "minecraft:waxed_")
        && bname.len > 10 {
        if wift_is_copper_or_rod(bname) {
            var waxed: u8[>..] = [];
            format(waxed, "minecraft:waxed_", bname[10..]);
            let next, ok = swap_block_base_name(cur, waxed);
            if ok && next != cur {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                wift_sync_copper_door_partner(w, dim, x, y, z, cur, bname, waxed, res);
                set_result_sound(res, "minecraft:item.honeycomb.wax_on", "copper.wax.on", 1.0, 1.0);
                return res;
            }
        }
    }
    return res;
}
