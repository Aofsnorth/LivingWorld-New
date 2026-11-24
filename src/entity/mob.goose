// Edition-agnostic 18-species vanilla Mob registry, Store, and goal/brain AI tick loop.
// Supports daylight burning (Zombie/Skeleton), Creeper 30-tick fuse, ranged warmup
// (Skeleton/Blaze/Ghast), passive panic, neutral retaliation, Slime split, and spatial pushing.
namespace mob;

import std;
import math;
import world.world;
import entity.player;
import entity.spatial;

const MOB_COW:        u8 = 0;
const MOB_PIG:        u8 = 1;
const MOB_SHEEP:      u8 = 2;
const MOB_ZOMBIE:     u8 = 3;
const MOB_SKELETON:   u8 = 4;
const MOB_CREEPER:    u8 = 5;
const MOB_CHICKEN:    u8 = 6;
const MOB_WOLF:       u8 = 7;
const MOB_VILLAGER:   u8 = 8;
const MOB_IRON_GOLEM: u8 = 9;
const MOB_HORSE:      u8 = 10;
const MOB_BEE:        u8 = 11;
const MOB_SPIDER:     u8 = 12;
const MOB_ENDERMAN:   u8 = 13;
const MOB_SLIME:      u8 = 14;
const MOB_BLAZE:      u8 = 15;
const MOB_GHAST:      u8 = 16;
const MOB_PIGLIN:     u8 = 17;

const MOB_SPECIES_COUNT: i32 = 18;

enum MobKind {
    Cow,
    Pig,
    Sheep,
    Zombie,
    Skeleton,
    Creeper,
    Chicken,
    Wolf,
    Villager,
    IronGolem,
    Horse,
    Bee,
    Spider,
    Enderman,
    Slime,
    Blaze,
    Ghast,
    Piglin,
}

struct MobDef {
    name:              u8[..24],
    max_health:        f32,
    hostile:           bool,
    neutral:           bool,
    move_speed:        f64,
    attack_dmg:        f64,
    attack_cooldown:   i32,
    follow_range:      f64,
    has_ranged:        bool,
    has_explosion:     bool,
    fuse_ticks:        i32,
    burns_in_daylight: bool,
    split_on_death:    bool,
    xp_drop:           i32,
}

