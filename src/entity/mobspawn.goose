// Natural mob spawning director (4 Hz): supports both Java chunk-scaled per-category
// caps (`spawn_mode == "java"`) and Bedrock static cap (`spawn_mode == "bedrock"`),
// daylight/skylight & block-light checks, biome-aware hostile/passive species selection,
// pack spawning with per-member collision validation, 24-block exclusion across all
// players (and Overworld world spawn), and strict loaded-chunk-only guards (`*_if_loaded`).
//
// Parity notes (Java 26.3):
// - Overworld hostiles require `block_light == 0 && (is_dark_sky || sky_light <= 7)` (daytime
//   shaded spawns sample `sl <= nextInt(8)`), except Slimes: swamp at night (`Y=51..69`,
//   `block_light <= 7`, `bl <= nextInt(8)`, moon `surface_slime_spawn_chance` = `quarters / 8`)
//   or Java slime chunks (`Y < 40`, any block light, gated by `is_night || sl == 0`).
// - Nether hostiles use Vanilla 26.3 block-light limits (<=7 general; any-light for ghast/magma cube/
//   piglin/zombified piglin/blaze, ghast gated 1/20, piglin & zombified piglin excluded on
//   nether_wart_block ground); End hostiles require `block_light == 0`.
// - Drowned spawn strictly inside loaded water columns (`is_water(feet) && is_water(head)`)
//   in river (`Y < 63`, 1/15 roll), ocean & dripstone_caves (`Y < 58`, 1/40 roll).
// - Phantom uses Vanilla 26.3 PhantomSpawner: `doInsomnia` gate, 60..120s timer,
//   `p.time_since_rest >= mob::PHANTOM_INSOMNIA_TICKS` (72000t) with `(t - 72000) / t`
//   probability, open sky above sea level (or superflat), and 1..(difficulty + 1) pack size.
namespace mobspawn;

import std;
import math;
import gameplay.blocks;
import world.chunk;
import world.terrain;
import world.world;
import entity.player;
import entity.mob;

const CAP_PASSIVE:                     i32 = 10;
const CAP_CREATURE:                    i32 = 10;
const CAP_HOSTILE:                     i32 = 70;
const CAP_AMBIENT:                     i32 = 15;
const CAP_WATER:                       i32 = 5;
const SPAWNABLE_CHUNK_RADIUS:          i32 = 8;
const OVERWORLD_MONSTER_MAX_SKY_LIGHT: u8  = 7;
const BE_STATIC_CAP:                   i32 = 200;
const SPAWN_MIN_RADIUS:                f64 = 24.0;
const SPAWN_MAX_RADIUS:                f64 = 128.0;
const PHANTOM_SPAWN_TICK_STEP:         i32 = 5;    // spawn_tick runs at 4 Hz (every 5 server ticks)
const PHANTOM_TIMER_MIN_TICKS:         i32 = 1200; // Vanilla PhantomSpawner: (60 + nextInt(60)) * 20
const BIOME_DAPPLED_FOREST:            u8  = terrain::BIOME_DAPPLED_FOREST;
const MSPW_MAX_ABS_COORD:              f64 = 30000000.0;
const MSPW_I32_MAX_I64:                i64 = 2147483647;

fn mspw_is_finite_coord(v: f64) -> bool {
    return v == v && v >= -MSPW_MAX_ABS_COORD && v <= MSPW_MAX_ABS_COORD;
}

fn mspw_clamp_i32(v: i64) -> i32 {
    if v < 0 { return 0; }
    if v > MSPW_I32_MAX_I64 { return 2147483647; }
    return v as i32;
}

fn mspw_has_headroom_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, top_offset: i32) -> bool {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) - top_offset { return false; }
    var dy: i32 = 2;
    while dy <= top_offset {
        let blk, ok = world::get_block_if_loaded_dim(w, dim, x, y + dy, z);
        if !ok || blocks::is_solid(blk) || blocks::is_fluid(blk) { return false; }
        dy++;
    }
    return true;
}

// Vanilla `MobCategory.MISC` entities do not count toward natural spawn caps.
fn is_misc_mob_species(species: u8) -> bool {
    return species == mob::MOB_VILLAGER || species == mob::MOB_IRON_GOLEM || species == mob::MOB_SNOW_GOLEM;
}

fn count_by_category_impl(s: mob::Store&, filter_dim: bool, dim: i32) -> i32, i32, i32, i32 {
    var hostile: i32 = 0; var creature: i32 = 0; var ambient: i32 = 0; var water: i32 = 0;
    for &m in s.mobs {
        if !m.alive || (filter_dim && m.dim != dim) || mob::is_mob_persistent(m) || is_misc_mob_species(m.species) { continue; }
        let cat = mob::mob_entity_def(m).spawn_cat;
        if cat == mob::SPAWN_CAT_HOSTILE { hostile++; }
        else if cat == mob::SPAWN_CAT_AMBIENT { ambient++; }
        else if cat == mob::SPAWN_CAT_WATER || cat == mob::SPAWN_CAT_AXOLOTLS
            || cat == mob::SPAWN_CAT_UNDERGROUND_WATER_CREATURE || cat == mob::SPAWN_CAT_WATER_AMBIENT { water++; }
        else if cat == mob::SPAWN_CAT_CREATURE { creature++; }
    }
    return hostile, creature, ambient, water;
}
fn count_by_category(s: mob::Store&) -> i32, i32, i32, i32 { return count_by_category_impl(s, false, 0); }
fn count_by_hostility(s: mob::Store&) -> i32, i32 { let h, c, a, w = count_by_category(s); return c + a + w, h; }
fn count_by_category_dim(s: mob::Store&, dim: i32) -> i32, i32, i32, i32 { return count_by_category_impl(s, true, dim); }
fn count_by_hostility_dim(s: mob::Store&, dim: i32) -> i32, i32 { let h, c, a, w = count_by_category_dim(s, dim); return c + a + w, h; }

fn is_within_world_spawn_exclusion_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    if dim != world::DIM_OVERWORLD { return false; }
    let dx = (w.spawn_x + 0.5) - x; let dy = w.spawn_y - y; let dz = (w.spawn_z + 0.5) - z;
    return dx * dx + dy * dy + dz * dz < SPAWN_MIN_RADIUS * SPAWN_MIN_RADIUS;
}

fn too_close_to_any_player_dim(pmgr: player::Manager&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    let min_sq = SPAWN_MIN_RADIUS * SPAWN_MIN_RADIUS;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.gamemode == 3 || p.dim != dim { continue; }
        let dx = p.x - x; let dy = p.y - y; let dz = p.z - z;
        if dx * dx + dy * dy + dz * dz < min_sq { return true; }
    }
    return false;
}
fn too_close_to_any_player(pmgr: player::Manager&, x: f64, y: f64, z: f64) -> bool { return too_close_to_any_player_dim(pmgr, world::DIM_OVERWORLD, x, y, z); }

// Vanilla 24..128 block spawn sphere: >=24 from all online alive non-spectator players and <=128 from at least one.
fn within_spawn_sphere_dim(pmgr: player::Manager&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    let min_sq = SPAWN_MIN_RADIUS * SPAWN_MIN_RADIUS;
    let max_sq = SPAWN_MAX_RADIUS * SPAWN_MAX_RADIUS;
    var in_range = false;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.gamemode == 3 || p.dim != dim { continue; }
        let dx = p.x - x; let dy = p.y - y; let dz = p.z - z;
        let sq = dx * dx + dy * dy + dz * dz;
        if sq < min_sq { return false; }
        if sq <= max_sq { in_range = true; }
    }
    return in_range;
}
fn within_spawn_sphere(pmgr: player::Manager&, x: f64, y: f64, z: f64) -> bool { return within_spawn_sphere_dim(pmgr, world::DIM_OVERWORLD, x, y, z); }

