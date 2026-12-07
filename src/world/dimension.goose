// Dimension registry, portal transition scaling, Xoroshiro128++ 3D-noise Nether (0..127),
// and End (main island + 10 obsidian pillars + radius-1000 outer End islands).
//
// Public invariants:
// - Canonical vertical/scale specs: Overworld (`-64..319`, height `384`, logical `384`, sea `63`, scale `1.0`),
//   Nether (`0..255`, height `256`, logical `128`, sea `32`, scale `8.0`), End (`0..255`, height `256`, logical `256`, sea `0`, scale `1.0`).
// - `portal_transition` scales `(x, z)` by `from.scale / to.scale`, sanitizes non-finite inputs,
//   clamps horizontal coords to `[-29999968..29999968]` (world border minus 16-block margin),
//   clamps Nether Y to `[34..120]` and Overworld Y to `[-63..318]`, and routes End to `end_spawn_platform()`.
namespace dimension;

import std;
import gameplay.blocks;
import world.chunk;
import world.terrain;
import world.world;

const BIOME_BASALT_DELTAS:     u8 = terrain::BIOME_BASALT_DELTAS;
const BIOME_CRIMSON_FOREST:    u8 = terrain::BIOME_CRIMSON_FOREST;
const BIOME_NETHER_WASTES:     u8 = terrain::BIOME_NETHER_WASTES;
const BIOME_SOUL_SAND_VALLEY:  u8 = terrain::BIOME_SOUL_SAND_VALLEY;
const BIOME_WARPED_FOREST:     u8 = terrain::BIOME_WARPED_FOREST;
const BIOME_END_BARRENS:       u8 = terrain::BIOME_END_BARRENS;
const BIOME_END_HIGHLANDS:     u8 = terrain::BIOME_END_HIGHLANDS;
const BIOME_END_MIDLANDS:      u8 = terrain::BIOME_END_MIDLANDS;
const BIOME_SMALL_END_ISLANDS: u8 = terrain::BIOME_SMALL_END_ISLANDS;
const BIOME_THE_END:           u8 = terrain::BIOME_THE_END;

enum DimensionKind {
    Overworld,
    Nether,
    End,
}

struct DimensionSpec {
    kind:             DimensionKind,
    id:               u8[..32],
    min_y:            i32,
    height:           i32,
    logical_height:   i32,
    sea_level:        i32,
    has_skylight:     bool,
    has_ceiling:      bool,
    coordinate_scale: f64,
}

fn spec(k: DimensionKind) -> DimensionSpec {
    return match k {
        Overworld => DimensionSpec { kind: DimensionKind.Overworld, id: "minecraft:overworld", min_y: -64, height: 384, logical_height: 384, sea_level: 63, has_skylight: true, has_ceiling: false, coordinate_scale: 1.0 },
        Nether => DimensionSpec { kind: DimensionKind.Nether, id: "minecraft:the_nether", min_y: 0, height: 256, logical_height: 128, sea_level: 32, has_skylight: false, has_ceiling: true, coordinate_scale: 8.0 },
        End => DimensionSpec { kind: DimensionKind.End, id: "minecraft:the_end", min_y: 0, height: 256, logical_height: 256, sea_level: 0, has_skylight: false, has_ceiling: false, coordinate_scale: 1.0 },
    };
}

fn dimension_id(k: DimensionKind) -> i32 {
    return match k {
        Overworld => world::DIM_OVERWORLD,
        Nether => world::DIM_NETHER,
        End => world::DIM_END,
    };
}

const WORLD_BORDER_MAX:       f64 = 29999984.0;
const PORTAL_BORDER_MARGIN:   f64 = 16.0;
const PORTAL_COORD_LIMIT:     f64 = WORLD_BORDER_MAX - PORTAL_BORDER_MARGIN;
const PORTAL_COORD_BOUND_I32: i32 = 30000000;

