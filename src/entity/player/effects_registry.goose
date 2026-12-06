// All 40 vanilla Java 26.3 status effects, death messages, and death finalization.
namespace player;

import std;
import math;
import entity.player.types;

// --- All 40 Vanilla Java 26.3 Status Effects ---

fn effect_id_by_name(name: const u8[:]) -> u8 {
    if name == "speed" || name == "minecraft:speed" { return EFFECT_SPEED; }
    if name == "slowness" || name == "minecraft:slowness" { return EFFECT_SLOWNESS; }
    if name == "haste" || name == "minecraft:haste" { return EFFECT_HASTE; }
    if name == "mining_fatigue" || name == "minecraft:mining_fatigue" { return EFFECT_MINING_FATIGUE; }
    if name == "strength" || name == "minecraft:strength" { return EFFECT_STRENGTH; }
    if name == "instant_health" || name == "minecraft:instant_health" { return EFFECT_INSTANT_HEALTH; }
    if name == "instant_damage" || name == "minecraft:instant_damage" { return EFFECT_INSTANT_DAMAGE; }
    if name == "jump_boost" || name == "minecraft:jump_boost" { return EFFECT_JUMP_BOOST; }
    if name == "nausea" || name == "minecraft:nausea" { return EFFECT_NAUSEA; }
    if name == "regen" || name == "regeneration" || name == "minecraft:regeneration" { return EFFECT_REGEN; }
    if name == "resistance" || name == "minecraft:resistance" { return EFFECT_RESISTANCE; }
    if name == "fire_resistance" || name == "minecraft:fire_resistance" { return EFFECT_FIRE_RESISTANCE; }
    if name == "water_breathing" || name == "minecraft:water_breathing" { return EFFECT_WATER_BREATHING; }
    if name == "invisibility" || name == "minecraft:invisibility" { return EFFECT_INVISIBILITY; }
    if name == "blindness" || name == "minecraft:blindness" { return EFFECT_BLINDNESS; }
    if name == "night_vision" || name == "minecraft:night_vision" { return EFFECT_NIGHT_VISION; }
    if name == "hunger" || name == "minecraft:hunger" { return EFFECT_HUNGER; }
    if name == "weakness" || name == "minecraft:weakness" { return EFFECT_WEAKNESS; }
    if name == "poison" || name == "minecraft:poison" { return EFFECT_POISON; }
    if name == "wither" || name == "minecraft:wither" { return EFFECT_WITHER; }
    if name == "health_boost" || name == "minecraft:health_boost" { return EFFECT_HEALTH_BOOST; }
    if name == "absorption" || name == "minecraft:absorption" { return EFFECT_ABSORPTION; }
    if name == "saturation" || name == "minecraft:saturation" { return EFFECT_SATURATION; }
    if name == "glowing" || name == "minecraft:glowing" { return EFFECT_GLOWING; }
    if name == "levitation" || name == "minecraft:levitation" { return EFFECT_LEVITATION; }
    if name == "luck" || name == "minecraft:luck" { return EFFECT_LUCK; }
    if name == "unluck" || name == "minecraft:unluck" { return EFFECT_UNLUCK; }
    if name == "slow_falling" || name == "minecraft:slow_falling" { return EFFECT_SLOW_FALLING; }
    if name == "conduit_power" || name == "minecraft:conduit_power" { return EFFECT_CONDUIT_POWER; }
    if name == "dolphins_grace" || name == "minecraft:dolphins_grace" { return EFFECT_DOLPHINS_GRACE; }
    if name == "bad_omen" || name == "minecraft:bad_omen" { return EFFECT_BAD_OMEN; }
    if name == "hero_of_the_village" || name == "minecraft:hero_of_the_village" { return EFFECT_HERO_OF_THE_VILLAGE; }
    if name == "darkness" || name == "minecraft:darkness" { return EFFECT_DARKNESS; }
    if name == "trial_omen" || name == "minecraft:trial_omen" { return EFFECT_TRIAL_OMEN; }
    if name == "raid_omen" || name == "minecraft:raid_omen" { return EFFECT_RAID_OMEN; }
    if name == "wind_charged" || name == "minecraft:wind_charged" { return EFFECT_WIND_CHARGED; }
    if name == "weaving" || name == "minecraft:weaving" { return EFFECT_WEAVING; }
    if name == "oozing" || name == "minecraft:oozing" { return EFFECT_OOZING; }
    if name == "infested" || name == "minecraft:infested" { return EFFECT_INFESTED; }
    if name == "breath_of_the_nautilus" || name == "minecraft:breath_of_the_nautilus" { return EFFECT_BREATH_OF_THE_NAUTILUS; }
    return EFFECT_NONE;
}

