// Edition-agnostic 30-species (IDs 0..29) Mob registry,
// Goal/Target Selector + Brain AI engine, wired O(N log N) A* pathfinding, real movement physics
// (walk/hop/fly/hover/climb/swim, gravity, water buoyancy, step-up, door breaking), ranged
// projectile queue, Creeper swell/detonation queue, natural despawn, and structured sound events.
// Mirrors LivingWorld internal/mobs/* (defs, store, sound, ai/*).
//
// Invariants:
// - `Store.mobs` slots are stable while alive or awaiting network despawn; dead slots are recycled
//   in place only after `!alive && (!spawned_net || despawn_notified) && dead_ticks >= 2`.
// - Pooled A* paths (`Store.paths` + `path_free`) must be released via `release_mob_path` before
//   slot reuse; `MobEntity.path_slot` is -1 or an exclusively owned index in `[0, paths.len)`.
// - Per-tick event queues (`pending_*`) are bounded by `MAX_QUEUE_LEN` (1024) and drained each tick.
namespace mob;

import std;
import math;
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
// 18..29 complete full 1:1 parity with all 24 Go LivingWorld mob species + 6 legacy/extra species.
const MOB_HUSK:             u8 = 18;
const MOB_ZOMBIE_VILLAGER:  u8 = 19;
const MOB_DROWNED:          u8 = 20;
const MOB_STRAY:            u8 = 21;
const MOB_BOGGED:           u8 = 22;
const MOB_WITHER_SKELETON:  u8 = 23;
const MOB_CAVE_SPIDER:      u8 = 24;
const MOB_MAGMA_CUBE:       u8 = 25;
const MOB_WITCH:            u8 = 26;
const MOB_PHANTOM:          u8 = 27;
const MOB_ZOMBIFIED_PIGLIN: u8 = 28;
const MOB_SNOW_GOLEM:       u8 = 29;
const MOB_VANILLA_GENERIC:  u8 = 250;

const MOB_SPECIES_COUNT:             i32 = 30;
const VANILLA_ENTITY_COUNT:          i32 = 161;
const VANILLA_ENTITY_PLAYER:         i32 = 159;
const VANILLA_ENTITY_FISHING_BOBBER: i32 = 160;

// Vanilla spawn categories for mob caps (70 hostile / 10 creature / 15 ambient / 5 water / 5 axolotls / 5 underground_water / 20 water_ambient / 0 misc).
const SPAWN_CAT_HOSTILE:                    u8 = 0;
const SPAWN_CAT_CREATURE:                   u8 = 1;
const SPAWN_CAT_AMBIENT:                    u8 = 2;
const SPAWN_CAT_WATER:                      u8 = 3;
const SPAWN_CAT_AXOLOTLS:                   u8 = 4;
const SPAWN_CAT_UNDERGROUND_WATER_CREATURE: u8 = 5;
const SPAWN_CAT_UNDERGROUND_WATER:          u8 = 5;
const SPAWN_CAT_WATER_AMBIENT:              u8 = 6;
const SPAWN_CAT_MISC:                       u8 = 7;

// Canonical Java 26.3 base mob caps per category (per 289 spawnable chunks = 17x17 area).
const SPAWN_CAT_CAP_HOSTILE:                    i32 = 70;
const SPAWN_CAT_CAP_CREATURE:                   i32 = 10;
const SPAWN_CAT_CAP_AMBIENT:                    i32 = 15;
const SPAWN_CAT_CAP_WATER:                      i32 = 5;
const SPAWN_CAT_CAP_AXOLOTLS:                   i32 = 5;
const SPAWN_CAT_CAP_UNDERGROUND_WATER_CREATURE: i32 = 5;
const SPAWN_CAT_CAP_UNDERGROUND_WATER:          i32 = 5;
const SPAWN_CAT_CAP_WATER_AMBIENT:              i32 = 20;
const SPAWN_CAT_CAP_MISC:                       i32 = 0;

