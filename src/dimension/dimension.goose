// Dimension registry and procedural generators for Overworld, Nether (0..127), and End (0..255).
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

fn spec(k: DimensionKind) -> DimensionSpec {
    return match k {
        Overworld => DimensionSpec { kind: DimensionKind.Overworld, id: "minecraft:overworld", min_y: -64, height: 384, sea_level: 63, has_skylight: true, has_ceiling: false, coordinate_scale: 1.0 },
        Nether => DimensionSpec { kind: DimensionKind.Nether, id: "minecraft:the_nether", min_y: 0, height: 128, sea_level: 31, has_skylight: false, has_ceiling: true, coordinate_scale: 8.0 },
        End => DimensionSpec { kind: DimensionKind.End, id: "minecraft:the_end", min_y: 0, height: 256, sea_level: 0, has_skylight: false, has_ceiling: false, coordinate_scale: 1.0 },
    };
}

fn dimension_id(k: DimensionKind) -> i32 {
    return match k {
        Overworld => 0,
        Nether => -1,
        End => 1,
    };
}

// Scales horizontal (x, z) coordinates across dimensions (8x Overworld <-> Nether).
fn scale_coords(from: DimensionKind, to: DimensionKind, x: f64, z: f64) -> f64, f64 {
    let f_scale = spec(from).coordinate_scale;
    let t_scale = spec(to).coordinate_scale;
    if f_scale == t_scale { return x, z; }
    let ratio = f_scale / t_scale;
    return x * ratio, z * ratio;
}

fn check_portal_axis_x(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    for dx in 2 {
        for dy in 3 {
            if world::get_block(w, x + (dx as i32), y + (dy as i32), z) != blocks::AIR {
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
            if world::get_block(w, x, y + (dy as i32), z + (dz as i32)) != blocks::AIR {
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

// Validates whether (x, y, z) is the bottom-left interior air block of a 4x5 Obsidian Nether portal frame.
fn is_valid_nether_portal(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return check_portal_axis_x(w, x, y, z) || check_portal_axis_z(w, x, y, z);
}

fn end_spawn_platform() -> f64, f64, f64 {
    return 100.5, 49.0, 0.5;
}

// Nether generator: bedrock floor (0..4), lava ocean (<=31), 3D cavern density, bedrock ceiling (123..127).
fn generate_nether(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.cx = cx;
    c.cz = cz;
    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;
            c.biomes[lz * 16 + lx] = BIOME_NETHER_WASTES;
            let floor_h = 28 + (terrain::value_noise_2d(seed + 11, wx * 0.04, wz * 0.04) * 24.0) as i32;
            let ceil_h = 92 + (terrain::value_noise_2d(seed + 29, wx * 0.04, wz * 0.04) * 24.0) as i32;

            var y: i32 = 0;
            while y <= 127 {
                var blk = blocks::AIR;
                if y == 0 || y == 127 {
                    blk = blocks::BEDROCK;
                } else if y < 4 || y > 123 {
                    blk = if (terrain::hash2d(seed + y * 7, wx, wz) & 1) == 0 { blocks::BEDROCK } else { blocks::NETHERRACK };
                } else if y <= floor_h || y >= ceil_h {
                    if y == floor_h && y >= 30 && y <= 35 && (terrain::hash2d(seed + 53, wx, wz) & 7) == 0 {
                        blk = blocks::SOUL_SAND;
                    } else if y == ceil_h && (terrain::hash2d(seed + 97, wx, wz) & 63) == 0 {
                        blk = blocks::GLOWSTONE;
                    } else {
                        blk = blocks::NETHERRACK;
                    }
                } else if y <= 31 {
                    blk = blocks::LAVA;
                }
                c.blocks[chunk::block_index(x, y, z)] = blk;
                y++;
            }
        }
    }
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
}

// End generator: central End island (radius ~64) with End Stone + 10 obsidian pillars + outer void.
fn generate_end(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.cx = cx;
    c.cz = cz;
    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;
            c.biomes[lz * 16 + lx] = BIOME_THE_END;
            let dist = sqrt((wx * wx + wz * wz) as f64);

            if dist <= 64.0 {
                let edge = 1.0 - (dist / 64.0);
                let top = 56 + (edge * 8.0 + terrain::value_noise_2d(seed + 71, wx * 0.05, wz * 0.05) * 4.0) as i32;
                let bot = 54 - (edge * 22.0) as i32;
                var y = bot;
                while y <= top {
                    c.blocks[chunk::block_index(x, y, z)] = blocks::END_STONE;
                    y++;
                }
                // Ring of obsidian pillars at radius ~42
                if dist >= 40.5 && dist <= 43.5 && ((wx + wz) % 13 == 0) {
                    var py = top + 1;
                    while py <= top + 28 {
                        c.blocks[chunk::block_index(x, py, z)] = blocks::OBSIDIAN;
                        py++;
                    }
                }
            }
        }
    }
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
}