fn can_place_in_sphere_dim(w: world::World&, pmgr: player::Manager&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    return !is_within_world_spawn_exclusion_dim(w, dim, x, y, z) && within_spawn_sphere_dim(pmgr, dim, x, y, z);
}

// Vanilla 26.3 species-aware hostile light check by dimension.
fn can_hostile_species_light_dim(dim: i32, sp: u8, bl: u8, sl: u8, is_dark_sky: bool) -> bool {
    if dim == world::DIM_NETHER {
        if sp == mob::MOB_GHAST || sp == mob::MOB_MAGMA_CUBE || sp == mob::MOB_PIGLIN { return true; }
        if sp == mob::MOB_ZOMBIFIED_PIGLIN || sp == mob::MOB_BLAZE { return true; }
        return bl <= 7;
    }
    if dim == world::DIM_END { return bl == 0; }
    return bl == 0 && (is_dark_sky || sl <= OVERWORLD_MONSTER_MAX_SKY_LIGHT);
}

fn can_hostile_spawn_at_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, is_night: bool) -> bool {
    let _, loaded = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !loaded { return false; }
    let bl = world::get_block_light_if_loaded_dim(w, dim, x, y, z);
    if dim == world::DIM_NETHER { return bl <= 7; }
    if dim == world::DIM_END { return bl == 0; }
    return bl == 0 && (is_night || world::get_sky_light_if_loaded_dim(w, dim, x, y, z) <= OVERWORLD_MONSTER_MAX_SKY_LIGHT);
}
fn can_hostile_spawn_at(w: world::World&, x: i32, y: i32, z: i32, is_night: bool) -> bool { return can_hostile_spawn_at_dim(w, world::DIM_OVERWORLD, x, y, z, is_night); }

fn is_valid_spawn_col_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if y <= chunk::dim_min_y(dim) || y >= chunk::dim_max_y(dim) { return false; }
    let ground, ok_g = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
    let feet, ok_f = world::get_block_if_loaded_dim(w, dim, x, y, z);
    let head, ok_h = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !ok_g || !ok_f || !ok_h { return false; }
    if !blocks::is_solid(ground) || blocks::is_solid(feet) || blocks::is_solid(head) { return false; }
    if ground == blocks::BEDROCK || ground == blocks::GLASS || ground == blocks::ICE || blocks::is_leaves(ground) { return false; }
    return !blocks::is_fluid(feet) && !blocks::is_fluid(head);
}
fn is_valid_spawn_col(w: world::World&, x: i32, y: i32, z: i32) -> bool { return is_valid_spawn_col_dim(w, world::DIM_OVERWORLD, x, y, z); }

fn get_biome_if_loaded_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u8, bool {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) { return 0, false; }
    let cx = world::floor_div16(x);
    let cz = world::floor_div16(z);
    let cidx = world::find_chunk_dim(w, dim, cx, cz);
    if cidx < 0 || cidx >= w.chunks.len { return 0, false; }
    return chunk::get_biome_3d(w.chunks[cidx], x - cx * 16, y, z - cz * 16), true;
}

fn is_drowned_biome(biome: u8) -> bool {
    return biome == terrain::BIOME_RIVER || biome == terrain::BIOME_FROZEN_RIVER
        || biome == terrain::BIOME_DRIPSTONE_CAVES || biome == terrain::BIOME_OCEAN
        || biome == terrain::BIOME_DEEP_OCEAN || biome == terrain::BIOME_WARM_OCEAN
        || biome == terrain::BIOME_LUKEWARM_OCEAN || biome == terrain::BIOME_DEEP_LUKEWARM_OCEAN
        || biome == terrain::BIOME_COLD_OCEAN || biome == terrain::BIOME_DEEP_COLD_OCEAN
        || biome == terrain::BIOME_FROZEN_OCEAN || biome == terrain::BIOME_DEEP_FROZEN_OCEAN;
}

// Vanilla Java 26.3: only snowy_plains & ice_spikes carry stray:80/skeleton:20 (frozen river/oceans are skeleton:100).
fn is_stray_biome(biome: u8) -> bool { return biome == terrain::BIOME_SNOWY_PLAINS || biome == terrain::BIOME_ICE_SPIKES; }
fn is_swamp_biome(biome: u8) -> bool { return biome == terrain::BIOME_SWAMP || biome == terrain::BIOME_MANGROVE_SWAMP; }

fn is_overworld_hostile_biome(biome: u8) -> bool {
    if biome == terrain::BIOME_MUSHROOM_FIELDS || biome == terrain::BIOME_DEEP_DARK
        || biome == terrain::BIOME_THE_VOID { return false; }
    if biome == terrain::BIOME_NETHER_WASTES || biome == terrain::BIOME_SOUL_SAND_VALLEY
        || biome == terrain::BIOME_CRIMSON_FOREST || biome == terrain::BIOME_WARPED_FOREST
        || biome == terrain::BIOME_BASALT_DELTAS { return false; }
    if biome == terrain::BIOME_THE_END || biome == terrain::BIOME_END_BARRENS
        || biome == terrain::BIOME_END_HIGHLANDS || biome == terrain::BIOME_END_MIDLANDS
        || biome == terrain::BIOME_SMALL_END_ISLANDS { return false; }
    return true;
}

fn is_valid_water_spawn_col_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if y <= chunk::dim_min_y(dim) || y >= chunk::dim_max_y(dim) { return false; }
    let below, ok_b = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
    let feet, ok_f = world::get_block_if_loaded_dim(w, dim, x, y, z);
    let head, ok_h = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !ok_b || !ok_f || !ok_h || !blocks::is_water(feet) || !blocks::is_water(head) { return false; }
    return blocks::is_solid(below) || blocks::is_water(below);
}
fn is_valid_water_spawn_col(w: world::World&, x: i32, y: i32, z: i32) -> bool { return is_valid_water_spawn_col_dim(w, world::DIM_OVERWORLD, x, y, z); }

fn is_valid_air_spawn_col_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if y <= chunk::dim_min_y(dim) || y >= chunk::dim_max_y(dim) { return false; }
    let feet, ok_f = world::get_block_if_loaded_dim(w, dim, x, y, z);
    let head, ok_h = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !ok_f || !ok_h || blocks::is_solid(feet) || blocks::is_solid(head) { return false; }
    return !blocks::is_fluid(feet) && !blocks::is_fluid(head);
}
fn is_valid_air_spawn_col(w: world::World&, x: i32, y: i32, z: i32) -> bool { return is_valid_air_spawn_col_dim(w, world::DIM_OVERWORLD, x, y, z); }

// Vanilla Slime spawn rules (keeps `is_night || sl == 0` so open-sky superflat stays peaceful at noon).
fn can_slime_spawn_at(world_seed: i64, cx: i32, cz: i32, y: i32, biome: u8, bl: u8, sl: u8, is_night: bool) -> bool {
    if !is_overworld_hostile_biome(biome) { return false; }
    if is_swamp_biome(biome) && y >= 51 && y <= 69 && is_night && bl <= 7 { return true; }
    return y < 40 && (is_night || sl == 0) && is_slime_chunk(world_seed, cx, cz);
}

// Moon brightness in quarters (0..4): phase 0 (full)=4, 1/7=3, 2/6=2, 3/5=1, 4 (new)=0.
// Java 26.3 `timeline/moon.json` `surface_slime_spawn_chance` is `quarters / 8` (0.5 down to 0.0).
fn moon_brightness_quarters(daytime: i64) -> i32 {
    let base = if daytime < 0 { 0 } else { daytime };
    let phase = ((base / 24000) % 8) as i32;
    if phase == 0 { return 4; }
    if phase == 1 || phase == 7 { return 3; }
    if phase == 2 || phase == 6 { return 2; }
    if phase == 3 || phase == 5 { return 1; }
    return 0;
}

