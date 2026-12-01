// Player bed/sleep interactions, respawn, environment ticks, and per-tick vitals update.
namespace player;

import std;
import math;
import core.version;
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import world.world;
import world.hunger;
import entity.player.types;
import entity.player.effects;
import entity.player.vitals_damage;

fn is_straw_bed_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    return blocks::props(id).name == "minecraft:straw_bed";
}

fn is_bed_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    let name = blocks::props(id).name;
    return name == "minecraft:straw_bed" || ends_with(name, "_bed");
}

// Vanilla 26.3 bed / straw_bed sleep interaction:
// Always sets the player's respawn point; enters sleep when night/storm & alive & non-spectator,
// incrementing the Java 26.3 `times_slept_in_straw_bed` stat when sleeping in a straw_bed.
fn start_sleep(
    p:                 Player&,
    bed_x:             i32,
    bed_y:             i32,
    bed_z:             i32,
    block_id:          u16,
    is_night_or_storm: bool,
) -> bool {
    if !is_bed_block(block_id) { return false; }
    p.has_respawn_point = true;
    p.respawn_x = bed_x + 0.5;
    p.respawn_y = bed_y + 1.0;
    p.respawn_z = bed_z + 0.5;
    if !p.alive || p.gamemode == 3 || !is_night_or_storm {
        return false;
    }
    p.sleeping = true;
    p.sleep_ticks = 0;
    let is_straw = is_straw_bed_block(block_id);
    p.sleeping_in_straw_bed = is_straw;
    if is_straw {
        p.times_slept_in_straw_bed++;
    }
    return true;
}

fn wake_up(p: Player&) {
    p.sleeping = false;
    p.sleep_ticks = 0;
    p.sleeping_in_straw_bed = false;
}

// --- PL6: Java 26.3 Gamemode Abilities & State Transitions ---

struct PlayerAbilities {
    invulnerable: bool = false,
    flying:       bool = false,
    may_fly:      bool = false,
    instabuild:   bool = false,
    may_build:    bool = true,
    fly_speed:    f32  = 0.05,
    walk_speed:   f32  = 0.1,
    flags_byte:   u8   = 0,
}

fn abilities_for_gamemode(gamemode: i32, currently_flying: bool) -> PlayerAbilities {
    var ab = PlayerAbilities {};
    if gamemode == 1 {
        ab.invulnerable = true;
        ab.may_fly = true;
        ab.flying = currently_flying;
        ab.instabuild = true;
        ab.may_build = true;
    } else if gamemode == 2 {
        ab.may_build = false;
    } else if gamemode == 3 {
        ab.invulnerable = true;
        ab.may_fly = true;
        ab.flying = true;
        ab.instabuild = false;
        ab.may_build = false;
    }
    var flags: u8 = 0;
    if ab.invulnerable { flags = flags | 0x01; }
    if ab.flying { flags = flags | 0x02; }
    if ab.may_fly { flags = flags | 0x04; }
    if ab.instabuild { flags = flags | 0x08; }
    ab.flags_byte = flags;
    return ab;
}

fn set_player_gamemode(p: Player&, new_gm: i32) -> bool {
    if new_gm < 0 || new_gm > 3 { return false; }
    if p.gamemode == new_gm { return false; }
    p.previous_gamemode = p.gamemode;
    p.gamemode = new_gm;
    if new_gm == 3 {
        p.flying = true;
        p.on_fire = false;
        p.fire_ticks = 0;
        p.air_supply = MAX_AIR_SUPPLY;
        p.fall_distance = 0.0;
    } else if new_gm == 1 {
        p.on_fire = false;
        p.fire_ticks = 0;
        p.air_supply = MAX_AIR_SUPPLY;
        p.fall_distance = 0.0;
    } else {
        p.flying = false;
    }
    p.meta_dirty = true;
    return true;
}

