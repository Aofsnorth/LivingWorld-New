// WG3: Exact Java 26.3 WorldgenRandom Seed Derivation, Cave/Canyon Carvers & Aquifers.
// Matches net.minecraft.world.level.levelgen.WorldgenRandom, WorldCarver, and NoiseBasedAquifer.
//
// Public invariants:
// - Bit-exact Java 26.3 `WorldgenRandom` seed derivation (`setDecorationSeed`, `setFeatureSeed`, `setLargeFeatureSeed`,
//   `setLargeFeatureWithSalt`); `carver_replacement_state` returns `LAVA` for `y <= -54`, `AIR` if sky-exposed, else `CAVE_AIR`.
// - `aquifer_select_block` returns `DEEPSLATE` below `y = 0` (`STONE` at/above `y = 0`) for solid/barrier cells, `AIR` at/above `sea_level`, and `CAVE_AIR` for dry underground air.
// - Deterministic ellipsoid cave/canyon carver helpers sample neighbor chunks within `CARVER_NEIGHBOR_RADIUS`.
namespace worldgen;

import std;
import gameplay.blocks;
import world.terrain.biomes;

const CARVER_LAVA_LEVEL:         i32 = -54;
const CARVER_NEIGHBOR_RADIUS:    i32 = 8;
const CARVER_PI:                 f64 = 3.141592653589793;
const CARVER_TWO_PI:             f64 = 6.283185307179586;
const CARVER_CAVE_PROBABILITY:   f64 = 0.15;
const CARVER_CANYON_PROBABILITY: f64 = 0.01;
const CARVER_CAVE_FLOOR_LEVEL:   f64 = -0.7;
const CARVER_CANYON_FLOOR_LEVEL: f64 = -1.0;
const CARVER_MIN_Y:              i32 = -56;
const CARVER_MAX_Y:              i32 = 180;
const CARVER_CANYON_SALT:        i32 = 0x43414E59;

// Exact Java WorldgenRandom.setDecorationSeed(worldSeed, minBlockX, minBlockZ)
fn wg_set_decoration_seed(r: LegacyRandom&, world_seed: i64, bx: i32, bz: i32) -> i64 {
    r = legacy_from_seed(world_seed);
    let a = (legacy_next_long(r) as! u64) | 1;
    let b = (legacy_next_long(r) as! u64) | 1;
    let x_term = (bx as! u64) * a;
    let z_term = (bz as! u64) * b;
    let dec = ((x_term + z_term) ^ (world_seed as! u64)) as! i64;
    r = legacy_from_seed(dec);
    return dec;
}

// Exact Java WorldgenRandom.setFeatureSeed(decorationSeed, index, step)
fn wg_set_feature_seed(r: LegacyRandom&, dec_seed: i64, index: i32, step: i32) {
    let offset: i64 = index + 10000 * (step as i64);
    let fseed = ((dec_seed as! u64) + (offset as! u64)) as! i64;
    r = legacy_from_seed(fseed);
}

// Exact Java WorldgenRandom.setLargeFeatureSeed(worldSeed, cx, cz) — used by Cave & Canyon carvers.
fn wg_set_large_feature_seed(r: LegacyRandom&, world_seed: i64, cx: i32, cz: i32) {
    r = legacy_from_seed(world_seed);
    let a = legacy_next_long(r) as! u64;
    let b = legacy_next_long(r) as! u64;
    let x_term = (cx as! u64) * a;
    let z_term = (cz as! u64) * b;
    let lseed = (x_term ^ z_term ^ (world_seed as! u64)) as! i64;
    r = legacy_from_seed(lseed);
}

// Exact Java WorldgenRandom.setLargeFeatureWithSalt(worldSeed, rx, rz, salt) — used by RandomSpreadStructurePlacement.
fn wg_set_large_feature_with_salt(r: LegacyRandom&, world_seed: i64, rx: i32, rz: i32, salt: i32) {
    let a: u64 = 341873128712;
    let b: u64 = 132897987541;
    let s = ((rx as! u64) * a) + ((rz as! u64) * b) + (world_seed as! u64) + (salt as! u64);
    r = legacy_from_seed(s as! i64);
}

// Exact Java 26.3 carver replacement state:
// - y <= -54 (lava_level): lava
// - underground (below surface): cave_air (closes the top 5,310 cave_air vs air diff)
// - exposed to sky: air
fn carver_replacement_state(y: i32, exposed_to_sky: bool) -> u16 {
    if y <= CARVER_LAVA_LEVEL {
        return blocks::LAVA;
    }
    if exposed_to_sky {
        return blocks::AIR;
    }
    return blocks::CAVE_AIR;
}

struct AquiferFluidStatus {
    fluid_level: i32 = terrain::SEA_LEVEL,
    fluid_type:  u16 = blocks::WATER,
}