// Vanilla Java 26.3 biome-weighted hostile species selection (data/minecraft/worldgen/biome/*.json).
// Blaze & Wither Skeleton are Nether Fortress structure-only spawns; sulfur_cube & parched are absent from MOB_* 0..29.
fn pick_hostile_species(r: rng&, biome: u8, ground: u16) -> u8 {
    let _ = ground;
    if biome == terrain::BIOME_THE_END || biome == terrain::BIOME_END_BARRENS
        || biome == terrain::BIOME_END_HIGHLANDS || biome == terrain::BIOME_END_MIDLANDS
        || biome == terrain::BIOME_SMALL_END_ISLANDS || biome == terrain::BIOME_WARPED_FOREST
    {
        return mob::MOB_ENDERMAN;
    }
    if biome == terrain::BIOME_BASALT_DELTAS {
        return if (r.rand_int(140) as i32) < 100 { mob::MOB_MAGMA_CUBE } else { mob::MOB_GHAST };
    }
    if biome == terrain::BIOME_SOUL_SAND_VALLEY {
        let w = r.rand_int(71) as i32;
        if w < 50 { return mob::MOB_GHAST; }
        if w < 70 { return mob::MOB_SKELETON; }
        return mob::MOB_ENDERMAN;
    }
    if biome == terrain::BIOME_CRIMSON_FOREST {
        return if (r.rand_int(6) as i32) < 5 { mob::MOB_PIGLIN } else { mob::MOB_ZOMBIFIED_PIGLIN };
    }
    if biome == terrain::BIOME_NETHER_WASTES {
        let w = r.rand_int(168) as i32;
        if w < 100 { return mob::MOB_ZOMBIFIED_PIGLIN; }
        if w < 150 { return mob::MOB_GHAST; }
        if w < 165 { return mob::MOB_PIGLIN; }
        if w < 167 { return mob::MOB_MAGMA_CUBE; }
        return mob::MOB_ENDERMAN;
    }
    if biome == terrain::BIOME_SULFUR_CAVES {
        // Non-slime implemented total 186 (sulfur_cube:100 absent from MOB_* 0..29).
        let w = r.rand_int(186) as i32;
        if w < 50 { return mob::MOB_CREEPER; }
        if w < 100 { return mob::MOB_SKELETON; }
        if w < 150 { return mob::MOB_ZOMBIE; }
        if w < 170 { return mob::MOB_CAVE_SPIDER; }
        if w < 180 { return mob::MOB_ENDERMAN; }
        return if w < 185 { mob::MOB_ZOMBIE_VILLAGER } else { mob::MOB_WITCH };
    }
    if biome == terrain::BIOME_DESERT {
        // Non-slime implemented total 365 (parched:50 absent from MOB_* 0..29).
        let w = r.rand_int(365) as i32;
        if w < 100 { return mob::MOB_SPIDER; }
        if w < 180 { return mob::MOB_HUSK; }
        if w < 199 { return mob::MOB_ZOMBIE; }
        if w < 200 { return mob::MOB_ZOMBIE_VILLAGER; }
        if w < 250 { return mob::MOB_SKELETON; }
        return if w < 350 { mob::MOB_CREEPER } else if w < 360 { mob::MOB_ENDERMAN } else { mob::MOB_WITCH };
    }
    if biome == terrain::BIOME_OLD_GROWTH_PINE_TAIGA {
        // Non-slime total 440: zombie 100, zombie_villager 25.
        let w = r.rand_int(440) as i32;
        if w < 100 { return mob::MOB_SPIDER; }
        if w < 200 { return mob::MOB_ZOMBIE; }
        if w < 225 { return mob::MOB_ZOMBIE_VILLAGER; }
        if w < 325 { return mob::MOB_SKELETON; }
        return if w < 425 { mob::MOB_CREEPER } else if w < 435 { mob::MOB_ENDERMAN } else { mob::MOB_WITCH };
    }
    // Standard Overworld commonSpawns (non-slime total 415).
    let w = r.rand_int(415) as i32;
    if w < 100 { return mob::MOB_SPIDER; }
    if w < 195 { return mob::MOB_ZOMBIE; }
    if w < 200 { return mob::MOB_ZOMBIE_VILLAGER; }
    if w < 300 {
        let sw = w - 200;
        if is_stray_biome(biome) { return if sw < 80 { mob::MOB_STRAY } else { mob::MOB_SKELETON }; }
        if is_swamp_biome(biome) { return if sw < 30 { mob::MOB_BOGGED } else { mob::MOB_SKELETON }; } // Java 26.3: 30/70
        return mob::MOB_SKELETON;
    }
    return if w < 400 { mob::MOB_CREEPER } else if w < 410 { mob::MOB_ENDERMAN } else { mob::MOB_WITCH };
}

fn roll_slime_chunk_weight(r: rng&, biome: u8) -> bool {
    if biome == terrain::BIOME_SULFUR_CAVES { return (r.rand_int(211) as i32) < 25; }
    if biome == terrain::BIOME_DESERT { return (r.rand_int(465) as i32) < 100; }
    if biome == terrain::BIOME_OLD_GROWTH_PINE_TAIGA { return (r.rand_int(540) as i32) < 100; }
    return (r.rand_int(515) as i32) < 100;
}

fn roll_swamp_surface_slime(w: world::World&, r: rng&, bl: u8) -> bool {
    // Java 26.3 Slime.checkSlimeSpawnRules + timeline/moon.json surface_slime_spawn_chance = quarters / 8.
    if bl > (r.rand_int(8) as i32) { return false; }
    return (r.rand_int(8) as i32) < moon_brightness_quarters(w.daytime) && r.rand_int(416) == 0;
}

// Vanilla-weighted species selection including slime-chunk & swamp surface slime (cave_spider natural only in sulfur_caves).
fn pick_hostile_species_at(w: world::World&, r: rng&, biome: u8, ground: u16, cx: i32, cz: i32, sy: i32, bl: u8, sl: u8, is_night: bool) -> u8 {
    if is_overworld_hostile_biome(biome) && sy < 40 && (is_night || sl == 0) && is_slime_chunk(w.seed, cx, cz) {
        if roll_slime_chunk_weight(r, biome) { return mob::MOB_SLIME; }
    }
    if is_swamp_biome(biome) && sy >= 51 && sy <= 69 && is_night && bl <= 7 {
        if roll_swamp_surface_slime(w, r, bl) { return mob::MOB_SLIME; }
    }
    return pick_hostile_species(r, biome, ground);
}

// Vanilla Java 26.3 hostile pack size clamped by Mob.getMaxSpawnClusterSize (1 for ghast, 4 default).
fn roll_hostile_pack_size(r: rng&, dim: i32, biome: u8, sp: u8, sy: i32) -> i32 {
    if biome == terrain::BIOME_SULFUR_CAVES {
        if sp == mob::MOB_CREEPER || sp == mob::MOB_SKELETON || sp == mob::MOB_ZOMBIE { return 2; }
        return 1;
    }
    if sp == mob::MOB_WITCH || sp == mob::MOB_ZOMBIE_VILLAGER || sp == mob::MOB_GHAST { return 1; }
    if sp == mob::MOB_SLIME {
        return if sy >= 51 && sy <= 69 && is_swamp_biome(biome) { 1 } else { 4 };
    }
    if sp == mob::MOB_ENDERMAN {
        return if dim == world::DIM_OVERWORLD { 1 + (r.rand_int(4) as i32) } else { 4 };
    }
    if biome == terrain::BIOME_CRIMSON_FOREST {
        if sp == mob::MOB_PIGLIN { return 3 + (r.rand_int(2) as i32); }
        if sp == mob::MOB_ZOMBIFIED_PIGLIN { return 2 + (r.rand_int(3) as i32); }
    }
    if biome == terrain::BIOME_BASALT_DELTAS && sp == mob::MOB_MAGMA_CUBE {
        return 2 + (r.rand_int(3) as i32);
    }
    return 4;
}

