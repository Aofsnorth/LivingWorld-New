// Edition-agnostic authoritative Player state, 46-slot inventory, armor, 40 vanilla status effects,
// RFC 1321 MD5 v3 offline UUIDs, crit detection, environment ticking (swim/air/fire/lava/void),
// death message formatting, and Manager.
// Mirrors LivingWorld internal/player/* (types, player, state, effects, armor, inventory, manager).
//
// Invariants:
// - `Manager.players` never swap-removes slots so active player indices (`pidx`) remain stable;
//   disconnected players set `online = false` and offline slots are recycled in-place by `add_player`.
// - Skin buffers live in `Manager.skins` (capped at `MAX_SKIN_SLOTS`) with free-list recycling
//   (`skin_free`); `Player.skin_slot` is either -1 or a valid index in `[0, skins.len)` exclusively
//   owned by that player.
// - Inventory is fixed 46 slots: [0..9) hotbar, [0..36) main, [36..40) armor, 45 offhand.
// - Status effect IDs are 1..40 (`EFFECT_MAX = 40`, protocol ID = `effect_id - 1`).
namespace player;

import std;
import math;
import os;
import core.version;
import gameplay.item;
import gameplay.combat;
import gameplay.experience;
import gameplay.anticheat;
import world.hunger;

// Vanilla Java 26.3 status effect IDs (1..40, protocol_id = id - 1 = 0..39).
const EFFECT_NONE:                   u8  = 0;
const EFFECT_SPEED:                  u8  = 1;
const EFFECT_SLOWNESS:               u8  = 2;
const EFFECT_HASTE:                  u8  = 3;
const EFFECT_MINING_FATIGUE:         u8  = 4;
const EFFECT_STRENGTH:               u8  = 5;
const EFFECT_INSTANT_HEALTH:         u8  = 6;
const EFFECT_INSTANT_DAMAGE:         u8  = 7;
const EFFECT_JUMP_BOOST:             u8  = 8;
const EFFECT_NAUSEA:                 u8  = 9;
const EFFECT_REGEN:                  u8  = 10;
const EFFECT_REGENERATION:           u8  = 10;
const EFFECT_RESISTANCE:             u8  = 11;
const EFFECT_FIRE_RESISTANCE:        u8  = 12;
const EFFECT_WATER_BREATHING:        u8  = 13;
const EFFECT_INVISIBILITY:           u8  = 14;
const EFFECT_BLINDNESS:              u8  = 15;
const EFFECT_NIGHT_VISION:           u8  = 16;
const EFFECT_HUNGER:                 u8  = 17;
const EFFECT_WEAKNESS:               u8  = 18;
const EFFECT_POISON:                 u8  = 19;
const EFFECT_WITHER:                 u8  = 20;
const EFFECT_HEALTH_BOOST:           u8  = 21;
const EFFECT_ABSORPTION:             u8  = 22;
const EFFECT_SATURATION:             u8  = 23;
const EFFECT_GLOWING:                u8  = 24;
const EFFECT_LEVITATION:             u8  = 25;
const EFFECT_LUCK:                   u8  = 26;
const EFFECT_UNLUCK:                 u8  = 27;
const EFFECT_SLOW_FALLING:           u8  = 28;
const EFFECT_CONDUIT_POWER:          u8  = 29;
const EFFECT_DOLPHINS_GRACE:         u8  = 30;
const EFFECT_BAD_OMEN:               u8  = 31;
const EFFECT_HERO_OF_THE_VILLAGE:    u8  = 32;
const EFFECT_DARKNESS:               u8  = 33;
const EFFECT_TRIAL_OMEN:             u8  = 34;
const EFFECT_RAID_OMEN:              u8  = 35;
const EFFECT_WIND_CHARGED:           u8  = 36;
const EFFECT_WEAVING:                u8  = 37;
const EFFECT_OOZING:                 u8  = 38;
const EFFECT_INFESTED:               u8  = 39;
const EFFECT_BREATH_OF_THE_NAUTILUS: u8  = 40;
const EFFECT_MAX:                    u8  = 40;
const EFFECT_COUNT:                  i32 = 40;

const MAX_ACTIVE_EFFECTS: i64 = 40;

// Vanilla 46-slot player inventory layout matching internal/player/inventory.go & armor.go.
const INVENTORY_SIZE:      i64 = 46;
const HOTBAR_SIZE:         i64 = 9;
const MAIN_INVENTORY_SIZE: i64 = 36;
const SLOT_BOOTS:          i64 = 36;
const SLOT_LEGGINGS:       i64 = 37;
const SLOT_CHESTPLATE:     i64 = 38;
const SLOT_HELMET:         i64 = 39;
const SLOT_OFFHAND_LEGACY: i64 = 40;
const SLOT_OFFHAND:        i64 = 45;
const ENDER_CHEST_SLOTS:   i64 = 27;

