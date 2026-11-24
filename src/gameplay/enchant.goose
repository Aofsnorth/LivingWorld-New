// Edition-agnostic vanilla enchanting formulas, table level costs, and enchantment rolling.
namespace enchant;

import std;
import gameplay.blocks;
import gameplay.item;

const ENCH_NONE:            u8 = 0;
const ENCH_SHARPNESS:       u8 = 1;
const ENCH_EFFICIENCY:      u8 = 2;
const ENCH_FORTUNE:         u8 = 3;
const ENCH_SILK_TOUCH:      u8 = 4;
const ENCH_PROTECTION:      u8 = 5;
const ENCH_FEATHER_FALLING: u8 = 6;
const ENCH_KNOCKBACK:       u8 = 7;
const ENCH_UNBREAKING:      u8 = 8;

fn max_level(ench_id: u8) -> u8 {
    return match ench_id {
        ENCH_SHARPNESS => 5,
        ENCH_EFFICIENCY => 5,
        ENCH_PROTECTION => 4,
        ENCH_FEATHER_FALLING => 4,
        ENCH_FORTUNE => 3,
        ENCH_UNBREAKING => 3,
        ENCH_KNOCKBACK => 2,
        ENCH_SILK_TOUCH => 1,
        _ => 0,
    };
}

fn id_by_name(name: const u8[:]) -> u8 {
    if name == "sharpness" || name == "minecraft:sharpness" { return ENCH_SHARPNESS; }
    if name == "efficiency" || name == "minecraft:efficiency" { return ENCH_EFFICIENCY; }
    if name == "fortune" || name == "minecraft:fortune" { return ENCH_FORTUNE; }
    if name == "silk_touch" || name == "minecraft:silk_touch" { return ENCH_SILK_TOUCH; }
    if name == "protection" || name == "minecraft:protection" { return ENCH_PROTECTION; }
    if name == "feather_falling" || name == "minecraft:feather_falling" { return ENCH_FEATHER_FALLING; }
    if name == "knockback" || name == "minecraft:knockback" { return ENCH_KNOCKBACK; }
    if name == "unbreaking" || name == "minecraft:unbreaking" { return ENCH_UNBREAKING; }
    return ENCH_NONE;
}

// Vanilla Sharpness bonus damage: 0.5 * level + 0.5 for level >= 1.
fn sharpness_bonus(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    return 0.5 * lvl + 0.5;
}

// Vanilla Efficiency mining speed bonus: level^2 + 1 for level >= 1.
fn efficiency_bonus(lvl: i32) -> f32 {
    if lvl <= 0 { return 0.0; }
    return (lvl * lvl) + 1;
}

// Vanilla Protection EPF contribution per armor piece (capped at 4).
fn protection_epf(lvl: i32) -> i32 {
    if lvl <= 0 { return 0; }
    if lvl > 4 { return 4; }
    return lvl;
}

// Vanilla Feather Falling EPF contribution (3 per level, capped at 12).
fn feather_falling_epf(lvl: i32) -> i32 {
    if lvl <= 0 { return 0; }
    let capped = if lvl > 4 { 4 } else { lvl };
    return capped * 3;
}

// Returns true if Unbreaking prevents 1 point of durability loss.
fn unbreaking_prevents_damage(lvl: i32, is_armor: bool, r: rng&) -> bool {
    if lvl <= 0 { return false; }
    if is_armor {
        // Armor has 60% base chance to take damage; remaining 40% is divided by (lvl + 1).
        if r.rand_int(100) < 60 { return false; }
        return r.rand_int(lvl + 1) > 0;
    }
    return r.rand_int(lvl + 1) > 0;
}

// Vanilla Enchanting Table 3-slot XP level costs for 0..15 surrounding bookshelves.
fn enchant_table_costs(bookshelves: i32, r: rng&) -> i32[3] {
    var bs = bookshelves;
    if bs < 0 { bs = 0; }
    if bs > 15 { bs = 15; }
    let base = (r.rand_int(8) as i32) + 1 + (bs / 2) + (r.rand_int(bs + 1) as i32);
    let top_raw = base / 3;
    let top = if top_raw > 1 { top_raw } else { 1 };
    let mid = (base * 2) / 3 + 1;
    let bot = if base > bs * 2 { base } else { bs * 2 };
    return [top, mid, bot];
}

// Rolls an appropriate (enchantment_id, level) for the given item and table tier (0..2).
fn roll_enchant(item_id: u16, tier: i32, r: rng&) -> u8, u8 {
    let pr = item::props(item_id);
    var ench: u8 = ENCH_NONE;
    if pr.tool_kind == blocks::ToolKind.Sword {
        let pick = r.rand_int(3);
        ench = if pick == 0 { ENCH_SHARPNESS } else if pick == 1 { ENCH_KNOCKBACK } else { ENCH_UNBREAKING };
    } else if pr.tool_kind == blocks::ToolKind.Pickaxe
        || pr.tool_kind == blocks::ToolKind.Axe
        || pr.tool_kind == blocks::ToolKind.Shovel {
        let pick = r.rand_int(4);
        ench = if pick == 0 {
            ENCH_EFFICIENCY
        } else if pick == 1 {
            ENCH_FORTUNE
        } else if pick == 2 {
            ENCH_SILK_TOUCH
        } else {
            ENCH_UNBREAKING
        };
    } else if pr.armor_points > 0.0 {
        if item_id == item::ITEM_DIAMOND_BOOTS && r.rand_int(3) == 0 {
            ench = ENCH_FEATHER_FALLING;
        } else {
            ench = if r.rand_int(2) == 0 { ENCH_PROTECTION } else { ENCH_UNBREAKING };
        }
    } else {
        return ENCH_NONE, 0;
    }

    let cap = max_level(ench) as i32;
    if cap <= 1 { return ench, 1; }
    var t = tier;
    if t < 0 { t = 0; }
    if t > 2 { t = 2; }
    var lvl = 1 + t + (r.rand_int(2) as i32);
    if lvl > cap { lvl = cap; }
    if lvl < 1 { lvl = 1; }
    return ench, lvl as u8;
}
