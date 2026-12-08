// Edition-agnostic weapon damage tables, shield blocking, and attack cooldown math.
//
// Public invariants:
// - Pure deterministic lookups: `ITEM_AIR` and unknown items always yield `BASE_FIST_DAMAGE` (`1.0`).
// - Dispatches between Java 26.3 and Bedrock Edition weapon damage tables strictly via `g_bedrock_mechanics`.
namespace combat;

import math;
import gameplay.item;
import gameplay.combat.types;

// Lazily cached item IDs for shield and non-constant sword tiers to avoid per-hit string lookups.
var g_weapon_ids_init:    bool = false;
var g_shield_item_id:     u16  = 0;
var g_golden_sword_id:    u16  = 0;
var g_copper_sword_id:    u16  = 0;
var g_netherite_sword_id: u16  = 0;

fn ensure_weapon_ids() {
    if g_weapon_ids_init { return; }
    g_shield_item_id = item::id_by_name("minecraft:shield");
    g_golden_sword_id = item::id_by_name("minecraft:golden_sword");
    g_copper_sword_id = item::id_by_name("minecraft:copper_sword");
    g_netherite_sword_id = item::id_by_name("minecraft:netherite_sword");
    if g_shield_item_id != item::ITEM_AIR
        || g_golden_sword_id != item::ITEM_AIR
        || g_copper_sword_id != item::ITEM_AIR
        || g_netherite_sword_id != item::ITEM_AIR {
        g_weapon_ids_init = true;
    }
}

// Reports whether item_id is any vanilla sword (excludes trident and mace).
fn is_sword_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    if item_id == item::ITEM_WOODEN_SWORD
        || item_id == item::ITEM_STONE_SWORD
        || item_id == item::ITEM_IRON_SWORD
        || item_id == item::ITEM_DIAMOND_SWORD {
        return true;
    }
    ensure_weapon_ids();
    return (g_golden_sword_id != item::ITEM_AIR && item_id == g_golden_sword_id)
        || (g_copper_sword_id != item::ITEM_AIR && item_id == g_copper_sword_id)
        || (g_netherite_sword_id != item::ITEM_AIR && item_id == g_netherite_sword_id);
}

// Exact Bedrock Edition melee weapon damage (total attack damage including 1.0 fist).
fn bedrock_weapon_damage(item_name: const u8[:]) -> f64 {
    if item_name.len == 0 { return 1.0; }
    let name: const u8[:] = if item_name.len > 10 && item_name[..10] == "minecraft:" {
        item_name[10..]
    } else {
        item_name
    };
    // Swords
    if name == "wooden_sword" || name == "golden_sword" { return 5.0; }
    if name == "stone_sword" || name == "copper_sword" { return 6.0; }
    if name == "iron_sword" { return 7.0; }
    if name == "diamond_sword" { return 8.0; }
    if name == "netherite_sword" { return 9.0; }
    // Axes
    if name == "wooden_axe" || name == "golden_axe" { return 4.0; }
    if name == "stone_axe" || name == "copper_axe" { return 5.0; }
    if name == "iron_axe" { return 6.0; }
    if name == "diamond_axe" { return 7.0; }
    if name == "netherite_axe" { return 8.0; }
    // Pickaxes
    if name == "wooden_pickaxe" || name == "golden_pickaxe" { return 3.0; }
    if name == "stone_pickaxe" || name == "copper_pickaxe" { return 4.0; }
    if name == "iron_pickaxe" { return 5.0; }
    if name == "diamond_pickaxe" { return 6.0; }
    if name == "netherite_pickaxe" { return 7.0; }
    // Shovels
    if name == "wooden_shovel" || name == "golden_shovel" { return 2.0; }
    if name == "stone_shovel" || name == "copper_shovel" { return 3.0; }
    if name == "iron_shovel" { return 4.0; }
    if name == "diamond_shovel" { return 5.0; }
    if name == "netherite_shovel" { return 6.0; }
    // Hoes
    if name == "wooden_hoe" || name == "golden_hoe" { return 2.0; }
    if name == "stone_hoe" || name == "copper_hoe" { return 3.0; }
    if name == "iron_hoe" { return 4.0; }
    if name == "diamond_hoe" { return 5.0; }
    if name == "netherite_hoe" { return 6.0; }
    // Spears (Bedrock jab attacks deal one additional damage vs. Java Edition)
    if name == "wooden_spear" || name == "golden_spear" { return 2.0; }
    if name == "stone_spear" || name == "copper_spear" { return 3.0; }
    if name == "iron_spear" { return 4.0; }
    if name == "diamond_spear" { return 5.0; }
    if name == "netherite_spear" { return 6.0; }
    // Special weapons
    if name == "trident" { return 9.0; }
    if name == "mace" { return 6.0; }
    return 1.0;
}

