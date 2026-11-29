// Nether (Y=0..127) and End (Y=0..255) dimension chunk generators.
namespace terrain;

import std;
import math;
import gameplay.blocks;
import world.chunk;
import world.terrain.biomes;
import world.terrain.noise;

fn pick_nether_biome(seed: i64, wx: i32, wz: i32) -> u8 {
    // Keep a consistent Nether Wastes spawn hub near origin (also preserves baseline tests).
    if wx >= -32 && wx < 32 && wz >= -32 && wz < 32 {
        return BIOME_NETHER_WASTES;
    }
    let temp = value_noise_2d(seed + 601, wx * 0.0035, wz * 0.0035) * 2.0 - 1.0;
    let hum = value_noise_2d(seed + 709, wx * 0.0035, wz * 0.0035) * 2.0 - 1.0;
    if temp < -0.30 { return BIOME_SOUL_SAND_VALLEY; }
    if temp > 0.32 && hum < -0.10 { return BIOME_BASALT_DELTAS; }
    if hum > 0.25 { return BIOME_WARPED_FOREST; }
    if temp > 0.15 && hum > -0.15 { return BIOME_CRIMSON_FOREST; }
    return BIOME_NETHER_WASTES;
}

// 3D noise + Xoroshiro Nether generator (Y=0..127):
// bedrock floor (0..4) & roof (123..127), 5 vanilla Nether biomes, lava ocean at Y<=31,
// soul sand & gravel shores, quartz & gold ores, and ceiling-hanging glowstone clusters.
fn generate_nether(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.dim = -1;
    c.cx = cx;
    c.cz = cz;
    chunk::clear_blocks(c);
    chunk::fill_biomes(c, BIOME_NETHER_WASTES);

    let blk_quartz = blocks::id_by_name("minecraft:nether_quartz_ore");
    let blk_gold = blocks::id_by_name("minecraft:nether_gold_ore");
    let blk_soul_soil = blocks::id_by_name("minecraft:soul_soil");
    let blk_crimson = blocks::id_by_name("minecraft:crimson_nylium");
    let blk_warped = blocks::id_by_name("minecraft:warped_nylium");
    let blk_basalt = blocks::id_by_name("minecraft:basalt");
    let blk_blackstone = blocks::id_by_name("minecraft:blackstone");

    var prng = xoroshiro_seed(seed, ((cx as! u64) * 341873128712) ^ ((cz as! u64) * 132897987541));

    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;
            let biome = pick_nether_biome(seed, wx, wz);

            if (x & 3) == 2 && (z & 3) == 2 {
                chunk::fill_biome_column_cell(c, x / 4, z / 4, biome);
            }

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
                    let n3 = value_noise_3d(seed + 419, wx * 0.035, y * 0.05, wz * 0.035) * 0.7 +
                             value_noise_3d(seed + 827, wx * 0.08, y * 0.08, wz * 0.08) * 0.3;
                    let mid_dist = abs(y - 64.0) / 60.0; // 0 at middle, ~1 near floor/ceiling
                    let density = n3 + mid_dist * 0.55;
                    if density > 0.72 {
                        let r = xoroshiro_next(prng);
                        if y >= 28 && y <= 35 && (r & 15) == 0 {
                            blk = blocks::SOUL_SAND;
                        } else if y >= 28 && y <= 35 && (r & 31) == 1 {
                            blk = blocks::GRAVEL;
                        } else if biome == BIOME_BASALT_DELTAS {
                            blk = if (r & 3) == 0 && blk_blackstone != blocks::AIR { blk_blackstone } else if blk_basalt != blocks::AIR { blk_basalt } else { blocks::NETHERRACK };
                        } else if biome == BIOME_SOUL_SAND_VALLEY {
                            blk = if (r & 1) == 0 { blocks::SOUL_SAND } else if blk_soul_soil != blocks::AIR { blk_soul_soil } else { blocks::SOUL_SAND };
                        } else if y >= 10 && y <= 117 && (r & 127) == 2 && blk_quartz != blocks::AIR {
                            blk = blk_quartz;
                        } else if y >= 10 && y <= 117 && (r & 255) == 3 && blk_gold != blocks::AIR {
                            blk = blk_gold;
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

            // Second pass: biome surface nylium caps & ceiling-hanging glowstone clusters
            var sy: i32 = 32;
            while sy <= 118 {
                let cur = chunk::get_block_idx(c, chunk::block_index(x, sy, z));
                let above = chunk::get_block_idx(c, chunk::block_index(x, sy + 1, z));
                if cur == blocks::NETHERRACK && above == blocks::AIR {
                    if biome == BIOME_CRIMSON_FOREST && blk_crimson != blocks::AIR {
                        chunk::set_block_idx(c, chunk::block_index(x, sy, z), blk_crimson);
                    } else if biome == BIOME_WARPED_FOREST && blk_warped != blocks::AIR {
                        chunk::set_block_idx(c, chunk::block_index(x, sy, z), blk_warped);
                    }
                }
                if sy >= 80 && cur != blocks::AIR && cur != blocks::BEDROCK && cur != blocks::LAVA {
                    let below = chunk::get_block_idx(c, chunk::block_index(x, sy - 1, z));
                    if below == blocks::AIR && (hash3d(seed + 4444, wx, sy, wz) & 127) == 0 {
                        let drop_len = 2 + ((hash3d(seed + 4445, wx, sy, wz) % 3) as i32);
                        var dy: i32 = 1;
                        while dy <= drop_len && sy - dy > 32 {
                            let idx = chunk::block_index(x, sy - dy, z);
                            if chunk::get_block_idx(c, idx) == blocks::AIR {
                                chunk::set_block_idx(c, idx, blocks::GLOWSTONE);
                            }
                            dy++;
                        }
                    }
                }
                sy++;
            }
        }
    }
    chunk::compact_block_sections(c);
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
}

