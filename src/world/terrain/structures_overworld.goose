// Deterministic pure-Goose Overworld structure placement (Java 26.3 abandoned_camp fallback).
//
// Public invariants:
// - Deterministic given `(seed, cx, cz)`; `camp_set_block` guards `[0..15]` local X/Z and `(MIN_Y..MAX_Y)` Y bounds.
// - All biome wood/wool/cushion palettes resolve symbolically via `blocks::id_by_name` with safe oak/planks fallbacks.
namespace terrain;

import std;
import gameplay.blocks;
import world.chunk;
import world.terrain.biomes;
import world.terrain.noise;
import world.worldgen.rng;
import world.worldgen.carver;
import world.worldgen.structures;

struct CampPalette {
    log_blk:      u16 = blocks::OAK_LOG,
    planks_blk:   u16 = blocks::OAK_PLANKS,
    fence_blk:    u16 = blocks::OAK_PLANKS,
    wool_primary: u16 = blocks::OAK_PLANKS,
    wool_trim:    u16 = blocks::OAK_PLANKS,
    cushion_blk:  u16 = blocks::OAK_LOG,
}

fn camp_block_or(name: const u8[:], fallback: u16) -> u16 {
    let id = blocks::id_by_name(name);
    return if id != blocks::AIR { id } else { fallback };
}

fn camp_palette_for_biome(biome: u8) -> CampPalette {
    if biome == BIOME_DAPPLED_FOREST {
        let log_b = camp_block_or("minecraft:poplar_log", blocks::OAK_LOG);
        let plk_b = camp_block_or("minecraft:poplar_planks", blocks::OAK_PLANKS);
        let fnc_b = camp_block_or("minecraft:poplar_fence", camp_block_or("minecraft:oak_fence", blocks::OAK_PLANKS));
        let wl_p = camp_block_or("minecraft:orange_wool", blocks::OAK_PLANKS);
        let wl_t = camp_block_or("minecraft:white_wool", blocks::OAK_PLANKS);
        let csh = camp_block_or("minecraft:orange_cushion", log_b);
        return CampPalette {
            log_blk:      log_b,
            planks_blk:   plk_b,
            fence_blk:    fnc_b,
            wool_primary: wl_p,
            wool_trim:    wl_t,
            cushion_blk:  csh,
        };
    }
    if biome == BIOME_TAIGA || biome == BIOME_SNOWY_TAIGA || biome == BIOME_OLD_GROWTH_PINE_TAIGA || biome == BIOME_OLD_GROWTH_SPRUCE_TAIGA {
        let log_b = camp_block_or("minecraft:spruce_log", blocks::OAK_LOG);
        let plk_b = camp_block_or("minecraft:spruce_planks", blocks::OAK_PLANKS);
        let fnc_b = camp_block_or("minecraft:spruce_fence", camp_block_or("minecraft:oak_fence", blocks::OAK_PLANKS));
        let wl_p = camp_block_or("minecraft:brown_wool", blocks::OAK_PLANKS);
        let wl_t = camp_block_or("minecraft:white_wool", blocks::OAK_PLANKS);
        let csh = camp_block_or("minecraft:brown_cushion", log_b);
        return CampPalette {
            log_blk:      log_b,
            planks_blk:   plk_b,
            fence_blk:    fnc_b,
            wool_primary: wl_p,
            wool_trim:    wl_t,
            cushion_blk:  csh,
        };
    }
    let fnc_b = camp_block_or("minecraft:oak_fence", blocks::OAK_PLANKS);
    let wl_p = camp_block_or("minecraft:red_wool", blocks::OAK_PLANKS);
    let wl_t = camp_block_or("minecraft:white_wool", blocks::OAK_PLANKS);
    let csh = camp_block_or("minecraft:red_cushion", blocks::OAK_LOG);
    return CampPalette {
        log_blk:      blocks::OAK_LOG,
        planks_blk:   blocks::OAK_PLANKS,
        fence_blk:    fnc_b,
        wool_primary: wl_p,
        wool_trim:    wl_t,
        cushion_blk:  csh,
    };
}

fn camp_set_block(c: chunk::Chunk&, lx: i32, y: i32, lz: i32, blk: u16) {
    if lx < 0 || lx > 15 || lz < 0 || lz > 15 || y <= chunk::MIN_Y || y >= chunk::MAX_Y {
        return;
    }
    chunk::set_block_idx(c, chunk::block_index(lx, y, lz), blk);
}

fn camp_is_non_solid_support(blk: u16) -> bool {
    return blk == blocks::AIR || blk == blocks::WATER || blk == blocks::ICE || blk == blocks::SHORT_GRASS || blk == blocks::RED_SHRUB;
}

fn camp_rot_x(dx: i32, dz: i32, rot: i32) -> i32 {
    if rot == 1 { return -dz; }
    if rot == 2 { return -dx; }
    if rot == 3 { return dz; }
    return dx;
}

fn camp_rot_z(dx: i32, dz: i32, rot: i32) -> i32 {
    if rot == 1 { return dx; }
    if rot == 2 { return -dz; }
    if rot == 3 { return -dx; }
    return dz;
}

fn camp_set_rel(c: chunk::Chunk&, base_y: i32, rot: i32, dx: i32, dy: i32, dz: i32, blk: u16) {
    let lx = 8 + camp_rot_x(dx, dz, rot);
    let lz = 8 + camp_rot_z(dx, dz, rot);
    camp_set_block(c, lx, base_y + dy, lz, blk);
}