fn respawn(p: Player&, sx: f64, sy: f64, sz: f64) {
    clear_effects(p);
    p.x = sx;
    p.y = sy;
    p.z = sz;
    p.health = p.max_health;
    p.last_damage_absorbed_only = false;
    p.alive = true;
    p.death_ticks = 0;
    p.on_ground = true;
    p.sneaking = false;
    p.sprinting = false;
    p.swimming = false;
    p.sleeping = false;
    p.sleep_ticks = 0;
    p.sleeping_in_straw_bed = false;
    p.on_fire = false;
    p.breathing = true;
    p.air_supply = MAX_AIR_SUPPLY;
    p.fire_ticks = if p.edition == version::Edition.Java { -20 } else { 0 };
    p.input_flags = 0;
    p.motion_x = 0.0;
    p.motion_y = if p.edition == version::Edition.Java { java_ground_motion_y() } else { 0.0 };
    p.motion_z = 0.0;
    p.lava_tick_cooldown = 0;
    p.void_tick_cooldown = 0;
    p.fall_distance = 0.0;
    p.last_fall_distance = 0.0;
    p.last_airborne_ns = 0;
    p.invuln_ticks = 20;
    p.hurt_time = 0;
    p.attack_ticks = 0;
    p.hunger_state = hunger::HungerState {};
    p.last_damage_cause.clear();
    p.last_attacker.clear();
    p.pending_death_msg.clear();
    mark_server_teleport(p, sx, sy, sz, 1000000000);
}

fn respawn_at_spawn_or_bed(p: Player&, world_sx: f64, world_sy: f64, world_sz: f64) {
    if p.has_respawn_point {
        respawn(p, p.respawn_x, p.respawn_y, p.respawn_z);
    } else {
        respawn(p, world_sx, world_sy, world_sz);
    }
}

fn is_cactus_state(id: u16) -> bool {
    return id >= blocks::CACTUS && id < blocks::CACTUS + 16;
}

fn is_player_touching_cactus(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    let min_x = floor(x - 0.35) as i32;
    let max_x = floor(x + 0.35) as i32;
    let min_y = floor(y - 0.08) as i32;
    let max_y = floor(y + 1.75) as i32;
    let min_z = floor(z - 0.35) as i32;
    let max_z = floor(z + 0.35) as i32;
    var bx = min_x;
    while bx <= max_x {
        var by = min_y;
        while by <= max_y {
            var bz = min_z;
            while bz <= max_z {
                if is_cactus_state(world::get_block(w, bx, by, bz)) {
                    return true;
                }
                bz++;
            }
            by++;
        }
        bx++;
    }
    return false;
}

var g_fire_default_state: u16 = 0;

fn is_fire_state(id: u16) -> bool {
    if id == 0 || blocks::is_air_like(id) { return false; }
    if g_fire_default_state == 0 {
        g_fire_default_state = blocks::id_by_name("minecraft:fire");
    }
    return g_fire_default_state != 0 && blocks::default_state_id(id) == g_fire_default_state;
}

// Fire's inside-block effect uses the player's actual body AABB, not only the
// supporting block. This scans the occupied block cells and leaves soul fire,
// campfires and other hot blocks out until their own oracle fixtures exist.
fn is_player_touching_fire(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    let min_x = floor(x - 0.3) as i32;
    let max_x = floor(x + 0.3) as i32;
    let min_y = floor(y) as i32;
    let max_y = floor(y + 1.8 - 0.001) as i32;
    let min_z = floor(z - 0.3) as i32;
    let max_z = floor(z + 0.3) as i32;
    var bx = min_x;
    while bx <= max_x {
        var by = min_y;
        while by <= max_y {
            var bz = min_z;
            while bz <= max_z {
                if is_fire_state(world::get_block(w, bx, by, bz)) { return true; }
                bz++;
            }
            by++;
        }
        bx++;
    }
    return false;
}

// Java ServerPlayer keeps deltaMovement separately from accepted position
// packets. These grounded/lava vectors and float32 airborne gravity/drag are
// measured from the 26.3 oracle; this function does not integrate position.
fn java_ground_motion_y() -> f64 {
    let gravity:  f64 = 0.08;
    let drag_f32: f32 = 0.98;
    let drag:     f64 = drag_f32;
    return -gravity * drag;
}

fn apply_player_motion_from_column(p: Player&, feet_id: u16, body_id: u16, eye_id: u16) {
    if blocks::is_lava(feet_id) || blocks::is_lava(body_id) || blocks::is_lava(eye_id) {
        p.motion_y = -0.02;
        return;
    }
    if blocks::is_water(feet_id) || blocks::is_water(body_id) || blocks::is_water(eye_id) {
        // Measured for the fire-extinguish fixture's 0.8888889 fluid height.
        // Other fluid heights/flowing-water vectors remain a separate oracle scope.
        p.motion_y = -0.005;
        return;
    }
    let gravity:  f64 = 0.08;
    let drag_f32: f32 = 0.98;
    let drag:     f64 = drag_f32;
    if p.on_ground { p.motion_y = -gravity * drag; }
    else { p.motion_y = (p.motion_y - gravity) * drag; }
}