fn spawn_category_base_cap(spawn_cat: u8) -> i32 {
    if spawn_cat == SPAWN_CAT_HOSTILE { return SPAWN_CAT_CAP_HOSTILE; }
    if spawn_cat == SPAWN_CAT_CREATURE { return SPAWN_CAT_CAP_CREATURE; }
    if spawn_cat == SPAWN_CAT_AMBIENT { return SPAWN_CAT_CAP_AMBIENT; }
    if spawn_cat == SPAWN_CAT_WATER { return SPAWN_CAT_CAP_WATER; }
    if spawn_cat == SPAWN_CAT_AXOLOTLS { return SPAWN_CAT_CAP_AXOLOTLS; }
    if spawn_cat == SPAWN_CAT_UNDERGROUND_WATER_CREATURE { return SPAWN_CAT_CAP_UNDERGROUND_WATER_CREATURE; }
    if spawn_cat == SPAWN_CAT_WATER_AMBIENT { return SPAWN_CAT_CAP_WATER_AMBIENT; }
    if spawn_cat == SPAWN_CAT_MISC { return SPAWN_CAT_CAP_MISC; }
    return SPAWN_CAT_CAP_CREATURE;
}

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
const SPEED_TO_BLOCKS_PER_TICK:             f64 = 0.62;
const MOB_HALF_WIDTH:                       f64 = 0.28;
const MAX_HEAD_YAW_TURN:                    f64 = 10.0;
const MAX_HEAD_PITCH_TURN:                  f64 = 40.0;
const MAX_HEAD_BODY_YAW:                    f64 = 75.0;
const BODY_FOLLOW_DELAY:                    i32 = 10;
const PLAYER_EYE_HEIGHT:                    f64 = 1.62;
const PANIC_DURATION_TICKS:                 i32 = 100;
const PANIC_SPEED_MUL:                      f64 = 1.35;
const HURT_BY_FORGET_TICKS:                 i64 = 100;
const TARGET_UNSEEN_TICKS:                  i64 = 60;
const GAZE_ANGER_TICKS:                     i64 = 600;
const GAZE_CONE_COS:                        f64 = 0.985;
const GAZE_MAX_DIST:                        f64 = 64.0;
const TEMPT_RANGE_SQ:                       f64 = 64.0;
const LOVE_DURATION_TICKS:                  i32 = 600;
const BABY_GROWTH_TICKS:                    i32 = 24000;
const BREEDING_COOLDOWN_TICKS:              i32 = 6000;
const BREED_SEARCH_RANGE_SQ:                f64 = 64.0;
const BREED_MATE_RANGE_SQ:                  f64 = 4.0;
const NEUTRAL_ANGER_TICKS:                  i64 = 600;
const PACK_ANGER_RADIUS_SQ:                 f64 = 1024.0;
const DESPAWN_IMMEDIATE_DIST:               f64 = 128.0;
const DESPAWN_WATER_AMBIENT_IMMEDIATE_DIST: f64 = 64.0;
const DESPAWN_RANDOM_DIST:                  f64 = 32.0;
const DESPAWN_IDLE_TICKS:                   i32 = 600;
const MAX_QUEUE_LEN:                        i64 = 1024;
const RAD_TO_DEG:                           f64 = 57.29577951308232;
const DEG_TO_RAD:                           f64 = 0.017453292519943295;
const AIR_GRAVITY:                          f64 = 0.08;
const AIR_DRAG_Y:                           f64 = 0.98;
const WATER_GRAVITY:                        f64 = 0.02;
const WATER_DRAG:                           f64 = 0.8;
const WATER_SWIM_IMPULSE:                   f64 = 0.04;
const WATER_SWIM_MAX_VY:                    f64 = 0.16;
const WATER_DAMAGE_TICKS:                   i32 = 10;
const LAVA_GRAVITY:                         f64 = 0.02;
const LAVA_DRAG:                            f64 = 0.5;
const LAVA_DAMAGE:                          f32 = 4.0;
const LAVA_FIRE_TICKS:                      i32 = 300;
const MOB_STEP_HEIGHT:                      f64 = 0.6;
const MOUNT_STEP_HEIGHT:                    f64 = 1.0;
const DEATH_ANIM_TICKS:                     i32 = 20;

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

// Complete 30-species enum covering IDs 0..29 (`MOB_SPECIES_COUNT`).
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
    ZombifiedPiglin,
    SnowGolem,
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