// Canonical Java 26.3 gold armor item IDs (matching registries-data item.goose).
const ITEM_GOLD_HELMET:     u16 = 1088;
const ITEM_GOLD_CHESTPLATE: u16 = 1089;
const ITEM_GOLD_LEGGINGS:   u16 = 1090;
const ITEM_GOLD_BOOTS:      u16 = 1091;

// Critical hit & environment constants.
const MIN_CRIT_FALL_DISTANCE:      f64 = 0.08;
const CRIT_GRACE_NS:               i64 = 150000000; // 150 ms
const MIN_AIR_SUPPLY:              i16 = -20;
const MAX_AIR_SUPPLY:              i16 = 300;
const VOID_DAMAGE_Y:               f64 = -64.0;
const VOID_DAMAGE_Y_NON_OVERWORLD: f64 = 0.0;
const STEP_DISTANCE_THRESHOLD:     f64 = 1.67;

// Vanilla Java 26.3 PlayerModelPart bitmask (Avatar.DATA_PLAYER_MODE_CUSTOMISATION index 16)
// and HumanoidArm wire values (Avatar.DATA_PLAYER_MAIN_HAND index 15).
const SKIN_PART_CAPE:            u8 = 0x01;
const SKIN_PART_JACKET:          u8 = 0x02;
const SKIN_PART_LEFT_SLEEVE:     u8 = 0x04;
const SKIN_PART_RIGHT_SLEEVE:    u8 = 0x08;
const SKIN_PART_LEFT_PANTS_LEG:  u8 = 0x10;
const SKIN_PART_RIGHT_PANTS_LEG: u8 = 0x20;
const SKIN_PART_HAT:             u8 = 0x40;
const SKIN_PARTS_MASK:           u8 = 0x7F;
const MAIN_HAND_LEFT:            u8 = 0;
const MAIN_HAND_RIGHT:           u8 = 1;

const EFFECT_DURATION_INFINITE: i32 = -1;

struct StatusEffect {
    effect_id:      u8   = 0,
    amplifier:      u8   = 0,
    duration_ticks: i32  = 0,
    show_particles: bool = true,
    infinite:       bool = false,
}

// Command-granted Java instant health is ticked, unlike direct splash healing.
struct InstantHealState {
    duration_ticks: i32  = 0,
    amplifier:      u8   = 0,
    pending_add:    bool = false,
    active:         bool = false,
    pending_remove: bool = false,
    particles:      bool = false,
    health_dirty:   bool = false,
}

struct CommandInstantHealthPhase {
    publish_health:  bool = false,
    clear_particles: bool = false,
    remove:          bool = false,
    add:             bool = false,
    start_particles: bool = false,
    apply:           bool = false,
    amplifier:       u8   = 0,
    duration_ticks:  i32  = 0,
}

struct CommandInstantHealthOutcome {
    health_changed: bool = false,
    expired:        bool = false,
}

struct EnvTickOutcome {
    meta_changed:      bool     = false,
    drowning_only:     bool     = false,
    fire_extinguished: bool     = false,
    damage:            f32      = 0.0,
    died:              bool     = false,
    damage_cause:      u8[..24] = "",
}

// Pooled per-player skin and cape payload storage (W5-PERF-03 ICR-02 / W6-MEM-01).
// Owned by player::Manager.skins and referenced via Player.skin_slot (-1 = none allocated).
struct PlayerSkinData {
    skin_tex_val:        u8[..1024]  = "",
    skin_tex_sig:        u8[..1024]  = "",
    skin_rgba:           u8[..16384] = [],
    skin_width:          u32         = 0,
    skin_height:         u32         = 0,
    skin_slim:           bool        = false,
    skin_java_pending:   bool        = false,
    skin_java_retries:   u8          = 0,
    skin_java_next_tick: u64         = 0,
    skin_java_job_id:    i64         = 0,
    skin_java_sha:       u8[..64]    = "",
    cape_rgba:           u8[..8192]  = [],
    cape_width:          u32         = 0,
    cape_height:         u32         = 0,
    cape_id:             u8[..64]    = "",
}

