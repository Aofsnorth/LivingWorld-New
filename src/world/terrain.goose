// Deterministic seed-based procedural Overworld and Superflat terrain generator.
namespace terrain;

import std;
import math;
import gameplay.blocks;
import world.chunk;

const SEA_LEVEL: i32 = 62;

fn hash2d(seed: i64, x: i64, z: i64) -> u64 {
    var h = (seed as! u64) ^ ((x as! u64) * 0x9E3779B97F4A7C15) ^ ((z as! u64) * 0xBF58476D1CE4E5B9);
    h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9;
    h = (h ^ (h >> 27)) * 0x94D049BB133111EB;
    return h ^ (h >> 31);
}

fn noise_unit(seed: i64, ix: i64, iz: i64) -> f64 {
    let h = hash2d(seed, ix, iz) & 0xFFFFFF;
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

fn fbm_height(seed: i64, wx: i32, wz: i32) -> i32 {
    let x = wx as f64;
    let z = wz as f64;
    let n1 = value_noise_2d(seed, x * 0.008, z * 0.008) * 28.0;
    let n2 = value_noise_2d(seed + 1013, x * 0.025, z * 0.025) * 10.0;
    let n3 = value_noise_2d(seed + 2027, x * 0.08, z * 0.08) * 3.0;
    let h = (52.0 + n1 + n2 + n3) as i32;
    if h < 4 { return 4; }
    if h > 220 { return 220; }
    return h;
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
            let h = fbm_height(seed, wx, wz);

            var y = chunk::MIN_Y;
            while y <= h {
                var blk = blocks::STONE;
                if y == chunk::MIN_Y {
                    blk = blocks::BEDROCK;
                } else if y < chunk::MIN_Y + 4 && (hash2d(seed + y, wx, wz) & 3) == 0 {
                    blk = blocks::BEDROCK;
                } else if y < 0 {
                    let oh = hash2d(seed + y * 31, wx, wz) & 255;
                    if oh == 0 && y < -16 { blk = blocks::DIAMOND_ORE; }
                    else if oh < 4 { blk = blocks::GOLD_ORE; }
                    else if oh < 10 { blk = blocks::IRON_ORE; }
                    else { blk = blocks::DEEPSLATE; }
                } else if y == h {
                    blk = if h <= SEA_LEVEL + 1 { blocks::SAND } else { blocks::GRASS_BLOCK };
                } else if y >= h - 3 {
                    blk = if h <= SEA_LEVEL + 1 { blocks::SAND } else { blocks::DIRT };
                } else {
                    let oh = hash2d(seed + y * 17, wx, wz) & 255;
                    if oh < 5 { blk = blocks::COAL_ORE; }
                    else if oh < 9 && y < 48 { blk = blocks::IRON_ORE; }
                }
                c.blocks[chunk::block_index(x, y, z)] = blk;
                y++;
            }

            // Fill water up to sea level
            if h < SEA_LEVEL {
                var wy = h + 1;
                while wy <= SEA_LEVEL {
                    c.blocks[chunk::block_index(x, wy, z)] = blocks::WATER;
                    wy++;
                }
            }

            // Deterministic sparse oak trees on interior columns
            if x >= 2 && x <= 13 && z >= 2 && z <= 13 && h > SEA_LEVEL + 2 && h < 140 {
                if (hash2d(seed + 99991, wx, wz) & 127) == 0 {
                    place_oak_tree(c, x, h + 1, z);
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