// Probes up to 8 blocks downward from a random deep Y for a valid loaded cave/Nether floor.
// Overworld probes [dim_min_y + 2 .. 47]; Nether probes [dim_min_y + 1 .. 126] (below bedrock roof).
fn find_underground_spawn_y_dim(w: world::World&, dim: i32, x: i32, z: i32, surface_y: i32, r: rng&) -> i32, bool {
    let min_y: i32 = chunk::dim_min_y(dim) + (if dim == world::DIM_NETHER { 1 } else { 2 });
    let max_y: i32 = if dim == world::DIM_NETHER {
        let cap: i32 = 126;
        if surface_y > 0 && surface_y < cap { surface_y } else { cap }
    } else {
        if surface_y <= 48 { return 0, false; }
        47
    };
    if max_y < min_y { return 0, false; }
    let span = max_y - min_y + 1;
    let start_y = min_y + (r.rand_int(span) as i32);
    for dy in 8 {
        let cy = start_y - (dy as i32);
        if cy < min_y { break; }
        if is_valid_spawn_col_dim(w, dim, x, cy, z) { return cy, true; }
    }
    return 0, false;
}

fn find_underground_spawn_y(w: world::World&, x: i32, z: i32, surface_y: i32, r: rng&) -> i32, bool {
    return find_underground_spawn_y_dim(w, world::DIM_OVERWORLD, x, z, surface_y, r);
}

fn spawn_hostile_pack_dim(
    w:             world::World&, dim: i32, pmgr: player::Manager&, mstore: mob::Store&, r: rng&,
    sx:            i32, sy: i32, sz: i32, sp: u8, pack: i32, is_night: bool,
    use_bedrock:   bool, total_cnt: i32, hostile_cnt: i32, eff_hostile_cap: i32,
    spawned_total: i32, spawned_hostile: i32,
) -> i32 {
    var added: i32 = 0;
    for pi in pack {
        if use_bedrock && total_cnt + spawned_total + added >= BE_STATIC_CAP { break; }
        if !use_bedrock && hostile_cnt + spawned_hostile + added >= eff_hostile_cap { break; }
        let ox = sx + pi - 1; let oz = sz + (pi & 1);
        let obiome, ok_ob = get_biome_if_loaded_dim(w, dim, ox, sy, oz);
        if !ok_ob || obiome == terrain::BIOME_MUSHROOM_FIELDS || obiome == terrain::BIOME_DEEP_DARK
            || obiome == terrain::BIOME_THE_VOID
            || (dim == world::DIM_OVERWORLD && !is_overworld_hostile_biome(obiome))
        {
            continue;
        }
        let obl = world::get_block_light_if_loaded_dim(w, dim, ox, sy, oz);
        let osl = world::get_sky_light_if_loaded_dim(w, dim, ox, sy, oz);
        if sp == mob::MOB_SLIME {
            if !can_slime_spawn_at(w.seed, world::floor_div16(ox), world::floor_div16(oz), sy, obiome, obl, osl, is_night) { continue; }
        } else {
            if !can_hostile_species_light_dim(dim, sp, obl, osl, is_night) { continue; }
            if (sp == mob::MOB_HUSK || sp == mob::MOB_STRAY) && osl < 15 { continue; }
        }
        if sp == mob::MOB_ENDERMAN && !mspw_has_headroom_dim(w, dim, ox, sy, oz, 2) { continue; }
        if sp == mob::MOB_GHAST && !mspw_has_headroom_dim(w, dim, ox, sy, oz, 3) { continue; }
        if sp == mob::MOB_PIGLIN || sp == mob::MOB_ZOMBIFIED_PIGLIN {
            let og, ok_og = world::get_block_if_loaded_dim(w, dim, ox, sy - 1, oz);
            let wart_blk = blocks::id_by_name("minecraft:nether_wart_block");
            if !ok_og || (wart_blk != 0 && og == wart_blk) { continue; }
        }
        if can_place_in_sphere_dim(w, pmgr, dim, ox + 0.5, sy, oz + 0.5) && is_valid_spawn_col_dim(w, dim, ox, sy, oz) {
            let _ = mob::spawn_natural_dim(mstore, dim, sp, ox + 0.5, sy, oz + 0.5, r);
            added++;
        }
    }
    return added;
}

fn try_spawn_ground_hostile_dim(
    w:             world::World&, dim: i32, pmgr: player::Manager&, mstore: mob::Store&, r: rng&,
    sx:            i32, sy: i32, sz: i32, cx: i32, cz: i32, biome: u8, ground: u16, bl: u8, sl: u8,
    is_night:      bool, use_bedrock: bool, total_cnt: i32, hostile_cnt: i32, eff_hostile_cap: i32,
    spawned_total: i32, spawned_hostile: i32,
) -> i32 {
    if use_bedrock && total_cnt + spawned_total >= BE_STATIC_CAP { return 0; }
    if !use_bedrock && hostile_cnt + spawned_hostile >= eff_hostile_cap { return 0; }
    if biome == terrain::BIOME_MUSHROOM_FIELDS || biome == terrain::BIOME_DEEP_DARK
        || biome == terrain::BIOME_THE_VOID { return 0; }
    if dim == world::DIM_OVERWORLD && !is_overworld_hostile_biome(biome) { return 0; }

    let can_try_regular = if dim == world::DIM_NETHER { true }
        else if dim == world::DIM_END { bl == 0 }
        else { bl == 0 && (is_night || (sl <= OVERWORLD_MONSTER_MAX_SKY_LIGHT && (sl == 0 || sl <= (r.rand_int(8) as i32)))) };
    if can_try_regular {
        let sp = if dim == world::DIM_OVERWORLD { pick_hostile_species_at(w, r, biome, ground, cx, cz, sy, bl, sl, is_night) }
            else { pick_hostile_species(r, biome, ground) };
        if !can_hostile_species_light_dim(dim, sp, bl, sl, is_night) { return 0; }
        if sp == mob::MOB_GHAST && r.rand_int(20) != 0 { return 0; }
        let pack = roll_hostile_pack_size(r, dim, biome, sp, sy);
        return spawn_hostile_pack_dim(w, dim, pmgr, mstore, r, sx, sy, sz, sp, pack, is_night, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, spawned_total, spawned_hostile);
    }
    // Separate Slime pass for lit underground slime chunks (`bl > 0`, `sl == 0`) & dim swamp nights (`1 <= bl <= 7`).
    if dim != world::DIM_OVERWORLD { return 0; }
    let slime_chunk_ok = sy < 40 && (is_night || sl == 0) && is_slime_chunk(w.seed, cx, cz);
    let swamp_slime_ok = is_swamp_biome(biome) && sy >= 51 && sy <= 69 && is_night && bl <= 7;
    if (slime_chunk_ok && roll_slime_chunk_weight(r, biome)) || (swamp_slime_ok && roll_swamp_surface_slime(w, r, bl)) {
        let pack: i32 = if slime_chunk_ok && biome != terrain::BIOME_SULFUR_CAVES { 4 } else { 1 };
        return spawn_hostile_pack_dim(w, dim, pmgr, mstore, r, sx, sy, sz, mob::MOB_SLIME, pack, is_night, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, spawned_total, spawned_hostile);
    }
    return 0;
}

fn try_spawn_ground_hostile(w: world::World&, pmgr: player::Manager&, mstore: mob::Store&, r: rng&, sx: i32, sy: i32, sz: i32, cx: i32, cz: i32, biome: u8, ground: u16, bl: u8, sl: u8, is_night: bool, use_bedrock: bool, total_cnt: i32, hostile_cnt: i32, eff_hostile_cap: i32, spawned_total: i32, spawned_hostile: i32) -> i32 {
    return try_spawn_ground_hostile_dim(w, world::DIM_OVERWORLD, pmgr, mstore, r, sx, sy, sz, cx, cz, biome, ground, bl, sl, is_night, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, spawned_total, spawned_hostile);
}

