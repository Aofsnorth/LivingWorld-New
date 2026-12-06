// Natural mob spawning director (4 Hz): supports both Java chunk-scaled per-category
// caps (`spawn_mode == "java"`) and Bedrock static cap (`spawn_mode == "bedrock"`),
// daylight/skylight & block-light checks, biome-aware hostile species selection,
// 1..4 pack spawning with per-member collision validation, 24-block exclusion across
// all players, and strict loaded-chunk-only guard.
//
// Invariants:
// - Never generates or forces chunks: all block and light queries use `*_if_loaded` guards.
// - Every spawn candidate must be >= `SPAWN_MIN_RADIUS` (24.0) from all online players and
//   <= `SPAWN_MAX_RADIUS` (128.0) from at least one online player.
// - Hostile Overworld spawns require `block_light == 0 && (is_night || sky_light == 0)`,
//   except Slimes: swamp at night (`Y=51..69`, `block_light <= 7`) or deterministic Java
//   slime chunks (`Y < 40`, any block light, gated by `is_night || sky_light == 0` so sunlit
//   open-sky superflat worlds never spawn hostiles in broad daylight).
// - Drowned spawn strictly inside loaded water columns (`is_water(feet) && is_water(head)`)
//   in river/ocean biomes, never on dry land.
// - Phantom spawning uses a low nighttime open-sky rate (`1/32` per player chunk cycle) as
//   an interim gate because `player::Player` does not yet track insomnia (`time_since_rest`).
namespace mobspawn;

import std;
import math;
import gameplay.blocks;
import world.chunk;
import world.terrain;
import world.world;
import entity.player;
import entity.mob;

const CAP_PASSIVE:          i32 = 10;
const CAP_CREATURE:         i32 = 10;
const CAP_HOSTILE:          i32 = 70;
const CAP_AMBIENT:          i32 = 15;
const CAP_WATER:            i32 = 5;
const BE_STATIC_CAP:        i32 = 200;
const SPAWN_MIN_RADIUS:     f64 = 24.0;
const SPAWN_MAX_RADIUS:     f64 = 128.0;
const BIOME_DAPPLED_FOREST: u8  = 8;

fn count_by_category(s: mob::Store&) -> i32, i32, i32, i32 {
    var hostile:  i32 = 0;
    var creature: i32 = 0;
    var ambient:  i32 = 0;
    var water:    i32 = 0;
    for &m in s.mobs {
        if !m.alive { continue; }
        let cat = mob::mob_entity_def(m).spawn_cat;
        if cat == mob::SPAWN_CAT_HOSTILE {
            hostile++;
        } else if cat == mob::SPAWN_CAT_AMBIENT {
            ambient++;
        } else if cat == mob::SPAWN_CAT_WATER {
            water++;
        } else {
            creature++;
        }
    }
    return hostile, creature, ambient, water;
}

fn count_by_hostility(s: mob::Store&) -> i32, i32 {
    let hostile, creature, ambient, water = count_by_category(s);
    return creature + ambient + water, hostile;
}

fn count_by_category_dim(s: mob::Store&, dim: i32) -> i32, i32, i32, i32 {
    var hostile:  i32 = 0;
    var creature: i32 = 0;
    var ambient:  i32 = 0;
    var water:    i32 = 0;
    for &m in s.mobs {
        if !m.alive || m.dim != dim { continue; }
        let cat = mob::mob_entity_def(m).spawn_cat;
        if cat == mob::SPAWN_CAT_HOSTILE {
            hostile++;
        } else if cat == mob::SPAWN_CAT_AMBIENT {
            ambient++;
        } else if cat == mob::SPAWN_CAT_WATER {
            water++;
        } else {
            creature++;
        }
    }
    return hostile, creature, ambient, water;
}

fn count_by_hostility_dim(s: mob::Store&, dim: i32) -> i32, i32 {
    let hostile, creature, ambient, water = count_by_category_dim(s, dim);
    return creature + ambient + water, hostile;
}

fn too_close_to_any_player_dim(pmgr: player::Manager&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    let min_sq = SPAWN_MIN_RADIUS * SPAWN_MIN_RADIUS;
    for &p in pmgr.players {
        if !p.online || p.dim != dim { continue; }
        let dx = p.x - x;
        let dy = p.y - y;
        let dz = p.z - z;
        if dx * dx + dy * dy + dz * dz < min_sq { return true; }
    }
    return false;
}

fn too_close_to_any_player(pmgr: player::Manager&, x: f64, y: f64, z: f64) -> bool {
    return too_close_to_any_player_dim(pmgr, world::DIM_OVERWORLD, x, y, z);
}

// Vanilla 24..128 block spawn sphere: must be >=24 from all players and <=128 from at least one player.
fn within_spawn_sphere_dim(pmgr: player::Manager&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    let min_sq = SPAWN_MIN_RADIUS * SPAWN_MIN_RADIUS;
    let max_sq = SPAWN_MAX_RADIUS * SPAWN_MAX_RADIUS;
    var in_range = false;
    for &p in pmgr.players {
        if !p.online || p.dim != dim { continue; }
        let dx = p.x - x;
        let dy = p.y - y;
        let dz = p.z - z;
        let sq = dx * dx + dy * dy + dz * dz;
        if sq < min_sq { return false; }
        if sq <= max_sq { in_range = true; }
    }
    return in_range;
}

