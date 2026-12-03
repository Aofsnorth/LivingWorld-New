// Nether (Y=0..127) and End (Y=0..255) dimension chunk generators.
//
// Public invariants:
// - Deterministic End generation (`Y = 0..255`): `end_city_in_region` delegates to `worldgen::spec_end_cities()`;
//   chorus trees and End city towers guard vertical bounds (`< 255`) and chunk-local `[0..15]` writes via `dim_set_if_air`.
namespace terrain;

import std;
import math;
import gameplay.blocks;
import world.chunk;
import world.terrain.biomes;
import world.terrain.noise;
import world.worldgen.climate;
import world.worldgen.structures;
import world.worldgen.nether_end;

// Official Java 26.3 nether_complexes & end_cities structure_set parameters.
import world.terrain.dimensions_nether;

fn end_city_in_region(seed: i64, reg_x: i32, reg_z: i32) -> StructureLocation {
    let cand = worldgen::random_spread_potential_chunk(
        seed,
        reg_x * END_CITY_SPACING,
        reg_z * END_CITY_SPACING,
        worldgen::spec_end_cities(),
    );
    let cx = cand.cx;
    let cz = cand.cz;
    let bx = cx * 16 + 8;
    let bz = cz * 16 + 8;
    let valid = worldgen::is_valid_end_city_chunk(cx, cz);
    return StructureLocation { found: valid, chunk_x: cx, chunk_z: cz, block_x: bx, block_z: bz, biome: BIOME_END_HIGHLANDS };
}

fn place_chorus_tree(c: chunk::Chunk&, lx: i32, base_y: i32, lz: i32, plant_blk: u16, flower_blk: u16, h: u64) {
    if plant_blk == blocks::AIR || flower_blk == blocks::AIR || base_y + 10 >= 255 { return; }
    let stem = 3 + (((h >> 8) % 3) as i32);
    var dy: i32 = 1;
    while dy <= stem {
        dim_set_if_air(c, lx, base_y + dy, lz, 1, 254, plant_blk);
        dy++;
    }
    let top_y = base_y + stem;
    let branches = 1 + (((h >> 12) % 3) as i32);
    var bi: i32 = 0;
    while bi < branches {
        let dir = ((h >> (16 + bi * 3)) & 3) as i32;
        let dx: i32 = if dir == 0 { 1 } else if dir == 1 { -1 } else { 0 };
        let dz: i32 = if dir == 2 { 1 } else if dir == 3 { -1 } else { 0 };
        let bx = lx + dx;
        let bz = lz + dz;
        if bx >= 1 && bx <= 14 && bz >= 1 && bz <= 14 {
            dim_set_if_air(c, bx, top_y, bz, 1, 254, plant_blk);
            let bh = 2 + (((h >> (24 + bi * 2)) % 3) as i32);
            var by: i32 = 1;
            while by <= bh {
                dim_set_if_air(c, bx, top_y + by, bz, 1, 254, plant_blk);
                by++;
            }
            dim_set_if_air(c, bx, top_y + bh + 1, bz, 1, 254, flower_blk);
        }
        bi++;
    }
    dim_set_if_air(c, lx, top_y + 1, lz, 1, 254, flower_blk);
}

