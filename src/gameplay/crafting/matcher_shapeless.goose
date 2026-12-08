// Edition-agnostic shapeless & shaped crafting recipe matcher (Java 26.3 Wilderness Bound).
//
// Public invariants:
// - Pure order-independent shapeless matcher over `grid[0..total]` (up to 9 slots); returns `item::empty_stack()` when unmatched.
namespace crafting;

import std;
import gameplay.item;
import gameplay.crafting.helpers;

// Returns true when `id` is a non-stackable item eligible for vanilla RepairItemRecipe combining.
fn is_repairable_gear(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    let pr = item::props(id);
    if pr.max_stack != 1 { return false; }
    return item::max_durability(id) > 0;
}

// Vanilla RepairItemRecipe durability formula (`ItemStack.durability` is damage taken: 0 = new, max_d = broken).
fn compute_repair_damage(item_id: u16, d1: i16, d2: i16) -> i16 {
    let max_d = item::max_durability(item_id) as i64;
    if max_d <= 0 { return 0; }
    let raw_rem1 = max_d - d1;
    let raw_rem2 = max_d - d2;
    let rem1 = if raw_rem1 < 0 { 0 } else if raw_rem1 > max_d { max_d } else { raw_rem1 };
    let rem2 = if raw_rem2 < 0 { 0 } else if raw_rem2 > max_d { max_d } else { raw_rem2 };
    let bonus = (max_d * 5) / 100;
    var new_rem = rem1 + rem2 + bonus;
    if new_rem > max_d { new_rem = max_d; }
    let new_damage = max_d - new_rem;
    if new_damage <= 0 { return 0; }
    if new_damage > 32767 { return 32767; }
    return new_damage as i16;
}

// Match vanilla shapeless 2-item gear repair from live ItemStacks, applying the 5% durability bonus.
fn match_shapeless_repair_stacks(grid: const item::ItemStack[:], total: i64) -> item::ItemStack {
    if total <= 0 || total > 9 { return item::empty_stack(); }
    let limit = if total < grid.len { total } else { grid.len };
    if limit <= 0 { return item::empty_stack(); }
    var non_empty: i32 = 0;
    var idx0:      i64 = -1;
    var idx1:      i64 = -1;
    for i in limit {
        if !item::is_empty(grid[i]) {
            if non_empty == 0 {
                idx0 = i;
            } else if non_empty == 1 {
                idx1 = i;
            } else {
                return item::empty_stack();
            }
            non_empty++;
        }
    }
    if non_empty != 2 { return item::empty_stack(); }
    let a = grid[idx0];
    let b = grid[idx1];
    if a.count != 1 || b.count != 1 || a.item_id != b.item_id || !is_repairable_gear(a.item_id) {
        return item::empty_stack();
    }
    return item::ItemStack {
        item_id:    a.item_id,
        count:      1,
        durability: compute_repair_damage(a.item_id, a.durability, b.durability),
    };
}

fn crms_is_moss_or_vine(id: u16) -> bool {
    return is_named(id, "minecraft:vine") || is_named(id, "minecraft:moss_block");
}

fn crms_is_dye(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    var name: u8[>..] = [];
    item::append_name(id, name);
    return item::has_suffix(name, "_dye");
}

fn crms_is_dyeable_armor(id: u16) -> bool {
    return is_named(id, "minecraft:leather_helmet")
        || is_named(id, "minecraft:leather_chestplate")
        || is_named(id, "minecraft:leather_leggings")
        || is_named(id, "minecraft:leather_boots")
        || is_named(id, "minecraft:leather_horse_armor")
        || is_named(id, "minecraft:wolf_armor");
}

