// Authoritative Projectiles (all 7 vanilla kinds with 4-substep slab AABB swept collision,
// per-kind gravity/drag curves, shooter attribution, and hit results) and Ray-Exposure Explosions
// (vanilla 3D AABB ray exposure, blast resistance block rays, and knockback).
// Mirrors LivingWorld internal/mobs/projectile.go and internal/mobs/explosion.go.
//
// Invariants:
// - Projectile IDs start at `ProjectileStore.next_id = 50000`; projectiles expire at
//   `PROJ_MAX_AGE` (200 ticks) and integrate motion across `PROJ_SUBSTEPS` (4) swept substeps.
// - `ProjectileStore.hits` records per-tick impacts and must be drained by the server tick loop.
namespace combat_sim;

import std;
import math;
import gameplay.blocks;
import entity.player;

// All 7 canonical projectile kinds.
const PROJ_ARROW:          u8 = 0;
const PROJ_SPECTRAL_ARROW: u8 = 1;
const PROJ_SNOWBALL:       u8 = 2;
const PROJ_EGG:            u8 = 3;
const PROJ_TRIDENT:        u8 = 4;
const PROJ_FIREBALL:       u8 = 5;
const PROJ_SPLASH_POTION:  u8 = 6;

const PROJ_KIND_COUNT: i32 = 7;
const PROJ_SUBSTEPS:   i32 = 4;
const PROJ_MAX_AGE:    i32 = 200;

// Inflated player hitbox for arrow/projectile swept collision (mirrors projectile.go).
const PLAYER_HALF_WIDTH: f64 = 0.6;  // 0.3 body + 0.3 tolerance
const PLAYER_INFLATE_Y:  f64 = 0.3;
const PLAYER_HEIGHT:     f64 = 1.8;
const SPLASH_RADIUS:     f64 = 4.0;
const DEG_TO_RAD:        f64 = 0.017453292519943295;

// Vanilla Java 26.3 projectile launch speed & damage constants.
const ARROW_BASE_DAMAGE:    f64 = 2.0;   // AbstractArrow.BASE_ARROW_DAMAGE
const BOW_MAX_SPEED:        f64 = 3.0;   // BowItem full charge (20 ticks)
const BOW_MIN_POWER:        f64 = 0.1;   // Minimum bow power to release an arrow
const CROSSBOW_ARROW_SPEED: f64 = 3.15;  // CrossbowItem arrow velocity
const TRIDENT_THROW_SPEED:  f64 = 2.5;   // TridentItem player throw velocity
const ARROW_WATER_DRAG:     f64 = 0.6;   // AbstractArrow.getWaterInertia()
const TRIDENT_WATER_DRAG:   f64 = 0.99;  // ThrownTrident.getWaterInertia()
const THROWABLE_WATER_DRAG: f64 = 0.8;   // ThrowableProjectile / Fireball water drag
const PROJ_AIR_DRAG:        f64 = 0.99;  // Vanilla air drag for arrows & throwables
const PUNCH_KB_PER_LEVEL:   f64 = 0.6;   // AbstractArrow.doKnockback Punch horizontal bonus
const PUNCH_KB_UPWARD:      f64 = 0.1;   // AbstractArrow.doKnockback Punch vertical push
const BASE_PROJ_KB_HORIZ:   f64 = 0.4;   // LivingEntity.knockback base strength
const FLAME_BURN_TICKS:     i32 = 100;   // 5.0s vanilla Flame / Fireball ignition
const PLAYER_EYE_HEIGHT:    f64 = 1.62;
const PLAYER_SNEAK_EYE_Y:   f64 = 1.27;

// Vanilla Primed TNT physics & fuse constants (20Hz tick rate).
const TNT_DEFAULT_FUSE:    i32 = 80;    // 4.0s default fuse
const TNT_CHAIN_MIN_FUSE:  i32 = 10;    // 0.5s min chain-ignition fuse (80/8)
const TNT_CHAIN_MAX_FUSE:  i32 = 29;    // 1.45s max chain-ignition fuse (nextInt(80/4) + 80/8)
const TNT_POWER:           f32 = 4.0;   // Vanilla TNT explosion power
const TNT_GRAVITY:         f64 = 0.04;
const TNT_AIR_DRAG:        f64 = 0.98;
const TNT_GROUND_FRICTION: f64 = 0.7;
const TNT_POP_VY:          f64 = 0.2;
const TNT_POP_HORIZ:       f64 = 0.02;
const TNT_HALF_WIDTH:      f64 = 0.49;
const TNT_HEIGHT:          f64 = 0.98;

