// Nether (Y=0..127) and End (Y=0..255) dimension chunk generators.
namespace terrain;

import std;
import math;
import gameplay.blocks;
import world.chunk;
import world.terrain.biomes;
import world.terrain.noise;

const NETHER_FORTRESS_SPACING:    i32 = 16;
const NETHER_FORTRESS_SEPARATION: i32 = 4;
const NETHER_FORTRESS_SALT:       u64 = 0x4E464F52;

const END_CITY_SPACING:    i32 = 20;
const END_CITY_SEPARATION: i32 = 11;
const END_CITY_SALT:       u64 = 0xE1DC1710;

fn floor_div(a: i32, b: i32) -> i32 {
    if a >= 0 { return a / b; }
    return (a - b + 1) / b;
}

fn state_or_fallback(state_str: const u8[:], fallback: u16) -> u16 {
    let sid = blocks::id_by_state_str(state_str);
    if sid >= 0 { return sid as u16; }
    return fallback;
}

fn dim_set(c: chunk::Chunk&, lx: i32, y: i32, lz: i32, y_min: i32, y_max: i32, blk: u16) {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 || y < y_min || y > y_max { return; }
    chunk::set_block_idx(c, chunk::block_index(lx, y, lz), blk);
}

fn dim_set_if_air(c: chunk::Chunk&, lx: i32, y: i32, lz: i32, y_min: i32, y_max: i32, blk: u16) {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 || y < y_min || y > y_max || blk == blocks::AIR { return; }
    let idx = chunk::block_index(lx, y, lz);
    if chunk::get_block_idx(c, idx) == blocks::AIR {
        chunk::set_block_idx(c, idx, blk);
    }
}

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

// Deterministic grid-spaced Nether Fortress hub placement (spacing=16, arms +-3 chunks inside region).
fn nether_fortress_in_region(seed: i64, reg_x: i32, reg_z: i32) -> StructureLocation {
    let h = hash2d(seed ^ (NETHER_FORTRESS_SALT as! i64), reg_x, reg_z);
    let ox = 3 + ((h % 10) as i32);
    let oz = 3 + (((h >> 16) % 10) as i32);
    let cx = reg_x * NETHER_FORTRESS_SPACING + ox;
    let cz = reg_z * NETHER_FORTRESS_SPACING + oz;
    let bx = cx * 16 + 8;
    let bz = cz * 16 + 8;
    let biome = pick_nether_biome(seed, bx, bz);
    return StructureLocation { found: true, chunk_x: cx, chunk_z: cz, block_x: bx, block_z: bz, biome: biome };
}

fn is_exposed_to_air(c: chunk::Chunk&, lx: i32, y: i32, lz: i32) -> bool {
    if lx > 0 && chunk::get_block_idx(c, chunk::block_index(lx - 1, y, lz)) == blocks::AIR { return true; }
    if lx < 15 && chunk::get_block_idx(c, chunk::block_index(lx + 1, y, lz)) == blocks::AIR { return true; }
    if lz > 0 && chunk::get_block_idx(c, chunk::block_index(lx, y, lz - 1)) == blocks::AIR { return true; }
    if lz < 15 && chunk::get_block_idx(c, chunk::block_index(lx, y, lz + 1)) == blocks::AIR { return true; }
    if y > 1 && chunk::get_block_idx(c, chunk::block_index(lx, y - 1, lz)) == blocks::AIR { return true; }
    if y < 126 && chunk::get_block_idx(c, chunk::block_index(lx, y + 1, lz)) == blocks::AIR { return true; }
    return false;
}