// Vanilla Java 1.9+ / 26.3 sword attack damage (total melee damage including 1.0 base fist), or 1.0 for non-swords.
// Uses Bedrock Edition sword damages when g_bedrock_mechanics is enabled.
fn sword_damage(item_id: u16) -> f64 {
    if item_id == item::ITEM_AIR { return 1.0; }
    if g_bedrock_mechanics {
        if item_id == item::ITEM_WOODEN_SWORD { return 5.0; }
        if item_id == item::ITEM_STONE_SWORD { return 6.0; }
        if item_id == item::ITEM_IRON_SWORD { return 7.0; }
        if item_id == item::ITEM_DIAMOND_SWORD { return 8.0; }
        ensure_weapon_ids();
        if g_golden_sword_id != item::ITEM_AIR && item_id == g_golden_sword_id { return 5.0; }
        if g_copper_sword_id != item::ITEM_AIR && item_id == g_copper_sword_id { return 6.0; }
        if g_netherite_sword_id != item::ITEM_AIR && item_id == g_netherite_sword_id { return 9.0; }
        return 1.0;
    }
    if item_id == item::ITEM_WOODEN_SWORD { return 4.0; }
    if item_id == item::ITEM_STONE_SWORD { return 5.0; }
    if item_id == item::ITEM_IRON_SWORD { return 6.0; }
    if item_id == item::ITEM_DIAMOND_SWORD { return 7.0; }
    ensure_weapon_ids();
    if g_golden_sword_id != item::ITEM_AIR && item_id == g_golden_sword_id { return 4.0; }
    if g_copper_sword_id != item::ITEM_AIR && item_id == g_copper_sword_id { return 5.0; }
    if g_netherite_sword_id != item::ITEM_AIR && item_id == g_netherite_sword_id { return 8.0; }
    return 1.0;
}

// Effective melee base damage for any held item (Java 26.3 by default, or exact Bedrock Edition when g_bedrock_mechanics).
fn weapon_damage(item_id: u16) -> f64 {
    if item_id == item::ITEM_AIR { return BASE_FIST_DAMAGE; }
    if g_bedrock_mechanics {
        return bedrock_weapon_damage(item::props(item_id).name);
    }
    if is_sword_item(item_id) { return sword_damage(item_id); }
    let pr = item::props(item_id);
    if pr.name == "minecraft:stone_spear" || pr.name == "minecraft:copper_spear" { return 2.0; }
    if pr.name == "minecraft:iron_spear" { return 3.0; }
    if pr.name == "minecraft:diamond_spear" { return 4.0; }
    if pr.name == "minecraft:netherite_spear" { return 5.0; }
    return if pr.attack_damage > 1.0 { pr.attack_damage } else { 1.0 };
}

// Reports whether item_id is a vanilla shield.
fn is_shield_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    ensure_weapon_ids();
    return g_shield_item_id != item::ITEM_AIR && item_id == g_shield_item_id;
}

// Reports whether an attacking weapon is an axe (which disables shields on block).
fn disables_shield(attacker_item: u16) -> bool {
    if attacker_item == item::ITEM_AIR { return false; }
    return match item::props(attacker_item).tool_kind {
        Axe => true,
        _ => false,
    };
}

