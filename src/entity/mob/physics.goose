// Mob movement, rotation, LOS, gravity, sunburn/water/despawn systems, A* navigation, and wander.
namespace mob;

import std;
import math;
import gameplay.blocks;
import world.world;
import world.weather;
import entity.player;
import entity.sound;
import entity.mob.types;
import entity.mob.registry;
import entity.mob.lifecycle;

// --- Rotation, Line-of-Sight & Collision Primitives (mirrors ai/movement/movement.go) ---

import entity.mob.physics_motion;

fn is_sky_exposed(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    let bx = floor(x) as i32;
    let bz = floor(z) as i32;
    let sy = world::surface_y(w, bx, bz);
    return y >= sy;
}

fn is_raining_at(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    if w.weather_state.phase == weather::Phase.Clear { return false; }
    return is_sky_exposed(w, x, y, z);
}

fn sunburn_system(s: Store&, idx: i64, def: MobDef, w: world::World&, is_day: bool) -> bool {
    if idx < 0 || idx >= s.mobs.len { return false; }
    let m .= s.mobs[idx];
    let fx = floor(m.x) as i32;
    let fy = floor(m.y) as i32;
    let fz = floor(m.z) as i32;
    let wet = is_block_wet(world::get_block(w, fx, fy, fz))
        || is_block_wet(world::get_block(w, fx, fy + 1, fz))
        || is_raining_at(w, m.x, m.y, m.z);
    if wet {
        if !def.fire_immune && m.fire_ticks > 0 {
            m.fire_ticks = 0;
            m.burn_tick = 0;
        }
        return false;
    }
    if !def.burns_in_daylight || def.fire_immune || !is_day { return false; }
    if m.has_helmet { return false; }
    if !is_sky_exposed(w, m.x, m.y, m.z) { return false; }

    if m.fire_ticks < 60 { m.fire_ticks = 60; }
    return false;
}

// Vanilla lava contact (4.0 HP every 10t via invuln_ticks + 300t fire) and general fire burn (1.0 HP every 20t).
fn lava_and_fire_damage_system(s: Store&, idx: i64, def: MobDef, w: world::World&) -> bool {
    if def.fire_immune || idx < 0 || idx >= s.mobs.len { return false; }
    let m .= s.mobs[idx];
    let fx = floor(m.x) as i32;
    let fy = floor(m.y) as i32;
    let fz = floor(m.z) as i32;
    let in_lava = blocks::is_lava(world::get_block(w, fx, fy, fz))
        || blocks::is_lava(world::get_block(w, fx, floor(m.y + 0.4) as i32, fz));
    if in_lava {
        if m.fire_ticks < LAVA_FIRE_TICKS {
            m.fire_ticks = LAVA_FIRE_TICKS;
        }
        if m.invuln_ticks == 0 {
            let _ = damage_mob(s, idx, LAVA_DAMAGE);
            if !m.alive { return true; }
        }
    }
    if m.fire_ticks > 0 {
        m.burn_tick++;
        if m.burn_tick >= 20 {
            m.burn_tick = 0;
            m.health -= 1.0;
            m.hurt_ticks = 10;
            if m.health <= 0.0 {
                m.health = 0.0;
                m.alive = false;
                m.despawn = true;
                release_mob_path(s, idx);
                push_sound(s, m, def, sound::SoundKind.Death, 1.0, 1.0);
                return true;
            }
            push_sound(s, m, def, sound::SoundKind.Hurt, 1.0, 1.0);
        }
    } else {
        m.burn_tick = 0;
    }
    return false;
}

// Enderman random safe teleport (up to 32 attempts within +/-16..32 blocks XZ, requiring 3 blocks of dry clearance).
fn teleport_enderman_random(s: Store&, idx: i64, w: world::World&, r: rng&) -> bool {
    if idx < 0 || idx >= s.mobs.len { return false; }
    let m .= s.mobs[idx];
    let ox = floor(m.x) as i32;
    let oz = floor(m.z) as i32;
    for attempt in 32 {
        let radius: i32 = if attempt < 16 { 32 } else { 16 };
        let span = radius * 2 + 1;
        let tx = ox + (r.rand_int(span) as i32) - radius;
        let tz = oz + (r.rand_int(span) as i32) - radius;
        if tx == ox && tz == oz { continue; }
        let sy = world::surface_y(w, tx, tz);
        let ground, ok_g = world::get_block_if_loaded(w, tx, sy, tz);
        if !ok_g || !blocks::is_solid(ground) || is_block_wet(ground) { continue; }
        let b0 = world::get_block(w, tx, sy + 1, tz);
        let b1 = world::get_block(w, tx, sy + 2, tz);
        let b2 = world::get_block(w, tx, sy + 3, tz);
        if blocks::is_solid(b0) || blocks::is_solid(b1) || blocks::is_solid(b2) { continue; }
        if blocks::is_fluid(b0) || blocks::is_fluid(b1) || blocks::is_fluid(b2) { continue; }
        if is_block_wet(b0) || is_block_wet(b1) || is_block_wet(b2) { continue; }
        m.x = tx + 0.5;
        m.y = sy + 1;
        m.z = tz + 0.5;
        m.vx = 0.0;
        m.vy = 0.0;
        m.vz = 0.0;
        m.on_ground = true;
        m.fall_distance = 0.0;
        release_mob_path(s, idx);
        return true;
    }
    return false;
}