fn place_nether_ore_vein(
    c:             chunk::Chunk&,
    prng:          Xoroshiro&,
    min_y:         i32,
    max_y:         i32,
    size:          i32,
    ore_blk:       u16,
    target1:       u16,
    target2:       u16,
    target3:       u16,
    hide_from_air: bool,
) {
    if ore_blk == blocks::AIR || max_y < min_y { return; }
    let span = (max_y - min_y + 1) as u64;
    let r0 = xoroshiro_next(prng);
    var vx = (r0 & 15) as i32;
    var vz = ((r0 >> 4) & 15) as i32;
    var vy = min_y + (((r0 >> 8) % span) as i32);

    var i: i32 = 0;
    while i < size {
        if vx >= 0 && vx < 16 && vz >= 0 && vz < 16 && vy >= 5 && vy <= 122 {
            let idx = chunk::block_index(vx, vy, vz);
            let cur = chunk::get_block_idx(c, idx);
            if cur == target1 || cur == target2 || cur == target3 {
                if !hide_from_air || !is_exposed_to_air(c, vx, vy, vz) {
                    chunk::set_block_idx(c, idx, ore_blk);
                }
            }
        }
        let step = xoroshiro_next(prng) % 6;
        if step == 0 { vx++; }
        else if step == 1 { vx--; }
        else if step == 2 { vz++; }
        else if step == 3 { vz--; }
        else if step == 4 { vy++; }
        else { vy--; }
        if vx < 0 { vx = 0; } else if vx > 15 { vx = 15; }
        if vz < 0 { vz = 0; } else if vz > 15 { vz = 15; }
        if vy < min_y { vy = min_y; } else if vy > max_y { vy = max_y; }
        i++;
    }
}

fn place_huge_fungus(
    c:               chunk::Chunk&,
    lx:              i32,
    base_y:          i32,
    lz:              i32,
    height:          i32,
    stem_blk:        u16,
    wart_blk:        u16,
    shroomlight_blk: u16,
    salt:            u64,
) {
    if stem_blk == blocks::AIR || wart_blk == blocks::AIR { return; }
    if base_y + height + 2 >= 122 { return; }
    // Verify clear vertical headroom for stem
    var cy: i32 = 1;
    while cy <= height + 1 {
        if chunk::get_block_idx(c, chunk::block_index(lx, base_y + cy, lz)) != blocks::AIR {
            return;
        }
        cy++;
    }
    // Trunk
    var ty: i32 = 1;
    while ty <= height {
        dim_set(c, lx, base_y + ty, lz, 5, 122, stem_blk);
        ty++;
    }
    // Hat (3..4 layers around top of stem)
    let hat_start = height - 2;
    let hat_end = height + 1;
    var hy = hat_start;
    while hy <= hat_end {
        let is_top = hy == hat_end;
        let rad: i32 = if is_top { 1 } else { 2 };
        var dz = -rad;
        while dz <= rad {
            var dx = -rad;
            while dx <= rad {
                let edge = (abs(dx) == rad) && (abs(dz) == rad);
                let inner_hollow = (!is_top) && (hy < height) && (abs(dx) <= 1 && abs(dz) <= 1);
                if !(dx == 0 && dz == 0 && !is_top) && !edge && !inner_hollow {
                    var blk = wart_blk;
                    if shroomlight_blk != blocks::AIR && hy == height - 1 && (abs(dx) + abs(dz) == 2) {
                        let sh = ((salt ^ ((dx + 3) as! u64) * 31 ^ ((dz + 3) as! u64) * 17) & 3);
                        if sh == 0 { blk = shroomlight_blk; }
                    }
                    dim_set_if_air(c, lx + dx, base_y + hy, lz + dz, 5, 122, blk);
                }
                dx++;
            }
            dz++;
        }
        hy++;
    }
}

fn place_soul_fossil(c: chunk::Chunk&, lx: i32, base_y: i32, lz: i32, bone_blk: u16, salt: u64) {
    if bone_blk == blocks::AIR || base_y < 32 || base_y > 110 { return; }
    let orient_x = (salt & 1) == 0;
    let ribs = 2 + (((salt >> 2) % 2) as i32);
    var r: i32 = 0;
    while r < ribs {
        let off = r * 2;
        var ry: i32 = 0;
        while ry < 4 {
            let arch: i32 = if ry == 3 { 1 } else { 0 };
            if orient_x {
                dim_set_if_air(c, lx + off, base_y + ry, lz - 1 + arch, 5, 122, bone_blk);
                dim_set_if_air(c, lx + off, base_y + ry, lz + 1 - arch, 5, 122, bone_blk);
            } else {
                dim_set_if_air(c, lx - 1 + arch, base_y + ry, lz + off, 5, 122, bone_blk);
                dim_set_if_air(c, lx + 1 - arch, base_y + ry, lz + off, 5, 122, bone_blk);
            }
            ry++;
        }
        if orient_x {
            dim_set_if_air(c, lx + off, base_y + 3, lz, 5, 122, bone_blk);
        } else {
            dim_set_if_air(c, lx, base_y + 3, lz + off, 5, 122, bone_blk);
        }
        r++;
    }
}