fn crms_match_recolor_pair(target: u16, dye: u16) -> item::ItemStack {
    if !crms_is_dye(dye) || target == item::ITEM_AIR { return item::empty_stack(); }
    if is_any_cushion(target) {
        let recolored = replace_suffix_item(dye, "_dye", "_cushion");
        if recolored != item::ITEM_AIR && recolored != target {
            return item::ItemStack { item_id: recolored, count: 1 };
        }
    }
    if replace_suffix_item(target, "_wool", "_dye") != item::ITEM_AIR {
        let recolored = replace_suffix_item(dye, "_dye", "_wool");
        if recolored != item::ITEM_AIR && recolored != target {
            return item::ItemStack { item_id: recolored, count: 1 };
        }
    }
    if replace_suffix_item(target, "_carpet", "_dye") != item::ITEM_AIR {
        let recolored = replace_suffix_item(dye, "_dye", "_carpet");
        if recolored != item::ITEM_AIR && recolored != target {
            return item::ItemStack { item_id: recolored, count: 1 };
        }
    }
    if replace_suffix_item(target, "_bed", "_dye") != item::ITEM_AIR {
        let recolored = replace_suffix_item(dye, "_dye", "_bed");
        if recolored != item::ITEM_AIR && recolored != target {
            return item::ItemStack { item_id: recolored, count: 1 };
        }
    }
    if is_named(target, "minecraft:candle") {
        let recolored = replace_suffix_item(dye, "_dye", "_candle");
        if recolored != item::ITEM_AIR && recolored != target {
            return item::ItemStack { item_id: recolored, count: 1 };
        }
    }
    if is_named(target, "minecraft:shulker_box") || replace_suffix_item(target, "_shulker_box", "_dye") != item::ITEM_AIR {
        let recolored = replace_suffix_item(dye, "_dye", "_shulker_box");
        if recolored != item::ITEM_AIR && recolored != target {
            return item::ItemStack { item_id: recolored, count: 1 };
        }
    }
    if is_named(target, "minecraft:bundle") || replace_suffix_item(target, "_bundle", "_dye") != item::ITEM_AIR {
        let recolored = replace_suffix_item(dye, "_dye", "_bundle");
        if recolored != item::ITEM_AIR && recolored != target {
            return item::ItemStack { item_id: recolored, count: 1 };
        }
    }
    return item::empty_stack();
}

// Match variable-size (2..9 slot) vanilla special shapeless recipes:
// - ArmorDyeRecipe: 1 dyeable leather/wolf armor + 1..8 dyes -> dyed armor
// - FireworkRocketRecipe: 1 paper + 1..3 gunpowder + 0..7 firework_star -> 3 firework_rocket
// - BookCloningRecipe: 1 written_book + 1..8 writable_book -> N written_book
fn crms_match_special_shapeless(items: const u16[:], non_empty: i32) -> item::ItemStack {
    if non_empty < 2 || non_empty > 9 || non_empty > items.len { return item::empty_stack(); }
    var armor_id:     u16 = item::ITEM_AIR;
    var armor_cnt:    i32 = 0;
    var dye_cnt:      i32 = 0;
    var paper_cnt:    i32 = 0;
    var gp_cnt:       i32 = 0;
    var star_cnt:     i32 = 0;
    var written_cnt:  i32 = 0;
    var writable_cnt: i32 = 0;

    for i in non_empty {
        let it = items[i];
        if crms_is_dyeable_armor(it) {
            armor_id = it;
            armor_cnt++;
        } else if crms_is_dye(it) {
            dye_cnt++;
        } else if is_named(it, "minecraft:paper") {
            paper_cnt++;
        } else if is_named(it, "minecraft:gunpowder") {
            gp_cnt++;
        } else if is_named(it, "minecraft:firework_star") {
            star_cnt++;
        } else if is_named(it, "minecraft:written_book") {
            written_cnt++;
        } else if is_named(it, "minecraft:writable_book") {
            writable_cnt++;
        }
    }

    if armor_cnt == 1 && dye_cnt >= 1 && armor_cnt + dye_cnt == non_empty {
        return item::ItemStack { item_id: armor_id, count: 1 };
    }
    if paper_cnt == 1 && gp_cnt >= 1 && gp_cnt <= 3 && paper_cnt + gp_cnt + star_cnt == non_empty {
        return stack_named("minecraft:firework_rocket", 3);
    }
    if written_cnt == 1 && writable_cnt >= 1 && written_cnt + writable_cnt == non_empty {
        return stack_named("minecraft:written_book", writable_cnt as u8);
    }
    return item::empty_stack();
}

