// Edition-agnostic 28-species (all 24 Go LivingWorld species + 4 legacy extras) Mob registry,
// Goal/Target Selector + Brain AI engine, wired O(N log N) A* pathfinding, real movement physics
// (walk/hop/fly/hover/climb/swim, gravity, water buoyancy, step-up, door breaking), ranged
// projectile queue, Creeper swell/detonation queue, natural despawn, and structured sound events.
// Mirrors LivingWorld internal/mobs/* (defs, store, sound, ai/*).
namespace mob;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import world.world;
import world.chunk;
import entity.player;
import entity.spatial;
import entity.pathfind;
import entity.sound;

// Canonical mob species IDs.
// 0..17 preserve exact legacy IDs referenced by mobspawn.goose, loot.goose, and tests.
const MOB_COW:        u8 = 0;
const MOB_PIG:        u8 = 1;
const MOB_SHEEP:      u8 = 2;
const MOB_ZOMBIE:     u8 = 3;
const MOB_SKELETON:   u8 = 4;
const MOB_CREEPER:    u8 = 5;
const MOB_CHICKEN:    u8 = 6;
const MOB_WOLF:       u8 = 7;
const MOB_VILLAGER:   u8 = 8;
const MOB_IRON_GOLEM: u8 = 9;
const MOB_HORSE:      u8 = 10;
const MOB_BEE:        u8 = 11;
const MOB_SPIDER:     u8 = 12;
const MOB_ENDERMAN:   u8 = 13;
const MOB_SLIME:      u8 = 14;
const MOB_BLAZE:      u8 = 15;
const MOB_GHAST:      u8 = 16;
const MOB_PIGLIN:     u8 = 17;
// 18..27 complete full 1:1 parity with all 24 Go LivingWorld mob species.
const MOB_HUSK:            u8 = 18;
const MOB_ZOMBIE_VILLAGER: u8 = 19;
const MOB_DROWNED:         u8 = 20;
const MOB_STRAY:           u8 = 21;
const MOB_BOGGED:          u8 = 22;
const MOB_WITHER_SKELETON: u8 = 23;
const MOB_CAVE_SPIDER:     u8 = 24;
const MOB_MAGMA_CUBE:      u8 = 25;
const MOB_WITCH:           u8 = 26;
const MOB_PHANTOM:         u8 = 27;

const MOB_SPECIES_COUNT: i32 = 28;

// Movement locomotion modes (mirrors Go MobDef.Movement).
const MOVE_WALK:  u8 = 0;
const MOVE_HOP:   u8 = 1;
const MOVE_FLY:   u8 = 2;
const MOVE_HOVER: u8 = 3;
const MOVE_CLIMB: u8 = 4;
const MOVE_SWIM:  u8 = 5;

// Ranged projectile flavors emitted into Store.pending_projectiles.
const RANGED_NONE:           u8 = 0;
const RANGED_ARROW:          u8 = 1;
const RANGED_ARROW_SLOWNESS: u8 = 2;
const RANGED_ARROW_POISON:   u8 = 3;
const RANGED_TRIDENT:        u8 = 4;
const RANGED_SMALL_FIREBALL: u8 = 5;
const RANGED_LARGE_FIREBALL: u8 = 6;
const RANGED_SPLASH_POTION:  u8 = 7;

// Goal selector control channel bitflags (mirrors internal/mobs/ai/selector/selector.go).
const FLAG_MOVE:   u8 = 1;
const FLAG_LOOK:   u8 = 2;
const FLAG_JUMP:   u8 = 4;
const FLAG_TARGET: u8 = 8;

// Movement / AI constants (mirrors internal/mobs/ai/movement & goals).
const SPEED_TO_BLOCKS_PER_TICK: f64 = 0.62;
const MOB_HALF_WIDTH:           f64 = 0.28;
const MAX_HEAD_YAW_TURN:        f64 = 10.0;
const MAX_HEAD_PITCH_TURN:      f64 = 40.0;
const MAX_HEAD_BODY_YAW:        f64 = 75.0;
const BODY_FOLLOW_DELAY:        i32 = 10;
const PLAYER_EYE_HEIGHT:        f64 = 1.62;
const PANIC_DURATION_TICKS:     i32 = 100;
const PANIC_SPEED_MUL:          f64 = 1.35;
const HURT_BY_FORGET_TICKS:     i64 = 100;
const GAZE_ANGER_TICKS:         i64 = 600;
const GAZE_CONE_COS:            f64 = 0.985;
const GAZE_MAX_DIST:            f64 = 64.0;
const TEMPT_RANGE_SQ:           f64 = 64.0;
const DESPAWN_IMMEDIATE_DIST:   f64 = 128.0;
const DESPAWN_RANDOM_DIST:      f64 = 32.0;
const DESPAWN_IDLE_TICKS:       i32 = 600;
const MAX_QUEUE_LEN:            i64 = 1024;
const RAD_TO_DEG:               f64 = 57.29577951308232;
const DEG_TO_RAD:               f64 = 0.017453292519943295;

// Legacy 18-variant MobKind preserved verbatim so protocol/java_packets.goose compiles unchanged.
enum MobKind {
    Cow,
    Pig,
    Sheep,
    Zombie,
    Skeleton,
    Creeper,
    Chicken,
    Wolf,
    Villager,
    IronGolem,
    Horse,
    Bee,
    Spider,
    Enderman,
    Slime,
    Blaze,
    Ghast,
    Piglin,
}

// Complete 28-species enum covering all 24 Go LivingWorld species + 4 legacy extras.
enum MobSpecies {
    Cow,
    Pig,
    Sheep,
    Zombie,
    Skeleton,
    Creeper,
    Chicken,
    Wolf,
    Villager,
    IronGolem,
    Horse,
    Bee,
    Spider,
    Enderman,
    Slime,
    Blaze,
    Ghast,
    Piglin,
    Husk,
    ZombieVillager,
    Drowned,
    Stray,
    Bogged,
    WitherSkeleton,
    CaveSpider,
    MagmaCube,
    Witch,
    Phantom,
}

enum AIState {
    Idle,
    Pursue,
    Flee,
    Melee,
    Shoot,
    Fuse,
    Follow,
}

struct MobDef {
    species_id:             u8       = 0,
    name:                   u8[..32] = "minecraft:cow",
    max_health:             f32      = 10.0,
    width:                  f64      = 0.6,
    height:                 f64      = 1.8,
    eye_height:             f64      = 1.6,
    hostile:                bool     = false,
    neutral:                bool     = false,
    move_speed:             f64      = 0.20,
    wander_speed:           f64      = 0.20,
    chase_speed:            f64      = 0.20,
    attack_dmg:             f64      = 0.0,
    attack_range_sq:        f64      = 4.0,
    attack_cooldown:        i32      = 20,
    follow_range:           f64      = 16.0,
    has_ranged:             bool     = false,
    ranged_proj_kind:       u8       = RANGED_NONE,
    ranged_warmup_ticks:    i32      = 20,
    fireball_radius:        f64      = 0.0,
    fireball_damage:        f32      = 0.0,
    has_explosion:          bool     = false,
    fuse_ticks:             i32      = 0,
    explosion_power:        f32      = 0.0,
    explosion_radius:       f64      = 0.0,
    burns_in_daylight:      bool     = false,
    split_on_death:         bool     = false,
    fire_immune:            bool     = false,
    water_sensitive:        bool     = false,
    no_knockback:           bool     = false,
    breaks_doors:           bool     = false,
    aggressive_at_night:    bool     = false,
    aggressive_unless_gold: bool     = false,
    aggravated_by_gaze:     bool     = false,
    baby_chance:            f32      = 0.0,
    throw_damage:           f32      = 0.0,
    movement_mode:          u8       = MOVE_WALK,
    on_hit_effect:          u8       = player::EFFECT_NONE,
    on_hit_effect_amp:      u8       = 0,
    on_hit_effect_ticks:    i32      = 0,
    food_item:              u8[..24] = "",
    default_size:           u8       = 1,
    xp_drop:                i32      = 2,
}

// Per-tick queued outputs from the AI engine (consumed by combat_sim / protocol bridges).
struct QueuedProjectile {
    shooter_id:   i32,
    target_id:    i32,
    ranged_kind:  u8,
    x:            f64,
    y:            f64,
    z:            f64,
    yaw:          f64,
    pitch:        f64,
    damage:       f64,
    blast_power:  f32 = 0.0,
    effect_id:    u8  = player::EFFECT_NONE,
    effect_amp:   u8  = 0,
    effect_ticks: i32 = 0,
}

struct QueuedExplosion {
    mob_id: i32,
    x:      f64,
    y:      f64,
    z:      f64,
    power:  f32,
}

struct QueuedHitEffect {
    mob_id:    i32,
    target_id: i32,
    effect_id: u8,
    amplifier: u8,
    ticks:     i32,
}

struct QueuedDoorBreak {
    mob_id: i32,
    x:      i32,
    y:      i32,
    z:      i32,
}

struct QueuedThrow {
    mob_id:    i32,
    target_id: i32,
    damage:    f32,
    vy:        f64,
}

struct MobEntity {
    entity_id:            i32     = 0,
    kind:                 MobKind = MobKind.Cow,
    species:              u8      = MOB_COW,
    size:                 u8      = 2, // slime/magma_cube size (1, 2, 4)
    x:                    f64     = 0.0,
    y:                    f64     = 0.0,
    z:                    f64     = 0.0,
    vx:                   f64     = 0.0,
    vy:                   f64     = 0.0,
    vz:                   f64     = 0.0,
    kb_vx:                f64     = 0.0,
    kb_vy:                f64     = 0.0,
    kb_vz:                f64     = 0.0,
    yaw:                  f32     = 0.0,
    head_yaw:             f32     = 0.0,
    head_pitch:           f32     = 0.0,
    on_ground:            bool    = true,
    health:               f32     = 10.0,
    max_health:           f32     = 10.0,
    alive:                bool    = true,
    despawn:              bool    = false,
    persistence_required: bool    = false,
    baby:                 bool    = false,
    spawned_net:          bool    = false,
    despawn_notified:     bool    = false,
    dead_ticks:           i32     = 0,
    invuln_ticks:         i32     = 0,
    provoked:             bool    = false,
    panic_ticks:          i32     = 0,
    fuse_progress:        i32     = 0,
    burn_tick:            i32     = 0,
    water_dmg_tick:       i32     = 0,
    fire_ticks:           i32     = 0,
    hurt_ticks:           i32     = 0,
    attack_cooldown:      i32     = 0,
    jump_cooldown:        i32     = 0,
    hop_cd:               i32     = 0,
    draw_ticks:           i32     = 0,
    wander_timer:         i32     = 0,
    wander_dx:            f64     = 0.0,
    wander_dz:            f64     = 0.0,
    walk_ticks:           i32     = 0,
    look_ticks:           i32     = 0,
    look_yaw_target:      f64     = 0.0,
    head_still_ticks:     i32     = 0,
    stuck_ticks:          i32     = 0,
    no_player_ticks:      i32     = 0,
    step_sound_cd:        i32     = 0,
    ai_state:             AIState = AIState.Idle,
    ai_tick:              i64     = 0,
    // Inline Brain memories (zero heap allocations)
    target_entity_id:  i32 = -1,
    hurt_by_entity_id: i32 = -1,
    hurt_by_tick:      i64 = -1000,
    anger_target_id:   i32 = -1,
    anger_expire_tick: i64 = 0,
    nearest_player_id: i32 = -1,
    // Active GoalSelector flag locks & A* waypoint cache
    active_flags: u8                       = 0,
    path:         pathfind::Waypoint[..48] = [],
    path_idx:     i32                      = 0,
    path_tick:    i32                      = 0,
}

root struct Store {
    next_id:             i32                    = 10000,
    mobs:                MobEntity[>..]         = [],
    pending_projectiles: QueuedProjectile[>..<] = [],
    pending_explosions:  QueuedExplosion[>..<]  = [],
    pending_sounds:      sound::SoundEmit[>..<] = [],
    pending_hit_effects: QueuedHitEffect[>..<]  = [],
    pending_door_breaks: QueuedDoorBreak[>..<]  = [],
    pending_throws:      QueuedThrow[>..<]      = [],
}

// --- Complete 28-Species Registry (all 24 Go LivingWorld species + 4 legacy extras) ---

