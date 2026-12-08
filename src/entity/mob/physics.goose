// Mob movement, rotation, LOS, gravity, sunburn/water/despawn systems, A* navigation, and wander.
namespace mob;

import std;
import math;
import gameplay.blocks;
import world.world;
import world.weather;
import world.chunk;
import entity.player;
import entity.sound;
import entity.mob.types;
import entity.mob.registry;
import entity.mob.lifecycle;

// --- Rotation, Line-of-Sight & Collision Primitives (mirrors ai/movement/movement.go) ---

import entity.mob.physics_motion;

const SUNBURN_FIRE_TICKS: i32 = 160; // Vanilla Java 8s undead sunburn duration

// Reusable scratch buffer so biome precipitation lookups stay allocation-free.
var g_mob_biome_name: u8[>..] = [];

fn mob_str_has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

// Mirrors `world/fire_tick.goose` biome precipitation helpers (Precipitation.NONE / SNOW never rain).
fn mob_is_dry_biome_name(bname: const u8[:]) -> bool {
    return mob_str_has_sub(bname, "desert")
        || mob_str_has_sub(bname, "savanna")
        || mob_str_has_sub(bname, "badlands")
        || mob_str_has_sub(bname, "nether")
        || mob_str_has_sub(bname, "soul_sand_valley")
        || mob_str_has_sub(bname, "crimson_forest")
        || mob_str_has_sub(bname, "warped_forest")
        || mob_str_has_sub(bname, "basalt_deltas")
        || mob_str_has_sub(bname, "the_end")
        || mob_str_has_sub(bname, "end_highlands")
        || mob_str_has_sub(bname, "end_midlands")
        || mob_str_has_sub(bname, "small_end_islands")
        || mob_str_has_sub(bname, "end_barrens")
        || mob_str_has_sub(bname, "the_void");
}

fn mob_is_snowy_biome_name(bname: const u8[:]) -> bool {
    return mob_str_has_sub(bname, "snowy_")
        || mob_str_has_sub(bname, "ice_spikes")
        || mob_str_has_sub(bname, "frozen_")
        || mob_str_has_sub(bname, "jagged_peaks")
        || bname == "minecraft:grove";
}

// Vanilla `Level.isBrightOutside()` / `skyDarken < 4` gate for undead daylight burning.
fn is_bright_daylight(w: world::World&) -> bool {
    if w.weather_state.phase == weather::Phase.Thunder { return false; }
    return world::sky_darkness(w) < 4;
}

fn is_sky_exposed_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    if !is_finite(x) || !is_finite(y) || !is_finite(z) { return false; }
    let bx = clamp_floor_i32(x);
    let bz = clamp_floor_i32(z);
    let sy = world::surface_y_dim(w, dim, bx, bz);
    return y >= sy;
}

fn is_sky_exposed(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return is_sky_exposed_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn is_raining_at_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    if dim != world::DIM_OVERWORLD || w.weather_state.phase == weather::Phase.Clear { return false; }
    if !is_finite(x) || !is_finite(y) || !is_finite(z) { return false; }
    if !is_sky_exposed_dim(w, dim, x, y, z) { return false; }
    let bx = clamp_floor_i32(x);
    let by = clamp_floor_i32(y);
    let bz = clamp_floor_i32(z);
    let cx = world::floor_div16(bx);
    let cz = world::floor_div16(bz);
    let cidx = world::find_chunk_dim(w, dim, cx, cz);
    if cidx < 0 || cidx >= w.chunks.len { return false; }
    let biome = chunk::get_biome_3d(w.chunks[cidx], bx - cx * 16, by, bz - cz * 16);
    g_mob_biome_name.clear();
    blocks::append_biome_name(biome, g_mob_biome_name);
    return !mob_is_dry_biome_name(g_mob_biome_name) && !mob_is_snowy_biome_name(g_mob_biome_name);
}