enum HitTargetKind {
    None,
    Block,
    Player,
    Mob,
}

struct Projectile {
    id:             i32,
    shooter:        i32,
    shooter_is_mob: bool     = false,
    kind:           u8       = PROJ_ARROW,
    x:              f64      = 0.0,
    y:              f64      = 0.0,
    z:              f64      = 0.0,
    vx:             f64      = 0.0,
    vy:             f64      = 0.0,
    vz:             f64      = 0.0,
    yaw:            f32      = 0.0,
    pitch:          f32      = 0.0,
    damage:         f64      = 4.0,
    blast_power:    f32      = 0.0, // >0 for fireballs
    effect_id:      u8       = player::EFFECT_NONE,
    effect_amp:     u8       = 0,
    effect_ticks:   i32      = 0,
    potion_id:      i16      = -1,
    is_lingering:   bool     = false,
    is_crit:        bool     = false,
    crit_bonus:     f64      = 0.0,
    pierce_level:   u8       = 0,
    pierced_count:  u8       = 0,
    pierced_ids:    i32[..8] = [],
    punch_level:    u8       = 0,
    flame:          bool     = false,
    age_ticks:      i32      = 0,
    alive:          bool     = true,
    dim:            i32      = 0,
}

struct ProjectileHit {
    proj_id:     i32,
    proj_kind:   u8,
    shooter_id:  i32,
    target_kind: HitTargetKind = HitTargetKind.None,
    target_id:   i32           = -1,
    x:           f64           = 0.0,
    y:           f64           = 0.0,
    z:           f64           = 0.0,
    damage:      f64           = 0.0,
    dim:         i32           = 0,
}

root struct ProjectileStore {
    next_id: i32                 = 50000,
    items:   Projectile[>..<]    = [],
    hits:    ProjectileHit[>..<] = [],
}

var g_projectiles = ProjectileStore {};

struct PlayerExplosionHit {
    player_idx: i64,
    entity_id:  i32,
    distance:   f64,
    exposure:   f64,
    damage:     f32,
    knock_x:    f64,
    knock_y:    f64,
    knock_z:    f64,
}

struct MobExplosionHit {
    mob_idx:   i64,
    entity_id: i32,
    distance:  f64,
    exposure:  f64,
    damage:    f32,
    knock_x:   f64,
    knock_y:   f64,
    knock_z:   f64,
}

struct BlockHit {
    x: i32,
    y: i32,
    z: i32,
}

struct ExplosionResult {
    x:             f64                      = 0.0,
    y:             f64                      = 0.0,
    z:             f64                      = 0.0,
    power:         f32                      = 0.0,
    radius:        f64                      = 0.0,
    destroyed:     i32                      = 0,
    blocks:        BlockHit[..512]          = [],
    tnt_ignitions: BlockHit[..64]           = [],
    players:       PlayerExplosionHit[..32] = [],
    mobs:          MobExplosionHit[..64]    = [],
    dim:           i32                      = 0,
}

struct PrimedTnt {
    id:               i32,
    x:                f64,
    y:                f64,
    z:                f64,
    vx:               f64  = 0.0,
    vy:               f64  = 0.0,
    vz:               f64  = 0.0,
    fuse_ticks:       i32  = TNT_DEFAULT_FUSE,
    on_ground:        bool = false,
    alive:            bool = true,
    spawned_net:      bool = false,
    despawn_notified: bool = false,
    dim:              i32  = 0,
}

root struct PrimedTntStore {
    next_id:   i32             = 65000,
    rng_state: u64             = 0x544E543236330001,
    items:     PrimedTnt[>..<] = [],
}

var g_primed_tnt = PrimedTntStore {};