struct Player {
    entity_id:                 i32              = 0,
    uuid:                      u8[16]           = [0; 16],
    username:                  u8[..32]         = "",
    edition:                   version::Edition = version::Edition.Java,
    dim:                       i32              = 0,
    x:                         f64              = 0.0,
    y:                         f64              = 64.0,
    z:                         f64              = 0.0,
    yaw:                       f32              = 0.0,
    pitch:                     f32              = 0.0,
    on_ground:                 bool             = true,
    sneaking:                  bool             = false,
    sprinting:                 bool             = false,
    input_flags:               u8               = 0,
    motion_x:                  f64              = 0.0,
    motion_y:                  f64              = 0.0,
    motion_z:                  f64              = 0.0,
    swimming:                  bool             = false,
    flying:                    bool             = false,
    on_fire:                   bool             = false,
    breathing:                 bool             = true,
    air_supply:                i16              = MAX_AIR_SUPPLY,
    fire_ticks:                i32              = 0,
    lava_tick_cooldown:        i32              = 0,
    void_tick_cooldown:        i32              = 0,
    gamemode:                  i32              = 0, // 0=survival, 1=creative, 2=adventure, 3=spectator
    previous_gamemode:         i32              = -1,
    health:                    f32              = 20.0,
    max_health:                f32              = 20.0,
    absorption:                f32              = 0.0,
    max_absorption:            f32              = 0.0,
    synced_absorption:         f32              = 0.0,
    synced_max_absorption:     f32              = 0.0,
    last_damage_absorbed_only: bool             = false,
    alive:                     bool             = true,
    death_ticks:               i32              = 0,
    has_last_death:            bool             = false,
    last_death_pos:            i32[3]           = [0; 3],
    online:                    bool             = true,
    java_spawned:              bool             = false,
    bedrock_spawned:           bool             = false,
    meta_dirty:                bool             = false,
    last_sync_x:               f64              = 0.0,
    last_sync_y:               f64              = 0.0,
    last_sync_z:               f64              = 0.0,
    last_sync_yaw:             f32              = 0.0,
    last_sync_pitch:           f32              = 0.0,
    last_sync_ground:          bool             = true,
    last_sync_held_id:         u16              = 0,
    last_sync_held_cnt:        u8               = 0,
    last_sync_off_id:          u16              = 0,
    last_sync_off_cnt:         u8               = 0,
    last_sync_armor_sig:       u64              = 0,
    pending_swing:             bool             = false,
    skin_slot:                 i32              = -1, // Index into Manager.skins (-1 = unallocated; W6-MEM-01 / ICR-02)
    // Legacy scalar skin/cape fields retained temporarily (large inline arrays removed per VP-PF03;
    // payloads live exclusively in Manager.skins[skin_slot]).
    skin_width:                u32                 = 0,
    skin_height:               u32                 = 0,
    skin_slim:                 bool                = false,
    skin_java_pending:         bool                = false,
    skin_java_retries:         u8                  = 0,
    skin_java_next_tick:       u64                 = 0,
    cape_width:                u32                 = 0,
    cape_height:               u32                 = 0,
    cape_id:                   u8[..64]            = "",
    skin_parts:                u8                  = SKIN_PARTS_MASK,
    main_hand:                 u8                  = MAIN_HAND_RIGHT,
    xuid:                      u8[..32]            = "",
    playfab_id:                u8[..32]            = "",
    adv_mask_lo:               u64                 = 0,
    adv_mask_hi:               u64                 = 0,
    pending_kb:                bool                = false,
    pending_kb_x:              f64                 = 0.0,
    pending_kb_y:              f64                 = 0.0,
    pending_kb_z:              f64                 = 0.0,
    pending_hurt:              bool                = false,
    pending_hurt_yaw:          f32                 = 0.0,
    pending_crit:              bool                = false,
    pending_shield_block:      bool                = false,
    shield_disable_ticks:      i32                 = 0,
    invuln_ticks:              i32                 = 0,
    hurt_time:                 i32                 = 0,
    attack_ticks:              i32                 = 20,
    swing_saved_attack_ticks:  i32                 = 0,
    swing_saved_tick:          i64                 = -1,
    protection_epf:            i32                 = 0,
    blast_protection_epf:      i32                 = 0,
    projectile_protection_epf: i32                 = 0,
    feather_falling_level:     i32                 = 0,
    fall_distance:             f64                 = 0.0,
    last_fall_distance:        f64                 = 0.0,
    last_airborne_ns:          i64                 = 0,
    step_dist:                 f64                 = 0.0,
    selected_slot:             u8                  = 0, // 0..8
    inventory:                 item::ItemStack[46] = [item::ItemStack {}; 46], // 0..8 hotbar, 9..35 main, 36..39 armor, 40..44 craft/legacy offhand, 45 offhand
    ender_chest:               item::ItemStack[27] = [item::ItemStack {}; 27], // per-player 27-slot ender chest (0..26)
    hunger_state:              hunger::HungerState = hunger::HungerState {},
    xp_state:                  experience::State   = experience::State {},
    effects:                   StatusEffect[..40]  = [],
    synced_effect_mask:        u64                 = 0,
    command_instant_health:    InstantHealState    = InstantHealState {},
    ac_profile:                anticheat::Profile  = anticheat::Profile {},
    last_move_ns:              i64                 = 0,
    tp_pending:                bool                = false,
    tp_x:                      f64                 = 0.0,
    tp_y:                      f64                 = 0.0,
    tp_z:                      f64                 = 0.0,
    tp_grace_until_ns:         i64                 = 0,
    last_damage_cause:         u8[..24]            = "",
    last_attacker:             u8[..32]            = "",
    pending_death_msg:         u8[..128]           = "",
    push_vx:                   f64                 = 0.0,
    push_vy:                   f64                 = 0.0,
    push_vz:                   f64                 = 0.0,
    motion_dirty:              bool                = false,
    elytra_flying:             bool                = false,
    climbing:                  bool                = false,
    frozen_ticks:              i32                 = 0,
    in_powder_snow:            bool                = false,
    suffocation_ticks:         i32                 = 0,
    sleeping:                  bool                = false,
    sleep_ticks:               i32                 = 0,
    sleeping_in_straw_bed:     bool                = false,
    has_respawn_point:         bool                = false,
    respawn_x:                 f64                 = 0.0,
    respawn_y:                 f64                 = 64.0,
    respawn_z:                 f64                 = 0.0,
    times_slept_in_straw_bed:  i32                 = 0,
    riding_entity_id:          i32                 = -1,
    kb_grace_ticks:            i32                 = 0,
    last_move_vx:              f64                 = 0.0,
    last_move_vy:              f64                 = 0.0,
    last_move_vz:              f64                 = 0.0,
    last_move_tick:            u64                 = 0,
    respawn_dim:               i32                 = 0,
    respawn_forced:            bool                = false,
    respawn_angle:             f32                 = 0.0,
    time_since_rest:           i32                 = 0,
    last_death_dim:            i32                 = 0,
}

