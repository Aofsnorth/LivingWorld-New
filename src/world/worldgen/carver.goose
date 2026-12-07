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

const CARVER_LAVA_LEVEL:             i32 = -54;
const CARVER_NEIGHBOR_RADIUS:        i32 = 8;
const CARVER_PI:                     f64 = 3.141592653589793;
const CARVER_TWO_PI:                 f64 = 6.283185307179586;
const CARVER_CAVE_PROBABILITY:       f64 = 0.15;
const CARVER_EXTRA_CAVE_PROBABILITY: f64 = 0.07;
const CARVER_CANYON_PROBABILITY:     f64 = 0.01;
const CARVER_CAVE_BOUND:             i32 = 15;
const CARVER_CAVE_FLOOR_LEVEL:       f64 = -0.7;
const CARVER_CANYON_FLOOR_LEVEL:     f64 = -1.0;
const CARVER_MIN_Y:                  i32 = -56;
const CARVER_MAX_Y:                  i32 = 180;
const CARVER_EXTRA_CAVE_MAX_Y:       i32 = 47;
const CARVER_WORLD_MIN_Y:            i32 = -63;
const CARVER_WORLD_MAX_Y:            i32 = 319;
const CARVER_INDEX_CAVE:             i64 = 0;
const CARVER_INDEX_EXTRA_CAVE:       i64 = 1;
const CARVER_INDEX_CANYON:           i64 = 2;
const CARVER_CANYON_SALT:            i32 = 0x43414E59;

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
    let step64: i64 = step;
    let offset: i64 = index + 10000 * step64;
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

struct CarverReplaceableCache {
    initialized: bool      = false,
    ids:         u16[..48] = [],
}

var g_carver_rep_cache = CarverReplaceableCache {};

fn push_carver_replaceable_name(name: const u8[:]) {
    let id = blocks::id_by_name(name);
    if id != blocks::AIR && g_carver_rep_cache.ids.len < 48 {
        g_carver_rep_cache.ids.push(id);
    }
}

// Lazily caches the 39 additional Vanilla `#minecraft:overworld_carver_replaceables` + geode/dripstone
// default block-state IDs via `blocks::id_by_name` (VP-WG04.md:89). Note: Java 26.3 replaced the tag
// file with `#minecraft:uncarvable` (`["minecraft:bedrock"]`), while `test_area03_worldgen.goose:1422`
// asserts `carver_is_replaceable(blocks::WATER) == false`, so water, lava, air, and bedrock stay excluded.
fn ensure_carver_replaceable_ids() {
    if g_carver_rep_cache.initialized {
        return;
    }
    g_carver_rep_cache.initialized = true;
    // #base_stone_overworld extra
    push_carver_replaceable_name("minecraft:tuff");
    // #dirt / mud / moss extras
    push_carver_replaceable_name("minecraft:podzol");
    push_carver_replaceable_name("minecraft:coarse_dirt");
    push_carver_replaceable_name("minecraft:rooted_dirt");
    push_carver_replaceable_name("minecraft:moss_block");
    push_carver_replaceable_name("minecraft:pale_moss_block");
    push_carver_replaceable_name("minecraft:mud");
    push_carver_replaceable_name("minecraft:muddy_mangrove_roots");
    // #sand / suspicious / sandstone extras
    push_carver_replaceable_name("minecraft:suspicious_sand");
    push_carver_replaceable_name("minecraft:suspicious_gravel");
    push_carver_replaceable_name("minecraft:sandstone");
    push_carver_replaceable_name("minecraft:red_sandstone");
    // Geode / dripstone / cave surface blocks
    push_carver_replaceable_name("minecraft:calcite");
    push_carver_replaceable_name("minecraft:dripstone_block");
    push_carver_replaceable_name("minecraft:amethyst_block");
    push_carver_replaceable_name("minecraft:smooth_basalt");
    // Ice / snow extras
    push_carver_replaceable_name("minecraft:packed_ice");
    push_carver_replaceable_name("minecraft:powder_snow");
    // #iron_ores / #copper_ores / raw metal vein blocks
    push_carver_replaceable_name("minecraft:deepslate_iron_ore");
    push_carver_replaceable_name("minecraft:copper_ore");
    push_carver_replaceable_name("minecraft:deepslate_copper_ore");
    push_carver_replaceable_name("minecraft:raw_iron_block");
    // #terracotta (plain + 16 dyed variants)
    push_carver_replaceable_name("minecraft:terracotta");
    push_carver_replaceable_name("minecraft:white_terracotta");
    push_carver_replaceable_name("minecraft:orange_terracotta");
    push_carver_replaceable_name("minecraft:magenta_terracotta");
    push_carver_replaceable_name("minecraft:light_blue_terracotta");
    push_carver_replaceable_name("minecraft:yellow_terracotta");
    push_carver_replaceable_name("minecraft:lime_terracotta");
    push_carver_replaceable_name("minecraft:pink_terracotta");
    push_carver_replaceable_name("minecraft:gray_terracotta");
    push_carver_replaceable_name("minecraft:light_gray_terracotta");
    push_carver_replaceable_name("minecraft:cyan_terracotta");
    push_carver_replaceable_name("minecraft:purple_terracotta");
    push_carver_replaceable_name("minecraft:blue_terracotta");
    push_carver_replaceable_name("minecraft:brown_terracotta");
    push_carver_replaceable_name("minecraft:green_terracotta");
    push_carver_replaceable_name("minecraft:red_terracotta");
    push_carver_replaceable_name("minecraft:black_terracotta");
}

