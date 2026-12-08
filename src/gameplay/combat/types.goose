// Edition-agnostic combat constants, mechanics mode toggle, and core value types.
//
// Public invariants:
// - `g_bedrock_mechanics` defaults to `false` (Java 26.3 rules) and switches combat/weapon math globally when enabled.
// - Tick windows are in 20 Hz game ticks (`INVULN_TICKS = 10`, `HURT_TIME_TICKS = 20`, `SHIELD_DISABLE_TICKS = 100`).
// - `damage_type_flags` deterministically classifies bypass rules (`void`/`out_of_world`/`generic_kill` bypass all).
namespace combat;

const INVULN_TICKS:                   i32 = 10;  // half-second hurt invulnerability window
const HURT_TIME_TICKS:                i32 = 20;  // full 1-second vanilla hurtTime / invulnerableTime
const IFRAMES_TICKS:                  i32 = 20;  // full 1-second vanilla invulnerability reference
const SHIELD_DISABLE_TICKS:           i32 = 100; // 5-second axe shield-disable cooldown (Java 26.3)
const SWEEP_RADIUS:                   f64 = 1.0;
const PROTECTION_EPF_CAP:             i32 = 20; // 80% max damage reduction (20 / 25)
const ATTACK_COOLDOWN_CRIT_THRESHOLD: f64 = 0.9;
const VANILLA_FALL_SAFE_BLOCKS:       f64 = 3.0;
const FALL_SAFE_BLOCKS:               f64 = 3.35;
const TICKS_PER_SECOND:               f64 = 20.0;
const BASE_FIST_DAMAGE:               f64 = 1.0;
const BASE_ATTACK_SPEED:              f64 = 4.0;
const ARMOR_REDUCTION_CAP:            f64 = 20.0;
const PROTECTION_EPF_DIVISOR:         f64 = 25.0;
const RESISTANCE_REDUCTION_PER_LEVEL: f64 = 0.2;
const CRIT_DAMAGE_MULTIPLIER:         f64 = 1.5;
const SWEEP_BASE_DAMAGE_RATIO:        f64 = 0.5;
const FEATHER_FALLING_EPF_PER_LEVEL:  i32 = 3;
const BASE_KNOCKBACK_STRENGTH:        f64 = 0.4;
const EXTRA_KNOCKBACK_PER_LEVEL:      f64 = 0.5;
const KNOCKBACK_UPWARD_CAP:           f64 = 0.4;
const DEG_TO_RAD_F64:                 f64 = 3.141592653589793 / 180.0;
const DEG_TO_RAD_F32:                 f32 = 0.017453292;
const TAU_F64:                        f64 = 6.283185307179586;
const JAVA_SIN_TABLE_SIZE:            f64 = 65536.0;
const JAVA_SIN_TABLE_MASK:            i32 = 65535;
const JAVA_SIN_RAD_TO_IDX:            f32 = 10430.378;
const JAVA_COS_IDX_OFFSET:            f32 = 16384.0;

// Server-wide mechanics mode flag: false = 1:1 Java mechanics (default), true = 1:1 Bedrock mechanics.
var g_bedrock_mechanics: bool = false;

fn set_bedrock_mechanics(enabled: bool) {
    g_bedrock_mechanics = enabled;
}

fn is_bedrock_mechanics() -> bool {
    return g_bedrock_mechanics;
}

struct Vec3 {
    x: f64 = 0.0,
    y: f64 = 0.0,
    z: f64 = 0.0,
}

struct AttackSwing {
    base_damage: f64  = 1.0,
    is_sweep:    bool = false,
    is_critical: bool = false,
    sprinting:   bool = false,
}

fn is_invulnerable(invuln_ticks: i32) -> bool {
    return invuln_ticks > 0;
}

// --- PL3: Java 26.3 Damage Type Flags ---

struct DamageTypeFlags {
    bypasses_armor:           bool = false,
    bypasses_shield:          bool = false,
    bypasses_invulnerability: bool = false,
    bypasses_enchantments:    bool = false,
    bypasses_resistance:      bool = false,
    is_fire:                  bool = false,
    is_fall:                  bool = false,
    is_explosion:             bool = false,
    is_projectile:            bool = false,
}

fn damage_type_flags(raw_cause: const u8[:]) -> DamageTypeFlags {
    let cause = if raw_cause.len > 10 && raw_cause[..10] == "minecraft:" {
        raw_cause[10..]
    } else {
        raw_cause
    };
    var f = DamageTypeFlags {};
    if cause == "void" || cause == "out_of_world" || cause == "generic_kill" {
        f.bypasses_armor = true;
        f.bypasses_shield = true;
        f.bypasses_invulnerability = true;
        f.bypasses_enchantments = true;
        f.bypasses_resistance = true;
        return f;
    }
    if cause == "starve" {
        f.bypasses_armor = true;
        f.bypasses_shield = true;
        f.bypasses_enchantments = true;
        f.bypasses_resistance = true;
        return f;
    }
    if cause == "fall" || cause == "ender_pearl" || cause == "stalagmite" {
        f.bypasses_armor = true;
        f.bypasses_shield = true;
        f.is_fall = true;
        return f;
    }
    if cause == "on_fire" || cause == "fire" {
        f.bypasses_armor = true;
        f.bypasses_shield = true;
        f.is_fire = true;
        return f;
    }
    if cause == "in_fire" || cause == "lava" || cause == "hotFloor" || cause == "hot_floor"
        || cause == "campfire" {
        f.bypasses_shield = true;
        f.is_fire = true;
        return f;
    }
    if cause == "fireball" || cause == "unattributed_fireball" {
        f.is_fire = true;
        f.is_projectile = true;
        return f;
    }
    if cause == "sonic_boom" {
        f.bypasses_armor = true;
        f.bypasses_shield = true;
        f.bypasses_enchantments = true;
        return f;
    }
    if cause == "drown" || cause == "inWall" || cause == "in_wall"
        || cause == "wither" || cause == "magic" || cause == "indirect_magic" || cause == "freeze"
        || cause == "cramming" || cause == "fly_into_wall" || cause == "flyIntoWall"
        || cause == "dragon_breath" || cause == "outside_border" || cause == "generic"
        || cause == "dry_out" {
        f.bypasses_armor = true;
        f.bypasses_shield = true;
        return f;
    }
    if cause == "cactus" || cause == "sweet_berry_bush" || cause == "lightning_bolt"
        || cause == "falling_anvil" || cause == "falling_stalactite" {
        f.bypasses_shield = true;
        return f;
    }
    if cause == "explosion" || cause == "player_explosion"
        || cause == "bad_respawn_point" || cause == "fireworks" {
        f.is_explosion = true;
        return f;
    }
    if cause == "projectile" || cause == "arrow" || cause == "trident"
        || cause == "mob_projectile" || cause == "wither_skull"
        || cause == "thrown" || cause == "wind_charge" {
        f.is_projectile = true;
        return f;
    }
    return f;
}