// Vanilla Enderman dodges incoming projectiles by teleporting away without taking damage.
fn try_enderman_dodge_projectile(s: Store&, mob_idx: i64, w: world::World&, r: rng&) -> bool {
    if mob_idx < 0 || mob_idx >= s.mobs.len || !s.mobs[mob_idx].alive { return false; }
    if s.mobs[mob_idx].species != MOB_ENDERMAN { return false; }
    return teleport_enderman_random(s, mob_idx, w, r);
}

// Vanilla water-sensitive mobs (Blaze, Enderman, Snow Golem) take 1.0 HP every 10 ticks (0.5s) in water or rain.
fn water_damage_system(s: Store&, idx: i64, def: MobDef, w: world::World&, r: rng&) -> bool {
    if !def.water_sensitive || idx < 0 || idx >= s.mobs.len { return false; }
    let m .= s.mobs[idx];
    let fx = floor(m.x) as i32;
    let fy = floor(m.y) as i32;
    let fz = floor(m.z) as i32;
    var wet = is_block_wet(world::get_block(w, fx, fy, fz))
        || is_block_wet(world::get_block(w, fx, fy + 1, fz));
    if !wet && def.height >= 2.0 {
        wet = is_block_wet(world::get_block(w, fx, fy + 2, fz));
    }
    if !wet {
        wet = is_raining_at(w, m.x, m.y, m.z);
    }
    if !wet {
        m.water_dmg_tick = 0;
        return false;
    }
    m.water_dmg_tick++;
    if m.water_dmg_tick >= WATER_DAMAGE_TICKS {
        m.water_dmg_tick = 0;
        m.health -= 1.0;
        m.hurt_ticks = 10;
        if m.health <= 0.0 {
            m.health = 0.0;
            m.alive = false;
            m.despawn = true;
            release_mob_path(s, idx);
            push_sound(s, m, def, sound::SoundKind.Death, 1.0, 1.0);
            return true;
        }
        push_sound(s, m, def, sound::SoundKind.Hurt, 1.0, 1.0);
        if m.species == MOB_ENDERMAN {
            let _ = teleport_enderman_random(s, idx, w, r);
        }
    }
    return false;
}

// Vanilla Cactus contact damage: any living mob touching a cactus takes 1.0 HP every 10 ticks (invuln_ticks).
fn cactus_damage_system(s: Store&, idx: i64, def: MobDef, w: world::World&) -> bool {
    if idx < 0 || idx >= s.mobs.len { return false; }
    let m .= s.mobs[idx];
    if m.invuln_ticks > 0 { return false; }
    let hw = def.width * 0.5 + 0.08;
    let min_x = floor(m.x - hw) as i32;
    let max_x = floor(m.x + hw) as i32;
    let min_y = floor(m.y - 0.08) as i32;
    let max_y = floor(m.y + def.height) as i32;
    let min_z = floor(m.z - hw) as i32;
    let max_z = floor(m.z + hw) as i32;
    var touching = false;
    var bx = min_x;
    while bx <= max_x && !touching {
        var by = min_y;
        while by <= max_y && !touching {
            var bz = min_z;
            while bz <= max_z && !touching {
                let blk = world::get_block(w, bx, by, bz);
                if blk >= blocks::CACTUS && blk < blocks::CACTUS + 16 {
                    touching = true;
                }
                bz++;
            }
            by++;
        }
        bx++;
    }
    if !touching { return false; }
    let _ = damage_mob(s, idx, 1.0);
    return !m.alive;
}

// Vanilla natural despawn distances: >128 blocks immediate, >32 blocks random after 600 idle ticks.
fn despawn_system_with_dist(m: MobEntity&, def: MobDef, has_online: bool, nearest_sq: f64, r: rng&) -> bool {
    if def.spawn_cat != SPAWN_CAT_HOSTILE || m.persistence_required || !has_online { return false; }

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

fn despawn_system(m: MobEntity&, def: MobDef, pmgr: player::Manager&, r: rng&) -> bool {
    if def.spawn_cat != SPAWN_CAT_HOSTILE || m.persistence_required { return false; }
    var has_online = false;
    var nearest_sq: f64 = 1.0e18;
    for &p in pmgr.players {
        if !p.online { continue; }
        has_online = true;
        let dx = p.x - m.x;
        let dy = p.y - m.y;
        let dz = p.z - m.z;
        let sq = dx * dx + dy * dy + dz * dz;
        if sq < nearest_sq { nearest_sq = sq; }
    }
    return despawn_system_with_dist(m, def, has_online, nearest_sq, r);
}

fn try_nudge_xz(m: MobEntity&, w: world::World&, dx: f64, dz: f64) {
    let fy = floor(m.y) as i32;
    let nx = m.x + dx;
    if !solid_at_footprint(w, nx, fy, m.z, MOB_HALF_WIDTH) && !solid_at_footprint(w, nx, fy + 1, m.z, MOB_HALF_WIDTH) {
        m.x = nx;
    }
    let nz = m.z + dz;
    if !solid_at_footprint(w, m.x, fy, nz, MOB_HALF_WIDTH) && !solid_at_footprint(w, m.x, fy + 1, nz, MOB_HALF_WIDTH) {
        m.z = nz;
    }
}
