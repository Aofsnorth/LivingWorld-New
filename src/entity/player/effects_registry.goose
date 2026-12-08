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
    let id: i32 = effect_id;
    return id - 1;
}

// 1-based effect_id (1..40) from Java 26.3 minecraft:mob_effect protocol_id (0..39).
fn effect_id_from_protocol(protocol_id: i32) -> u8 {
    if protocol_id < 0 || protocol_id >= EFFECT_COUNT { return EFFECT_NONE; }
    return (protocol_id + 1) as u8;
}

fn has_effect(p: Player&, effect_id: u8) -> bool {
    if effect_id == EFFECT_NONE || effect_id > EFFECT_MAX { return false; }
    for eff in p.effects {
        if eff.effect_id == effect_id && (eff.infinite || eff.duration_ticks > 0) {
            return true;
        }
    }
    return false;
}

// Returns 0-based amplifier if active, or -1 if absent.
fn effect_amplifier(p: Player&, effect_id: u8) -> i32 {
    if effect_id == EFFECT_NONE || effect_id > EFFECT_MAX { return -1; }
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

// Canonical Vanilla Java 26.3 movement, jump, gravity, fluid-drag, and status-effect constants
// verified against .cache/mc-26.3/versions/26.3/server-26.3.jar (MobEffects, Attributes, LivingEntity, Blocks, WebBlock).
const SPEED_MODIFIER_PER_LEVEL:               f64 = 0.20000000298023224;  // (double) 0.2f ADD_MULTIPLIED_TOTAL
const SLOWNESS_MODIFIER_PER_LEVEL:            f64 = 0.15000000596046448;  // (double) 0.15f ADD_MULTIPLIED_TOTAL
const HASTE_ATTACK_SPEED_PER_LEVEL:           f64 = 0.10000000149011612;  // (double) 0.1f ADD_MULTIPLIED_TOTAL
const FATIGUE_ATTACK_SPEED_PER_LEVEL:         f64 = 0.10000000149011612;  // (double) 0.1f ADD_MULTIPLIED_TOTAL
const SPRINT_SPEED_MODIFIER:                  f64 = 0.30000001192092896;  // (double) 0.3f ADD_MULTIPLIED_TOTAL
const VANILLA_PLAYER_BASE_SPEED:              f64 = 0.10000000149011612;  // (double) 0.1f Attributes.MOVEMENT_SPEED
const VANILLA_SNEAK_SPEED_FACTOR:             f64 = 0.3;                  // Attributes.SNEAKING_SPEED default
const VANILLA_BASE_JUMP_VELOCITY:             f32 = 0.42;                 // 0.42f Attributes.JUMP_STRENGTH default
const VANILLA_JUMP_BOOST_PER_LEVEL:           f32 = 0.1;                  // 0.1f LivingEntity.getJumpBoostPower
const VANILLA_SPRINT_JUMP_BOOST:              f64 = 0.2;                  // LivingEntity.jumpFromGround horizontal boost
const VANILLA_HONEY_JUMP_FACTOR:              f32 = 0.5;                  // Blocks.HONEY_BLOCK jumpFactor
const VANILLA_HONEY_SPEED_FACTOR:             f32 = 0.4;                  // Blocks.HONEY_BLOCK speedFactor
const VANILLA_SOUL_SAND_SPEED_FACTOR:         f32 = 0.4;                  // Blocks.SOUL_SAND speedFactor
const VANILLA_GRAVITY:                        f64 = 0.08;                 // Attributes.GRAVITY default
const VANILLA_SLOW_FALLING_GRAVITY:           f64 = 0.01;                 // LivingEntity.getEffectiveGravity cap
const VANILLA_WATER_DRAG:                     f64 = 0.800000011920929;    // (double) 0.8f LivingEntity.travelInWater
const VANILLA_WATER_SPRINT_DRAG:              f64 = 0.8999999761581421;   // (double) 0.9f LivingEntity.travelInWater
const VANILLA_DOLPHINS_GRACE_DRAG:            f64 = 0.9599999785423279;   // (double) 0.96f overrides sprint & Depth Strider
const VANILLA_COBWEB_XZ_FACTOR:               f64 = 0.25;                 // WebBlock.entityInside normal XZ
const VANILLA_COBWEB_Y_FACTOR:                f64 = 0.05000000074505806;  // (double) 0.05f WebBlock.entityInside normal Y
const VANILLA_WEAVING_COBWEB_XZ_FACTOR:       f64 = 0.5;                  // WebBlock.entityInside with Weaving
const VANILLA_WEAVING_COBWEB_Y_FACTOR:        f64 = 0.25;                 // WebBlock.entityInside with Weaving
const VANILLA_SAFE_FALL_DISTANCE:             f64 = 3.0;                  // Attributes.SAFE_FALL_DISTANCE default
const VANILLA_JUMP_BOOST_SAFE_FALL_PER_LEVEL: f64 = 1.0;                  // MobEffects.JUMP_BOOST SAFE_FALL_DISTANCE
const VANILLA_FALL_POWER_EPSILON:             f64 = 0.000001;             // 1.0E-6d LivingEntity.calculateFallPower

fn movement_speed_multiplier(p: Player&) -> f64 {
    var mult: f64 = 1.0;
    let spd = effect_amplifier(p, EFFECT_SPEED);
    if spd >= 0 { mult *= 1.0 + SPEED_MODIFIER_PER_LEVEL * (spd + 1); }
    let slow = effect_amplifier(p, EFFECT_SLOWNESS);
    if slow >= 0 {
        let s = 1.0 - SLOWNESS_MODIFIER_PER_LEVEL * (slow + 1);
        mult *= if s > 0.0 { s } else { 0.0 };
    }
    return mult;
}

// Vanilla Java 26.3 Player.getDestroySpeed:
// Haste/Conduit Power: 1.0 + 0.2 * (max_amp + 1)
// Mining Fatigue: (float) Math.pow(0.3, amp + 1) (26.3 fix: amp 2 -> 0.027, amp 3 -> 0.0081, uncapped for amp >= 4).
fn mining_speed_multiplier(p: Player&) -> f64 {
    var mult: f64 = 1.0;
    let haste = effect_amplifier(p, EFFECT_HASTE);
    let conduit = effect_amplifier(p, EFFECT_CONDUIT_POWER);
    let dig_amp = if conduit > haste { conduit } else { haste };
    if dig_amp >= 0 { mult *= 1.0 + 0.2 * (dig_amp + 1); }
    let fatigue = effect_amplifier(p, EFFECT_MINING_FATIGUE);
    if fatigue >= 0 {
        let fatigue_f32 = pow(0.3, (fatigue + 1) as f64) as f32;
        mult *= fatigue_f32;
    }
    return mult;
}

// Vanilla Java Attributes.ATTACK_SPEED status effect modifiers (ADD_MULTIPLIED_TOTAL):
// Haste +0.1f*(amp+1), Mining Fatigue -0.1f*(amp+1), clamped >= 0.0.
fn attack_speed_multiplier(p: Player&) -> f64 {
    var mult: f64 = 1.0;
    let haste = effect_amplifier(p, EFFECT_HASTE);
    if haste >= 0 { mult *= 1.0 + HASTE_ATTACK_SPEED_PER_LEVEL * (haste + 1); }
    let fatigue = effect_amplifier(p, EFFECT_MINING_FATIGUE);
    if fatigue >= 0 {
        let s = 1.0 - FATIGUE_ATTACK_SPEED_PER_LEVEL * (fatigue + 1);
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

// Vanilla Java 26.3 LivingEntity.getJumpBoostPower(): 0.1f * (amp + 1) when active.
fn jump_boost_power(p: Player&) -> f32 {
    let jb = effect_amplifier(p, EFFECT_JUMP_BOOST);
    if jb < 0 { return 0.0; }
    return VANILLA_JUMP_BOOST_PER_LEVEL * (jb + 1);
}

// Vanilla Java 26.3 LivingEntity.getJumpPower(): jumpStrength * blockJumpFactor + getJumpBoostPower().
fn jump_velocity_for_player(p: Player&, block_jump_factor: f32) -> f32 {
    return VANILLA_BASE_JUMP_VELOCITY * block_jump_factor + jump_boost_power(p);
}

// Vanilla Java 26.3 LivingEntity.getEffectiveGravity(): caps downward gravity at 0.01 with Slow Falling.
fn effective_gravity(p: Player&, base_gravity: f64, cur_vy: f64) -> f64 {
    if cur_vy <= 0.0 && has_effect(p, EFFECT_SLOW_FALLING) {
        return if base_gravity < VANILLA_SLOW_FALLING_GRAVITY { base_gravity } else { VANILLA_SLOW_FALLING_GRAVITY };
    }
    return base_gravity;
}

// Vanilla Java 26.3 LivingEntity.travelInWater() base drag factor:
// Dolphin's Grace (0.96f) overrides sprint (0.9f), default (0.8f), and Depth Strider.
fn water_drag_factor(p: Player&) -> f64 {
    if has_effect(p, EFFECT_DOLPHINS_GRACE) { return VANILLA_DOLPHINS_GRACE_DRAG; }
    if p.sprinting { return VANILLA_WATER_SPRINT_DRAG; }
    return VANILLA_WATER_DRAG;
}

// Vanilla Java 26.3 LivingEntity Levitation vertical motion integration (returns cur_vy if absent).
fn levitation_next_vy(p: Player&, cur_vy: f64) -> f64 {
    let lev = effect_amplifier(p, EFFECT_LEVITATION);
    if lev < 0 { return cur_vy; }
    return cur_vy + (0.05 * (lev + 1) - cur_vy) * 0.2;
}

// Vanilla Java 26.3 WebBlock.entityInside slowdown multipliers (Weaving relaxes cobweb drag).
fn cobweb_horizontal_slowdown(p: Player&) -> f64 {
    return if has_effect(p, EFFECT_WEAVING) { VANILLA_WEAVING_COBWEB_XZ_FACTOR } else { VANILLA_COBWEB_XZ_FACTOR };
}

fn cobweb_vertical_slowdown(p: Player&) -> f64 {
    return if has_effect(p, EFFECT_WEAVING) { VANILLA_WEAVING_COBWEB_Y_FACTOR } else { VANILLA_COBWEB_Y_FACTOR };
}

// Vanilla Java 26.3 MobEffects.JUMP_BOOST SAFE_FALL_DISTANCE additive bonus (+1.0 per level).
fn safe_fall_distance_bonus(p: Player&) -> f64 {
    let jb = effect_amplifier(p, EFFECT_JUMP_BOOST);
    if jb < 0 { return 0.0; }
    return VANILLA_JUMP_BOOST_SAFE_FALL_PER_LEVEL * (jb + 1);
}

// Vanilla Java 26.3 MobEffects.LUCK / UNLUCK additive Attributes.LUCK modifier.
fn luck_modifier(p: Player&) -> f64 {
    var delta: f64 = 0.0;
    let luck_amp = effect_amplifier(p, EFFECT_LUCK);
    if luck_amp >= 0 { delta += luck_amp + 1; }
    let unluck_amp = effect_amplifier(p, EFFECT_UNLUCK);
    if unluck_amp >= 0 { delta -= unluck_amp + 1; }
    return delta;
}
