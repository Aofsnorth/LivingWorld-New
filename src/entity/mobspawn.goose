// Natural mob spawning director (4 Hz): supports both Java chunk-scaled per-category
// caps (`spawn_mode == "java"`) and Bedrock static cap (`spawn_mode == "bedrock"`),
// daylight/skylight & block-light checks, biome-aware hostile species selection,
// 1..4 pack spawning with per-member collision validation, 24-block exclusion across
// all players, and strict loaded-chunk-only guard.
namespace mobspawn;

import std;
import math;
import gameplay.blocks;
import world.chunk;
import world.terrain;
import world.world;
import entity.player;
import entity.mob;

const CAP_PASSIVE:      i32 = 10;
const CAP_HOSTILE:      i32 = 70;
const BE_STATIC_CAP:    i32 = 200;
const SPAWN_MIN_RADIUS: f64 = 24.0;
const SPAWN_MAX_RADIUS: f64 = 64.0;

fn count_by_hostility(s: mob::Store&) -> i32, i32 {
    var passive: i32 = 0;
    var hostile: i32 = 0;
    for m in s.mobs {
        if !m.alive { continue; }
        if mob::mob_entity_def(m).hostile { hostile++; } else { passive++; }
    }
    return passive, hostile;
}

fn too_close_to_any_player(pmgr: player::Manager&, x: f64, y: f64, z: f64) -> bool {
    let min_sq = SPAWN_MIN_RADIUS * SPAWN_MIN_RADIUS;
    for p in pmgr.players {
        if !p.online { continue; }
        let dx = p.x - x;
        let dy = p.y - y;
        let dz = p.z - z;
        if dx * dx + dy * dy + dz * dz < min_sq { return true; }
    }
    return false;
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
    let pool: u8[7] = [
        mob::MOB_ZOMBIE, mob::MOB_SKELETON, mob::MOB_CREEPER, mob::MOB_SPIDER,
        mob::MOB_ENDERMAN, mob::MOB_WITCH, mob::MOB_ZOMBIE_VILLAGER,
    ];
    let sp = pool[r.rand_int(7)];
    if sp == mob::MOB_ZOMBIE && (biome == terrain::BIOME_DESERT || ground == blocks::SAND) {
        return mob::MOB_HUSK;
    }
    if sp == mob::MOB_SKELETON && (biome == terrain::BIOME_SNOWY_PLAINS || biome == terrain::BIOME_TAIGA || ground == blocks::SNOW_BLOCK || ground == blocks::ICE) {
        return mob::MOB_STRAY;
    }
    return sp;
}

fn pick_passive_species(r: rng&) -> u8 {
    let pool: u8[6] = [
        mob::MOB_COW, mob::MOB_PIG, mob::MOB_SHEEP, mob::MOB_CHICKEN,
        mob::MOB_HORSE, mob::MOB_WOLF,
    ];
    return pool[r.rand_int(6)];
}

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

    for p in pmgr.players {
        if !p.online { continue; }
        for _ in 4 {
            let dist = SPAWN_MIN_RADIUS + (r.rand_int(400) / 10.0);
            let theta = (r.rand_int(360) as f64) * 3.141592653589793 / 180.0;
            let sx = floor(p.x + dist * cos(theta)) as i32;
            let sz = floor(p.z + dist * sin(theta)) as i32;

            // Strict loaded-chunk-only guard
            let cx = world::floor_div16(sx);
            let cz = world::floor_div16(sz);
            let cidx = world::find_chunk(w, cx, cz);
            if cidx < 0 { continue; }

            let lx = sx - cx * 16;
            let lz = sz - cz * 16;
            let sy = (w.chunks[cidx].heightmap[(lz * 16 + lx) as i64] as i32) + 1;
            if too_close_to_any_player(pmgr, sx + 0.5, sy, sz + 0.5) { continue; }

            if !is_valid_spawn_col(w, sx, sy, sz) { continue; }
            let ground, _ = world::get_block_if_loaded(w, sx, sy - 1, sz);
            let biome = chunk::get_biome_3d(w.chunks[cidx], lx, sy, lz);

            let bl = world::get_block_light_if_loaded(w, sx, sy, sz);
            let sl = world::get_sky_light_if_loaded(w, sx, sy, sz);
            // Both Java and Bedrock require block light == 0 and darkness (nighttime or sky light <= 7)
            let dark_enough = bl == 0 && (is_night || sl <= 7);

            if dark_enough && w.difficulty > 0 && (use_bedrock || hostile_cnt + spawned < eff_hostile_cap) {
                let sp = pick_hostile_species(r, biome, ground);
                let pack = 1 + (r.rand_int(3) as i32); // 1..3 hostile pack
                for pi in pack {
                    if use_bedrock && total_cnt + spawned >= BE_STATIC_CAP { break; }
                    if !use_bedrock && hostile_cnt + spawned >= eff_hostile_cap { break; }
                    let ox = sx + pi - 1;
                    let oz = sz + (pi & 1);
                    if !too_close_to_any_player(pmgr, ox + 0.5, sy, oz + 0.5) && is_valid_spawn_col(w, ox, sy, oz) {
                        let _ = mob::spawn_natural(mstore, sp, ox + 0.5, sy, oz + 0.5, r);
                        spawned++;
                    }
                }
            } else if !is_night && ground == blocks::GRASS_BLOCK && (sl >= 9 || bl >= 9) && (use_bedrock || passive_cnt + spawned < eff_passive_cap) {
                let sp = pick_passive_species(r);
                let pack = 1 + (r.rand_int(4) as i32); // 1..4 passive pack
                for pi in pack {
                    if use_bedrock && total_cnt + spawned >= BE_STATIC_CAP { break; }
                    if !use_bedrock && passive_cnt + spawned >= eff_passive_cap { break; }
                    let ox = sx + pi - 1;
                    let oz = sz + (pi & 1);
                    let pg, ok_pg = world::get_block_if_loaded(w, ox, sy - 1, oz);
                    if ok_pg && pg == blocks::GRASS_BLOCK && !too_close_to_any_player(pmgr, ox + 0.5, sy, oz + 0.5) && is_valid_spawn_col(w, ox, sy, oz) {
                        let _ = mob::spawn_natural(mstore, sp, ox + 0.5, sy, oz + 0.5, r);
                        spawned++;
                    }
                }
            }
        }
    }
    return spawned;
}