fn mob_def(k: MobKind) -> MobDef {
    return match k {
        Cow => MobDef { name: "minecraft:cow", max_health: 10.0, hostile: false, neutral: false, move_speed: 0.14, attack_dmg: 0.0, attack_cooldown: 20, follow_range: 10.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 2 },
        Pig => MobDef { name: "minecraft:pig", max_health: 10.0, hostile: false, neutral: false, move_speed: 0.15, attack_dmg: 0.0, attack_cooldown: 20, follow_range: 10.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 2 },
        Sheep => MobDef { name: "minecraft:sheep", max_health: 8.0, hostile: false, neutral: false, move_speed: 0.14, attack_dmg: 0.0, attack_cooldown: 20, follow_range: 10.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 2 },
        Chicken => MobDef { name: "minecraft:chicken", max_health: 4.0, hostile: false, neutral: false, move_speed: 0.16, attack_dmg: 0.0, attack_cooldown: 20, follow_range: 10.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 1 },
        Wolf => MobDef { name: "minecraft:wolf", max_health: 8.0, hostile: false, neutral: true, move_speed: 0.22, attack_dmg: 4.0, attack_cooldown: 20, follow_range: 16.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 2 },
        Villager => MobDef { name: "minecraft:villager", max_health: 20.0, hostile: false, neutral: false, move_speed: 0.16, attack_dmg: 0.0, attack_cooldown: 20, follow_range: 12.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 0 },
        IronGolem => MobDef { name: "minecraft:iron_golem", max_health: 100.0, hostile: false, neutral: true, move_speed: 0.16, attack_dmg: 15.0, attack_cooldown: 25, follow_range: 20.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 0 },
        Horse => MobDef { name: "minecraft:horse", max_health: 22.0, hostile: false, neutral: false, move_speed: 0.24, attack_dmg: 0.0, attack_cooldown: 20, follow_range: 12.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 2 },
        Bee => MobDef { name: "minecraft:bee", max_health: 10.0, hostile: false, neutral: true, move_speed: 0.22, attack_dmg: 2.0, attack_cooldown: 20, follow_range: 16.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 1 },
        Zombie => MobDef { name: "minecraft:zombie", max_health: 20.0, hostile: true, neutral: false, move_speed: 0.18, attack_dmg: 3.0, attack_cooldown: 20, follow_range: 35.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: true, split_on_death: false, xp_drop: 5 },
        Skeleton => MobDef { name: "minecraft:skeleton", max_health: 20.0, hostile: true, neutral: false, move_speed: 0.19, attack_dmg: 3.0, attack_cooldown: 40, follow_range: 16.0, has_ranged: true, has_explosion: false, fuse_ticks: 0, burns_in_daylight: true, split_on_death: false, xp_drop: 5 },
        Creeper => MobDef { name: "minecraft:creeper", max_health: 20.0, hostile: true, neutral: false, move_speed: 0.18, attack_dmg: 18.0, attack_cooldown: 30, follow_range: 16.0, has_ranged: false, has_explosion: true, fuse_ticks: 30, burns_in_daylight: false, split_on_death: false, xp_drop: 5 },
        Spider => MobDef { name: "minecraft:spider", max_health: 16.0, hostile: true, neutral: false, move_speed: 0.24, attack_dmg: 2.0, attack_cooldown: 20, follow_range: 16.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 5 },
        Enderman => MobDef { name: "minecraft:enderman", max_health: 40.0, hostile: false, neutral: true, move_speed: 0.26, attack_dmg: 7.0, attack_cooldown: 20, follow_range: 64.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 5 },
        Slime => MobDef { name: "minecraft:slime", max_health: 16.0, hostile: true, neutral: false, move_speed: 0.16, attack_dmg: 4.0, attack_cooldown: 20, follow_range: 16.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: true, xp_drop: 4 },
        Blaze => MobDef { name: "minecraft:blaze", max_health: 20.0, hostile: true, neutral: false, move_speed: 0.20, attack_dmg: 6.0, attack_cooldown: 40, follow_range: 48.0, has_ranged: true, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 10 },
        Ghast => MobDef { name: "minecraft:ghast", max_health: 10.0, hostile: true, neutral: false, move_speed: 0.14, attack_dmg: 12.0, attack_cooldown: 60, follow_range: 64.0, has_ranged: true, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 5 },
        Piglin => MobDef { name: "minecraft:piglin", max_health: 16.0, hostile: false, neutral: true, move_speed: 0.22, attack_dmg: 5.0, attack_cooldown: 20, follow_range: 16.0, has_ranged: false, has_explosion: false, fuse_ticks: 0, burns_in_daylight: false, split_on_death: false, xp_drop: 5 },
    };
}