fn def_by_id(species_id: u8) -> MobDef {
    return match species_id {
        MOB_COW => MobDef {
            species_id: MOB_COW, name: "minecraft:cow", max_health: 10.0,
            width:      0.9, height: 1.4, eye_height: 1.05,
            hostile:    false, neutral: false, move_speed: 0.20, wander_speed: 0.20, chase_speed: 0.20,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            food_item:  "minecraft:wheat", xp_drop: 2,
        },
        MOB_PIG => MobDef {
            species_id: MOB_PIG, name: "minecraft:pig", max_health: 10.0,
            width:      0.9, height: 0.9, eye_height: 0.77,
            hostile:    false, neutral: false, move_speed: 0.20, wander_speed: 0.20, chase_speed: 0.20,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            food_item:  "minecraft:carrot", xp_drop: 2,
        },
        MOB_SHEEP => MobDef {
            species_id: MOB_SHEEP, name: "minecraft:sheep", max_health: 8.0,
            width:      0.9, height: 1.3, eye_height: 0.77,
            hostile:    false, neutral: false, move_speed: 0.20, wander_speed: 0.20, chase_speed: 0.20,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            food_item:  "minecraft:wheat", xp_drop: 2,
        },
        MOB_CHICKEN => MobDef {
            species_id: MOB_CHICKEN, name: "minecraft:chicken", max_health: 4.0,
            width:      0.4, height: 0.7, eye_height: 0.64,
            hostile:    false, neutral: false, move_speed: 0.20, wander_speed: 0.20, chase_speed: 0.20,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            food_item:  "minecraft:wheat_seeds", xp_drop: 2,
        },
        MOB_ZOMBIE => MobDef {
            species_id:        MOB_ZOMBIE, name: "minecraft:zombie", max_health: 20.0,
            width:             0.6, height: 1.95, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.23, chase_speed: 0.35,
            attack_dmg:        3.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 35.0,
            burns_in_daylight: true, breaks_doors: true, baby_chance: 0.05, xp_drop: 5,
        },
        MOB_HUSK => MobDef {
            species_id:        MOB_HUSK, name: "minecraft:husk", max_health: 20.0,
            width:             0.6, height: 1.95, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.23, chase_speed: 0.35,
            attack_dmg:        2.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 35.0,
            burns_in_daylight: false, breaks_doors: true, baby_chance: 0.05,
            on_hit_effect:     player::EFFECT_HUNGER, on_hit_effect_amp: 0, on_hit_effect_ticks: 280,
            xp_drop:           5,
        },
        MOB_ZOMBIE_VILLAGER => MobDef {
            species_id:        MOB_ZOMBIE_VILLAGER, name: "minecraft:zombie_villager", max_health: 20.0,
            width:             0.6, height: 1.95, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.23, chase_speed: 0.35,
            attack_dmg:        3.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 35.0,
            burns_in_daylight: true, breaks_doors: true, baby_chance: 0.05, xp_drop: 5,
        },
        MOB_DROWNED => MobDef {
            species_id:        MOB_DROWNED, name: "minecraft:drowned", max_health: 20.0,
            width:             0.6, height: 1.95, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.23, chase_speed: 0.35,
            attack_dmg:        3.0, attack_range_sq: 225.0, attack_cooldown: 40, follow_range: 35.0,
            has_ranged:        true, ranged_proj_kind: RANGED_TRIDENT, ranged_warmup_ticks: 20,
            burns_in_daylight: false, breaks_doors: true, baby_chance: 0.05,
            movement_mode:     MOVE_SWIM, xp_drop: 5,
        },
        MOB_SKELETON => MobDef {
            species_id:        MOB_SKELETON, name: "minecraft:skeleton", max_health: 20.0,
            width:             0.6, height: 1.99, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.25, chase_speed: 0.35,
            attack_dmg:        2.0, attack_range_sq: 225.0, attack_cooldown: 40, follow_range: 16.0,
            has_ranged:        true, ranged_proj_kind: RANGED_ARROW, ranged_warmup_ticks: 20,
            burns_in_daylight: true, xp_drop: 5,
        },
        MOB_STRAY => MobDef {
            species_id:        MOB_STRAY, name: "minecraft:stray", max_health: 20.0,
            width:             0.6, height: 1.99, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.25, chase_speed: 0.35,
            attack_dmg:        2.0, attack_range_sq: 225.0, attack_cooldown: 40, follow_range: 16.0,
            has_ranged:        true, ranged_proj_kind: RANGED_ARROW_SLOWNESS, ranged_warmup_ticks: 20,
            burns_in_daylight: true, xp_drop: 5,
        },
        MOB_BOGGED => MobDef {
            species_id:        MOB_BOGGED, name: "minecraft:bogged", max_health: 16.0,
            width:             0.6, height: 1.99, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.25, chase_speed: 0.35,
            attack_dmg:        2.0, attack_range_sq: 225.0, attack_cooldown: 40, follow_range: 16.0,
            has_ranged:        true, ranged_proj_kind: RANGED_ARROW_POISON, ranged_warmup_ticks: 20,
            burns_in_daylight: true, xp_drop: 5,
        },
        MOB_WITHER_SKELETON => MobDef {
            species_id:    MOB_WITHER_SKELETON, name: "minecraft:wither_skeleton", max_health: 20.0,
            width:         0.7, height: 2.4, eye_height: 2.1,
            hostile:       true, neutral: false, move_speed: 0.40, wander_speed: 0.25, chase_speed: 0.40,
            attack_dmg:    4.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            fire_immune:   true, burns_in_daylight: false,
            on_hit_effect: player::EFFECT_WITHER, on_hit_effect_amp: 0, on_hit_effect_ticks: 200,
            xp_drop:       5,
        },
        MOB_CREEPER => MobDef {
            species_id:    MOB_CREEPER, name: "minecraft:creeper", max_health: 20.0,
            width:         0.6, height: 1.7, eye_height: 1.445,
            hostile:       true, neutral: false, move_speed: 0.35, wander_speed: 0.20, chase_speed: 0.35,
            attack_dmg:    12.0, attack_range_sq: 4.0, attack_cooldown: 30, follow_range: 16.0,
            has_explosion: true, fuse_ticks: 30, explosion_power: 3.0, explosion_radius: 3.0,
            xp_drop:       5,
        },
        MOB_SPIDER => MobDef {
            species_id:          MOB_SPIDER, name: "minecraft:spider", max_health: 16.0,
            width:               1.4, height: 0.9, eye_height: 0.65,
            hostile:             true, neutral: false, move_speed: 0.45, wander_speed: 0.30, chase_speed: 0.45,
            attack_dmg:          2.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            aggressive_at_night: true, movement_mode: MOVE_CLIMB, xp_drop: 5,
        },
        MOB_CAVE_SPIDER => MobDef {
            species_id:    MOB_CAVE_SPIDER, name: "minecraft:cave_spider", max_health: 12.0,
            width:         0.7, height: 0.5, eye_height: 0.45,
            hostile:       true, neutral: false, move_speed: 0.45, wander_speed: 0.30, chase_speed: 0.45,
            attack_dmg:    2.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            movement_mode: MOVE_CLIMB,
            on_hit_effect: player::EFFECT_POISON, on_hit_effect_amp: 0, on_hit_effect_ticks: 140,
            xp_drop:       5,
        },
        MOB_ENDERMAN => MobDef {
            species_id:      MOB_ENDERMAN, name: "minecraft:enderman", max_health: 40.0,
            width:           0.6, height: 2.9, eye_height: 2.55,
            hostile:         false, neutral: true, move_speed: 0.45, wander_speed: 0.30, chase_speed: 0.45,
            attack_dmg:      4.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 64.0,
            water_sensitive: true, aggravated_by_gaze: true, xp_drop: 5,
        },
        MOB_SLIME => MobDef {
            species_id:     MOB_SLIME, name: "minecraft:slime", max_health: 16.0,
            width:          1.04, height: 1.04, eye_height: 0.7,
            hostile:        true, neutral: false, move_speed: 0.30, wander_speed: 0.20, chase_speed: 0.30,
            attack_dmg:     2.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            split_on_death: true, no_knockback: true, movement_mode: MOVE_HOP, default_size: 2, xp_drop: 4,
        },
        MOB_MAGMA_CUBE => MobDef {
            species_id:     MOB_MAGMA_CUBE, name: "minecraft:magma_cube", max_health: 16.0,
            width:          1.04, height: 1.04, eye_height: 0.7,
            hostile:        true, neutral: false, move_speed: 0.30, wander_speed: 0.20, chase_speed: 0.30,
            attack_dmg:     3.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            split_on_death: true, fire_immune: true, no_knockback: true, movement_mode: MOVE_HOP, default_size: 2, xp_drop: 4,
        },
        MOB_WITCH => MobDef {
            species_id: MOB_WITCH, name: "minecraft:witch", max_health: 26.0,
            width:      0.6, height: 1.95, eye_height: 1.62,
            hostile:    true, neutral: false, move_speed: 0.30, wander_speed: 0.20, chase_speed: 0.30,
            attack_dmg: 0.0, attack_range_sq: 225.0, attack_cooldown: 40, follow_range: 16.0,
            has_ranged: true, ranged_proj_kind: RANGED_SPLASH_POTION, ranged_warmup_ticks: 20,
            xp_drop:    5,
        },
        MOB_PHANTOM => MobDef {
            species_id:    MOB_PHANTOM, name: "minecraft:phantom", max_health: 20.0,
            width:         0.9, height: 0.5, eye_height: 0.175,
            hostile:       true, neutral: false, move_speed: 0.35, wander_speed: 0.18, chase_speed: 0.35,
            attack_dmg:    3.0, attack_range_sq: 9.0, attack_cooldown: 20, follow_range: 20.0,
            movement_mode: MOVE_FLY, xp_drop: 5,
        },
        MOB_BLAZE => MobDef {
            species_id:      MOB_BLAZE, name: "minecraft:blaze", max_health: 20.0,
            width:           0.6, height: 1.8, eye_height: 1.53,
            hostile:         true, neutral: false, move_speed: 0.30, wander_speed: 0.20, chase_speed: 0.30,
            attack_dmg:      3.0, attack_range_sq: 225.0, attack_cooldown: 20, follow_range: 16.0,
            has_ranged:      true, ranged_proj_kind: RANGED_SMALL_FIREBALL, ranged_warmup_ticks: 10,
            fireball_radius: 1.0, fireball_damage: 2.5, fire_immune: true, movement_mode: MOVE_FLY, xp_drop: 10,
        },
        MOB_GHAST => MobDef {
            species_id:      MOB_GHAST, name: "minecraft:ghast", max_health: 20.0,
            width:           4.0, height: 4.0, eye_height: 2.6,
            hostile:         true, neutral: false, move_speed: 0.15, wander_speed: 0.10, chase_speed: 0.15,
            attack_dmg:      3.0, attack_range_sq: 1600.0, attack_cooldown: 40, follow_range: 64.0,
            has_ranged:      true, ranged_proj_kind: RANGED_LARGE_FIREBALL, ranged_warmup_ticks: 40,
            fireball_radius: 3.0, fireball_damage: 6.0, fire_immune: true, movement_mode: MOVE_HOVER, xp_drop: 10,
        },
        MOB_PIGLIN => MobDef {
            species_id:             MOB_PIGLIN, name: "minecraft:piglin", max_health: 16.0,
            width:                  0.6, height: 1.95, eye_height: 1.74,
            hostile:                true, neutral: false, move_speed: 0.35, wander_speed: 0.20, chase_speed: 0.35,
            attack_dmg:             3.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            aggressive_unless_gold: true, xp_drop: 5,
        },
        MOB_IRON_GOLEM => MobDef {
            species_id:   MOB_IRON_GOLEM, name: "minecraft:iron_golem", max_health: 100.0,
            width:        1.4, height: 2.7, eye_height: 2.3,
            hostile:      false, neutral: true, move_speed: 0.40, wander_speed: 0.20, chase_speed: 0.40,
            attack_dmg:   6.0, attack_range_sq: 9.0, attack_cooldown: 20, follow_range: 16.0,
            throw_damage: 4.0, xp_drop: 0,
        },
        // Legacy extras preserved for backwards compatibility
        MOB_WOLF => MobDef {
            species_id: MOB_WOLF, name: "minecraft:wolf", max_health: 8.0,
            width:      0.6, height: 0.85, eye_height: 0.68,
            hostile:    false, neutral: true, move_speed: 0.30, wander_speed: 0.22, chase_speed: 0.30,
            attack_dmg: 4.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0, xp_drop: 2,
        },
        MOB_VILLAGER => MobDef {
            species_id: MOB_VILLAGER, name: "minecraft:villager", max_health: 20.0,
            width:      0.6, height: 1.95, eye_height: 1.62,
            hostile:    false, neutral: false, move_speed: 0.20, wander_speed: 0.16, chase_speed: 0.20,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 12.0, xp_drop: 0,
        },
        MOB_HORSE => MobDef {
            species_id: MOB_HORSE, name: "minecraft:horse", max_health: 22.0,
            width:      1.3965, height: 1.6, eye_height: 1.52,
            hostile:    false, neutral: false, move_speed: 0.24, wander_speed: 0.24, chase_speed: 0.24,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 12.0, xp_drop: 2,
        },
        MOB_BEE => MobDef {
            species_id:    MOB_BEE, name: "minecraft:bee", max_health: 10.0,
            width:         0.7, height: 0.6, eye_height: 0.3,
            hostile:       false, neutral: true, move_speed: 0.22, wander_speed: 0.22, chase_speed: 0.28,
            attack_dmg:    2.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            movement_mode: MOVE_FLY, xp_drop: 1,
        },
        _ => MobDef {
            species_id: MOB_COW, name: "minecraft:cow", max_health: 10.0,
            width:      0.9, height: 1.4, eye_height: 1.05,
            hostile:    false, neutral: false, move_speed: 0.20, wander_speed: 0.20, chase_speed: 0.20,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            food_item:  "minecraft:wheat", xp_drop: 2,
        },
    };
}