fn tick_player_motion(p: Player&, w: world::World&) {
    if p.edition != version::Edition.Java || !p.online || !p.alive { return; }
    let bx = floor(p.x) as i32;
    let by = floor(p.y) as i32;
    let bz = floor(p.z) as i32;
    let feet_id = world::get_block(w, bx, by, bz);
    let body_y = floor(p.y + 0.9) as i32;
    let body_id = if body_y == by { feet_id } else { world::get_block(w, bx, body_y, bz) };
    let eye_y = floor(p.y + 1.62) as i32;
    let eye_id = if eye_y == body_y {
        body_id
    } else if eye_y == by {
        feet_id
    } else {
        world::get_block(w, bx, eye_y, bz)
    };
    apply_player_motion_from_column(p, feet_id, body_id, eye_id);
}

fn tick_player_motion_and_environment(p: Player&, w: world::World&) -> EnvTickOutcome {
    if p.edition == version::Edition.Java && p.online && p.alive {
        let bx = floor(p.x) as i32;
        let by = floor(p.y) as i32;
        let bz = floor(p.z) as i32;
        let feet_id = world::get_block(w, bx, by, bz);
        let mid_y = floor(p.y + 0.9) as i32;
        let mid_id = if mid_y == by { feet_id } else { world::get_block(w, bx, mid_y, bz) };
        let head_y = floor(p.y + 1.62) as i32;
        let head_id = if head_y == mid_y {
            mid_id
        } else if head_y == by {
            feet_id
        } else {
            world::get_block(w, bx, head_y, bz)
        };
        apply_player_motion_from_column(p, feet_id, mid_id, head_id);
        return tick_player_environment_cached(p, w, true, by, feet_id, mid_y, mid_id, head_y, head_id);
    }
    return tick_player_environment_cached(p, w, false, 0, 0, 0, 0, 0, 0);
}

// Per-player environment tick: swimming AABB, air supply/drowning, fire/lava, cactus/magma, and void damage.
// Mirrors internal/player/effects.go TickEnvironment + vanilla void damage.
fn tick_player_environment(p: Player&, w: world::World&) -> EnvTickOutcome {
    return tick_player_environment_cached(p, w, false, 0, 0, 0, 0, 0, 0);
}

