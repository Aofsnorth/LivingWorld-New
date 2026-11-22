// Natural mob spawning director (4 Hz): Java per-category caps & Bedrock static cap,
// 24..128 block shell around players, peaceful difficulty gating, pack spawns.
namespace mobspawn;

import std;
import math;
import gameplay.blocks;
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
        if mob::mob_def(m.kind).hostile { hostile++; } else { passive++; }
    }
    return passive, hostile;
}

// Runs one spawning cycle (~4 Hz). Returns number of mobs spawned.
fn spawn_tick(w: world::World&, pmgr: player::Manager&, mstore: mob::Store&, r: rng&, bedrock_cap_mode: bool) -> i32 {
    if player::online_count(pmgr) == 0 { return 0; }
    let passive_cnt, hostile_cnt = count_by_hostility(mstore);
    let total_cnt = passive_cnt + hostile_cnt;
    if bedrock_cap_mode && total_cnt >= BE_STATIC_CAP { return 0; }

    var spawned: i32 = 0;
    let is_night = w.daytime >= 13000 && w.daytime <= 23000;

    for p in pmgr.players {
        if !p.online { continue; }
        for _ in 4 {
            let dist = SPAWN_MIN_RADIUS + (r.rand_int(400) / 10.0);
            let theta = (r.rand_int(360) as f64) * 3.141592653589793 / 180.0;
            let sx = floor(p.x + dist * cos(theta)) as i32;
            let sz = floor(p.z + dist * sin(theta)) as i32;
            let sy = world::surface_y(w, sx, sz) + 1;
            let ground = world::get_block(w, sx, sy - 1, sz);
            let feet = world::get_block(w, sx, sy, sz);
            let head = world::get_block(w, sx, sy + 1, sz);

            if !blocks::is_solid(ground) || blocks::is_solid(feet) || blocks::is_solid(head) { continue; }

            if is_night && w.difficulty > 0 && hostile_cnt + spawned < CAP_HOSTILE {
                let roll = r.rand_int(3) as u8;
                let _ = mob::spawn_by_id(mstore, mob::MOB_ZOMBIE + roll, sx + 0.5, sy, sz + 0.5);
                spawned++;
            } else if !is_night && ground == blocks::GRASS_BLOCK && passive_cnt + spawned < CAP_PASSIVE {
                let roll = r.rand_int(3) as u8;
                let _ = mob::spawn_by_id(mstore, mob::MOB_COW + roll, sx + 0.5, sy, sz + 0.5);
                spawned++;
            }
        }
    }
    return spawned;
}