// Apply shield blocking to incoming melee damage. Returns (remaining_damage, was_blocked).
fn apply_shield_block(damage: f64, has_shield: bool, blocking: bool) -> f64, bool {
    if !is_finite(damage) || damage < 0.0 {
        return 0.0, false;
    }
    if !has_shield || !blocking || !(damage > 0.0) {
        return damage, false;
    }
    return 0.0, true;
}

// Vanilla 1.9+ / 26.3 weapon attack speed (attacks per second).
fn attack_speed(item_id: u16) -> f64 {
    if item_id == item::ITEM_AIR { return BASE_ATTACK_SPEED; }
    if is_sword_item(item_id) { return 1.6; }
    let pr = item::props(item_id);
    if pr.name == "minecraft:trident" { return 1.1; }
    if pr.name == "minecraft:mace" { return 0.6; }
    if pr.name == "minecraft:wooden_hoe" || pr.name == "minecraft:golden_hoe" { return 1.0; }
    if pr.name == "minecraft:stone_hoe" || pr.name == "minecraft:copper_hoe" { return 2.0; }
    if pr.name == "minecraft:iron_hoe" { return 3.0; }
    if pr.name == "minecraft:diamond_hoe" || pr.name == "minecraft:netherite_hoe" { return 4.0; }
    if pr.name == "minecraft:wooden_spear" { return 20.0 / 13.0; }
    if pr.name == "minecraft:stone_spear" { return 4.0 / 3.0; }
    if pr.name == "minecraft:copper_spear" { return 20.0 / 17.0; }
    if pr.name == "minecraft:iron_spear" || pr.name == "minecraft:golden_spear" { return 20.0 / 19.0; }
    if pr.name == "minecraft:diamond_spear" { return 20.0 / 21.0; }
    if pr.name == "minecraft:netherite_spear" { return 20.0 / 23.0; }
    return match pr.tool_kind {
        Sword => 1.6,
        Axe => if pr.name == "minecraft:wooden_axe"
            || pr.name == "minecraft:stone_axe"
            || pr.name == "minecraft:copper_axe" {
            0.8
        } else if pr.name == "minecraft:iron_axe" {
            0.9
        } else {
            1.0
        },
        Pickaxe => 1.2,
        Shovel => 1.0,
        _ => BASE_ATTACK_SPEED,
    };
}

// Vanilla 1.9+ attack cooldown period in ticks: T = 20 / attack_speed.
fn attack_cooldown_period(item_id: u16) -> f64 {
    let spd = attack_speed(item_id);
    if spd <= 0.0 { return TICKS_PER_SECOND; }
    return TICKS_PER_SECOND / spd;
}

// Vanilla 1.9+ normalized attack cooldown progress: clamp((t + 0.5) / T, 0.0, 1.0).
// In Bedrock mechanics mode, there is no attack cooldown so progress is immediately 1.0.
fn attack_cooldown_strength(ticks_since_attack: f64, period_ticks: f64) -> f64 {
    if g_bedrock_mechanics { return 1.0; }
    if !is_finite(period_ticks) || !(period_ticks > 0.0) { return 1.0; }
    if !is_finite(ticks_since_attack) { return 0.0; }
    let s = (ticks_since_attack + 0.5) / period_ticks;
    if !is_finite(s) || s < 0.0 { return 0.0; }
    if s > 1.0 { return 1.0; }
    return s;
}

// Normalized attack cooldown progress in [0.0, 1.0] for an item ID and tick counter.
fn attack_cooldown_progress_item(attack_ticks: i32, item_id: u16) -> f64 {
    if g_bedrock_mechanics { return 1.0; }
    let t: f64 = if attack_ticks < 0 { 0.0 } else { attack_ticks };
    let period = attack_cooldown_period(item_id);
    return attack_cooldown_strength(t, period);
}

// Normalized attack cooldown progress in [0.0, 1.0] for a held item name and tick counter.
fn attack_cooldown_progress(attack_ticks: i32, held_item_name: const u8[:]) -> f64 {
    if g_bedrock_mechanics { return 1.0; }
    let item_id: u16 = if held_item_name.len == 0 {
        item::ITEM_AIR
    } else {
        item::id_by_name(held_item_name)
    };
    return attack_cooldown_progress_item(attack_ticks, item_id);
}

