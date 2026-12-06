// Nether (Y=0..127) and End (Y=0..255) dimension chunk generators.
//
// Public invariants:
// - Deterministic given `(seed, cx, cz)`: `generate_nether` resets chunk blocks, sets `dim = -1`, enforces solid
//   bedrock at `y == 0` and `y == 127`, and populates 4x4x4 biome columns across all 24 sections.
namespace terrain;

import std;
import math;
import gameplay.blocks;
import world.chunk;
import world.terrain.biomes;
import world.terrain.noise;

// Official Java 26.3 nether_complexes & end_cities structure_set parameters.
import world.terrain.dimensions_nether;
import world.terrain.dimensions_end;

fn generate_nether(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.dim = -1;
    c.cx = cx;
    c.cz = cz;
    chunk::clear_blocks(c);
    chunk::fill_biomes(c, BIOME_NETHER_WASTES);

    let blk_quartz = blocks::id_by_name("minecraft:nether_quartz_ore");
    let blk_gold = blocks::id_by_name("minecraft:nether_gold_ore");
    let blk_debris = blocks::id_by_name("minecraft:ancient_debris");
    let blk_soul_soil = blocks::id_by_name("minecraft:soul_soil");
    let blk_soul_fire = blocks::id_by_name("minecraft:soul_fire");
    let blk_bone = blocks::id_by_name("minecraft:bone_block");
    let blk_crimson = blocks::id_by_name("minecraft:crimson_nylium");
    let blk_crimson_stem = blocks::id_by_name("minecraft:crimson_stem");
    let blk_nether_wart = blocks::id_by_name("minecraft:nether_wart_block");
    let blk_crimson_roots = blocks::id_by_name("minecraft:crimson_roots");
    let blk_weeping = blocks::id_by_name("minecraft:weeping_vines");
    let blk_weeping_plant = blocks::id_by_name("minecraft:weeping_vines_plant");
    let blk_warped = blocks::id_by_name("minecraft:warped_nylium");
    let blk_warped_stem = blocks::id_by_name("minecraft:warped_stem");
    let blk_warped_wart = blocks::id_by_name("minecraft:warped_wart_block");
    let blk_warped_roots = blocks::id_by_name("minecraft:warped_roots");
    let blk_twisting = blocks::id_by_name("minecraft:twisting_vines");
    let blk_twisting_plant = blocks::id_by_name("minecraft:twisting_vines_plant");
    let blk_shroomlight = blocks::id_by_name("minecraft:shroomlight");
    let blk_basalt = blocks::id_by_name("minecraft:basalt");
    let blk_blackstone = blocks::id_by_name("minecraft:blackstone");
    let blk_nb = blocks::id_by_name("minecraft:nether_bricks");
    let blk_nb_fence = blocks::id_by_name("minecraft:nether_brick_fence");
    let blk_nb_stairs = blocks::id_by_name("minecraft:nether_brick_stairs");
    let blk_spawner = blocks::id_by_name("minecraft:spawner");

    var prng = xoroshiro_seed(seed, ((cx as! u64) * 341873128712) ^ ((cz as! u64) * 132897987541));
    var col_biomes: u8[256] = [BIOME_NETHER_WASTES; 256];

    // Pass 1: 3D cavern terrain, bedrock floor/roof, lava ocean, shore blocks, biome stone
    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;
            let biome = pick_nether_biome(seed, wx, wz);
            col_biomes[((lz << 4) | lx) as i64] = biome;

            if (x & 3) == 2 && (z & 3) == 2 {
                chunk::fill_biome_column_cell(c, x / 4, z / 4, biome);
            }

            var y: i32 = 0;
            while y <= 127 {
                var blk = blocks::AIR;
                if y == 0 || y == 127 {
                    blk = blocks::BEDROCK;
                } else if y < 5 || y > 122 {
                    let roll = (xoroshiro_next(prng) % 5) as i32;
                    let dist_edge = if y < 5 { y } else { 127 - y };
                    blk = if roll >= dist_edge { blocks::BEDROCK } else { blocks::NETHERRACK };
                } else {
                    let n3 = value_noise_3d(seed + 419, wx * 0.035, y * 0.05, wz * 0.035) * 0.7 +
                             value_noise_3d(seed + 827, wx * 0.08, y * 0.08, wz * 0.08) * 0.3;
                    let mid_dist = abs(y - 64.0) / 60.0;
                    let density = n3 + mid_dist * 0.55;
                    if density > 0.72 {
                        let r = xoroshiro_next(prng);
                        if y >= 28 && y <= 35 && (r & 15) == 0 {
                            blk = blocks::SOUL_SAND;
                        } else if y >= 28 && y <= 35 && (r & 31) == 1 {
                            blk = blocks::GRAVEL;
                        } else if biome == BIOME_BASALT_DELTAS {
                            if y >= 28 && y <= 36 && (r & 7) == 0 {
                                blk = blocks::MAGMA_BLOCK;
                            } else {
                                blk = if (r & 3) == 0 && blk_blackstone != blocks::AIR { blk_blackstone } else if blk_basalt != blocks::AIR { blk_basalt } else { blocks::NETHERRACK };
                            }
                        } else if biome == BIOME_SOUL_SAND_VALLEY {
                            // Vanilla Soul Sand Valley places soul sand/soil along cavern surfaces
                            // while keeping a netherrack subsurface core so Nether ores can generate.
                            if density <= 0.88 {
                                blk = if (r & 1) == 0 { blocks::SOUL_SAND } else if blk_soul_soil != blocks::AIR { blk_soul_soil } else { blocks::SOUL_SAND };
                            } else {
                                blk = blocks::NETHERRACK;
                            }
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

    // Pass 2: Vanilla Nether ores & stone pockets (ancient_debris, quartz, gold, magma, blackstone, gravel)
    let center_biome = col_biomes[136];
    let quartz_veins: i32 = if center_biome == BIOME_BASALT_DELTAS { 16 } else { 10 };
    let gold_veins:   i32 = if center_biome == BIOME_BASALT_DELTAS { 10 } else { 6 };

    var vi: i32 = 0;
    while vi < quartz_veins {
        place_nether_ore_vein(c, prng, 10, 117, 7, blk_quartz, blocks::NETHERRACK, blk_basalt, blk_blackstone, false);
        vi++;
    }
    vi = 0;
    while vi < gold_veins {
        place_nether_ore_vein(c, prng, 10, 117, 5, blk_gold, blocks::NETHERRACK, blk_basalt, blk_blackstone, false);
        vi++;
    }
    // Ancient Debris: rare buried veins at Y=8..22 (main band) and Y=8..119 (scattered)
    place_nether_ore_vein(c, prng, 8, 22, 3, blk_debris, blocks::NETHERRACK, blk_basalt, blk_blackstone, true);
    if (xoroshiro_next(prng) & 1) == 0 {
        place_nether_ore_vein(c, prng, 8, 119, 2, blk_debris, blocks::NETHERRACK, blk_basalt, blk_blackstone, true);
    }
    // Magma bands (Y=26..37)
    vi = 0;
    while vi < 4 {
        place_nether_ore_vein(c, prng, 26, 37, 10, blocks::MAGMA_BLOCK, blocks::NETHERRACK, blk_basalt, blk_blackstone, false);
        vi++;
    }
    // Blackstone & gravel pockets
    place_nether_ore_vein(c, prng, 5, 37, 12, blk_blackstone, blocks::NETHERRACK, blocks::NETHERRACK, blocks::NETHERRACK, false);
    place_nether_ore_vein(c, prng, 5, 37, 10, blk_blackstone, blocks::NETHERRACK, blocks::NETHERRACK, blocks::NETHERRACK, false);
    place_nether_ore_vein(c, prng, 5, 41, 10, blocks::GRAVEL, blocks::NETHERRACK, blocks::NETHERRACK, blocks::NETHERRACK, false);

    // Pass 3: Surface nylium, roots, soul fire, basalt columns, fungi, fossils, vines & glowstone
    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;
            let biome = col_biomes[((lz << 4) | lx) as i64];

            var sy: i32 = 32;
            while sy <= 118 {
                let cur = chunk::get_block_idx(c, chunk::block_index(x, sy, z));
                let above = chunk::get_block_idx(c, chunk::block_index(x, sy + 1, z));
                if cur != blocks::AIR && cur != blocks::LAVA && cur != blocks::BEDROCK && above == blocks::AIR {
                    let fh = hash3d(seed + 9191, wx, sy, wz);
                    if biome == BIOME_CRIMSON_FOREST && cur == blocks::NETHERRACK && blk_crimson != blocks::AIR {
                        chunk::set_block_idx(c, chunk::block_index(x, sy, z), blk_crimson);
                        if x >= 2 && x <= 13 && z >= 2 && z <= 13 && (fh & 63) == 0 {
                            let h = 5 + (((fh >> 8) % 5) as i32);
                            place_huge_fungus(c, x, sy, z, h, blk_crimson_stem, blk_nether_wart, blk_shroomlight, fh);
                        } else if (fh & 7) == 1 && blk_crimson_roots != blocks::AIR {
                            dim_set_if_air(c, x, sy + 1, z, 5, 122, blk_crimson_roots);
                        }
                    } else if biome == BIOME_WARPED_FOREST && cur == blocks::NETHERRACK && blk_warped != blocks::AIR {
                        chunk::set_block_idx(c, chunk::block_index(x, sy, z), blk_warped);
                        if x >= 2 && x <= 13 && z >= 2 && z <= 13 && (fh & 63) == 0 {
                            let h = 5 + (((fh >> 8) % 5) as i32);
                            place_huge_fungus(c, x, sy, z, h, blk_warped_stem, blk_warped_wart, blk_shroomlight, fh);
                        } else if (fh & 31) == 2 && blk_twisting != blocks::AIR {
                            let vlen = 2 + (((fh >> 12) % 5) as i32);
                            let body = if blk_twisting_plant != blocks::AIR { blk_twisting_plant } else { blk_twisting };
                            var vy: i32 = 1;
                            while vy <= vlen && sy + vy < 120 {
                                if chunk::get_block_idx(c, chunk::block_index(x, sy + vy, z)) != blocks::AIR { break; }
                                let vb = if vy == vlen { blk_twisting } else { body };
                                dim_set(c, x, sy + vy, z, 5, 122, vb);
                                vy++;
                            }
                        } else if (fh & 7) == 1 && blk_warped_roots != blocks::AIR {
                            dim_set_if_air(c, x, sy + 1, z, 5, 122, blk_warped_roots);
                        }
                    } else if biome == BIOME_BASALT_DELTAS {
                        if x >= 1 && x <= 14 && z >= 1 && z <= 14 && (fh & 31) == 0 {
                            let col_h = 4 + (((fh >> 8) % 8) as i32);
                            let wide = ((fh >> 16) & 3) == 0;
                            place_basalt_column(c, x, sy, z, col_h, wide, blk_basalt);
                        }
                    } else if biome == BIOME_SOUL_SAND_VALLEY && (cur == blocks::SOUL_SAND || cur == blk_soul_soil) {
                        if x >= 2 && x <= 11 && z >= 2 && z <= 11 && (fh & 127) == 0 {
                            place_soul_fossil(c, x, sy + 1, z, blk_bone, fh);
                        } else if (fh & 31) == 3 && blk_soul_fire != blocks::AIR {
                            dim_set_if_air(c, x, sy + 1, z, 5, 122, blk_soul_fire);
                        }
                    }
                }

                // Ceiling features: glowstone clusters & crimson weeping vines
                if sy >= 64 && cur != blocks::AIR && cur != blocks::BEDROCK && cur != blocks::LAVA {
                    let below = chunk::get_block_idx(c, chunk::block_index(x, sy - 1, z));
                    if below == blocks::AIR {
                        if sy >= 80 && (hash3d(seed + 4444, wx, sy, wz) & 127) == 0 {
                            let drop_len = 2 + ((hash3d(seed + 4445, wx, sy, wz) % 3) as i32);
                            var dy: i32 = 1;
                            while dy <= drop_len && sy - dy > 32 {
                                dim_set_if_air(c, x, sy - dy, z, 33, 122, blocks::GLOWSTONE);
                                dy++;
                            }
                        } else if biome == BIOME_CRIMSON_FOREST && blk_weeping != blocks::AIR && (hash3d(seed + 5555, wx, sy, wz) & 31) == 0 {
                            let vlen = 2 + ((hash3d(seed + 5556, wx, sy, wz) % 6) as i32);
                            let body = if blk_weeping_plant != blocks::AIR { blk_weeping_plant } else { blk_weeping };
                            var dy: i32 = 1;
                            while dy <= vlen && sy - dy > 33 {
                                if chunk::get_block_idx(c, chunk::block_index(x, sy - dy, z)) != blocks::AIR { break; }
                                let vb = if dy == vlen { blk_weeping } else { body };
                                dim_set(c, x, sy - dy, z, 33, 122, vb);
                                dy++;
                            }
                        }
                    }
                }
                sy++;
            }
        }
    }

    // Pass 4: Deterministic grid-spaced Nether Fortress bridges, pillars, spawner & chests
    decorate_nether_fortress(c, seed, cx, cz, blk_nb, blk_nb_fence, blk_nb_stairs, blk_spawner);

    chunk::compact_block_sections(c);
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
}

// Exact Java 26.3 `end_cities` RandomSpreadStructurePlacement (spacing=20, sep=11, triangular, salt=10387313).