fn carver_is_replaceable(state: u16) -> bool {
    let base = blocks::default_state_id(state);
    if base == blocks::AIR || base == blocks::CAVE_AIR || base == blocks::BEDROCK || base == blocks::WATER || base == blocks::LAVA {
        return false;
    }
    if base == blocks::STONE
        || base == blocks::GRANITE
        || base == blocks::DIORITE
        || base == blocks::ANDESITE
        || base == blocks::DEEPSLATE
        || base == blocks::DIRT
        || base == blocks::GRASS_BLOCK
        || base == blocks::MYCELIUM
        || base == blocks::SAND
        || base == blocks::RED_SAND
        || base == blocks::GRAVEL
        || base == blocks::IRON_ORE
        || base == blocks::SNOW
        || base == blocks::SNOW_BLOCK
    {
        return true;
    }
    ensure_carver_replaceable_ids();
    for id in g_carver_rep_cache.ids {
        if base == id {
            return true;
        }
    }
    return false;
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

// Exact Java CanyonWorldCarver.shouldSkip vertical ravine profile: (dx^2 + dz^2 + dy^2 / 6.0) < 1.0.
fn carver_canyon_ellipsoid_contains(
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
    return (h_dist_sq + (dy * dy) / 6.0) < 1.0;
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
    let is_steep = !is_canyon && legacy_next_int_bound(r, 6) == 0;
    let total_steps: f64 = step_count;
    var step: i32 = 0;

    while step < step_count {
        let progress = step / total_steps;
        let horiz_r = 1.5 + sin(CARVER_PI * progress) * thickness;
        let vert_r = horiz_r * y_scale;

        if is_canyon {
            if carver_canyon_ellipsoid_contains(bx, by, bz, x, y, z, horiz_r, vert_r, floor_level) {
                return true;
            }
        } else {
            if carver_ellipsoid_contains(bx, by, bz, x, y, z, horiz_r, vert_r, floor_level) {
                return true;
            }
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
            if is_steep {
                pitch = pitch * 0.92;
            } else {
                pitch = pitch * 0.7;
            }
            pitch = pitch + pitch_delta * 0.1;
            yaw = yaw + yaw_delta * 0.1;
            pitch_delta = pitch_delta * 0.9 + (legacy_next_float(r) - legacy_next_float(r)) * legacy_next_float(r) * 2.0;
            yaw_delta = yaw_delta * 0.75 + (legacy_next_float(r) - legacy_next_float(r)) * legacy_next_float(r) * 4.0;
        }
        step = step + 1;
    }
    return false;
}

fn carver_chunk_cave_family_hits(
    world_seed:   i64,
    carver_index: i64,
    probability:  f64,
    min_start_y:  i32,
    max_start_y:  i32,
    ncx:          i32,
    ncz:          i32,
    bx:           i32,
    by:           i32,
    bz:           i32,
) -> bool {
    var r = legacy_from_seed(0);
    wg_set_large_feature_seed(r, world_seed + carver_index, ncx, ncz);
    if legacy_next_double(r) >= probability {
        return false;
    }

    let max_range = CARVER_NEIGHBOR_RADIUS * 16 - 16;
    let c1 = legacy_next_int_bound(r, CARVER_CAVE_BOUND) + 1;
    let c2 = legacy_next_int_bound(r, c1) + 1;
    let cave_count = legacy_next_int_bound(r, c2);
    let y_span = (max_start_y - min_start_y) + 1;
    var i: i32 = 0;
    while i < cave_count {
        let start_x: f64 = (ncx * 16) + legacy_next_int_bound(r, 16);
        let start_y: f64 = min_start_y + legacy_next_int_bound(r, y_span);
        let start_z: f64 = (ncz * 16) + legacy_next_int_bound(r, 16);
        let horiz_mult = 0.7 + legacy_next_float(r) * 0.7;
        let vert_mult = 0.8 + legacy_next_float(r) * 0.5;
        let floor_level = -1.0 + legacy_next_float(r) * 0.6;
        let base_y_scale = 0.1 + legacy_next_float(r) * 0.8;

        var tunnels: i32 = 1;
        if legacy_next_int_bound(r, 4) == 0 {
            let room_radius = 1.0 + legacy_next_float(r) * 6.0;
            let room_horiz = (1.5 + room_radius) * horiz_mult;
            let room_vert = room_horiz * 0.5 * vert_mult;
            if carver_ellipsoid_contains(bx, by, bz, start_x, start_y, start_z, room_horiz, room_vert, floor_level) {
                return true;
            }
            tunnels = tunnels + legacy_next_int_bound(r, 4);
        }

        var t: i32 = 0;
        while t < tunnels {
            let yaw = legacy_next_float(r) * CARVER_TWO_PI;
            let pitch = (legacy_next_float(r) - 0.5) * 0.25;
            let thickness = (legacy_next_float(r) * 2.0 + legacy_next_float(r)) * horiz_mult;
            let y_scale = base_y_scale * (vert_mult / horiz_mult);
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
                y_scale,
                floor_level,
                false,
            ) {
                return true;
            }
            t = t + 1;
        }
        i = i + 1;
    }
    return false;
}

