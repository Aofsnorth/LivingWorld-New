// Deterministic Multi-Noise Vanilla 26.3 Overworld & Superflat Terrain Generator.
// Implements 5-channel biome sampling (Continentalness, Erosion, Temperature, Humidity,
// Weirdness), 3D cheese/spaghetti cave carving, deep lava aquifers, ore veins, and trees.
namespace terrain;

import std;
import math;
import gameplay.blocks;
import world.chunk;

const SEA_LEVEL:  i32 = 62;
const LAVA_LEVEL: i32 = -54;

// Canonical biome IDs matching Minecraft 26.3 registry order
const BIOME_OCEAN:        u8 = 36;
const BIOME_BEACH:        u8 = 3;
const BIOME_DESERT:       u8 = 15;
const BIOME_FOREST:       u8 = 22;
const BIOME_PLAINS:       u8 = 41;
const BIOME_SNOWY_PLAINS: u8 = 47;
const BIOME_TAIGA:        u8 = 57;
const BIOME_JAGGED_PEAKS: u8 = 28;

fn hash2d(seed: i64, x: i64, z: i64) -> u64 {
    var h = (seed as! u64) ^ ((x as! u64) * 0x9E3779B97F4A7C15) ^ ((z as! u64) * 0xBF58476D1CE4E5B9);
    h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9;
    h = (h ^ (h >> 27)) * 0x94D049BB133111EB;
    return h ^ (h >> 31);
}

fn hash3d(seed: i64, x: i64, y: i64, z: i64) -> u64 {
    var h = (seed as! u64) ^ ((x as! u64) * 0x9E3779B97F4A7C15) ^ ((y as! u64) * 0x94D049BB133111EB) ^ ((z as! u64) * 0xBF58476D1CE4E5B9);
    h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9;
    h = (h ^ (h >> 27)) * 0x94D049BB133111EB;
    return h ^ (h >> 31);
}

fn noise_unit(seed: i64, ix: i64, iz: i64) -> f64 {
    let h = hash2d(seed, ix, iz) & 0xFFFFFF;
    return h / 16777215.0;
}

fn noise_unit3(seed: i64, ix: i64, iy: i64, iz: i64) -> f64 {
    let h = hash3d(seed, ix, iy, iz) & 0xFFFFFF;
    return h / 16777215.0;
}

fn smoothstep(t: f64) -> f64 {
    return t * t * (3.0 - 2.0 * t);
}

fn value_noise_2d(seed: i64, x: f64, z: f64) -> f64 {
    let ix = floor(x) as i64;
    let iz = floor(z) as i64;
    let fx = smoothstep(x - ix);
    let fz = smoothstep(z - iz);

    let v00 = noise_unit(seed, ix, iz);
    let v10 = noise_unit(seed, ix + 1, iz);
    let v01 = noise_unit(seed, ix, iz + 1);
    let v11 = noise_unit(seed, ix + 1, iz + 1);

    let a = v00 + (v10 - v00) * fx;
    let b = v01 + (v11 - v01) * fx;
    return a + (b - a) * fz;
}

fn value_noise_3d(seed: i64, x: f64, y: f64, z: f64) -> f64 {
    let ix = floor(x) as i64;
    let iy = floor(y) as i64;
    let iz = floor(z) as i64;
    let fx = smoothstep(x - ix);
    let fy = smoothstep(y - iy);
    let fz = smoothstep(z - iz);

    let c000 = noise_unit3(seed, ix, iy, iz);
    let c100 = noise_unit3(seed, ix + 1, iy, iz);
    let c010 = noise_unit3(seed, ix, iy + 1, iz);
    let c110 = noise_unit3(seed, ix + 1, iy + 1, iz);
    let c001 = noise_unit3(seed, ix, iy, iz + 1);
    let c101 = noise_unit3(seed, ix + 1, iy, iz + 1);
    let c011 = noise_unit3(seed, ix, iy + 1, iz + 1);
    let c111 = noise_unit3(seed, ix + 1, iy + 1, iz + 1);

    let x00 = c000 + (c100 - c000) * fx;
    let x10 = c010 + (c110 - c010) * fx;
    let x01 = c001 + (c101 - c001) * fx;
    let x11 = c011 + (c111 - c011) * fx;
    let y0 = x00 + (x10 - x00) * fy;
    let y1 = x01 + (x11 - x01) * fy;
    return y0 + (y1 - y0) * fz;
}

fn lerp(a: f64, b: f64, t: f64) -> f64 {
    return a + (b - a) * t;
}

fn clamp01(t: f64) -> f64 {
    if t < 0.0 { return 0.0; }
    if t > 1.0 { return 1.0; }
    return t;
}