fn is_raining_at(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return is_raining_at_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn sunburn_system(s: Store&, idx: i64, def: MobDef, w: world::World&, is_day: bool) -> bool {
    if idx < 0 || idx >= s.mobs.len { return false; }
    let m .= s.mobs[idx];
    let can_extinguish = !def.fire_immune && m.fire_ticks > 0;
    // Note: MobEntity lacks a helmet durability field in `entity/mob/types.goose`, so helmet
    // sunburn absorption does not currently deduct durability per tick (requires follow-up).
    let wearing_helmet = m.has_helmet || m.equip_head != 0;
    let can_sunburn = m.dim == world::DIM_OVERWORLD && def.burns_in_daylight && !def.fire_immune && is_day && !wearing_helmet;
    if !can_extinguish && !can_sunburn { return false; }
    if !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z) { return false; }
    let fx = clamp_floor_i32(m.x);
    let fy = clamp_floor_i32(m.y);
    let fz = clamp_floor_i32(m.z);
    let cx = world::floor_div16(fx);
    let cz = world::floor_div16(fz);
    let cidx = world::find_chunk_dim(w, m.dim, cx, cz);
    let wet = is_block_wet(mob_get_block_fast(w, m.dim, cx, cz, cidx, fx, fy, fz))
        || is_block_wet(mob_get_block_fast(w, m.dim, cx, cz, cidx, fx, fy + 1, fz))
        || is_raining_at_dim(w, m.dim, m.x, m.y, m.z);
    if wet {
        if can_extinguish {
            m.fire_ticks = 0;
            m.burn_tick = 0;
        }
        return false;
    }
    if !can_sunburn { return false; }
    if !is_sky_exposed_dim(w, m.dim, m.x, m.y, m.z) { return false; }

    if m.fire_ticks < SUNBURN_FIRE_TICKS { m.fire_ticks = SUNBURN_FIRE_TICKS; }
    return false;
}

