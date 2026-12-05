// Edition-agnostic vanilla 26.3 workstation engines:
// Enchanting Table, Grindstone, Smithing Table, and Beacon
// (Anvil and Brewing Stand live in sibling workstation_anvil.goose and workstation_brewing.goose).
//
// Public invariants:
// - Pure deterministic workstation evaluation: `enchant_table_prepare` clamps bookshelves to `[0..15]` and
//   derives 3-slot offers solely from `(seed, bookshelves, item_id)`.
// - `enchant_table_apply` rejects out-of-range slots (`< 0 || > 2`) and enforces level + lapis (`1/2/3`) unless `creative`.
namespace container;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.enchant;
import gameplay.container.types;

// ===================================================================================
// 1. Enchanting Table (0..15 bookshelves -> level 30, lapis cost 1/2/3, seed determinism)
// ===================================================================================

struct EnchantTableOffer {
    bookshelves:   i32    = 0,
    seed:          u64    = 0,
    slot_levels:   i32[3] = [0; 3],
    slot_lapis:    i32[3] = [1, 2, 3],
    slot_ench_id:  u8[3]  = [0; 3],
    slot_ench_lvl: u8[3]  = [0; 3],
}

fn enchant_table_lapis_cost(slot: i32) -> i32 {
    if slot < 0 || slot > 2 { return 0; }
    return slot + 1;
}

fn advance_enchant_seed(seed: u64) -> u64 {
    var r = rng { seed ^ 0x9E3779B97F4A7C15 };
    let hi = r.rand_int(2147483647) as u64;
    let lo = r.rand_int(2147483647) as u64;
    return (hi << 31) ^ lo ^ 1;
}

// Compute deterministic 3-slot enchanting table offers from (seed, bookshelves, item_id).
fn enchant_table_prepare(seed: u64, bookshelves: i32, item_id: u16) -> EnchantTableOffer {
    var bs = bookshelves;
    if bs < 0 { bs = 0; }
    if bs > 15 { bs = 15; }
    var offer = EnchantTableOffer {
        bookshelves: bs,
        seed:        seed,
        slot_lapis:  [1, 2, 3],
    };
    if item_id == item::ITEM_AIR || enchant::item_enchantability(item_id) <= 0 { return offer; }

    var r = rng { seed };
    offer.slot_levels = enchant::enchant_table_costs(bs, r);
    for slot in 3 {
        var sr = rng { seed ^ ((slot as u64 + 1) * 0x517CC1B727220A95) };
        let eid, elvl = enchant::roll_enchant(item_id, slot as i32, sr);
        offer.slot_ench_id[slot] = eid;
        offer.slot_ench_lvl[slot] = elvl;
    }
    return offer;
}

struct EnchantApplyResult {
    ok:           bool                = false,
    enchants:     enchant::EnchantSet = enchant::EnchantSet {},
    levels_spent: i32                 = 0,
    lapis_spent:  i32                 = 0,
    next_seed:    u64                 = 0,
}

// Apply an enchanting table slot (0..2), validating XP level requirement and lapis lazuli cost.
fn enchant_table_apply(
    offer:        EnchantTableOffer,
    slot:         i32,
    player_level: i32,
    lapis_count:  i32,
    creative:     bool,
) -> EnchantApplyResult {
    var res = EnchantApplyResult { next_seed: offer.seed };
    if slot < 0 || slot > 2 { return res; }
    let req_lvl = offer.slot_levels[slot];
    let lapis_cost = offer.slot_lapis[slot];
    let eid = offer.slot_ench_id[slot];
    let elvl = offer.slot_ench_lvl[slot];
    if req_lvl <= 0 || eid == enchant::ENCH_NONE || elvl == 0 { return res; }
    if !creative && (player_level < req_lvl || lapis_count < lapis_cost) { return res; }

    var es = enchant::EnchantSet {};
    if !enchant::set_enchant(es, eid, elvl) { return res; }
    res.ok = true;
    res.enchants = es;
    res.levels_spent = if creative { 0 } else { slot + 1 };
    res.lapis_spent = if creative { 0 } else { lapis_cost };
    res.next_seed = advance_enchant_seed(offer.seed);
    return res;
}