fn clamp_portal_coord(v: f64) -> f64 {
    if !is_finite(v) { return 0.0; }
    if v < -PORTAL_COORD_LIMIT { return -PORTAL_COORD_LIMIT; }
    if v > PORTAL_COORD_LIMIT { return PORTAL_COORD_LIMIT; }
    return v;
}

fn scale_coords(from: DimensionKind, to: DimensionKind, x: f64, z: f64) -> f64, f64 {
    let sx_in = if is_finite(x) { x } else { 0.0 };
    let sz_in = if is_finite(z) { z } else { 0.0 };
    let f_scale = spec(from).coordinate_scale;
    let t_scale = spec(to).coordinate_scale;
    if f_scale == t_scale || t_scale <= 0.0 { return sx_in, sz_in; }
    let ratio = f_scale / t_scale;
    let sx = sx_in * ratio;
    let sz = sz_in * ratio;
    let out_x = if is_finite(sx) { sx } else if sx_in < 0.0 { -PORTAL_COORD_LIMIT } else { PORTAL_COORD_LIMIT };
    let out_z = if is_finite(sz) { sz } else if sz_in < 0.0 { -PORTAL_COORD_LIMIT } else { PORTAL_COORD_LIMIT };
    return out_x, out_z;
}

// Computes target dimension & coordinates for a Nether or End portal transition.
fn portal_transition(from: DimensionKind, to: DimensionKind, x: f64, y: f64, z: f64) -> i32, f64, f64, f64 {
    let tid = dimension_id(to);
    if tid == world::DIM_END {
        let ex, ey, ez = end_spawn_platform();
        return tid, ex, ey, ez;
    }
    let raw_tx, raw_tz = scale_coords(from, to, x, z);
    let tx = clamp_portal_coord(raw_tx);
    let tz = clamp_portal_coord(raw_tz);
    var ty = if is_finite(y) { y } else { 64.0 };
    if tid == world::DIM_NETHER {
        if ty < 34.0 { ty = 34.0; }
        if ty > 120.0 { ty = 120.0; }
    } else {
        let to_spec = spec(to);
        let min_ow: f64 = to_spec.min_y + 1;
        let max_ow: f64 = to_spec.min_y + to_spec.height - 2;
        if ty < min_ow { ty = min_ow; }
        if ty > max_ow { ty = max_ow; }
    }
    return tid, tx, ty, tz;
}

const NETHER_PORTAL_MIN_WIDTH:  i32 = 2;
const NETHER_PORTAL_MAX_WIDTH:  i32 = 21;
const NETHER_PORTAL_MIN_HEIGHT: i32 = 3;
const NETHER_PORTAL_MAX_HEIGHT: i32 = 21;