fn species_to_id(sp: MobSpecies) -> u8 {
    return match sp {
        Cow => MOB_COW,
        Pig => MOB_PIG,
        Sheep => MOB_SHEEP,
        Zombie => MOB_ZOMBIE,
        Skeleton => MOB_SKELETON,
        Creeper => MOB_CREEPER,
        Chicken => MOB_CHICKEN,
        Wolf => MOB_WOLF,
        Villager => MOB_VILLAGER,
        IronGolem => MOB_IRON_GOLEM,
        Horse => MOB_HORSE,
        Bee => MOB_BEE,
        Spider => MOB_SPIDER,
        Enderman => MOB_ENDERMAN,
        Slime => MOB_SLIME,
        Blaze => MOB_BLAZE,
        Ghast => MOB_GHAST,
        Piglin => MOB_PIGLIN,
        Husk => MOB_HUSK,
        ZombieVillager => MOB_ZOMBIE_VILLAGER,
        Drowned => MOB_DROWNED,
        Stray => MOB_STRAY,
        Bogged => MOB_BOGGED,
        WitherSkeleton => MOB_WITHER_SKELETON,
        CaveSpider => MOB_CAVE_SPIDER,
        MagmaCube => MOB_MAGMA_CUBE,
        Witch => MOB_WITCH,
        Phantom => MOB_PHANTOM,
    };
}

fn species_from_id(id: u8) -> MobSpecies {
    return match id {
        MOB_COW => MobSpecies.Cow,
        MOB_PIG => MobSpecies.Pig,
        MOB_SHEEP => MobSpecies.Sheep,
        MOB_ZOMBIE => MobSpecies.Zombie,
        MOB_SKELETON => MobSpecies.Skeleton,
        MOB_CREEPER => MobSpecies.Creeper,
        MOB_CHICKEN => MobSpecies.Chicken,
        MOB_WOLF => MobSpecies.Wolf,
        MOB_VILLAGER => MobSpecies.Villager,
        MOB_IRON_GOLEM => MobSpecies.IronGolem,
        MOB_HORSE => MobSpecies.Horse,
        MOB_BEE => MobSpecies.Bee,
        MOB_SPIDER => MobSpecies.Spider,
        MOB_ENDERMAN => MobSpecies.Enderman,
        MOB_SLIME => MobSpecies.Slime,
        MOB_BLAZE => MobSpecies.Blaze,
        MOB_GHAST => MobSpecies.Ghast,
        MOB_PIGLIN => MobSpecies.Piglin,
        MOB_HUSK => MobSpecies.Husk,
        MOB_ZOMBIE_VILLAGER => MobSpecies.ZombieVillager,
        MOB_DROWNED => MobSpecies.Drowned,
        MOB_STRAY => MobSpecies.Stray,
        MOB_BOGGED => MobSpecies.Bogged,
        MOB_WITHER_SKELETON => MobSpecies.WitherSkeleton,
        MOB_CAVE_SPIDER => MobSpecies.CaveSpider,
        MOB_MAGMA_CUBE => MobSpecies.MagmaCube,
        MOB_WITCH => MobSpecies.Witch,
        MOB_PHANTOM => MobSpecies.Phantom,
        _ => MobSpecies.Cow,
    };
}

fn species_from_name(name: const u8[:]) -> u8 {
    if name == "cow" || name == "minecraft:cow" { return MOB_COW; }
    if name == "pig" || name == "minecraft:pig" { return MOB_PIG; }
    if name == "sheep" || name == "minecraft:sheep" { return MOB_SHEEP; }
    if name == "chicken" || name == "minecraft:chicken" { return MOB_CHICKEN; }
    if name == "zombie" || name == "minecraft:zombie" { return MOB_ZOMBIE; }
    if name == "husk" || name == "minecraft:husk" { return MOB_HUSK; }
    if name == "zombie_villager" || name == "minecraft:zombie_villager" { return MOB_ZOMBIE_VILLAGER; }
    if name == "drowned" || name == "minecraft:drowned" { return MOB_DROWNED; }
    if name == "skeleton" || name == "minecraft:skeleton" { return MOB_SKELETON; }
    if name == "stray" || name == "minecraft:stray" { return MOB_STRAY; }
    if name == "bogged" || name == "minecraft:bogged" { return MOB_BOGGED; }
    if name == "wither_skeleton" || name == "minecraft:wither_skeleton" { return MOB_WITHER_SKELETON; }
    if name == "creeper" || name == "minecraft:creeper" { return MOB_CREEPER; }
    if name == "spider" || name == "minecraft:spider" { return MOB_SPIDER; }
    if name == "cave_spider" || name == "minecraft:cave_spider" { return MOB_CAVE_SPIDER; }
    if name == "enderman" || name == "minecraft:enderman" { return MOB_ENDERMAN; }
    if name == "slime" || name == "minecraft:slime" { return MOB_SLIME; }
    if name == "magma_cube" || name == "minecraft:magma_cube" { return MOB_MAGMA_CUBE; }
    if name == "witch" || name == "minecraft:witch" { return MOB_WITCH; }
    if name == "phantom" || name == "minecraft:phantom" { return MOB_PHANTOM; }
    if name == "blaze" || name == "minecraft:blaze" { return MOB_BLAZE; }
    if name == "ghast" || name == "minecraft:ghast" { return MOB_GHAST; }
    if name == "piglin" || name == "minecraft:piglin" { return MOB_PIGLIN; }
    if name == "iron_golem" || name == "minecraft:iron_golem" { return MOB_IRON_GOLEM; }
    if name == "wolf" || name == "minecraft:wolf" { return MOB_WOLF; }
    if name == "villager" || name == "minecraft:villager" { return MOB_VILLAGER; }
    if name == "horse" || name == "minecraft:horse" { return MOB_HORSE; }
    if name == "bee" || name == "minecraft:bee" { return MOB_BEE; }
    return MOB_COW;
}

fn kind_from_id(kind_id: u8) -> MobKind {
    return match kind_id {
        MOB_COW => MobKind.Cow,
        MOB_PIG => MobKind.Pig,
        MOB_SHEEP => MobKind.Sheep,
        MOB_ZOMBIE => MobKind.Zombie,
        MOB_SKELETON => MobKind.Skeleton,
        MOB_CREEPER => MobKind.Creeper,
        MOB_CHICKEN => MobKind.Chicken,
        MOB_WOLF => MobKind.Wolf,
        MOB_VILLAGER => MobKind.Villager,
        MOB_IRON_GOLEM => MobKind.IronGolem,
        MOB_HORSE => MobKind.Horse,
        MOB_BEE => MobKind.Bee,
        MOB_SPIDER => MobKind.Spider,
        MOB_ENDERMAN => MobKind.Enderman,
        MOB_SLIME => MobKind.Slime,
        MOB_BLAZE => MobKind.Blaze,
        MOB_GHAST => MobKind.Ghast,
        MOB_PIGLIN => MobKind.Piglin,
        MOB_HUSK => MobKind.Zombie,
        MOB_ZOMBIE_VILLAGER => MobKind.Zombie,
        MOB_DROWNED => MobKind.Zombie,
        MOB_STRAY => MobKind.Skeleton,
        MOB_BOGGED => MobKind.Skeleton,
        MOB_WITHER_SKELETON => MobKind.Skeleton,
        MOB_CAVE_SPIDER => MobKind.Spider,
        MOB_MAGMA_CUBE => MobKind.Slime,
        MOB_WITCH => MobKind.Villager,
        MOB_PHANTOM => MobKind.Blaze,
        _ => MobKind.Piglin,
    };
}

fn kind_to_id(k: MobKind) -> u8 {
    return match k {
        Cow => MOB_COW,
        Pig => MOB_PIG,
        Sheep => MOB_SHEEP,
        Zombie => MOB_ZOMBIE,
        Skeleton => MOB_SKELETON,
        Creeper => MOB_CREEPER,
        Chicken => MOB_CHICKEN,
        Wolf => MOB_WOLF,
        Villager => MOB_VILLAGER,
        IronGolem => MOB_IRON_GOLEM,
        Horse => MOB_HORSE,
        Bee => MOB_BEE,
        Spider => MOB_SPIDER,
        Enderman => MOB_ENDERMAN,
        Slime => MOB_SLIME,
        Blaze => MOB_BLAZE,
        Ghast => MOB_GHAST,
        Piglin => MOB_PIGLIN,
    };
}

fn mob_def(k: MobKind) -> MobDef {
    return def_by_id(kind_to_id(k));
}

fn def_for_species(sp: MobSpecies) -> MobDef {
    return def_by_id(species_to_id(sp));
}

fn def_by_name(name: const u8[:]) -> MobDef {
    return def_by_id(species_from_name(name));
}

fn mob_entity_def(m: MobEntity&) -> MobDef {
    return def_by_id(m.species);
}

// Effective eye height accounting for Slime/MagmaCube size and Baby scaling.
fn mob_eye_height(m: MobEntity&, def: MobDef) -> f64 {
    var h = def.eye_height;
    if m.species == MOB_SLIME || m.species == MOB_MAGMA_CUBE {
        let sz = if m.size > 0 { m.size as f64 } else { 1.0 };
        h = 0.7 * sz;
    }
    if m.baby { h *= 0.5; }
    return h;
}

fn mob_hitbox_size(m: MobEntity&, def: MobDef) -> f64, f64 {
    var w = def.width;
    var h = def.height;
    if m.species == MOB_SLIME || m.species == MOB_MAGMA_CUBE {
        let sz = if m.size > 0 { m.size as f64 } else { 1.0 };
        w = 0.52 * sz;
        h = 0.52 * sz;
    }
    if m.baby {
        w *= 0.5;
        h *= 0.5;
    }
    return w, h;
}

// --- Queue Management & Sound Emission ---

fn clear_queues(s: Store&) {
    s.pending_projectiles.clear();
    s.pending_explosions.clear();
    s.pending_sounds.clear();
    s.pending_hit_effects.clear();
    s.pending_door_breaks.clear();
    s.pending_throws.clear();
}

fn push_sound(s: Store&, m: MobEntity&, def: MobDef, skind: sound::SoundKind, vol: f32, pitch: f32) {
    let sid = sound::sound_for_kind(def.name, skind);
    if sid.len == 0 { return; }
    if s.pending_sounds.len >= MAX_QUEUE_LEN { s.pending_sounds.clear(); }
    let eff_pitch = if m.baby { pitch * 1.5 } else { pitch };
    s.pending_sounds.push(sound::make_emit(m.entity_id, skind, sid, def.name, vol, eff_pitch, m.x, m.y, m.z));
}

// --- Spawning & Lookup ---

fn spawn_with_options(s: Store&, species_id: u8, x: f64, y: f64, z: f64, size: u8, is_baby: bool) -> i32 {
    let def = def_by_id(species_id);
    let id = s.next_id;
    s.next_id++;
    let eff_size = if size > 0 { size } else if def.default_size > 0 { def.default_size } else { 1 };
    var hp = def.max_health;
    if (species_id == MOB_SLIME || species_id == MOB_MAGMA_CUBE) && eff_size > 0 {
        hp = (eff_size as f32) * eff_size * 4.0;
        if hp > 16.0 { hp = 16.0; }
    }
    let fresh = MobEntity {
        entity_id:  id,
        kind:       kind_from_id(species_id),
        species:    species_id,
        size:       eff_size,
        x:          x,
        y:          y,
        z:          z,
        health:     hp,
        max_health: hp,
        baby:       is_baby,
    };
    // Recycle settled dead/despawned slots (>= 2 ticks after death & net removal) to bound stack growth.
    for i in s.mobs.len {
        if !s.mobs[i].alive && (!s.mobs[i].spawned_net || s.mobs[i].despawn_notified) && s.mobs[i].dead_ticks >= 2 {
            s.mobs[i] = fresh;
            return id;
        }
    }
    s.mobs.push(fresh);
    return id;
}

fn spawn_by_id(s: Store&, kind_id: u8, x: f64, y: f64, z: f64) -> i32 {
    return spawn_with_options(s, kind_id, x, y, z, 0, false);
}

fn spawn_species(s: Store&, sp: MobSpecies, x: f64, y: f64, z: f64) -> i32 {
    return spawn_by_id(s, species_to_id(sp), x, y, z);
}

fn spawn_by_name(s: Store&, name: const u8[:], x: f64, y: f64, z: f64) -> i32 {
    return spawn_by_id(s, species_from_name(name), x, y, z);
}

fn spawn_natural(s: Store&, species_id: u8, x: f64, y: f64, z: f64, r: rng&) -> i32 {
    let def = def_by_id(species_id);
    let is_baby = def.baby_chance > 0.0 && (r.rand_f32() < def.baby_chance);
    return spawn_with_options(s, species_id, x, y, z, 0, is_baby);
}