// Canonical GoalSelector goal identifiers & priority/mutex descriptors.
enum GoalKind {
    None,
    Float,
    Panic,
    Swell,
    RangedAttack,
    MeleeAttack,
    LeapAtTarget,
    Breed,
    Tempt,
    FollowOwner,
    SeekShade,
    FollowParent,
    EatGrass,
    RandomStroll,
    LookAtPlayer,
    RandomLookAround,
}

struct GoalSpec {
    kind:     GoalKind = GoalKind.None,
    priority: u8       = 255,
    flags:    u8       = 0,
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
    can_float:              bool     = true,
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
    is_undead:              bool     = false,
    is_arthropod:           bool     = false,
    is_aquatic:             bool     = false,
    spawn_cat:              u8       = SPAWN_CAT_CREATURE,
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
    dim:          i32 = 0,
}

struct QueuedExplosion {
    mob_id: i32,
    x:      f64,
    y:      f64,
    z:      f64,
    power:  f32,
    dim:    i32 = 0,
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
    dim:    i32 = 0,
}

struct QueuedThrow {
    mob_id:    i32,
    target_id: i32,
    damage:    f32,
    vy:        f64,
}

struct QueuedBarter {
    mob_id:                  i32,
    x:                       f64,
    y:                       f64,
    z:                       f64,
    item_id:                 u16,
    count:                   u8,
    is_fire_resistance:      bool = false,
    is_soul_speed_enchanted: bool = false,
    dim:                     i32  = 0,
}

struct MobPath {
    nodes: pathfind::Waypoint[..48] = [],
}

struct MobEntity {
    entity_id:            i32     = 0,
    kind:                 MobKind = MobKind.Cow,
    species:              u8      = MOB_COW,
    vanilla_entity_id:    i32     = -1,
    is_living:            bool    = true,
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
    fall_distance:        f64     = 0.0,
    health:               f32     = 10.0,
    max_health:           f32     = 10.0,
    alive:                bool    = true,
    despawn:              bool    = false,
    persistence_required: bool    = false,
    baby:                 bool    = false,
    has_helmet:           bool    = false,
    love_ticks:           i32     = 0,
    breed_cooldown:       i32     = 0,
    age_ticks:            i32     = 0,
    strafe_dir:           i8      = 1,
    strafe_ticks:         i16     = 0,
    spawned_net:          bool    = false,
    despawn_notified:     bool    = false,
    last_on_fire_net:     bool    = false,
    last_ignited_net:     bool    = false,
    last_angry_net:       bool    = false,
    last_health_net:      f32     = -1.0,
    last_sync_x:          f64     = 0.0,
    last_sync_y:          f64     = 0.0,
    last_sync_z:          f64     = 0.0,
    last_sync_yaw:        f32     = 0.0,
    last_sync_head_yaw:   f32     = 0.0,
    last_sync_pitch:      f32     = 0.0,
    last_sync_ground:     bool    = true,
    death_notified:       bool    = false,
    death_anim_ticks:     i32     = 0,
    dead_ticks:           i32     = 0,
    invuln_ticks:         i32     = 0,
    last_hurt_dmg:        f32     = 0.0,
    provoked:             bool    = false,
    panic_ticks:          i32     = 0,
    fuse_progress:        i32     = 0,
    burn_tick:            i32     = 0,
    water_dmg_tick:       i16     = 0,
    fire_ticks:           i32     = 0,
    hurt_ticks:           i16     = 0,
    attack_cooldown:      i32     = 0,
    jump_cooldown:        i32     = 0,
    hop_cd:               i16     = 0,
    draw_ticks:           i16     = 0,
    wander_timer:         i16     = 0,
    wander_dx:            f64     = 0.0,
    wander_dz:            f64     = 0.0,
    walk_ticks:           i32     = 0,
    look_ticks:           i32     = 0,
    look_yaw_target:      f64     = 0.0,
    head_still_ticks:     i16     = 0,
    stuck_ticks:          i16     = 0,
    no_player_ticks:      i32     = 0,
    step_sound_cd:        i16     = 0,
    ai_state:             AIState = AIState.Idle,
    ai_tick:              i64     = 0,
    // Inline Brain memories (zero heap allocations)
    target_entity_id:      i32 = -1,
    hurt_by_entity_id:     i32 = -1,
    hurt_by_tick:          i64 = -1000,
    anger_target_id:       i32 = -1,
    anger_expire_tick:     i64 = 0,
    nearest_player_id:     i32 = -1,
    last_seen_x:           f64 = 0.0,
    last_seen_y:           f64 = 0.0,
    last_seen_z:           f64 = 0.0,
    last_seen_expire_tick: i64 = 0,
    // Active GoalSelector flag locks, per-channel owners & pooled A* waypoint cache
    active_flags:        u8       = 0,
    active_move_goal:    GoalKind = GoalKind.None,
    active_look_goal:    GoalKind = GoalKind.None,
    active_jump_goal:    GoalKind = GoalKind.None,
    path_slot:           i32      = -1,
    path_idx:            u8       = 0,
    path_tick:           i16      = 0,
    rider_entity_id:     i32      = -1,
    tamed:               bool     = false,
    saddled:             bool     = false,
    temper:              i32      = 0,
    horse_armor_item_id: u16      = 0,
    jump_charge:         f32      = 0.0,
    has_stung:           bool     = false,
    sting_death_ticks:   i16      = 0,
    sitting:             bool     = false,
    owner_entity_id:     i32      = -1,
    sheared:             bool     = false,
    eat_grass_cd:        i16      = 0,
    teleport_cd:         i16      = 0,
    dim:                 i32      = 0,
    admiring_gold:       bool     = false,
    admire_ticks:        i32      = 0,
    barters_done:        i32      = 0,
    zombify_ticks:       i32      = 0,
    immune_zombify:      bool     = false,
    // Equipment item IDs (0 = empty) for Java 26.3 CB_PLAY_SET_EQUIPMENT (slots 0..5)
    equip_main_hand: u16 = 0,
    equip_off_hand:  u16 = 0,
    equip_feet:      u16 = 0,
    equip_legs:      u16 = 0,
    equip_chest:     u16 = 0,
    equip_head:      u16 = 0,
    scale:           f64 = 1.0,
}

