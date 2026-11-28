// O(N) Spatial Hash Grid for entity-to-entity and player-to-player collision pushing.
namespace spatial;

import std;
import math;
import entity.player;

const GRID_BUCKETS: i64 = 128;
const GRID_MASK:    u64 = 127;
const CELL_SIZE:    f64 = 2.0;

// Player-to-player push tuning (1:1 with LivingWorld internal/shared/constants/gameplay/physics.go).
const PUSH_TICK_HZ:      i32 = 10;
const PUSH_RADIUS:       f64 = 0.6;
const PUSH_VERTICAL:     f64 = 1.0;
const PUSH_STRENGTH:     f64 = 0.08;
const PUSH_MAX_PER_TICK: f64 = 0.4;

struct Body {
    id:     i32,
    x:      f64,
    y:      f64,
    z:      f64,
    radius: f64 = 0.3,
    push_x: f64 = 0.0,
    push_z: f64 = 0.0,
}

struct PlayerPush {
    player_idx: i64,
    entity_id:  i32,
    vx:         f64 = 0.0,
    vy:         f64 = 0.0,
    vz:         f64 = 0.0,
}

// Unsigned bitmask hash: always in [0, GRID_BUCKETS - 1] for any positive or negative cell coordinates.
fn cell_hash(cx: i32, cz: i32) -> i64 {
    let ux = (cx as! u32) as u64;
    let uz = (cz as! u32) as u64;
    let h = (ux * 73856093) ^ (uz * 19349663);
    return (h & GRID_MASK) as i64;
}

fn clamp_f64(v: f64, lo: f64, hi: f64) -> f64 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

// Resolves soft collision pushes across all bodies in O(N) average time using a reusable scratch buffer.
fn resolve_pushes_with_scratch(bodies: Body[:], next: i32[>..<]&) {
    var head: i32[128] = [-1; 128];
    next.clear();
    for _ in bodies.len { next.push(-1); }

    for i in bodies.len {
        let cx = floor(bodies[i].x / CELL_SIZE) as i32;
        let cz = floor(bodies[i].z / CELL_SIZE) as i32;
        let b = cell_hash(cx, cz);
        next[i] = head[b];
        head[b] = i as i32;
    }

    for i in bodies.len {
        let cx = floor(bodies[i].x / CELL_SIZE) as i32;
        let cz = floor(bodies[i].z / CELL_SIZE) as i32;
        var dz: i32 = -1;
        while dz <= 1 {
            var dx: i32 = -1;
            while dx <= 1 {
                let b = cell_hash(cx + dx, cz + dz);
                var j = head[b];
                while j >= 0 {
                    if j != i {
                        var ox = bodies[i].x - bodies[j].x;
                        let oy = abs(bodies[i].y - bodies[j].y);
                        var oz = bodies[i].z - bodies[j].z;
                        let min_d = bodies[i].radius + bodies[j].radius;
                        if oy < 1.8 {
                            var d2 = ox * ox + oz * oz;
                            if d2 < min_d * min_d {
                                if d2 <= 0.0001 {
                                    // Deterministic separation when two bodies overlap at the same XZ point.
                                    ox = if bodies[i].id < bodies[j].id { -0.01 } else { 0.01 };
                                    oz = 0.0;
                                    d2 = 0.0001;
                                }
                                let d = sqrt(d2);
                                let strength = (min_d - d) * 0.25 / d;
                                bodies[i].push_x += ox * strength;
                                bodies[i].push_z += oz * strength;
                            }
                        }
                    }
                    j = next[j];
                }
                dx++;
            }
            dz++;
        }
    }
}

// Resolves soft collision pushes across all bodies in O(N) average time using a flat spatial hash.
fn resolve_pushes(bodies: Body[:]) {
    var next: i32[>..<] = [];
    resolve_pushes_with_scratch(bodies, next);
}

// Resolves cross-edition player-to-player collision pushes matching internal/player/push.go.
// Only pushes grounded players so airborne players descending onto another player never stall mid-air.
fn resolve_player_pushes(pmgr: player::Manager&) -> PlayerPush[>..] {
    var pushes: PlayerPush[>..] = [];
    let n = pmgr.players.len;
    if n < 2 { return pushes; }

    var head:    i32[128]  = [-1; 128];
    var next:    i32[>..]  = [];
    var acc_x:   f64[>..]  = [];
    var acc_z:   f64[>..]  = [];
    var touched: bool[>..] = [];
    for _ in n {
        next.push(-1);
        acc_x.push(0.0);
        acc_z.push(0.0);
        touched.push(false);
    }

    for i in n {
        let p = pmgr.players[i];
        if !p.online || !p.alive || p.entity_id == 0 || p.health <= 0.0 || p.gamemode == 3 {
            continue;
        }
        let cx = floor(p.x / CELL_SIZE) as i32;
        let cz = floor(p.z / CELL_SIZE) as i32;
        let b = cell_hash(cx, cz);
        next[i] = head[b];
        head[b] = i as i32;
    }

    let rad2 = PUSH_RADIUS * PUSH_RADIUS;
    for i in n {
        let a = pmgr.players[i];
        if !a.online || !a.alive || a.entity_id == 0 || a.health <= 0.0 || a.gamemode == 3 {
            continue;
        }
        let cx = floor(a.x / CELL_SIZE) as i32;
        let cz = floor(a.z / CELL_SIZE) as i32;
        var dz: i32 = -1;
        while dz <= 1 {
            var dx: i32 = -1;
            while dx <= 1 {
                let b = cell_hash(cx + dx, cz + dz);
                var j = head[b];
                while j >= 0 {
                    if j > i {
                        let pb = pmgr.players[j];
                        if abs(pb.y - a.y) < PUSH_VERTICAL {
                            let pdx = pb.x - a.x;
                            let pdz = pb.z - a.z;
                            let dist_sq = pdx * pdx + pdz * pdz;
                            if dist_sq < rad2 && dist_sq >= 0.000001 {
                                let dist = sqrt(dist_sq);
                                let f = PUSH_STRENGTH * (1.0 - dist / PUSH_RADIUS);
                                if f > 0.0 {
                                    let vx = clamp_f64((pdx / dist) * f, -PUSH_MAX_PER_TICK, PUSH_MAX_PER_TICK);
                                    let vz = clamp_f64((pdz / dist) * f, -PUSH_MAX_PER_TICK, PUSH_MAX_PER_TICK);
                                    if a.on_ground {
                                        acc_x[i] -= vx;
                                        acc_z[i] -= vz;
                                        touched[i] = true;
                                    }
                                    if pb.on_ground {
                                        acc_x[j] += vx;
                                        acc_z[j] += vz;
                                        touched[j] = true;
                                    }
                                }
                            }
                        }
                    }
                    j = next[j];
                }
                dx++;
            }
            dz++;
        }
    }

    for i in n {
        if touched[i] {
            let vx = clamp_f64(acc_x[i], -PUSH_MAX_PER_TICK, PUSH_MAX_PER_TICK);
            let vz = clamp_f64(acc_z[i], -PUSH_MAX_PER_TICK, PUSH_MAX_PER_TICK);
            pushes.push(PlayerPush {
                player_idx: i,
                entity_id:  pmgr.players[i].entity_id,
                vx:         vx,
                vy:         0.0,
                vz:         vz,
            });
        }
    }
    return pushes;
}
