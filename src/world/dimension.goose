// Dimension registry, portal transition scaling, Xoroshiro128++ 3D-noise Nether (0..127),
// and End (main island + 10 obsidian pillars + radius-1000 outer End islands).
//
// Public invariants:
// - Canonical vertical/scale specs: Overworld (`-64..319`, scale `1.0`), Nether (`0..127`, scale `8.0`), End (`0..255`, scale `1.0`).
// - `portal_transition` scales `(x, z)` by `from.scale / to.scale`, clamps Nether Y to `[34..120]` and Overworld Y to `[-63..318]`, and routes End to `end_spawn_platform()`.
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
    sea_level:        i32,
    has_skylight:     bool,
    has_ceiling:      bool,
    coordinate_scale: f64,
}

fn spec(k: DimensionKind) -> DimensionSpec {
    return match k {
        Overworld => DimensionSpec { kind: DimensionKind.Overworld, id: "minecraft:overworld", min_y: -64, height: 384, sea_level: 63, has_skylight: true, has_ceiling: false, coordinate_scale: 1.0 },
        Nether => DimensionSpec { kind: DimensionKind.Nether, id: "minecraft:the_nether", min_y: 0, height: 128, sea_level: 31, has_skylight: false, has_ceiling: true, coordinate_scale: 8.0 },
        End => DimensionSpec { kind: DimensionKind.End, id: "minecraft:the_end", min_y: 0, height: 256, sea_level: 0, has_skylight: false, has_ceiling: false, coordinate_scale: 1.0 },
    };
}

fn dimension_id(k: DimensionKind) -> i32 {
    return match k {
        Overworld => world::DIM_OVERWORLD,
        Nether => world::DIM_NETHER,
        End => world::DIM_END,
    };
}

fn scale_coords(from: DimensionKind, to: DimensionKind, x: f64, z: f64) -> f64, f64 {
    let f_scale = spec(from).coordinate_scale;
    let t_scale = spec(to).coordinate_scale;
    if f_scale == t_scale { return x, z; }
    let ratio = f_scale / t_scale;
    return x * ratio, z * ratio;
}

// Computes target dimension & coordinates for a Nether or End portal transition.
fn portal_transition(from: DimensionKind, to: DimensionKind, x: f64, y: f64, z: f64) -> i32, f64, f64, f64 {
    let tid = dimension_id(to);
    if tid == world::DIM_END {
        let ex, ey, ez = end_spawn_platform();
        return tid, ex, ey, ez;
    }
    let tx, tz = scale_coords(from, to, x, z);
    var ty = y;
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

fn check_portal_axis_x_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    for dx in 2 {
        for dy in 3 {
            if !blocks::is_air_like(world::get_block_dim(w, dim, x + (dx as i32), y + (dy as i32), z)) {
                return false;
            }
        }
    }
    for dx in 2 {
        if world::get_block_dim(w, dim, x + (dx as i32), y - 1, z) != blocks::OBSIDIAN { return false; }
        if world::get_block_dim(w, dim, x + (dx as i32), y + 3, z) != blocks::OBSIDIAN { return false; }
    }
    for dy in 3 {
        if world::get_block_dim(w, dim, x - 1, y + (dy as i32), z) != blocks::OBSIDIAN { return false; }
        if world::get_block_dim(w, dim, x + 2, y + (dy as i32), z) != blocks::OBSIDIAN { return false; }
    }
    return true;
}

fn check_portal_axis_x(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return check_portal_axis_x_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn check_portal_axis_z_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    for dz in 2 {
        for dy in 3 {
            if !blocks::is_air_like(world::get_block_dim(w, dim, x, y + (dy as i32), z + (dz as i32))) {
                return false;
            }
        }
    }
    for dz in 2 {
        if world::get_block_dim(w, dim, x, y - 1, z + (dz as i32)) != blocks::OBSIDIAN { return false; }
        if world::get_block_dim(w, dim, x, y + 3, z + (dz as i32)) != blocks::OBSIDIAN { return false; }
    }
    for dy in 3 {
        if world::get_block_dim(w, dim, x, y + (dy as i32), z - 1) != blocks::OBSIDIAN { return false; }
        if world::get_block_dim(w, dim, x, y + (dy as i32), z + 2) != blocks::OBSIDIAN { return false; }
    }
    return true;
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
