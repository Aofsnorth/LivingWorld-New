// Vanilla 26.3 Iron Golem (crackiness, iron ingot repair +25 HP, 7.5-21.5 damage fling,
// 16x13x16 village gossip/panic spawn) and Snow Golem (snow trail, hot-biome/rain/water
// melt, snowball knockback + 3.0 Blaze damage, pumpkin shearing).
namespace mob;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import world.world;
import world.chunk;
import entity.mob.types;
import entity.mob.lifecycle;

const MGOL_COORD_SAFE_LIMIT: f64 = 2147483000.0;

fn mgol_coord_in_i32_range(v: f64) -> bool {
    return is_finite(v) && v >= -MGOL_COORD_SAFE_LIMIT && v <= MGOL_COORD_SAFE_LIMIT;
}

const IRON_GOLEM_REPAIR_HEAL:    f32 = 25.0;
const IRON_GOLEM_FLING_VY:       f64 = 0.4;
const IRON_GOLEM_BASE_DAMAGE:    f32 = 15.0;
const IRON_GOLEM_SPAWN_HALF_XZ:  i32 = 8; // Vanilla SpawnUtil: dx,dz in [-8..8] inclusive, dy in [-6..6]
const IRON_GOLEM_SPAWN_HALF_Y:   i32 = 6;
const IRON_GOLEM_DETECT_DIST_SQ: f64 = 256.0; // 16 blocks
const IRON_GOLEM_SPAWN_ATTEMPTS: i32 = 10;
const IRON_GOLEM_MIN_VILLAGERS:  i32 = 3;

const SNOW_GOLEM_MAX_HP:         f32 = 4.0;
const SNOW_GOLEM_MELT_INTERVAL:  i32 = 20; // 1.0 HP per second
const SNOW_GOLEM_TRAIL_MAX_TEMP: f32 = 0.8;
const SNOW_GOLEM_MELT_MIN_TEMP:  f32 = 1.0;
const SNOW_GOLEM_BLAZE_DAMAGE:   f32 = 3.0;
const SNOW_GOLEM_SNOWBALL_KB:    f64 = 0.4;
const SNOW_GOLEM_ATTACK_RANGE:   f64 = 10.0;

enum GolemCrackiness {
    None,
    Low,
    Medium,
    High,
}

struct SnowGolem {
    entity_id:   i32  = 0,
    x:           f64  = 0.0,
    y:           f64  = 64.0,
    z:           f64  = 0.0,
    health:      f32  = SNOW_GOLEM_MAX_HP,
    max_health:  f32  = SNOW_GOLEM_MAX_HP,
    alive:       bool = true,
    has_pumpkin: bool = true,
    melt_ticks:  i32  = 0,
    dim:         i32  = 0,
}

struct SnowballHit {
    damage:    f32 = 0.0,
    knockback: f64 = SNOW_GOLEM_SNOWBALL_KB,
}

// Vanilla Crackiness.GOLEM thresholds: >=75% None, 50..74% Low, 25..49% Medium, <25% High.
fn iron_golem_crackiness(m: MobEntity&) -> GolemCrackiness {
    if !is_finite(m.max_health) || m.max_health <= 0.0 || !is_finite(m.health) {
        return GolemCrackiness.High;
    }
    let frac = m.health / m.max_health;
    if frac < 0.25 { return GolemCrackiness.High; }
    if frac < 0.50 { return GolemCrackiness.Medium; }
    if frac < 0.75 { return GolemCrackiness.Low; }
    return GolemCrackiness.None;
}

// Vanilla Iron Golem repair with Iron Ingot: restores +25 HP up to max_health.
fn repair_iron_golem(m: MobEntity&, held_item_id: u16) -> bool {
    if !m.alive || m.species != MOB_IRON_GOLEM {
        return false;
    }
    if held_item_id != item::ITEM_IRON_INGOT {
        return false;
    }
    if !is_finite(m.health) || !is_finite(m.max_health) || m.max_health <= 0.0 || m.health <= 0.0 {
        return false;
    }
    if m.health >= m.max_health {
        return false;
    }
    m.health += IRON_GOLEM_REPAIR_HEAL;
    if m.health > m.max_health {
        m.health = m.max_health;
    }
    return true;
}

// Vanilla IronGolem.doHurtTarget: base = 7.5 + rand_int(15) -> [7.5, 21.5] on Normal;
// Peaceful deals 0.0, Easy scales damage * 0.5 + 1.0, Hard scales damage * 1.5.
fn iron_golem_roll_attack_damage(difficulty: u8, r: rng&) -> f32 {
    if difficulty == 0 {
        return 0.0;
    }
    let base = (IRON_GOLEM_BASE_DAMAGE * 0.5) + r.rand_int(IRON_GOLEM_BASE_DAMAGE as i64);
    if difficulty == 1 {
        return base * 0.5 + 1.0;
    }
    if difficulty >= 3 {
        return base * 1.5;
    }
    return base;
}

