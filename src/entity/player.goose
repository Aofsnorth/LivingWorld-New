// Edition-agnostic authoritative Player state, 46-slot inventory, armor, 20 vanilla status effects,
// RFC 1321 MD5 v3 offline UUIDs, crit detection, environment ticking (swim/air/fire/lava/void),
// death message formatting, and Manager.
// Mirrors LivingWorld internal/player/* (types, player, state, effects, armor, inventory, manager).
namespace player;

import std;
import math;
import os;
import core.version;
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import gameplay.experience;
import gameplay.anticheat;
import world.hunger;
import world.world;

// Vanilla 1.21 status effect IDs (1..20) matching internal/player/effects.go.
const EFFECT_NONE:            u8 = 0;
const EFFECT_SPEED:           u8 = 1;
const EFFECT_SLOWNESS:        u8 = 2;
const EFFECT_HASTE:           u8 = 3;
const EFFECT_MINING_FATIGUE:  u8 = 4;
const EFFECT_STRENGTH:        u8 = 5;
const EFFECT_INSTANT_HEALTH:  u8 = 6;
const EFFECT_INSTANT_DAMAGE:  u8 = 7;
const EFFECT_JUMP_BOOST:      u8 = 8;
const EFFECT_NAUSEA:          u8 = 9;
const EFFECT_REGEN:           u8 = 10;
const EFFECT_REGENERATION:    u8 = 10;
const EFFECT_RESISTANCE:      u8 = 11;
const EFFECT_FIRE_RESISTANCE: u8 = 12;
const EFFECT_WATER_BREATHING: u8 = 13;
const EFFECT_INVISIBILITY:    u8 = 14;
const EFFECT_BLINDNESS:       u8 = 15;
const EFFECT_NIGHT_VISION:    u8 = 16;
const EFFECT_HUNGER:          u8 = 17;
const EFFECT_WEAKNESS:        u8 = 18;
const EFFECT_POISON:          u8 = 19;
const EFFECT_WITHER:          u8 = 20;

const MAX_ACTIVE_EFFECTS: i64 = 20;

// Vanilla 46-slot player inventory layout matching internal/player/inventory.go & armor.go.
const INVENTORY_SIZE:      i64 = 46;
const HOTBAR_SIZE:         i64 = 9;
const MAIN_INVENTORY_SIZE: i64 = 36;
const SLOT_BOOTS:          i64 = 36;
const SLOT_LEGGINGS:       i64 = 37;
const SLOT_CHESTPLATE:     i64 = 38;
const SLOT_HELMET:         i64 = 39;
const SLOT_OFFHAND_LEGACY: i64 = 40;
const SLOT_OFFHAND:        i64 = 45;

// Canonical Java 26.3 gold armor item IDs (matching registries-data item.goose).
const ITEM_GOLD_HELMET:     u16 = 1088;
const ITEM_GOLD_CHESTPLATE: u16 = 1089;
const ITEM_GOLD_LEGGINGS:   u16 = 1090;
const ITEM_GOLD_BOOTS:      u16 = 1091;

// Critical hit & environment constants.
const MIN_CRIT_FALL_DISTANCE: f64 = 0.08;
const CRIT_GRACE_NS:          i64 = 150000000; // 150 ms
const MAX_AIR_SUPPLY:         i16 = 300;
const VOID_DAMAGE_Y:          f64 = -64.0;

struct StatusEffect {
    effect_id:      u8  = 0,
    amplifier:      u8  = 0,
    duration_ticks: i32 = 0,
}

struct EnvTickOutcome {
    meta_changed: bool = false,
    damage:       f32  = 0.0,
    died:         bool = false,
}