fn tick_player_environment_cached(
    p:              Player&,
    w:              world::World&,
    has_col_cache:  bool,
    cached_feet_y:  i32,
    cached_feet_id: u16,
    cached_mid_y:   i32,
    cached_mid_id:  u16,
    cached_head_y:  i32,
    cached_head_id: u16,
) -> EnvTickOutcome {
    var out = EnvTickOutcome {};
    if !p.online || !p.alive || p.health <= 0.0 { return out; }

    // 0. Void damage (below y = -64, 4 HP every 10 ticks; even affects survival/adventure/creative except spectator).
    if p.y < VOID_DAMAGE_Y && p.gamemode != 3 {
        if p.void_tick_cooldown <= 0 {
            out.damage += 4.0;
            p.void_tick_cooldown = 10;
            out.died = apply_env_damage(p, 4.0, "void", true);
            out.meta_changed = true;
            if out.died { return out; }
        } else {
            p.void_tick_cooldown--;
        }
    } else {
        p.void_tick_cooldown = 0;
    }

    // Creative / Spectator do not drown or burn.
    if p.gamemode == 1 || p.gamemode == 3 {
        let cleared_fire_ticks: i32 = if p.edition == version::Edition.Java { -20 } else { 0 };
        if p.air_supply != MAX_AIR_SUPPLY || !p.breathing || p.on_fire || p.fire_ticks != cleared_fire_ticks {
            p.air_supply = MAX_AIR_SUPPLY;
            p.breathing = true;
            p.on_fire = false;
            p.fire_ticks = cleared_fire_ticks;
            p.lava_tick_cooldown = 0;
            out.meta_changed = true;
        }
        let want_swim = resolve_swim_state(w, p.x, p.y, p.z, p.sprinting, p.swimming);
        if p.swimming != want_swim {
            p.swimming = want_swim;
            out.meta_changed = true;
        }
        return out;
    }

    // Java zero is a valid intermediate recovery value, not an uninitialized
    // supply. Preserve the existing Bedrock path until its oracle is available.
    if p.edition != version::Edition.Java && p.air_supply == 0 && p.breathing {
        p.air_supply = MAX_AIR_SUPPLY;
    }

    let bx = floor(p.x) as i32;
    let bz = floor(p.z) as i32;
    let feet_y = floor(p.y) as i32;
    let body_y = floor(p.y + 0.4) as i32;
    let eye_offset = if p.swimming { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    let eye_y = floor(p.y + eye_offset) as i32;

    let feet_id = if has_col_cache && feet_y == cached_feet_y {
        cached_feet_id
    } else {
        world::get_block(w, bx, feet_y, bz)
    };
    let body_id = if body_y == feet_y {
        feet_id
    } else if has_col_cache && body_y == cached_mid_y {
        cached_mid_id
    } else if has_col_cache && body_y == cached_head_y {
        cached_head_id
    } else {
        world::get_block(w, bx, body_y, bz)
    };
    let eye_id = if eye_y == body_y {
        body_id
    } else if eye_y == feet_y {
        feet_id
    } else if has_col_cache && eye_y == cached_head_y {
        cached_head_id
    } else if has_col_cache && eye_y == cached_mid_y {
        cached_mid_id
    } else {
        world::get_block(w, bx, eye_y, bz)
    };

    let in_water = blocks::is_water(feet_id) || blocks::is_water(body_id) || is_player_in_water(w, p.x, p.y, p.z);
    let eye_in_water = blocks::is_water(eye_id);
    let in_lava = blocks::is_lava(feet_id) || blocks::is_lava(body_id) || blocks::is_lava(eye_id);
    let has_fire_res = has_effect(p, EFFECT_FIRE_RESISTANCE);

    if in_water {
        p.fall_distance = 0.0;
    }

    // 1. Water swimming state transition
    let want_swim = resolve_swim_state(w, p.x, p.y, p.z, p.sprinting, p.swimming);
    if p.swimming != want_swim {
        p.swimming = want_swim;
        out.meta_changed = true;
    }

    var dmg:   f32      = 0.0;
    var cause: u8[..24] = "";

    // 2. Underwater air supply & drowning (bubble columns refill air)
    let can_breathe_underwater = has_effect(p, EFFECT_WATER_BREATHING)
        || has_effect(p, EFFECT_CONDUIT_POWER)
        || has_effect(p, EFFECT_BREATH_OF_THE_NAUTILUS)
        || blocks::is_bubble_column(eye_id);
    if eye_in_water && !can_breathe_underwater {
        if p.breathing {
            p.breathing = false;
            out.meta_changed = true;
        }
        p.air_supply--;
        if p.air_supply <= -20 {
            p.air_supply = 0;
            dmg += 2.0;
            copy_cause(cause, "drown");
            out.meta_changed = true;
        } else if p.air_supply >= 0 && (p.air_supply % 10) == 0 {
            out.meta_changed = true;
        }
    } else {
        if !p.breathing {
            p.breathing = true;
            out.meta_changed = true;
        }
        if p.air_supply < MAX_AIR_SUPPLY {
            p.air_supply += 4;
            if p.air_supply >= MAX_AIR_SUPPLY {
                p.air_supply = MAX_AIR_SUPPLY;
                out.meta_changed = true;
            } else if (p.air_supply % 12) == 0 {
                out.meta_changed = true;
            }
        }
    }

    // 3. Water extinguishes fire immediately
    if in_water || eye_in_water {
        let cleared_fire_ticks: i32 = if p.edition == version::Edition.Java { -20 } else { 0 };
        if p.fire_ticks != cleared_fire_ticks || p.on_fire {
            if p.on_fire {
                out.fire_extinguished = true;
                out.meta_changed = true;
            }
            p.fire_ticks = cleared_fire_ticks;
            p.on_fire = false;
        }
    }

    // 4. Lava contact damage & fire ignition (4 HP per 10 ticks + 15s fire)
    if in_lava {
        if !has_fire_res {
            p.fire_ticks = 300;
            if !p.on_fire {
                p.on_fire = true;
                out.meta_changed = true;
            }
            if p.lava_tick_cooldown > 0 { p.lava_tick_cooldown--; }
            if p.lava_tick_cooldown <= 0 {
                dmg += 4.0;
                copy_cause(cause, "lava");
                p.lava_tick_cooldown = 10;
            }
        }
    } else {
        p.lava_tick_cooldown = 0;
    }

    // 5. Java physical fire contact and residual burning. The oracle shows
    // one in_fire attempt per inside-block tick, a -20..-1 contact timer,
    // 8-second ignition at zero, and on_fire attempts on 20-tick boundaries.
    // in_fire respects armor; on_fire is tagged to bypass armor. Both share
    // the normal 10-tick hurt immunity rather than aggregate environmental damage.
    // Fire Resistance rejects fire damage, not the physical ignition effect.
    // The 26.3 resistant-contact oracle still reaches 160 ticks at ignition
    // and burns visually until water extinguishes it.
    let in_fire = p.edition == version::Edition.Java && !in_lava && !in_water && !eye_in_water
        && is_player_touching_fire(w, p.x, p.y, p.z);
    if p.edition == version::Edition.Java {
        if p.fire_ticks > 0 && (!in_lava || has_fire_res) {
            if !has_fire_res && dmg == 0.0 && p.on_fire && (p.fire_ticks % 20) == 0 {
                let dealt = apply_damage_with_epf_cause(p, 1.0, false, true, 0, "on_fire");
                if dealt > 0.0 {
                    out.damage += dealt as f32;
                    copy_cause(out.damage_cause, "on_fire");
                    out.died = !p.alive;
                }
            }
            p.fire_ticks--;
            if p.fire_ticks == 0 && p.on_fire {
                p.on_fire = false;
                out.meta_changed = true;
            }
        }
        if in_fire {
            if p.fire_ticks < 0 {
                p.fire_ticks++;
                if p.fire_ticks == 0 {
                    p.fire_ticks = 160;
                    p.on_fire = true;
                    out.meta_changed = true;
                }
            } else if !p.on_fire {
                p.fire_ticks = 160;
                p.on_fire = true;
                out.meta_changed = true;
            } else {
                // Java 26.3 BaseFireBlock draws an increment in [1, 2]
                // from the level RNG after the normal burn decrement.
                // The subsequent 8-second ignition extends, never shortens.
                p.fire_ticks += 1 + w.rng_state.rand_int(2) as i32;
                if p.fire_ticks < 160 { p.fire_ticks = 160; }
            }
            if !has_fire_res && dmg == 0.0 && out.damage == 0.0 && p.alive {
                let dealt = apply_damage_with_epf_cause(p, 1.0, false, false, 0, "in_fire");
                if dealt > 0.0 {
                    out.damage += dealt as f32;
                    copy_cause(out.damage_cause, "in_fire");
                    out.died = !p.alive;
                }
            }
        } else {
            // Interrupted dry contact does not accumulate toward ignition.
            // Keep a positive residual burn until it naturally expires.
            if !in_lava && p.fire_ticks <= 0 {
                p.fire_ticks = -20;
            }
        }
    } else {
        // Preserve the unverified Bedrock fire arithmetic until BDS evidence exists.
        if p.fire_ticks > 0 {
            if !in_lava || has_fire_res { p.fire_ticks--; }
            if !in_lava && (p.fire_ticks % 20) == 0 && !has_fire_res {
                dmg += 1.0;
                if cause.len == 0 { copy_cause(cause, "fire"); }
            }
            if p.fire_ticks == 0 && p.on_fire {
                p.on_fire = false;
                out.meta_changed = true;
            }
        }
    }

    // 6. Cactus contact damage (1.0 HP every 10 ticks, vanilla 1:1)
    if p.invuln_ticks <= 0 && is_player_touching_cactus(w, p.x, p.y, p.z) {
        dmg += 1.0;
        p.invuln_ticks = 10;
        if cause.len == 0 { copy_cause(cause, "cactus"); }
    }

    // 7. Magma block floor damage (1.0 HP every 10 ticks unless sneaking or Fire Resistance)
    if dmg == 0.0 && p.invuln_ticks <= 0 && p.on_ground && !p.sneaking && !has_fire_res {
        let under_y = floor(p.y - 0.08) as i32;
        let under_blk = if under_y == feet_y { feet_id } else { world::get_block(w, bx, under_y, bz) };
        if under_blk == blocks::MAGMA_BLOCK {
            dmg += 1.0;
            p.invuln_ticks = 10;
            if cause.len == 0 { copy_cause(cause, "hotFloor"); }
        }
    }

    if dmg > 0.0 {
        let res_dmg = combat::after_resistance(dmg, resistance_level(p)) as f32;
        if res_dmg > 0.0 {
            // Distinguish isolated drowning from aggregated environmental damage.
            // This is a feedback classification only; air and damage arithmetic stay unchanged.
            out.drowning_only = cause == "drown" && dmg == 2.0 && out.damage == 0.0;
            out.damage += res_dmg;
            copy_cause(out.damage_cause, cause);
            if cause == "cactus" || cause == "hotFloor" {
                p.pending_hurt = true;
                p.pending_hurt_yaw = 0.0;
            }
            out.died = apply_env_damage(p, res_dmg, cause, false);
        }
    }
    return out;
}

// --- PL1: Java 26.3 Player Movement, Gravity, Friction, Swimming, Climbing, Elytra & T+1 Motion Sync ---

// Exact Java 26.3 grounded resting deltaMovement.y = -0.08 * (f32)0.98 = -0.0784000015258789.
fn java_ground_motion_y() -> f64 {
    let gravity:  f64 = 0.08;
    let drag_f32: f32 = 0.98;
    let drag:     f64 = drag_f32;
    return -gravity * drag;
}

// Vanilla Java 26.3 block slipperiness (BlockBehaviour.getFriction).
fn block_slipperiness(id: u16) -> f32 {
    if id == blocks::ICE { return 0.98; }
    if blocks::is_air_like(id) { return 0.6; }
    let name = blocks::props(id).name;
    if name == "minecraft:packed_ice" || name == "minecraft:frosted_ice" { return 0.98; }
    if name == "minecraft:blue_ice" { return 0.989; }
    if name == "minecraft:slime_block" { return 0.8; }
    return 0.6;
}

fn is_climbable_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    let name = blocks::props(id).name;
    return name == "minecraft:ladder"
        || name == "minecraft:vine"
        || name == "minecraft:scaffolding"
        || name == "minecraft:weeping_vines"
        || name == "minecraft:weeping_vines_plant"
        || name == "minecraft:twisting_vines"
        || name == "minecraft:twisting_vines_plant"
        || name == "minecraft:cave_vines"
        || name == "minecraft:cave_vines_plant";
}