fn spawn(s: Store&, k: MobKind, x: f64, y: f64, z: f64) -> i32 {
    return spawn_by_id(s, kind_to_id(k), x, y, z);
}

fn find_by_entity_id(s: Store&, eid: i32) -> i64 {
    for i in s.mobs.len {
        if s.mobs[i].alive && s.mobs[i].entity_id == eid {
            return i;
        }
    }
    return -1;
}

fn alive_count(s: Store&) -> i64 {
    var c: i64 = 0;
    for m in s.mobs {
        if m.alive { c++; }
    }
    return c;
}

// --- Damage, Knockback, Retaliation, Panic & Split-on-Death ---

fn damage_mob_by_attacker(s: Store&, mob_idx: i64, attacker_id: i32, dmg: f32, kb_x: f64, kb_z: f64) -> i32, bool, bool {
    if mob_idx < 0 || mob_idx >= s.mobs.len || !s.mobs[mob_idx].alive { return 0, false, false; }
    if s.mobs[mob_idx].invuln_ticks > 0 { return 0, false, false; }
    let def = def_by_id(s.mobs[mob_idx].species);
    s.mobs[mob_idx].invuln_ticks = 10;
    s.mobs[mob_idx].hurt_ticks = 10;
    if attacker_id >= 0 {
        s.mobs[mob_idx].hurt_by_entity_id = attacker_id;
        s.mobs[mob_idx].hurt_by_tick = s.mobs[mob_idx].ai_tick;
    }
    if !def.no_knockback {
        s.mobs[mob_idx].kb_vx += kb_x;
        s.mobs[mob_idx].kb_vz += kb_z;
        s.mobs[mob_idx].kb_vy = 0.36;
        s.mobs[mob_idx].vx += kb_x;
        s.mobs[mob_idx].vz += kb_z;
    }
    let xp = damage_mob(s, mob_idx, dmg);
    let killed = !s.mobs[mob_idx].alive;
    return xp, true, killed;
}

fn damage_mob_with_kb(s: Store&, mob_idx: i64, dmg: f32, kb_x: f64, kb_z: f64) -> i32, bool, bool {
    return damage_mob_by_attacker(s, mob_idx, -1, dmg, kb_x, kb_z);
}

// Apply damage to a mob; triggers passive panic, neutral retaliation, hurt/death sounds, and Slime/MagmaCube split.
fn damage_mob(s: Store&, mob_idx: i64, dmg: f32) -> i32 {
    if mob_idx < 0 || mob_idx >= s.mobs.len || !s.mobs[mob_idx].alive { return 0; }
    let sp = s.mobs[mob_idx].species;
    let def = def_by_id(sp);
    s.mobs[mob_idx].health -= dmg;
    s.mobs[mob_idx].hurt_ticks = 10;
    if !def.hostile && !def.neutral {
        s.mobs[mob_idx].panic_ticks = PANIC_DURATION_TICKS;
        s.mobs[mob_idx].ai_state = AIState.Flee;
    } else if def.neutral || def.aggressive_at_night || def.aggressive_unless_gold || def.aggravated_by_gaze {
        s.mobs[mob_idx].provoked = true;
        if s.mobs[mob_idx].hurt_by_entity_id >= 0 {
            s.mobs[mob_idx].target_entity_id = s.mobs[mob_idx].hurt_by_entity_id;
        }
    }
    if s.mobs[mob_idx].health <= 0.0 {
        s.mobs[mob_idx].health = 0.0;
        s.mobs[mob_idx].alive = false;
        s.mobs[mob_idx].despawn = true;
        push_sound(s, s.mobs[mob_idx], def, sound::SoundKind.Death, 1.0, 1.0);
        if def.split_on_death && s.mobs[mob_idx].size > 1 {
            let child_sz = s.mobs[mob_idx].size / 2;
            let cx = s.mobs[mob_idx].x;
            let cy = s.mobs[mob_idx].y;
            let cz = s.mobs[mob_idx].z;
            for k in 2 {
                let _ = spawn_with_options(s, sp, cx + k * 0.5, cy, cz, child_sz, false);
            }
        }
        return def.xp_drop;
    }
    push_sound(s, s.mobs[mob_idx], def, sound::SoundKind.Hurt, 1.0, 1.0);
    return 0;
}

// --- Rotation, Line-of-Sight & Collision Primitives (mirrors ai/movement/movement.go) ---

fn wrap_degrees(d: f64) -> f64 {
    var a = d;
    while a > 180.0 { a -= 360.0; }
    while a <= -180.0 { a += 360.0; }
    return a;
}

fn approach_angle(cur: f64, target: f64, max_step: f64) -> f64 {
    var d = wrap_degrees(target - cur);
    if d > max_step { d = max_step; }
    else if d < -max_step { d = -max_step; }
    return wrap_degrees(cur + d);
}

fn clamp_head_to_body(m: MobEntity&) {
    var diff = wrap_degrees((m.head_yaw as f64) - m.yaw);
    if diff > MAX_HEAD_BODY_YAW { diff = MAX_HEAD_BODY_YAW; }
    else if diff < -MAX_HEAD_BODY_YAW { diff = -MAX_HEAD_BODY_YAW; }
    m.head_yaw = wrap_degrees(m.yaw + diff) as f32;
}

fn set_body_yaw(m: MobEntity&, yaw: f64) {
    m.yaw = wrap_degrees(yaw) as f32;
    clamp_head_to_body(m);
}

fn look_at(m: MobEntity&, def: MobDef, tx: f64, ty: f64, tz: f64, turn_body: bool) {
    let dx = tx - m.x;
    let dz = tz - m.z;
    let yaw = atan2(-dx, dz) * RAD_TO_DEG;
    let dy = ty - (m.y + mob_eye_height(m, def));
    let pitch = -atan2(dy, sqrt(dx * dx + dz * dz)) * RAD_TO_DEG;
    m.head_yaw = approach_angle(m.head_yaw, yaw, MAX_HEAD_YAW_TURN) as f32;
    m.head_pitch = approach_angle(m.head_pitch, pitch, MAX_HEAD_PITCH_TURN) as f32;
    if turn_body {
        set_body_yaw(m, m.head_yaw);
    } else {
        clamp_head_to_body(m);
    }
}

fn solid_at_footprint(w: world::World&, x: f64, by: i32, z: f64, half_w: f64) -> bool {
    let min_x = floor(x - half_w) as i32;
    let max_x = floor(x + half_w) as i32;
    let min_z = floor(z - half_w) as i32;
    let max_z = floor(z + half_w) as i32;
    var bx = min_x;
    while bx <= max_x {
        var bz = min_z;
        while bz <= max_z {
            if blocks::is_solid(world::get_block(w, bx, by, bz)) {
                return true;
            }
            bz++;
        }
        bx++;
    }
    return false;
}

fn has_line_of_sight(w: world::World&, x0: f64, y0: f64, z0: f64, x1: f64, y1: f64, z1: f64) -> bool {
    let dx = x1 - x0;
    let dy = y1 - y0;
    let dz = z1 - z0;
    let dist = sqrt(dx * dx + dy * dy + dz * dz);
    if dist < 0.001 { return true; }
    var steps = ceil(dist * 2.0) as i32;
    if steps > 200 { steps = 200; }
    for i in 1..steps + 1 {
        let t = (i as f64) / steps;
        let bx = floor(x0 + dx * t) as i32;
        let by = floor(y0 + dy * t) as i32;
        let bz = floor(z0 + dz * t) as i32;
        if blocks::is_solid(world::get_block(w, bx, by, bz)) {
            return false;
        }
    }
    return true;
}

fn jump_mob(m: MobEntity&) {
    if m.on_ground && m.jump_cooldown == 0 {
        m.vy = 0.42;
        m.on_ground = false;
        m.jump_cooldown = 6;
    }
}

// --- Always-On Systems (mirrors internal/mobs/ai/systems/systems.go) ---

fn knockback_system(m: MobEntity&, w: world::World&) {
    if m.kb_vy != 0.0 {
        if m.on_ground {
            let next_vy = m.vy * 0.5 + m.kb_vy;
            m.vy = if next_vy < 0.4 { next_vy } else { 0.4 };
            m.on_ground = false;
        } else {
            let next_vy = m.vy + m.kb_vy * 0.5;
            m.vy = if next_vy < 0.4 { next_vy } else { 0.4 };
        }
        m.kb_vy = 0.0;
    }
    if abs(m.kb_vx) > 0.005 || abs(m.kb_vz) > 0.005 {
        let nx = m.x + m.kb_vx * 0.45;
        let nz = m.z + m.kb_vz * 0.45;
        let fy = floor(m.y) as i32;
        if !solid_at_footprint(w, nx, fy, m.z, MOB_HALF_WIDTH) && !solid_at_footprint(w, nx, fy + 1, m.z, MOB_HALF_WIDTH) {
            m.x = nx;
        } else {
            m.kb_vx = 0.0;
        }
        if !solid_at_footprint(w, m.x, fy, nz, MOB_HALF_WIDTH) && !solid_at_footprint(w, m.x, fy + 1, nz, MOB_HALF_WIDTH) {
            m.z = nz;
        } else {
            m.kb_vz = 0.0;
        }
        m.kb_vx *= 0.55;
        m.kb_vz *= 0.55;
        m.vx = m.kb_vx;
        m.vz = m.kb_vz;
        if abs(m.kb_vx) <= 0.005 { m.kb_vx = 0.0; m.vx = 0.0; }
        if abs(m.kb_vz) <= 0.005 { m.kb_vz = 0.0; m.vz = 0.0; }
    } else {
        m.vx = 0.0;
        m.vz = 0.0;
    }
}

fn apply_gravity(m: MobEntity&, def: MobDef, w: world::World&) {
    if def.movement_mode == MOVE_FLY {
        // Flying mobs (Phantom/Blaze) control vertical position directly without gravity.
        let sy = world::surface_y(w, floor(m.x) as i32, floor(m.z) as i32) + 1;
        let min_alt = (sy as f64) + 1.5;
        if m.y < min_alt {
            m.y += 0.08;
        }
        m.vy = 0.0;
        m.on_ground = false;
        return;
    }

    let fx = floor(m.x) as i32;
    let fy = floor(m.y) as i32;
    let fz = floor(m.z) as i32;
    let in_water = world::get_block(w, fx, fy, fz) == blocks::WATER
        || world::get_block(w, fx, floor(m.y + 0.4) as i32, fz) == blocks::WATER;

    if in_water {
        m.vy *= 0.8;
        if def.movement_mode == MOVE_SWIM {
            m.vy -= 0.005;
        } else {
            m.vy -= 0.015;
        }
        if m.vy < -0.08 { m.vy = -0.08; }
        let next_y = m.y + m.vy;
        if m.vy <= 0.0 {
            let check_y = floor(next_y) as i32;
            let blk = world::get_block(w, fx, check_y, fz);
            if blocks::is_solid(blk) && blk != blocks::WATER {
                m.y = check_y + 1;
                m.vy = 0.0;
                m.on_ground = true;
                return;
            }
        }
        m.y = next_y;
        m.on_ground = false;
        return;
    }

    if def.movement_mode == MOVE_HOVER {
        // Ghast gently hovers above terrain with reduced vertical drift.
        let sy = world::surface_y(w, fx, fz) + 1;
        let desired_y = (sy as f64) + 4.0;
        if m.y < desired_y { m.vy += 0.02; } else { m.vy -= 0.02; }
        if m.vy > 0.08 { m.vy = 0.08; }
        if m.vy < -0.08 { m.vy = -0.08; }
        m.y += m.vy;
        m.on_ground = false;
        return;
    }

    let prev_y = m.y;
    m.y += m.vy;
    m.vy -= 0.08;

    let new_head_y = (floor(m.y) as i32) + 1;
    if m.vy > 0.0 && new_head_y > fy + 1 && solid_at_footprint(w, m.x, new_head_y, m.z, MOB_HALF_WIDTH) {
        m.vy = 0.0;
        m.y = prev_y;
    }

    if m.vy <= 0.0 {
        var start_y = floor(prev_y) as i32;
        let end_y = floor(m.y) as i32;
        if end_y > start_y { start_y = end_y; }
        var check_y = start_y;
        while check_y >= end_y {
            if solid_at_footprint(w, m.x, check_y, m.z, MOB_HALF_WIDTH) {
                m.y = check_y + 1;
                m.vy = 0.0;
                m.on_ground = true;
                return;
            }
            check_y--;
        }
        let below_y = end_y - 1;
        if m.y <= end_y + 0.0001 && solid_at_footprint(w, m.x, below_y, m.z, MOB_HALF_WIDTH) {
            m.y = below_y + 1;
            m.vy = 0.0;
            m.on_ground = true;
            return;
        }
    }

    if m.y < chunk::MIN_Y {
        m.y = chunk::MIN_Y;
        m.vy = 0.0;
        m.on_ground = true;
    }
    if m.vy != 0.0 {
        m.on_ground = false;
    }
}

fn is_sky_exposed(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    let bx = floor(x) as i32;
    let bz = floor(z) as i32;
    let sy = world::surface_y(w, bx, bz);
    return y >= sy;
}

