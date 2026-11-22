// Edition-agnostic Mob definitions, Store, and goal/brain AI tick loop.
namespace mob;

import std;
import math;
import world.world;
import entity.player;
import entity.spatial;

const MOB_COW:      u8 = 0;
const MOB_PIG:      u8 = 1;
const MOB_SHEEP:    u8 = 2;
const MOB_ZOMBIE:   u8 = 3;
const MOB_SKELETON: u8 = 4;
const MOB_CREEPER:  u8 = 5;

enum MobKind {
    Cow,
    Pig,
    Sheep,
    Zombie,
    Skeleton,
    Creeper,
}

struct MobDef {
    name:         u8[..16],
    max_health:   f32,
    hostile:      bool,
    move_speed:   f64,
    attack_dmg:   f64,
    follow_range: f64,
}

fn mob_def(k: MobKind) -> MobDef {
    return match k {
        Cow => MobDef { name: "cow", max_health: 10.0, hostile: false, move_speed: 0.14, attack_dmg: 0.0, follow_range: 0.0 },
        Pig => MobDef { name: "pig", max_health: 10.0, hostile: false, move_speed: 0.15, attack_dmg: 0.0, follow_range: 0.0 },
        Sheep => MobDef { name: "sheep", max_health: 8.0, hostile: false, move_speed: 0.14, attack_dmg: 0.0, follow_range: 0.0 },
        Zombie => MobDef { name: "zombie", max_health: 20.0, hostile: true, move_speed: 0.18, attack_dmg: 3.0, follow_range: 24.0 },
        Skeleton => MobDef { name: "skeleton", max_health: 20.0, hostile: true, move_speed: 0.19, attack_dmg: 3.0, follow_range: 16.0 },
        Creeper => MobDef { name: "creeper", max_health: 20.0, hostile: true, move_speed: 0.18, attack_dmg: 12.0, follow_range: 16.0 },
    };
}

struct MobEntity {
    entity_id:       i32,
    kind:            MobKind,
    x:               f64,
    y:               f64,
    z:               f64,
    yaw:             f32 = 0.0,
    health:          f32,
    alive:           bool = true,
    attack_cooldown: i32  = 0,
    wander_timer:    i32  = 0,
    wander_dx:       f64  = 0.0,
    wander_dz:       f64  = 0.0,
}

root struct Store {
    next_id: i32            = 10000,
    mobs:    MobEntity[>..] = [],
}

fn spawn(s: Store&, k: MobKind, x: f64, y: f64, z: f64) -> i32 {
    let def = mob_def(k);
    let id = s.next_id;
    s.next_id++;
    s.mobs.push(MobEntity {
        entity_id: id,
        kind:      k,
        x:         x,
        y:         y,
        z:         z,
        health:    def.max_health,
    });
    return id;
}

fn spawn_by_id(s: Store&, kind_id: u8, x: f64, y: f64, z: f64) -> i32 {
    return match kind_id {
        MOB_COW => spawn(s, MobKind.Cow, x, y, z),
        MOB_PIG => spawn(s, MobKind.Pig, x, y, z),
        MOB_SHEEP => spawn(s, MobKind.Sheep, x, y, z),
        MOB_ZOMBIE => spawn(s, MobKind.Zombie, x, y, z),
        MOB_SKELETON => spawn(s, MobKind.Skeleton, x, y, z),
        _ => spawn(s, MobKind.Creeper, x, y, z),
    };
}

fn alive_count(s: Store&) -> i64 {
    var c: i64 = 0;
    for m in s.mobs {
        if m.alive { c++; }
    }
    return c;
}

fn tick_all(s: Store&, w: world::World&, pmgr: player::Manager&, r: rng&) {
    // 1. Update mob AI (chase nearest player for hostiles, wander for passives)
    for &m in s.mobs {
        if !m.alive { continue; }
        let def = mob_def(m.kind);
        if m.attack_cooldown > 0 { m.attack_cooldown--; }

        if def.hostile && w.difficulty > 0 {
            var target_idx: i64 = -1;
            var best_d2 = def.follow_range * def.follow_range;
            for i in pmgr.players.len {
                if !pmgr.players[i].online || !pmgr.players[i].alive || pmgr.players[i].gamemode == 1 { continue; }
                let dx = pmgr.players[i].x - m.x;
                let dz = pmgr.players[i].z - m.z;
                let d2 = dx * dx + dz * dz;
                if d2 < best_d2 {
                    best_d2 = d2;
                    target_idx = i;
                }
            }
            if target_idx >= 0 {
                let dx = pmgr.players[target_idx].x - m.x;
                let dz = pmgr.players[target_idx].z - m.z;
                let dist = sqrt(dx * dx + dz * dz);
                if dist > 1.4 {
                    m.x += (dx / dist) * def.move_speed;
                    m.z += (dz / dist) * def.move_speed;
                    m.y = world::surface_y(w, floor(m.x) as i32, floor(m.z) as i32) + 1.0;
                } else if m.attack_cooldown == 0 {
                    player::apply_damage(pmgr.players[target_idx], def.attack_dmg, false, false);
                    m.attack_cooldown = 20;
                }
                continue;
            }
        }

        // Passive wander
        m.wander_timer--;
        if m.wander_timer <= 0 {
            m.wander_timer = 40 + (r.rand_int(60) as i32);
            let angle = (r.rand_int(360) as f64) * 3.141592653589793 / 180.0;
            m.wander_dx = cos(angle) * def.move_speed * 0.5;
            m.wander_dz = sin(angle) * def.move_speed * 0.5;
        }
        m.x += m.wander_dx;
        m.z += m.wander_dz;
    }

    // 2. Spatial hash grid entity-to-entity collision pushing
    var bodies: spatial::Body[>..] = [];
    for m in s.mobs {
        if m.alive {
            bodies.push(spatial::Body { id: m.entity_id, x: m.x, y: m.y, z: m.z });
        }
    }
    if bodies.len > 1 {
        spatial::resolve_pushes(bodies);
        var bi: i64 = 0;
        for &m in s.mobs {
            if m.alive {
                m.x += bodies[bi].push_x;
                m.z += bodies[bi].push_z;
                bi++;
            }
        }
    }
}