root struct Manager {
    next_entity_id: i32                 = 100,
    tick_count:     u64                 = 0,
    players:        Player[>..]         = [],
    skins:          PlayerSkinData[>..] = [],
    skin_free:      i32[>..<]           = [],
}

// --- Pooled Player Skin/Cape Storage API (W5-PERF-03 ICR-02 / W6-MEM-01) ---

const MAX_SKIN_SLOTS: i64 = 4096;

fn pltyp_skin_slot_in_use(mgr: Manager&, slot: i32, exclude_pidx: i64) -> bool {
    for i in mgr.players.len {
        if i != exclude_pidx && mgr.players[i].skin_slot == slot {
            return true;
        }
    }
    return false;
}

fn pltyp_skin_slot_in_free(mgr: Manager&, slot: i32) -> bool {
    for i in mgr.skin_free.len {
        if mgr.skin_free[i] == slot {
            return true;
        }
    }
    return false;
}

fn reset_skin_data(sd: PlayerSkinData&) {
    sd.skin_tex_val.clear();
    sd.skin_tex_sig.clear();
    sd.skin_rgba.clear();
    sd.skin_width = 0;
    sd.skin_height = 0;
    sd.skin_slim = false;
    sd.skin_java_pending = false;
    sd.skin_java_retries = 0;
    sd.skin_java_next_tick = 0;
    sd.skin_java_job_id = 0;
    sd.skin_java_sha.clear();
    sd.cape_rgba.clear();
    sd.cape_width = 0;
    sd.cape_height = 0;
    sd.cape_id.clear();
}

fn alloc_skin_slot(mgr: Manager&) -> i32 {
    while mgr.skin_free.len > 0 {
        let slot = mgr.skin_free.pop();
        if slot >= 0 && slot < mgr.skins.len && !pltyp_skin_slot_in_use(mgr, slot, -1) {
            reset_skin_data(mgr.skins[slot]);
            return slot;
        }
    }
    if mgr.skins.len >= MAX_SKIN_SLOTS {
        return -1;
    }
    let slot = mgr.skins.len as i32;
    mgr.skins.push(PlayerSkinData {});
    return slot;
}

fn has_skin_slot(mgr: Manager&, pidx: i64) -> bool {
    if pidx < 0 || pidx >= mgr.players.len { return false; }
    let slot = mgr.players[pidx].skin_slot;
    return slot >= 0 && slot < mgr.skins.len;
}

