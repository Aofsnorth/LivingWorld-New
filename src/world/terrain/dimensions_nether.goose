// Nether (Y=0..127) and End (Y=0..255) dimension chunk generators.
//
// Public invariants:
// - `dim_set` / `dim_set_if_air` silently ignore out-of-bounds `(lx, y, lz)` writes outside `[0..15] x [y_min..y_max]`.
// - Spawn hub `[-32..31] x [-32..31]` always resolves to `BIOME_NETHER_WASTES`; Nether complex regions match `spec_nether_complexes()` with the 2:3 fortress/bastion split.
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
const NETHER_FORTRESS_SPACING:    i32 = 27;
const NETHER_FORTRESS_SEPARATION: i32 = 4;
const NETHER_FORTRESS_SALT:       u64 = 30084232;

const END_CITY_SPACING:    i32 = 20;
const END_CITY_SEPARATION: i32 = 11;
const END_CITY_SALT:       u64 = 10387313;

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
    let temp = (value_noise_2d(seed + 601, wx * 0.0035, wz * 0.0035) * 2.0 - 1.0) as f32;
    let hum = (value_noise_2d(seed + 709, wx * 0.0035, wz * 0.0035) * 2.0 - 1.0) as f32;
    let target = worldgen::climate_target(temp, hum, 0.0, 0.0, 0.0, 0.0);
    return worldgen::select_nether_biome_climate(target);
}

// Exact Java 26.3 `nether_complexes` RandomSpreadStructurePlacement (spacing=27, sep=4, salt=30084232).
// Selects minecraft:fortress (weight 2/5, kind == 0) vs minecraft:bastion_remnant (weight 3/5, kind == 1).
fn nether_fortress_in_region(seed: i64, reg_x: i32, reg_z: i32) -> StructureLocation {
    let cand = worldgen::random_spread_potential_chunk(
        seed,
        reg_x * NETHER_FORTRESS_SPACING,
        reg_z * NETHER_FORTRESS_SPACING,
        worldgen::spec_nether_complexes(),
    );
    let cx = cand.cx;
    let cz = cand.cz;
    let bx = cx * 16 + 8;
    let bz = cz * 16 + 8;
    let biome = pick_nether_biome(seed, bx, bz);
    let is_fortress = worldgen::select_nether_complex_kind(seed, cx, cz) == 0;
    return StructureLocation { found: is_fortress, chunk_x: cx, chunk_z: cz, block_x: bx, block_z: bz, biome: biome };
}