// ===================================================================================
// 2. Grindstone (disenchant + 5% repair bonus + preserve curses + XP refund)
// ===================================================================================

struct GrindstoneResult {
    ok:                bool                = false,
    output:            item::ItemStack     = item::ItemStack {},
    enchants:          enchant::EnchantSet = enchant::EnchantSet {},
    xp_refund:         i32                 = 0,
    result_prior_work: i32                 = 0,
}

fn is_curse_enchant(ench_id: u8) -> bool {
    return ench_id == enchant::ENCH_BINDING_CURSE || ench_id == enchant::ENCH_VANISHING_CURSE;
}

fn strip_non_curse_enchants(src: enchant::EnchantSet, dst: enchant::EnchantSet&) -> i32, i32 {
    var stripped_count: i32 = 0;
    var min_xp:         i32 = 0;
    for e in src.entries {
        if is_curse_enchant(e.id) {
            let _ = enchant::set_enchant(dst, e.id, e.level);
        } else if e.level > 0 {
            stripped_count++;
            // Vanilla minimum enchantability contribution scales with enchantment level
            min_xp += (e.level as i32) * 5;
        }
    }
    return stripped_count, min_xp;
}

fn grindstone_process(
    top:      item::ItemStack,
    top_ench: enchant::EnchantSet,
    bot:      item::ItemStack,
    bot_ench: enchant::EnchantSet,
    r:        rng&,
) -> GrindstoneResult {
    var res = GrindstoneResult {};
    let has_top = !item::is_empty(top);
    let has_bot = !item::is_empty(bot);
    if !has_top && !has_bot { return res; }

    var out_ench = enchant::EnchantSet {};
    var total_stripped: i32 = 0;
    var min_xp:         i32 = 0;

    if has_top && has_bot {
        if top.item_id != bot.item_id { return res; }
        let max_dur = item::max_durability(top.item_id);
        if max_dur <= 0 { return res; }

        let s1, xp1 = strip_non_curse_enchants(top_ench, out_ench);
        let s2, xp2 = strip_non_curse_enchants(bot_ench, out_ench);
        total_stripped = s1 + s2;
        min_xp = xp1 + xp2;

        let rem1 = max_dur - top.durability;
        let rem2 = max_dur - bot.durability;
        let bonus = (max_dur * 5) / 100;
        var combined = rem1 + rem2 + bonus;
        if combined > max_dur { combined = max_dur; }
        let new_dmg = max_dur - combined;

        res.ok = true;
        res.output = item::ItemStack { item_id: top.item_id, count: 1, durability: new_dmg as i16 };
    } else {
        let single = if has_top { top } else { bot };
        let single_ench = if has_top { top_ench } else { bot_ench };
        let s1, xp1 = strip_non_curse_enchants(single_ench, out_ench);
        total_stripped = s1;
        min_xp = xp1;
        if total_stripped == 0 { return res; }

        // Enchanted book disenchants into a normal book only when no curses remain
        var out_id = single.item_id;
        if is_named(single.item_id, "minecraft:enchanted_book") && enchant::enchant_count(out_ench) == 0 {
            let book_id = item::id_by_name("minecraft:book");
            if book_id != item::ITEM_AIR { out_id = book_id; }
        }
        res.ok = true;
        res.output = item::ItemStack { item_id: out_id, count: 1, durability: single.durability };
    }

    res.enchants = out_ench;
    res.result_prior_work = 0;
    if min_xp > 0 {
        let lo = (min_xp + 1) / 2;
        let span = min_xp - lo + 1;
        res.xp_refund = lo + (r.rand_int(span) as i32);
    }
    return res;
}

// ===================================================================================
// 3. Smithing Table (Netherite upgrade + Armor trims)
// ===================================================================================