// Vanilla lava contact (4.0 HP every 10t via invuln_ticks + 300t fire) and general fire burn (1.0 HP every 20t).
fn lava_and_fire_damage_system(s: Store&, idx: i64, def: MobDef, w: world::World&) -> bool {
    if def.fire_immune || idx < 0 || idx >= s.mobs.len { return false; }
    let m .= s.mobs[idx];
    if !m.alive { return false; }
    if !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z) { return false; }
    let fx = clamp_floor_i32(m.x);
    let fy = clamp_floor_i32(m.y);
    let fz = clamp_floor_i32(m.z);
    let cx = world::floor_div16(fx);
    let cz = world::floor_div16(fz);
    let cidx = world::find_chunk_dim(w, m.dim, cx, cz);
    let mid_y = clamp_floor_i32(m.y + 0.4);
    let feet_lava = blocks::is_lava(mob_get_block_fast(w, m.dim, cx, cz, cidx, fx, fy, fz));
    let in_lava = feet_lava || (mid_y != fy && blocks::is_lava(mob_get_block_fast(w, m.dim, cx, cz, cidx, fx, mid_y, fz)));
    if in_lava {
        if m.fire_ticks < LAVA_FIRE_TICKS {
            m.fire_ticks = LAVA_FIRE_TICKS;
        }
        if m.invuln_ticks <= 0 {
            if !is_finite(m.health) { m.health = 0.0; }
            let _ = damage_mob(s, idx, LAVA_DAMAGE);
            if idx >= s.mobs.len || !s.mobs[idx].alive { return true; }
            s.mobs[idx].invuln_ticks = 10;
        }
    }
    if m.fire_ticks > 0 {
        m.burn_tick++;
        if m.burn_tick >= 20 {
            m.burn_tick = 0;
            if !m.alive { return true; }
            if m.invuln_ticks <= 0 {
                if !is_finite(m.health) { m.health = 0.0; }
                m.health -= 1.0;
                m.hurt_ticks = 10;
                if !is_finite(m.health) || m.health <= 0.0 {
                    m.health = 0.0;
                    m.alive = false;
                    m.despawn = true;
                    release_mob_path(s, idx);
                    push_sound(s, m, def, sound::SoundKind.Death, 1.0, 1.0);
                    return true;
                }
                push_sound(s, m, def, sound::SoundKind.Hurt, 1.0, 1.0);
            }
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
    if !m.alive || !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z) { return false; }
    let ox = clamp_floor_i32(m.x);
    let oz = clamp_floor_i32(m.z);
    let max_ground_y: i32 = if m.dim == world::DIM_NETHER {
        123 // sy + 3 <= 126, strictly below Nether bedrock roof at y=127
    } else {
        (mob_dim_max_y(m.dim) as i32) - 3
    };
    for attempt in 32 {
        let radius: i32 = if attempt < 16 { 32 } else { 16 };
        let span = radius * 2 + 1;
        let tx = ox + (r.rand_int(span) as i32) - radius;
        let tz = oz + (r.rand_int(span) as i32) - radius;
        if tx == ox && tz == oz { continue; }
        var sy = world::surface_y_dim(w, m.dim, tx, tz);
        if m.dim == world::DIM_NETHER && sy > max_ground_y {
            let _, loaded = world::get_block_if_loaded_dim(w, m.dim, tx, max_ground_y, tz);
            if !loaded { continue; }
            var found_y: i32 = -1;
            var cy = max_ground_y;
            while cy >= 1 {
                let g = world::get_block_dim(w, m.dim, tx, cy, tz);
                if blocks::is_solid(g) && !is_block_wet(g) {
                    let c0 = world::get_block_dim(w, m.dim, tx, cy + 1, tz);
                    let c1 = world::get_block_dim(w, m.dim, tx, cy + 2, tz);
                    let c2 = world::get_block_dim(w, m.dim, tx, cy + 3, tz);
                    if !blocks::is_solid(c0) && !blocks::is_solid(c1) && !blocks::is_solid(c2)
                        && !blocks::is_fluid(c0) && !blocks::is_fluid(c1) && !blocks::is_fluid(c2)
                        && !is_block_wet(c0) && !is_block_wet(c1) && !is_block_wet(c2) {
                        found_y = cy;
                        break;
                    }
                }
                cy--;
            }
            if found_y < 0 { continue; }
            sy = found_y;
        }
        if sy > max_ground_y { continue; }
        let ground, ok_g = world::get_block_if_loaded_dim(w, m.dim, tx, sy, tz);
        if !ok_g || !blocks::is_solid(ground) || is_block_wet(ground) { continue; }
        let b0 = world::get_block_dim(w, m.dim, tx, sy + 1, tz);
        let b1 = world::get_block_dim(w, m.dim, tx, sy + 2, tz);
        let b2 = world::get_block_dim(w, m.dim, tx, sy + 3, tz);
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
    if !m.alive { return false; }
    if !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z) { return false; }
    let fx = clamp_floor_i32(m.x);
    let fy = clamp_floor_i32(m.y);
    let fz = clamp_floor_i32(m.z);
    let cx = world::floor_div16(fx);
    let cz = world::floor_div16(fz);
    let cidx = world::find_chunk_dim(w, m.dim, cx, cz);
    var wet = is_block_wet(mob_get_block_fast(w, m.dim, cx, cz, cidx, fx, fy, fz))
        || is_block_wet(mob_get_block_fast(w, m.dim, cx, cz, cidx, fx, fy + 1, fz));
    if !wet && def.height >= 2.0 {
        wet = is_block_wet(mob_get_block_fast(w, m.dim, cx, cz, cidx, fx, fy + 2, fz));
    }
    if !wet {
        wet = is_raining_at_dim(w, m.dim, m.x, m.y, m.z);
    }
    if !wet {
        m.water_dmg_tick = 0;
        return false;
    }
    m.water_dmg_tick++;
    if m.water_dmg_tick >= WATER_DAMAGE_TICKS {
        m.water_dmg_tick = 0;
        if !m.alive { return true; }
        if m.invuln_ticks <= 0 {
            if !is_finite(m.health) { m.health = 0.0; }
            m.health -= 1.0;
            m.hurt_ticks = 10;
            if !is_finite(m.health) || m.health <= 0.0 {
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
    }
    return false;
}

// Vanilla Cactus contact damage: any living mob touching a cactus takes 1.0 HP every 10 ticks (invuln_ticks).
fn cactus_damage_system(s: Store&, idx: i64, def: MobDef, w: world::World&) -> bool {
    if idx < 0 || idx >= s.mobs.len { return false; }
    let m .= s.mobs[idx];
    if !m.alive || m.invuln_ticks > 0 { return false; }
    if !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z) { return false; }
    let w_base: f64 = if is_finite(def.width) && def.width > 0.0 { def.width } else { 0.6 };
    let scaled_w = if m.baby { w_base * 0.5 } else { w_base };
    let scaled_h = mob_hitbox_height(m, def);
    let hw = scaled_w * 0.5 + 0.08;
    let min_x = clamp_floor_i32(m.x - hw);
    let max_x = clamp_floor_i32(m.x + hw);
    let min_y = clamp_floor_i32(m.y - 0.08);
    let max_y = clamp_floor_i32(m.y + scaled_h);
    let min_z = clamp_floor_i32(m.z - hw);
    let max_z = clamp_floor_i32(m.z + hw);
    let cached_cx = world::floor_div16(min_x);
    let cached_cz = world::floor_div16(min_z);
    let cached_cidx = world::find_chunk_dim(w, m.dim, cached_cx, cached_cz);
    var touching = false;
    var bx = min_x;
    while bx <= max_x && !touching {
        var by = min_y;
        while by <= max_y && !touching {
            var bz = min_z;
            while bz <= max_z && !touching {
                let blk = mob_get_block_fast(w, m.dim, cached_cx, cached_cz, cached_cidx, bx, by, bz);
                if blk >= blocks::CACTUS && blk < blocks::CACTUS + 16 {
                    touching = true;
                }
                if bz == max_z { break; }
                bz++;
            }
            if by == max_y { break; }
            by++;
        }
        if bx == max_x { break; }
        bx++;
    }
    if !touching { return false; }
    let _ = damage_mob(s, idx, 1.0);
    if idx >= s.mobs.len { return true; }
    if s.mobs[idx].alive { s.mobs[idx].invuln_ticks = 10; }
    return !s.mobs[idx].alive;
}

// Canonical Java 26.3 mob category caps (per 289 spawnable chunks = 17x17 area).
const MOB_CAP_MONSTER:                    i32 = 70;
const MOB_CAP_CREATURE:                   i32 = 10;
const MOB_CAP_AMBIENT:                    i32 = 15;
const MOB_CAP_AXOLOTLS:                   i32 = 5;
const MOB_CAP_UNDERGROUND_WATER_CREATURE: i32 = 5;
const MOB_CAP_UNDERGROUND_WATER:          i32 = 5;
const MOB_CAP_WATER_CREATURE:             i32 = 5;
const MOB_CAP_WATER_AMBIENT:              i32 = 20;
const MOB_CAP_MISC:                       i32 = 0;
const MOB_CAP_CHUNK_DIVISOR:              i32 = 289;

// Java 26.3 Overworld monster spawn light thresholds: block_light == 0 and sky_light <= 7.
const OVERWORLD_MONSTER_MAX_BLOCK_LIGHT: u8 = 0;
const OVERWORLD_MONSTER_MAX_SKY_LIGHT:   u8 = 7;

// Java 26.3 chunk-scaled mob cap: (category_cap * spawnable_chunks) / 289.
fn java_mob_cap(base_cap: i32, spawnable_chunks: i32) -> i32 {
    if base_cap <= 0 || spawnable_chunks <= 0 { return 0; }
    let base_i64: i64 = base_cap;
    let cap = (base_i64 * spawnable_chunks) / MOB_CAP_CHUNK_DIVISOR;
    if cap > COORD_I32_MAX { return COORD_I32_MAX; }
    return cap as i32;
}

// Canonical base mob cap for a MobDef `spawn_cat`.
fn mob_cap_for_spawn_cat(spawn_cat: u8) -> i32 {
    if spawn_cat == SPAWN_CAT_HOSTILE { return MOB_CAP_MONSTER; }
    if spawn_cat == SPAWN_CAT_CREATURE { return MOB_CAP_CREATURE; }
    if spawn_cat == SPAWN_CAT_AMBIENT { return MOB_CAP_AMBIENT; }
    if spawn_cat == SPAWN_CAT_WATER { return MOB_CAP_WATER_CREATURE; }
    if spawn_cat == SPAWN_CAT_AXOLOTLS { return MOB_CAP_AXOLOTLS; }
    if spawn_cat == SPAWN_CAT_UNDERGROUND_WATER_CREATURE { return MOB_CAP_UNDERGROUND_WATER_CREATURE; }
    if spawn_cat == SPAWN_CAT_WATER_AMBIENT { return MOB_CAP_WATER_AMBIENT; }
    if spawn_cat == SPAWN_CAT_MISC { return MOB_CAP_MISC; }
    return MOB_CAP_CREATURE;
}

// Java 26.3 Overworld monster light-level predicate: requires block_light == 0 and sky_light <= 7.
fn can_overworld_monster_spawn_light(block_light: u8, sky_light: u8) -> bool {
    return block_light <= OVERWORLD_MONSTER_MAX_BLOCK_LIGHT
        && sky_light <= OVERWORLD_MONSTER_MAX_SKY_LIGHT;
}

// World-backed monster light-level check in the specified dimension using loaded-chunk light guards.
fn can_overworld_monster_spawn_at_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let _, loaded = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !loaded { return false; }
    let bl = world::get_block_light_if_loaded_dim(w, dim, x, y, z);
    let sl = world::get_sky_light_if_loaded_dim(w, dim, x, y, z);
    return can_overworld_monster_spawn_light(bl, sl);
}

