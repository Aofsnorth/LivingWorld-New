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
// - Hostile Overworld spawns require `block_light == 0 && (is_night || sky_light == 0)`.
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

fn too_close_to_any_player(pmgr: player::Manager&, x: f64, y: f64, z: f64) -> bool {
    let min_sq = SPAWN_MIN_RADIUS * SPAWN_MIN_RADIUS;
    for &p in pmgr.players {
        if !p.online { continue; }
        let dx = p.x - x;
        let dy = p.y - y;
        let dz = p.z - z;
        if dx * dx + dy * dy + dz * dz < min_sq { return true; }
    }
    return false;
}

// Vanilla 24..128 block spawn sphere: must be >=24 from all players and <=128 from at least one player.
fn within_spawn_sphere(pmgr: player::Manager&, x: f64, y: f64, z: f64) -> bool {
    let min_sq = SPAWN_MIN_RADIUS * SPAWN_MIN_RADIUS;
    let max_sq = SPAWN_MAX_RADIUS * SPAWN_MAX_RADIUS;
    var in_range = false;
    for &p in pmgr.players {
        if !p.online { continue; }
        let dx = p.x - x;
        let dy = p.y - y;
        let dz = p.z - z;
        let sq = dx * dx + dy * dy + dz * dz;
        if sq < min_sq { return false; }
        if sq <= max_sq { in_range = true; }
    }
    return in_range;
}

// Vanilla 26.3 Overworld hostile light rule: block light == 0 and darkness (nighttime or sky light == 0).
fn can_hostile_spawn_at(w: world::World&, x: i32, y: i32, z: i32, is_night: bool) -> bool {
    let bl = world::get_block_light_if_loaded(w, x, y, z);
    let sl = world::get_sky_light_if_loaded(w, x, y, z);
    return bl == 0 && (is_night || sl == 0);
}

fn is_valid_spawn_col(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let ground, ok_g = world::get_block_if_loaded(w, x, y - 1, z);
    let feet, ok_f = world::get_block_if_loaded(w, x, y, z);
    let head, ok_h = world::get_block_if_loaded(w, x, y + 1, z);
    if !ok_g || !ok_f || !ok_h { return false; }
    if !blocks::is_solid(ground) || blocks::is_solid(feet) || blocks::is_solid(head) { return false; }
    if blocks::is_fluid(feet) || blocks::is_fluid(head) { return false; }
    return true;
}

