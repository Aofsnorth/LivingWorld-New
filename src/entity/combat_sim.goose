// Projectiles (arrows, snowballs) and raycast Explosions with blast resistance & knockback.
namespace combat_sim;

import std;
import math;
import gameplay.blocks;
import world.world;
import entity.player;

struct Projectile {
    id:        i32,
    shooter:   i32,
    x:         f64,
    y:         f64,
    z:         f64,
    vx:        f64,
    vy:        f64,
    vz:        f64,
    damage:    f64  = 4.0,
    age_ticks: i32  = 0,
    alive:     bool = true,
}

root struct ProjectileStore {
    next_id: i32              = 50000,
    items:   Projectile[>..<] = [],
}

fn spawn_projectile(s: ProjectileStore&, shooter: i32, x: f64, y: f64, z: f64, vx: f64, vy: f64, vz: f64, damage: f64) -> i32 {
    let id = s.next_id;
    s.next_id++;
    s.items.push(Projectile { id: id, shooter: shooter, x: x, y: y, z: z, vx: vx, vy: vy, vz: vz, damage: damage });
    return id;
}

fn tick_projectiles(s: ProjectileStore&, w: world::World&, pmgr: player::Manager&) -> i32 {
    var hits: i32 = 0;
    for &pr in s.items {
        if !pr.alive { continue; }
        pr.age_ticks++;
        if pr.age_ticks > 200 {
            pr.alive = false;
            continue;
        }
        pr.x += pr.vx;
        pr.y += pr.vy;
        pr.z += pr.vz;
        pr.vy -= 0.05;
        pr.vx *= 0.99;
        pr.vz *= 0.99;

        // Block collision
        let blk = world::get_block(w, floor(pr.x) as i32, floor(pr.y) as i32, floor(pr.z) as i32);
        if blocks::is_solid(blk) {
            pr.alive = false;
            continue;
        }

        // Player collision
        for &p in pmgr.players {
            if !p.online || !p.alive || p.entity_id == pr.shooter { continue; }
            let dx = p.x - pr.x;
            let dy = (p.y + 0.9) - pr.y;
            let dz = p.z - pr.z;
            if dx * dx + dy * dy + dz * dz <= 0.64 {
                let _ = player::apply_damage(p, pr.damage, false, false);
                pr.alive = false;
                hits++;
                break;
            }
        }
    }
    return hits;
}

// Vanilla-style explosion: destroys blocks whose blast resistance < power*3 and damages nearby players.
fn explode(w: world::World&, pmgr: player::Manager&, cx: f64, cy: f64, cz: f64, power: f32) -> i32 {
    var destroyed: i32 = 0;
    let rad = ceil(power as f64) as i32;
    let bx0 = floor(cx) as i32;
    let by0 = floor(cy) as i32;
    let bz0 = floor(cz) as i32;

    var dy = -rad;
    while dy <= rad {
        var dz = -rad;
        while dz <= rad {
            var dx = -rad;
            while dx <= rad {
                let d2 = (dx * dx + dy * dy + dz * dz) as f64;
                if d2 <= (power as f64) * (power as f64) {
                    let tx = bx0 + dx;
                    let ty = by0 + dy;
                    let tz = bz0 + dz;
                    let id = world::get_block(w, tx, ty, tz);
                    if id != blocks::AIR {
                        let pr = blocks::props(id);
                        if pr.hardness >= 0.0 && pr.resistance <= power * 3.0 {
                            world::set_block(w, tx, ty, tz, blocks::AIR);
                            destroyed++;
                        }
                    }
                }
                dx++;
            }
            dz++;
        }
        dy++;
    }

    // Damage players within 2 * power radius
    let dmg_rad = (power as f64) * 2.0;
    for &p in pmgr.players {
        if !p.online || !p.alive { continue; }
        let dx = p.x - cx;
        let dy2 = p.y - cy;
        let dz = p.z - cz;
        let dist = sqrt(dx * dx + dy2 * dy2 + dz * dz);
        if dist < dmg_rad {
            let impact = 1.0 - (dist / dmg_rad);
            let raw = (impact * impact + impact) * 7.0 * (power as f64) + 1.0;
            let _ = player::apply_damage(p, raw, false, false);
        }
    }
    return destroyed;
}