// World-backed Overworld monster light-level check using loaded-chunk light guards.
fn can_overworld_monster_spawn_at(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return can_overworld_monster_spawn_at_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Persistent/nametagged, tamed, or ridden mobs are exempt from natural despawn.
fn is_mob_persistent(m: MobEntity&) -> bool {
    return m.persistence_required || m.tamed || m.rider_entity_id >= 0;
}

// Vanilla Java 26.3 natural despawn eligibility: excludes persistent/nametagged mobs, passive land creatures, and MISC entities.
fn can_mob_naturally_despawn(m: MobEntity&, def: MobDef) -> bool {
    if def.spawn_cat == SPAWN_CAT_CREATURE || def.spawn_cat == SPAWN_CAT_MISC { return false; }
    return !is_mob_persistent(m);
}

// Vanilla Java 26.3 instant despawn radius for a spawn category: 64.0 blocks for WATER_AMBIENT, 128.0 blocks for all other categories.
fn instant_despawn_dist_for_cat(spawn_cat: u8) -> f64 {
    if spawn_cat == SPAWN_CAT_WATER_AMBIENT { return DESPAWN_WATER_AMBIENT_IMMEDIATE_DIST; }
    return DESPAWN_IMMEDIATE_DIST;
}

// Vanilla Java 26.3 natural despawn with explicit instant despawn radius (`Mob.checkDespawn`):
// >instant_despawn_dist immediate, >32 blocks random (1/800) when no_player_ticks > 600.
fn despawn_system_with_instant_dist(m: MobEntity&, def: MobDef, has_online: bool, nearest_sq: f64, instant_despawn_dist: f64, r: rng&) -> bool {
    if !can_mob_naturally_despawn(m, def) || !has_online { return false; }

    let imm_dist = if instant_despawn_dist > 0.0 { instant_despawn_dist } else { instant_despawn_dist_for_cat(def.spawn_cat) };
    let imm_sq = imm_dist * imm_dist;
    if nearest_sq > imm_sq {
        m.alive = false;
        m.despawn = true;
        return true;
    }

    let rand_sq = DESPAWN_RANDOM_DIST * DESPAWN_RANDOM_DIST;
    if nearest_sq <= rand_sq {
        m.no_player_ticks = 0;
        return false;
    }

    m.no_player_ticks++;
    if m.no_player_ticks > DESPAWN_IDLE_TICKS && r.rand_int(800) == 0 {
        m.alive = false;
        m.despawn = true;
        return true;
    }
    return false;
}

// Vanilla Java 26.3 natural despawn distances: >128 blocks (>64 for WATER_AMBIENT) immediate, >32 blocks random (1/800) after >600 idle ticks.
fn despawn_system_with_dist(m: MobEntity&, def: MobDef, has_online: bool, nearest_sq: f64, r: rng&) -> bool {
    return despawn_system_with_instant_dist(m, def, has_online, nearest_sq, instant_despawn_dist_for_cat(def.spawn_cat), r);
}

fn despawn_system(m: MobEntity&, def: MobDef, pmgr: player::Manager&, r: rng&) -> bool {
    if !can_mob_naturally_despawn(m, def) { return false; }
    if !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z) { return false; }
    var has_online = false;
    var nearest_sq: f64 = 1.0e18;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.gamemode == 3 || p.dim != m.dim { continue; }
        let dx = p.x - m.x;
        let dy = p.y - m.y;
        let dz = p.z - m.z;
        let sq = dx * dx + dy * dy + dz * dz;
        if !is_finite(sq) { continue; }
        has_online = true;
        if sq < nearest_sq { nearest_sq = sq; }
    }
    return despawn_system_with_dist(m, def, has_online, nearest_sq, r);
}

fn try_nudge_xz(m: MobEntity&, w: world::World&, dx: f64, dz: f64) {
    let fy = floor(m.y) as i32;
    if dx != 0.0 {
        let nx = m.x + dx;
        if !solid_at_footprint_dim(w, m.dim, nx, fy, m.z, MOB_HALF_WIDTH) && !solid_at_footprint_dim(w, m.dim, nx, fy + 1, m.z, MOB_HALF_WIDTH) {
            m.x = nx;
        }
    }
    if dz != 0.0 {
        let nz = m.z + dz;
        if !solid_at_footprint_dim(w, m.dim, m.x, fy, nz, MOB_HALF_WIDTH) && !solid_at_footprint_dim(w, m.dim, m.x, fy + 1, nz, MOB_HALF_WIDTH) {
            m.z = nz;
        }
    }
}
