// Edition-agnostic combat constants, mechanics mode toggle, and core value types.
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

fn damage_type_flags(cause: const u8[:]) -> DamageTypeFlags {
    var f = DamageTypeFlags {};
    if cause == "void" || cause == "out_of_world" || cause == "generic_kill" {
        f.bypasses_armor = true;
        f.bypasses_shield = true;
        f.bypasses_invulnerability = true;
        f.bypasses_enchantments = true;
        f.bypasses_resistance = true;
        return f;
    }
    if cause == "fall" {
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
    if cause == "in_fire" || cause == "lava" || cause == "hotFloor" || cause == "hot_floor" {
        f.bypasses_shield = true;
        f.is_fire = true;
        return f;
    }
    if cause == "drown" || cause == "starve" || cause == "inWall" || cause == "in_wall"
        || cause == "wither" || cause == "magic" || cause == "freeze" {
        f.bypasses_armor = true;
        f.bypasses_shield = true;
        return f;
    }
    if cause == "explosion" || cause == "player_explosion" {
        f.is_explosion = true;
        return f;
    }
    if cause == "projectile" || cause == "arrow" || cause == "trident" {
        f.is_projectile = true;
        return f;
    }
    return f;
}