fn is_wearing_usable_elytra(p: Player&) -> bool {
    let chest = p.inventory[SLOT_CHESTPLATE];
    if item::is_empty(chest) { return false; }
    let pr = item::props(chest.item_id);
    if pr.name != "minecraft:elytra" { return false; }
    // Elytra breaks at durability 1 remaining (432 max durability -> 431 damage).
    if chest.durability >= 431 {
        return false;
    }
    return true;
}

fn can_start_elytra_glide(p: Player&, w: world::World&) -> bool {
    if !p.alive || p.on_ground || p.flying || p.swimming || p.gamemode == 3 {
        return false;
    }
    if has_effect(p, EFFECT_LEVITATION) { return false; }
    if !is_wearing_usable_elytra(p) { return false; }
    if is_player_in_water(w, p.x, p.y, p.z) { return false; }
    return true;
}

// Vanilla Java 26.3 Elytra fall-flying velocity step (LivingEntity.updateFallFlyingMovement).
fn tick_elytra_motion(p: Player&) {
    let pitch_rad = (p.pitch as f64) * 3.141592653589793 / 180.0;
    let yaw_rad = (p.yaw as f64) * 3.141592653589793 / 180.0;
    let look_x = -sin(yaw_rad) * cos(pitch_rad);
    let look_y = -sin(pitch_rad);
    let look_z = cos(yaw_rad) * cos(pitch_rad);
    let horiz_look = sqrt(look_x * look_x + look_z * look_z);
    let horiz_vel = sqrt(p.motion_x * p.motion_x + p.motion_z * p.motion_z);
    let cos_p = cos(pitch_rad);
    let cos_p2 = cos_p * cos_p;
    let gravity: f64 = if has_effect(p, EFFECT_SLOW_FALLING) && p.motion_y <= 0.0 { 0.01 } else { 0.08 };

    var vx = p.motion_x;
    var vy = p.motion_y + gravity * (-1.0 + cos_p2 * 0.75);
    var vz = p.motion_z;

    if vy < 0.0 && horiz_look > 0.0 {
        let lift = vy * -0.1 * cos_p2;
        vx += look_x * lift / horiz_look;
        vy += lift;
        vz += look_z * lift / horiz_look;
    }
    if pitch_rad < 0.0 && horiz_look > 0.0 {
        let dive = horiz_vel * (-sin(pitch_rad)) * 0.04;
        vx += -look_x * dive / horiz_look;
        vy += dive * 3.2;
        vz += -look_z * dive / horiz_look;
    }
    if horiz_look > 0.0 {
        vx += (look_x / horiz_look * horiz_vel - vx) * 0.1;
        vz += (look_z / horiz_look * horiz_vel - vz) * 0.1;
    }

    p.motion_x = vx * 0.99;
    p.motion_y = vy * 0.98;
    p.motion_z = vz * 0.99;
    p.fall_distance = 0.0;
}