// Aquatic Drowned spawn: strictly inside loaded water columns (`Drowned.checkDrownedSpawnRules`).
fn try_spawn_drowned_dim(
    w:             world::World&, dim: i32, pmgr: player::Manager&, mstore: mob::Store&, r: rng&,
    cidx:          i64, sx: i32, sy: i32, sz: i32, lx: i32, lz: i32, is_night: bool,
    use_bedrock:   bool, total_cnt: i32, hostile_cnt: i32, eff_hostile_cap: i32,
    spawned_total: i32, spawned_hostile: i32,
) -> i32 {
    if use_bedrock && total_cnt + spawned_total >= BE_STATIC_CAP { return 0; }
    if !use_bedrock && hostile_cnt + spawned_hostile >= eff_hostile_cap { return 0; }

    let dim_min = chunk::dim_min_y(dim);
    if sy <= dim_min || sy > chunk::dim_max_y(dim) { return 0; }
    let feet, ok_f = world::get_block_if_loaded_dim(w, dim, sx, sy, sz);
    let ground, ok_g = world::get_block_if_loaded_dim(w, dim, sx, sy - 1, sz);
    var wy = sy;
    if ok_f && blocks::is_water(feet) {
        wy = sy;
    } else if ok_g && blocks::is_water(ground) {
        wy = sy - 2;
    } else {
        return 0;
    }
    if wy <= dim_min || wy >= terrain::SEA_LEVEL { return 0; }

    let biome = chunk::get_biome_3d(w.chunks[cidx], lx, wy, lz);
    if !is_drowned_biome(biome) { return 0; }
    // #more_frequent_drowned_spawns (#is_river): Y < 63, 1/15 acceptance; ocean & dripstone_caves: Y < 58, 1/40.
    let is_river = biome == terrain::BIOME_RIVER || biome == terrain::BIOME_FROZEN_RIVER;
    if !is_river && wy >= terrain::SEA_LEVEL - 5 { return 0; }
    if r.rand_int(if is_river { 15 } else { 40 }) != 0 { return 0; }
    if is_within_world_spawn_exclusion_dim(w, dim, sx + 0.5, wy, sz + 0.5) { return 0; }
    if !within_spawn_sphere_dim(pmgr, dim, sx + 0.5, wy, sz + 0.5) { return 0; }
    if !is_valid_water_spawn_col_dim(w, dim, sx, wy, sz) { return 0; }
    if !can_hostile_spawn_at_dim(w, dim, sx, wy, sz, is_night) { return 0; }

    var added: i32 = 0;
    let pack: i32 = if biome == terrain::BIOME_DRIPSTONE_CAVES { 4 } else { 1 };
    for pi in pack {
        if use_bedrock && total_cnt + spawned_total + added >= BE_STATIC_CAP { break; }
        if !use_bedrock && hostile_cnt + spawned_hostile + added >= eff_hostile_cap { break; }
        let ox = sx + pi;
        let oz = sz + (pi & 1);
        let obiome, ok_ob = get_biome_if_loaded_dim(w, dim, ox, wy, oz);
        if !ok_ob || !is_drowned_biome(obiome) { continue; }
        if !is_within_world_spawn_exclusion_dim(w, dim, ox + 0.5, wy, oz + 0.5)
            && within_spawn_sphere_dim(pmgr, dim, ox + 0.5, wy, oz + 0.5)
            && is_valid_water_spawn_col_dim(w, dim, ox, wy, oz)
            && can_hostile_spawn_at_dim(w, dim, ox, wy, oz, is_night)
        {
            let _ = mob::spawn_natural_dim(mstore, dim, mob::MOB_DROWNED, ox + 0.5, wy, oz + 0.5, r);
            added++;
        }
    }
    return added;
}

fn try_spawn_drowned(w: world::World&, pmgr: player::Manager&, mstore: mob::Store&, r: rng&, cidx: i64, sx: i32, sy: i32, sz: i32, lx: i32, lz: i32, is_night: bool, use_bedrock: bool, total_cnt: i32, hostile_cnt: i32, eff_hostile_cap: i32, spawned_total: i32, spawned_hostile: i32) -> i32 {
    return try_spawn_drowned_dim(w, world::DIM_OVERWORLD, pmgr, mstore, r, cidx, sx, sy, sz, lx, lz, is_night, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, spawned_total, spawned_hostile);
}

// Vanilla 26.3 PhantomSpawner per-player roll: requires doInsomnia, Overworld dark sky,
// non-sleeping sky-exposed player above sea level (or superflat), and time_since_rest >= 72000t
// with probability (t - 72000) / t; spawns 1..(difficulty + 1) Phantoms respecting mob caps.
fn try_spawn_phantom_for_player(
    w:                 world::World&, pmgr: player::Manager&, mstore: mob::Store&, r: rng&,
    px_f:              f64, py_f: f64, pz_f: f64, p_dim: i32, p_sleeping: bool,
    p_time_since_rest: i32, do_insomnia: bool, is_night: bool,
    use_bedrock:       bool, total_cnt: i32, hostile_cnt: i32, eff_hostile_cap: i32,
    spawned_total:     i32, spawned_hostile: i32,
) -> i32 {
    if !do_insomnia || !is_night || p_sleeping || p_dim != world::DIM_OVERWORLD { return 0; }
    if use_bedrock && total_cnt + spawned_total >= BE_STATIC_CAP { return 0; }
    if !use_bedrock && hostile_cnt + spawned_hostile >= eff_hostile_cap { return 0; }

    if !mspw_is_finite_coord(px_f) || !mspw_is_finite_coord(py_f) || !mspw_is_finite_coord(pz_f) { return 0; }
    let px = floor(px_f) as i32;
    let py = floor(py_f) as i32;
    let pz = floor(pz_f) as i32;
    if !w.is_superflat && py < terrain::SEA_LEVEL { return 0; }
    let sky_exposed = world::get_sky_light_if_loaded_dim(w, p_dim, px, py + 1, pz) >= 15;
    let ticks_since_rest: i32 = if p_time_since_rest < 1 { 1 } else { p_time_since_rest };
    if !mob::phantom_can_spawn_for_player(ticks_since_rest, is_night, sky_exposed) { return 0; }
    if r.rand_int(ticks_since_rest) < mob::PHANTOM_INSOMNIA_TICKS { return 0; }

    let ox = px + (r.rand_int(21) as i32) - 10;
    let oz = pz + (r.rand_int(21) as i32) - 10;
    let oy = py + 20 + (r.rand_int(15) as i32);
    if oy <= chunk::dim_min_y(p_dim) || oy >= chunk::dim_max_y(p_dim) { return 0; }

    let cx = world::floor_div16(ox);
    let cz = world::floor_div16(oz);
    let cidx = world::find_chunk_dim(w, p_dim, cx, cz);
    if cidx < 0 || cidx >= w.chunks.len { return 0; }
    let biome = chunk::get_biome_3d(w.chunks[cidx], ox - cx * 16, oy, oz - cz * 16);
    if !is_overworld_hostile_biome(biome) { return 0; }

    if is_within_world_spawn_exclusion_dim(w, p_dim, ox + 0.5, oy, oz + 0.5) { return 0; }
    if !within_spawn_sphere_dim(pmgr, p_dim, ox + 0.5, oy, oz + 0.5) { return 0; }
    if !is_valid_air_spawn_col_dim(w, p_dim, ox, oy, oz) { return 0; }
    if world::get_block_light_if_loaded_dim(w, p_dim, ox, oy, oz) != 0 { return 0; }
    if world::get_sky_light_if_loaded_dim(w, p_dim, ox, oy, oz) < 15 { return 0; }

    let diff_bound: i32 = if w.difficulty > 0 { w.difficulty + 1 } else { 1 };
    let group_size: i32 = 1 + (r.rand_int(diff_bound) as i32);
    var added: i32 = 0;
    for _ in group_size {
        if use_bedrock && total_cnt + spawned_total + added >= BE_STATIC_CAP { break; }
        if !use_bedrock && hostile_cnt + spawned_hostile + added >= eff_hostile_cap { break; }
        let _ = mob::spawn_natural_dim(mstore, p_dim, mob::MOB_PHANTOM, ox + 0.5, oy, oz + 0.5, r);
        added++;
    }
    return added;
}