fn ensure_skin_slot(mgr: Manager&, pidx: i64) -> i32 {
    if pidx < 0 || pidx >= mgr.players.len { return -1; }
    let cur = mgr.players[pidx].skin_slot;
    if cur >= 0 && cur < mgr.skins.len {
        return cur;
    }
    let slot = alloc_skin_slot(mgr);
    mgr.players[pidx].skin_slot = slot;
    return slot;
}

fn release_skin_slot(mgr: Manager&, pidx: i64) {
    if pidx < 0 || pidx >= mgr.players.len { return; }
    let slot = mgr.players[pidx].skin_slot;
    mgr.players[pidx].skin_slot = -1;
    if slot >= 0 && slot < mgr.skins.len
        && !pltyp_skin_slot_in_use(mgr, slot, pidx)
        && !pltyp_skin_slot_in_free(mgr, slot) {
        reset_skin_data(mgr.skins[slot]);
        mgr.skin_free.push(slot);
    }
}

fn set_skin_textures(mgr: Manager&, pidx: i64, tex_val: const u8[:], tex_sig: const u8[:]) -> i32 {
    let slot = ensure_skin_slot(mgr, pidx);
    if slot < 0 || slot >= mgr.skins.len { return -1; }
    let sd .= mgr.skins[slot];
    sd.skin_tex_val.clear();
    let nv = if tex_val.len < 1024 { tex_val.len } else { 1024 };
    for i in nv { sd.skin_tex_val.push(tex_val[i]); }
    sd.skin_tex_sig.clear();
    let ns = if tex_sig.len < 1024 { tex_sig.len } else { 1024 };
    for i in ns { sd.skin_tex_sig.push(tex_sig[i]); }
    return slot;
}

fn set_skin_rgba(mgr: Manager&, pidx: i64, rgba: const u8[:], width: u32, height: u32, slim: bool) -> i32 {
    if width == 0 || height == 0 || width > 256 || height > 256 { return -1; }
    let expected = (width as i64) * height * 4;
    if expected > 16384 || rgba.len != expected { return -1; }
    let slot = ensure_skin_slot(mgr, pidx);
    if slot < 0 || slot >= mgr.skins.len { return -1; }
    let sd .= mgr.skins[slot];
    sd.skin_rgba.clear();
    let n = if rgba.len < 16384 { rgba.len } else { 16384 };
    for i in n { sd.skin_rgba.push(rgba[i]); }
    sd.skin_width = width;
    sd.skin_height = height;
    sd.skin_slim = slim;
    return slot;
}

fn set_cape_rgba(
    mgr:     Manager&,
    pidx:    i64,
    rgba:    const u8[:],
    width:   u32,
    height:  u32,
    cape_id: const u8[:],
) -> i32 {
    if width == 0 || height == 0 || width > 256 || height > 256 { return -1; }
    let expected = (width as i64) * height * 4;
    if expected > 8192 || rgba.len != expected { return -1; }
    let slot = ensure_skin_slot(mgr, pidx);
    if slot < 0 || slot >= mgr.skins.len { return -1; }
    let sd .= mgr.skins[slot];
    sd.cape_rgba.clear();
    let n = if rgba.len < 8192 { rgba.len } else { 8192 };
    for i in n { sd.cape_rgba.push(rgba[i]); }
    sd.cape_width = width;
    sd.cape_height = height;
    sd.cape_id.clear();
    let nc = if cape_id.len < 64 { cape_id.len } else { 64 };
    for i in nc { sd.cape_id.push(cape_id[i]); }
    return slot;
}

fn copy_name(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn copy_cause(dst: u8[..24]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 24 { src.len } else { 24 };
    for i in n { dst.push(src[i]); }
}

fn copy_death_msg(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 128 { src.len } else { 128 };
    for i in n { dst.push(src[i]); }
}

// Centralized player mechanics profile helpers (driven by server mechanics.mode, never client edition).
const CLEARED_FIRE_TICKS_JAVA:    i32 = -20;
const CLEARED_FIRE_TICKS_BEDROCK: i32 = 0;

fn uses_java_player_mechanics() -> bool {
    return !combat::is_bedrock_mechanics();
}

fn cleared_fire_ticks_for() -> i32 {
    return if uses_java_player_mechanics() { CLEARED_FIRE_TICKS_JAVA } else { CLEARED_FIRE_TICKS_BEDROCK };
}

fn initial_fire_ticks_for_edition() -> i32 {
    return cleared_fire_ticks_for();
}