fn match_shapeless(grid: const u16[:], total: i64) -> item::ItemStack {
    if total <= 0 || total > 9 { return item::empty_stack(); }
    let limit = if total < grid.len { total } else { grid.len };
    if limit <= 0 { return item::empty_stack(); }
    var non_empty: i32    = 0;
    var items:     u16[9] = [0; 9];
    for i in limit {
        if grid[i] != item::ITEM_AIR {
            if non_empty >= 9 { return item::empty_stack(); }
            items[non_empty] = grid[i];
            non_empty++;
        }
    }
    if non_empty == 2 {
        let a = items[0];
        let b = items[1];
        // Flint and steel: 1 iron ingot + 1 flint
        if (a == item::ITEM_IRON_INGOT && is_named(b, "minecraft:flint"))
            || (b == item::ITEM_IRON_INGOT && is_named(a, "minecraft:flint")) {
            return stack_named("minecraft:flint_and_steel", 1);
        }
        // Eye of Ender: 1 ender_pearl + 1 blaze_powder
        if (is_named(a, "minecraft:ender_pearl") && is_named(b, "minecraft:blaze_powder"))
            || (is_named(b, "minecraft:ender_pearl") && is_named(a, "minecraft:blaze_powder")) {
            return stack_named("minecraft:ender_eye", 1);
        }
        // Magma Cream: 1 blaze_powder + 1 slime_ball
        if (is_named(a, "minecraft:blaze_powder") && is_named(b, "minecraft:slime_ball"))
            || (is_named(b, "minecraft:blaze_powder") && is_named(a, "minecraft:slime_ball")) {
            return stack_named("minecraft:magma_cream", 1);
        }
        // Mossy Cobblestone: 1 cobblestone + 1 vine or moss_block
        if (a == item::ITEM_COBBLESTONE && crms_is_moss_or_vine(b))
            || (b == item::ITEM_COBBLESTONE && crms_is_moss_or_vine(a)) {
            return stack_named("minecraft:mossy_cobblestone", 1);
        }
        // Mossy Stone Bricks: 1 stone_bricks + 1 vine or moss_block
        if (is_named(a, "minecraft:stone_bricks") && crms_is_moss_or_vine(b))
            || (is_named(b, "minecraft:stone_bricks") && crms_is_moss_or_vine(a)) {
            return stack_named("minecraft:mossy_stone_bricks", 1);
        }
        // Vanilla & Wilderness Bound 26.3 dye recoloring (cushions, wool, carpets, beds, candles)
        let recolor_ab = crms_match_recolor_pair(a, b);
        if !item::is_empty(recolor_ab) { return recolor_ab; }
        let recolor_ba = crms_match_recolor_pair(b, a);
        if !item::is_empty(recolor_ba) { return recolor_ba; }
        // Vanilla shapeless tool/weapon/armor repair: 2 identical non-stackable gear items.
        // Note: ID-only grids carry no damage values; live stack grids use `match_shapeless_repair_stacks`.
        if a == b && is_repairable_gear(a) {
            return item::ItemStack { item_id: a, count: 1 };
        }
    }
    if non_empty == 3 {
        // Mushroom Stew: bowl + red_mushroom + brown_mushroom
        var bowl_cnt:  i32 = 0;
        var red_m_cnt: i32 = 0;
        var brn_m_cnt: i32 = 0;
        // Pumpkin Pie: pumpkin + sugar + egg
        var pump_cnt:  i32 = 0;
        var sugar_cnt: i32 = 0;
        var egg_cnt:   i32 = 0;
        // Fermented Spider Eye: spider_eye + brown_mushroom + sugar
        var eye_cnt: i32 = 0;
        // Fire Charge: blaze_powder + coal/charcoal + gunpowder -> 3
        var bp_cnt:   i32 = 0;
        var coal_cnt: i32 = 0;
        var gp_cnt:   i32 = 0;
        // Book and Quill (writable_book): book + ink_sac + feather
        var book_cnt:  i32 = 0;
        var ink_cnt:   i32 = 0;
        var feath_cnt: i32 = 0;

        for i in 3 {
            let it = items[i];
            if is_named(it, "minecraft:bowl") { bowl_cnt++; }
            else if is_named(it, "minecraft:red_mushroom") { red_m_cnt++; }
            else if is_named(it, "minecraft:brown_mushroom") { brn_m_cnt++; }
            else if is_named(it, "minecraft:pumpkin") { pump_cnt++; }
            else if is_named(it, "minecraft:sugar") { sugar_cnt++; }
            else if is_any_egg(it) { egg_cnt++; }
            else if is_named(it, "minecraft:spider_eye") { eye_cnt++; }
            else if is_named(it, "minecraft:blaze_powder") { bp_cnt++; }
            else if is_coal_or_charcoal(it) { coal_cnt++; }
            else if is_named(it, "minecraft:gunpowder") { gp_cnt++; }
            else if is_named(it, "minecraft:book") { book_cnt++; }
            else if is_named(it, "minecraft:ink_sac") { ink_cnt++; }
            else if is_named(it, "minecraft:feather") { feath_cnt++; }
        }
        if bowl_cnt == 1 && red_m_cnt == 1 && brn_m_cnt == 1 {
            return stack_named("minecraft:mushroom_stew", 1);
        }
        if pump_cnt == 1 && sugar_cnt == 1 && egg_cnt == 1 {
            return stack_named("minecraft:pumpkin_pie", 1);
        }
        if eye_cnt == 1 && brn_m_cnt == 1 && sugar_cnt == 1 {
            return stack_named("minecraft:fermented_spider_eye", 1);
        }
        if bp_cnt == 1 && coal_cnt == 1 && gp_cnt == 1 {
            return stack_named("minecraft:fire_charge", 3);
        }
        if book_cnt == 1 && ink_cnt == 1 && feath_cnt == 1 {
            return stack_named("minecraft:writable_book", 1);
        }
    }
    if non_empty == 4 {
        // Book: 3 paper + 1 leather
        var paper_cnt:   i32 = 0;
        var leather_cnt: i32 = 0;
        for i in 4 {
            if is_named(items[i], "minecraft:paper") { paper_cnt++; }
            else if is_named(items[i], "minecraft:leather") { leather_cnt++; }
        }
        if paper_cnt == 3 && leather_cnt == 1 {
            return stack_named("minecraft:book", 1);
        }
    }
    if non_empty == 7 {
        // Beetroot Soup: 1 bowl + 6 beetroot
        var bowl_cnt: i32 = 0;
        var beet_cnt: i32 = 0;
        for i in 7 {
            if is_named(items[i], "minecraft:bowl") { bowl_cnt++; }
            else if is_named(items[i], "minecraft:beetroot") { beet_cnt++; }
        }
        if bowl_cnt == 1 && beet_cnt == 6 {
            return stack_named("minecraft:beetroot_soup", 1);
        }
    }
    if non_empty == 9 {
        // Concrete Powder: 1 dye + 4 sand + 4 gravel -> 8 <color>_concrete_powder
        var dye_id:     u16 = item::ITEM_AIR;
        var dye_cnt:    i32 = 0;
        var sand_cnt:   i32 = 0;
        var gravel_cnt: i32 = 0;
        for i in 9 {
            let it = items[i];
            if crms_is_dye(it) { dye_id = it; dye_cnt++; }
            else if is_named(it, "minecraft:sand") { sand_cnt++; }
            else if is_named(it, "minecraft:gravel") { gravel_cnt++; }
        }
        if dye_cnt == 1 && sand_cnt == 4 && gravel_cnt == 4 {
            let powder = replace_suffix_item(dye_id, "_dye", "_concrete_powder");
            if powder != item::ITEM_AIR {
                return item::ItemStack { item_id: powder, count: 8 };
            }
        }
    }
    if non_empty >= 2 {
        let special = crms_match_special_shapeless(items, non_empty);
        if !item::is_empty(special) { return special; }
    }
    return item::empty_stack();
}