fn place_basalt_column(c: chunk::Chunk&, lx: i32, base_y: i32, lz: i32, height: i32, wide: bool, basalt_blk: u16) {
    if basalt_blk == blocks::AIR || base_y < 32 || base_y + height > 120 { return; }
    var dy: i32 = 1;
    while dy <= height {
        dim_set_if_air(c, lx, base_y + dy, lz, 5, 122, basalt_blk);
        if wide && dy <= height - 2 {
            dim_set_if_air(c, lx + 1, base_y + dy, lz, 5, 122, basalt_blk);
            dim_set_if_air(c, lx - 1, base_y + dy, lz, 5, 122, basalt_blk);
            dim_set_if_air(c, lx, base_y + dy, lz + 1, 5, 122, basalt_blk);
            dim_set_if_air(c, lx, base_y + dy, lz - 1, 5, 122, basalt_blk);
        }
        dy++;
    }
}

fn build_fortress_pillar(c: chunk::Chunk&, lx: i32, start_y: i32, lz: i32, blk_nb: u16) {
    var py = start_y;
    while py >= 16 {
        let cur = chunk::get_block_idx(c, chunk::block_index(lx, py, lz));
        if cur != blocks::AIR && cur != blocks::LAVA && cur != blk_nb {
            break;
        }
        dim_set(c, lx, py, lz, 5, 122, blk_nb);
        py--;
    }
}