fn sunburn_system(s: Store&, idx: i64, def: MobDef, w: world::World&, is_day: bool) -> bool {
    if !def.burns_in_daylight || def.fire_immune || !is_day { return false; }
    let fx = floor(s.mobs[idx].x) as i32;
    let fy = floor(s.mobs[idx].y) as i32;
    let fz = floor(s.mobs[idx].z) as i32;
    if world::get_block(w, fx, fy, fz) == blocks::WATER { return false; }
    if !is_sky_exposed(w, s.mobs[idx].x, s.mobs[idx].y, s.mobs[idx].z) { return false; }

    if s.mobs[idx].fire_ticks < 60 { s.mobs[idx].fire_ticks = 60; }
    s.mobs[idx].burn_tick++;
    if s.mobs[idx].burn_tick >= 20 {
        s.mobs[idx].burn_tick = 0;
        s.mobs[idx].health -= 1.0;
        s.mobs[idx].hurt_ticks = 10;
        if s.mobs[idx].health <= 0.0 {
            s.mobs[idx].health = 0.0;
            s.mobs[idx].alive = false;
            s.mobs[idx].despawn = true;
            push_sound(s, s.mobs[idx], def, sound::SoundKind.Death, 1.0, 1.0);
            return true;
        }
        push_sound(s, s.mobs[idx], def, sound::SoundKind.Hurt, 1.0, 1.0);
    }
    return false;
}

fn water_damage_system(s: Store&, idx: i64, def: MobDef, w: world::World&) -> bool {
    if !def.water_sensitive { return false; }
    let fx = floor(s.mobs[idx].x) as i32;
    let fy = floor(s.mobs[idx].y) as i32;
    let fz = floor(s.mobs[idx].z) as i32;
    if world::get_block(w, fx, fy, fz) != blocks::WATER && world::get_block(w, fx, fy + 1, fz) != blocks::WATER {
        s.mobs[idx].water_dmg_tick = 0;
        return false;
    }
    s.mobs[idx].water_dmg_tick++;
    if s.mobs[idx].water_dmg_tick >= 20 {
        s.mobs[idx].water_dmg_tick = 0;
        s.mobs[idx].health -= 1.0;
        s.mobs[idx].hurt_ticks = 10;
        if s.mobs[idx].health <= 0.0 {
            s.mobs[idx].health = 0.0;
            s.mobs[idx].alive = false;
            s.mobs[idx].despawn = true;
            push_sound(s, s.mobs[idx], def, sound::SoundKind.Death, 1.0, 1.0);
            return true;
        }
        push_sound(s, s.mobs[idx], def, sound::SoundKind.Hurt, 1.0, 1.0);
    }
    return false;
}

// Vanilla natural despawn distances: >128 blocks immediate, >32 blocks random after 600 idle ticks.
fn despawn_system(m: MobEntity&, def: MobDef, pmgr: player::Manager&, r: rng&) -> bool {
    if !def.hostile || m.persistence_required { return false; }
    var has_online = false;
    var nearest_sq: f64 = 1.0e18;
    for p in pmgr.players {
        if !p.online { continue; }
        has_online = true;
        let dx = p.x - m.x;
        let dy = p.y - m.y;
        let dz = p.z - m.z;
        let sq = dx * dx + dy * dy + dz * dz;
        if sq < nearest_sq { nearest_sq = sq; }
    }
    if !has_online { return false; }

    let imm_sq = DESPAWN_IMMEDIATE_DIST * DESPAWN_IMMEDIATE_DIST;
    if nearest_sq > imm_sq {
        m.alive = false;
        m.despawn = true;
        return true;
    }

    let rand_sq = DESPAWN_RANDOM_DIST * DESPAWN_RANDOM_DIST;
    if nearest_sq <= rand_sq || m.target_entity_id >= 0 {
        m.no_player_ticks = 0;
        return false;
    }

    m.no_player_ticks++;
    if m.no_player_ticks >= DESPAWN_IDLE_TICKS && r.rand_int(800) == 0 {
        m.alive = false;
        m.despawn = true;
        return true;
    }
    return false;
}

// --- Step Horizontal, A* Navigation & Flee (mirrors ai/movement/movement.go) ---

fn step_horizontal(s: Store&, idx: i64, def: MobDef, w: world::World&, dx: f64, dz: f64, speed: f64, face: bool) {
    let dl = sqrt(dx * dx + dz * dz);
    if dl < 0.0001 { return; }

    var step = speed * SPEED_TO_BLOCKS_PER_TICK;
    if s.mobs[idx].baby { step *= 1.5; }

    if def.movement_mode == MOVE_FLY || def.movement_mode == MOVE_HOVER {
        s.mobs[idx].x += (dx / dl) * step;
        s.mobs[idx].z += (dz / dl) * step;
        if face {
            set_body_yaw(s.mobs[idx], atan2(-dx, dz) * RAD_TO_DEG);
        }
        return;
    }

    let fx = floor(s.mobs[idx].x) as i32;
    let fy = floor(s.mobs[idx].y) as i32;
    let fz = floor(s.mobs[idx].z) as i32;
    let in_water = world::get_block(w, fx, fy, fz) == blocks::WATER
        || world::get_block(w, fx, floor(s.mobs[idx].y + 0.4) as i32, fz) == blocks::WATER;
    if in_water && def.movement_mode != MOVE_SWIM {
        step *= 0.55;
    }

    let nx = s.mobs[idx].x + (dx / dl) * step;
    let nz = s.mobs[idx].z + (dz / dl) * step;
    if face {
        let target_yaw = atan2(-dx, dz) * RAD_TO_DEG;
        set_body_yaw(s.mobs[idx], approach_angle(s.mobs[idx].yaw, target_yaw, 30.0));
    }

    let base_y = floor(s.mobs[idx].y) as i32;
    if def.movement_mode == MOVE_CLIMB {
        if solid_at_footprint(w, nx, base_y, nz, MOB_HALF_WIDTH) || solid_at_footprint(w, nx, base_y + 1, nz, MOB_HALF_WIDTH) {
            if s.mobs[idx].jump_cooldown == 0 {
                s.mobs[idx].vy = 0.32;
                s.mobs[idx].on_ground = false;
            }
        }
    }

    // Once jumped >= 0.50 blocks above base_y, check clearance at base_y+1 to land on the ledge.
    let eff_y = if !s.mobs[idx].on_ground && (s.mobs[idx].y - base_y) >= 0.50 { base_y + 1 } else { base_y };

    let probe_x = floor(nx + copysign(MOB_HALF_WIDTH, dx)) as i32;
    let probe_z = floor(nz + copysign(MOB_HALF_WIDTH, dz)) as i32;
    let blocked_feet = solid_at_footprint(w, nx, eff_y, nz, MOB_HALF_WIDTH);
    let blocked_head = solid_at_footprint(w, nx, eff_y + 1, nz, MOB_HALF_WIDTH);

    if !blocked_feet && !blocked_head {
        if eff_y > base_y && solid_at_footprint(w, nx, base_y, nz, MOB_HALF_WIDTH) {
            s.mobs[idx].y = base_y + 1;
            s.mobs[idx].vy = 0.0;
            s.mobs[idx].on_ground = true;
        }
        s.mobs[idx].stuck_ticks = 0;
        s.mobs[idx].x = nx;
        s.mobs[idx].z = nz;
        if s.mobs[idx].on_ground && s.mobs[idx].step_sound_cd <= 0 {
            s.mobs[idx].step_sound_cd = 12;
            push_sound(s, s.mobs[idx], def, sound::SoundKind.Step, 0.15, 1.0);
        }
        return;
    }

    // Zombie-family door breaking on Hard difficulty (w.difficulty == 3).
    if blocked_feet && def.breaks_doors && w.difficulty >= 3 {
        let probe_blk = world::get_block(w, probe_x, base_y, probe_z);
        if pathfind::is_door_block(probe_blk) {
            world::set_block(w, probe_x, base_y, probe_z, blocks::AIR);
            if s.pending_door_breaks.len >= MAX_QUEUE_LEN { s.pending_door_breaks.clear(); }
            s.pending_door_breaks.push(QueuedDoorBreak { mob_id: s.mobs[idx].entity_id, x: probe_x, y: base_y, z: probe_z });
            push_sound(s, s.mobs[idx], def, sound::SoundKind.Attack, 1.0, 1.0);
            s.mobs[idx].stuck_ticks = 0;
            s.mobs[idx].x = nx;
            s.mobs[idx].z = nz;
            return;
        }
    }

    // Axis-independent wall sliding
    var slid = false;
    if abs(dx) > 0.0001 && !solid_at_footprint(w, nx, eff_y, s.mobs[idx].z, MOB_HALF_WIDTH) && !solid_at_footprint(w, nx, eff_y + 1, s.mobs[idx].z, MOB_HALF_WIDTH) {
        s.mobs[idx].x = nx;
        slid = true;
    }
    if abs(dz) > 0.0001 && !solid_at_footprint(w, s.mobs[idx].x, eff_y, nz, MOB_HALF_WIDTH) && !solid_at_footprint(w, s.mobs[idx].x, eff_y + 1, nz, MOB_HALF_WIDTH) {
        s.mobs[idx].z = nz;
        slid = true;
    }

    // 1-block step-up jump
    if blocked_feet {
        let can_step_up = !solid_at_footprint(w, nx, base_y + 1, nz, MOB_HALF_WIDTH)
            && !solid_at_footprint(w, nx, base_y + 2, nz, MOB_HALF_WIDTH)
            && !solid_at_footprint(w, s.mobs[idx].x, base_y + 2, s.mobs[idx].z, MOB_HALF_WIDTH);
        if can_step_up && s.mobs[idx].jump_cooldown == 0 && (s.mobs[idx].on_ground || in_water) {
            jump_mob(s.mobs[idx]);
            s.mobs[idx].stuck_ticks = 0;
            return;
        }
        if !s.mobs[idx].on_ground && s.mobs[idx].vy > 0.0 && can_step_up {
            return;
        }
    }

    if slid {
        s.mobs[idx].stuck_ticks = 0;
        return;
    }

    s.mobs[idx].stuck_ticks++;
    if s.mobs[idx].stuck_ticks >= 4 {
        set_body_yaw(s.mobs[idx], (s.mobs[idx].yaw as f64) + 90.0);
        s.mobs[idx].stuck_ticks = 0;
    }
}

fn path_goal_stale(m: MobEntity&, gx: i32, gz: i32) -> bool {
    if m.path.len == 0 || m.path_idx >= (m.path.len as i32) { return true; }
    let last = m.path[m.path.len - 1];
    return abs(last.x - gx) > 2 || abs(last.z - gz) > 2;
}

fn replan_path(m: MobEntity&, def: MobDef, w: world::World&, gx: i32, gy: i32, gz: i32) {
    let sx = floor(m.x) as i32;
    let sy = floor(m.y) as i32;
    let sz = floor(m.z) as i32;
    let prof = pathfind::nav_profile_for_species(def.name);
    let res = pathfind::find_path_with_profile(w, sx, sy, sz, gx, gy, gz, 256, prof);
    m.path.clear();
    m.path_idx = 0;
    if res.found && res.nodes.len > 0 {
        let cap = if res.nodes.len < 48 { res.nodes.len } else { 48 };
        for i in cap {
            m.path.push(res.nodes[i]);
        }
        // Advance past starting cell so mob heads immediately toward waypoint 1.
        if m.path.len > 1 { m.path_idx = 1; }
        m.path_tick = 20;
    } else {
        m.path_tick = 10;
    }
}

fn navigate_to(s: Store&, idx: i64, def: MobDef, w: world::World&, tx: f64, ty: f64, tz: f64, speed: f64) {
    if def.movement_mode == MOVE_FLY || def.movement_mode == MOVE_HOVER {
        // Flying/hovering mobs glide smoothly in 3D toward target altitude.
        let dy = (ty + 1.5) - s.mobs[idx].y;
        let vstep = if dy > 0.12 { 0.12 } else if dy < -0.12 { -0.12 } else { dy };
        s.mobs[idx].y += vstep;
        step_horizontal(s, idx, def, w, tx - s.mobs[idx].x, tz - s.mobs[idx].z, speed, true);
        return;
    }

    let gx = floor(tx) as i32;
    let gy = floor(ty) as i32;
    let gz = floor(tz) as i32;
    if path_goal_stale(s.mobs[idx], gx, gz) || s.mobs[idx].path_tick <= 0 {
        replan_path(s.mobs[idx], def, w, gx, gy, gz);
    }

    var dx = tx - s.mobs[idx].x;
    var dz = tz - s.mobs[idx].z;
    if s.mobs[idx].path_idx < (s.mobs[idx].path.len as i32) {
        let wp = s.mobs[idx].path[s.mobs[idx].path_idx];
        let wx = wp.x + 0.5;
        let wz = wp.z + 0.5;
        let wdx = wx - s.mobs[idx].x;
        let wdz = wz - s.mobs[idx].z;
        if wdx * wdx + wdz * wdz < 0.35 {
            s.mobs[idx].path_idx++;
            if s.mobs[idx].path_idx < (s.mobs[idx].path.len as i32) {
                let nwp = s.mobs[idx].path[s.mobs[idx].path_idx];
                dx = (nwp.x + 0.5) - s.mobs[idx].x;
                dz = (nwp.z + 0.5) - s.mobs[idx].z;
                if nwp.y > (floor(s.mobs[idx].y) as i32) { jump_mob(s.mobs[idx]); }
            }
        } else {
            dx = wdx;
            dz = wdz;
            if wp.y > (floor(s.mobs[idx].y) as i32) { jump_mob(s.mobs[idx]); }
        }
    }
    step_horizontal(s, idx, def, w, dx, dz, speed, true);
}

