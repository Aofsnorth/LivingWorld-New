// Edition-agnostic vanilla Java 26.3 item durability, fire resistance, Unbreaking, and Mending.
//
// Public invariants:
// - Pure deterministic queries: `ITEM_AIR` and out-of-range IDs (`>= c_item_count()`) return `0` durability and `false`.
// - `MENDING_DURABILITY_PER_XP = 2`; `is_fire_resistant` explicitly excludes `minecraft:netherite_upgrade_smithing_template`.
namespace item;

import std;
import gameplay.item.registry;

const ARMOR_UNBREAKING_BASE_DAMAGE_PCT: i32 = 60;
const MENDING_DURABILITY_PER_XP:        i32 = 2;

// Vanilla Java 26.3 max durability for tools, weapons, armor, and utility items (0 = non-damageable).
fn max_durability(id: u16) -> i32 {
    if id == ITEM_AIR || id >= c_item_count() { return 0; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);

    // Armor pieces
    if has_suffix(name, "_helmet") {
        if name == "minecraft:leather_helmet" { return 55; }
        if name == "minecraft:golden_helmet" { return 77; }
        if name == "minecraft:copper_helmet" { return 121; }
        if name == "minecraft:chainmail_helmet" || name == "minecraft:iron_helmet" { return 165; }
        if name == "minecraft:turtle_helmet" { return 275; }
        if name == "minecraft:diamond_helmet" { return 363; }
        if name == "minecraft:netherite_helmet" { return 407; }
    }
    if has_suffix(name, "_chestplate") {
        if name == "minecraft:leather_chestplate" { return 80; }
        if name == "minecraft:golden_chestplate" { return 112; }
        if name == "minecraft:copper_chestplate" { return 176; }
        if name == "minecraft:chainmail_chestplate" || name == "minecraft:iron_chestplate" { return 240; }
        if name == "minecraft:diamond_chestplate" { return 528; }
        if name == "minecraft:netherite_chestplate" { return 592; }
    }
    if has_suffix(name, "_leggings") {
        if name == "minecraft:leather_leggings" { return 75; }
        if name == "minecraft:golden_leggings" { return 105; }
        if name == "minecraft:copper_leggings" { return 165; }
        if name == "minecraft:chainmail_leggings" || name == "minecraft:iron_leggings" { return 225; }
        if name == "minecraft:diamond_leggings" { return 495; }
        if name == "minecraft:netherite_leggings" { return 555; }
    }
    if has_suffix(name, "_boots") {
        if name == "minecraft:leather_boots" { return 65; }
        if name == "minecraft:golden_boots" { return 91; }
        if name == "minecraft:copper_boots" { return 143; }
        if name == "minecraft:chainmail_boots" || name == "minecraft:iron_boots" { return 195; }
        if name == "minecraft:diamond_boots" { return 429; }
        if name == "minecraft:netherite_boots" { return 481; }
    }

    // Tiered tools & weapons (wood=59, stone=131, copper=190, iron=250, gold=32, diamond=1561, netherite=2031)
    if has_suffix(name, "_sword") || has_suffix(name, "_pickaxe") || has_suffix(name, "_axe")
        || has_suffix(name, "_shovel") || has_suffix(name, "_hoe") || has_suffix(name, "_spear") {
        if has_prefix(name, "minecraft:wooden_") { return 59; }
        if has_prefix(name, "minecraft:stone_") { return 131; }
        if has_prefix(name, "minecraft:copper_") { return 190; }
        if has_prefix(name, "minecraft:iron_") { return 250; }
        if has_prefix(name, "minecraft:golden_") { return 32; }
        if has_prefix(name, "minecraft:diamond_") { return 1561; }
        if has_prefix(name, "minecraft:netherite_") { return 2031; }
    }

    // Standalone damageable items
    if name == "minecraft:bow" { return 384; }
    if name == "minecraft:crossbow" { return 465; }
    if name == "minecraft:trident" { return 250; }
    if name == "minecraft:mace" { return 500; }
    if name == "minecraft:shield" { return 336; }
    if name == "minecraft:elytra" { return 432; }
    if name == "minecraft:flint_and_steel" { return 64; }
    if name == "minecraft:shears" { return 238; }
    if name == "minecraft:fishing_rod" { return 64; }
    if name == "minecraft:carrot_on_a_stick" { return 25; }
    if name == "minecraft:warped_fungus_on_a_stick" { return 100; }
    if name == "minecraft:brush" { return 64; }
    if name == "minecraft:wolf_armor" { return 64; }
    return 0;
}

fn is_damageable(id: u16) -> bool {
    return max_durability(id) > 0;
}

