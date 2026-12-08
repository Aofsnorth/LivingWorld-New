// Edition-agnostic vanilla 26.3 Anvil workstation engine:
// repair, combine enchants, conflicts, prior work 2^n - 1, rename +1, 40 cap.
//
// Public invariants:
// - Pure deterministic calculation: prior work penalty `2^n - 1` clamps `prior_work <= 0` to `0` and
//   `>= ANVIL_MAX_PRIOR_WORK (15)` to `ANVIL_MAX_PRIOR_PENALTY (32767)`.
// - Survival operations with total level cost `>= ANVIL_TOO_EXPENSIVE (40)` set `too_expensive = true`.
namespace container;

import std;
import gameplay.item;
import gameplay.enchant;
import gameplay.container.types;

const ANVIL_TOO_EXPENSIVE:     i32 = 40;
const ANVIL_MAX_PRIOR_WORK:    i32 = 15;
const ANVIL_MAX_PRIOR_PENALTY: i32 = 32767;

struct AnvilResult {
    ok:                bool                = false,
    too_expensive:     bool                = false,
    output:            item::ItemStack     = item::ItemStack {},
    enchants:          enchant::EnchantSet = enchant::EnchantSet {},
    level_cost:        i32                 = 0,
    material_consumed: i32                 = 0,
    result_prior_work: i32                 = 0,
    renamed:           bool                = false,
}

// Vanilla prior work penalty: 2^n - 1 (0 -> 0, 1 -> 1, 2 -> 3, 3 -> 7, 4 -> 15, 5 -> 31, 6 -> 63).
fn anvil_prior_work_penalty(prior_work: i32) -> i32 {
    if prior_work <= 0 { return 0; }
    if prior_work >= ANVIL_MAX_PRIOR_WORK { return ANVIL_MAX_PRIOR_PENALTY; }
    return (1 << prior_work) - 1;
}

fn is_repair_material_for(gear_id: u16, mat_id: u16) -> bool {
    if gear_id == item::ITEM_AIR || mat_id == item::ITEM_AIR { return false; }
    var gname: u8[>..] = [];
    item::append_name(gear_id, gname);
    if item::has_prefix(gname, "minecraft:diamond_") { return mat_id == item::ITEM_DIAMOND; }
    if item::has_prefix(gname, "minecraft:iron_") || item::has_prefix(gname, "minecraft:chainmail_") {
        return mat_id == item::ITEM_IRON_INGOT;
    }
    if item::has_prefix(gname, "minecraft:golden_") { return mat_id == item::ITEM_GOLD_INGOT; }
    if item::has_prefix(gname, "minecraft:netherite_") { return is_named(mat_id, "minecraft:netherite_ingot"); }
    if item::has_prefix(gname, "minecraft:copper_") { return is_named(mat_id, "minecraft:copper_ingot"); }
    if item::has_prefix(gname, "minecraft:leather_") { return is_named(mat_id, "minecraft:leather"); }
    if item::has_prefix(gname, "minecraft:wooden_") || gname == "minecraft:shield" {
        var mname: u8[>..] = [];
        item::append_name(mat_id, mname);
        return item::has_suffix(mname, "_planks");
    }
    if item::has_prefix(gname, "minecraft:stone_") {
        return mat_id == item::ITEM_COBBLESTONE
            || is_named(mat_id, "minecraft:cobbled_deepslate")
            || is_named(mat_id, "minecraft:blackstone");
    }
    if gname == "minecraft:elytra" { return is_named(mat_id, "minecraft:phantom_membrane"); }
    if gname == "minecraft:turtle_helmet" { return is_named(mat_id, "minecraft:turtle_scute"); }
    if gname == "minecraft:mace" { return is_named(mat_id, "minecraft:breeze_rod"); }
    if gname == "minecraft:wolf_armor" { return is_named(mat_id, "minecraft:armadillo_scute"); }
    return false;
}

fn anvil_ench_multiplier(ench_id: u8, from_book: bool) -> i32 {
    let base: i32 = match ench_id {
        enchant::ENCH_SHARPNESS => 1,
        enchant::ENCH_PROTECTION => 1,
        enchant::ENCH_EFFICIENCY => 1,
        enchant::ENCH_POWER => 1,
        enchant::ENCH_PIERCING => 1,
        enchant::ENCH_SMITE => 2,
        enchant::ENCH_BANE_OF_ARTHROPODS => 2,
        enchant::ENCH_KNOCKBACK => 2,
        enchant::ENCH_UNBREAKING => 2,
        enchant::ENCH_FEATHER_FALLING => 2,
        enchant::ENCH_FIRE_PROTECTION => 2,
        enchant::ENCH_PROJECTILE_PROTECTION => 2,
        enchant::ENCH_LOYALTY => 2,
        enchant::ENCH_QUICK_CHARGE => 2,
        enchant::ENCH_DENSITY => 2,
        enchant::ENCH_LUNGE => 2,
        enchant::ENCH_THORNS => 8,
        enchant::ENCH_SILK_TOUCH => 8,
        enchant::ENCH_INFINITY => 8,
        enchant::ENCH_BINDING_CURSE => 8,
        enchant::ENCH_VANISHING_CURSE => 8,
        enchant::ENCH_CHANNELING => 8,
        enchant::ENCH_SOUL_SPEED => 8,
        enchant::ENCH_SWIFT_SNEAK => 8,
        enchant::ENCH_WIND_BURST => 4,
        _ => 4,
    };
    if from_book {
        let half = base / 2;
        return if half > 1 { half } else { 1 };
    }
    return base;
}