fn flee_from(s: Store&, idx: i64, def: MobDef, w: world::World&, fx: f64, fz: f64, speed: f64, r: rng&) {
    if s.mobs[idx].walk_ticks <= 0 || s.mobs[idx].stuck_ticks >= 2 {
        let base_yaw = atan2(-(s.mobs[idx].x - fx), s.mobs[idx].z - fz) * RAD_TO_DEG;
        let spread = if (s.mobs[idx].ai_tick - s.mobs[idx].hurt_by_tick) <= 15 { 120.0 } else { 270.0 };
        let jitter = (r.rand_flt() - 0.5) * spread;
        s.mobs[idx].walk_ticks = 15 + (r.rand_int(22) as i32);
        set_body_yaw(s.mobs[idx], base_yaw + jitter);
        s.mobs[idx].head_yaw = s.mobs[idx].yaw;
        s.mobs[idx].head_pitch = 0.0;
    }
    s.mobs[idx].walk_ticks--;
    let rad = s.mobs[idx].yaw * DEG_TO_RAD;
    step_horizontal(s, idx, def, w, -sin(rad), cos(rad), speed, true);
    s.mobs[idx].head_yaw = s.mobs[idx].yaw;
}

fn wander_step(s: Store&, idx: i64, def: MobDef, w: world::World&, r: rng&) {
    let walk_chance = if s.mobs[idx].baby && !def.hostile { 0.03 } else { 0.0125 };
    let walk_len: i32 = if s.mobs[idx].baby && !def.hostile { 40 } else { 80 };
    let walk_jitter = if s.mobs[idx].baby && !def.hostile { 80 } else { 160 };

    if s.mobs[idx].baby && !def.hostile && s.mobs[idx].on_ground && s.mobs[idx].jump_cooldown == 0 && r.rand_flt() < 0.01 {
        jump_mob(s.mobs[idx]);
    }
    if s.mobs[idx].walk_ticks <= 0 && r.rand_flt() < walk_chance {
        s.mobs[idx].walk_ticks = walk_len + (r.rand_int(walk_jitter) as i32);
        set_body_yaw(s.mobs[idx], r.rand_flt() * 360.0 - 180.0);
    }

    // Slime / Magma Cube hop rhythm
    if def.movement_mode == MOVE_HOP && s.mobs[idx].on_ground && s.mobs[idx].jump_cooldown == 0 {
        let jump_every: i32 = if s.mobs[idx].size >= 4 { 20 } else if s.mobs[idx].size == 3 { 14 } else if s.mobs[idx].size == 2 { 10 } else { 6 };
        if s.mobs[idx].hop_cd <= 0 {
            s.mobs[idx].hop_cd = jump_every;
            jump_mob(s.mobs[idx]);
        }
    }

    if s.mobs[idx].walk_ticks > 0 {
        let rad = s.mobs[idx].yaw * DEG_TO_RAD;
        let dx = -sin(rad);
        let dz = cos(rad);
        // WaterAvoidingRandomStrollGoal: avoid walking off >2-block cliffs or into water when dry.
        if def.movement_mode != MOVE_SWIM && def.movement_mode != MOVE_FLY && def.movement_mode != MOVE_HOVER {
            let ahead_x = floor(s.mobs[idx].x + dx * 0.8) as i32;
            let ahead_z = floor(s.mobs[idx].z + dz * 0.8) as i32;
            let fy = floor(s.mobs[idx].y) as i32;
            let in_water_now = world::get_block(w, floor(s.mobs[idx].x) as i32, fy, floor(s.mobs[idx].z) as i32) == blocks::WATER;
            let ahead_water = world::get_block(w, ahead_x, fy, ahead_z) == blocks::WATER
                || world::get_block(w, ahead_x, fy - 1, ahead_z) == blocks::WATER;
            let has_ground = blocks::is_solid(world::get_block(w, ahead_x, fy, ahead_z))
                || blocks::is_solid(world::get_block(w, ahead_x, fy - 1, ahead_z))
                || blocks::is_solid(world::get_block(w, ahead_x, fy - 2, ahead_z));
            if (!in_water_now && ahead_water) || (!in_water_now && !has_ground) {
                set_body_yaw(s.mobs[idx], (s.mobs[idx].yaw as f64) + 120.0 + r.rand_flt() * 120.0);
                s.mobs[idx].walk_ticks = 0;
                return;
            }
        }
        s.mobs[idx].walk_ticks--;
        s.mobs[idx].wander_dx = dx * def.wander_speed * SPEED_TO_BLOCKS_PER_TICK;
        s.mobs[idx].wander_dz = dz * def.wander_speed * SPEED_TO_BLOCKS_PER_TICK;
        step_horizontal(s, idx, def, w, dx, dz, def.wander_speed, true);
    }
}

// --- Target Acquisition Goals (TargetSelector) ---

fn is_valid_combat_target(p: player::Player&) -> bool {
    return p.online && p.alive && p.health > 0.0 && p.gamemode != 1 && p.gamemode != 3;
}

fn is_spider_bright_daylight(m: MobEntity&, def: MobDef, w: world::World&, is_day: bool) -> bool {
    if !def.aggressive_at_night || !is_day { return false; }
    return is_sky_exposed(w, m.x, m.y, m.z);
}

// Enderman gaze sensor: returns player index if a survival/adventure player is staring at the Enderman's head.
fn find_staring_player(m: MobEntity&, w: world::World&, pmgr: player::Manager&) -> i64 {
    var best_idx: i64 = -1;
    var best_dist = GAZE_MAX_DIST;
    let hx = m.x;
    let hy = m.y + 1.5;
    let hz = m.z;
    for i in pmgr.players.len {
        let p = pmgr.players[i];
        if !is_valid_combat_target(p) { continue; }
        let ex = p.x;
        let ey = p.y + 1.6;
        let ez = p.z;
        let dx = hx - ex;
        let dy = hy - ey;
        let dz = hz - ez;
        let dist = sqrt(dx * dx + dy * dy + dz * dz);
        if dist < 0.001 || dist > best_dist { continue; }
        let yaw_r = p.yaw * DEG_TO_RAD;
        let pitch_r = p.pitch * DEG_TO_RAD;
        let lx = -sin(yaw_r) * cos(pitch_r);
        let ly = -sin(pitch_r);
        let lz = cos(yaw_r) * cos(pitch_r);
        let dot = (dx * lx + dy * ly + dz * lz) / dist;
        if dot < GAZE_CONE_COS { continue; }
        if !has_line_of_sight(w, ex, ey, ez, hx, hy, hz) { continue; }
        best_idx = i;
        best_dist = dist;
    }
    return best_idx;
}

// TargetSelector pass: HurtByTargetGoal (prio 1), EndermanGazeGoal (prio 2), NearestAttackableTargetGoal (prio 2).
fn run_target_selector(m: MobEntity&, def: MobDef, w: world::World&, pmgr: player::Manager&, is_day: bool) -> i64 {
    let can_combat = def.attack_dmg > 0.0 || def.throw_damage > 0.0 || def.has_ranged || def.has_explosion;
    if !can_combat {
        m.target_entity_id = -1;
        return -1;
    }
    if def.hostile && w.difficulty == 0 {
        m.target_entity_id = -1;
        return -1;
    }

    // Priority 1: HurtByTargetGoal (retaliation within 100 ticks or neutral provocation)
    if m.hurt_by_entity_id >= 0 && (m.ai_tick - m.hurt_by_tick) <= HURT_BY_FORGET_TICKS {
        let pidx = player::find_by_entity_id(pmgr, m.hurt_by_entity_id);
        if pidx >= 0 && is_valid_combat_target(pmgr.players[pidx]) {
            m.target_entity_id = m.hurt_by_entity_id;
            return pidx;
        }
    }

    // Priority 2a: EndermanGazeGoal (brain anger memory + gaze sensor; expires cleanly after 600 ticks)
    if def.aggravated_by_gaze {
        if m.anger_target_id >= 0 {
            if m.ai_tick < m.anger_expire_tick {
                let pidx = player::find_by_entity_id(pmgr, m.anger_target_id);
                if pidx >= 0 && is_valid_combat_target(pmgr.players[pidx]) {
                    if find_staring_player(m, w, pmgr) == pidx {
                        m.anger_expire_tick = m.ai_tick + GAZE_ANGER_TICKS;
                    }
                    m.target_entity_id = m.anger_target_id;
                    return pidx;
                }
            }
            m.anger_target_id = -1;
            if (m.ai_tick - m.hurt_by_tick) > HURT_BY_FORGET_TICKS {
                m.target_entity_id = -1;
            }
        }
        let stare_idx = find_staring_player(m, w, pmgr);
        if stare_idx >= 0 {
            let eid = pmgr.players[stare_idx].entity_id;
            m.anger_target_id = eid;
            m.anger_expire_tick = m.ai_tick + GAZE_ANGER_TICKS;
            m.target_entity_id = eid;
            return stare_idx;
        }
        if !m.provoked {
            m.target_entity_id = -1;
            return -1;
        }
    }

    // Priority 2b: Neutral mob retaliation fallback when provoked without attacker ID (e.g. damage_mob)
    if def.neutral && !m.provoked {
        m.target_entity_id = -1;
        return -1;
    }

    // Priority 2c: NearestAttackableTargetGoal (with Spider daylight neutrality & Piglin gold neutrality)
    if def.hostile || (def.neutral && m.provoked) {
        if is_spider_bright_daylight(m, def, w, is_day) && !m.provoked {
            m.target_entity_id = -1;
            return -1;
        }

        // Keep existing valid target if still within follow_range + 4
        if m.target_entity_id >= 0 {
            let cur_idx = player::find_by_entity_id(pmgr, m.target_entity_id);
            if cur_idx >= 0 && is_valid_combat_target(pmgr.players[cur_idx]) {
                let keep_gold_ok = !def.aggressive_unless_gold || !player::wearing_gold(pmgr.players[cur_idx]) || m.provoked;
                let dx = pmgr.players[cur_idx].x - m.x;
                let dz = pmgr.players[cur_idx].z - m.z;
                let max_r = def.follow_range + 4.0;
                if keep_gold_ok && (dx * dx + dz * dz) <= max_r * max_r {
                    return cur_idx;
                }
            }
        }

        var best_idx:  i64 = -1;
        var best_dist: f64 = 1.0e18;
        let mx = m.x;
        let my = m.y + 1.0;
        let mz = m.z;
        for i in pmgr.players.len {
            if !is_valid_combat_target(pmgr.players[i]) { continue; }
            if def.aggressive_unless_gold && player::wearing_gold(pmgr.players[i]) && !m.provoked {
                continue;
            }
            var mod: f64 = 1.0;
            if pmgr.players[i].sneaking { mod *= 0.8; }
            if player::has_effect(pmgr.players[i], player::EFFECT_INVISIBILITY) { mod *= 0.07; }
            let dx = pmgr.players[i].x - mx;
            let dy = pmgr.players[i].y - my;
            let dz = pmgr.players[i].z - mz;
            let dist = sqrt(dx * dx + dy * dy + dz * dz);
            if dist > def.follow_range * mod { continue; }
            if !has_line_of_sight(w, mx, my, mz, pmgr.players[i].x, pmgr.players[i].y + 1.0, pmgr.players[i].z) {
                continue;
            }
            if dist < best_dist {
                best_dist = dist;
                best_idx = i;
            }
        }
        if best_idx >= 0 {
            m.target_entity_id = pmgr.players[best_idx].entity_id;
            return best_idx;
        }
    }

    m.target_entity_id = -1;
    return -1;
}

// Checks whether a player holds a food item matching def.food_item (for passive TemptGoal).
fn player_holds_food(p: player::Player&, food_name: const u8[:]) -> bool {
    if food_name.len == 0 { return false; }
    let held = player::held_item(p);
    if item::is_empty(held) { return false; }
    let nm = item::props(held.item_id).name;
    if nm == food_name { return true; }
    if nm != "minecraft:air" { return false; }
    // Fallback to canonical Java 26.3 item IDs only when item.goose has not registered the ID.
    if food_name == "minecraft:wheat" && held.item_id == item::ITEM_WHEAT { return true; }
    if food_name == "minecraft:carrot" && held.item_id == 1378 { return true; }
    if food_name == "minecraft:wheat_seeds" && held.item_id == 1065 { return true; }
    return false;
}