// Effective horizontal move speed factor for sneaking (0.3x) and sprinting (1.3x).
fn effective_move_speed_factor(p: Player&) -> f64 {
    var factor = movement_speed_multiplier(p);
    if p.sneaking {
        factor *= 0.3;
    } else if p.sprinting && hunger::can_sprint(p.hunger_state) && !has_effect(p, EFFECT_BLINDNESS) {
        factor *= 1.3;
    }
    return factor;
}

// Tick authoritative Java 26.3 player deltaMovement & T+1 motion_dirty tracking.
fn tick_player_motion(p: Player&, w: world::World&) {
    if !p.online || !p.alive { return; }
    let prev_x = p.motion_x;
    let prev_y = p.motion_y;
    let prev_z = p.motion_z;

    let bx = floor(p.x) as i32;
    let by = floor(p.y) as i32;
    let bz = floor(p.z) as i32;
    let feet_id = world::get_block(w, bx, by, bz);
    let body_y = floor(p.y + 0.9) as i32;
    let body_id = if body_y == by { feet_id } else { world::get_block(w, bx, body_y, bz) };
    let eye_y = floor(p.y + 1.62) as i32;
    let eye_id = if eye_y == body_y {
        body_id
    } else if eye_y == by {
        feet_id
    } else {
        world::get_block(w, bx, eye_y, bz)
    };

    if p.elytra_flying {
        if p.on_ground || p.flying || is_player_in_water(w, p.x, p.y, p.z) || !is_wearing_usable_elytra(p) {
            p.elytra_flying = false;
        } else {
            tick_elytra_motion(p);
            if p.motion_x != prev_x || p.motion_y != prev_y || p.motion_z != prev_z {
                p.motion_dirty = true;
            }
            return;
        }
    }

    let in_lava = blocks::is_lava(feet_id) || blocks::is_lava(body_id) || blocks::is_lava(eye_id);
    let in_water = blocks::is_water(feet_id) || blocks::is_water(body_id) || blocks::is_water(eye_id);

    if in_lava {
        p.climbing = false;
        p.motion_x *= 0.5;
        p.motion_z *= 0.5;
        p.motion_y = -0.02;
    } else if in_water {
        p.climbing = false;
        let drag: f64 = if p.sprinting || p.swimming { 0.9 } else { 0.8 };
        p.motion_x *= drag;
        p.motion_z *= drag;
        p.motion_y = -0.005;
    } else if is_climbable_block(feet_id) {
        p.climbing = true;
        p.fall_distance = 0.0;
        if p.motion_x < -0.15 { p.motion_x = -0.15; }
        if p.motion_x > 0.15 { p.motion_x = 0.15; }
        if p.motion_z < -0.15 { p.motion_z = -0.15; }
        if p.motion_z > 0.15 { p.motion_z = 0.15; }
        if p.sneaking {
            if p.motion_y < 0.0 { p.motion_y = 0.0; }
        } else if p.motion_y < -0.15 {
            p.motion_y = -0.15;
        }
    } else {
        p.climbing = false;
        let drag_f32: f32 = 0.98;
        let drag:     f64 = drag_f32;
        let gravity:  f64 = if has_effect(p, EFFECT_SLOW_FALLING) && p.motion_y <= 0.0 { 0.01 } else { 0.08 };
        if p.on_ground {
            let under_id = world::get_block(w, bx, floor(p.y - 0.500001) as i32, bz);
            let slip: f64 = block_slipperiness(under_id);
            let hdrag = slip * 0.91;
            p.motion_x *= hdrag;
            p.motion_z *= hdrag;
            p.motion_y = -gravity * drag;
        } else {
            p.motion_x *= 0.91;
            p.motion_z *= 0.91;
            p.motion_y = (p.motion_y - gravity) * drag;
        }
    }

    if abs(p.motion_x) < 0.003 { p.motion_x = 0.0; }
    if abs(p.motion_z) < 0.003 { p.motion_z = 0.0; }
    if p.motion_x != prev_x || p.motion_y != prev_y || p.motion_z != prev_z {
        p.motion_dirty = true;
    }
}