fn carver_chunk_cave_hits(world_seed: i64, ncx: i32, ncz: i32, bx: i32, by: i32, bz: i32) -> bool {
    return carver_chunk_cave_family_hits(
        world_seed,
        CARVER_INDEX_CAVE,
        CARVER_CAVE_PROBABILITY,
        CARVER_MIN_Y,
        CARVER_MAX_Y,
        ncx,
        ncz,
        bx,
        by,
        bz,
    );
}

fn carver_chunk_extra_cave_hits(world_seed: i64, ncx: i32, ncz: i32, bx: i32, by: i32, bz: i32) -> bool {
    return carver_chunk_cave_family_hits(
        world_seed,
        CARVER_INDEX_EXTRA_CAVE,
        CARVER_EXTRA_CAVE_PROBABILITY,
        CARVER_MIN_Y,
        CARVER_EXTRA_CAVE_MAX_Y,
        ncx,
        ncz,
        bx,
        by,
        bz,
    );
}

fn carver_chunk_canyon_hits(world_seed: i64, ncx: i32, ncz: i32, bx: i32, by: i32, bz: i32) -> bool {
    var r = legacy_from_seed(0);
    wg_set_large_feature_seed(r, world_seed + CARVER_INDEX_CANYON, ncx, ncz);
    if legacy_next_double(r) >= CARVER_CANYON_PROBABILITY {
        return false;
    }

    let max_range = CARVER_NEIGHBOR_RADIUS * 16 - 16;
    let start_x: f64 = (ncx * 16) + legacy_next_int_bound(r, 16);
    let start_y: f64 = 10 + legacy_next_int_bound(r, 58);
    let start_z: f64 = (ncz * 16) + legacy_next_int_bound(r, 16);
    let yaw = legacy_next_float(r) * CARVER_TWO_PI;
    let pitch = (legacy_next_float(r) - 0.5) * 0.25;
    let distance_factor = 0.75 + legacy_next_float(r) * 0.25;
    let horiz_factor = 0.75 + legacy_next_float(r) * 0.25;
    let thickness = (legacy_next_float(r) * 2.0 + legacy_next_float(r)) * 2.0 * horiz_factor;
    let base_steps = max_range - legacy_next_int_bound(r, max_range / 4);
    let step_count = (base_steps * distance_factor) as i32;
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
    if by < CARVER_WORLD_MIN_Y || by > CARVER_WORLD_MAX_Y {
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
            if carver_chunk_extra_cave_hits(world_seed, ncx, ncz, bx, by, bz) {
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