fn decorate_nether_fortress(
    c:           chunk::Chunk&,
    seed:        i64,
    cx:          i32,
    cz:          i32,
    blk_nb:      u16,
    blk_fence:   u16,
    blk_stairs:  u16,
    blk_spawner: u16,
) {
    if blk_nb == blocks::AIR { return; }
    let rx = floor_div(cx, NETHER_FORTRESS_SPACING);
    let rz = floor_div(cz, NETHER_FORTRESS_SPACING);
    let hub = nether_fortress_in_region(seed, rx, rz);
    let dx = cx - hub.chunk_x;
    let dz = cz - hub.chunk_z;

    let is_hub = dx == 0 && dz == 0;
    let is_ew = dz == 0 && dx >= -3 && dx <= 3 && !is_hub;
    let is_ns = dx == 0 && dz >= -3 && dz <= 3 && !is_hub;
    if !is_hub && !is_ew && !is_ns { return; }

    let fh = hash2d(seed ^ (NETHER_FORTRESS_SALT as! i64), rx, rz);
    let bridge_y = 54 + (((fh >> 32) % 7) as i32); // Y=54..60 (structure spans Y=52..64)

    if is_ew {
        for lx_i in 16 {
            let lx = lx_i as i32;
            var lz: i32 = 5;
            while lz <= 10 {
                dim_set(c, lx, bridge_y, lz, 5, 122, blk_nb);
                dim_set(c, lx, bridge_y - 1, lz, 5, 122, blk_nb);
                var hy: i32 = 1;
                while hy <= 3 {
                    dim_set(c, lx, bridge_y + hy, lz, 5, 122, blocks::AIR);
                    hy++;
                }
                if lz == 5 || lz == 10 {
                    dim_set(c, lx, bridge_y + 1, lz, 5, 122, blk_nb);
                    if blk_fence != blocks::AIR && (lx & 1) == 0 {
                        dim_set(c, lx, bridge_y + 2, lz, 5, 122, blk_fence);
                    }
                }
                lz++;
            }
        }
        // Support pillars at lx=2..3 and lx=12..13
        build_fortress_pillar(c, 2, bridge_y - 2, 5, blk_nb);
        build_fortress_pillar(c, 2, bridge_y - 2, 10, blk_nb);
        build_fortress_pillar(c, 13, bridge_y - 2, 5, blk_nb);
        build_fortress_pillar(c, 13, bridge_y - 2, 10, blk_nb);
        // Chest alcove on arm dx==1
        if dx == 1 {
            dim_set(c, 8, bridge_y + 1, 6, 5, 122, blocks::CHEST);
        }
    } else if is_ns {
        for lz_i in 16 {
            let lz = lz_i as i32;
            var lx: i32 = 5;
            while lx <= 10 {
                dim_set(c, lx, bridge_y, lz, 5, 122, blk_nb);
                dim_set(c, lx, bridge_y - 1, lz, 5, 122, blk_nb);
                var hy: i32 = 1;
                while hy <= 3 {
                    dim_set(c, lx, bridge_y + hy, lz, 5, 122, blocks::AIR);
                    hy++;
                }
                if lx == 5 || lx == 10 {
                    dim_set(c, lx, bridge_y + 1, lz, 5, 122, blk_nb);
                    if blk_fence != blocks::AIR && (lz & 1) == 0 {
                        dim_set(c, lx, bridge_y + 2, lz, 5, 122, blk_fence);
                    }
                }
                lx++;
            }
        }
        build_fortress_pillar(c, 5, bridge_y - 2, 2, blk_nb);
        build_fortress_pillar(c, 10, bridge_y - 2, 2, blk_nb);
        build_fortress_pillar(c, 5, bridge_y - 2, 13, blk_nb);
        build_fortress_pillar(c, 10, bridge_y - 2, 13, blk_nb);
    } else {
        // Hub crossing + Blaze Spawner platform + stairs + loot chest (Y=52..64)
        for lz_i in 16 {
            let lz = lz_i as i32;
            for lx_i in 16 {
                let lx = lx_i as i32;
                let on_ew = lz >= 5 && lz <= 10;
                let on_ns = lx >= 5 && lx <= 10;
                let in_plaza = lx >= 3 && lx <= 12 && lz >= 3 && lz <= 12;
                if on_ew || on_ns || in_plaza {
                    dim_set(c, lx, bridge_y, lz, 5, 122, blk_nb);
                    dim_set(c, lx, bridge_y - 1, lz, 5, 122, blk_nb);
                    var hy: i32 = 1;
                    while hy <= 4 {
                        dim_set(c, lx, bridge_y + hy, lz, 5, 122, blocks::AIR);
                        hy++;
                    }
                }
                if in_plaza && (lx == 3 || lx == 12 || lz == 3 || lz == 12) && !on_ew && !on_ns {
                    dim_set(c, lx, bridge_y + 1, lz, 5, 122, blk_nb);
                    if blk_fence != blocks::AIR {
                        dim_set(c, lx, bridge_y + 2, lz, 5, 122, blk_fence);
                    }
                }
            }
        }
        // Corner pillars down to solid terrain
        build_fortress_pillar(c, 3, bridge_y - 2, 3, blk_nb);
        build_fortress_pillar(c, 12, bridge_y - 2, 3, blk_nb);
        build_fortress_pillar(c, 3, bridge_y - 2, 12, blk_nb);
        build_fortress_pillar(c, 12, bridge_y - 2, 12, blk_nb);

        // Elevated spawner dais at center (lx=6..9, lz=6..9) + stairs
        var sz: i32 = 6;
        while sz <= 9 {
            var sx: i32 = 6;
            while sx <= 9 {
                dim_set(c, sx, bridge_y + 1, sz, 5, 122, blk_nb);
                if (sx == 6 || sx == 9) && (sz == 6 || sz == 9) && blk_fence != blocks::AIR {
                    dim_set(c, sx, bridge_y + 2, sz, 5, 122, blk_fence);
                }
                sx++;
            }
            sz++;
        }
        if blk_stairs != blocks::AIR {
            dim_set(c, 7, bridge_y + 1, 5, 5, 122, blk_stairs);
            dim_set(c, 8, bridge_y + 1, 5, 5, 122, blk_stairs);
            dim_set(c, 7, bridge_y + 1, 10, 5, 122, blk_stairs);
            dim_set(c, 8, bridge_y + 1, 10, 5, 122, blk_stairs);
        }
        if blk_spawner != blocks::AIR {
            dim_set(c, 8, bridge_y + 2, 8, 5, 122, blk_spawner);
        }
        // Fortress treasure chest on plaza edge
        dim_set(c, 4, bridge_y + 1, 4, 5, 122, blocks::CHEST);
    }
}