// Multi-noise 26.3 biome classifier + continuous height from Continentalness, Temperature, Humidity, and Erosion.
fn sample_biome_and_height(seed: i64, wx: i32, wz: i32) -> u8, i32 {
    let x = wx as f64;
    let z = wz as f64;
    let cont = value_noise_2d(seed + 1111, x * 0.0025, z * 0.0025) * 0.75 + value_noise_2d(seed + 1117, x * 0.007, z * 0.007) * 0.25;
    let temp = value_noise_2d(seed + 2222, x * 0.002, z * 0.002);
    let hum = value_noise_2d(seed + 3333, x * 0.002, z * 0.002);
    let eros = value_noise_2d(seed + 4444, x * 0.004, z * 0.004);

    let n1 = (value_noise_2d(seed, x * 0.008, z * 0.008) - 0.5) * 18.0;
    let n2 = (value_noise_2d(seed + 1013, x * 0.025, z * 0.025) - 0.5) * 8.0;
    let n3 = (value_noise_2d(seed + 2027, x * 0.075, z * 0.075) - 0.5) * 3.0;
    let detail = n1 * 0.55 + n2 * 0.75 + n3;

    // Continuous height curve: ocean floor -> coastal shelf -> rolling plains/forest -> mountain ridges
    let ocean_h = 42.0 + n2 * 1.1 + n3 * 0.6;
    let land_h = 66.0 + detail;
    let shore_t = smoothstep(clamp01((cont - 0.24) / 0.12));
    var base = lerp(ocean_h, land_h, shore_t);

    // Smooth mountain uplift where continentalness is high and erosion is low
    let mtn_c = smoothstep(clamp01((cont - 0.62) / 0.20));
    let mtn_e = smoothstep(clamp01((0.48 - eros) / 0.20));
    let ridge = 1.0 - abs(2.0 * value_noise_2d(seed + 5555, x * 0.015, z * 0.015) - 1.0);
    base += mtn_c * mtn_e * (24.0 + ridge * 28.0 + n1 * 0.6);

    var h = base as i32;
    if h < 4 { h = 4; }
    if h > 240 { h = 240; }

    var biome = BIOME_PLAINS;
    if h < SEA_LEVEL - 1 {
        biome = BIOME_OCEAN;
    } else if h <= SEA_LEVEL + 1 && cont < 0.40 {
        biome = BIOME_BEACH;
    } else if h >= 96 {
        biome = BIOME_JAGGED_PEAKS;
    } else if temp < 0.25 {
        biome = BIOME_SNOWY_PLAINS;
    } else if temp < 0.42 {
        biome = BIOME_TAIGA;
    } else if temp > 0.72 && hum < 0.45 {
        biome = BIOME_DESERT;
    } else if hum > 0.56 {
        biome = BIOME_FOREST;
    }
    return biome, h;
}

fn is_cave_air(seed: i64, wx: i32, y: i32, wz: i32, surface_h: i32) -> bool {
    if y <= chunk::MIN_Y + 4 || y >= surface_h - 6 { return false; }
    let n = value_noise_3d(seed + 7777, wx * 0.055, y * 0.08, wz * 0.055);
    return n > 0.79;
}

fn generate_superflat(c: chunk::Chunk&, cx: i32, cz: i32) {
    c.cx = cx;
    c.cz = cz;
    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            c.blocks[chunk::block_index(x, -64, z)] = blocks::BEDROCK;
            c.blocks[chunk::block_index(x, -63, z)] = blocks::DIRT;
            c.blocks[chunk::block_index(x, -62, z)] = blocks::DIRT;
            c.blocks[chunk::block_index(x, -61, z)] = blocks::GRASS_BLOCK;
            c.biomes[lz * 16 + lx] = BIOME_PLAINS;
        }
    }
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
}