fn tick_environment(mgr: Manager&, w: world::World&) -> i32 {
    var affected: i32 = 0;
    for &p in mgr.players {
        let res = tick_player_environment(p, w);
        if res.meta_changed || res.damage > 0.0 || res.died {
            affected++;
        }
    }
    return affected;
}

fn tick_all(mgr: Manager&, difficulty: i32) {
    tick_all_with_rules(mgr, difficulty, true);
}

// --- PL5: Player Action Exhaustion Helpers (Survival & Adventure) ---

fn exhaust_player_move(p: Player&, dist: f32) {
    if p.gamemode != 0 && p.gamemode != 2 { return; }
    hunger::exhaust_move(p.hunger_state, dist, p.sprinting, p.swimming);
}

fn exhaust_player_jump(p: Player&) {
    if p.gamemode != 0 && p.gamemode != 2 { return; }
    hunger::exhaust_jump(p.hunger_state, p.sprinting);
}

fn exhaust_player_attack(p: Player&) {
    if p.gamemode != 0 && p.gamemode != 2 { return; }
    hunger::exhaust_attack(p.hunger_state);
}

fn exhaust_player_break_block(p: Player&) {
    if p.gamemode != 0 && p.gamemode != 2 { return; }
    hunger::exhaust_break_block(p.hunger_state);
}

