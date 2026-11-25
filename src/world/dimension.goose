// Dimension registry, portal transition scaling, Xoroshiro128++ 3D-noise Nether (0..127),
// and End (main island + 10 obsidian pillars + radius-1000 outer End islands).
namespace dimension;

import std;
import math;
import gameplay.blocks;
import world.chunk;
import world.terrain;
import world.world;

const BIOME_NETHER_WASTES: u8 = 35;
const BIOME_THE_END:       u8 = 58;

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

struct Xoroshiro {
    lo: u64,
    hi: u64,
}

fn rotl64(x: u64, k: u64) -> u64 {
    return (x << k) | (x >> (64 - k));
}

fn xoroshiro_seed(seed: i64, salt: u64) -> Xoroshiro {
    var s = (seed as! u64) ^ salt;
    s = (s ^ (s >> 30)) * 0xBF58476D1CE4E5B9;
    let lo = (s ^ (s >> 27)) * 0x94D049BB133111EB;
    var s2 = lo + 0x9E3779B97F4A7C15;
    s2 = (s2 ^ (s2 >> 30)) * 0xBF58476D1CE4E5B9;
    let hi = (s2 ^ (s2 >> 27)) * 0x94D049BB133111EB;
    return Xoroshiro { lo: lo ^ (lo >> 31), hi: hi ^ (hi >> 31) };
}

fn xoroshiro_next(x: Xoroshiro&) -> u64 {
    let s0 = x.lo;
    var s1 = x.hi;
    let res = rotl64(s0 + s1, 17) + s0;
    s1 = s1 ^ s0;
    x.lo = rotl64(s0, 49) ^ s1 ^ (s1 << 21);
    x.hi = rotl64(s1, 28);
    return res;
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
    } else if ty < 64.0 {
        ty = 64.0;
    }
    return tid, tx, ty, tz;
}

fn check_portal_axis_x(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    for dx in 2 {
        for dy in 3 {
            if !blocks::is_air_like(world::get_block(w, x + (dx as i32), y + (dy as i32), z)) {
                return false;
            }
        }
    }
    for dx in 2 {
        if world::get_block(w, x + (dx as i32), y - 1, z) != blocks::OBSIDIAN { return false; }
        if world::get_block(w, x + (dx as i32), y + 3, z) != blocks::OBSIDIAN { return false; }
    }
    for dy in 3 {
        if world::get_block(w, x - 1, y + (dy as i32), z) != blocks::OBSIDIAN { return false; }
        if world::get_block(w, x + 2, y + (dy as i32), z) != blocks::OBSIDIAN { return false; }
    }
    return true;
}

fn check_portal_axis_z(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    for dz in 2 {
        for dy in 3 {
            if !blocks::is_air_like(world::get_block(w, x, y + (dy as i32), z + (dz as i32))) {
                return false;
            }
        }
    }
    for dz in 2 {
        if world::get_block(w, x, y - 1, z + (dz as i32)) != blocks::OBSIDIAN { return false; }
        if world::get_block(w, x, y + 3, z + (dz as i32)) != blocks::OBSIDIAN { return false; }
    }
    for dy in 3 {
        if world::get_block(w, x, y + (dy as i32), z - 1) != blocks::OBSIDIAN { return false; }
        if world::get_block(w, x, y + (dy as i32), z + 2) != blocks::OBSIDIAN { return false; }
    }
    return true;
}

fn is_valid_nether_portal(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return check_portal_axis_x(w, x, y, z) || check_portal_axis_z(w, x, y, z);
}

fn end_spawn_platform() -> f64, f64, f64 {
    return 100.5, 49.0, 0.5;
}