// End generator (Y=0..255): main central End island (radius ~64), 10 obsidian pillars at
// radius 42, central exit portal fountain at (0, 65, 0), void gap (64..1000), and outer
// End islands (radius >= 1000) with outer End biomes and chorus plants.
fn generate_end(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.dim = 1;
    c.cx = cx;
    c.cz = cz;
    chunk::clear_blocks(c);
    chunk::fill_biomes(c, BIOME_THE_END);

    let blk_chorus_plant = blocks::id_by_name("minecraft:chorus_plant");
    let blk_chorus_flower = blocks::id_by_name("minecraft:chorus_flower");
    let blk_end_portal = blocks::id_by_name("minecraft:end_portal");

    // Precompute the 10 vanilla obsidian pillar centers on the radius-42 ring
    var px: i32[10] = [0; 10];
    var pz: i32[10] = [0; 10];
    var pr: i32[10] = [0; 10];
    var ph: i32[10] = [0; 10];
    for pi in 10 {
        let ang = (pi as f64) * 0.6283185307179586; // 2*pi / 10
        px[pi] = floor(42.0 * cos(ang) + 0.5) as i32;
        pz[pi] = floor(42.0 * sin(ang) + 0.5) as i32;
        pr[pi] = 2 + ((pi as i32) & 1);
        ph[pi] = 76 + (pi as i32) * 3;
    }

    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;
            let dist = sqrt((wx * wx + wz * wz) as f64);

            var col_biome = BIOME_THE_END;
            if dist <= 64.0 {
                let edge = 1.0 - (dist / 64.0);
                let top = 56 + (edge * 8.0 + value_noise_2d(seed + 71, wx * 0.05, wz * 0.05) * 4.0) as i32;
                let bot = 54 - (edge * 22.0) as i32;
                var y = if bot < 0 { 0 } else { bot };
                let y_max = if top > 255 { 255 } else { top };
                while y <= y_max {
                    chunk::set_block_idx(c, chunk::block_index(x, y, z), blocks::END_STONE);
                    y++;
                }
                // Check 10 obsidian pillars at radius 42
                for pi in 10 {
                    let dx = wx - px[pi];
                    let dz = wz - pz[pi];
                    let rad = pr[pi];
                    if dx * dx + dz * dz <= rad * rad {
                        let py_top = if ph[pi] > 250 { 250 } else { ph[pi] };
                        var py = y_max + 1;
                        while py <= py_top {
                            chunk::set_block_idx(c, chunk::block_index(x, py, z), blocks::OBSIDIAN);
                            py++;
                        }
                        if dx == 0 && dz == 0 {
                            chunk::set_block_idx(c, chunk::block_index(x, py_top + 1, z), blocks::BEDROCK);
                        }
                    }
                }
                // Central exit portal fountain at (0, 65, 0) (preserves (0, 56, 0) as END_STONE)
                let r2 = wx * wx + wz * wz;
                if r2 <= 9 {
                    let portal_y: i32 = 65;
                    if wx == 0 && wz == 0 {
                        for dy in 4 {
                            chunk::set_block_idx(c, chunk::block_index(x, portal_y + (dy as i32), z), blocks::BEDROCK);
                        }
                    } else if r2 >= 5 {
                        chunk::set_block_idx(c, chunk::block_index(x, portal_y, z), blocks::BEDROCK);
                    } else {
                        chunk::set_block_idx(c, chunk::block_index(x, portal_y - 1, z), blocks::BEDROCK);
                        if blk_end_portal != blocks::AIR {
                            chunk::set_block_idx(c, chunk::block_index(x, portal_y, z), blk_end_portal);
                        }
                    }
                }
            } else if dist >= 1000.0 {
                // Outer End islands (radius >= 1000)
                let island_n = value_noise_2d(seed + 31337, wx * 0.015, wz * 0.015);
                if island_n > 0.76 {
                    col_biome = BIOME_END_HIGHLANDS;
                } else if island_n > 0.68 {
                    col_biome = BIOME_END_MIDLANDS;
                } else if island_n > 0.62 {
                    col_biome = BIOME_END_BARRENS;
                } else {
                    col_biome = BIOME_SMALL_END_ISLANDS;
                }
                if island_n > 0.62 {
                    let strength = (island_n - 0.62) / 0.38;
                    let top = 56 + (strength * 14.0) as i32;
                    let bot = 54 - (strength * 18.0) as i32;
                    var y = if bot < 0 { 0 } else { bot };
                    let y_max = if top > 255 { 255 } else { top };
                    while y <= y_max {
                        chunk::set_block_idx(c, chunk::block_index(x, y, z), blocks::END_STONE);
                        y++;
                    }
                    // Deterministic chorus plants on outer End highlands/midlands
                    if (col_biome == BIOME_END_HIGHLANDS || col_biome == BIOME_END_MIDLANDS) && blk_chorus_plant != blocks::AIR && blk_chorus_flower != blocks::AIR {
                        let ch_h = hash2d(seed + 71717, wx, wz);
                        if (ch_h & 63) == 0 && y_max + 7 < 255 {
                            let stem = 3 + ((ch_h >> 8) % 4) as i32;
                            var dy: i32 = 1;
                            while dy <= stem {
                                chunk::set_block_idx(c, chunk::block_index(x, y_max + dy, z), blk_chorus_plant);
                                dy++;
                            }
                            chunk::set_block_idx(c, chunk::block_index(x, y_max + stem + 1, z), blk_chorus_flower);
                        }
                    }
                }
            } else {
                col_biome = BIOME_SMALL_END_ISLANDS;
            }

            if (x & 3) == 2 && (z & 3) == 2 {
                chunk::fill_biome_column_cell(c, x / 4, z / 4, col_biome);
            }
        }
    }
    chunk::compact_block_sections(c);
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
}