fn find_tempting_player(m: MobEntity&, def: MobDef, pmgr: player::Manager&) -> i64 {
    if def.food_item.len == 0 { return -1; }
    var best_idx: i64 = -1;
    var best_sq = TEMPT_RANGE_SQ;
    for i in pmgr.players.len {
        if !pmgr.players[i].online || !pmgr.players[i].alive { continue; }
        let dx = pmgr.players[i].x - m.x;
        let dz = pmgr.players[i].z - m.z;
        let sq = dx * dx + dz * dz;
        if sq <= best_sq && player_holds_food(pmgr.players[i], def.food_item) {
            best_sq = sq;
            best_idx = i;
        }
    }
    return best_idx;
}

// Queues a ranged projectile instead of dealing instant hitscan damage.
fn enqueue_ranged_shot(s: Store&, idx: i64, def: MobDef, target_p: player::Player&) {
    if s.pending_projectiles.len >= MAX_QUEUE_LEN { s.pending_projectiles.clear(); }
    let sx = s.mobs[idx].x;
    let sy = s.mobs[idx].y + mob_eye_height(s.mobs[idx], def);
    let sz = s.mobs[idx].z;
    let dx = target_p.x - sx;
    let dz = target_p.z - sz;
    let dist = sqrt(dx * dx + dz * dz);
    let dy = (target_p.y + 1.0) - sy;
    let yaw = atan2(-dx, dz) * RAD_TO_DEG;
    let arc_comp = if def.ranged_proj_kind == RANGED_SMALL_FIREBALL || def.ranged_proj_kind == RANGED_LARGE_FIREBALL { 0.0 } else { 0.18 * dist };
    let pitch = -atan2(dy + arc_comp, if dist > 0.001 { dist } else { 0.001 }) * RAD_TO_DEG;

    var dmg = if def.fireball_damage > 0.0 { def.fireball_damage as f64 } else { def.attack_dmg };
    if dmg <= 0.0 && def.ranged_proj_kind == RANGED_SPLASH_POTION { dmg = 2.0; }
    var eff_id:    u8  = player::EFFECT_NONE;
    var eff_amp:   u8  = 0;
    var eff_ticks: i32 = 0;
    if def.ranged_proj_kind == RANGED_ARROW_SLOWNESS {
        eff_id = player::EFFECT_SLOWNESS;
        eff_ticks = 140;
    } else if def.ranged_proj_kind == RANGED_ARROW_POISON {
        eff_id = player::EFFECT_POISON;
        eff_ticks = 100;
    } else if def.ranged_proj_kind == RANGED_SPLASH_POTION {
        eff_id = player::EFFECT_POISON;
        eff_ticks = 160;
    }

    s.pending_projectiles.push(QueuedProjectile {
        shooter_id:   s.mobs[idx].entity_id,
        target_id:    target_p.entity_id,
        ranged_kind:  def.ranged_proj_kind,
        x:            sx,
        y:            sy,
        z:            sz,
        yaw:          yaw,
        pitch:        pitch,
        damage:       dmg,
        blast_power:  def.fireball_radius as f32,
        effect_id:    eff_id,
        effect_amp:   eff_amp,
        effect_ticks: eff_ticks,
    });
    push_sound(s, s.mobs[idx], def, sound::SoundKind.Shoot, 1.0, 1.0);
    set_body_yaw(s.mobs[idx], yaw);
}

// BodyRotationSystem (mirrors vanilla BodyRotationControl / systems.go:392).
fn body_rotation_system(m: MobEntity&) {
    let look_active = (m.active_flags & FLAG_LOOK) != 0;
    if m.walk_ticks > 0 {
        m.head_still_ticks = 0;
        if !look_active {
            m.head_yaw = approach_angle(m.head_yaw, m.yaw, MAX_HEAD_YAW_TURN) as f32;
            m.head_pitch = approach_angle(m.head_pitch, 0.0, MAX_HEAD_PITCH_TURN) as f32;
        }
        return;
    }
    m.head_still_ticks++;
    if m.head_still_ticks > BODY_FOLLOW_DELAY {
        let diff = wrap_degrees((m.head_yaw as f64) - m.yaw);
        var step = diff * 0.167;
        if step > 0.0 && step < 1.0 { step = 1.0; }
        else if step < 0.0 && step > -1.0 { step = -1.0; }
        m.yaw = wrap_degrees(m.yaw + step) as f32;
    }
    clamp_head_to_body(m);
    if !look_active {
        m.head_yaw = approach_angle(m.head_yaw, m.yaw, MAX_HEAD_YAW_TURN) as f32;
        m.head_pitch = approach_angle(m.head_pitch, 0.0, MAX_HEAD_PITCH_TURN) as f32;
    }
}

// --- GoalSelector + Brain Orchestration for a Single Mob Tick ---