fn tick_all_with_rules(mgr: Manager&, difficulty: i32, natural_regeneration: bool) {
    for &p in mgr.players {
        if !p.online || !p.alive { continue; }
        if p.invuln_ticks > 0 { p.invuln_ticks--; }
        if p.hurt_time > 0 { p.hurt_time--; }
        if p.shield_disable_ticks > 0 { p.shield_disable_ticks--; }
        if p.gamemode != 3 && p.attack_ticks < 1000 { p.attack_ticks++; }
        if p.sleeping { p.sleep_ticks++; }

        let can_hunger = p.gamemode == 0 || p.gamemode == 2;
        var any_expired = false;
        for &eff in p.effects {
            if eff.duration_ticks <= 0 {
                any_expired = true;
                continue;
            }
            let shift = if eff.amplifier > 5 { 5 } else { eff.amplifier as i32 };
            if eff.effect_id == EFFECT_REGEN {
                var iv = 50 >> shift;
                if iv < 1 { iv = 1; }
                if eff.duration_ticks % iv == 0 && p.health < p.max_health {
                    p.health += 1.0;
                    if p.health > p.max_health { p.health = p.max_health; }
                    p.last_damage_absorbed_only = false;
                }
            } else if eff.effect_id == EFFECT_POISON {
                var iv = 25 >> shift;
                if iv < 1 { iv = 1; }
                if eff.duration_ticks % iv == 0 && p.health > 1.0 && p.gamemode != 1 && p.gamemode != 3 {
                    if p.absorption > 0.0 {
                        let _ = apply_absorbed_health_loss(p, 1.0);
                        if p.health < 1.0 { p.health = 1.0; }
                    } else {
                        p.health -= 1.0;
                        if p.health < 1.0 { p.health = 1.0; }
                        p.last_damage_absorbed_only = false;
                    }
                }
            } else if eff.effect_id == EFFECT_ABSORPTION {
                if p.absorption <= 0.0 {
                    eff.duration_ticks = 0;
                    any_expired = true;
                    continue;
                }
            } else if eff.effect_id == EFFECT_WITHER {
                var iv = 40 >> shift;
                if iv < 1 { iv = 1; }
                if eff.duration_ticks % iv == 0 && p.gamemode != 1 && p.gamemode != 3 {
                    let _ = apply_env_damage(p, 1.0, "wither", false);
                }
            } else if eff.effect_id == EFFECT_HUNGER {
                if can_hunger {
                    let lvl = (eff.amplifier as i32) + 1;
                    hunger::add_exhaustion(p.hunger_state, 0.005 * lvl);
                }
            } else if eff.effect_id == EFFECT_SATURATION {
                if can_hunger {
                    let lvl = (eff.amplifier as i32) + 1;
                    hunger::eat(p.hunger_state, lvl, 2.0 * lvl);
                }
            }
            eff.duration_ticks--;
            if eff.duration_ticks <= 0 { any_expired = true; }
            if !p.alive { break; }
        }
        if any_expired {
            compact_expired_effects(p);
        }

        if p.alive && can_hunger {
            if p.sprinting && p.hunger_state.food <= 6 {
                p.sprinting = false;
                p.swimming = false;
            }
            let hres = hunger::tick_with_rules(p.hunger_state, p.health, p.max_health, difficulty, combat::is_bedrock_mechanics(), natural_regeneration);
            if hres.health_delta != 0.0 {
                if hres.health_delta < 0.0 {
                    record_damage_cause(p, "starve", "");
                    let _ = apply_absorbed_health_loss(p, -hres.health_delta);
                } else {
                    p.health += hres.health_delta;
                    if p.health > p.max_health { p.health = p.max_health; }
                    p.last_damage_absorbed_only = false;
                }
                if p.health <= 0.0 {
                    finalize_player_death(p);
                }
            }
        }
    }
}
