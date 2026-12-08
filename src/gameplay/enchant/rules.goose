// Edition-agnostic vanilla EnchantSet attachment/query helpers, item applicability,
// and anvil combining rules.
//
// Public invariants:
// - `set_enchant` clamps levels to `[1..max_level(id)]`, rejects `level == 0` or unknown IDs, enforces
//   `are_compatible` mutual exclusions, and caps entries at `MAX_ITEM_ENCHANTS = 16`.
// - `remove_enchant` preserves remaining entry order via left-shift; `is_applicable_to_item` rejects `ITEM_AIR`.
namespace enchant;

import std;
import gameplay.item;
import gameplay.enchant.types;

// --- EnchantSet attachment & query helpers -----------------------------------------

fn get_level(es: EnchantSet&, ench_id: u8) -> u8 {
    for e in es.entries {
        if e.id == ench_id { return e.level; }
    }
    return 0;
}

fn has_enchant(es: EnchantSet&, ench_id: u8) -> bool {
    return get_level(es, ench_id) > 0;
}

fn enchant_count(es: EnchantSet&) -> i64 {
    return es.entries.len;
}

fn clear_enchants(es: EnchantSet&) {
    es.entries.clear();
}

// Attach or upgrade an enchantment on an item set, enforcing vanilla mutual exclusions and max level.
fn set_enchant(es: EnchantSet&, ench_id: u8, level: u8) -> bool {
    let cap = max_level(ench_id);
    if cap == 0 || level == 0 { return false; }
    let clamped = if level > cap { cap } else { level };

    for &e in es.entries {
        if e.id == ench_id {
            e.level = clamped;
            return true;
        }
        if !are_compatible(e.id, ench_id) { return false; }
    }
    if es.entries.len >= MAX_ITEM_ENCHANTS { return false; }
    es.entries.push(EnchantEntry { id: ench_id, level: clamped });
    return true;
}

fn remove_enchant(es: EnchantSet&, ench_id: u8) -> bool {
    for i in es.entries.len {
        if es.entries[i].id == ench_id {
            var j = i;
            while j + 1 < es.entries.len {
                es.entries[j] = es.entries[j + 1];
                j++;
            }
            es.entries.pop();
            return true;
        }
    }
    return false;
}

fn is_skull_item(name: const u8[:]) -> bool {
    return name == "minecraft:player_head"
        || name == "minecraft:creeper_head"
        || name == "minecraft:zombie_head"
        || name == "minecraft:skeleton_skull"
        || name == "minecraft:wither_skeleton_skull"
        || name == "minecraft:dragon_head"
        || name == "minecraft:piglin_head";
}

