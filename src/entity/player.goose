// Edition-agnostic authoritative Player state, 41-slot inventory, armor, effects, fall damage, and Manager.
namespace player;

import std;
import core.version;
import gameplay.item;
import gameplay.combat;
import gameplay.experience;
import gameplay.anticheat;
import world.hunger;

struct StatusEffect {
    effect_id:      u8  = 0, // 1=Speed, 2=Slowness, 10=Regen, 11=Resistance, 19=Poison
    amplifier:      u8  = 0,
    duration_ticks: i32 = 0,
}

struct Player {
    entity_id:     i32                 = 0,
    uuid:          u8[16]              = [0; 16],
    username:      u8[..32]            = "",
    edition:       version::Edition    = version::Edition.Java,
    x:             f64                 = 0.0,
    y:             f64                 = 64.0,
    z:             f64                 = 0.0,
    yaw:           f32                 = 0.0,
    pitch:         f32                 = 0.0,
    on_ground:     bool                = true,
    sprinting:     bool                = false,
    gamemode:      i32                 = 0, // 0=survival, 1=creative, 2=adventure, 3=spectator
    health:        f32                 = 20.0,
    max_health:    f32                 = 20.0,
    alive:         bool                = true,
    online:        bool                = true,
    invuln_ticks:  i32                 = 0,
    fall_distance: f64                 = 0.0,
    selected_slot: u8                  = 0, // 0..8
    inventory:     item::ItemStack[41] = [item::ItemStack {}; 41], // 0..8 hotbar, 9..35 main, 36..39 armor, 40 offhand
    hunger_state:  hunger::HungerState = hunger::HungerState {},
    xp_state:      experience::State   = experience::State {},
    effects:       StatusEffect[..8]   = [],
    ac_profile:    anticheat::Profile  = anticheat::Profile {},
}

root struct Manager {
    next_entity_id: i32         = 100,
    players:        Player[>..] = [],
}

fn copy_name(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn spawn_player(mgr: Manager&, username: const u8[:], ed: version::Edition, x: f64, y: f64, z: f64, gamemode: i32) -> i64 {
    let eid = mgr.next_entity_id;
    mgr.next_entity_id++;
    var p = Player {
        entity_id: eid,
        edition:   ed,
        x:         x,
        y:         y,
        z:         z,
        gamemode:  gamemode,
    };
    copy_name(p.username, username);
    // Deterministic offline UUID v3-like bytes from username
    for i in username.len {
        let idx = i % 16;
        p.uuid[idx] = p.uuid[idx] ^ username[i];
    }
    p.uuid[6] = (p.uuid[6] & 0x0F) | 0x30;
    p.uuid[8] = (p.uuid[8] & 0x3F) | 0x80;
    let idx = mgr.players.len;
    mgr.players.push(p);
    return idx;
}

fn find_by_name(mgr: Manager&, username: const u8[:]) -> i64 {
    for i in mgr.players.len {
        if mgr.players[i].online && mgr.players[i].username == username {
            return i;
        }
    }
    return -1;
}

fn online_count(mgr: Manager&) -> i32 {
    var c: i32 = 0;
    for p in mgr.players {
        if p.online { c++; }
    }
    return c;
}

fn armor_totals(p: Player&) -> f64, f64 {
    var pts:   f64 = 0.0;
    var tough: f64 = 0.0;
    for slot in 36..40 {
        let st = p.inventory[slot];
        if !item::is_empty(st) {
            let pr = item::props(st.item_id);
            pts += pr.armor_points;
            tough += pr.armor_toughness;
        }
    }
    return pts, tough;
}

fn resistance_level(p: Player&) -> i32 {
    for eff in p.effects {
        if eff.effect_id == 11 && eff.duration_ticks > 0 {
            return eff.amplifier + 1;
        }
    }
    return 0;
}

fn give_item(p: Player&, stack: item::ItemStack) -> bool {
    if item::is_empty(stack) { return false; }
    let max_st = item::props(stack.item_id).max_stack;
    var rem: i32 = stack.count;
    // Pass 1: merge into existing stacks
    for i in 36 {
        if p.inventory[i].item_id == stack.item_id && p.inventory[i].count < max_st {
            let space = (max_st as i32) - p.inventory[i].count;
            let add = if rem < space { rem } else { space };
            p.inventory[i].count = (p.inventory[i].count + add) as u8;
            rem -= add;
            if rem <= 0 { return true; }
        }
    }
    // Pass 2: empty slots
    for i in 36 {
        if item::is_empty(p.inventory[i]) {
            let add = if rem < max_st { rem } else { max_st as i32 };
            p.inventory[i] = item::ItemStack { item_id: stack.item_id, count: add as u8, durability: stack.durability };
            rem -= add;
            if rem <= 0 { return true; }
        }
    }
    return rem < stack.count;
}

fn apply_damage(p: Player&, raw_damage: f64, is_crit: bool, bypass_armor: bool) -> f64 {
    if !p.alive || p.gamemode == 1 || p.gamemode == 3 { return 0.0; }
    if p.invuln_ticks > 0 { return 0.0; }

    var dmg = raw_damage;
    if !bypass_armor {
        let pts, tough = armor_totals(p);
        let res = resistance_level(p);
        dmg = combat::resolve_damage(raw_damage, is_crit, pts, tough, res);
    }
    if dmg <= 0.0 { return 0.0; }

    p.health -= dmg as f32;
    p.invuln_ticks = combat::INVULN_TICKS;
    if p.health <= 0.0 {
        p.health = 0.0;
        p.alive = false;
    }
    return dmg;
}

fn update_movement(p: Player&, nx: f64, ny: f64, nz: f64, on_ground: bool) -> f64 {
    let dy = ny - p.y;
    var fall_dmg: f64 = 0.0;
    if dy < 0.0 && !on_ground {
        p.fall_distance += -dy;
    }
    if on_ground {
        if p.fall_distance > 3.0 && p.gamemode == 0 {
            let raw = combat::fall_damage(p.fall_distance, 0);
            fall_dmg = apply_damage(p, raw, false, true);
        }
        p.fall_distance = 0.0;
    }
    p.x = nx;
    p.y = ny;
    p.z = nz;
    p.on_ground = on_ground;
    return fall_dmg;
}

fn respawn(p: Player&, sx: f64, sy: f64, sz: f64) {
    p.x = sx;
    p.y = sy;
    p.z = sz;
    p.health = p.max_health;
    p.alive = true;
    p.fall_distance = 0.0;
    p.invuln_ticks = 20;
    p.hunger_state = hunger::HungerState {};
}

fn tick_all(mgr: Manager&, difficulty: i32) {
    for &p in mgr.players {
        if !p.online || !p.alive { continue; }
        if p.invuln_ticks > 0 { p.invuln_ticks--; }
        for &eff in p.effects {
            if eff.duration_ticks > 0 { eff.duration_ticks--; }
        }
        if p.gamemode == 0 {
            let hres = hunger::tick(p.hunger_state, p.health, p.max_health, difficulty);
            if hres.health_delta != 0.0 {
                p.health += hres.health_delta;
                if p.health > p.max_health { p.health = p.max_health; }
                if p.health <= 0.0 {
                    p.health = 0.0;
                    p.alive = false;
                }
            }
        }
    }
}