fn pick_hostile_species(r: rng&, biome: u8, ground: u16) -> u8 {
    if biome == terrain::BIOME_THE_END {
        return mob::MOB_ENDERMAN;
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
    return sp;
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

var g_spawn_seen_cx: i32[>..] = [];
var g_spawn_seen_cz: i32[>..] = [];

// Runs one spawning cycle (~4 Hz). Returns number of mobs spawned.
fn spawn_tick(w: world::World&, pmgr: player::Manager&, mstore: mob::Store&, r: rng&, bedrock_cap_mode: bool) -> i32 {
    if player::online_count(pmgr) == 0 { return 0; }
    let use_bedrock = bedrock_cap_mode || w.spawn_mode == "bedrock";
    let passive_cnt, hostile_cnt = count_by_hostility(mstore);
    let total_cnt = passive_cnt + hostile_cnt;
    if use_bedrock && total_cnt >= BE_STATIC_CAP { return 0; }

    // Java chunk-scaled caps: cap * max(1, loaded_chunks) / 289 (clamped to at least base cap / 4)
    let loaded = if w.chunks.len > 0 { w.chunks.len as i32 } else { 1 };
    var eff_hostile_cap = CAP_HOSTILE;
    var eff_passive_cap = CAP_PASSIVE;
    if !use_bedrock {
        let scaled_h = (CAP_HOSTILE * loaded) / 289;
        let scaled_p = (CAP_PASSIVE * loaded) / 289;
        eff_hostile_cap = if scaled_h > 10 { scaled_h } else { 10 };
        eff_passive_cap = if scaled_p > 4 { scaled_p } else { 4 };
    }

    var spawned: i32 = 0;
    let is_night = w.daytime >= 13000 && w.daytime <= 23000;
    let is_peaceful = w.difficulty <= 0;
    if !use_bedrock && (is_peaceful || hostile_cnt >= eff_hostile_cap) && (is_night || passive_cnt >= eff_passive_cap) {
        return 0;
    }

    g_spawn_seen_cx.clear();
    g_spawn_seen_cz.clear();
    for &p in pmgr.players {
        if !p.online { continue; }
        let pcx = world::floor_div16(floor(p.x) as i32);
        let pcz = world::floor_div16(floor(p.z) as i32);
        var dup = false;
        for si in g_spawn_seen_cx.len {
            if si < g_spawn_seen_cz.len && g_spawn_seen_cx[si] == pcx && g_spawn_seen_cz[si] == pcz {
                dup = true;
                break;
            }
        }
        if dup { continue; }
        g_spawn_seen_cx.push(pcx);
        g_spawn_seen_cz.push(pcz);
        for _ in 4 {
            let dist = SPAWN_MIN_RADIUS + (r.rand_int(1040) / 10.0);
            let theta = (r.rand_int(360) as f64) * 3.141592653589793 / 180.0;
            let sx = floor(p.x + dist * cos(theta)) as i32;
            let sz = floor(p.z + dist * sin(theta)) as i32;

            // Strict loaded-chunk-only guard
            let cx = world::floor_div16(sx);
            let cz = world::floor_div16(sz);
            let cidx = world::find_chunk(w, cx, cz);
            if cidx < 0 || cidx >= w.chunks.len { continue; }

            let lx = sx - cx * 16;
            let lz = sz - cz * 16;
            let hidx = ((lz * 16 + lx) as i64) & 255;
            let sy = (w.chunks[cidx].heightmap[hidx] as i32) + 1;
            if !within_spawn_sphere(pmgr, sx + 0.5, sy, sz + 0.5) { continue; }

            if !is_valid_spawn_col(w, sx, sy, sz) { continue; }
            let ground, _ = world::get_block_if_loaded(w, sx, sy - 1, sz);
            let biome = chunk::get_biome_3d(w.chunks[cidx], lx, sy, lz);

            let bl = world::get_block_light_if_loaded(w, sx, sy, sz);
            let sl = world::get_sky_light_if_loaded(w, sx, sy, sz);
            let dark_enough = bl == 0 && (is_night || sl == 0);

            if !is_peaceful && dark_enough && (use_bedrock || hostile_cnt + spawned < eff_hostile_cap) {
                let sp = pick_hostile_species(r, biome, ground);
                let pack = 1 + (r.rand_int(3) as i32); // 1..3 hostile pack
                for pi in pack {
                    if use_bedrock && total_cnt + spawned >= BE_STATIC_CAP { break; }
                    if !use_bedrock && hostile_cnt + spawned >= eff_hostile_cap { break; }
                    let ox = sx + pi - 1;
                    let oz = sz + (pi & 1);
                    if within_spawn_sphere(pmgr, ox + 0.5, sy, oz + 0.5) && is_valid_spawn_col(w, ox, sy, oz) {
                        let _ = mob::spawn_natural(mstore, sp, ox + 0.5, sy, oz + 0.5, r);
                        spawned++;
                    }
                }
            } else if !is_night && ground == blocks::GRASS_BLOCK && (sl >= 9 || bl >= 9) && (use_bedrock || passive_cnt + spawned < eff_passive_cap) {
                let sp = pick_passive_species_for_biome(r, biome);
                if is_peaceful && mob::is_hostile_mob(sp) { continue; }
                let pack = 1 + (r.rand_int(4) as i32); // 1..4 passive pack
                for pi in pack {
                    if use_bedrock && total_cnt + spawned >= BE_STATIC_CAP { break; }
                    if !use_bedrock && passive_cnt + spawned >= eff_passive_cap { break; }
                    let ox = sx + pi - 1;
                    let oz = sz + (pi & 1);
                    let pg, ok_pg = world::get_block_if_loaded(w, ox, sy - 1, oz);
                    if ok_pg && pg == blocks::GRASS_BLOCK && within_spawn_sphere(pmgr, ox + 0.5, sy, oz + 0.5) && is_valid_spawn_col(w, ox, sy, oz) {
                        let _ = mob::spawn_natural(mstore, sp, ox + 0.5, sy, oz + 0.5, r);
                        spawned++;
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

// Official Java 26.3 Slime Chunk formula (java.util.Random seeded with chunk hash).
fn is_slime_chunk(world_seed: i64, cx: i32, cz: i32) -> bool {
    let x = cx as i64;
    let z = cz as i64;
    let h = world_seed
        + (x * x * 4987142)
        + (x * 5947611)
        + (z * z * 4392871)
        + (z * 389711);
    let seed_val = (h ^ 987234911) ^ 25214903917;
    let state = (seed_val & 281474976710655) as u64;
    // One java.util.Random.nextInt(10) step (next(31) % 10)
    let next_state = (state * 25214903917 + 11) & 281474976710655;
    let bits = (next_state >> 17) as i32;
    return (bits % 10) == 0;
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