struct MobEntity {
    entity_id:        i32,
    kind:             MobKind,
    size:             u8 = 2, // slime size (1, 2, 4)
    x:                f64,
    y:                f64,
    z:                f64,
    vx:               f64 = 0.0,
    vz:               f64 = 0.0,
    yaw:              f32 = 0.0,
    health:           f32,
    alive:            bool = true,
    spawned_net:      bool = false,
    despawn_notified: bool = false,
    invuln_ticks:     i32  = 0,
    provoked:         bool = false,
    panic_ticks:      i32  = 0,
    fuse_progress:    i32  = 0,
    burn_tick:        i32  = 0,
    attack_cooldown:  i32  = 0,
    wander_timer:     i32  = 0,
    wander_dx:        f64  = 0.0,
    wander_dz:        f64  = 0.0,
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

fn kind_from_id(kind_id: u8) -> MobKind {
    return match kind_id {
        0 => MobKind.Cow,
        1 => MobKind.Pig,
        2 => MobKind.Sheep,
        3 => MobKind.Zombie,
        4 => MobKind.Skeleton,
        5 => MobKind.Creeper,
        6 => MobKind.Chicken,
        7 => MobKind.Wolf,
        8 => MobKind.Villager,
        9 => MobKind.IronGolem,
        10 => MobKind.Horse,
        11 => MobKind.Bee,
        12 => MobKind.Spider,
        13 => MobKind.Enderman,
        14 => MobKind.Slime,
        15 => MobKind.Blaze,
        16 => MobKind.Ghast,
        _ => MobKind.Piglin,
    };
}

fn kind_to_id(k: MobKind) -> u8 {
    return match k {
        Cow => 0,
        Pig => 1,
        Sheep => 2,
        Zombie => 3,
        Skeleton => 4,
        Creeper => 5,
        Chicken => 6,
        Wolf => 7,
        Villager => 8,
        IronGolem => 9,
        Horse => 10,
        Bee => 11,
        Spider => 12,
        Enderman => 13,
        Slime => 14,
        Blaze => 15,
        Ghast => 16,
        Piglin => 17,
    };
}

fn find_by_entity_id(s: Store&, eid: i32) -> i64 {
    for i in s.mobs.len {
        if s.mobs[i].alive && s.mobs[i].entity_id == eid {
            return i;
        }
    }
    return -1;
}

fn spawn_by_id(s: Store&, kind_id: u8, x: f64, y: f64, z: f64) -> i32 {
    return spawn(s, kind_from_id(kind_id), x, y, z);
}

// Apply damage with optional knockback impulse; respects 10-tick invulnerability frames.
// Returns (xp_drop, was_hit, killed).
fn damage_mob_with_kb(s: Store&, mob_idx: i64, dmg: f32, kb_x: f64, kb_z: f64) -> i32, bool, bool {
    if mob_idx < 0 || mob_idx >= s.mobs.len || !s.mobs[mob_idx].alive { return 0, false, false; }
    if s.mobs[mob_idx].invuln_ticks > 0 { return 0, false, false; }
    s.mobs[mob_idx].invuln_ticks = 10;
    s.mobs[mob_idx].vx += kb_x;
    s.mobs[mob_idx].vz += kb_z;
    let xp = damage_mob(s, mob_idx, dmg);
    let killed = !s.mobs[mob_idx].alive;
    return xp, true, killed;
}

// Apply damage to a mob; triggers panic on passives, retaliation on neutrals, and Slime split on death.
fn damage_mob(s: Store&, mob_idx: i64, dmg: f32) -> i32 {
    if mob_idx < 0 || mob_idx >= s.mobs.len || !s.mobs[mob_idx].alive { return 0; }
    let def = mob_def(s.mobs[mob_idx].kind);
    s.mobs[mob_idx].health -= dmg;
    if !def.hostile && !def.neutral {
        s.mobs[mob_idx].panic_ticks = 60;
    } else if def.neutral {
        s.mobs[mob_idx].provoked = true;
    }
    if s.mobs[mob_idx].health <= 0.0 {
        s.mobs[mob_idx].health = 0.0;
        s.mobs[mob_idx].alive = false;
        if def.split_on_death && s.mobs[mob_idx].size > 1 {
            let child_sz = s.mobs[mob_idx].size / 2;
            let cx = s.mobs[mob_idx].x;
            let cy = s.mobs[mob_idx].y;
            let cz = s.mobs[mob_idx].z;
            for k in 2 {
                let cid = spawn(s, MobKind.Slime, cx + k * 0.5, cy, cz);
                let _ = cid;
                let last = s.mobs.len - 1;
                s.mobs[last].size = child_sz;
                s.mobs[last].health = child_sz * 4.0;
            }
        }
        return def.xp_drop;
    }
    return 0;
}

fn alive_count(s: Store&) -> i64 {
    var c: i64 = 0;
    for m in s.mobs {
        if m.alive { c++; }
    }
    return c;
}

fn tick_all(s: Store&, w: world::World&, pmgr: player::Manager&, r: rng&) {
    let is_day = w.daytime < 12000;

    for &m in s.mobs {
        if !m.alive { continue; }
        let def = mob_def(m.kind);
        if m.attack_cooldown > 0 { m.attack_cooldown--; }
        if m.panic_ticks > 0 { m.panic_ticks--; }
        if m.invuln_ticks > 0 { m.invuln_ticks--; }

        // Apply knockback velocity & drag
        if abs(m.vx) > 0.005 || abs(m.vz) > 0.005 {
            m.x += m.vx;
            m.z += m.vz;
            m.vx *= 0.6;
            m.vz *= 0.6;
            m.y = world::surface_y(w, floor(m.x) as i32, floor(m.z) as i32) + 1.0;
        } else {
            m.vx = 0.0;
            m.vz = 0.0;
        }

        // Daylight burning for undead mobs (Zombie, Skeleton) when exposed to sky
        if def.burns_in_daylight && is_day {
            let sy = world::surface_y(w, floor(m.x) as i32, floor(m.z) as i32);
            if m.y >= sy {
                m.burn_tick++;
                if m.burn_tick >= 20 {
                    m.burn_tick = 0;
                    m.health -= 1.0;
                    if m.health <= 0.0 {
                        m.health = 0.0;
                        m.alive = false;
                        continue;
                    }
                }
            }
        }

        let aggressive = (def.hostile && w.difficulty > 0) || (def.neutral && m.provoked);
        if aggressive {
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

                if def.has_explosion {
                    if dist <= 3.0 {
                        m.fuse_progress++;
                        if m.fuse_progress >= def.fuse_ticks {
                            let _ = player::apply_damage(pmgr.players[target_idx], def.attack_dmg, false, false);
                            m.alive = false;
                        }
                        continue;
                    } else if m.fuse_progress > 0 {
                        m.fuse_progress--;
                    }
                }

                let attack_reach = if def.has_ranged { 10.0 } else { 1.8 };
                m.yaw = (atan2(-dx, dz) * 180.0 / 3.141592653589793) as f32;
                if dist > attack_reach {
                    m.x += (dx / dist) * def.move_speed;
                    m.z += (dz / dist) * def.move_speed;
                    m.y = world::surface_y(w, floor(m.x) as i32, floor(m.z) as i32) + 1.0;
                } else if m.attack_cooldown == 0 {
                    let _ = player::apply_damage(pmgr.players[target_idx], def.attack_dmg, false, false);
                    m.attack_cooldown = def.attack_cooldown;
                }
                continue;
            }
        }

        // Passive wander (2x speed when panicking)
        let spd_mult = if m.panic_ticks > 0 { 2.0 } else { 0.5 };
        m.wander_timer--;
        if m.wander_timer <= 0 {
            m.wander_timer = if m.panic_ticks > 0 { 15 } else { 40 + (r.rand_int(60) as i32) };
            let angle = (r.rand_int(360) as f64) * 3.141592653589793 / 180.0;
            m.wander_dx = cos(angle) * def.move_speed * spd_mult;
            m.wander_dz = sin(angle) * def.move_speed * spd_mult;
            m.yaw = (atan2(-m.wander_dx, m.wander_dz) * 180.0 / 3.141592653589793) as f32;
        }
        m.x += m.wander_dx;
        m.z += m.wander_dz;
        m.y = world::surface_y(w, floor(m.x) as i32, floor(m.z) as i32) + 1.0;
    }

    // Spatial hash grid entity-to-entity collision pushing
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