fn check_portal_axis_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, step_x: i32, step_z: i32) -> bool {
    if !((step_x == 1 && step_z == 0) || (step_x == 0 && step_z == 1)) {
        return false;
    }
    if x < -PORTAL_COORD_BOUND_I32 || x > PORTAL_COORD_BOUND_I32 || z < -PORTAL_COORD_BOUND_I32 || z > PORTAL_COORD_BOUND_I32 {
        return false;
    }
    if y < chunk::MIN_Y || y > chunk::MAX_Y {
        return false;
    }
    if !blocks::is_air_like(world::get_block_dim(w, dim, x, y, z)) {
        return false;
    }

    // 1. Scan downward to the bottom-most interior air block resting on obsidian.
    var bottom_y:   i32 = y;
    var down_steps: i32 = 0;
    while down_steps < NETHER_PORTAL_MAX_HEIGHT && bottom_y > chunk::MIN_Y && blocks::is_air_like(world::get_block_dim(w, dim, x, bottom_y - 1, z)) {
        bottom_y -= 1;
        down_steps += 1;
    }
    if bottom_y <= chunk::MIN_Y || world::get_block_dim(w, dim, x, bottom_y - 1, z) != blocks::OBSIDIAN {
        return false;
    }

    // 2. Scan along negative axis at bottom_y to the left-most interior air block bounded by obsidian.
    var left_x:     i32 = x;
    var left_z:     i32 = z;
    var left_steps: i32 = 0;
    while left_steps < NETHER_PORTAL_MAX_WIDTH && blocks::is_air_like(world::get_block_dim(w, dim, left_x - step_x, bottom_y, left_z - step_z)) {
        left_x -= step_x;
        left_z -= step_z;
        left_steps += 1;
    }
    if world::get_block_dim(w, dim, left_x - step_x, bottom_y, left_z - step_z) != blocks::OBSIDIAN {
        return false;
    }

    // 3. Measure contiguous inner width [2..21] along positive axis and verify obsidian floor.
    var width: i32 = 0;
    while width <= NETHER_PORTAL_MAX_WIDTH {
        let cur_x: i32 = left_x + width * step_x;
        let cur_z: i32 = left_z + width * step_z;
        let blk:   u16 = world::get_block_dim(w, dim, cur_x, bottom_y, cur_z);
        if blk == blocks::OBSIDIAN {
            break;
        }
        if width == NETHER_PORTAL_MAX_WIDTH || !blocks::is_air_like(blk) {
            return false;
        }
        if world::get_block_dim(w, dim, cur_x, bottom_y - 1, cur_z) != blocks::OBSIDIAN {
            return false;
        }
        width += 1;
    }
    if width < NETHER_PORTAL_MIN_WIDTH || width > NETHER_PORTAL_MAX_WIDTH {
        return false;
    }

    // 4. Measure contiguous inner height [3..21] and verify side pillars and obsidian top border.
    var height: i32 = 0;
    while height <= NETHER_PORTAL_MAX_HEIGHT {
        let cur_y: i32 = bottom_y + height;
        if cur_y > chunk::MAX_Y {
            return false;
        }
        if world::get_block_dim(w, dim, left_x, cur_y, left_z) == blocks::OBSIDIAN {
            var top_i: i32 = 0;
            while top_i < width {
                if world::get_block_dim(w, dim, left_x + top_i * step_x, cur_y, left_z + top_i * step_z) != blocks::OBSIDIAN {
                    return false;
                }
                top_i += 1;
            }
            break;
        }
        if height == NETHER_PORTAL_MAX_HEIGHT {
            return false;
        }
        if world::get_block_dim(w, dim, left_x - step_x, cur_y, left_z - step_z) != blocks::OBSIDIAN {
            return false;
        }
        if world::get_block_dim(w, dim, left_x + width * step_x, cur_y, left_z + width * step_z) != blocks::OBSIDIAN {
            return false;
        }
        var inner_i: i32 = 0;
        while inner_i < width {
            if !blocks::is_air_like(world::get_block_dim(w, dim, left_x + inner_i * step_x, cur_y, left_z + inner_i * step_z)) {
                return false;
            }
            inner_i += 1;
        }
        height += 1;
    }
    if height < NETHER_PORTAL_MIN_HEIGHT || height > NETHER_PORTAL_MAX_HEIGHT {
        return false;
    }
    return true;
}

fn check_portal_axis_x_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return check_portal_axis_dim(w, dim, x, y, z, 1, 0);
}

fn check_portal_axis_x(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return check_portal_axis_x_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn check_portal_axis_z_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return check_portal_axis_dim(w, dim, x, y, z, 0, 1);
}

fn check_portal_axis_z(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return check_portal_axis_z_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn is_valid_nether_portal_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return check_portal_axis_x_dim(w, dim, x, y, z) || check_portal_axis_z_dim(w, dim, x, y, z);
}

fn is_valid_nether_portal(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return is_valid_nether_portal_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn end_spawn_platform() -> f64, f64, f64 {
    return 100.5, 49.0, 0.5;
}

// Delegates to terrain::generate_nether so world::ensure_chunk_dim and dimension:: share one implementation.
fn generate_nether(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    terrain::generate_nether(c, seed, cx, cz);
}

// Delegates to terrain::generate_end so world::ensure_chunk_dim and dimension:: share one implementation.
fn generate_end(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    terrain::generate_end(c, seed, cx, cz);
}