fn has_nearby_iron_golem_dim(s: Store&, dim: i32, cx: f64, cy: f64, cz: f64) -> bool {
    if !is_finite(cx) || !is_finite(cy) || !is_finite(cz) { return false; }
    for i in s.mobs.len {
        if !s.mobs[i].alive || s.mobs[i].species != MOB_IRON_GOLEM || s.mobs[i].dim != dim { continue; }
        if !is_finite(s.mobs[i].x) || !is_finite(s.mobs[i].y) || !is_finite(s.mobs[i].z) { continue; }
        let dx = s.mobs[i].x - cx;
        let dy = s.mobs[i].y - cy;
        let dz = s.mobs[i].z - cz;
        let dist_sq = dx * dx + dy * dy + dz * dz;
        if is_finite(dist_sq) && dist_sq <= IRON_GOLEM_DETECT_DIST_SQ {
            return true;
        }
    }
    return false;
}

fn has_nearby_iron_golem(s: Store&, cx: f64, cy: f64, cz: f64) -> bool {
    return has_nearby_iron_golem_dim(s, world::DIM_OVERWORLD, cx, cy, cz);
}

fn is_valid_golem_spawn_pos_dim(w: world::World&, dim: i32, bx: i32, by: i32, bz: i32) -> bool {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if by <= min_y || by > max_y { return false; }
    let below = world::get_block_dim(w, dim, bx, by - 1, bz);
    if !blocks::is_solid(below) || blocks::is_fluid(below) { return false; }
    let b0 = world::get_block_dim(w, dim, bx, by, bz);
    let b1 = world::get_block_dim(w, dim, bx, by + 1, bz);
    let b2 = world::get_block_dim(w, dim, bx, by + 2, bz);
    return !blocks::is_solid(b0) && !blocks::is_lava(b0)
        && !blocks::is_solid(b1) && !blocks::is_lava(b1)
        && !blocks::is_solid(b2) && !blocks::is_lava(b2);
}

fn is_valid_golem_spawn_pos(w: world::World&, bx: i32, by: i32, bz: i32) -> bool {
    return is_valid_golem_spawn_pos_dim(w, world::DIM_OVERWORLD, bx, by, bz);
}

// Vanilla Villager.spawnGolemIfNeeded: requires >=3 villagers who slept recently and
// gossiped/panicked, no existing Iron Golem within 16 blocks, searches 16x13x16 box.
fn try_spawn_village_iron_golem_dim(
    s:               Store&,
    w:               world::World&,
    dim:             i32,
    vx:              f64,
    vy:              f64,
    vz:              f64,
    villager_count:  i32,
    slept_recently:  bool,
    panic_or_gossip: bool,
    r:               rng&,
) -> i32 {
    if villager_count < IRON_GOLEM_MIN_VILLAGERS || !slept_recently || !panic_or_gossip {
        return -1;
    }
    if !mgol_coord_in_i32_range(vx) || !mgol_coord_in_i32_range(vy) || !mgol_coord_in_i32_range(vz) {
        return -1;
    }
    if has_nearby_iron_golem_dim(s, dim, vx, vy, vz) {
        return -1;
    }
    let base_x = floor(vx) as i32;
    let base_y = floor(vy) as i32;
    let base_z = floor(vz) as i32;
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if base_y + IRON_GOLEM_SPAWN_HALF_Y <= min_y || base_y - IRON_GOLEM_SPAWN_HALF_Y > max_y {
        return -1;
    }
    for _ in IRON_GOLEM_SPAWN_ATTEMPTS {
        let sx = base_x + ((r.rand_int(17) as i32) - IRON_GOLEM_SPAWN_HALF_XZ);
        let sz = base_z + ((r.rand_int(17) as i32) - IRON_GOLEM_SPAWN_HALF_XZ);
        // Scan vertical column within [-6..+6] (13 blocks tall) for first valid floor.
        for dy_off in 13 {
            let sy = base_y + (IRON_GOLEM_SPAWN_HALF_Y - (dy_off as i32));
            if is_valid_golem_spawn_pos_dim(w, dim, sx, sy, sz) {
                return spawn_by_id_dim(s, MOB_IRON_GOLEM, sx + 0.5, sy, sz + 0.5, dim);
            }
        }
    }
    return -1;
}

fn try_spawn_village_iron_golem(
    s:               Store&,
    w:               world::World&,
    vx:              f64,
    vy:              f64,
    vz:              f64,
    villager_count:  i32,
    slept_recently:  bool,
    panic_or_gossip: bool,
    r:               rng&,
) -> i32 {
    return try_spawn_village_iron_golem_dim(s, w, world::DIM_OVERWORLD, vx, vy, vz, villager_count, slept_recently, panic_or_gossip, r);
}

