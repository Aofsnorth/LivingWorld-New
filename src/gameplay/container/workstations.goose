// Edition-agnostic vanilla 26.3 workstation engines:
// Enchanting Table, Anvil, Grindstone, Smithing Table, Brewing Stand, and Beacon.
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
    if item_id == item::ITEM_AIR { return offer; }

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
// 2. Anvil (repair, combine enchants, conflicts, prior work 2^n - 1, rename +1, 40 cap)
// ===================================================================================

const ANVIL_TOO_EXPENSIVE: i32 = 40;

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
    if prior_work >= 15 { return 32767; }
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
        enchant::ENCH_LOYALTY => 1,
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
        enchant::ENCH_WIND_BURST => 8,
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
        if max_dur > 0 && left.durability > 0 && is_repair_material_for(left.item_id, right.item_id) {
            // Material repair: 25% of max durability per unit, +1 level per unit consumed.
            var per_unit = max_dur / 4;
            if per_unit < 1 { per_unit = 1; }
            var dmg = out.durability as i32;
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
                let left_rem = max_dur - left.durability;
                let right_rem = max_dur - right.durability;
                let bonus = (max_dur * 12) / 100;
                var new_rem = left_rem + right_rem + bonus;
                if new_rem > max_dur { new_rem = max_dur; }
                let new_dmg = max_dur - new_rem;
                if new_dmg < out.durability {
                    out.durability = new_dmg as i16;
                    work_cost += 2;
                    changed = true;
                }
                used_right = true;
                res.material_consumed = 1;
            }

            // Combine enchantments from right onto left
            var any_ench_applied = false;
            for s in right_ench.entries {
                let cap = enchant::max_level(s.id);
                if cap == 0 || s.level == 0 { continue; }
                if !is_left_book && !enchant::is_applicable_to_item(s.id, left.item_id) {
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
    }

    if rename_requested {
        work_cost += 1;
        res.renamed = true;
        changed = true;
    }

    if !changed { return res; }

    var penalty = anvil_prior_work_penalty(left_prior_work);
    if used_right {
        penalty += anvil_prior_work_penalty(right_prior_work);
    }
    var total_cost = penalty + work_cost;

    // Pure rename without right input does not increment prior work penalty in vanilla.
    var next_pw = left_prior_work;
    if used_right {
        let max_pw = if left_prior_work > right_prior_work { left_prior_work } else { right_prior_work };
        next_pw = max_pw + 1;
    }

    res.output = out;
    res.enchants = out_ench;
    res.level_cost = total_cost;
    res.result_prior_work = next_pw;

    if !creative && total_cost >= ANVIL_TOO_EXPENSIVE {
        res.too_expensive = true;
        res.ok = false;
        return res;
    }

    res.ok = true;
    return res;
}

