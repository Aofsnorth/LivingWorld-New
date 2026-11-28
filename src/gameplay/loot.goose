// Vanilla 26.3 block (all 1,124 entries + shears) & mob (all 28 species) loot evaluator.
// Supports Silk Touch, Fortune, Shears, exclusive pools, and multi-drop rolling.
namespace loot;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.enchant;

struct LootDrop {
    stack: item::ItemStack,
    xp:    i32 = 0,
}

// Native 26.3 block & mob loot tables (src/native/data/lw_block_table_26_3.c)
extern fn c_block_table_count() -> i32 = "lw_loot_block_table_count";
extern fn c_mob_table_count() -> i32 = "lw_loot_mob_table_count";
extern fn c_block_self_item(block_sid: u16) -> u16 = "lw_loot_block_self_item";
extern fn c_block_xp_flags(block_sid: u16) -> u16 = "lw_loot_block_xp_flags";
extern fn c_block_entry_count(block_sid: u16, with_shears: bool) -> i32 = "lw_loot_block_entry_count";
extern fn c_block_entry_packed(block_sid: u16, with_shears: bool, idx: i32) -> u64 = "lw_loot_block_entry_packed";
extern fn c_mob_kind_from_name(name: const u8[:]) -> i32 = "lw_loot_mob_kind_from_name";
extern fn c_mob_entry_count(kind_id: u8) -> i32 = "lw_loot_mob_entry_count";
extern fn c_mob_entry_packed(kind_id: u8, idx: i32) -> u64 = "lw_loot_mob_entry_packed";
extern fn c_mob_xp(kind_id: u8) -> i32 = "lw_loot_mob_xp";

const LOOT_FLAG_EXCLUSIVE:  u8 = 1 << 0;
const LOOT_FLAG_FORTUNE:    u8 = 1 << 1;
const LOOT_FLAG_SILK_TOUCH: u8 = 1 << 2;
const LOOT_FLAG_CLUSTER1:   u8 = 1 << 3;

fn block_table_count() -> i32 { return c_block_table_count(); }
fn mob_table_count() -> i32 { return c_mob_table_count(); }
fn mob_kind_from_name(name: const u8[:]) -> i32 { return c_mob_kind_from_name(name); }

fn eval_block_loot_with_tool(
    block_id:      u16,
    with_shears:   bool,
    silk_touch:    bool,
    fortune_level: i32,
    r:             rng&,
    out_drops:     item::ItemStack[>..]&,
) -> i32 {
    if blocks::is_air_like(block_id) || blocks::hardness(block_id) < 0.0 {
        return 0;
    }
    let xf = c_block_xp_flags(block_id);
    let min_xp = (xf & 0x0F) as i32;
    let max_xp = ((xf >> 4) & 0x0F) as i32;
    let lflags = ((xf >> 8) & 0xFF) as u8;

    // Silk Touch yields the block itself (when it has a corresponding item) and 0 XP.
    if silk_touch && (lflags & LOOT_FLAG_SILK_TOUCH) != 0 {
        let self_item = c_block_self_item(block_id);
        if self_item != item::ITEM_AIR {
            out_drops.push(item::ItemStack { item_id: self_item, count: 1 });
            return 0;
        }
    }

    let cnt = c_block_entry_count(block_id, with_shears);
    let exclusive = (lflags & LOOT_FLAG_EXCLUSIVE) != 0;
    let clamped_fortune = if fortune_level > 255 { 255 } else if fortune_level < 0 { 0 } else { fortune_level };
    let fortune_ok = !with_shears && !silk_touch && clamped_fortune > 0 && (lflags & LOOT_FLAG_FORTUNE) != 0;
    let cluster1 = (lflags & LOOT_FLAG_CLUSTER1) != 0;

    for i in cnt {
        let packed = c_block_entry_packed(block_id, with_shears, i);
        let item_id = (packed & 0xFFFF) as u16;
        let min_c = ((packed >> 16) & 0xFF) as i32;
        let max_c = ((packed >> 24) & 0xFF) as i32;
        let chance_bps = ((packed >> 32) & 0xFFFF) as i32;
        if item_id == item::ITEM_AIR { continue; }
        if chance_bps < 10000 {
            let roll = r.rand_int(10000) as i32;
            if roll >= chance_bps { continue; }
        }
        var qty = min_c;
        if max_c > min_c {
            qty += r.rand_int(max_c - min_c + 1) as i32;
        }
        if cluster1 { qty = 1; }
        if fortune_ok && qty > 0 {
            qty *= enchant::fortune_ore_multiplier(clamped_fortune, r);
        }
        if qty > 64 { qty = 64; }
        if qty > 0 {
            out_drops.push(item::ItemStack { item_id: item_id, count: qty as u8 });
            if exclusive { break; }
        }
    }

    var xp: i32 = min_xp;
    if max_xp > min_xp {
        xp += r.rand_int(max_xp - min_xp + 1) as i32;
    }
    return xp;
}