// True if `biome` spawns at least one implemented Overworld land creature (Java 26.3 badlands/eroded_badlands include farmAnimals; sulfur_caves is empty).
fn is_passive_animal_biome(biome: u8) -> bool {
    if !is_overworld_hostile_biome(biome) || is_drowned_biome(biome) { return false; }
    return !(biome == terrain::BIOME_PALE_GARDEN || biome == terrain::BIOME_MANGROVE_SWAMP
        || biome == terrain::BIOME_DESERT || biome == terrain::BIOME_SULFUR_CAVES
        || biome == terrain::BIOME_BEACH || biome == terrain::BIOME_SNOWY_BEACH
        || biome == terrain::BIOME_STONY_SHORE || biome == terrain::BIOME_LUSH_CAVES
        || biome == terrain::BIOME_STONY_PEAKS || biome == terrain::BIOME_SNOWY_PLAINS
        || biome == terrain::BIOME_ICE_SPIKES || biome == terrain::BIOME_SNOWY_SLOPES
        || biome == terrain::BIOME_JAGGED_PEAKS || biome == terrain::BIOME_FROZEN_PEAKS);
}

// Standard `farmAnimals` 40-weight roll: sheep 12, pig 10, chicken 10, cow 8.
fn roll_farm_animal(w: i32) -> u8 {
    if w < 12 { return mob::MOB_SHEEP; }
    if w < 22 { return mob::MOB_PIG; }
    if w < 32 { return mob::MOB_CHICKEN; }
    return mob::MOB_COW;
}

// Vanilla Java 26.3 biome-weighted creature selection (BIOME_DAPPLED_FOREST keeps wolf/bee for test_area08_mobs:385-387).
fn pick_passive_species_for_biome(r: rng&, biome: u8) -> u8 {
    if biome == terrain::BIOME_MEADOW { return mob::MOB_SHEEP; }
    if biome == terrain::BIOME_GROVE { return mob::MOB_WOLF; }
    if biome == terrain::BIOME_CHERRY_GROVE {
        return if (r.rand_int(3) as i32) < 2 { mob::MOB_SHEEP } else { mob::MOB_PIG };
    }
    if biome == BIOME_DAPPLED_FOREST {
        let w = r.rand_int(50) as i32;
        if w < 40 { return roll_farm_animal(w); }
        return if w < 45 { mob::MOB_WOLF } else { mob::MOB_BEE };
    }
    if biome == terrain::BIOME_WOODED_BADLANDS {
        let w = r.rand_int(42) as i32;
        return if w < 40 { roll_farm_animal(w) } else { mob::MOB_WOLF };
    }
    if biome == terrain::BIOME_TAIGA || biome == terrain::BIOME_SNOWY_TAIGA
        || biome == terrain::BIOME_OLD_GROWTH_PINE_TAIGA || biome == terrain::BIOME_OLD_GROWTH_SPRUCE_TAIGA
    {
        let w = r.rand_int(48) as i32;
        return if w < 40 { roll_farm_animal(w) } else { mob::MOB_WOLF };
    }
    if biome == terrain::BIOME_FOREST {
        let w = r.rand_int(45) as i32;
        return if w < 40 { roll_farm_animal(w) } else { mob::MOB_WOLF };
    }
    if biome == terrain::BIOME_PLAINS || biome == terrain::BIOME_SUNFLOWER_PLAINS {
        let w = r.rand_int(45) as i32;
        return if w < 40 { roll_farm_animal(w) } else { mob::MOB_HORSE };
    }
    if biome == terrain::BIOME_SAVANNA_PLATEAU {
        // farmAnimals 40 + horse 1 + wolf 8 (total 49).
        let w = r.rand_int(49) as i32;
        if w < 40 { return roll_farm_animal(w); }
        return if w < 41 { mob::MOB_HORSE } else { mob::MOB_WOLF };
    }
    if biome == terrain::BIOME_SAVANNA || biome == terrain::BIOME_WINDSWEPT_SAVANNA {
        let w = r.rand_int(41) as i32;
        return if w < 40 { roll_farm_animal(w) } else { mob::MOB_HORSE };
    }
    if biome == terrain::BIOME_SPARSE_JUNGLE {
        // farmAnimals 40 + chicken 10 + wolf 8 (total 58).
        let w = r.rand_int(58) as i32;
        if w < 40 { return roll_farm_animal(w); }
        return if w < 50 { mob::MOB_CHICKEN } else { mob::MOB_WOLF };
    }
    if biome == terrain::BIOME_JUNGLE || biome == terrain::BIOME_BAMBOO_JUNGLE {
        let w = r.rand_int(50) as i32;
        return if w < 40 { roll_farm_animal(w) } else { mob::MOB_CHICKEN };
    }
    return roll_farm_animal(r.rand_int(40) as i32);
}

fn roll_passive_pack_size(r: rng&, sp: u8) -> i32 {
    if sp == mob::MOB_HORSE { return 2 + (r.rand_int(5) as i32); } // 2..6
    return 4;
}

fn roll_passive_pack_size_for_biome(r: rng&, biome: u8, sp: u8) -> i32 {
    if sp == mob::MOB_WOLF {
        if biome == terrain::BIOME_WOODED_BADLANDS || biome == terrain::BIOME_SAVANNA_PLATEAU {
            return 4 + (r.rand_int(5) as i32); // 4..8 (Wolf.getMaxSpawnClusterSize = 8)
        }
        if biome == terrain::BIOME_SPARSE_JUNGLE {
            return 2 + (r.rand_int(3) as i32); // 2..4
        }
    }
    return roll_passive_pack_size(r, sp);
}

fn pick_passive_species(r: rng&) -> u8 {
    return pick_passive_species_for_biome(r, terrain::BIOME_PLAINS);
}

var g_spawn_seen_dim:    i32[>..] = [];
var g_spawn_seen_cx:     i32[>..] = [];
var g_spawn_seen_cz:     i32[>..] = [];
var g_phantom_next_tick: i32      = 0;

fn reset_phantom_spawner_timer() {
    g_phantom_next_tick = 0;
}

fn count_loaded_chunks_dim(w: world::World&, dim: i32) -> i32 {
    var cnt: i32 = 0;
    for &c in w.chunks {
        if c.dim == dim { cnt++; }
    }
    return if cnt > 0 { cnt } else { 1 };
}

// Unique loaded chunks in `dim` within Chebyshev <= 8 of at least one online alive non-spectator player (17x17 = 289).
fn count_spawnable_chunks_dim(w: world::World&, pmgr: player::Manager&, dim: i32) -> i32 {
    var cnt: i32 = 0;
    for &c in w.chunks {
        if c.dim != dim { continue; }
        var near = false;
        for &p in pmgr.players {
            if !p.online || !p.alive || p.gamemode == 3 || p.dim != dim { continue; }
            if !mspw_is_finite_coord(p.x) || !mspw_is_finite_coord(p.z) { continue; }
            let pcx = world::floor_div16(floor(p.x) as i32);
            let pcz = world::floor_div16(floor(p.z) as i32);
            let dcx: i64 = if c.cx >= pcx { (c.cx as i64) - pcx } else { (pcx as i64) - c.cx };
            let dcz: i64 = if c.cz >= pcz { (c.cz as i64) - pcz } else { (pcz as i64) - c.cz };
            if dcx <= SPAWNABLE_CHUNK_RADIUS && dcz <= SPAWNABLE_CHUNK_RADIUS { near = true; break; }
        }
        if near { cnt++; }
    }
    return cnt;
}