// ===================================================================================
// 3. Grindstone (disenchant + 5% repair bonus + preserve curses + XP refund)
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

        // Enchanted book disenchants into a normal book
        var out_id = single.item_id;
        if is_named(single.item_id, "minecraft:enchanted_book") {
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
// 4. Smithing Table (Netherite upgrade + Armor trims)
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
// 5. Brewing Stand (400-tick brew, blaze powder fuel = 20 uses, all 46 vanilla 26.3 potions)
// ===================================================================================

const BREW_TIME_TICKS:        i32 = 400; // 20 seconds at 20 Hz
const BLAZE_POWDER_FUEL_USES: i32 = 20;
const POTION_REGISTRY_COUNT:  i32 = 46;  // Official 26.3 minecraft:potion entries (protocol_id 0..45)

enum PotionKind {
    Empty,
    Water,
    Awkward,
    Mundane,
    Thick,
    NightVision,
    Invisibility,
    Leaping,
    FireResistance,
    Swiftness,
    Slowness,
    WaterBreathing,
    Healing,
    Harming,
    Poison,
    Regeneration,
    Strength,
    Weakness,
    SlowFalling,
    TurtleMaster,
    Luck,
    WindCharged,
    Weaving,
    Oozing,
    Infested,
}

struct PotionSlot {
    kind:         PotionKind = PotionKind.Empty,
    extended:     bool       = false,
    amplified:    bool       = false,
    is_splash:    bool       = false,
    is_lingering: bool       = false,
}

// Map a PotionSlot to its official Minecraft 26.3 minecraft:potion protocol_id (0..45), or -1 if Empty.
fn potion_protocol_id(slot: PotionSlot) -> i32 {
    return match slot.kind {
        Empty => -1,
        Water => 0,
        Mundane => 1,
        Thick => 2,
        Awkward => 3,
        NightVision => if slot.extended { 5 } else { 4 },
        Invisibility => if slot.extended { 7 } else { 6 },
        Leaping => if slot.extended { 9 } else if slot.amplified { 10 } else { 8 },
        FireResistance => if slot.extended { 12 } else { 11 },
        Swiftness => if slot.extended { 14 } else if slot.amplified { 15 } else { 13 },
        Slowness => if slot.extended { 17 } else if slot.amplified { 18 } else { 16 },
        TurtleMaster => if slot.extended { 20 } else if slot.amplified { 21 } else { 19 },
        WaterBreathing => if slot.extended { 23 } else { 22 },
        Healing => if slot.amplified { 25 } else { 24 },
        Harming => if slot.amplified { 27 } else { 26 },
        Poison => if slot.extended { 29 } else if slot.amplified { 30 } else { 28 },
        Regeneration => if slot.extended { 32 } else if slot.amplified { 33 } else { 31 },
        Strength => if slot.extended { 35 } else if slot.amplified { 36 } else { 34 },
        Weakness => if slot.extended { 38 } else { 37 },
        Luck => 39,
        SlowFalling => if slot.extended { 41 } else { 40 },
        WindCharged => 42,
        Weaving => 43,
        Oozing => 44,
        Infested => 45,
    };
}

// Map an official Minecraft 26.3 minecraft:potion protocol_id (0..45) back to its PotionSlot.
fn potion_slot_from_protocol_id(id: i32) -> PotionSlot {
    return match id {
        0 => PotionSlot { kind: PotionKind.Water },
        1 => PotionSlot { kind: PotionKind.Mundane },
        2 => PotionSlot { kind: PotionKind.Thick },
        3 => PotionSlot { kind: PotionKind.Awkward },
        4 => PotionSlot { kind: PotionKind.NightVision },
        5 => PotionSlot { kind: PotionKind.NightVision, extended: true },
        6 => PotionSlot { kind: PotionKind.Invisibility },
        7 => PotionSlot { kind: PotionKind.Invisibility, extended: true },
        8 => PotionSlot { kind: PotionKind.Leaping },
        9 => PotionSlot { kind: PotionKind.Leaping, extended: true },
        10 => PotionSlot { kind: PotionKind.Leaping, amplified: true },
        11 => PotionSlot { kind: PotionKind.FireResistance },
        12 => PotionSlot { kind: PotionKind.FireResistance, extended: true },
        13 => PotionSlot { kind: PotionKind.Swiftness },
        14 => PotionSlot { kind: PotionKind.Swiftness, extended: true },
        15 => PotionSlot { kind: PotionKind.Swiftness, amplified: true },
        16 => PotionSlot { kind: PotionKind.Slowness },
        17 => PotionSlot { kind: PotionKind.Slowness, extended: true },
        18 => PotionSlot { kind: PotionKind.Slowness, amplified: true },
        19 => PotionSlot { kind: PotionKind.TurtleMaster },
        20 => PotionSlot { kind: PotionKind.TurtleMaster, extended: true },
        21 => PotionSlot { kind: PotionKind.TurtleMaster, amplified: true },
        22 => PotionSlot { kind: PotionKind.WaterBreathing },
        23 => PotionSlot { kind: PotionKind.WaterBreathing, extended: true },
        24 => PotionSlot { kind: PotionKind.Healing },
        25 => PotionSlot { kind: PotionKind.Healing, amplified: true },
        26 => PotionSlot { kind: PotionKind.Harming },
        27 => PotionSlot { kind: PotionKind.Harming, amplified: true },
        28 => PotionSlot { kind: PotionKind.Poison },
        29 => PotionSlot { kind: PotionKind.Poison, extended: true },
        30 => PotionSlot { kind: PotionKind.Poison, amplified: true },
        31 => PotionSlot { kind: PotionKind.Regeneration },
        32 => PotionSlot { kind: PotionKind.Regeneration, extended: true },
        33 => PotionSlot { kind: PotionKind.Regeneration, amplified: true },
        34 => PotionSlot { kind: PotionKind.Strength },
        35 => PotionSlot { kind: PotionKind.Strength, extended: true },
        36 => PotionSlot { kind: PotionKind.Strength, amplified: true },
        37 => PotionSlot { kind: PotionKind.Weakness },
        38 => PotionSlot { kind: PotionKind.Weakness, extended: true },
        39 => PotionSlot { kind: PotionKind.Luck },
        40 => PotionSlot { kind: PotionKind.SlowFalling },
        41 => PotionSlot { kind: PotionKind.SlowFalling, extended: true },
        42 => PotionSlot { kind: PotionKind.WindCharged },
        43 => PotionSlot { kind: PotionKind.Weaving },
        44 => PotionSlot { kind: PotionKind.Oozing },
        45 => PotionSlot { kind: PotionKind.Infested },
        _ => PotionSlot {},
    };
}

// Official Minecraft 26.3 minecraft:potion registry name for a PotionSlot, or "" if Empty.
fn potion_name(slot: PotionSlot) -> const u8[:] {
    return match potion_protocol_id(slot) {
        0 => "minecraft:water",
        1 => "minecraft:mundane",
        2 => "minecraft:thick",
        3 => "minecraft:awkward",
        4 => "minecraft:night_vision",
        5 => "minecraft:long_night_vision",
        6 => "minecraft:invisibility",
        7 => "minecraft:long_invisibility",
        8 => "minecraft:leaping",
        9 => "minecraft:long_leaping",
        10 => "minecraft:strong_leaping",
        11 => "minecraft:fire_resistance",
        12 => "minecraft:long_fire_resistance",
        13 => "minecraft:swiftness",
        14 => "minecraft:long_swiftness",
        15 => "minecraft:strong_swiftness",
        16 => "minecraft:slowness",
        17 => "minecraft:long_slowness",
        18 => "minecraft:strong_slowness",
        19 => "minecraft:turtle_master",
        20 => "minecraft:long_turtle_master",
        21 => "minecraft:strong_turtle_master",
        22 => "minecraft:water_breathing",
        23 => "minecraft:long_water_breathing",
        24 => "minecraft:healing",
        25 => "minecraft:strong_healing",
        26 => "minecraft:harming",
        27 => "minecraft:strong_harming",
        28 => "minecraft:poison",
        29 => "minecraft:long_poison",
        30 => "minecraft:strong_poison",
        31 => "minecraft:regeneration",
        32 => "minecraft:long_regeneration",
        33 => "minecraft:strong_regeneration",
        34 => "minecraft:strength",
        35 => "minecraft:long_strength",
        36 => "minecraft:strong_strength",
        37 => "minecraft:weakness",
        38 => "minecraft:long_weakness",
        39 => "minecraft:luck",
        40 => "minecraft:slow_falling",
        41 => "minecraft:long_slow_falling",
        42 => "minecraft:wind_charged",
        43 => "minecraft:weaving",
        44 => "minecraft:oozing",
        45 => "minecraft:infested",
        _ => "",
    };
}

// Look up official Minecraft 26.3 minecraft:potion protocol_id by resource name, or -1 if unknown.
fn potion_id_by_name(name: const u8[:]) -> i32 {
    for id in POTION_REGISTRY_COUNT {
        let slot = potion_slot_from_protocol_id(id);
        if potion_name(slot) == name { return id; }
    }
    return -1;
}

struct BrewingStandData {
    x:          i32             = 0,
    y:          i32             = 0,
    z:          i32             = 0,
    active:     bool            = true,
    bottles:    PotionSlot[3]   = [PotionSlot {}; 3],
    ingredient: item::ItemStack = item::ItemStack {},
    fuel:       item::ItemStack = item::ItemStack {},
    fuel_uses:  i32             = 0,
    brew_ticks: i32             = 0,
}

fn brew_potion_slot(slot: PotionSlot, ingredient_id: u16) -> PotionSlot, bool {
    if slot.kind == PotionKind.Empty || ingredient_id == item::ITEM_AIR {
        return slot, false;
    }
    var out = slot;

    // Container form upgrades
    if is_named(ingredient_id, "minecraft:gunpowder") {
        if !slot.is_splash && !slot.is_lingering {
            out.is_splash = true;
            return out, true;
        }
        return slot, false;
    }
    if is_named(ingredient_id, "minecraft:dragon_breath") {
        if slot.is_splash && !slot.is_lingering {
            out.is_splash = false;
            out.is_lingering = true;
            return out, true;
        }
        return slot, false;
    }

    // Base water recipes (checked before duration/potency modifiers so Water + Redstone -> Mundane
    // and Water + Glowstone Dust -> Thick)
    if slot.kind == PotionKind.Water {
        if is_named(ingredient_id, "minecraft:nether_wart") {
            out.kind = PotionKind.Awkward;
            return out, true;
        }
        if is_named(ingredient_id, "minecraft:fermented_spider_eye") {
            out.kind = PotionKind.Weakness;
            return out, true;
        }
        if is_named(ingredient_id, "minecraft:glowstone_dust") {
            out.kind = PotionKind.Thick;
            return out, true;
        }
        if ingredient_id == item::ITEM_REDSTONE
            || is_named(ingredient_id, "minecraft:sugar")
            || is_named(ingredient_id, "minecraft:blaze_powder")
            || is_named(ingredient_id, "minecraft:glistering_melon_slice")
            || is_named(ingredient_id, "minecraft:ghast_tear")
            || is_named(ingredient_id, "minecraft:magma_cream")
            || is_named(ingredient_id, "minecraft:spider_eye")
            || is_named(ingredient_id, "minecraft:rabbit_foot") {
            out.kind = PotionKind.Mundane;
            return out, true;
        }
        return slot, false;
    }

    // Duration / potency modifiers
    if ingredient_id == item::ITEM_REDSTONE {
        let can_extend = match slot.kind {
            NightVision => true,
            Invisibility => true,
            Leaping => true,
            FireResistance => true,
            Swiftness => true,
            Slowness => true,
            WaterBreathing => true,
            Poison => true,
            Regeneration => true,
            Strength => true,
            Weakness => true,
            SlowFalling => true,
            TurtleMaster => true,
            _ => false,
        };
        if can_extend && !slot.extended {
            out.extended = true;
            out.amplified = false;
            return out, true;
        }
        return slot, false;
    }
    if is_named(ingredient_id, "minecraft:glowstone_dust") {
        let can_amp = match slot.kind {
            Leaping => true,
            Swiftness => true,
            Slowness => true,
            Healing => true,
            Harming => true,
            Poison => true,
            Regeneration => true,
            Strength => true,
            TurtleMaster => true,
            _ => false,
        };
        if can_amp && !slot.amplified {
            out.amplified = true;
            out.extended = false;
            return out, true;
        }
        return slot, false;
    }

    // Awkward potion -> primary effects
    if slot.kind == PotionKind.Awkward {
        if is_named(ingredient_id, "minecraft:sugar") { out.kind = PotionKind.Swiftness; return out, true; }
        if is_named(ingredient_id, "minecraft:blaze_powder") { out.kind = PotionKind.Strength; return out, true; }
        if is_named(ingredient_id, "minecraft:glistering_melon_slice") { out.kind = PotionKind.Healing; return out, true; }
        if is_named(ingredient_id, "minecraft:ghast_tear") { out.kind = PotionKind.Regeneration; return out, true; }
        if is_named(ingredient_id, "minecraft:magma_cream") { out.kind = PotionKind.FireResistance; return out, true; }
        if is_named(ingredient_id, "minecraft:golden_carrot") { out.kind = PotionKind.NightVision; return out, true; }
        if is_named(ingredient_id, "minecraft:pufferfish") { out.kind = PotionKind.WaterBreathing; return out, true; }
        if is_named(ingredient_id, "minecraft:spider_eye") { out.kind = PotionKind.Poison; return out, true; }
        if is_named(ingredient_id, "minecraft:rabbit_foot") { out.kind = PotionKind.Leaping; return out, true; }
        if is_named(ingredient_id, "minecraft:phantom_membrane") { out.kind = PotionKind.SlowFalling; return out, true; }
        if is_named(ingredient_id, "minecraft:turtle_helmet") { out.kind = PotionKind.TurtleMaster; return out, true; }
        if is_named(ingredient_id, "minecraft:stone") { out.kind = PotionKind.Infested; return out, true; }
        if is_named(ingredient_id, "minecraft:slime_block") { out.kind = PotionKind.Oozing; return out, true; }
        if is_named(ingredient_id, "minecraft:cobweb") { out.kind = PotionKind.Weaving; return out, true; }
        if is_named(ingredient_id, "minecraft:breeze_rod") { out.kind = PotionKind.WindCharged; return out, true; }
        return slot, false;
    }

    // Fermented spider eye corruption
    if is_named(ingredient_id, "minecraft:fermented_spider_eye") {
        if slot.kind == PotionKind.NightVision { out.kind = PotionKind.Invisibility; return out, true; }
        if slot.kind == PotionKind.Swiftness || slot.kind == PotionKind.Leaping {
            out.kind = PotionKind.Slowness;
            return out, true;
        }
        if slot.kind == PotionKind.Healing || slot.kind == PotionKind.Poison {
            out.kind = PotionKind.Harming;
            out.extended = false;
            return out, true;
        }
    }

    return slot, false;
}

fn can_brew_stand(b: BrewingStandData&) -> bool {
    if item::is_empty(b.ingredient) { return false; }
    for i in 3 {
        let _, ok = brew_potion_slot(b.bottles[i], b.ingredient.item_id);
        if ok { return true; }
    }
    return false;
}

// Advance a brewing stand by 1 tick. Consumes blaze powder for 20 uses and brews after 400 ticks.
// Returns true on the tick a brew completes.
fn tick_brewing_stand(b: BrewingStandData&) -> bool {
    if !b.active { return false; }

    // Refuel from blaze powder whenever fuel_uses == 0
    if b.fuel_uses <= 0 && !item::is_empty(b.fuel) && is_named(b.fuel.item_id, "minecraft:blaze_powder") {
        b.fuel_uses = BLAZE_POWDER_FUEL_USES;
        if b.fuel.count <= 1 {
            b.fuel = item::empty_stack();
        } else {
            b.fuel.count--;
        }
    }

    if b.fuel_uses <= 0 || !can_brew_stand(b) {
        b.brew_ticks = 0;
        return false;
    }

    b.brew_ticks++;
    if b.brew_ticks < BREW_TIME_TICKS { return false; }

    b.brew_ticks = 0;
    let ing = b.ingredient.item_id;
    for i in 3 {
        let next, ok = brew_potion_slot(b.bottles[i], ing);
        if ok { b.bottles[i] = next; }
    }
    if b.ingredient.count <= 1 {
        b.ingredient = item::empty_stack();
    } else {
        b.ingredient.count--;
    }
    b.fuel_uses--;
    return true;
}

// ===================================================================================
// 6. Beacon (pyramid levels 1..4, valid mineral blocks/payment, primary/secondary effects)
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