fn eval_block_loot(block_id: u16, silk_touch: bool, fortune_level: i32, r: rng&) -> LootDrop {
    var drops: item::ItemStack[>..] = [];
    let xp = eval_block_loot_with_tool(block_id, false, silk_touch, fortune_level, r, drops);
    if drops.len > 0 {
        return LootDrop { stack: drops[0], xp: xp };
    }
    return LootDrop { stack: item::empty_stack(), xp: xp };
}

fn eval_mob_loot_all_with_looting(
    kind_id:       u8,
    looting_level: i32,
    r:             rng&,
    out_drops:     item::ItemStack[>..]&,
) -> i32 {
    let clamped_looting = if looting_level > 255 { 255 } else if looting_level < 0 { 0 } else { looting_level };
    let cnt = c_mob_entry_count(kind_id);
    for i in cnt {
        let packed = c_mob_entry_packed(kind_id, i);
        let item_id = (packed & 0xFFFF) as u16;
        let min_c = ((packed >> 16) & 0xFF) as i32;
        let max_c = ((packed >> 24) & 0xFF) as i32;
        let chance_bps = ((packed >> 32) & 0xFFFF) as i32;
        if item_id == item::ITEM_AIR { continue; }
        let eff_chance = if chance_bps < 10000 {
            enchant::looting_rare_chance_bps(chance_bps, clamped_looting)
        } else {
            chance_bps
        };
        if eff_chance < 10000 {
            let roll = r.rand_int(10000) as i32;
            if roll >= eff_chance { continue; }
        }
        var qty = min_c;
        if max_c > min_c {
            qty += r.rand_int(max_c - min_c + 1) as i32;
        }
        if clamped_looting > 0 && chance_bps >= 10000 {
            qty += enchant::looting_bonus_count(clamped_looting, r);
        }
        let max_st = item::max_stack(item_id) as i32;
        if max_st > 0 && qty > max_st { qty = max_st; }
        if qty > 0 {
            out_drops.push(item::ItemStack { item_id: item_id, count: qty as u8 });
        }
    }
    return c_mob_xp(kind_id);
}

fn eval_mob_loot_all(kind_id: u8, r: rng&, out_drops: item::ItemStack[>..]&) -> i32 {
    return eval_mob_loot_all_with_looting(kind_id, 0, r, out_drops);
}

fn eval_mob_loot_by_name_with_looting(
    mob_name:      const u8[:],
    looting_level: i32,
    r:             rng&,
    out_drops:     item::ItemStack[>..]&,
) -> i32 {
    let kid = c_mob_kind_from_name(mob_name);
    if kid < 0 { return 0; }
    return eval_mob_loot_all_with_looting(kid as u8, looting_level, r, out_drops);
}

fn eval_mob_loot_by_name(mob_name: const u8[:], r: rng&, out_drops: item::ItemStack[>..]&) -> i32 {
    return eval_mob_loot_by_name_with_looting(mob_name, 0, r, out_drops);
}

fn eval_mob_loot_with_looting(kind_id: u8, looting_level: i32, r: rng&) -> LootDrop {
    var drops: item::ItemStack[>..] = [];
    let xp = eval_mob_loot_all_with_looting(kind_id, looting_level, r, drops);
    if drops.len > 0 {
        return LootDrop { stack: drops[0], xp: xp };
    }
    return LootDrop { stack: item::empty_stack(), xp: xp };
}

// Mob death loot table indexed by mob::kind_to_id (0=Cow..17=Piglin, 18=Husk..27=Witch).
fn eval_mob_loot(kind_id: u8, r: rng&) -> LootDrop {
    return eval_mob_loot_with_looting(kind_id, 0, r);
}