// Vanilla Java 26.3 fire/lava immunity for item entities (netherite items and ancient debris).
fn is_fire_resistant(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    if name == "minecraft:netherite_upgrade_smithing_template" { return false; }
    return has_prefix(name, "minecraft:netherite_") || name == "minecraft:ancient_debris";
}

// Exact vanilla Unbreaking probability that a single durability point is consumed.
// Tools/weapons: 1 / (level + 1); Armor: 0.6 + 0.4 / (level + 1).
fn unbreaking_damage_chance(unbreaking_level: i32, is_armor: bool) -> f64 {
    if unbreaking_level <= 0 { return 1.0; }
    let denom = (unbreaking_level as f64) + 1.0;
    if is_armor {
        return 0.6 + 0.4 / denom;
    }
    return 1.0 / denom;
}

// Apply durability damage to a stack respecting vanilla Unbreaking odds.
// Returns true if the item broke (decremented stack or cleared to empty_stack).
// Vanilla: Elytra stops at max_durability - 1 (broken state) and is never destroyed.
fn damage_stack(stack: ItemStack&, amount: i32, unbreaking_level: i32, r: rng&) -> bool {
    if is_empty(stack) || amount <= 0 { return false; }
    let max_d: i64 = max_durability(stack.item_id);
    if max_d <= 0 { return false; }

    let cur_dmg: i64 = if stack.durability > 0 { stack.durability } else { 0 };
    let is_elytra = props(stack.item_id).name == "minecraft:elytra";
    if is_elytra && cur_dmg >= max_d - 1 {
        stack.durability = (max_d - 1) as i16;
        return false;
    }

    let is_arm = !is_elytra && armor_slot(stack.item_id) > 0;
    let ub = if unbreaking_level > 1000000 { 1000000 } else { unbreaking_level };
    let steps = if amount > 65535 { 65535 } else { amount };
    let break_at: i64 = if is_elytra { max_d - 1 } else { max_d };
    var dmg_applied: i64 = 0;
    for _ in steps {
        var prevented = false;
        if ub > 0 {
            if is_arm {
                if r.rand_int(100) >= ARMOR_UNBREAKING_BASE_DAMAGE_PCT && r.rand_int(ub + 1) > 0 {
                    prevented = true;
                }
            } else {
                if r.rand_int(ub + 1) > 0 {
                    prevented = true;
                }
            }
        }
        if !prevented {
            dmg_applied++;
            if cur_dmg + dmg_applied >= break_at { break; }
        }
    }

    let next_dmg = cur_dmg + dmg_applied;
    if is_elytra && next_dmg >= max_d - 1 {
        stack.durability = (max_d - 1) as i16;
        return false;
    }
    if next_dmg >= max_d {
        if stack.count > 1 {
            stack.count--;
            stack.durability = 0;
        } else {
            stack = empty_stack();
        }
        return true;
    }
    stack.durability = next_dmg as i16;
    return false;
}

// Deterministic durability wear helper (no Unbreaking RNG).
// Increments st.durability by amount; decrements count or clears st to empty_stack if broken.
fn damage_tool(st: ItemStack&, amount: u16) -> bool {
    if is_empty(st) || amount == 0 { return false; }
    let max_d: i64 = max_durability(st.item_id);
    if max_d <= 0 { return false; }
    let cur_dmg: i64 = if st.durability > 0 { st.durability } else { 0 };
    let is_elytra = props(st.item_id).name == "minecraft:elytra";
    let next_dmg: i64 = cur_dmg + amount;
    if is_elytra && next_dmg >= max_d - 1 {
        st.durability = (max_d - 1) as i16;
        return false;
    }
    if next_dmg >= max_d {
        if st.count > 1 {
            st.count--;
            st.durability = 0;
        } else {
            st = empty_stack();
        }
        return true;
    }
    st.durability = next_dmg as i16;
    return false;
}

// Vanilla Mending: repairs 2 durability points per 1 XP point.
// Returns remaining XP points not consumed by repair.
fn repair_with_mending(stack: ItemStack&, xp_points: i32) -> i32 {
    if is_empty(stack) || xp_points <= 0 || stack.durability <= 0 {
        return xp_points;
    }
    let max_d: i64 = max_durability(stack.item_id);
    if max_d <= 0 {
        return xp_points;
    }
    let cur_dmg:    i64 = if stack.durability > max_d { max_d } else { stack.durability };
    let xp64:       i64 = xp_points;
    let max_repair: i64 = xp64 * MENDING_DURABILITY_PER_XP;
    let repaired = if max_repair < cur_dmg { max_repair } else { cur_dmg };
    stack.durability = (cur_dmg - repaired) as i16;
    let xp_used: i64 = repaired / MENDING_DURABILITY_PER_XP;
    let leftover = xp64 - xp_used;
    return if leftover > 0 { leftover as i32 } else { 0 };
}
