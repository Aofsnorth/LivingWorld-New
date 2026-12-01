// Player bed/sleep interactions, respawn, environment ticks, and per-tick vitals update.
namespace player;

import std;
import math;
import gameplay.blocks;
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
    p.alive = true;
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
    p.fire_ticks = 0;
    p.lava_tick_cooldown = 0;
    p.void_tick_cooldown = 0;
    p.fall_distance = 0.0;
    p.last_fall_distance = 0.0;
    p.last_airborne_ns = 0;
    p.invuln_ticks = 20;
    p.hurt_time = 0;
    p.attack_ticks = 20;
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

// Per-player environment tick: swimming AABB, air supply/drowning, fire/lava, cactus/magma, and void damage.
// Mirrors internal/player/effects.go TickEnvironment + vanilla void damage.
fn tick_player_environment(p: Player&, w: world::World&) -> EnvTickOutcome {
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
        if p.air_supply != MAX_AIR_SUPPLY || !p.breathing || p.on_fire || p.fire_ticks != 0 {
            p.air_supply = MAX_AIR_SUPPLY;
            p.breathing = true;
            p.on_fire = false;
            p.fire_ticks = 0;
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

    if p.air_supply == 0 && p.breathing {
        p.air_supply = MAX_AIR_SUPPLY;
    }

    let bx = floor(p.x) as i32;
    let bz = floor(p.z) as i32;
    let feet_y = floor(p.y) as i32;
    let body_y = floor(p.y + 0.4) as i32;
    let eye_offset = if p.swimming { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    let eye_y = floor(p.y + eye_offset) as i32;

    let feet_id = world::get_block(w, bx, feet_y, bz);
    let body_id = world::get_block(w, bx, body_y, bz);
    let eye_id = world::get_block(w, bx, eye_y, bz);

    let in_water = blocks::is_water(feet_id) || blocks::is_water(body_id) || is_player_in_water(w, p.x, p.y, p.z);
    let eye_in_water = blocks::is_water(eye_id);
    let in_lava = blocks::is_lava(feet_id) || blocks::is_lava(body_id) || blocks::is_lava(eye_id);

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
        if p.fire_ticks > 0 || p.on_fire {
            p.fire_ticks = 0;
            p.on_fire = false;
            out.meta_changed = true;
        }
    }

    // 4. Lava contact damage & fire ignition (4 HP per 10 ticks + 15s fire)
    let has_fire_res = has_effect(p, EFFECT_FIRE_RESISTANCE);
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

    // 5. Residual fire ticks (1 HP every 20 ticks outside lava)
    if p.fire_ticks > 0 {
        // Active lava contact refreshes the timer to 300, as observed in Java.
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

    // 6. Cactus contact damage (1.0 HP every 10 ticks, vanilla 1:1)
    if p.invuln_ticks <= 0 && is_player_touching_cactus(w, p.x, p.y, p.z) {
        dmg += 1.0;
        p.invuln_ticks = 10;
        if cause.len == 0 { copy_cause(cause, "cactus"); }
    }

    // 7. Magma block floor damage (1.0 HP every 10 ticks unless sneaking or Fire Resistance)
    if dmg == 0.0 && p.invuln_ticks <= 0 && p.on_ground && !p.sneaking && !has_fire_res {
        let under_blk = world::get_block(w, bx, floor(p.y - 0.08) as i32, bz);
        if under_blk == blocks::MAGMA_BLOCK {
            dmg += 1.0;
            p.invuln_ticks = 10;
            if cause.len == 0 { copy_cause(cause, "hotFloor"); }
        }
    }

    if dmg > 0.0 {
        let res_dmg = combat::after_resistance(dmg, resistance_level(p)) as f32;
        if res_dmg > 0.0 {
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

fn tick_all_with_rules(mgr: Manager&, difficulty: i32, natural_regeneration: bool) {
    for &p in mgr.players {
        if !p.online || !p.alive { continue; }
        if p.invuln_ticks > 0 { p.invuln_ticks--; }
        if p.hurt_time > 0 { p.hurt_time--; }
        if p.attack_ticks < 1000 { p.attack_ticks++; }
        if p.sleeping { p.sleep_ticks++; }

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
                }
            } else if eff.effect_id == EFFECT_POISON {
                var iv = 25 >> shift;
                if iv < 1 { iv = 1; }
                if eff.duration_ticks % iv == 0 && p.health > 1.0 {
                    p.health -= 1.0;
                    if p.health < 1.0 { p.health = 1.0; }
                }
            } else if eff.effect_id == EFFECT_WITHER {
                var iv = 40 >> shift;
                if iv < 1 { iv = 1; }
                if eff.duration_ticks % iv == 0 && p.gamemode != 1 && p.gamemode != 3 {
                    let _ = apply_env_damage(p, 1.0, "wither", false);
                }
            } else if eff.effect_id == EFFECT_HUNGER {
                if p.gamemode == 0 {
                    let lvl = (eff.amplifier as i32) + 1;
                    hunger::add_exhaustion(p.hunger_state, 0.005 * lvl);
                }
            } else if eff.effect_id == EFFECT_SATURATION {
                if p.gamemode == 0 {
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

        if p.alive && p.gamemode == 0 {
            if p.sprinting && p.hunger_state.food <= 6 {
                p.sprinting = false;
                p.swimming = false;
            }
            let hres = hunger::tick_with_rules(p.hunger_state, p.health, p.max_health, difficulty, combat::is_bedrock_mechanics(), natural_regeneration);
            if hres.health_delta != 0.0 {
                if hres.health_delta < 0.0 {
                    record_damage_cause(p, "starve", "");
                }
                p.health += hres.health_delta;
                if p.health > p.max_health { p.health = p.max_health; }
                if p.health <= 0.0 {
                    finalize_player_death(p);
                }
            }
        }
    }
}