fn within_spawn_sphere(pmgr: player::Manager&, x: f64, y: f64, z: f64) -> bool {
    return within_spawn_sphere_dim(pmgr, world::DIM_OVERWORLD, x, y, z);
}

// Vanilla 26.3 Overworld hostile light rule: block light == 0 and darkness (nighttime or sky light == 0).
fn can_hostile_spawn_at_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, is_night: bool) -> bool {
    let bl = world::get_block_light_if_loaded_dim(w, dim, x, y, z);
    let sl = world::get_sky_light_if_loaded_dim(w, dim, x, y, z);
    return bl == 0 && (is_night || sl == 0);
}

fn can_hostile_spawn_at(w: world::World&, x: i32, y: i32, z: i32, is_night: bool) -> bool {
    return can_hostile_spawn_at_dim(w, world::DIM_OVERWORLD, x, y, z, is_night);
}

fn is_valid_spawn_col_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let ground, ok_g = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
    let feet, ok_f = world::get_block_if_loaded_dim(w, dim, x, y, z);
    let head, ok_h = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !ok_g || !ok_f || !ok_h { return false; }
    if !blocks::is_solid(ground) || blocks::is_solid(feet) || blocks::is_solid(head) { return false; }
    if blocks::is_fluid(feet) || blocks::is_fluid(head) { return false; }
    return true;
}

fn is_valid_spawn_col(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return is_valid_spawn_col_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn is_drowned_biome(biome: u8) -> bool {
    return biome == terrain::BIOME_RIVER
        || biome == terrain::BIOME_FROZEN_RIVER
        || biome == terrain::BIOME_OCEAN
        || biome == terrain::BIOME_DEEP_OCEAN
        || biome == terrain::BIOME_WARM_OCEAN
        || biome == terrain::BIOME_LUKEWARM_OCEAN
        || biome == terrain::BIOME_DEEP_LUKEWARM_OCEAN
        || biome == terrain::BIOME_COLD_OCEAN
        || biome == terrain::BIOME_DEEP_COLD_OCEAN
        || biome == terrain::BIOME_FROZEN_OCEAN
        || biome == terrain::BIOME_DEEP_FROZEN_OCEAN;
}

fn is_swamp_biome(biome: u8) -> bool {
    return biome == terrain::BIOME_SWAMP || biome == terrain::BIOME_MANGROVE_SWAMP;
}

fn is_overworld_hostile_biome(biome: u8) -> bool {
    if biome == terrain::BIOME_MUSHROOM_FIELDS {
        return false;
    }
    if biome == terrain::BIOME_NETHER_WASTES
        || biome == terrain::BIOME_SOUL_SAND_VALLEY
        || biome == terrain::BIOME_CRIMSON_FOREST
        || biome == terrain::BIOME_WARPED_FOREST
        || biome == terrain::BIOME_BASALT_DELTAS
    {
        return false;
    }
    if biome == terrain::BIOME_THE_END
        || biome == terrain::BIOME_END_BARRENS
        || biome == terrain::BIOME_END_HIGHLANDS
        || biome == terrain::BIOME_END_MIDLANDS
        || biome == terrain::BIOME_SMALL_END_ISLANDS
    {
        return false;
    }
    return true;
}

fn is_valid_water_spawn_col_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if y <= chunk::MIN_Y || y >= chunk::MAX_Y { return false; }
    let below, ok_b = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
    let feet, ok_f = world::get_block_if_loaded_dim(w, dim, x, y, z);
    let head, ok_h = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !ok_b || !ok_f || !ok_h { return false; }
    if !blocks::is_water(feet) || !blocks::is_water(head) { return false; }
    return blocks::is_solid(below) || blocks::is_water(below);
}

fn is_valid_water_spawn_col(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return is_valid_water_spawn_col_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn is_valid_air_spawn_col_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if y <= chunk::MIN_Y || y >= chunk::MAX_Y { return false; }
    let feet, ok_f = world::get_block_if_loaded_dim(w, dim, x, y, z);
    let head, ok_h = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !ok_f || !ok_h { return false; }
    if blocks::is_solid(feet) || blocks::is_solid(head) { return false; }
    if blocks::is_fluid(feet) || blocks::is_fluid(head) { return false; }
    return true;
}