// --- Snow Golem ---

fn make_snow_golem_dim(entity_id: i32, dim: i32, x: f64, y: f64, z: f64) -> SnowGolem {
    return SnowGolem {
        entity_id:   entity_id,
        x:           x,
        y:           y,
        z:           z,
        health:      SNOW_GOLEM_MAX_HP,
        max_health:  SNOW_GOLEM_MAX_HP,
        alive:       true,
        has_pumpkin: true,
        melt_ticks:  0,
        dim:         dim,
    };
}

fn make_snow_golem(entity_id: i32, x: f64, y: f64, z: f64) -> SnowGolem {
    return make_snow_golem_dim(entity_id, world::DIM_OVERWORLD, x, y, z);
}

// Places snow layers at the 4 foot corners (x +- 0.25, y, z +- 0.25) when mobGriefing is
// enabled and biome temperature <= 0.8 (non-hot biome).
fn tick_snow_golem_trail(sg: SnowGolem&, w: world::World&, biome_temp: f32, mob_griefing: bool) -> i32 {
    if !sg.alive || !mob_griefing || !is_finite(biome_temp) || biome_temp > SNOW_GOLEM_TRAIL_MAX_TEMP {
        return 0;
    }
    if !mgol_coord_in_i32_range(sg.x) || !mgol_coord_in_i32_range(sg.y) || !mgol_coord_in_i32_range(sg.z) {
        return 0;
    }
    let by = floor(sg.y) as i32;
    if by <= chunk::dim_min_y(sg.dim) || by > chunk::dim_max_y(sg.dim) {
        return 0;
    }
    let snow_state = blocks::SNOW;
    let offsets_x: f64[4] = [-0.25, 0.25, -0.25, 0.25];
    let offsets_z: f64[4] = [-0.25, -0.25, 0.25, 0.25];
    var placed: i32 = 0;
    for i in 4 {
        let bx = floor(sg.x + offsets_x[i]) as i32;
        let bz = floor(sg.z + offsets_z[i]) as i32;
        let below = world::get_block_dim(w, sg.dim, bx, by - 1, bz);
        let at_feet = world::get_block_dim(w, sg.dim, bx, by, bz);
        let is_partial_snow = below >= blocks::SNOW && below < blocks::SNOW + 7;
        if blocks::is_air_like(at_feet) && blocks::is_solid(below) && !blocks::is_fluid(below) && below != blocks::ICE && !is_partial_snow {
            world::set_block_dim(w, sg.dim, bx, by, bz, snow_state);
            placed++;
        }
    }
    return placed;
}

// Vanilla Snow Golem takes 1.0 HP damage every 20 ticks in hot biomes (> 1.0), rain, or water.
fn tick_snow_golem_environment(sg: SnowGolem&, biome_temp: f32, in_rain: bool, in_water: bool) {
    if !sg.alive { return; }
    if !is_finite(sg.health) || sg.health <= 0.0 {
        sg.health = 0.0;
        sg.alive = false;
        sg.melt_ticks = 0;
        return;
    }
    let hostile_env = (is_finite(biome_temp) && biome_temp > SNOW_GOLEM_MELT_MIN_TEMP) || in_rain || in_water;
    if !hostile_env {
        sg.melt_ticks = 0;
        return;
    }
    if sg.melt_ticks < 0 {
        sg.melt_ticks = 0;
    }
    if sg.melt_ticks >= SNOW_GOLEM_MELT_INTERVAL - 1 {
        sg.melt_ticks = 0;
        sg.health -= 1.0;
        if !is_finite(sg.health) || sg.health <= 0.0 {
            sg.health = 0.0;
            sg.alive = false;
        }
    } else {
        sg.melt_ticks++;
    }
}

// Vanilla Snowball hit from Snow Golem: 3.0 damage to Blazes, 0.0 to other mobs, always knockback.
fn snow_golem_snowball_hit(target_species: u8) -> SnowballHit {
    let dmg: f32 = if target_species == MOB_BLAZE { SNOW_GOLEM_BLAZE_DAMAGE } else { 0.0 };
    return SnowballHit {
        damage:    dmg,
        knockback: SNOW_GOLEM_SNOWBALL_KB,
    };
}

// Shearing removes the carved pumpkin once and returns the carved_pumpkin item ID.
fn shear_snow_golem(sg: SnowGolem&) -> u16, bool {
    if !sg.alive || !is_finite(sg.health) || sg.health <= 0.0 || !sg.has_pumpkin {
        return item::ITEM_AIR, false;
    }
    sg.has_pumpkin = false;
    return item::id_by_name("minecraft:carved_pumpkin"), true;
}