struct SmithingResult {
    ok:            bool            = false,
    is_upgrade:    bool            = false,
    is_trim:       bool            = false,
    output:        item::ItemStack = item::ItemStack {},
    trim_pattern:  u16             = 0,
    trim_material: u16             = 0,
}

fn netherite_upgrade_target(diamond_id: u16) -> u16 {
    if diamond_id == item::ITEM_DIAMOND_SWORD { return item::id_by_name("minecraft:netherite_sword"); }
    if diamond_id == item::ITEM_DIAMOND_PICKAXE { return item::id_by_name("minecraft:netherite_pickaxe"); }
    if diamond_id == item::ITEM_DIAMOND_AXE { return item::id_by_name("minecraft:netherite_axe"); }
    if diamond_id == item::ITEM_DIAMOND_SHOVEL { return item::id_by_name("minecraft:netherite_shovel"); }
    if is_named(diamond_id, "minecraft:diamond_hoe") { return item::id_by_name("minecraft:netherite_hoe"); }
    if is_named(diamond_id, "minecraft:diamond_spear") { return item::id_by_name("minecraft:netherite_spear"); }
    if diamond_id == item::ITEM_DIAMOND_HELMET { return item::id_by_name("minecraft:netherite_helmet"); }
    if diamond_id == item::ITEM_DIAMOND_CHESTPLATE { return item::id_by_name("minecraft:netherite_chestplate"); }
    if diamond_id == item::ITEM_DIAMOND_LEGGINGS { return item::id_by_name("minecraft:netherite_leggings"); }
    if diamond_id == item::ITEM_DIAMOND_BOOTS { return item::id_by_name("minecraft:netherite_boots"); }
    return item::ITEM_AIR;
}

fn is_armor_trim_template(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    var name: u8[>..] = [];
    item::append_name(id, name);
    return item::has_suffix(name, "_armor_trim_smithing_template");
}

fn is_armor_trim_material(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    return id == item::ITEM_IRON_INGOT
        || id == item::ITEM_GOLD_INGOT
        || id == item::ITEM_DIAMOND
        || id == item::ITEM_REDSTONE
        || is_named(id, "minecraft:copper_ingot")
        || is_named(id, "minecraft:lapis_lazuli")
        || is_named(id, "minecraft:emerald")
        || is_named(id, "minecraft:netherite_ingot")
        || is_named(id, "minecraft:quartz")
        || is_named(id, "minecraft:amethyst_shard")
        || is_named(id, "minecraft:resin_brick");
}

fn smithing_process(template_id: u16, base: item::ItemStack, addition_id: u16) -> SmithingResult {
    var res = SmithingResult {};
    if template_id == item::ITEM_AIR || item::is_empty(base) || addition_id == item::ITEM_AIR {
        return res;
    }

    // 1. Netherite Upgrade: netherite_upgrade_smithing_template + diamond gear + netherite_ingot
    if is_named(template_id, "minecraft:netherite_upgrade_smithing_template")
        && is_named(addition_id, "minecraft:netherite_ingot") {
        let target = netherite_upgrade_target(base.item_id);
        if target != item::ITEM_AIR {
            res.ok = true;
            res.is_upgrade = true;
            res.output = item::ItemStack { item_id: target, count: 1, durability: base.durability };
            return res;
        }
    }

    // 2. Armor Trim: *_armor_trim_smithing_template + armor piece + trim material
    if is_armor_trim_template(template_id) && is_armor_trim_material(addition_id) {
        let is_armor = item::armor_slot(base.item_id) > 0 || is_named(base.item_id, "minecraft:turtle_helmet");
        if is_armor {
            res.ok = true;
            res.is_trim = true;
            res.output = item::ItemStack { item_id: base.item_id, count: 1, durability: base.durability };
            res.trim_pattern = template_id;
            res.trim_material = addition_id;
            return res;
        }
    }

    return res;
}