// Runs one spawning cycle (~4 Hz) with explicit gamerules. Returns number of mobs spawned.
fn spawn_tick_with_rules(
    w: world::World&, pmgr: player::Manager&, mstore: mob::Store&,
    r: rng&, bedrock_cap_mode: bool, do_insomnia: bool,
) -> i32 {
    if player::online_count(pmgr) == 0 { return 0; }
    let use_bedrock = bedrock_cap_mode || w.spawn_mode == "bedrock";

    var spawned: i32 = 0;
    var tod = w.daytime % 24000;
    if tod < 0 { tod += 24000; }
    let is_night = tod >= 13000 && tod <= 23000;
    let is_thundering = w.weather_state.thunder_level > 0.0 && w.weather_state.rain_level > 0.0
        && (w.weather_state.thunder_level * w.weather_state.rain_level) > 0.9;
    let is_dark_sky = is_night || is_thundering;
    let is_peaceful = w.difficulty <= 0;

    var phantom_cycle_due = false;
    if !is_peaceful && do_insomnia {
        g_phantom_next_tick -= PHANTOM_SPAWN_TICK_STEP;
        if g_phantom_next_tick <= 0 {
            g_phantom_next_tick += PHANTOM_TIMER_MIN_TICKS + (r.rand_int(60) as i32) * 20;
            if g_phantom_next_tick <= 0 { g_phantom_next_tick = PHANTOM_TIMER_MIN_TICKS; }
            if is_dark_sky { phantom_cycle_due = true; }
        }
    }

    g_spawn_seen_dim.clear();
    g_spawn_seen_cx.clear();
    g_spawn_seen_cz.clear();
    for &p in pmgr.players {
        if !p.online || !p.alive || p.gamemode == 3 { continue; }
        let px_f = p.x;
        let py_f = p.y;
        let pz_f = p.z;
        if !mspw_is_finite_coord(px_f) || !mspw_is_finite_coord(py_f) || !mspw_is_finite_coord(pz_f) { continue; }
        let p_dim = p.dim;
        let p_sleeping = p.sleeping;
        let p_time_since_rest = p.time_since_rest;

        let hostile_cnt, creature_cnt, ambient_cnt, water_cnt = count_by_category_dim(mstore, p_dim);
        let total_cnt = hostile_cnt + creature_cnt + ambient_cnt + water_cnt;
        if use_bedrock && total_cnt >= BE_STATIC_CAP { continue; }

        var eff_hostile_cap = CAP_MONSTER;
        var eff_creature_cap = CAP_CREATURE;
        if !use_bedrock {
            let spawnable = count_spawnable_chunks_dim(w, pmgr, p_dim);
            eff_hostile_cap = java_category_cap(CAP_MONSTER, spawnable);
            eff_creature_cap = java_category_cap(CAP_CREATURE, spawnable);
        }

        var dim_spawned:         i32 = 0;
        var dim_hostile_spawned: i32 = 0;
        var dim_passive_spawned: i32 = 0;

        if phantom_cycle_due {
            let ps = try_spawn_phantom_for_player(
                w, pmgr, mstore, r, px_f, py_f, pz_f, p_dim, p_sleeping,
                p_time_since_rest, do_insomnia, is_dark_sky, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, dim_spawned, dim_hostile_spawned,
            );
            spawned += ps; dim_spawned += ps; dim_hostile_spawned += ps;
        }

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

        if !use_bedrock && (is_peaceful || hostile_cnt + dim_hostile_spawned >= eff_hostile_cap)
            && (is_night || p_dim != world::DIM_OVERWORLD || creature_cnt >= eff_creature_cap)
        {
            continue;
        }

        for attempt in 4 {
            let dist = SPAWN_MIN_RADIUS + (r.rand_int(1040) / 10.0);
            let theta = r.rand_int(360) * 3.141592653589793 / 180.0;
            let sx = floor(px_f + dist * cos(theta)) as i32;
            let sz = floor(pz_f + dist * sin(theta)) as i32;

            let cx = world::floor_div16(sx);
            let cz = world::floor_div16(sz);
            let cidx = world::find_chunk_dim(w, p_dim, cx, cz);
            if cidx < 0 || cidx >= w.chunks.len { continue; }

            let lx = sx - cx * 16;
            let lz = sz - cz * 16;
            let hidx: i64 = (lz * 16 + lx) & 255;
            let hm_y: i32 = w.chunks[cidx].heightmap[hidx];
            var sy = hm_y + 1;
            if p_dim == world::DIM_NETHER {
                if is_peaceful { continue; }
                let ny, ok_n = find_underground_spawn_y_dim(w, p_dim, sx, sz, sy, r);
                if !ok_n { continue; }
                sy = ny;
            }

            if !is_valid_spawn_col_dim(w, p_dim, sx, sy, sz) {
                if !is_peaceful && p_dim == world::DIM_OVERWORLD {
                    let ds = try_spawn_drowned_dim(
                        w, p_dim, pmgr, mstore, r, cidx, sx, sy, sz, lx, lz,
                        is_dark_sky, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, dim_spawned, dim_hostile_spawned,
                    );
                    spawned += ds; dim_spawned += ds; dim_hostile_spawned += ds;
                }
            } else if !is_within_world_spawn_exclusion_dim(w, p_dim, sx + 0.5, sy, sz + 0.5)
                && within_spawn_sphere_dim(pmgr, p_dim, sx + 0.5, sy, sz + 0.5)
            {
                let ground, _ = world::get_block_if_loaded_dim(w, p_dim, sx, sy - 1, sz);
                let biome = chunk::get_biome_3d(w.chunks[cidx], lx, sy, lz);
                let bl = world::get_block_light_if_loaded_dim(w, p_dim, sx, sy, sz);
                let sl = world::get_sky_light_if_loaded_dim(w, p_dim, sx, sy, sz);
                var hs: i32 = 0;
                if !is_peaceful {
                    hs = try_spawn_ground_hostile_dim(
                        w, p_dim, pmgr, mstore, r, sx, sy, sz, cx, cz, biome, ground, bl, sl,
                        is_dark_sky, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, dim_spawned, dim_hostile_spawned,
                    );
                    spawned += hs; dim_spawned += hs; dim_hostile_spawned += hs;
                }
                if hs == 0 && !is_night && p_dim == world::DIM_OVERWORLD && is_passive_animal_biome(biome)
                    && ground == blocks::GRASS_BLOCK && (sl >= 9 || bl >= 9)
                    && (use_bedrock || creature_cnt + dim_passive_spawned < eff_creature_cap)
                {
                    let sp = pick_passive_species_for_biome(r, biome);
                    if !(is_peaceful && mob::is_hostile_mob(sp)) {
                        let pack = roll_passive_pack_size_for_biome(r, biome, sp);
                        for pi in pack {
                            if use_bedrock && total_cnt + dim_spawned >= BE_STATIC_CAP { break; }
                            if !use_bedrock && creature_cnt + dim_passive_spawned >= eff_creature_cap { break; }
                            let ox = sx + pi - 1;
                            let oz = sz + (pi & 1);
                            let obiome, ok_ob = get_biome_if_loaded_dim(w, p_dim, ox, sy, oz);
                            if !ok_ob || !is_passive_animal_biome(obiome) { continue; }
                            let obl = world::get_block_light_if_loaded_dim(w, p_dim, ox, sy, oz);
                            let osl = world::get_sky_light_if_loaded_dim(w, p_dim, ox, sy, oz);
                            if osl < 9 && obl < 9 { continue; }
                            let pg, ok_pg = world::get_block_if_loaded_dim(w, p_dim, ox, sy - 1, oz);
                            if ok_pg && pg == blocks::GRASS_BLOCK
                                && !is_within_world_spawn_exclusion_dim(w, p_dim, ox + 0.5, sy, oz + 0.5)
                                && within_spawn_sphere_dim(pmgr, p_dim, ox + 0.5, sy, oz + 0.5)
                                && is_valid_spawn_col_dim(w, p_dim, ox, sy, oz)
                            {
                                let _ = mob::spawn_natural_dim(mstore, p_dim, sp, ox + 0.5, sy, oz + 0.5, r);
                                spawned++; dim_spawned++; dim_passive_spawned++;
                            }
                        }
                    }
                }
            }

            // One zero-allocation underground probe per player cycle (Overworld caves below Y=48).
            if attempt == 0 && !is_peaceful && p_dim != world::DIM_NETHER && sy > 48 {
                let under_cap = (use_bedrock && total_cnt + dim_spawned < BE_STATIC_CAP)
                    || (!use_bedrock && hostile_cnt + dim_hostile_spawned < eff_hostile_cap);
                if under_cap {
                    let uy, ok_u = find_underground_spawn_y_dim(w, p_dim, sx, sz, sy, r);
                    if ok_u && !is_within_world_spawn_exclusion_dim(w, p_dim, sx + 0.5, uy, sz + 0.5)
                        && within_spawn_sphere_dim(pmgr, p_dim, sx + 0.5, uy, sz + 0.5)
                    {
                        let uground, ok_ug = world::get_block_if_loaded_dim(w, p_dim, sx, uy - 1, sz);
                        if ok_ug {
                            let ubiome = chunk::get_biome_3d(w.chunks[cidx], lx, uy, lz);
                            let ubl = world::get_block_light_if_loaded_dim(w, p_dim, sx, uy, sz);
                            let usl = world::get_sky_light_if_loaded_dim(w, p_dim, sx, uy, sz);
                            let us = try_spawn_ground_hostile_dim(
                                w, p_dim, pmgr, mstore, r, sx, uy, sz, cx, cz, ubiome, uground, ubl, usl,
                                is_dark_sky, use_bedrock, total_cnt, hostile_cnt, eff_hostile_cap, dim_spawned, dim_hostile_spawned,
                            );
                            spawned += us; dim_spawned += us; dim_hostile_spawned += us;
                        }
                    }
                }
            }
        }
    }
    return spawned;
}