fn tick_single_mob(s: Store&, idx: i64, w: world::World&, pmgr: player::Manager&, r: rng&, is_day: bool) {
    let def = def_by_id(s.mobs[idx].species);

    // 1. Advance per-mob timers
    s.mobs[idx].ai_tick++;
    if s.mobs[idx].attack_cooldown > 0 { s.mobs[idx].attack_cooldown--; }
    if s.mobs[idx].panic_ticks > 0 { s.mobs[idx].panic_ticks--; }
    if s.mobs[idx].invuln_ticks > 0 { s.mobs[idx].invuln_ticks--; }
    if s.mobs[idx].hurt_ticks > 0 { s.mobs[idx].hurt_ticks--; }
    if s.mobs[idx].jump_cooldown > 0 { s.mobs[idx].jump_cooldown--; }
    if s.mobs[idx].hop_cd > 0 { s.mobs[idx].hop_cd--; }
    if s.mobs[idx].path_tick > 0 { s.mobs[idx].path_tick--; }
    if s.mobs[idx].fire_ticks > 0 { s.mobs[idx].fire_ticks--; }
    if s.mobs[idx].step_sound_cd > 0 { s.mobs[idx].step_sound_cd--; }

    // 2. Always-on systems (Knockback, Gravity/Water/Fly/Hover, Sunburn, WaterDamage, Despawn)
    knockback_system(s.mobs[idx], w);
    apply_gravity(s.mobs[idx], def, w);
    if sunburn_system(s, idx, def, w, is_day) { return; }
    if water_damage_system(s, idx, def, w) { return; }
    if despawn_system(s.mobs[idx], def, pmgr, r) { return; }

    // 3. Sensors: refresh nearest player memory
    var nearest_pidx: i64 = -1;
    var nearest_sq:   f64 = 1.0e18;
    for pi in pmgr.players.len {
        if !pmgr.players[pi].online || !pmgr.players[pi].alive { continue; }
        let dx = pmgr.players[pi].x - s.mobs[idx].x;
        let dy = pmgr.players[pi].y - s.mobs[idx].y;
        let dz = pmgr.players[pi].z - s.mobs[idx].z;
        let sq = dx * dx + dy * dy + dz * dz;
        if sq < nearest_sq {
            nearest_sq = sq;
            nearest_pidx = pi;
        }
    }
    s.mobs[idx].nearest_player_id = if nearest_pidx >= 0 { pmgr.players[nearest_pidx].entity_id } else { -1 };

    // 4. Target Selector
    let target_idx = run_target_selector(s.mobs[idx], def, w, pmgr, is_day);

    // 5. Goal Selector (priority order with mutually exclusive FLAG_MOVE / FLAG_LOOK / FLAG_JUMP)
    s.mobs[idx].active_flags = 0;

    // Goal Priority 0: FloatGoal (FLAG_JUMP, non-aquatic mobs keep head above water)
    if def.movement_mode != MOVE_SWIM && def.movement_mode != MOVE_FLY && def.movement_mode != MOVE_HOVER {
        let sub_off = if mob_eye_height(s.mobs[idx], def) < 0.9 { 0.42 } else { 0.55 };
        let fx = floor(s.mobs[idx].x) as i32;
        let fz = floor(s.mobs[idx].z) as i32;
        if world::get_block(w, fx, floor(s.mobs[idx].y + sub_off) as i32, fz) == blocks::WATER {
            s.mobs[idx].active_flags |= FLAG_JUMP;
            if s.mobs[idx].vy < 0.04 {
                s.mobs[idx].vy += 0.035;
                if s.mobs[idx].vy > 0.04 { s.mobs[idx].vy = 0.04; }
            }
            s.mobs[idx].on_ground = false;
        }
    }

    // Goal Priority 1: PanicGoal (passives when hurt or burning; FLAG_MOVE | FLAG_LOOK)
    if !def.hostile && !def.neutral && def.throw_damage == 0.0 {
        let panicking = s.mobs[idx].panic_ticks > 0 || s.mobs[idx].fire_ticks > 0;
        if panicking {
            s.mobs[idx].active_flags |= FLAG_MOVE | FLAG_LOOK;
            s.mobs[idx].ai_state = AIState.Flee;
            var fx = s.mobs[idx].x - sin(s.mobs[idx].yaw * DEG_TO_RAD);
            var fz = s.mobs[idx].z + cos(s.mobs[idx].yaw * DEG_TO_RAD);
            if s.mobs[idx].hurt_by_entity_id >= 0 {
                let aidx = player::find_by_entity_id(pmgr, s.mobs[idx].hurt_by_entity_id);
                if aidx >= 0 {
                    fx = pmgr.players[aidx].x;
                    fz = pmgr.players[aidx].z;
                }
            }
            flee_from(s, idx, def, w, fx, fz, def.wander_speed * PANIC_SPEED_MUL, r);
        }
    }

    // Goal Priority 2: SwellGoal (Creeper fuse & detonation trigger; FLAG_MOVE | FLAG_LOOK)
    if def.has_explosion {
        var swelling = false;
        if (s.mobs[idx].active_flags & FLAG_MOVE) == 0 && target_idx >= 0 {
            let tx = pmgr.players[target_idx].x;
            let ty = pmgr.players[target_idx].y;
            let tz = pmgr.players[target_idx].z;
            let dx = tx - s.mobs[idx].x;
            let dy = ty - s.mobs[idx].y;
            let dz = tz - s.mobs[idx].z;
            let d3_sq = dx * dx + dy * dy + dz * dz;
            let los = has_line_of_sight(w, s.mobs[idx].x, s.mobs[idx].y + 1.0, s.mobs[idx].z, tx, ty + 1.0, tz);
            let armed_now = s.mobs[idx].fuse_progress > 0;
            let start_swell = !armed_now && sqrt(dx * dx + dz * dz) <= 3.0 && abs(dy) <= 3.0 && los;
            let keep_swell = armed_now && d3_sq <= 49.0;

            if start_swell || keep_swell {
                s.mobs[idx].active_flags |= FLAG_MOVE | FLAG_LOOK;
                look_at(s.mobs[idx], def, tx, ty + PLAYER_EYE_HEIGHT, tz, true);
                if !armed_now {
                    push_sound(s, s.mobs[idx], def, sound::SoundKind.Fuse, 1.0, 1.0);
                }
                if los && d3_sq <= 49.0 {
                    swelling = true;
                    s.mobs[idx].ai_state = AIState.Fuse;
                    s.mobs[idx].fuse_progress++;
                    if s.mobs[idx].fuse_progress >= def.fuse_ticks {
                        if s.pending_explosions.len >= MAX_QUEUE_LEN { s.pending_explosions.clear(); }
                        s.pending_explosions.push(QueuedExplosion {
                            mob_id: s.mobs[idx].entity_id,
                            x:      s.mobs[idx].x,
                            y:      s.mobs[idx].y + 1.0,
                            z:      s.mobs[idx].z,
                            power:  def.explosion_power,
                        });
                        s.mobs[idx].alive = false;
                        s.mobs[idx].despawn = true;
                        return;
                    }
                }
            }
        }
        // Decay fuse cleanly whenever target is lost, out of range, or out of line-of-sight.
        if !swelling && s.mobs[idx].fuse_progress > 0 {
            s.mobs[idx].fuse_progress--;
            if s.mobs[idx].fuse_progress <= 0 {
                s.mobs[idx].fuse_progress = 0;
                if s.mobs[idx].ai_state == AIState.Fuse {
                    s.mobs[idx].ai_state = AIState.Idle;
                }
            }
        }
    }

    // Goal Priority 3a: RangedAttackGoal (Skeleton/Stray/Bogged/Drowned/Witch/Blaze/Ghast)
    if (s.mobs[idx].active_flags & FLAG_MOVE) == 0 && def.has_ranged && target_idx >= 0 {
        s.mobs[idx].active_flags |= FLAG_MOVE | FLAG_LOOK;
        let tx = pmgr.players[target_idx].x;
        let ty = pmgr.players[target_idx].y;
        let tz = pmgr.players[target_idx].z;
        let dx = tx - s.mobs[idx].x;
        let dz = tz - s.mobs[idx].z;
        let dist = sqrt(dx * dx + dz * dz);
        let max_range = sqrt(def.attack_range_sq);
        let min_range = if def.movement_mode == MOVE_FLY || def.movement_mode == MOVE_HOVER { 6.0 } else { 4.0 };
        look_at(s.mobs[idx], def, tx, ty + PLAYER_EYE_HEIGHT, tz, false);
        let los = has_line_of_sight(w, s.mobs[idx].x, s.mobs[idx].y + 1.6, s.mobs[idx].z, tx, ty + 1.0, tz);

        if dist > max_range || !los {
            s.mobs[idx].ai_state = AIState.Pursue;
            s.mobs[idx].draw_ticks = 0;
            navigate_to(s, idx, def, w, tx, ty, tz, def.chase_speed);
        } else if dist < min_range {
            s.mobs[idx].ai_state = AIState.Pursue;
            s.mobs[idx].draw_ticks = 0;
            flee_from(s, idx, def, w, tx, tz, def.wander_speed, r);
        } else {
            s.mobs[idx].ai_state = AIState.Shoot;
            if s.mobs[idx].draw_ticks == 0 && s.mobs[idx].attack_cooldown == 0 {
                s.mobs[idx].draw_ticks = if def.ranged_warmup_ticks > 0 { def.ranged_warmup_ticks } else { 20 };
            }
            if s.mobs[idx].draw_ticks > 0 {
                s.mobs[idx].draw_ticks--;
                if s.mobs[idx].draw_ticks == 0 && s.mobs[idx].attack_cooldown == 0 {
                    enqueue_ranged_shot(s, idx, def, pmgr.players[target_idx]);
                    s.mobs[idx].attack_cooldown = def.attack_cooldown;
                }
            }
        }
    }

    // Goal Priority 3b: MeleeAttackGoal (including Creeper approach, Iron Golem throw, and on-hit effects)
    if (s.mobs[idx].active_flags & FLAG_MOVE) == 0 && target_idx >= 0 && (def.attack_dmg > 0.0 || def.throw_damage > 0.0 || def.has_explosion) {
        s.mobs[idx].active_flags |= FLAG_MOVE | FLAG_LOOK;
        let tx = pmgr.players[target_idx].x;
        let ty = pmgr.players[target_idx].y;
        let tz = pmgr.players[target_idx].z;
        let dx = tx - s.mobs[idx].x;
        let dz = tz - s.mobs[idx].z;
        let dist_sq = dx * dx + dz * dz;
        look_at(s.mobs[idx], def, tx, ty + PLAYER_EYE_HEIGHT, tz, true);

        // LeapAtTargetGoal for spiders (FLAG_JUMP, 2..4 blocks away while grounded; footprint-checked against walls)
        if (s.mobs[idx].active_flags & FLAG_JUMP) == 0 && def.movement_mode == MOVE_CLIMB
            && s.mobs[idx].on_ground && s.mobs[idx].jump_cooldown == 0 && dist_sq >= 4.0 && dist_sq <= 16.0 {
            let d = sqrt(dist_sq);
            let leap_nx = s.mobs[idx].x + (dx / d) * 0.4;
            let leap_nz = s.mobs[idx].z + (dz / d) * 0.4;
            let leap_fy = floor(s.mobs[idx].y) as i32;
            s.mobs[idx].active_flags |= FLAG_JUMP;
            s.mobs[idx].vy = 0.42;
            if !solid_at_footprint(w, leap_nx, leap_fy, s.mobs[idx].z, MOB_HALF_WIDTH)
                && !solid_at_footprint(w, leap_nx, leap_fy + 1, s.mobs[idx].z, MOB_HALF_WIDTH) {
                s.mobs[idx].x = leap_nx;
            }
            if !solid_at_footprint(w, s.mobs[idx].x, leap_fy, leap_nz, MOB_HALF_WIDTH)
                && !solid_at_footprint(w, s.mobs[idx].x, leap_fy + 1, leap_nz, MOB_HALF_WIDTH) {
                s.mobs[idx].z = leap_nz;
            }
            s.mobs[idx].on_ground = false;
            s.mobs[idx].jump_cooldown = 6;
        }

        let los = has_line_of_sight(w, s.mobs[idx].x, s.mobs[idx].y + 1.0, s.mobs[idx].z, tx, ty + 1.0, tz);
        if dist_sq > def.attack_range_sq || abs(ty - s.mobs[idx].y) > 2.2 || !los || def.has_explosion {
            s.mobs[idx].ai_state = AIState.Pursue;
            navigate_to(s, idx, def, w, tx, ty, tz, def.chase_speed);
        } else {
            s.mobs[idx].ai_state = AIState.Melee;
            if s.mobs[idx].attack_cooldown == 0 {
                player::record_damage_cause(pmgr.players[target_idx], "mob", def.name);
                let dealt = player::apply_damage(pmgr.players[target_idx], def.attack_dmg, false, false);
                let _ = dealt;
                push_sound(s, s.mobs[idx], def, sound::SoundKind.Attack, 1.0, 1.0);
                if def.throw_damage > 0.0 {
                    pmgr.players[target_idx].push_vy += 0.65;
                    if s.pending_throws.len >= MAX_QUEUE_LEN { s.pending_throws.clear(); }
                    s.pending_throws.push(QueuedThrow {
                        mob_id:    s.mobs[idx].entity_id,
                        target_id: pmgr.players[target_idx].entity_id,
                        damage:    def.throw_damage,
                        vy:        0.65,
                    });
                }
                if def.on_hit_effect != player::EFFECT_NONE {
                    let _ = player::apply_effect(pmgr.players[target_idx], def.on_hit_effect, def.on_hit_effect_amp, def.on_hit_effect_ticks);
                    if s.pending_hit_effects.len >= MAX_QUEUE_LEN { s.pending_hit_effects.clear(); }
                    s.pending_hit_effects.push(QueuedHitEffect {
                        mob_id:    s.mobs[idx].entity_id,
                        target_id: pmgr.players[target_idx].entity_id,
                        effect_id: def.on_hit_effect,
                        amplifier: def.on_hit_effect_amp,
                        ticks:     def.on_hit_effect_ticks,
                    });
                }
                s.mobs[idx].attack_cooldown = def.attack_cooldown;
            }
        }
    }

    // Goal Priority 5: TemptGoal (passive mobs follow player holding preferred food item)
    if (s.mobs[idx].active_flags & FLAG_MOVE) == 0 && def.food_item.len > 0 {
        let tidx = find_tempting_player(s.mobs[idx], def, pmgr);
        if tidx >= 0 {
            s.mobs[idx].active_flags |= FLAG_MOVE | FLAG_LOOK;
            s.mobs[idx].ai_state = AIState.Follow;
            let tx = pmgr.players[tidx].x;
            let ty = pmgr.players[tidx].y;
            let tz = pmgr.players[tidx].z;
            let dx = tx - s.mobs[idx].x;
            let dz = tz - s.mobs[idx].z;
            look_at(s.mobs[idx], def, tx, ty + PLAYER_EYE_HEIGHT, tz, false);
            if dx * dx + dz * dz > 4.0 {
                navigate_to(s, idx, def, w, tx, ty, tz, def.wander_speed);
            }
        }
    }

    // Goal Priority 7: RandomStrollGoal (lowest-priority move goal)
    if (s.mobs[idx].active_flags & FLAG_MOVE) == 0 {
        s.mobs[idx].active_flags |= FLAG_MOVE;
        s.mobs[idx].ai_state = AIState.Idle;
        wander_step(s, idx, def, w, r);
    }

    // Goal Priority 8: LookAtPlayerGoal & RandomLookAroundGoal (FLAG_LOOK)
    if (s.mobs[idx].active_flags & FLAG_LOOK) == 0 {
        let look_range = if def.hostile { 8.0 } else { 6.0 };
        if s.mobs[idx].look_ticks > 0 {
            s.mobs[idx].active_flags |= FLAG_LOOK;
            s.mobs[idx].look_ticks--;
            if nearest_pidx >= 0 && nearest_sq <= look_range * look_range {
                look_at(s.mobs[idx], def, pmgr.players[nearest_pidx].x, pmgr.players[nearest_pidx].y + PLAYER_EYE_HEIGHT, pmgr.players[nearest_pidx].z, false);
            } else {
                s.mobs[idx].head_yaw = approach_angle(s.mobs[idx].head_yaw, s.mobs[idx].look_yaw_target, MAX_HEAD_YAW_TURN) as f32;
                s.mobs[idx].head_pitch = approach_angle(s.mobs[idx].head_pitch, 0.0, MAX_HEAD_PITCH_TURN) as f32;
                clamp_head_to_body(s.mobs[idx]);
            }
        } else if nearest_pidx >= 0 && nearest_sq <= look_range * look_range && r.rand_flt() < 0.02 {
            s.mobs[idx].look_ticks = 40 + (r.rand_int(40) as i32);
        } else if r.rand_flt() < 0.02 {
            s.mobs[idx].look_yaw_target = s.mobs[idx].yaw + (r.rand_flt() - 0.5) * 150.0;
            s.mobs[idx].look_ticks = 20 + (r.rand_int(40) as i32);
        }
    }

    // 6. Body Rotation Control
    body_rotation_system(s.mobs[idx]);

    // 7. Ambient Sound Emission (vanilla ~0.0025 per-tick chance when not hurt)
    if s.mobs[idx].hurt_ticks == 0 && r.rand_flt() < 0.0025 {
        let pitch = 0.95 + r.rand_f32() * 0.1;
        push_sound(s, s.mobs[idx], def, sound::SoundKind.Ambient, 0.8, pitch);
    }
}

fn tick_all(s: Store&, w: world::World&, pmgr: player::Manager&, r: rng&) {
    let is_day = w.daytime < 12000;

    let count = s.mobs.len;
    for i in count {
        if !s.mobs[i].alive {
            if (!s.mobs[i].spawned_net || s.mobs[i].despawn_notified) && s.mobs[i].dead_ticks < 1000 {
                s.mobs[i].dead_ticks++;
            }
            continue;
        }
        tick_single_mob(s, i, w, pmgr, r, is_day);
    }

    // 1. Player -> Mob soft collision pushing (mirrors internal/mobs/ai/systems/systems.go:470-518)
    for &m in s.mobs {
        if !m.alive { continue; }
        var rad: f64 = 0.95;
        if (m.species == MOB_SLIME || m.species == MOB_MAGMA_CUBE) && m.size > 1 {
            rad += ((m.size as i32) - 1) * 0.35;
        }
        let rad_sq = rad * rad;
        var push_x: f64 = 0.0;
        var push_z: f64 = 0.0;
        for p in pmgr.players {
            if !p.online || !p.alive || p.gamemode == 3 { continue; }
            if abs(p.y - m.y) >= 1.2 { continue; }
            var dx = m.x - p.x;
            var dz = m.z - p.z;
            var dist_sq = dx * dx + dz * dz;
            if dist_sq >= rad_sq { continue; }
            if dist_sq < 0.000001 {
                dx = 0.01;
                dz = 0.0;
                dist_sq = 0.0001;
            }
            let dist = sqrt(dist_sq);
            let overlap = (rad - dist) / rad;
            var strength = 0.06 + overlap * 0.16;
            if strength > 0.22 { strength = 0.22; }
            push_x += (dx / dist) * strength;
            push_z += (dz / dist) * strength;
        }
        if push_x != 0.0 || push_z != 0.0 {
            if push_x > 0.22 { push_x = 0.22; } else if push_x < -0.22 { push_x = -0.22; }
            if push_z > 0.22 { push_z = 0.22; } else if push_z < -0.22 { push_z = -0.22; }
            let fy = floor(m.y) as i32;
            let nx = m.x + push_x;
            let nz = m.z + push_z;
            if !solid_at_footprint(w, nx, fy, m.z, MOB_HALF_WIDTH) && !solid_at_footprint(w, nx, fy + 1, m.z, MOB_HALF_WIDTH) {
                m.x = nx;
            }
            if !solid_at_footprint(w, m.x, fy, nz, MOB_HALF_WIDTH) && !solid_at_footprint(w, m.x, fy + 1, nz, MOB_HALF_WIDTH) {
                m.z = nz;
            }
        }
    }

    // 2. Spatial hash grid Mob <-> Mob soft collision pushing
    var bodies: spatial::Body[>..] = [];
    for m in s.mobs {
        if m.alive {
            let def = def_by_id(m.species);
            let bw, _ = mob_hitbox_size(m, def);
            bodies.push(spatial::Body { id: m.entity_id, x: m.x, y: m.y, z: m.z, radius: bw * 0.5 });
        }
    }
    if bodies.len > 1 {
        spatial::resolve_pushes(bodies);
        var bi: i64 = 0;
        for &m in s.mobs {
            if m.alive {
                let fy = floor(m.y) as i32;
                let nx = m.x + bodies[bi].push_x;
                let nz = m.z + bodies[bi].push_z;
                if !solid_at_footprint(w, nx, fy, m.z, MOB_HALF_WIDTH) && !solid_at_footprint(w, nx, fy + 1, m.z, MOB_HALF_WIDTH) {
                    m.x = nx;
                }
                if !solid_at_footprint(w, m.x, fy, nz, MOB_HALF_WIDTH) && !solid_at_footprint(w, m.x, fy + 1, nz, MOB_HALF_WIDTH) {
                    m.z = nz;
                }
                bi++;
            }
        }
    }
}