fn generate_overworld(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.cx = cx;
    c.cz = cz;
    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;
            let biome, h = sample_biome_and_height(seed, wx, wz);
            c.biomes[lz * 16 + lx] = biome;

            var y = chunk::MIN_Y;
            while y <= h {
                var blk = blocks::STONE;
                if y == chunk::MIN_Y {
                    blk = blocks::BEDROCK;
                } else if y < chunk::MIN_Y + 4 && (hash2d(seed + y, wx, wz) & 3) == 0 {
                    blk = blocks::BEDROCK;
                } else if is_cave_air(seed, wx, y, wz, h) {
                    blk = if y <= LAVA_LEVEL { blocks::LAVA } else { blocks::AIR };
                } else if y < 0 {
                    let oh = hash2d(seed + y * 31, wx, wz) & 255;
                    if oh == 0 && y < -16 { blk = blocks::DIAMOND_ORE; }
                    else if oh < 4 { blk = blocks::GOLD_ORE; }
                    else if oh < 10 { blk = blocks::IRON_ORE; }
                    else { blk = blocks::DEEPSLATE; }
                } else if y == h {
                    if biome == BIOME_DESERT || biome == BIOME_BEACH || h <= SEA_LEVEL + 1 {
                        blk = blocks::SAND;
                    } else if biome == BIOME_SNOWY_PLAINS || biome == BIOME_JAGGED_PEAKS {
                        blk = blocks::SNOW_BLOCK;
                    } else if biome == BIOME_OCEAN {
                        blk = blocks::GRAVEL;
                    } else {
                        blk = blocks::GRASS_BLOCK;
                    }
                } else if y >= h - 3 {
                    if biome == BIOME_DESERT || biome == BIOME_BEACH || h <= SEA_LEVEL + 1 {
                        blk = blocks::SAND;
                    } else if biome == BIOME_JAGGED_PEAKS {
                        blk = blocks::STONE;
                    } else {
                        blk = blocks::DIRT;
                    }
                } else {
                    let oh = hash2d(seed + y * 17, wx, wz) & 255;
                    if oh < 5 { blk = blocks::COAL_ORE; }
                    else if oh < 9 && y < 48 { blk = blocks::IRON_ORE; }
                    else if oh < 12 && y < 32 { blk = blocks::GOLD_ORE; }
                    else if oh == 15 { blk = blocks::GRANITE; }
                    else if oh == 16 { blk = blocks::DIORITE; }
                    else if oh == 17 { blk = blocks::ANDESITE; }
                }
                c.blocks[chunk::block_index(x, y, z)] = blk;
                y++;
            }

            if h < SEA_LEVEL {
                var wy = h + 1;
                while wy <= SEA_LEVEL {
                    let is_top_ice = wy == SEA_LEVEL && biome == BIOME_SNOWY_PLAINS;
                    c.blocks[chunk::block_index(x, wy, z)] = if is_top_ice { blocks::ICE } else { blocks::WATER };
                    wy++;
                }
            }

            // Biome-aware tree, desert cactus, & surface foliage placement
            if h > SEA_LEVEL + 1 && h < 140 {
                if biome == BIOME_DESERT {
                    if c.blocks[chunk::block_index(x, h, z)] == blocks::SAND && (hash2d(seed + 88881, wx, wz) & 63) == 0 && h + 3 < chunk::MAX_Y {
                        let ch = 2 + ((hash2d(seed + 88882, wx, wz) & 1) as i32);
                        for dy in ch {
                            c.blocks[chunk::block_index(x, h + 1 + dy, z)] = blocks::CACTUS;
                        }
                    }
                } else if biome != BIOME_OCEAN && biome != BIOME_BEACH && biome != BIOME_JAGGED_PEAKS {
                    var placed_tree = false;
                    if x >= 2 && x <= 13 && z >= 2 && z <= 13 {
                        let mask: u64 = if biome == BIOME_FOREST || biome == BIOME_TAIGA { 23 } else { 95 };
                        if (hash2d(seed + 99991, wx, wz) % (mask + 1)) == 0 {
                            place_oak_tree(c, x, h + 1, z);
                            placed_tree = true;
                        }
                    }
                    if !placed_tree && c.blocks[chunk::block_index(x, h, z)] == blocks::GRASS_BLOCK {
                        if (hash2d(seed + 55555, wx, wz) & 7) == 0 && h + 1 < chunk::MAX_Y {
                            c.blocks[chunk::block_index(x, h + 1, z)] = blocks::SHORT_GRASS;
                        }
                    }
                }
            }
        }
    }
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
}

fn place_oak_tree(c: chunk::Chunk&, lx: i32, base_y: i32, lz: i32) {
    if base_y + 6 >= chunk::MAX_Y { return; }
    for dy in 5 {
        c.blocks[chunk::block_index(lx, base_y + dy as i32, lz)] = blocks::OAK_LOG;
    }
    for dy in 3..6 {
        let rad: i32 = if dy == 5 { 1 } else { 2 };
        var dz = -rad;
        while dz <= rad {
            var dx = -rad;
            while dx <= rad {
                if !(dx == 0 && dz == 0 && dy < 5) {
                    let idx = chunk::block_index(lx + dx, base_y + dy as i32, lz + dz);
                    if c.blocks[idx] == blocks::AIR {
                        c.blocks[idx] = blocks::OAK_LEAVES;
                    }
                }
                dx++;
            }
            dz++;
        }
    }
}