// Runs one spawning cycle (~4 Hz) with default Vanilla gamerules (`doInsomnia = true`).
fn spawn_tick(w: world::World&, pmgr: player::Manager&, mstore: mob::Store&, r: rng&, bedrock_cap_mode: bool) -> i32 {
    return spawn_tick_with_rules(w, pmgr, mstore, r, bedrock_cap_mode, true);
}

// --- MB11: Official 26.3 7-Category Caps, Despawn Spheres (32/128), Slime Chunks, Spawners & Trial Spawners ---

const CAP_MONSTER:                     i32 = 70;
const CAP_AXOLOTLS:                    i32 = 5;
const CAP_UNDERGROUND_WATER:           i32 = 5;
const CAP_WATER_CREATURE:              i32 = 5;
const CAP_WATER_AMBIENT:               i32 = 20;
const DESPAWN_SOFT_RADIUS_SQ:          f64 = 1024.0;   // 32^2
const DESPAWN_WATER_AMBIENT_RADIUS_SQ: f64 = 4096.0;   // 64^2 (MobCategory.WATER_AMBIENT)
const DESPAWN_INSTANT_RADIUS_SQ:       f64 = 16384.0;  // 128^2
const DESPAWN_NO_ACTION_TICKS:         i32 = 600;
const DESPAWN_RANDOM_DENOM:            i32 = 800;
const SPAWNER_ACTIVATION_SQ:           f64 = 256.0;    // 16^2
const SPAWNER_MIN_DELAY:               i32 = 200;
const SPAWNER_MAX_DELAY:               i32 = 799;
const SPAWNER_MAX_NEARBY:              i32 = 6;
const TRIAL_SPAWNER_RANGE_SQ:          f64 = 196.0;    // 14^2
const TRIAL_SPAWNER_COOLDOWN:          i32 = 36000;    // 30 minutes

fn java_category_cap(base_cap: i32, spawnable_chunks: i32) -> i32 { return mob::java_mob_cap(base_cap, spawnable_chunks); }

// Vanilla 26.3 despawn sphere check (`Mob.checkDespawn`).
fn should_despawn_mob_with_radius_sq(nearest_dist_sq: f64, instant_radius_sq: f64, no_action_ticks: i32, persistent: bool, r: rng&) -> bool {
    if persistent || nearest_dist_sq != nearest_dist_sq || instant_radius_sq != instant_radius_sq || instant_radius_sq < 0.0 {
        return false;
    }
    if nearest_dist_sq > instant_radius_sq { return true; }
    if nearest_dist_sq > DESPAWN_SOFT_RADIUS_SQ && no_action_ticks > DESPAWN_NO_ACTION_TICKS {
        return r.rand_int(DESPAWN_RANDOM_DENOM) == 0;
    }
    return false;
}
fn should_despawn_mob(nearest_dist_sq: f64, no_action_ticks: i32, persistent: bool, r: rng&) -> bool { return should_despawn_mob_with_radius_sq(nearest_dist_sq, DESPAWN_INSTANT_RADIUS_SQ, no_action_ticks, persistent, r); }
fn should_despawn_water_ambient(nearest_dist_sq: f64, no_action_ticks: i32, persistent: bool, r: rng&) -> bool { return should_despawn_mob_with_radius_sq(nearest_dist_sq, DESPAWN_WATER_AMBIENT_RADIUS_SQ, no_action_ticks, persistent, r); }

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
    while true {
        state = (state * 25214903917 + 11) & 281474976710655;
        let bits = (state >> 17) as i32;
        let val = bits % 10;
        if bits - val <= 2147483638 { return val == 0; }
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

// Vanilla `BaseSpawner.isNearPlayer` uses strictly `< 16^2`.
fn tick_monster_spawner(sp: MonsterSpawner&, nearest_player_dist_sq: f64, nearby_same: i32, r: rng&) -> i32 {
    if !(nearest_player_dist_sq >= 0.0 && nearest_player_dist_sq < SPAWNER_ACTIVATION_SQ) { return 0; }
    if sp.delay > 0 { sp.delay--; return 0; }
    let min_d:      i64 = if sp.min_delay < 0 { 0 } else { sp.min_delay };
    let max_d_raw:  i64 = sp.max_delay;
    let max_d:      i64 = if max_d_raw < min_d { min_d } else { max_d_raw };
    let span:       i64 = max_d - min_d;
    let next_delay: i64 = min_d + (if span > 0 { r.rand_int(span + 1) } else { 0 });
    sp.delay = mspw_clamp_i32(next_delay);
    if nearby_same >= sp.max_nearby || sp.spawn_count <= 0 { return 0; }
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
    let extra_players: i64 = (if active_players < 1 { 1 } else { active_players }) - 1;
    let base_mobs:     i64 = ts.base_total_mobs;
    let extra_mobs:    i64 = ts.extra_per_player;
    return mspw_clamp_i32(base_mobs + extra_mobs * extra_players);
}
fn trial_spawner_max_simultaneous(ts: TrialSpawner&, active_players: i32) -> i32 {
    let extra_players: i64 = (if active_players < 1 { 1 } else { active_players }) - 1;
    let base_sim:      i64 = ts.base_simultaneous;
    let extra_sim:     i64 = ts.sim_per_player;
    return mspw_clamp_i32(base_sim + extra_sim * extra_players);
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