fn effect_name_by_id(effect_id: u8) -> const u8[:] {
    return match effect_id {
        EFFECT_SPEED => "speed",
        EFFECT_SLOWNESS => "slowness",
        EFFECT_HASTE => "haste",
        EFFECT_MINING_FATIGUE => "mining_fatigue",
        EFFECT_STRENGTH => "strength",
        EFFECT_INSTANT_HEALTH => "instant_health",
        EFFECT_INSTANT_DAMAGE => "instant_damage",
        EFFECT_JUMP_BOOST => "jump_boost",
        EFFECT_NAUSEA => "nausea",
        EFFECT_REGEN => "regeneration",
        EFFECT_RESISTANCE => "resistance",
        EFFECT_FIRE_RESISTANCE => "fire_resistance",
        EFFECT_WATER_BREATHING => "water_breathing",
        EFFECT_INVISIBILITY => "invisibility",
        EFFECT_BLINDNESS => "blindness",
        EFFECT_NIGHT_VISION => "night_vision",
        EFFECT_HUNGER => "hunger",
        EFFECT_WEAKNESS => "weakness",
        EFFECT_POISON => "poison",
        EFFECT_WITHER => "wither",
        EFFECT_HEALTH_BOOST => "health_boost",
        EFFECT_ABSORPTION => "absorption",
        EFFECT_SATURATION => "saturation",
        EFFECT_GLOWING => "glowing",
        EFFECT_LEVITATION => "levitation",
        EFFECT_LUCK => "luck",
        EFFECT_UNLUCK => "unluck",
        EFFECT_SLOW_FALLING => "slow_falling",
        EFFECT_CONDUIT_POWER => "conduit_power",
        EFFECT_DOLPHINS_GRACE => "dolphins_grace",
        EFFECT_BAD_OMEN => "bad_omen",
        EFFECT_HERO_OF_THE_VILLAGE => "hero_of_the_village",
        EFFECT_DARKNESS => "darkness",
        EFFECT_TRIAL_OMEN => "trial_omen",
        EFFECT_RAID_OMEN => "raid_omen",
        EFFECT_WIND_CHARGED => "wind_charged",
        EFFECT_WEAVING => "weaving",
        EFFECT_OOZING => "oozing",
        EFFECT_INFESTED => "infested",
        EFFECT_BREATH_OF_THE_NAUTILUS => "breath_of_the_nautilus",
        _ => "",
    };
}

// Java 26.3 minecraft:mob_effect registry protocol_id (0..39) from 1-based effect_id (1..40).
fn effect_protocol_id(effect_id: u8) -> i32 {
    if effect_id == EFFECT_NONE || effect_id > EFFECT_MAX { return -1; }
    return (effect_id as i32) - 1;
}

// 1-based effect_id (1..40) from Java 26.3 minecraft:mob_effect protocol_id (0..39).
fn effect_id_from_protocol(protocol_id: i32) -> u8 {
    if protocol_id < 0 || protocol_id >= EFFECT_COUNT { return EFFECT_NONE; }
    return (protocol_id + 1) as u8;
}

fn has_effect(p: Player&, effect_id: u8) -> bool {
    for eff in p.effects {
        if eff.effect_id == effect_id && (eff.infinite || eff.duration_ticks > 0) {
            return true;
        }
    }
    return false;
}

// Returns 0-based amplifier if active, or -1 if absent.
fn effect_amplifier(p: Player&, effect_id: u8) -> i32 {
    for eff in p.effects {
        if eff.effect_id == effect_id && (eff.infinite || eff.duration_ticks > 0) {
            return eff.amplifier;
        }
    }
    return -1;
}

fn resistance_level(p: Player&) -> i32 {
    let amp = effect_amplifier(p, EFFECT_RESISTANCE);
    return if amp >= 0 { amp + 1 } else { 0 };
}

fn jump_boost_level(p: Player&) -> i32 {
    let amp = effect_amplifier(p, EFFECT_JUMP_BOOST);
    return if amp >= 0 { amp + 1 } else { 0 };
}

fn movement_speed_multiplier(p: Player&) -> f64 {
    var mult: f64 = 1.0;
    let spd = effect_amplifier(p, EFFECT_SPEED);
    if spd >= 0 { mult *= 1.0 + 0.2 * (spd + 1); }
    let slow = effect_amplifier(p, EFFECT_SLOWNESS);
    if slow >= 0 {
        let s = 1.0 - 0.15 * (slow + 1);
        mult *= if s > 0.0 { s } else { 0.0 };
    }
    return mult;
}

fn mining_speed_multiplier(p: Player&) -> f64 {
    var mult: f64 = 1.0;
    let haste = effect_amplifier(p, EFFECT_HASTE);
    let conduit = effect_amplifier(p, EFFECT_CONDUIT_POWER);
    let dig_amp = if conduit > haste { conduit } else { haste };
    if dig_amp >= 0 { mult *= 1.0 + 0.2 * (dig_amp + 1); }
    let fatigue = effect_amplifier(p, EFFECT_MINING_FATIGUE);
    if fatigue >= 0 {
        if fatigue == 0 { mult *= 0.3; }
        else if fatigue == 1 { mult *= 0.09; }
        else if fatigue == 2 { mult *= 0.0027; }
        else { mult *= 0.00081; }
    }
    return mult;
}

// Vanilla Java Attributes.ATTACK_SPEED status effect modifiers (ADD_MULTIPLIED_TOTAL):
// Haste +10%*(amp+1), Mining Fatigue -10%*(amp+1), clamped >= 0.0.
fn attack_speed_multiplier(p: Player&) -> f64 {
    var mult: f64 = 1.0;
    let haste = effect_amplifier(p, EFFECT_HASTE);
    if haste >= 0 { mult *= 1.0 + 0.1 * (haste + 1); }
    let fatigue = effect_amplifier(p, EFFECT_MINING_FATIGUE);
    if fatigue >= 0 {
        let s = 1.0 - 0.1 * (fatigue + 1);
        mult *= if s > 0.0 { s } else { 0.0 };
    }
    return mult;
}

fn melee_damage_modifier(p: Player&) -> f64 {
    var delta: f64 = 0.0;
    let str_amp = effect_amplifier(p, EFFECT_STRENGTH);
    if str_amp >= 0 { delta += 3.0 * (str_amp + 1); }
    let wk_amp = effect_amplifier(p, EFFECT_WEAKNESS);
    if wk_amp >= 0 { delta -= 4.0 * (wk_amp + 1); }
    return delta;
}