// ===================================================================================
// 4. Beacon (pyramid levels 1..4, valid mineral blocks/payment, primary/secondary effects)
// ===================================================================================

enum BeaconEffect {
    None,
    Speed,
    Haste,
    Resistance,
    JumpBoost,
    Strength,
    Regeneration,
}

struct BeaconData {
    x:             i32          = 0,
    y:             i32          = 0,
    z:             i32          = 0,
    pyramid_level: i32          = 0, // 0..4
    primary:       BeaconEffect = BeaconEffect.None,
    secondary:     BeaconEffect = BeaconEffect.None,
    primary_amp:   u8           = 0, // 0 = level I, 1 = level II
    secondary_amp: u8           = 0,
    dim:           i32          = 0,
}

fn is_beacon_base_block(block_id: u16) -> bool {
    if block_id == blocks::AIR { return false; }
    var name: u8[>..] = [];
    blocks::append_name(block_id, name);
    return name == "minecraft:iron_block"
        || name == "minecraft:gold_block"
        || name == "minecraft:emerald_block"
        || name == "minecraft:diamond_block"
        || name == "minecraft:netherite_block";
}

fn is_beacon_payment_item(item_id: u16) -> bool {
    return item_id == item::ITEM_IRON_INGOT
        || item_id == item::ITEM_GOLD_INGOT
        || item_id == item::ITEM_DIAMOND
        || is_named(item_id, "minecraft:emerald")
        || is_named(item_id, "minecraft:netherite_ingot");
}

fn beacon_pyramid_required_blocks(level: i32) -> i32 {
    return match level {
        1 => 9,   // 3x3
        2 => 34,  // 3x3 + 5x5
        3 => 83,  // + 7x7
        4 => 164, // + 9x9
        _ => 0,
    };
}

fn beacon_effect_range(pyramid_level: i32) -> i32 {
    if pyramid_level <= 0 { return 0; }
    let lvl = if pyramid_level > 4 { 4 } else { pyramid_level };
    return lvl * 10 + 10; // 20, 30, 40, 50 blocks
}

fn beacon_effect_duration_ticks(pyramid_level: i32) -> i32 {
    if pyramid_level <= 0 { return 0; }
    let lvl = if pyramid_level > 4 { 4 } else { pyramid_level };
    return (9 + lvl * 2) * 20; // 220, 260, 300, 340 ticks
}

fn beacon_primary_allowed(effect: BeaconEffect, pyramid_level: i32) -> bool {
    return match effect {
        None => true,
        Speed => pyramid_level >= 1,
        Haste => pyramid_level >= 1,
        Resistance => pyramid_level >= 2,
        JumpBoost => pyramid_level >= 2,
        Strength => pyramid_level >= 3,
        Regeneration => false,
    };
}

// Configure beacon primary & secondary effects with a valid mineral payment item.
fn beacon_configure(
    b:          BeaconData&,
    primary:    BeaconEffect,
    secondary:  BeaconEffect,
    payment_id: u16,
) -> bool {
    if b.pyramid_level <= 0 || b.pyramid_level > 4 { return false; }
    if !is_beacon_payment_item(payment_id) { return false; }
    if primary == BeaconEffect.None || !beacon_primary_allowed(primary, b.pyramid_level) {
        return false;
    }

    var eff_sec = BeaconEffect.None;
    var pri_amp: u8 = 0;
    var sec_amp: u8 = 0;
    if b.pyramid_level >= 4 {
        if secondary == BeaconEffect.Regeneration {
            eff_sec = BeaconEffect.Regeneration;
            sec_amp = 0;
        } else if secondary == primary {
            // Level 4 secondary matching primary upgrades primary to II
            eff_sec = primary;
            pri_amp = 1;
        }
    } else if secondary != BeaconEffect.None {
        return false;
    }

    b.primary = primary;
    b.secondary = eff_sec;
    b.primary_amp = pri_amp;
    b.secondary_amp = sec_amp;
    return true;
}