fn place_end_city_tower(
    c:          chunk::Chunk&,
    base_y:     i32,
    blk_purpur: u16,
    blk_pillar: u16,
    blk_bricks: u16,
    blk_rod:    u16,
) {
    if blk_purpur == blocks::AIR || blk_bricks == blocks::AIR || base_y + 28 >= 255 { return; }
    let pillar = if blk_pillar != blocks::AIR { blk_pillar } else { blk_purpur };

    // Anchor foundation pad (lx=3..12, lz=3..12)
    var lz: i32 = 3;
    while lz <= 12 {
        var lx: i32 = 3;
        while lx <= 12 {
            var fy = base_y;
            while fy >= base_y - 3 && fy > 1 {
                let cur = chunk::get_block_idx(c, chunk::block_index(lx, fy, lz));
                if cur == blocks::END_STONE { break; }
                dim_set(c, lx, fy, lz, 1, 254, blocks::END_STONE);
                fy--;
            }
            lx++;
        }
        lz++;
    }

    // Story 1: Base room (lx=4..11, lz=4..11, y=base_y+1..base_y+7)
    var y = base_y + 1;
    while y <= base_y + 7 {
        lz = 4;
        while lz <= 11 {
            var lx: i32 = 4;
            while lx <= 11 {
                let is_floor = y == base_y + 1 || y == base_y + 7;
                let is_wall = lx == 4 || lx == 11 || lz == 4 || lz == 11;
                let is_corner = (lx == 4 || lx == 11) && (lz == 4 || lz == 11);
                let is_door = lz == 4 && (lx == 7 || lx == 8) && y >= base_y + 2 && y <= base_y + 4;
                if is_door {
                    dim_set(c, lx, y, lz, 1, 254, blocks::AIR);
                } else if is_corner {
                    dim_set(c, lx, y, lz, 1, 254, pillar);
                } else if is_floor {
                    dim_set(c, lx, y, lz, 1, 254, blk_purpur);
                } else if is_wall {
                    dim_set(c, lx, y, lz, 1, 254, blk_bricks);
                } else {
                    dim_set(c, lx, y, lz, 1, 254, blocks::AIR);
                }
                lx++;
            }
            lz++;
        }
        y++;
    }

    // Story 2: Narrow spire shaft (lx=5..10, lz=5..10, y=base_y+8..base_y+15)
    y = base_y + 8;
    while y <= base_y + 15 {
        lz = 5;
        while lz <= 10 {
            var lx: i32 = 5;
            while lx <= 10 {
                let is_wall = lx == 5 || lx == 10 || lz == 5 || lz == 10;
                let is_corner = (lx == 5 || lx == 10) && (lz == 5 || lz == 10);
                if is_corner {
                    dim_set(c, lx, y, lz, 1, 254, pillar);
                } else if is_wall {
                    dim_set(c, lx, y, lz, 1, 254, blk_purpur);
                } else {
                    dim_set(c, lx, y, lz, 1, 254, blocks::AIR);
                }
                lx++;
            }
            lz++;
        }
        y++;
    }

    // Story 3: Overhanging treasure crown (lx=3..12, lz=3..12, y=base_y+16..base_y+23)
    y = base_y + 16;
    while y <= base_y + 23 {
        lz = 3;
        while lz <= 12 {
            var lx: i32 = 3;
            while lx <= 12 {
                let is_floor = y == base_y + 16 || y == base_y + 23;
                let is_wall = lx == 3 || lx == 12 || lz == 3 || lz == 12;
                let is_corner = (lx == 3 || lx == 12) && (lz == 3 || lz == 12);
                let is_window = is_wall && !is_corner && !is_floor && y >= base_y + 18 && y <= base_y + 20 && (lx == 7 || lx == 8 || lz == 7 || lz == 8);
                if is_window {
                    dim_set(c, lx, y, lz, 1, 254, blocks::AIR);
                } else if is_corner {
                    dim_set(c, lx, y, lz, 1, 254, pillar);
                } else if is_floor {
                    dim_set(c, lx, y, lz, 1, 254, blk_purpur);
                } else if is_wall {
                    dim_set(c, lx, y, lz, 1, 254, blk_bricks);
                } else {
                    dim_set(c, lx, y, lz, 1, 254, blocks::AIR);
                }
                lx++;
            }
            lz++;
        }
        y++;
    }

    // Roof battlements + End Rods + Treasure Chests
    if blk_rod != blocks::AIR {
        dim_set(c, 3, base_y + 24, 3, 1, 254, blk_rod);
        dim_set(c, 12, base_y + 24, 3, 1, 254, blk_rod);
        dim_set(c, 3, base_y + 24, 12, 1, 254, blk_rod);
        dim_set(c, 12, base_y + 24, 12, 1, 254, blk_rod);
        dim_set(c, 5, base_y + 17, 5, 1, 254, blk_rod);
        dim_set(c, 10, base_y + 17, 10, 1, 254, blk_rod);
        dim_set(c, 7, base_y + 5, 4, 1, 254, blk_rod);
        dim_set(c, 8, base_y + 5, 4, 1, 254, blk_rod);
    }
    dim_set(c, 7, base_y + 17, 7, 1, 254, blocks::CHEST);
    dim_set(c, 8, base_y + 17, 7, 1, 254, blocks::CHEST);
}