// Reports whether an enchantment can legitimately apply to item_id (Java 26.3 tags).
fn is_applicable_to_item(ench_id: u8, item_id: u16) -> bool {
    if max_level(ench_id) == 0 || item_id == item::ITEM_AIR { return false; }
    let pr = item::props(item_id);
    var name: u8[>..] = [];
    item::append_name(item_id, name);

    let is_sword = match pr.tool_kind { Sword => true, _ => false };
    let is_axe = match pr.tool_kind { Axe => true, _ => false };
    let is_hoe = item::is_hoe(item_id);
    let is_tool = match pr.tool_kind {
        Pickaxe => true,
        Axe => true,
        Shovel => true,
        _ => is_hoe,
    };
    let is_armor = item::armor_slot(item_id) > 0;
    let is_head = item::has_suffix(name, "_helmet") || name == "minecraft:turtle_helmet";
    let is_legs = item::has_suffix(name, "_leggings");
    let is_boots = item::has_suffix(name, "_boots");
    let is_bow = name == "minecraft:bow";
    let is_crossbow = name == "minecraft:crossbow";
    let is_trident = name == "minecraft:trident";
    let is_mace = name == "minecraft:mace";
    let is_fishing_rod = name == "minecraft:fishing_rod";
    let is_spear = item::has_suffix(name, "_spear");
    let is_skull = is_skull_item(name);
    let is_durability_enchantable = item::is_damageable(item_id) && name != "minecraft:wolf_armor";

    if ench_id == ENCH_UNBREAKING || ench_id == ENCH_MENDING {
        return is_durability_enchantable;
    }
    if ench_id == ENCH_VANISHING_CURSE {
        return is_durability_enchantable
            || name == "minecraft:compass"
            || name == "minecraft:recovery_compass"
            || name == "minecraft:carved_pumpkin"
            || is_skull;
    }
    if ench_id == ENCH_BINDING_CURSE {
        return is_armor || name == "minecraft:elytra" || name == "minecraft:carved_pumpkin" || is_skull;
    }
    if ench_id == ENCH_SHARPNESS {
        return is_sword || is_spear || is_axe;
    }
    if ench_id == ENCH_SMITE || ench_id == ENCH_BANE_OF_ARTHROPODS {
        return is_sword || is_spear || is_axe || is_mace;
    }
    if ench_id == ENCH_KNOCKBACK || ench_id == ENCH_LOOTING {
        return is_sword || is_spear;
    }
    if ench_id == ENCH_FIRE_ASPECT {
        return is_sword || is_mace || is_spear;
    }
    if ench_id == ENCH_SWEEPING_EDGE {
        return is_sword;
    }
    if ench_id == ENCH_EFFICIENCY {
        return is_tool || name == "minecraft:shears";
    }
    if ench_id == ENCH_FORTUNE || ench_id == ENCH_SILK_TOUCH {
        return is_tool;
    }
    if is_protection_ench(ench_id) || ench_id == ENCH_THORNS {
        return is_armor;
    }
    if ench_id == ENCH_RESPIRATION || ench_id == ENCH_AQUA_AFFINITY {
        return is_head;
    }
    if ench_id == ENCH_SWIFT_SNEAK {
        return is_legs;
    }
    if ench_id == ENCH_FEATHER_FALLING || ench_id == ENCH_DEPTH_STRIDER
        || ench_id == ENCH_FROST_WALKER || ench_id == ENCH_SOUL_SPEED {
        return is_boots;
    }
    if ench_id == ENCH_POWER || ench_id == ENCH_PUNCH || ench_id == ENCH_FLAME || ench_id == ENCH_INFINITY {
        return is_bow;
    }
    if ench_id == ENCH_MULTISHOT || ench_id == ENCH_PIERCING || ench_id == ENCH_QUICK_CHARGE {
        return is_crossbow;
    }
    if ench_id == ENCH_LOYALTY || ench_id == ENCH_IMPALING || ench_id == ENCH_RIPTIDE || ench_id == ENCH_CHANNELING {
        return is_trident;
    }
    if ench_id == ENCH_LUCK_OF_THE_SEA || ench_id == ENCH_LURE {
        return is_fishing_rod;
    }
    if ench_id == ENCH_DENSITY || ench_id == ENCH_BREACH || ench_id == ENCH_WIND_BURST {
        return is_mace;
    }
    if ench_id == ENCH_LUNGE {
        return is_spear;
    }
    return false;
}

// Vanilla Java 26.3 per-level anvil item cost multiplier for each enchantment.
fn anvil_item_multiplier(ench_id: u8) -> i32 {
    return match ench_id {
        ENCH_PROTECTION => 1,
        ENCH_FEATHER_FALLING => 1,
        ENCH_SHARPNESS => 1,
        ENCH_EFFICIENCY => 1,
        ENCH_POWER => 1,
        ENCH_LOYALTY => 1,
        ENCH_PIERCING => 1,
        ENCH_QUICK_CHARGE => 1,
        ENCH_DENSITY => 1,
        ENCH_LUNGE => 1,
        ENCH_THORNS => 4,
        ENCH_SILK_TOUCH => 4,
        ENCH_INFINITY => 4,
        ENCH_BINDING_CURSE => 4,
        ENCH_VANISHING_CURSE => 4,
        ENCH_CHANNELING => 4,
        ENCH_BREACH => 4,
        ENCH_SOUL_SPEED => 8,
        ENCH_SWIFT_SNEAK => 8,
        ENCH_WIND_BURST => 8,
        _ => 2,
    };
}

// Combine two EnchantSets using vanilla anvil rules (equal levels promote +1 up to cap;
// incompatible sacrifice enchants incur +1 conflict cost and are skipped). Returns (combined_set, xp_level_cost).
fn anvil_combine(base: EnchantSet, sacrifice: EnchantSet) -> EnchantSet, i32 {
    var out = base;
    var cost: i32 = 0;
    for s in sacrifice.entries {
        let cap = max_level(s.id);
        if cap == 0 || s.level == 0 { continue; }
        let mult = anvil_item_multiplier(s.id);
        let cur = get_level(out, s.id);
        if cur > 0 {
            var next_i: i32 = if cur == s.level {
                (cur as i32) + 1
            } else if s.level > cur {
                s.level
            } else {
                cur
            };
            if next_i > cap { next_i = cap; }
            let next = next_i as u8;
            if next > cur {
                let _ = set_enchant(out, s.id, next);
            }
            cost += next_i * mult;
        } else {
            let clamped = if s.level > cap { cap } else { s.level };
            if set_enchant(out, s.id, clamped) {
                cost += clamped * mult;
            } else {
                var incompatible = false;
                for e in out.entries {
                    if !are_compatible(e.id, s.id) {
                        incompatible = true;
                        break;
                    }
                }
                if incompatible {
                    cost += 1;
                }
            }
        }
    }
    return out, cost;
}