struct Player {
    entity_id:          i32                 = 0,
    uuid:               u8[16]              = [0; 16],
    username:           u8[..32]            = "",
    edition:            version::Edition    = version::Edition.Java,
    x:                  f64                 = 0.0,
    y:                  f64                 = 64.0,
    z:                  f64                 = 0.0,
    yaw:                f32                 = 0.0,
    pitch:              f32                 = 0.0,
    on_ground:          bool                = true,
    sneaking:           bool                = false,
    sprinting:          bool                = false,
    swimming:           bool                = false,
    flying:             bool                = false,
    on_fire:            bool                = false,
    breathing:          bool                = true,
    air_supply:         i16                 = MAX_AIR_SUPPLY,
    fire_ticks:         i32                 = 0,
    lava_tick_cooldown: i32                 = 0,
    void_tick_cooldown: i32                 = 0,
    gamemode:           i32                 = 0, // 0=survival, 1=creative, 2=adventure, 3=spectator
    health:             f32                 = 20.0,
    max_health:         f32                 = 20.0,
    alive:              bool                = true,
    online:             bool                = true,
    invuln_ticks:       i32                 = 0,
    fall_distance:      f64                 = 0.0,
    last_fall_distance: f64                 = 0.0,
    last_airborne_ns:   i64                 = 0,
    selected_slot:      u8                  = 0, // 0..8
    inventory:          item::ItemStack[46] = [item::ItemStack {}; 46], // 0..8 hotbar, 9..35 main, 36..39 armor, 40..44 craft/legacy offhand, 45 offhand
    hunger_state:       hunger::HungerState = hunger::HungerState {},
    xp_state:           experience::State   = experience::State {},
    effects:            StatusEffect[..20]  = [],
    ac_profile:         anticheat::Profile  = anticheat::Profile {},
    last_damage_cause:  u8[..24]            = "",
    last_attacker:      u8[..32]            = "",
    pending_death_msg:  u8[..128]           = "",
    push_vx:            f64                 = 0.0,
    push_vy:            f64                 = 0.0,
    push_vz:            f64                 = 0.0,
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

fn copy_cause(dst: u8[..24]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 24 { src.len } else { 24 };
    for i in n { dst.push(src[i]); }
}

fn copy_death_msg(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 128 { src.len } else { 128 };
    for i in n { dst.push(src[i]); }
}

// --- RFC 1321 MD5 (self-contained pure Goose, zero external dependencies) ---

const MD5_S: i32[64] = [
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
];

const MD5_K: u32[64] = [
    0xD76AA478, 0xE8C7B756, 0x242070DB, 0xC1BDCEEE,
    0xF57C0FAF, 0x4787C62A, 0xA8304613, 0xFD469501,
    0x698098D8, 0x8B44F7AF, 0xFFFF5BB1, 0x895CD7BE,
    0x6B901122, 0xFD987193, 0xA679438E, 0x49B40821,
    0xF61E2562, 0xC040B340, 0x265E5A51, 0xE9B6C7AA,
    0xD62F105D, 0x02441453, 0xD8A1E681, 0xE7D3FBC8,
    0x21E1CDE6, 0xC33707D6, 0xF4D50D87, 0x455A14ED,
    0xA9E3E905, 0xFCEFA3F8, 0x676F02D9, 0x8D2A4C8A,
    0xFFFA3942, 0x8771F681, 0x6D9D6122, 0xFDE5380C,
    0xA4BEEA44, 0x4BDECFA9, 0xF6BB4B60, 0xBEBFBC70,
    0x289B7EC6, 0xEAA127FA, 0xD4EF3085, 0x04881D05,
    0xD9D4D039, 0xE6DB99E5, 0x1FA27CF8, 0xC4AC5665,
    0xF4292244, 0x432AFF97, 0xAB9423A7, 0xFC93A039,
    0x655B59C3, 0x8F0CCC92, 0xFFEFF47D, 0x85845DD1,
    0x6FA87E4F, 0xFE2CE6E0, 0xA3014314, 0x4E0811A1,
    0xF7537E82, 0xBD3AF235, 0x2AD7D2BB, 0xEB86D391,
];

fn md5_add32(x: u32, y: u32) -> u32 {
    return (((x as u64) + y) & 0xFFFFFFFF) as u32;
}

fn md5(data: const u8[:]) -> u8[16] {
    var msg: u8[>..] = [];
    msg.append(data);
    msg.push(0x80);
    while (msg.len % 64) != 56 {
        msg.push(0x00);
    }
    let bit_len: u64 = (data.len as u64) * 8;
    for i in 8 {
        msg.push(((bit_len >> (i * 8)) & 0xFF) as u8);
    }

    var a0: u32 = 0x67452301;
    var b0: u32 = 0xEFCDAB89;
    var c0: u32 = 0x98BADCFE;
    var d0: u32 = 0x10325476;

    var off: i64 = 0;
    while off < msg.len {
        var m: u32[16] = [0; 16];
        for j in 16 {
            let p = off + j * 4;
            m[j] = msg[p]
                 | ((msg[p + 1] as u32) << 8)
                 | ((msg[p + 2] as u32) << 16)
                 | ((msg[p + 3] as u32) << 24);
        }

        var a = a0;
        var b = b0;
        var c = c0;
        var d = d0;

        for i in 64 {
            var f: u32 = 0;
            var g: i64 = 0;
            if i < 16 {
                f = (b & c) | ((b ^ 0xFFFFFFFF) & d);
                g = i;
            } else if i < 32 {
                f = (d & b) | ((d ^ 0xFFFFFFFF) & c);
                g = (5 * i + 1) % 16;
            } else if i < 48 {
                f = b ^ c ^ d;
                g = (3 * i + 5) % 16;
            } else {
                f = c ^ (b | (d ^ 0xFFFFFFFF));
                g = (7 * i) % 16;
            }
            let sum = md5_add32(md5_add32(a, f), md5_add32(MD5_K[i], m[g]));
            let tmp = d;
            d = c;
            c = b;
            b = md5_add32(b, rotl(sum, MD5_S[i]));
            a = tmp;
        }

        a0 = md5_add32(a0, a);
        b0 = md5_add32(b0, b);
        c0 = md5_add32(c0, c);
        d0 = md5_add32(d0, d);
        off += 64;
    }

    var out: u8[16] = [0; 16];
    let words: u32[4] = [a0, b0, c0, d0];
    for w in 4 {
        out[w * 4] = (words[w] & 0xFF) as u8;
        out[w * 4 + 1] = ((words[w] >> 8) & 0xFF) as u8;
        out[w * 4 + 2] = ((words[w] >> 16) & 0xFF) as u8;
        out[w * 4 + 3] = ((words[w] >> 24) & 0xFF) as u8;
    }
    return out;
}

// Genuine vanilla Minecraft offline UUID v3: MD5("OfflinePlayer:" + username) with RFC 4122 v3/variant bits.
fn offline_uuid(username: const u8[:]) -> u8[16] {
    var seed: u8[>..] = [];
    seed.append("OfflinePlayer:");
    seed.append(username);
    var d = md5(seed);
    d[6] = (d[6] & 0x0F) | 0x30;
    d[8] = (d[8] & 0x3F) | 0x80;
    return d;
}

fn format_uuid(u: const u8[16], out: u8[>..]&) {
    let hex = "0123456789abcdef";
    for i in 16 {
        if i == 4 || i == 6 || i == 8 || i == 10 {
            out.push('-');
        }
        out.push(hex[(u[i] >> 4) & 0x0F]);
        out.push(hex[u[i] & 0x0F]);
    }
}

// --- Player Lifecycle & Queries ---

fn spawn_player(mgr: Manager&, username: const u8[:], ed: version::Edition, x: f64, y: f64, z: f64, gamemode: i32) -> i64 {
    let eid = mgr.next_entity_id;
    mgr.next_entity_id++;
    var p = Player {
        entity_id: eid,
        uuid:      offline_uuid(username),
        edition:   ed,
        x:         x,
        y:         y,
        z:         z,
        gamemode:  gamemode,
    };
    copy_name(p.username, username);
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

fn find_by_entity_id(mgr: Manager&, entity_id: i32) -> i64 {
    for i in mgr.players.len {
        if mgr.players[i].online && mgr.players[i].entity_id == entity_id {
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

// --- Inventory & Armor Helpers ---

fn held_item(p: Player&) -> item::ItemStack {
    let slot = if p.selected_slot < 9 { p.selected_slot as i64 } else { 0 };
    return p.inventory[slot];
}

fn offhand_item(p: Player&) -> item::ItemStack {
    if !item::is_empty(p.inventory[SLOT_OFFHAND]) {
        return p.inventory[SLOT_OFFHAND];
    }
    return p.inventory[SLOT_OFFHAND_LEGACY];
}

fn is_gold_armor_item(item_id: u16) -> bool {
    let pr = item::props(item_id);
    if pr.name != "minecraft:air" {
        return starts_with(pr.name, "minecraft:golden_")
            && (ends_with(pr.name, "_helmet") || ends_with(pr.name, "_chestplate")
                || ends_with(pr.name, "_leggings") || ends_with(pr.name, "_boots"));
    }
    // Fallback to canonical Java 26.3 golden armor IDs only when item.goose has not registered the ID.
    return item_id == ITEM_GOLD_HELMET || item_id == ITEM_GOLD_CHESTPLATE
        || item_id == ITEM_GOLD_LEGGINGS || item_id == ITEM_GOLD_BOOTS;
}

// Returns true if the player has at least one piece of gold armor equipped (Piglin neutrality).
fn wearing_gold(p: Player&) -> bool {
    for slot in SLOT_BOOTS..SLOT_HELMET + 1 {
        let st = p.inventory[slot];
        if !item::is_empty(st) && is_gold_armor_item(st.item_id) {
            return true;
        }
    }
    return false;
}

// Returns (armor_points, armor_toughness) for an armor item.
// Decides strictly from item::props when the ID is registered, falling back to canonical 26.3
// golden armor IDs only when item.goose reports "minecraft:air".
fn armor_piece_stats(item_id: u16) -> f64, f64 {
    let pr = item::props(item_id);
    if pr.name != "minecraft:air" {
        return pr.armor_points, pr.armor_toughness;
    }
    if item_id == ITEM_GOLD_HELMET { return 2.0, 0.0; }
    if item_id == ITEM_GOLD_CHESTPLATE { return 5.0, 0.0; }
    if item_id == ITEM_GOLD_LEGGINGS { return 3.0, 0.0; }
    if item_id == ITEM_GOLD_BOOTS { return 1.0, 0.0; }
    return 0.0, 0.0;
}

fn armor_totals(p: Player&) -> f64, f64 {
    var pts:   f64 = 0.0;
    var tough: f64 = 0.0;
    for slot in SLOT_BOOTS..SLOT_HELMET + 1 {
        let st = p.inventory[slot];
        if !item::is_empty(st) {
            let ap, at = armor_piece_stats(st.item_id);
            pts += ap;
            tough += at;
        }
    }
    return pts, tough;
}

fn armor_defense(p: Player&) -> f64 {
    let pts, _ = armor_totals(p);
    return pts;
}

fn armor_toughness(p: Player&) -> f64 {
    let _, tough = armor_totals(p);
    return tough;
}

// --- 20 Vanilla Status Effects ---

fn effect_id_by_name(name: const u8[:]) -> u8 {
    if name == "speed" || name == "minecraft:speed" { return EFFECT_SPEED; }
    if name == "slowness" || name == "minecraft:slowness" { return EFFECT_SLOWNESS; }
    if name == "haste" || name == "minecraft:haste" { return EFFECT_HASTE; }
    if name == "mining_fatigue" || name == "minecraft:mining_fatigue" { return EFFECT_MINING_FATIGUE; }
    if name == "strength" || name == "minecraft:strength" { return EFFECT_STRENGTH; }
    if name == "instant_health" || name == "minecraft:instant_health" { return EFFECT_INSTANT_HEALTH; }
    if name == "instant_damage" || name == "minecraft:instant_damage" { return EFFECT_INSTANT_DAMAGE; }
    if name == "jump_boost" || name == "minecraft:jump_boost" { return EFFECT_JUMP_BOOST; }
    if name == "nausea" || name == "minecraft:nausea" { return EFFECT_NAUSEA; }
    if name == "regen" || name == "regeneration" || name == "minecraft:regeneration" { return EFFECT_REGEN; }
    if name == "resistance" || name == "minecraft:resistance" { return EFFECT_RESISTANCE; }
    if name == "fire_resistance" || name == "minecraft:fire_resistance" { return EFFECT_FIRE_RESISTANCE; }
    if name == "water_breathing" || name == "minecraft:water_breathing" { return EFFECT_WATER_BREATHING; }
    if name == "invisibility" || name == "minecraft:invisibility" { return EFFECT_INVISIBILITY; }
    if name == "blindness" || name == "minecraft:blindness" { return EFFECT_BLINDNESS; }
    if name == "night_vision" || name == "minecraft:night_vision" { return EFFECT_NIGHT_VISION; }
    if name == "hunger" || name == "minecraft:hunger" { return EFFECT_HUNGER; }
    if name == "weakness" || name == "minecraft:weakness" { return EFFECT_WEAKNESS; }
    if name == "poison" || name == "minecraft:poison" { return EFFECT_POISON; }
    if name == "wither" || name == "minecraft:wither" { return EFFECT_WITHER; }
    return EFFECT_NONE;
}

fn effect_name_by_id(effect_id: u8) -> const u8[:] {
    return match effect_id {
        EFFECT_SPEED => "speed",
        EFFECT_SLOWNESS => "slowness",
        EFFECT_HASTE => "haste",
        EFFECT_MINING_FATIGUE => "mining_fatigue",
        EFFECT_STRENGTH => "strength",
        EFFECT_INSTANT_HEALTH => "instant_health",
        EFFECT_INSTANT_DAMAGE => "instant_damage",
        EFFECT_JUMP_BOOST => "jump_boost",
        EFFECT_NAUSEA => "nausea",
        EFFECT_REGEN => "regeneration",
        EFFECT_RESISTANCE => "resistance",
        EFFECT_FIRE_RESISTANCE => "fire_resistance",
        EFFECT_WATER_BREATHING => "water_breathing",
        EFFECT_INVISIBILITY => "invisibility",
        EFFECT_BLINDNESS => "blindness",
        EFFECT_NIGHT_VISION => "night_vision",
        EFFECT_HUNGER => "hunger",
        EFFECT_WEAKNESS => "weakness",
        EFFECT_POISON => "poison",
        EFFECT_WITHER => "wither",
        _ => "",
    };
}

fn has_effect(p: Player&, effect_id: u8) -> bool {
    for eff in p.effects {
        if eff.effect_id == effect_id && eff.duration_ticks > 0 {
            return true;
        }
    }
    return false;
}

// Returns 0-based amplifier if active, or -1 if absent.
fn effect_amplifier(p: Player&, effect_id: u8) -> i32 {
    for eff in p.effects {
        if eff.effect_id == effect_id && eff.duration_ticks > 0 {
            return eff.amplifier;
        }
    }
    return -1;
}

fn resistance_level(p: Player&) -> i32 {
    let amp = effect_amplifier(p, EFFECT_RESISTANCE);
    return if amp >= 0 { amp + 1 } else { 0 };
}

fn jump_boost_level(p: Player&) -> i32 {
    let amp = effect_amplifier(p, EFFECT_JUMP_BOOST);
    return if amp >= 0 { amp + 1 } else { 0 };
}

fn movement_speed_multiplier(p: Player&) -> f64 {
    var mult: f64 = 1.0;
    let spd = effect_amplifier(p, EFFECT_SPEED);
    if spd >= 0 { mult *= 1.0 + 0.2 * (spd + 1); }
    let slow = effect_amplifier(p, EFFECT_SLOWNESS);
    if slow >= 0 {
        let s = 1.0 - 0.15 * (slow + 1);
        mult *= if s > 0.0 { s } else { 0.0 };
    }
    return mult;
}

fn mining_speed_multiplier(p: Player&) -> f64 {
    var mult: f64 = 1.0;
    let haste = effect_amplifier(p, EFFECT_HASTE);
    if haste >= 0 { mult *= 1.0 + 0.2 * (haste + 1); }
    let fatigue = effect_amplifier(p, EFFECT_MINING_FATIGUE);
    if fatigue >= 0 {
        if fatigue == 0 { mult *= 0.3; }
        else if fatigue == 1 { mult *= 0.09; }
        else if fatigue == 2 { mult *= 0.0027; }
        else { mult *= 0.00081; }
    }
    return mult;
}

fn melee_damage_modifier(p: Player&) -> f64 {
    var delta: f64 = 0.0;
    let str_amp = effect_amplifier(p, EFFECT_STRENGTH);
    if str_amp >= 0 { delta += 3.0 * (str_amp + 1); }
    let wk_amp = effect_amplifier(p, EFFECT_WEAKNESS);
    if wk_amp >= 0 { delta -= 4.0 * (wk_amp + 1); }
    return delta;
}

fn remove_effect(p: Player&, effect_id: u8) -> bool {
    var found = false;
    var write_idx: i64 = 0;
    for i in p.effects.len {
        if p.effects[i].effect_id == effect_id {
            found = true;
            continue;
        }
        if write_idx != i {
            p.effects[write_idx] = p.effects[i];
        }
        write_idx++;
    }
    while p.effects.len > write_idx {
        let _ = p.effects.pop();
    }
    return found;
}

fn compact_expired_effects(p: Player&) {
    var write_idx: i64 = 0;
    for i in p.effects.len {
        if p.effects[i].duration_ticks > 0 && p.effects[i].effect_id != EFFECT_NONE {
            if write_idx != i {
                p.effects[write_idx] = p.effects[i];
            }
            write_idx++;
        }
    }
    while p.effects.len > write_idx {
        let _ = p.effects.pop();
    }
}

fn record_damage_cause(p: Player&, cause: const u8[:], attacker: const u8[:]) {
    if p.alive && p.health > 0.0 {
        copy_cause(p.last_damage_cause, cause);
        copy_name(p.last_attacker, attacker);
    }
}

// Formats a vanilla Minecraft death message matching internal/player/manager.go FormatDeathMessage.
fn format_death_message(username: const u8[:], cause: const u8[:], attacker: const u8[:], out: u8[>..]&) {
    let uname = if username.len > 0 { username } else { "Player" };
    if cause == "player" || cause == "mob" {
        if attacker.len > 0 { format(out, uname, " was slain by ", attacker); }
        else { format(out, uname, " was slain"); }
        return;
    }
    if cause == "projectile" {
        if attacker.len > 0 { format(out, uname, " was shot by ", attacker); }
        else { format(out, uname, " was shot"); }
        return;
    }
    if cause == "explosion" {
        if attacker.len > 0 { format(out, uname, " was blown up by ", attacker); }
        else { format(out, uname, " blew up"); }
        return;
    }
    if cause == "fall" { format(out, uname, " hit the ground too hard"); return; }
    if cause == "drown" { format(out, uname, " drowned"); return; }
    if cause == "lava" { format(out, uname, " tried to swim in lava"); return; }
    if cause == "fire" { format(out, uname, " burned to death"); return; }
    if cause == "starve" { format(out, uname, " starved to death"); return; }
    if cause == "wither" { format(out, uname, " withered away"); return; }
    if cause == "magic" {
        if attacker.len > 0 { format(out, uname, " was killed by ", attacker, " using magic"); }
        else { format(out, uname, " was killed by magic"); }
        return;
    }
    if cause == "void" { format(out, uname, " fell out of the world"); return; }
    if attacker.len > 0 {
        format(out, uname, " was slain by ", attacker);
    } else {
        format(out, uname, " died");
    }
}

fn finalize_player_death(p: Player&) {
    p.health = 0.0;
    p.alive = false;
    p.on_fire = false;
    p.fire_ticks = 0;
    p.lava_tick_cooldown = 0;
    p.void_tick_cooldown = 0;
    p.sprinting = false;
    p.swimming = false;
    p.sneaking = false;
    p.fall_distance = 0.0;
    p.last_fall_distance = 0.0;
    p.last_airborne_ns = 0;
    var msg: u8[>..] = [];
    format_death_message(p.username, p.last_damage_cause, p.last_attacker, msg);
    copy_death_msg(p.pending_death_msg, msg);
    p.last_damage_cause.clear();
    p.last_attacker.clear();
}

fn apply_effect(p: Player&, effect_id: u8, amplifier: u8, duration_ticks: i32) -> bool {
    if effect_id == EFFECT_NONE || effect_id > EFFECT_WITHER { return false; }

    // Instant Health / Instant Damage resolve immediately and do not enter the effect bag.
    if effect_id == EFFECT_INSTANT_HEALTH {
        if !p.alive || p.health <= 0.0 { return false; }
        let shift = if amplifier > 4 { 4 } else { amplifier as i32 };
        let heal = (4 << shift) as f32;
        p.health += heal;
        if p.health > p.max_health { p.health = p.max_health; }
        return true;
    }
    if effect_id == EFFECT_INSTANT_DAMAGE {
        if !p.alive || p.gamemode == 1 || p.gamemode == 3 { return false; }
        let shift = if amplifier > 4 { 4 } else { amplifier as i32 };
        var dmg = (6 << shift) as f64;
        dmg = combat::after_resistance(dmg, resistance_level(p));
        if dmg > 0.0 {
            record_damage_cause(p, "magic", "");
            p.health -= dmg as f32;
            if p.health <= 0.0 { finalize_player_death(p); }
        }
        return true;
    }

    if duration_ticks <= 0 { return false; }
    for &eff in p.effects {
        if eff.effect_id == effect_id {
            eff.amplifier = amplifier;
            eff.duration_ticks = duration_ticks;
            return true;
        }
    }
    for &eff in p.effects {
        if eff.duration_ticks <= 0 {
            eff.effect_id = effect_id;
            eff.amplifier = amplifier;
            eff.duration_ticks = duration_ticks;
            return true;
        }
    }
    if p.effects.len < MAX_ACTIVE_EFFECTS {
        p.effects.push(StatusEffect {
            effect_id:      effect_id,
            amplifier:      amplifier,
            duration_ticks: duration_ticks,
        });
        return true;
    }
    return false;
}

fn clear_effects(p: Player&) {
    p.effects.clear();
}

// --- Inventory Operations ---

fn give_item(p: Player&, stack: item::ItemStack) -> bool {
    if item::is_empty(stack) { return false; }
    let max_st = item::props(stack.item_id).max_stack;
    var rem: i32 = stack.count;
    // Pass 1: merge into existing stacks
    for i in MAIN_INVENTORY_SIZE {
        if p.inventory[i].item_id == stack.item_id && p.inventory[i].count < max_st {
            let space = (max_st as i32) - p.inventory[i].count;
            let add = if rem < space { rem } else { space };
            p.inventory[i].count = (p.inventory[i].count + add) as u8;
            rem -= add;
            if rem <= 0 { return true; }
        }
    }
    // Pass 2: empty slots
    for i in MAIN_INVENTORY_SIZE {
        if item::is_empty(p.inventory[i]) {
            let add = if rem < max_st { rem } else { max_st as i32 };
            p.inventory[i] = item::ItemStack { item_id: stack.item_id, count: add as u8, durability: stack.durability };
            rem -= add;
            if rem <= 0 { return true; }
        }
    }
    return rem < stack.count;
}

// --- Damage, Fall, Crit & Environment ---

fn apply_damage(p: Player&, raw_damage: f64, is_crit: bool, bypass_armor: bool) -> f64 {
    if !p.alive || p.gamemode == 1 || p.gamemode == 3 { return 0.0; }
    if p.invuln_ticks > 0 { return 0.0; }

    var dmg = raw_damage;
    if !bypass_armor {
        let pts, tough = armor_totals(p);
        let res = resistance_level(p);
        dmg = combat::resolve_damage(raw_damage, is_crit, pts, tough, res);
    } else {
        dmg = combat::after_resistance(raw_damage, resistance_level(p));
    }
    if dmg <= 0.0 { return 0.0; }

    p.health -= dmg as f32;
    p.invuln_ticks = combat::INVULN_TICKS;
    if p.gamemode == 0 {
        hunger::add_exhaustion(p.hunger_state, 0.1);
    }
    if p.health <= 0.0 {
        finalize_player_death(p);
    }
    return dmg;
}

// Direct damage helper for periodic environmental/status ticks that bypass armor and I-frames
// (matching Go Manager.applyDamage).
fn apply_env_damage(p: Player&, amount: f32, cause: const u8[:], allow_creative: bool) -> bool {
    if !p.alive || p.health <= 0.0 || amount <= 0.0 { return false; }
    if !allow_creative && (p.gamemode == 1 || p.gamemode == 3) { return false; }
    if p.gamemode == 3 { return false; }
    record_damage_cause(p, cause, "");
    p.health -= amount;
    if p.gamemode == 0 {
        hunger::add_exhaustion(p.hunger_state, 0.1);
    }
    if p.health <= 0.0 {
        finalize_player_death(p);
        return true;
    }
    return false;
}

// Water footprint helpers (1:1 with internal/player/state.go).
fn is_water_at_offset(w: world::World&, x: f64, y: f64, z: f64, y_offset: f64) -> bool {
    let ox: f64[5] = [0.0, -0.29, -0.29, 0.29, 0.29];
    let oz: f64[5] = [0.0, -0.29, 0.29, -0.29, 0.29];
    let by = floor(y + y_offset) as i32;
    for i in 5 {
        let bx = floor(x + ox[i]) as i32;
        let bz = floor(z + oz[i]) as i32;
        if world::get_block(w, bx, by, bz) == blocks::WATER {
            return true;
        }
    }
    return false;
}

fn is_player_in_water(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    let yos: f64[4] = [0.0, 0.4, 1.2, 1.62];
    for i in 4 {
        if is_water_at_offset(w, x, y, z, yos[i]) {
            return true;
        }
    }
    return false;
}

fn can_start_swimming(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return is_water_at_offset(w, x, y, z, 0.4) && is_water_at_offset(w, x, y, z, 1.62);
}

fn can_keep_swimming(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return is_water_at_offset(w, x, y, z, 0.4);
}

fn resolve_swim_state(w: world::World&, x: f64, y: f64, z: f64, sprinting: bool, currently_swimming: bool) -> bool {
    if !sprinting { return false; }
    if currently_swimming { return can_keep_swimming(w, x, y, z); }
    return can_start_swimming(w, x, y, z);
}

fn is_crit_blocking_block(id: u16) -> bool {
    if id == blocks::WATER || id == blocks::LAVA { return true; }
    let name = blocks::props(id).name;
    return name == "minecraft:lava"
        || name == "minecraft:ladder"
        || name == "minecraft:vine"
        || name == "minecraft:scaffolding"
        || name == "minecraft:cobweb"
        || name == "minecraft:powder_snow"
        || name == "minecraft:sweet_berry_bush"
        || name == "minecraft:weeping_vines"
        || name == "minecraft:weeping_vines_plant"
        || name == "minecraft:twisting_vines"
        || name == "minecraft:twisting_vines_plant"
        || name == "minecraft:cave_vines"
        || name == "minecraft:cave_vines_plant";
}

// Vanilla 1.20+ critical hit check with 150ms landing grace window, blindness, water, and climbable checks.
fn can_crit_at_ns(p: Player&, w: world::World&, now_ns: i64) -> bool {
    if !p.alive || p.health <= 0.0 || p.sprinting || p.swimming || p.flying || p.gamemode == 1 || p.gamemode == 3 {
        return false;
    }
    if has_effect(p, EFFECT_BLINDNESS) {
        return false;
    }
    let airborne_crit = !p.on_ground && p.fall_distance >= MIN_CRIT_FALL_DISTANCE;
    let recent_landing_crit = p.on_ground
        && p.last_airborne_ns > 0
        && now_ns >= p.last_airborne_ns
        && (now_ns - p.last_airborne_ns) <= CRIT_GRACE_NS
        && p.last_fall_distance >= MIN_CRIT_FALL_DISTANCE;
    if !airborne_crit && !recent_landing_crit {
        return false;
    }
    if is_player_in_water(w, p.x, p.y, p.z) {
        return false;
    }
    let feet = world::get_block(w, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32);
    if is_crit_blocking_block(feet) {
        return false;
    }
    return true;
}

fn can_crit(p: Player&, w: world::World&) -> bool {
    return can_crit_at_ns(p, w, clock_ns());
}

fn consume_crit_at_ns(p: Player&, w: world::World&, now_ns: i64) -> bool {
    if !can_crit_at_ns(p, w, now_ns) { return false; }
    p.fall_distance = 0.0;
    p.last_fall_distance = 0.0;
    p.last_airborne_ns = 0;
    return true;
}

fn consume_crit(p: Player&, w: world::World&) -> bool {
    return consume_crit_at_ns(p, w, clock_ns());
}

fn update_movement_at_ns(p: Player&, nx: f64, ny: f64, nz: f64, on_ground: bool, now_ns: i64) -> f64 {
    let dy = ny - p.y;
    let prev_on_ground = p.on_ground;
    var fall_dmg: f64 = 0.0;

    if p.swimming || p.flying {
        p.fall_distance = 0.0;
        p.last_fall_distance = 0.0;
        p.last_airborne_ns = 0;
    } else if !on_ground {
        if dy > 0.01 {
            p.fall_distance = 0.0;
            p.last_fall_distance = 0.0;
            p.last_airborne_ns = 0;
        } else if dy < -0.001 {
            p.fall_distance += -dy;
            if p.fall_distance >= MIN_CRIT_FALL_DISTANCE {
                p.last_fall_distance = p.fall_distance;
                p.last_airborne_ns = now_ns;
            }
        }
    } else {
        if !prev_on_ground && p.fall_distance >= MIN_CRIT_FALL_DISTANCE {
            p.last_fall_distance = p.fall_distance;
            p.last_airborne_ns = now_ns;
        } else if prev_on_ground && p.last_airborne_ns > 0 && (now_ns - p.last_airborne_ns) > CRIT_GRACE_NS {
            p.last_fall_distance = 0.0;
            p.last_airborne_ns = 0;
        }
        let eff_fall = p.fall_distance - jump_boost_level(p);
        if eff_fall > 3.0 && p.gamemode == 0 {
            record_damage_cause(p, "fall", "");
            let raw = combat::fall_damage(eff_fall, 0);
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

fn update_movement(p: Player&, nx: f64, ny: f64, nz: f64, on_ground: bool) -> f64 {
    return update_movement_at_ns(p, nx, ny, nz, on_ground, clock_ns());
}

fn respawn(p: Player&, sx: f64, sy: f64, sz: f64) {
    clear_effects(p);
    p.x = sx;
    p.y = sy;
    p.z = sz;
    p.health = p.max_health;
    p.alive = true;
    p.on_ground = true;
    p.sneaking = false;
    p.sprinting = false;
    p.swimming = false;
    p.on_fire = false;
    p.breathing = true;
    p.air_supply = MAX_AIR_SUPPLY;
    p.fire_ticks = 0;
    p.lava_tick_cooldown = 0;
    p.void_tick_cooldown = 0;
    p.fall_distance = 0.0;
    p.last_fall_distance = 0.0;
    p.last_airborne_ns = 0;
    p.invuln_ticks = 20;
    p.hunger_state = hunger::HungerState {};
    p.last_damage_cause.clear();
    p.last_attacker.clear();
    p.pending_death_msg.clear();
}

// Per-player environment tick: swimming AABB, air supply/drowning, fire/lava, and void damage.
// Mirrors internal/player/effects.go TickEnvironment + vanilla void damage.
fn tick_player_environment(p: Player&, w: world::World&) -> EnvTickOutcome {
    var out = EnvTickOutcome {};
    if !p.online || !p.alive || p.health <= 0.0 { return out; }

    // 0. Void damage (below y = -64, 4 HP every 10 ticks; even affects survival/adventure/creative except spectator).
    if p.y < VOID_DAMAGE_Y && p.gamemode != 3 {
        if p.void_tick_cooldown <= 0 {
            out.damage += 4.0;
            p.void_tick_cooldown = 10;
            out.died = apply_env_damage(p, 4.0, "void", true);
            out.meta_changed = true;
            if out.died { return out; }
        } else {
            p.void_tick_cooldown--;
        }
    } else {
        p.void_tick_cooldown = 0;
    }

    // Creative / Spectator do not drown or burn.
    if p.gamemode == 1 || p.gamemode == 3 {
        if p.air_supply != MAX_AIR_SUPPLY || !p.breathing || p.on_fire || p.fire_ticks != 0 {
            p.air_supply = MAX_AIR_SUPPLY;
            p.breathing = true;
            p.on_fire = false;
            p.fire_ticks = 0;
            p.lava_tick_cooldown = 0;
            out.meta_changed = true;
        }
        let want_swim = resolve_swim_state(w, p.x, p.y, p.z, p.sprinting, p.swimming);
        if p.swimming != want_swim {
            p.swimming = want_swim;
            out.meta_changed = true;
        }
        return out;
    }

    if p.air_supply == 0 && p.breathing {
        p.air_supply = MAX_AIR_SUPPLY;
    }

    let bx = floor(p.x) as i32;
    let bz = floor(p.z) as i32;
    let feet_y = floor(p.y) as i32;
    let body_y = floor(p.y + 0.4) as i32;
    let eye_offset = if p.swimming { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    let eye_y = floor(p.y + eye_offset) as i32;

    let feet_id = world::get_block(w, bx, feet_y, bz);
    let body_id = world::get_block(w, bx, body_y, bz);
    let eye_id = world::get_block(w, bx, eye_y, bz);

    let in_water = feet_id == blocks::WATER || body_id == blocks::WATER || is_player_in_water(w, p.x, p.y, p.z);
    let eye_in_water = eye_id == blocks::WATER;
    let in_lava = feet_id == blocks::LAVA || body_id == blocks::LAVA || eye_id == blocks::LAVA;

    if in_water {
        p.fall_distance = 0.0;
    }

    // 1. Water swimming state transition
    let want_swim = resolve_swim_state(w, p.x, p.y, p.z, p.sprinting, p.swimming);
    if p.swimming != want_swim {
        p.swimming = want_swim;
        out.meta_changed = true;
    }

    var dmg:   f32      = 0.0;
    var cause: u8[..24] = "";

    // 2. Underwater air supply & drowning
    if eye_in_water && !has_effect(p, EFFECT_WATER_BREATHING) {
        if p.breathing {
            p.breathing = false;
            out.meta_changed = true;
        }
        p.air_supply--;
        if p.air_supply <= -20 {
            p.air_supply = 0;
            dmg += 2.0;
            copy_cause(cause, "drown");
            out.meta_changed = true;
        } else if p.air_supply >= 0 && (p.air_supply % 10) == 0 {
            out.meta_changed = true;
        }
    } else {
        if !p.breathing {
            p.breathing = true;
            out.meta_changed = true;
        }
        if p.air_supply < MAX_AIR_SUPPLY {
            p.air_supply += 4;
            if p.air_supply >= MAX_AIR_SUPPLY {
                p.air_supply = MAX_AIR_SUPPLY;
                out.meta_changed = true;
            } else if (p.air_supply % 12) == 0 {
                out.meta_changed = true;
            }
        }
    }

    // 3. Water extinguishes fire immediately
    if in_water || eye_in_water {
        if p.fire_ticks > 0 || p.on_fire {
            p.fire_ticks = 0;
            p.on_fire = false;
            out.meta_changed = true;
        }
    }

    // 4. Lava contact damage & fire ignition (4 HP per 10 ticks + 15s fire)
    let has_fire_res = has_effect(p, EFFECT_FIRE_RESISTANCE);
    if in_lava {
        if !has_fire_res {
            p.fire_ticks = 300;
            if !p.on_fire {
                p.on_fire = true;
                out.meta_changed = true;
            }
            if p.lava_tick_cooldown <= 0 {
                dmg += 4.0;
                copy_cause(cause, "lava");
                p.lava_tick_cooldown = 10;
            } else {
                p.lava_tick_cooldown--;
            }
        }
    } else {
        p.lava_tick_cooldown = 0;
    }

    // 5. Residual fire ticks (1 HP every 20 ticks outside lava)
    if p.fire_ticks > 0 {
        p.fire_ticks--;
        if !in_lava && (p.fire_ticks % 20) == 0 && !has_fire_res {
            dmg += 1.0;
            if cause.len == 0 { copy_cause(cause, "fire"); }
        }
        if p.fire_ticks == 0 && p.on_fire {
            p.on_fire = false;
            out.meta_changed = true;
        }
    }

    if dmg > 0.0 {
        let res_dmg = combat::after_resistance(dmg, resistance_level(p)) as f32;
        if res_dmg > 0.0 {
            out.damage += res_dmg;
            out.died = apply_env_damage(p, res_dmg, cause, false);
        }
    }
    return out;
}

fn tick_environment(mgr: Manager&, w: world::World&) -> i32 {
    var affected: i32 = 0;
    for &p in mgr.players {
        let res = tick_player_environment(p, w);
        if res.meta_changed || res.damage > 0.0 || res.died {
            affected++;
        }
    }
    return affected;
}

fn tick_all(mgr: Manager&, difficulty: i32) {
    for &p in mgr.players {
        if !p.online || !p.alive { continue; }
        if p.invuln_ticks > 0 { p.invuln_ticks--; }

        var any_expired = false;
        for &eff in p.effects {
            if eff.duration_ticks <= 0 {
                any_expired = true;
                continue;
            }
            let shift = if eff.amplifier > 5 { 5 } else { eff.amplifier as i32 };
            if eff.effect_id == EFFECT_REGEN {
                var iv = 50 >> shift;
                if iv < 1 { iv = 1; }
                if eff.duration_ticks % iv == 0 && p.health < p.max_health {
                    p.health += 1.0;
                    if p.health > p.max_health { p.health = p.max_health; }
                }
            } else if eff.effect_id == EFFECT_POISON {
                var iv = 25 >> shift;
                if iv < 1 { iv = 1; }
                if eff.duration_ticks % iv == 0 && p.health > 1.0 {
                    p.health -= 1.0;
                    if p.health < 1.0 { p.health = 1.0; }
                }
            } else if eff.effect_id == EFFECT_WITHER {
                var iv = 40 >> shift;
                if iv < 1 { iv = 1; }
                if eff.duration_ticks % iv == 0 && p.gamemode != 1 && p.gamemode != 3 {
                    let _ = apply_env_damage(p, 1.0, "wither", false);
                }
            } else if eff.effect_id == EFFECT_HUNGER {
                if p.gamemode == 0 {
                    let lvl = (eff.amplifier as i32) + 1;
                    hunger::add_exhaustion(p.hunger_state, 0.005 * lvl);
                }
            }
            eff.duration_ticks--;
            if eff.duration_ticks <= 0 { any_expired = true; }
            if !p.alive { break; }
        }
        if any_expired {
            compact_expired_effects(p);
        }

        if p.alive && p.gamemode == 0 {
            if p.sprinting && p.hunger_state.food <= 6 {
                p.sprinting = false;
                p.swimming = false;
            }
            let hres = hunger::tick(p.hunger_state, p.health, p.max_health, difficulty);
            if hres.health_delta != 0.0 {
                if hres.health_delta < 0.0 {
                    record_damage_cause(p, "starve", "");
                }
                p.health += hres.health_delta;
                if p.health > p.max_health { p.health = p.max_health; }
                if p.health <= 0.0 {
                    finalize_player_death(p);
                }
            }
        }
    }
}