// End generator (Y=0..255): main central End island (radius ~64), 10 vanilla obsidian pillars
// on the exact 43-block radius circle (heights 76..103, 2 iron-bar cages, bedrock pedestals),
// central exit portal fountain at (0, 65, 0) with wall_torch ring, void gap (64..1000),
// and 3D-noise outer End islands (dist > 1000) with branching chorus trees and End City towers.
fn generate_end(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.dim = 1;
    c.cx = cx;
    c.cz = cz;
    chunk::clear_blocks(c);
    chunk::fill_biomes(c, BIOME_THE_END);

    let blk_chorus_plant = blocks::id_by_name("minecraft:chorus_plant");
    let blk_chorus_flower = blocks::id_by_name("minecraft:chorus_flower");
    let blk_end_portal = blocks::id_by_name("minecraft:end_portal");
    let blk_iron_bars = blocks::id_by_name("minecraft:iron_bars");
    let blk_wt_n = state_or_fallback("minecraft:wall_torch[facing=north]", blocks::TORCH);
    let blk_wt_s = state_or_fallback("minecraft:wall_torch[facing=south]", blocks::TORCH);
    let blk_wt_w = state_or_fallback("minecraft:wall_torch[facing=west]", blocks::TORCH);
    let blk_wt_e = state_or_fallback("minecraft:wall_torch[facing=east]", blocks::TORCH);
    let blk_purpur = blocks::id_by_name("minecraft:purpur_block");
    let blk_purpur_pillar = blocks::id_by_name("minecraft:purpur_pillar");
    let blk_end_bricks = blocks::id_by_name("minecraft:end_stone_bricks");
    let blk_end_rod = blocks::id_by_name("minecraft:end_rod");

    // Exact Java 26.3 EndSpikeFeature.getSpikesForLevel(seed): 10 obsidian pillars on 42-block ring
    let spikes = worldgen::end_spikes_for_seed(seed);

    // Check if this outer-End chunk hosts an End City tower
    let city_rx = floor_div(cx, END_CITY_SPACING);
    let city_rz = floor_div(cz, END_CITY_SPACING);
    let city_loc = end_city_in_region(seed, city_rx, city_rz);
    let is_city_chunk = city_loc.found && city_loc.chunk_x == cx && city_loc.chunk_z == cz;
    var city_base_y: i32 = -1;

    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;
            let wx64 = wx as i64;
            let wz64 = wz as i64;
            let r2_64 = wx64 * wx64 + wz64 * wz64;
            let dist = sqrt(r2_64 as f64);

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

                // 10 exact Java 26.3 EndSpikeFeature obsidian pillars (heights 76..103, 2 guarded cages)
                for pi in 10 {
                    let sp = spikes[pi];
                    let dx = wx - sp.center_x;
                    let dz = wz - sp.center_z;
                    let rad = sp.radius;
                    let py_top = if sp.height > 250 { 250 } else { sp.height };
                    if dx * dx + dz * dz <= rad * rad {
                        var py = if bot < 0 { 0 } else { bot };
                        while py <= py_top {
                            chunk::set_block_idx(c, chunk::block_index(x, py, z), blocks::OBSIDIAN);
                            py++;
                        }
                        if dx == 0 && dz == 0 {
                            chunk::set_block_idx(c, chunk::block_index(x, py_top + 1, z), blocks::BEDROCK);
                        }
                    }
                    // Iron bars cages on the 2 guarded pillars (sz == 1 || sz == 2 -> heights 79 and 82)
                    if sp.guarded && blk_iron_bars != blocks::AIR {
                        let adx = abs(dx);
                        let adz = abs(dz);
                        if adx <= 2 && adz <= 2 {
                            if adx == 2 || adz == 2 {
                                var cy = py_top + 1;
                                while cy <= py_top + 4 {
                                    dim_set(c, x, cy, z, 1, 254, blk_iron_bars);
                                    cy++;
                                }
                            } else {
                                dim_set(c, x, py_top + 4, z, 1, 254, blk_iron_bars);
                            }
                        }
                    }
                }

                // Central exit portal fountain at (0, 65, 0) with bedrock basin, pillar & wall_torch ring
                if r2_64 <= 9 {
                    let portal_y: i32 = 65;
                    if wx == 0 && wz == 0 {
                        for dy in 4 {
                            chunk::set_block_idx(c, chunk::block_index(x, portal_y + (dy as i32), z), blocks::BEDROCK);
                        }
                    } else if r2_64 >= 5 {
                        chunk::set_block_idx(c, chunk::block_index(x, portal_y - 1, z), blocks::BEDROCK);
                        chunk::set_block_idx(c, chunk::block_index(x, portal_y, z), blocks::BEDROCK);
                    } else {
                        chunk::set_block_idx(c, chunk::block_index(x, portal_y - 1, z), blocks::BEDROCK);
                        if blk_end_portal != blocks::AIR {
                            chunk::set_block_idx(c, chunk::block_index(x, portal_y, z), blk_end_portal);
                        }
                    }
                    // 4 cardinal wall_torches attached to the central bedrock pillar at Y=67
                    if wx == 0 && wz == -1 {
                        chunk::set_block_idx(c, chunk::block_index(x, portal_y + 2, z), blk_wt_n);
                    } else if wx == 0 && wz == 1 {
                        chunk::set_block_idx(c, chunk::block_index(x, portal_y + 2, z), blk_wt_s);
                    } else if wx == -1 && wz == 0 {
                        chunk::set_block_idx(c, chunk::block_index(x, portal_y + 2, z), blk_wt_w);
                    } else if wx == 1 && wz == 0 {
                        chunk::set_block_idx(c, chunk::block_index(x, portal_y + 2, z), blk_wt_e);
                    }
                }
            } else if dist > 1000.0 {
                // Outer End islands (dist > 1000) with 3D noise floating islands
                let island_n = value_noise_2d(seed + 31337, wx * 0.015, wz * 0.015);
                if island_n > 0.76 {
                    col_biome = BIOME_END_HIGHLANDS;
                } else if island_n > 0.68 {
                    col_biome = BIOME_END_MIDLANDS;
                } else if island_n > 0.60 {
                    col_biome = BIOME_END_BARRENS;
                } else {
                    col_biome = BIOME_SMALL_END_ISLANDS;
                }
                if island_n > 0.60 {
                    let strength = (island_n - 0.60) / 0.40;
                    let top_lim = 58 + (strength * 16.0) as i32;
                    let bot_lim = 52 - (strength * 18.0) as i32;
                    var y = if bot_lim < 1 { 1 } else { bot_lim };
                    let y_end = if top_lim > 245 { 245 } else { top_lim };
                    var y_top: i32 = -1;
                    while y <= y_end {
                        let n3 = value_noise_3d(seed + 51923, wx * 0.045, y * 0.075, wz * 0.045);
                        let v_dist = abs(y - 56.0) / 22.0;
                        let density = strength * 0.65 + n3 * 0.55 - v_dist * 0.55;
                        if density > 0.36 {
                            chunk::set_block_idx(c, chunk::block_index(x, y, z), blocks::END_STONE);
                            y_top = y;
                        }
                        y++;
                    }
                    if x == 8 && z == 8 && y_top > 0 {
                        city_base_y = y_top;
                    }
                    // Branching Chorus Plants & Chorus Flowers on outer End highlands/midlands
                    if !is_city_chunk && y_top > 0 && (col_biome == BIOME_END_HIGHLANDS || col_biome == BIOME_END_MIDLANDS) {
                        let ch_h = hash2d(seed + 71717, wx, wz);
                        if (ch_h & 63) == 0 && x >= 1 && x <= 14 && z >= 1 && z <= 14 {
                            place_chorus_tree(c, x, y_top, z, blk_chorus_plant, blk_chorus_flower, ch_h);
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

    // Place deterministic grid-spaced End City tower on outer End islands
    if is_city_chunk {
        let base_y = if city_base_y > 0 { city_base_y } else { 58 };
        place_end_city_tower(c, base_y, blk_purpur, blk_purpur_pillar, blk_end_bricks, blk_end_rod);
    }

    chunk::compact_block_sections(c);
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
}