root struct Store {
    next_id:             i32                    = 10000,
    has_new_mobs:        bool                   = false,
    mobs:                MobEntity[>..]         = [],
    paths:               MobPath[>..]           = [],
    path_free:           i32[>..<]              = [],
    pending_projectiles: QueuedProjectile[>..<] = [],
    pending_explosions:  QueuedExplosion[>..<]  = [],
    pending_sounds:      sound::SoundEmit[>..<] = [],
    pending_hit_effects: QueuedHitEffect[>..<]  = [],
    pending_door_breaks: QueuedDoorBreak[>..<]  = [],
    pending_throws:      QueuedThrow[>..<]      = [],
    pending_barters:     QueuedBarter[>..<]     = [],
    push_bodies:         spatial::Body[>..<]    = [],
    push_next:           i32[>..<]              = [],
}

fn mtyp_path_free_contains(s: Store&, slot: i32) -> bool {
    for i in s.path_free.len {
        if s.path_free[i] == slot { return true; }
    }
    return false;
}

fn alloc_mob_path(s: Store&) -> i32 {
    while s.path_free.len > 0 {
        let slot = s.path_free.pop();
        if slot >= 0 && slot < s.paths.len {
            s.paths[slot].nodes.clear();
            return slot;
        }
    }
    if s.paths.len >= 2147483647 { return -1; }
    let slot = s.paths.len as i32;
    s.paths.push(MobPath {});
    return slot;
}

fn release_mob_path(s: Store&, idx: i64) {
    if idx < 0 || idx >= s.mobs.len { return; }
    let slot = s.mobs[idx].path_slot;
    if slot >= 0 && slot < s.paths.len {
        s.paths[slot].nodes.clear();
        if !mtyp_path_free_contains(s, slot) {
            s.path_free.push(slot);
        }
    }
    s.mobs[idx].path_slot = -1;
    s.mobs[idx].path_idx = 0;
    s.mobs[idx].path_tick = 0;
}