// 3D noise + Xoroshiro Nether generator (Y=0..127):
// bedrock floor (0..4) & roof (123..127), 5 vanilla Nether biomes with full vegetation/features,
// lava ocean at Y<=31, vanilla ores (ancient_debris, quartz, gold, magma, blackstone, gravel),
// ceiling-hanging glowstone clusters, and deterministic Nether Fortress bridges/pillars/spawners.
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
                    let roll = xoroshiro_next(prng) & 3;
                    let dist_edge = if y < 5 { y } else { 127 - y };
                    blk = if (roll as i32) >= dist_edge { blocks::BEDROCK } else { blocks::NETHERRACK };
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
                            blk = if (r & 1) == 0 { blocks::SOUL_SAND } else if blk_soul_soil != blocks::AIR { blk_soul_soil } else { blocks::SOUL_SAND };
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

// Deterministic grid-spaced End City locator in outer End (spacing=20, separation=11, dist > 1000).
fn end_city_in_region(seed: i64, reg_x: i32, reg_z: i32) -> StructureLocation {
    let range = (END_CITY_SPACING - END_CITY_SEPARATION) as u64;
    let h = hash2d(seed ^ (END_CITY_SALT as! i64), reg_x, reg_z);
    let ox = (h % range) as i32;
    let oz = ((h >> 16) % range) as i32;
    let cx = reg_x * END_CITY_SPACING + ox;
    let cz = reg_z * END_CITY_SPACING + oz;
    let bx = cx * 16 + 8;
    let bz = cz * 16 + 8;
    let d2 = (bx as i64) * bx + (bz as i64) * bz;
    let valid = d2 > 1000000;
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

    // Precompute the 10 vanilla obsidian pillar centers on the exact 43-block radius ring
    var px: i32[10] = [0; 10];
    var pz: i32[10] = [0; 10];
    var pr: i32[10] = [0; 10];
    var ph: i32[10] = [0; 10];
    for pi in 10 {
        let ang = (pi as f64) * 0.6283185307179586; // 2*pi / 10
        px[pi] = floor(43.0 * cos(ang) + 0.5) as i32;
        pz[pi] = floor(43.0 * sin(ang) + 0.5) as i32;
        pr[pi] = 2 + ((pi as i32) & 1);
        ph[pi] = 76 + (pi as i32) * 3; // 76..103
    }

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

                // 10 vanilla obsidian pillars at radius 43 (heights 76..103), 2 with iron bars cages
                for pi in 10 {
                    let dx = wx - px[pi];
                    let dz = wz - pz[pi];
                    let rad = pr[pi];
                    let py_top = if ph[pi] > 250 { 250 } else { ph[pi] };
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
                    // Iron bars cages on 2 pillars (pi == 1 and pi == 2, heights 79 and 82)
                    if (pi == 1 || pi == 2) && blk_iron_bars != blocks::AIR {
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
                let r2 = wx * wx + wz * wz;
                if r2 <= 9 {
                    let portal_y: i32 = 65;
                    if wx == 0 && wz == 0 {
                        for dy in 4 {
                            chunk::set_block_idx(c, chunk::block_index(x, portal_y + (dy as i32), z), blocks::BEDROCK);
                        }
                    } else if r2 >= 5 {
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