// Full vanilla Anvil operation: material repair, identical item repair, enchantment combining
// (same level -> +1 up to max, conflict checks), prior work penalty (2^n - 1), rename (+1),
// and Too Expensive cap at 40 levels (bypassed in Creative).
fn anvil_process(
    left:             item::ItemStack,
    left_ench:        enchant::EnchantSet,
    left_prior_work:  i32,
    right:            item::ItemStack,
    right_ench:       enchant::EnchantSet,
    right_prior_work: i32,
    rename_requested: bool,
    creative:         bool,
) -> AnvilResult {
    var res = AnvilResult {};
    if item::is_empty(left) { return res; }

    var out = left;
    var out_ench = left_ench;
    var work_cost: i32 = 0;
    var changed = false;
    var used_right = false;

    let max_dur = item::max_durability(left.item_id);
    let is_left_book = is_named(left.item_id, "minecraft:enchanted_book");
    let is_right_book = !item::is_empty(right) && is_named(right.item_id, "minecraft:enchanted_book");

    if !item::is_empty(right) {
        if left.count > 1 { return res; }
        if max_dur > 0 && left.durability > 0 && is_repair_material_for(left.item_id, right.item_id) {
            // Material repair: 25% of max durability per unit, +1 level per unit consumed.
            var per_unit = max_dur / 4;
            if per_unit < 1 { per_unit = 1; }
            var dmg:   i32 = if out.durability > max_dur { max_dur } else { out.durability };
            var units: i32 = 0;
            while dmg > 0 && units < right.count {
                dmg -= per_unit;
                if dmg < 0 { dmg = 0; }
                units++;
            }
            if units > 0 {
                out.durability = dmg as i16;
                work_cost += units;
                res.material_consumed = units;
                changed = true;
                used_right = true;
            }
        } else if left.item_id == right.item_id || is_right_book {
            // Item + identical item OR item + enchanted book
            if left.item_id == right.item_id && max_dur > 0 && left.durability > 0 {
                let l_dmg: i32 = if left.durability > max_dur { max_dur } else { left.durability };
                let r_dmg: i32 = if right.durability < 0 { 0 } else if right.durability > max_dur { max_dur } else { right.durability };
                let left_rem = max_dur - l_dmg;
                let right_rem = max_dur - r_dmg;
                let bonus = (max_dur * 12) / 100;
                var new_rem = left_rem + right_rem + bonus;
                if new_rem > max_dur { new_rem = max_dur; }
                let new_dmg = max_dur - new_rem;
                if new_dmg < out.durability {
                    out.durability = new_dmg as i16;
                    work_cost += 2;
                    changed = true;
                    used_right = true;
                    res.material_consumed = 1;
                }
            }

            // Combine enchantments from right onto left
            var any_ench_applied = false;
            for s in right_ench.entries {
                let cap = enchant::max_level(s.id);
                if cap == 0 || s.level == 0 { continue; }
                if !is_left_book && !creative && !enchant::is_applicable_to_item(s.id, left.item_id) {
                    continue;
                }

                // Check compatibility against existing enchantments on out_ench
                var compatible = true;
                for existing in out_ench.entries {
                    if existing.id != s.id && !enchant::are_compatible(existing.id, s.id) {
                        compatible = false;
                    }
                }
                if !compatible {
                    // Vanilla adds +1 level penalty for each incompatible sacrifice enchantment
                    work_cost += 1;
                    continue;
                }

                let cur = enchant::get_level(out_ench, s.id);
                var next: u8 = s.level;
                if cur > 0 {
                    if cur == s.level {
                        next = if cur < cap { cur + 1 } else { cap };
                    } else if cur > s.level {
                        next = cur;
                    }
                }
                if next > cap { next = cap; }

                if cur == 0 || next > cur {
                    if enchant::set_enchant(out_ench, s.id, next) {
                        let mult = anvil_ench_multiplier(s.id, is_right_book);
                        work_cost += next * mult;
                        any_ench_applied = true;
                        changed = true;
                    }
                }
            }
            if any_ench_applied {
                used_right = true;
                res.material_consumed = 1;
            }
        } else {
            return res;
        }
        if !used_right { return res; }
    }

    if rename_requested {
        work_cost += 1;
        res.renamed = true;
        changed = true;
    }

    if !changed { return res; }

    let safe_left_pw = if left_prior_work < 0 { 0 } else { left_prior_work };
    let safe_right_pw = if right_prior_work < 0 { 0 } else { right_prior_work };
    var penalty = anvil_prior_work_penalty(safe_left_pw);
    if used_right {
        penalty += anvil_prior_work_penalty(safe_right_pw);
    }
    var total_cost = penalty + work_cost;

    // Pure rename without right input caps cost at 39 (MAX_COST - 1) in vanilla Java 26.3
    // even when prior work penalty >= 40, and does not increment prior work penalty.
    let pure_rename = rename_requested && !used_right;
    if pure_rename && total_cost >= ANVIL_TOO_EXPENSIVE {
        total_cost = ANVIL_TOO_EXPENSIVE - 1;
    }

    var next_pw = safe_left_pw;
    if used_right {
        let max_pw = if safe_left_pw > safe_right_pw { safe_left_pw } else { safe_right_pw };
        next_pw = if max_pw < 2147483647 { max_pw + 1 } else { 2147483647 };
    }

    res.output = out;
    res.enchants = out_ench;
    res.level_cost = total_cost;
    res.result_prior_work = next_pw;

    if !creative && !pure_rename && total_cost >= ANVIL_TOO_EXPENSIVE {
        res.too_expensive = true;
        res.ok = false;
        return res;
    }

    res.ok = true;
    return res;
}

// Vanilla Java 26.3 anvil degradation: 12% chance per use in Survival (0% in Creative).
fn anvil_should_damage(creative: bool, r: rng&) -> bool {
    if creative { return false; }
    return r.rand_int(100) < 12;
}