// Quantize attack cooldown progress [0.0, 1.0] into discrete HUD steps [0, steps].
fn attack_cooldown_step(progress: f64, steps: i32) -> i32 {
    if steps <= 0 || !is_finite(progress) { return 0; }
    if progress >= 1.0 { return steps; }
    if progress <= 0.0 { return 0; }
    var st = floor(progress * steps) as i32;
    if st < 0 { st = 0; }
    if st >= steps { st = steps - 1; }
    return st;
}

// Vanilla 1.9+ attack cooldown damage multiplier: 0.2 + ((t + 0.5) / T)^2 * 0.8.
// In Bedrock mechanics mode, every swing deals full (1.0x) damage with no cooldown penalty.
fn attack_cooldown_multiplier(ticks_since_attack: f64, period_ticks: f64) -> f64 {
    if g_bedrock_mechanics { return 1.0; }
    let s = attack_cooldown_strength(ticks_since_attack, period_ticks);
    return 0.2 + s * s * 0.8;
}

fn scale_attack_damage(base_damage: f64, ticks_since_attack: f64, period_ticks: f64) -> f64 {
    if !is_finite(base_damage) || !(base_damage > 0.0) { return 0.0; }
    return base_damage * attack_cooldown_multiplier(ticks_since_attack, period_ticks);
}

// Construct an AttackSwing from attacker state.
fn build_swing(held_item: u16, full_charge: bool, is_crit: bool, sprinting: bool) -> AttackSwing {
    let sword = is_sword_item(held_item);
    return AttackSwing {
        base_damage: weapon_damage(held_item),
        is_sweep:    !g_bedrock_mechanics && sword && full_charge && !is_crit && !sprinting,
        is_critical: is_crit,
        sprinting:   sprinting,
    };
}

// Reports whether item_id is a vanilla mace.
fn is_mace_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    return item::props(item_id).name == "minecraft:mace";
}

// Vanilla Java 26.3 MaceItem.canSmashAttack: mace held, fallDistance > 1.5, and not fall-flying (Elytra).
fn can_mace_smash(item_id: u16, fall_distance: f64, is_fall_flying: bool) -> bool {
    return is_mace_item(item_id) && !is_fall_flying && is_finite(fall_distance) && fall_distance > 1.5;
}

// Vanilla Java 26.3 Mace smash bonus damage (MaceItem.getAttackDamageBonus):
// - Requires fall_distance > 1.5 blocks; otherwise 0.0.
// - Piecewise linear: 4.0/block for first 3 blocks, 2.0/block for next 5 (3..8], 1.0/block beyond 8.
// - Density enchantment adds 0.5 * density_level * fall_distance when smash triggers.
fn mace_smash_bonus_damage(fall_distance: f64, density_level: i32) -> f64 {
    if !is_finite(fall_distance) || !(fall_distance > 1.5) { return 0.0; }
    var bonus: f64 = 0.0;
    if fall_distance <= 3.0 {
        bonus = 4.0 * fall_distance;
    } else if fall_distance <= 8.0 {
        bonus = 12.0 + 2.0 * (fall_distance - 3.0);
    } else {
        bonus = 22.0 + (fall_distance - 8.0);
    }
    if density_level > 0 {
        bonus += 0.5 * density_level * fall_distance;
    }
    return if !is_finite(bonus) || bonus < 0.0 { 0.0 } else { bonus };
}

// Vanilla 1.9+ sweep attack eligibility: sword held, cooldown > 0.9, on ground, not critical, not sprinting.
// Disabled in Bedrock mechanics mode (Bedrock Edition has no sweep attack).
fn is_sweep_attack(
    held_item:         u16,
    cooldown_strength: f64,
    on_ground:         bool,
    is_crit:           bool,
    sprinting:         bool,
) -> bool {
    if g_bedrock_mechanics { return false; }
    return is_sword_item(held_item)
        && is_finite(cooldown_strength)
        && cooldown_strength > ATTACK_COOLDOWN_CRIT_THRESHOLD
        && on_ground
        && !is_crit
        && !sprinting;
}