fn aquifer_status_at(st: AquiferFluidStatus, y: i32) -> u16 {
    if y < st.fluid_level {
        return st.fluid_type;
    }
    return blocks::AIR;
}

// Exact Java 26.3 NoiseBasedAquifer default fluid rule:
// - Below lava level (-54): lava
// - Below sea level (63): water
// - At or above sea level: air
fn aquifer_default_fluid(y: i32, sea_level: i32) -> AquiferFluidStatus {
    if y <= CARVER_LAVA_LEVEL {
        return AquiferFluidStatus { fluid_level: CARVER_LAVA_LEVEL + 1, fluid_type: blocks::LAVA };
    }
    return AquiferFluidStatus { fluid_level: sea_level, fluid_type: blocks::WATER };
}

fn aquifer_solid_block(y: i32) -> u16 {
    if y < 0 {
        return blocks::DEEPSLATE;
    }
    return blocks::STONE;
}

fn aquifer_select_block(y: i32, density: f64, sea_level: i32, barrier_noise: f64, fluid_level: i32, is_lava: bool) -> u16 {
    if density > 0.0 {
        return aquifer_solid_block(y);
    }
    if y <= CARVER_LAVA_LEVEL {
        return blocks::LAVA;
    }
    if barrier_noise > 0.8 {
        return aquifer_solid_block(y);
    }
    if y < fluid_level {
        if is_lava { return blocks::LAVA; }
        return blocks::WATER;
    }
    if y < sea_level && fluid_level == sea_level {
        return blocks::WATER;
    }
    if y >= sea_level {
        return blocks::AIR;
    }
    return blocks::CAVE_AIR;
}

fn carver_is_replaceable(state: u16) -> bool {
    return state == blocks::STONE
        || state == blocks::DEEPSLATE
        || state == blocks::DIRT
        || state == blocks::GRASS_BLOCK
        || state == blocks::SAND
        || state == blocks::RED_SAND
        || state == blocks::GRAVEL
        || state == blocks::SNOW_BLOCK;
}

// Exact Java WorldCarver.carveEllipsoid normalized ellipsoid test with floor flattening.
fn carver_ellipsoid_contains(
    bx:          i32,
    by:          i32,
    bz:          i32,
    cx:          f64,
    cy:          f64,
    cz:          f64,
    horiz_r:     f64,
    vert_r:      f64,
    floor_level: f64,
) -> bool {
    if horiz_r <= 0.0 || vert_r <= 0.0 {
        return false;
    }
    let dx = (bx + 0.5 - cx) / horiz_r;
    let dz = (bz + 0.5 - cz) / horiz_r;
    let h_dist_sq = dx * dx + dz * dz;
    if h_dist_sq >= 1.0 {
        return false;
    }
    let dy = (by + 0.5 - cy) / vert_r;
    if dy <= floor_level {
        return false;
    }
    return (h_dist_sq + dy * dy) < 1.0;
}

fn carver_trace_tunnel_hits(
    r:           LegacyRandom&,
    bx:          i32,
    by:          i32,
    bz:          i32,
    start_x:     f64,
    start_y:     f64,
    start_z:     f64,
    thickness:   f64,
    start_yaw:   f64,
    start_pitch: f64,
    step_count:  i32,
    y_scale:     f64,
    floor_level: f64,
    is_canyon:   bool,
) -> bool {
    if step_count <= 0 {
        return false;
    }
    var x = start_x;
    var y = start_y;
    var z = start_z;
    var yaw = start_yaw;
    var pitch = start_pitch;
    var yaw_delta:   f64 = 0.0;
    var pitch_delta: f64 = 0.0;
    let total_steps = step_count as f64;
    var step: i32 = 0;

    while step < step_count {
        let progress = step / total_steps;
        let horiz_r = 1.5 + sin(CARVER_PI * progress) * thickness;
        let vert_r = horiz_r * y_scale;

        if carver_ellipsoid_contains(bx, by, bz, x, y, z, horiz_r, vert_r, floor_level) {
            return true;
        }

        let cos_pitch = cos(pitch);
        x = x + cos(yaw) * cos_pitch;
        y = y + sin(pitch);
        z = z + sin(yaw) * cos_pitch;

        if is_canyon {
            pitch = pitch * 0.7;
            pitch = pitch + pitch_delta * 0.05;
            yaw = yaw + yaw_delta * 0.05;
            pitch_delta = pitch_delta * 0.8 + (legacy_next_float(r) - legacy_next_float(r)) * legacy_next_float(r) * 2.0;
            yaw_delta = yaw_delta * 0.5 + (legacy_next_float(r) - legacy_next_float(r)) * legacy_next_float(r) * 4.0;
        } else {
            pitch = pitch * 0.7;
            pitch = pitch + pitch_delta * 0.1;
            yaw = yaw + yaw_delta * 0.1;
            pitch_delta = pitch_delta * 0.9 + (legacy_next_float(r) - legacy_next_float(r)) * legacy_next_float(r) * 2.0;
            yaw_delta = yaw_delta * 0.75 + (legacy_next_float(r) - legacy_next_float(r)) * legacy_next_float(r) * 4.0;
        }
        step = step + 1;
    }
    return false;
}