fn is_abandoned_camp_chunk(seed: i64, cx: i32, cz: i32) -> bool {
    let rx = worldgen::floor_div_i32(cx, ABANDONED_CAMP_SPACING);
    let rz = worldgen::floor_div_i32(cz, ABANDONED_CAMP_SPACING);
    let loc = abandoned_camp_in_region(seed, rx, rz);
    return loc.found && loc.chunk_x == cx && loc.chunk_z == cz;
}

// Single-chunk deterministic procedural abandoned_camp builder for pure-Goose Overworld fallback.
// Writes strictly inside lx=3..12, lz=3..12 to preserve 100% chunk-order invariance.
fn decorate_abandoned_camp(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    let rx = worldgen::floor_div_i32(cx, ABANDONED_CAMP_SPACING);
    let rz = worldgen::floor_div_i32(cz, ABANDONED_CAMP_SPACING);
    let loc = abandoned_camp_in_region(seed, rx, rz);
    if !loc.found || loc.chunk_x != cx || loc.chunk_z != cz {
        return;
    }

    var base_y = fbm_height(seed, loc.block_x, loc.block_z);
    if base_y < SEA_LEVEL + 1 { base_y = SEA_LEVEL + 1; }
    if base_y > chunk::MAX_Y - 12 { base_y = chunk::MAX_Y - 12; }

    var prng = worldgen::legacy_from_seed(0);
    worldgen::wg_set_large_feature_with_salt(prng, seed, rx, rz, ABANDONED_CAMP_SALT as i32);
    let rot = worldgen::legacy_next_int_bound(prng, 4);
    let variant = worldgen::legacy_next_int_bound(prng, 2);

    let pal = camp_palette_for_biome(loc.biome);
    let blk_campfire = camp_block_or("minecraft:campfire", blocks::TORCH);
    let blk_barrel = camp_block_or("minecraft:barrel", blocks::OAK_PLANKS);

    // 1. Clear overhanging trees/foliage and level a bounded 10x10 pad (lx=3..12, lz=3..12)
    //    with solid dirt foundation down to natural terrain (no floating pads).
    var lz: i32 = 3;
    while lz <= 12 {
        var lx: i32 = 3;
        while lx <= 12 {
            var cy: i32 = base_y + 1;
            while cy <= base_y + 10 && cy < chunk::MAX_Y {
                camp_set_block(c, lx, cy, lz, blocks::AIR);
                cy++;
            }
            camp_set_block(c, lx, base_y, lz, blocks::GRASS_BLOCK);
            var fy: i32 = base_y - 1;
            let min_fy = if base_y - 12 > chunk::MIN_Y + 1 { base_y - 12 } else { chunk::MIN_Y + 1 };
            while fy >= min_fy {
                let cur = chunk::get_block_idx(c, chunk::block_index(lx, fy, lz));
                if !camp_is_non_solid_support(cur) { break; }
                camp_set_block(c, lx, fy, lz, blocks::DIRT);
                fy--;
            }
            lx++;
        }
        lz++;
    }

    // 2. Central hearth & campfire at (8, base_y + 1, 8) with surrounding log/cushion seats.
    camp_set_block(c, 8, base_y, 8, blocks::COBBLESTONE);
    camp_set_block(c, 8, base_y + 1, 8, blk_campfire);
    camp_set_rel(c, base_y, rot, -2, 1, 0, pal.log_blk);
    camp_set_rel(c, base_y, rot, 2, 1, 0, pal.cushion_blk);
    camp_set_rel(c, base_y, rot, 0, 1, 2, if variant == 0 { pal.cushion_blk } else { pal.log_blk });

    // 3. 4x4 tent canopy (dx=-4..-1, dz=-4..-1) with corner fence posts, wool roof, bed & chest.
    var tdz: i32 = -4;
    while tdz <= -1 {
        var tdx: i32 = -4;
        while tdx <= -1 {
            let is_corner = (tdx == -4 || tdx == -1) && (tdz == -4 || tdz == -1);
            let is_inner = tdx >= -3 && tdx <= -2 && tdz >= -3 && tdz <= -2;
            if is_inner {
                camp_set_rel(c, base_y, rot, tdx, 0, tdz, pal.planks_blk);
                camp_set_rel(c, base_y, rot, tdx, 3, tdz, pal.wool_trim);
                camp_set_rel(c, base_y, rot, tdx, 4, tdz, pal.wool_primary);
            } else {
                camp_set_rel(c, base_y, rot, tdx, 3, tdz, pal.wool_primary);
            }
            if is_corner {
                camp_set_rel(c, base_y, rot, tdx, 1, tdz, pal.fence_blk);
                camp_set_rel(c, base_y, rot, tdx, 2, tdz, pal.fence_blk);
            } else if tdz == -4 || tdx == -4 || tdx == -1 {
                camp_set_rel(c, base_y, rot, tdx, 2, tdz, pal.wool_primary);
            }
            tdx++;
        }
        tdz++;
    }
    camp_set_rel(c, base_y, rot, -3, 1, -3, blocks::STRAW_BED);
    camp_set_rel(c, base_y, rot, -2, 1, -3, blocks::CHEST);

    // 4. Deterministic supply barrels, crafting table, and lantern/torch post.
    camp_set_rel(c, base_y, rot, 2, 1, -2, blk_barrel);
    camp_set_rel(c, base_y, rot, 3, 1, -2, blocks::CRAFTING_TABLE);
    camp_set_rel(c, base_y, rot, 3, 1, -1, if variant == 0 { blk_barrel } else { pal.log_blk });
    camp_set_rel(c, base_y, rot, 2, 1, 2, pal.fence_blk);
    camp_set_rel(c, base_y, rot, 2, 2, 2, blocks::TORCH);
}