fn is_valid_air_spawn_col(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return is_valid_air_spawn_col_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Vanilla Slime spawn rules:
// - Swamp / Mangrove Swamp at night: Y=51..69, block light <= 7.
// - Deterministic Java slime chunks (`is_slime_chunk`): Y < 40, any block light (0..15).
//   Gated by `(is_night || sl == 0)` so underground caves/slime farms spawn at any time
//   while sunlit open-sky superflat worlds (`Y=-60`, `sl=15`) do not spawn hostiles at noon.
fn can_slime_spawn_at(world_seed: i64, cx: i32, cz: i32, y: i32, biome: u8, bl: u8, sl: u8, is_night: bool) -> bool {
    if !is_overworld_hostile_biome(biome) { return false; }
    if is_swamp_biome(biome) && y >= 51 && y <= 69 && is_night && bl <= 7 {
        return true;
    }
    if y < 40 && (is_night || sl == 0) && is_slime_chunk(world_seed, cx, cz) {
        return true;
    }
    return false;
}

fn pick_hostile_species(r: rng&, biome: u8, ground: u16) -> u8 {
    if biome == terrain::BIOME_THE_END
        || biome == terrain::BIOME_END_BARRENS
        || biome == terrain::BIOME_END_HIGHLANDS
        || biome == terrain::BIOME_END_MIDLANDS
        || biome == terrain::BIOME_SMALL_END_ISLANDS
    {
        return mob::MOB_ENDERMAN;
    }
    if biome == terrain::BIOME_WARPED_FOREST {
        return mob::MOB_ENDERMAN;
    }
    if biome == terrain::BIOME_BASALT_DELTAS {
        let bpool: u8[3] = [mob::MOB_MAGMA_CUBE, mob::MOB_MAGMA_CUBE, mob::MOB_GHAST];
        return bpool[r.rand_int(3) % 3];
    }
    if biome == terrain::BIOME_SOUL_SAND_VALLEY {
        let spool: u8[4] = [mob::MOB_SKELETON, mob::MOB_GHAST, mob::MOB_GHAST, mob::MOB_ENDERMAN];
        return spool[r.rand_int(4) % 4];
    }
    if biome == terrain::BIOME_CRIMSON_FOREST {
        let cpool: u8[2] = [mob::MOB_ZOMBIFIED_PIGLIN, mob::MOB_PIGLIN];
        return cpool[r.rand_int(2) % 2];
    }
    if biome == terrain::BIOME_NETHER_WASTES {
        let npool: u8[6] = [
            mob::MOB_ZOMBIFIED_PIGLIN, mob::MOB_PIGLIN, mob::MOB_GHAST,
            mob::MOB_MAGMA_CUBE, mob::MOB_BLAZE, mob::MOB_WITHER_SKELETON,
        ];
        return npool[r.rand_int(6) % 6];
    }
    let pool: u8[7] = [
        mob::MOB_ZOMBIE, mob::MOB_SKELETON, mob::MOB_CREEPER, mob::MOB_SPIDER,
        mob::MOB_ENDERMAN, mob::MOB_WITCH, mob::MOB_ZOMBIE_VILLAGER,
    ];
    let sp = pool[r.rand_int(7) % 7];
    if sp == mob::MOB_ZOMBIE && (biome == terrain::BIOME_DESERT || ground == blocks::SAND) {
        return mob::MOB_HUSK;
    }
    if sp == mob::MOB_SKELETON && (biome == terrain::BIOME_SNOWY_PLAINS || biome == terrain::BIOME_TAIGA || ground == blocks::SNOW_BLOCK || ground == blocks::ICE) {
        return mob::MOB_STRAY;
    }
    if sp == mob::MOB_SKELETON && is_swamp_biome(biome) && r.rand_int(3) == 0 {
        return mob::MOB_BOGGED;
    }
    return sp;
}

fn pick_hostile_species_at(w: world::World&, r: rng&, biome: u8, ground: u16, cx: i32, cz: i32, sy: i32, bl: u8, sl: u8, is_night: bool) -> u8 {
    if can_slime_spawn_at(w.seed, cx, cz, sy, biome, bl, sl, is_night) && r.rand_int(6) == 0 {
        return mob::MOB_SLIME;
    }
    let sp = pick_hostile_species(r, biome, ground);
    if sp == mob::MOB_SPIDER && is_overworld_hostile_biome(biome) && sy < 48 && sl == 0 && r.rand_int(3) == 0 {
        return mob::MOB_CAVE_SPIDER;
    }
    return sp;
}

// Probes up to 8 blocks downward from a random deep Y (< 48) for a valid loaded cave floor.
fn find_underground_spawn_y_dim(w: world::World&, dim: i32, x: i32, z: i32, surface_y: i32, r: rng&) -> i32, bool {
    if surface_y <= 48 { return 0, false; }
    let min_y = chunk::MIN_Y + 2;
    let max_y: i32 = 47;
    let span = max_y - min_y + 1;
    let start_y = min_y + (r.rand_int(span) as i32);
    for dy in 8 {
        let cy = start_y - (dy as i32);
        if cy < min_y { break; }
        if is_valid_spawn_col_dim(w, dim, x, cy, z) {
            return cy, true;
        }
    }
    return 0, false;
}

fn find_underground_spawn_y(w: world::World&, x: i32, z: i32, surface_y: i32, r: rng&) -> i32, bool {
    return find_underground_spawn_y_dim(w, world::DIM_OVERWORLD, x, z, surface_y, r);
}

fn try_spawn_ground_hostile_dim(
    w:               world::World&,
    dim:             i32,
    pmgr:            player::Manager&,
    mstore:          mob::Store&,
    r:               rng&,
    sx:              i32,
    sy:              i32,
    sz:              i32,
    cx:              i32,
    cz:              i32,
    biome:           u8,
    ground:          u16,
    bl:              u8,
    sl:              u8,
    is_night:        bool,
    use_bedrock:     bool,
    total_cnt:       i32,
    hostile_cnt:     i32,
    eff_hostile_cap: i32,
    spawned_total:   i32,
    spawned_hostile: i32,
) -> i32 {
    if use_bedrock && total_cnt + spawned_total >= BE_STATIC_CAP { return 0; }
    if !use_bedrock && hostile_cnt + spawned_hostile >= eff_hostile_cap { return 0; }

    let dark_enough = bl == 0 && (is_night || sl == 0);
    var added: i32 = 0;
    if dark_enough {
        let sp = pick_hostile_species_at(w, r, biome, ground, cx, cz, sy, bl, sl, is_night);
        let pack = 1 + (r.rand_int(3) as i32); // 1..3 hostile pack
        for pi in pack {
            if use_bedrock && total_cnt + spawned_total + added >= BE_STATIC_CAP { break; }
            if !use_bedrock && hostile_cnt + spawned_hostile + added >= eff_hostile_cap { break; }
            let ox = sx + pi - 1;
            let oz = sz + (pi & 1);
            if within_spawn_sphere_dim(pmgr, dim, ox + 0.5, sy, oz + 0.5) && is_valid_spawn_col_dim(w, dim, ox, sy, oz) {
                let _ = mob::spawn_natural_dim(mstore, dim, sp, ox + 0.5, sy, oz + 0.5, r);
                added++;
            }
        }
        return added;
    }

    // Separate Slime pass for lit underground slime chunks (`bl > 0`, `sl == 0`)
    // and dim swamp nights (`1 <= bl <= 7`, `Y=51..69`).
    if can_slime_spawn_at(w.seed, cx, cz, sy, biome, bl, sl, is_night) && r.rand_int(4) == 0 {
        let pack = 1 + (r.rand_int(2) as i32); // 1..2 slime pack
        for pi in pack {
            if use_bedrock && total_cnt + spawned_total + added >= BE_STATIC_CAP { break; }
            if !use_bedrock && hostile_cnt + spawned_hostile + added >= eff_hostile_cap { break; }
            let ox = sx + pi - 1;
            let oz = sz + (pi & 1);
            let ocx = world::floor_div16(ox);
            let ocz = world::floor_div16(oz);
            let obl = world::get_block_light_if_loaded_dim(w, dim, ox, sy, oz);
            let osl = world::get_sky_light_if_loaded_dim(w, dim, ox, sy, oz);
            if can_slime_spawn_at(w.seed, ocx, ocz, sy, biome, obl, osl, is_night)
                && within_spawn_sphere_dim(pmgr, dim, ox + 0.5, sy, oz + 0.5)
                && is_valid_spawn_col_dim(w, dim, ox, sy, oz)
            {
                let _ = mob::spawn_natural_dim(mstore, dim, mob::MOB_SLIME, ox + 0.5, sy, oz + 0.5, r);
                added++;
            }
        }
    }
    return added;
}

fn try_spawn_ground_hostile(
    w:               world::World&,
    pmgr:            player::Manager&,
    mstore:          mob::Store&,
    r:               rng&,
    sx:              i32,
    sy:              i32,
    sz:              i32,
    cx:              i32,
    cz:              i32,
    biome:           u8,
    ground:          u16,
    bl:              u8,
    sl:              u8,
    is_night:        bool,
    use_bedrock:     bool,
    total_cnt:       i32,
    hostile_cnt:     i32,
    eff_hostile_cap: i32,
    spawned_total:   i32,
    spawned_hostile: i32,
) -> i32 {
    return try_spawn_ground_hostile_dim(
        w, world::DIM_OVERWORLD, pmgr, mstore, r, sx, sy, sz, cx, cz, biome, ground, bl, sl,
        is_night, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, spawned_total, spawned_hostile,
    );
}

// Aquatic Drowned spawn: strictly inside loaded water columns in river/ocean biomes, never on dry land.
fn try_spawn_drowned_dim(
    w:               world::World&,
    dim:             i32,
    pmgr:            player::Manager&,
    mstore:          mob::Store&,
    r:               rng&,
    cidx:            i64,
    sx:              i32,
    sy:              i32,
    sz:              i32,
    lx:              i32,
    lz:              i32,
    is_night:        bool,
    use_bedrock:     bool,
    total_cnt:       i32,
    hostile_cnt:     i32,
    eff_hostile_cap: i32,
    spawned_total:   i32,
    spawned_hostile: i32,
) -> i32 {
    if use_bedrock && total_cnt + spawned_total >= BE_STATIC_CAP { return 0; }
    if !use_bedrock && hostile_cnt + spawned_hostile >= eff_hostile_cap { return 0; }

    let feet, ok_f = world::get_block_if_loaded_dim(w, dim, sx, sy, sz);
    let ground, ok_g = world::get_block_if_loaded_dim(w, dim, sx, sy - 1, sz);
    var wy = sy;
    if ok_f && blocks::is_water(feet) {
        wy = sy;
    } else if ok_g && blocks::is_water(ground) {
        // Heightmap includes the water surface at `sy - 1`; submerge both feet (`sy - 2`) and head (`sy - 1`).
        wy = sy - 2;
    } else {
        return 0;
    }
    if wy >= terrain::SEA_LEVEL { return 0; }

    let biome = chunk::get_biome_3d(w.chunks[cidx], lx, wy, lz);
    if !is_drowned_biome(biome) { return 0; }
    if !within_spawn_sphere_dim(pmgr, dim, sx + 0.5, wy, sz + 0.5) { return 0; }
    if !is_valid_water_spawn_col_dim(w, dim, sx, wy, sz) { return 0; }
    if !can_hostile_spawn_at_dim(w, dim, sx, wy, sz, is_night) { return 0; }

    var added: i32 = 0;
    let pack = 1 + (r.rand_int(2) as i32); // 1..2 drowned pack
    for pi in pack {
        if use_bedrock && total_cnt + spawned_total + added >= BE_STATIC_CAP { break; }
        if !use_bedrock && hostile_cnt + spawned_hostile + added >= eff_hostile_cap { break; }
        let ox = sx + pi;
        let oz = sz + (pi & 1);
        if within_spawn_sphere_dim(pmgr, dim, ox + 0.5, wy, oz + 0.5)
            && is_valid_water_spawn_col_dim(w, dim, ox, wy, oz)
            && can_hostile_spawn_at_dim(w, dim, ox, wy, oz, is_night)
        {
            let _ = mob::spawn_natural_dim(mstore, dim, mob::MOB_DROWNED, ox + 0.5, wy, oz + 0.5, r);
            added++;
        }
    }
    return added;
}

fn try_spawn_drowned(
    w:               world::World&,
    pmgr:            player::Manager&,
    mstore:          mob::Store&,
    r:               rng&,
    cidx:            i64,
    sx:              i32,
    sy:              i32,
    sz:              i32,
    lx:              i32,
    lz:              i32,
    is_night:        bool,
    use_bedrock:     bool,
    total_cnt:       i32,
    hostile_cnt:     i32,
    eff_hostile_cap: i32,
    spawned_total:   i32,
    spawned_hostile: i32,
) -> i32 {
    return try_spawn_drowned_dim(
        w, world::DIM_OVERWORLD, pmgr, mstore, r, cidx, sx, sy, sz, lx, lz,
        is_night, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, spawned_total, spawned_hostile,
    );
}

// Nighttime Overworld open-sky Phantom spawn above a non-sleeping player.
// Player fields are passed by value to preserve Goose §5.1 alias safety inside `for &p in pmgr.players`.
// Note: `player::Player` lacks an insomnia / `time_since_rest` counter (vanilla requires >= 72000 ticks),
// so a low 1/32 per-cycle gate acts as a safe interim until insomnia tracking is added.
fn try_spawn_phantom_for_player(
    w:               world::World&,
    pmgr:            player::Manager&,
    mstore:          mob::Store&,
    r:               rng&,
    px_f:            f64,
    py_f:            f64,
    pz_f:            f64,
    p_dim:           i32,
    p_sleeping:      bool,
    is_night:        bool,
    use_bedrock:     bool,
    total_cnt:       i32,
    hostile_cnt:     i32,
    eff_hostile_cap: i32,
    spawned_total:   i32,
    spawned_hostile: i32,
) -> i32 {
    if !is_night || p_sleeping || p_dim != world::DIM_OVERWORLD { return 0; }
    if use_bedrock && total_cnt + spawned_total >= BE_STATIC_CAP { return 0; }
    if !use_bedrock && hostile_cnt + spawned_hostile >= eff_hostile_cap { return 0; }
    if r.rand_int(32) != 0 { return 0; }

    let px = floor(px_f) as i32;
    let py = floor(py_f) as i32;
    let pz = floor(pz_f) as i32;
    if world::get_sky_light_if_loaded_dim(w, p_dim, px, py + 1, pz) < 15 { return 0; }

    let ox = px + (r.rand_int(21) as i32) - 10;
    let oz = pz + (r.rand_int(21) as i32) - 10;
    // 25..34 above floor(py_f): inside vanilla 20..34 band and >= SPAWN_MIN_RADIUS (24.0) even for fractional Y.
    let oy = py + 25 + (r.rand_int(10) as i32);

    let cx = world::floor_div16(ox);
    let cz = world::floor_div16(oz);
    let cidx = world::find_chunk_dim(w, p_dim, cx, cz);
    if cidx < 0 || cidx >= w.chunks.len { return 0; }
    let lx = ox - cx * 16;
    let lz = oz - cz * 16;
    let biome = chunk::get_biome_3d(w.chunks[cidx], lx, oy, lz);
    if !is_overworld_hostile_biome(biome) { return 0; }

    if !within_spawn_sphere_dim(pmgr, p_dim, ox + 0.5, oy, oz + 0.5) { return 0; }
    if !is_valid_air_spawn_col_dim(w, p_dim, ox, oy, oz) { return 0; }
    if world::get_block_light_if_loaded_dim(w, p_dim, ox, oy, oz) != 0 { return 0; }
    if world::get_sky_light_if_loaded_dim(w, p_dim, ox, oy, oz) < 15 { return 0; }

    let _ = mob::spawn_natural_dim(mstore, p_dim, mob::MOB_PHANTOM, ox + 0.5, oy, oz + 0.5, r);
    return 1;
}

fn pick_passive_species_for_biome(r: rng&, biome: u8) -> u8 {
    if biome == BIOME_DAPPLED_FOREST {
        let df_pool: u8[6] = [
            mob::MOB_WOLF, mob::MOB_SHEEP, mob::MOB_PIG,
            mob::MOB_CHICKEN, mob::MOB_COW, mob::MOB_BEE,
        ];
        return df_pool[r.rand_int(6) % 6];
    }
    if biome == terrain::BIOME_FOREST || biome == terrain::BIOME_TAIGA {
        let f_pool: u8[5] = [
            mob::MOB_WOLF, mob::MOB_SHEEP, mob::MOB_PIG,
            mob::MOB_CHICKEN, mob::MOB_COW,
        ];
        return f_pool[r.rand_int(5) % 5];
    }
    let pool: u8[5] = [
        mob::MOB_COW, mob::MOB_PIG, mob::MOB_SHEEP, mob::MOB_CHICKEN,
        mob::MOB_HORSE,
    ];
    return pool[r.rand_int(5) % 5];
}

fn pick_passive_species(r: rng&) -> u8 {
    return pick_passive_species_for_biome(r, terrain::BIOME_PLAINS);
}

var g_spawn_seen_dim: i32[>..] = [];
var g_spawn_seen_cx:  i32[>..] = [];
var g_spawn_seen_cz:  i32[>..] = [];

fn count_loaded_chunks_dim(w: world::World&, dim: i32) -> i32 {
    var cnt: i32 = 0;
    for &c in w.chunks {
        if c.dim == dim { cnt++; }
    }
    if cnt > 0 { return cnt; }
    return 1;
}

// Runs one spawning cycle (~4 Hz). Returns number of mobs spawned.
fn spawn_tick(w: world::World&, pmgr: player::Manager&, mstore: mob::Store&, r: rng&, bedrock_cap_mode: bool) -> i32 {
    if player::online_count(pmgr) == 0 { return 0; }
    let use_bedrock = bedrock_cap_mode || w.spawn_mode == "bedrock";

    var spawned: i32 = 0;
    var tod = w.daytime % 24000;
    if tod < 0 { tod += 24000; }
    let is_night = tod >= 13000 && tod <= 23000;
    let is_peaceful = w.difficulty <= 0;

    g_spawn_seen_dim.clear();
    g_spawn_seen_cx.clear();
    g_spawn_seen_cz.clear();
    for &p in pmgr.players {
        if !p.online { continue; }
        let px_f = p.x;
        let py_f = p.y;
        let pz_f = p.z;
        let p_dim = p.dim;
        let p_sleeping = p.sleeping;
        let pcx = world::floor_div16(floor(px_f) as i32);
        let pcz = world::floor_div16(floor(pz_f) as i32);
        var dup = false;
        for si in g_spawn_seen_cx.len {
            if si < g_spawn_seen_dim.len && si < g_spawn_seen_cz.len
                && g_spawn_seen_dim[si] == p_dim && g_spawn_seen_cx[si] == pcx && g_spawn_seen_cz[si] == pcz
            {
                dup = true;
                break;
            }
        }
        if dup { continue; }
        g_spawn_seen_dim.push(p_dim);
        g_spawn_seen_cx.push(pcx);
        g_spawn_seen_cz.push(pcz);

        // Per-dimension mob caps (recounted per player cycle so prior spawns in the same dimension apply).
        let passive_cnt, hostile_cnt = count_by_hostility_dim(mstore, p_dim);
        let total_cnt = passive_cnt + hostile_cnt;
        if use_bedrock && total_cnt >= BE_STATIC_CAP { continue; }

        // Java chunk-scaled caps: cap * max(1, loaded_chunks_in_dim) / 289 (clamped to at least base cap / 4)
        let loaded = count_loaded_chunks_dim(w, p_dim);
        var eff_hostile_cap = CAP_HOSTILE;
        var eff_passive_cap = CAP_PASSIVE;
        if !use_bedrock {
            let scaled_h = (CAP_HOSTILE * loaded) / 289;
            let scaled_p = (CAP_PASSIVE * loaded) / 289;
            eff_hostile_cap = if scaled_h > 10 { scaled_h } else { 10 };
            eff_passive_cap = if scaled_p > 4 { scaled_p } else { 4 };
            if (is_peaceful || hostile_cnt >= eff_hostile_cap) && (is_night || passive_cnt >= eff_passive_cap) {
                continue;
            }
        }

        var dim_spawned:         i32 = 0;
        var dim_hostile_spawned: i32 = 0;
        var dim_passive_spawned: i32 = 0;

        if !is_peaceful && is_night {
            let ps = try_spawn_phantom_for_player(
                w, pmgr, mstore, r, px_f, py_f, pz_f, p_dim, p_sleeping,
                is_night, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, dim_spawned, dim_hostile_spawned,
            );
            spawned += ps;
            dim_spawned += ps;
            dim_hostile_spawned += ps;
        }

        for attempt in 4 {
            let dist = SPAWN_MIN_RADIUS + (r.rand_int(1040) / 10.0);
            let theta = (r.rand_int(360) as f64) * 3.141592653589793 / 180.0;
            let sx = floor(px_f + dist * cos(theta)) as i32;
            let sz = floor(pz_f + dist * sin(theta)) as i32;

            // Strict loaded-chunk-only guard
            let cx = world::floor_div16(sx);
            let cz = world::floor_div16(sz);
            let cidx = world::find_chunk_dim(w, p_dim, cx, cz);
            if cidx < 0 || cidx >= w.chunks.len { continue; }

            let lx = sx - cx * 16;
            let lz = sz - cz * 16;
            let hidx = ((lz * 16 + lx) as i64) & 255;
            let sy = (w.chunks[cidx].heightmap[hidx] as i32) + 1;

            if !is_valid_spawn_col_dim(w, p_dim, sx, sy, sz) {
                if !is_peaceful {
                    let ds = try_spawn_drowned_dim(
                        w, p_dim, pmgr, mstore, r, cidx, sx, sy, sz, lx, lz,
                        is_night, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, dim_spawned, dim_hostile_spawned,
                    );
                    spawned += ds;
                    dim_spawned += ds;
                    dim_hostile_spawned += ds;
                }
            } else if within_spawn_sphere_dim(pmgr, p_dim, sx + 0.5, sy, sz + 0.5) {
                let ground, _ = world::get_block_if_loaded_dim(w, p_dim, sx, sy - 1, sz);
                let biome = chunk::get_biome_3d(w.chunks[cidx], lx, sy, lz);
                let bl = world::get_block_light_if_loaded_dim(w, p_dim, sx, sy, sz);
                let sl = world::get_sky_light_if_loaded_dim(w, p_dim, sx, sy, sz);
                var hs: i32 = 0;
                if !is_peaceful {
                    hs = try_spawn_ground_hostile_dim(
                        w, p_dim, pmgr, mstore, r, sx, sy, sz, cx, cz, biome, ground, bl, sl,
                        is_night, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, dim_spawned, dim_hostile_spawned,
                    );
                    spawned += hs;
                    dim_spawned += hs;
                    dim_hostile_spawned += hs;
                }
                if hs == 0 && !is_night && ground == blocks::GRASS_BLOCK && (sl >= 9 || bl >= 9) && (use_bedrock || passive_cnt + dim_passive_spawned < eff_passive_cap) {
                    let sp = pick_passive_species_for_biome(r, biome);
                    if !(is_peaceful && mob::is_hostile_mob(sp)) {
                        let pack = 1 + (r.rand_int(4) as i32); // 1..4 passive pack
                        for pi in pack {
                            if use_bedrock && total_cnt + dim_spawned >= BE_STATIC_CAP { break; }
                            if !use_bedrock && passive_cnt + dim_passive_spawned >= eff_passive_cap { break; }
                            let ox = sx + pi - 1;
                            let oz = sz + (pi & 1);
                            let pg, ok_pg = world::get_block_if_loaded_dim(w, p_dim, ox, sy - 1, oz);
                            if ok_pg && pg == blocks::GRASS_BLOCK && within_spawn_sphere_dim(pmgr, p_dim, ox + 0.5, sy, oz + 0.5) && is_valid_spawn_col_dim(w, p_dim, ox, sy, oz) {
                                let _ = mob::spawn_natural_dim(mstore, p_dim, sp, ox + 0.5, sy, oz + 0.5, r);
                                spawned++;
                                dim_spawned++;
                                dim_passive_spawned++;
                            }
                        }
                    }
                }
            }

            // One zero-allocation underground probe per player cycle when terrain rises above Y=48,
            // allowing deep cave_spider (Y < 48) and slime-chunk (Y < 40) spawns beneath full-height terrain.
            if attempt == 0 && !is_peaceful && sy > 48 {
                let under_cap = (use_bedrock && total_cnt + dim_spawned < BE_STATIC_CAP)
                    || (!use_bedrock && hostile_cnt + dim_hostile_spawned < eff_hostile_cap);
                if under_cap {
                    let uy, ok_u = find_underground_spawn_y_dim(w, p_dim, sx, sz, sy, r);
                    if ok_u && within_spawn_sphere_dim(pmgr, p_dim, sx + 0.5, uy, sz + 0.5) {
                        let uground, ok_ug = world::get_block_if_loaded_dim(w, p_dim, sx, uy - 1, sz);
                        if ok_ug {
                            let ubiome = chunk::get_biome_3d(w.chunks[cidx], lx, uy, lz);
                            let ubl = world::get_block_light_if_loaded_dim(w, p_dim, sx, uy, sz);
                            let usl = world::get_sky_light_if_loaded_dim(w, p_dim, sx, uy, sz);
                            let us = try_spawn_ground_hostile_dim(
                                w, p_dim, pmgr, mstore, r, sx, uy, sz, cx, cz, ubiome, uground, ubl, usl,
                                is_night, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, dim_spawned, dim_hostile_spawned,
                            );
                            spawned += us;
                            dim_spawned += us;
                            dim_hostile_spawned += us;
                        }
                    }
                }
            }
        }
    }
    return spawned;
}

// --- MB11: Official 26.3 7-Category Caps, Despawn Spheres (32/128), Slime Chunks, Spawners & Trial Spawners ---

const CAP_MONSTER:               i32 = 70;
const CAP_AXOLOTLS:              i32 = 5;
const CAP_UNDERGROUND_WATER:     i32 = 5;
const CAP_WATER_CREATURE:        i32 = 5;
const CAP_WATER_AMBIENT:         i32 = 20;
const DESPAWN_SOFT_RADIUS_SQ:    f64 = 1024.0;   // 32^2
const DESPAWN_INSTANT_RADIUS_SQ: f64 = 16384.0;  // 128^2
const DESPAWN_NO_ACTION_TICKS:   i32 = 600;
const DESPAWN_RANDOM_DENOM:      i32 = 800;
const SPAWNER_ACTIVATION_SQ:     f64 = 256.0;    // 16^2
const SPAWNER_MIN_DELAY:         i32 = 200;
const SPAWNER_MAX_DELAY:         i32 = 799;
const SPAWNER_MAX_NEARBY:        i32 = 6;
const TRIAL_SPAWNER_RANGE_SQ:    f64 = 196.0;    // 14^2
const TRIAL_SPAWNER_COOLDOWN:    i32 = 36000;    // 30 minutes

// Exact Java 26.3 chunk-scaled mob cap: (category_cap * spawnable_chunks) / 289.
fn java_category_cap(base_cap: i32, spawnable_chunks: i32) -> i32 {
    if spawnable_chunks <= 0 { return 0; }
    return (base_cap * spawnable_chunks) / 289;
}

// Vanilla 26.3 despawn sphere check:
// - Persistent mobs (named, tamed, riding, picked-up gear) never despawn.
// - >128 blocks from nearest player: instant despawn.
// - >32 blocks & no_action_ticks >= 600: 1/800 chance per tick.
fn should_despawn_mob(nearest_dist_sq: f64, no_action_ticks: i32, persistent: bool, r: rng&) -> bool {
    if persistent { return false; }
    if nearest_dist_sq > DESPAWN_INSTANT_RADIUS_SQ { return true; }
    if nearest_dist_sq > DESPAWN_SOFT_RADIUS_SQ && no_action_ticks >= DESPAWN_NO_ACTION_TICKS {
        return r.rand_int(DESPAWN_RANDOM_DENOM) == 0;
    }
    return false;
}

// Official Java 26.3 Slime Chunk formula (WorldgenRandom.seedSlimeChunk + Random.nextInt(10)).
fn is_slime_chunk(world_seed: i64, cx: i32, cz: i32) -> bool {
    let ux: u64 = cx as u32;
    let uz: u64 = cz as u32;
    let t1: i64 = ((((ux * ux) & 0xFFFFFFFF) * 4987142) as u32) as i32;
    let t2: i64 = ((ux * 5947611) as u32) as i32;
    let z2: i64 = ((uz * uz) as u32) as i32;
    let t3: u64 = (z2 as u64) * 4392871;
    let t4: i64 = ((uz * 389711) as u32) as i32;
    let h:  u64 = (world_seed as u64) + (t1 as u64) + (t2 as u64) + t3 + (t4 as u64);
    var state: u64 = ((h ^ 987234911) ^ 25214903917) & 281474976710655;
    // Exact java.util.Random.nextInt(10) with rejection sampling (2^31 - 10 = 2147483638).
    while true {
        state = (state * 25214903917 + 11) & 281474976710655;
        let bits = (state >> 17) as i32;
        let val = bits % 10;
        if bits - val <= 2147483638 {
            return val == 0;
        }
    }
    return false;
}

struct MonsterSpawner {
    delay:       i32 = 20,
    min_delay:   i32 = SPAWNER_MIN_DELAY,
    max_delay:   i32 = SPAWNER_MAX_DELAY,
    spawn_count: i32 = 4,
    max_nearby:  i32 = SPAWNER_MAX_NEARBY,
}

// Returns number of spawn attempts to execute on this tick (0 if inactive/capped/waiting).
fn tick_monster_spawner(sp: MonsterSpawner&, nearest_player_dist_sq: f64, nearby_same: i32, r: rng&) -> i32 {
    if nearest_player_dist_sq > SPAWNER_ACTIVATION_SQ { return 0; }
    if sp.delay > 0 {
        sp.delay--;
        return 0;
    }
    let span = sp.max_delay - sp.min_delay;
    sp.delay = sp.min_delay + (if span > 0 { r.rand_int(span + 1) as i32 } else { 0 });
    if nearby_same >= sp.max_nearby { return 0; }
    return sp.spawn_count;
}

struct TrialSpawner {
    ominous:           bool = false,
    base_total_mobs:   i32  = 6,
    extra_per_player:  i32  = 2,
    base_simultaneous: i32  = 2,
    sim_per_player:    i32  = 1,
    spawned_total:     i32  = 0,
    killed_total:      i32  = 0,
    cooldown_ticks:    i32  = 0,
    loot_ejected:      bool = false,
}

fn trial_spawner_target_mobs(ts: TrialSpawner&, active_players: i32) -> i32 {
    let p = if active_players < 1 { 1 } else { active_players };
    return ts.base_total_mobs + ts.extra_per_player * (p - 1);
}

fn trial_spawner_max_simultaneous(ts: TrialSpawner&, active_players: i32) -> i32 {
    let p = if active_players < 1 { 1 } else { active_players };
    return ts.base_simultaneous + ts.sim_per_player * (p - 1);
}

// Advances Trial Spawner completion/cooldown; returns true on the tick it ejects reward loot.
fn tick_trial_spawner_completion(ts: TrialSpawner&, active_players: i32) -> bool {
    if ts.cooldown_ticks > 0 {
        ts.cooldown_ticks--;
        if ts.cooldown_ticks == 0 {
            ts.spawned_total = 0;
            ts.killed_total = 0;
            ts.loot_ejected = false;
        }
        return false;
    }
    let target = trial_spawner_target_mobs(ts, active_players);
    if !ts.loot_ejected && ts.spawned_total >= target && ts.killed_total >= target {
        ts.loot_ejected = true;
        ts.cooldown_ticks = TRIAL_SPAWNER_COOLDOWN;
        return true;
    }
    return false;
}