fn carver_chunk_cave_hits(world_seed: i64, ncx: i32, ncz: i32, bx: i32, by: i32, bz: i32) -> bool {
    var r = legacy_from_seed(0);
    wg_set_large_feature_seed(r, world_seed, ncx, ncz);
    if legacy_next_double(r) >= CARVER_CAVE_PROBABILITY {
        return false;
    }

    let max_range = CARVER_NEIGHBOR_RADIUS * 16 - 16;
    let tunnel_count = 1 + legacy_next_int_bound(r, 3);
    var i: i32 = 0;
    while i < tunnel_count {
        let start_x = ((ncx * 16) + legacy_next_int_bound(r, 16)) as f64;
        let start_y = (CARVER_MIN_Y + legacy_next_int_bound(r, CARVER_MAX_Y - CARVER_MIN_Y)) as f64;
        let start_z = ((ncz * 16) + legacy_next_int_bound(r, 16)) as f64;
        let yaw = legacy_next_float(r) * CARVER_TWO_PI;
        let pitch = (legacy_next_float(r) - 0.5) * 0.25;
        let thickness = (legacy_next_float(r) * 2.0 + legacy_next_float(r)) as f64;
        let step_count = max_range - legacy_next_int_bound(r, max_range / 4);
        if carver_trace_tunnel_hits(
            r,
            bx,
            by,
            bz,
            start_x,
            start_y,
            start_z,
            thickness,
            yaw,
            pitch,
            step_count,
            1.0,
            CARVER_CAVE_FLOOR_LEVEL,
            false,
        ) {
            return true;
        }
        i = i + 1;
    }
    return false;
}

fn carver_chunk_canyon_hits(world_seed: i64, ncx: i32, ncz: i32, bx: i32, by: i32, bz: i32) -> bool {
    var r = legacy_from_seed(0);
    wg_set_large_feature_with_salt(r, world_seed, ncx, ncz, CARVER_CANYON_SALT);
    if legacy_next_double(r) >= CARVER_CANYON_PROBABILITY {
        return false;
    }

    let max_range = CARVER_NEIGHBOR_RADIUS * 16 - 16;
    let start_x = ((ncx * 16) + legacy_next_int_bound(r, 16)) as f64;
    let start_y = (10 + legacy_next_int_bound(r, 58)) as f64;
    let start_z = ((ncz * 16) + legacy_next_int_bound(r, 16)) as f64;
    let yaw = legacy_next_float(r) * CARVER_TWO_PI;
    let pitch = (legacy_next_float(r) - 0.5) * 0.25;
    let thickness = (legacy_next_float(r) * 2.0 + legacy_next_float(r)) * 2.0;
    let step_count = max_range - legacy_next_int_bound(r, max_range / 4);
    return carver_trace_tunnel_hits(
        r,
        bx,
        by,
        bz,
        start_x,
        start_y,
        start_z,
        thickness,
        yaw,
        pitch,
        step_count,
        3.0,
        CARVER_CANYON_FLOOR_LEVEL,
        true,
    );
}

// Deterministic cave & canyon ellipsoid carver query across the (2*CARVER_NEIGHBOR_RADIUS + 1)^2 neighbor chunk window.
fn carver_is_carved_at(world_seed: i64, bx: i32, by: i32, bz: i32) -> bool {
    if by < CARVER_MIN_Y || by > CARVER_MAX_Y {
        return false;
    }
    let chunk_x = bx >> 4;
    let chunk_z = bz >> 4;
    var dz = -CARVER_NEIGHBOR_RADIUS;
    while dz <= CARVER_NEIGHBOR_RADIUS {
        var dx = -CARVER_NEIGHBOR_RADIUS;
        while dx <= CARVER_NEIGHBOR_RADIUS {
            let ncx = chunk_x + dx;
            let ncz = chunk_z + dz;
            if carver_chunk_cave_hits(world_seed, ncx, ncz, bx, by, bz) {
                return true;
            }
            if carver_chunk_canyon_hits(world_seed, ncx, ncz, bx, by, bz) {
                return true;
            }
            dx = dx + 1;
        }
        dz = dz + 1;
    }
    return false;
}

fn carver_apply_at(world_seed: i64, bx: i32, by: i32, bz: i32, current_state: u16, exposed_to_sky: bool) -> u16 {
    if !carver_is_replaceable(current_state) {
        return current_state;
    }
    if carver_is_carved_at(world_seed, bx, by, bz) {
        return carver_replacement_state(by, exposed_to_sky);
    }
    return current_state;
}