// Exact Java 26.3 `nether_complexes` bastion_remnant locator (weight 3/5, kind == 1, excludes basalt_deltas).
fn bastion_remnant_in_region(seed: i64, reg_x: i32, reg_z: i32) -> StructureLocation {
    let cand = worldgen::random_spread_potential_chunk(
        seed,
        reg_x * NETHER_FORTRESS_SPACING,
        reg_z * NETHER_FORTRESS_SPACING,
        worldgen::spec_nether_complexes(),
    );
    let cx = cand.cx;
    let cz = cand.cz;
    let bx = cx * 16 + 8;
    let bz = cz * 16 + 8;
    let biome = pick_nether_biome(seed, bx, bz);
    let is_bastion = worldgen::select_nether_complex_kind(seed, cx, cz) == 1 && biome != BIOME_BASALT_DELTAS;
    return StructureLocation { found: is_bastion, chunk_x: cx, chunk_z: cz, block_x: bx, block_z: bz, biome: biome };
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

fn decorate_nether_fortress_region(
    c:           chunk::Chunk&,
    seed:        i64,
    cx:          i32,
    cz:          i32,
    rx:          i32,
    rz:          i32,
    blk_nb:      u16,
    blk_fence:   u16,
    blk_stairs:  u16,
    blk_spawner: u16,
) {
    let hub = nether_fortress_in_region(seed, rx, rz);
    if !hub.found { return; }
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

fn decorate_bastion_remnant_region(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32, rx: i32, rz: i32) {
    let hub = bastion_remnant_in_region(seed, rx, rz);
    if !hub.found || cx != hub.chunk_x || cz != hub.chunk_z { return; }

    let blk_pbb = blocks::id_by_name("minecraft:polished_blackstone_bricks");
    let blk_bs = blocks::id_by_name("minecraft:blackstone");
    let blk_gilded = blocks::id_by_name("minecraft:gilded_blackstone");
    let blk_gold = blocks::id_by_name("minecraft:gold_block");
    let wall_blk = if blk_pbb != blocks::AIR { blk_pbb } else { blk_bs };
    if wall_blk == blocks::AIR { return; }

    let bh = hash2d(seed ^ (NETHER_FORTRESS_SALT as! i64), rx, rz);
    let base_y = 48 + (((bh >> 32) % 9) as i32);

    var lz: i32 = 2;
    while lz <= 13 {
        var lx: i32 = 2;
        while lx <= 13 {
            dim_set(c, lx, base_y, lz, 5, 122, wall_blk);
            dim_set(c, lx, base_y - 1, lz, 5, 122, wall_blk);
            let on_wall = lx == 2 || lx == 13 || lz == 2 || lz == 13;
            var hy: i32 = 1;
            while hy <= 7 {
                if on_wall {
                    var blk = wall_blk;
                    if blk_gilded != blocks::AIR && ((lx + lz + hy) & 7) == 0 {
                        blk = blk_gilded;
                    }
                    dim_set(c, lx, base_y + hy, lz, 5, 122, blk);
                } else {
                    dim_set(c, lx, base_y + hy, lz, 5, 122, blocks::AIR);
                }
                hy++;
            }
            if on_wall && ((lx + lz) & 1) == 0 {
                dim_set(c, lx, base_y + 8, lz, 5, 122, wall_blk);
            }
            lx++;
        }
        lz++;
    }

    build_fortress_pillar(c, 2, base_y - 2, 2, wall_blk);
    build_fortress_pillar(c, 13, base_y - 2, 2, wall_blk);
    build_fortress_pillar(c, 2, base_y - 2, 13, wall_blk);
    build_fortress_pillar(c, 13, base_y - 2, 13, wall_blk);

    var sz: i32 = 6;
    while sz <= 9 {
        var sx: i32 = 6;
        while sx <= 9 {
            let dais_blk = if blk_gold != blocks::AIR && sx >= 7 && sx <= 8 && sz >= 7 && sz <= 8 { blk_gold } else { wall_blk };
            dim_set(c, sx, base_y + 1, sz, 5, 122, dais_blk);
            sx++;
        }
        sz++;
    }
    dim_set(c, 8, base_y + 2, 8, 5, 122, blocks::CHEST);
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
    let base_rx = floor_div(cx, NETHER_FORTRESS_SPACING);
    let base_rz = floor_div(cz, NETHER_FORTRESS_SPACING);
    // Query adjacent +/-1 complex regions so +/-3-chunk fortress bridge arms are not clipped at region borders.
    var drz: i32 = -1;
    while drz <= 1 {
        var drx: i32 = -1;
        while drx <= 1 {
            decorate_nether_fortress_region(
                c,
                seed,
                cx,
                cz,
                base_rx + drx,
                base_rz + drz,
                blk_nb,
                blk_fence,
                blk_stairs,
                blk_spawner,
            );
            decorate_bastion_remnant_region(c, seed, cx, cz, base_rx + drx, base_rz + drz);
            drx++;
        }
        drz++;
    }
}

// 3D noise + Xoroshiro Nether generator (Y=0..127):
// bedrock floor (0..4) & roof (123..127), 5 vanilla Nether biomes with full vegetation/features,
// lava ocean at Y<=31, vanilla ores (ancient_debris, quartz, gold, magma, blackstone, gravel),
// ceiling-hanging glowstone clusters, and deterministic Nether Fortress bridges/pillars/spawners.