// 3D noise + Xoroshiro Nether generator: bedrock floor (0..4), lava sea (<=31),
// 3D cavern density with ledges/pillars, soul sand shores, glowstone ceiling, bedrock roof (123..127).
fn generate_nether(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.dim = world::DIM_NETHER;
    c.cx = cx;
    c.cz = cz;
    chunk::clear_blocks(c);
    chunk::fill_biomes(c, BIOME_NETHER_WASTES);

    var prng = xoroshiro_seed(seed, ((cx as! u64) * 341873128712) ^ ((cz as! u64) * 132897987541));

    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;

            var y: i32 = 0;
            while y <= 127 {
                var blk = blocks::AIR;
                if y == 0 || y == 127 {
                    blk = blocks::BEDROCK;
                } else if y < 5 || y > 122 {
                    let roll = xoroshiro_next(prng) & 3;
                    let dist_edge = if y < 5 { y } else { 127 - y };
                    blk = if (roll as i32) >= dist_edge { blocks::BEDROCK } else { blocks::NETHERRACK };
                } else {
                    // 3D cavern density: solid near floor/ceiling, carved in middle Y=32..96
                    let n3 = terrain::value_noise_3d(seed + 419, wx * 0.035, y * 0.05, wz * 0.035) * 0.7 +
                             terrain::value_noise_3d(seed + 827, wx * 0.08, y * 0.08, wz * 0.08) * 0.3;
                    let mid_dist = abs(y - 64.0) / 60.0; // 0 at middle, ~1 near floor/ceiling
                    let density = n3 + mid_dist * 0.55;
                    if density > 0.72 {
                        if y >= 28 && y <= 35 && (xoroshiro_next(prng) & 15) == 0 {
                            blk = blocks::SOUL_SAND;
                        } else if y >= 85 && y <= 110 && (xoroshiro_next(prng) & 127) == 0 {
                            blk = blocks::GLOWSTONE;
                        } else {
                            blk = blocks::NETHERRACK;
                        }
                    } else if y <= 31 {
                        blk = blocks::LAVA;
                    }
                }
                if blk != blocks::AIR {
                    chunk::set_block_idx(c, chunk::block_index(x, y, z), blk);
                }
                y++;
            }
        }
    }
    chunk::compact_block_sections(c);
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
}

// End generator: main central End island (radius ~64), 10 obsidian pillars at radius ~42,
// void gap (64..1000), and outer End islands starting at radius >= 1000.
fn generate_end(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.dim = world::DIM_END;
    c.cx = cx;
    c.cz = cz;
    chunk::clear_blocks(c);
    chunk::fill_biomes(c, BIOME_THE_END);

    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;
            let dist = sqrt((wx * wx + wz * wz) as f64);

            if dist <= 64.0 {
                let edge = 1.0 - (dist / 64.0);
                let top = 56 + (edge * 8.0 + terrain::value_noise_2d(seed + 71, wx * 0.05, wz * 0.05) * 4.0) as i32;
                let bot = 54 - (edge * 22.0) as i32;
                var y = bot;
                while y <= top {
                    chunk::set_block_idx(c, chunk::block_index(x, y, z), blocks::END_STONE);
                    y++;
                }
                // Ring of obsidian pillars at radius ~42
                if dist >= 40.5 && dist <= 43.5 && ((wx + wz) % 13 == 0) {
                    var py = top + 1;
                    while py <= top + 28 {
                        chunk::set_block_idx(c, chunk::block_index(x, py, z), blocks::OBSIDIAN);
                        py++;
                    }
                    chunk::set_block_idx(c, chunk::block_index(x, top + 29, z), blocks::BEDROCK);
                }
            } else if dist >= 1000.0 {
                // Outer End islands (radius >= 1000)
                let island_n = terrain::value_noise_2d(seed + 31337, wx * 0.015, wz * 0.015);
                if island_n > 0.62 {
                    let strength = (island_n - 0.62) / 0.38;
                    let top = 56 + (strength * 14.0) as i32;
                    let bot = 54 - (strength * 18.0) as i32;
                    var y = bot;
                    while y <= top {
                        chunk::set_block_idx(c, chunk::block_index(x, y, z), blocks::END_STONE);
                        y++;
                    }
                }
            }
        }
    }
    chunk::compact_block_sections(c);
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
}
