// Atomic per-player JSON persistence using Goose stdlib `json` with exact float precision,
// full 46-slot inventory, XP, hunger/exhaustion, active status effects, and corrupt-file quarantine.
// 1:1 schema compatibility with LivingWorld worlds/playerdata/<uuid>.json (internal/player/persistence.go).
//
// Invariants:
// - Always serializes all `INVENTORY_SIZE` (46) slots in order and omits default-valued optional
//   fields to keep clean saves byte-compatible with the LivingWorld schema.
// - Persists via atomic write-and-rename and quarantines malformed JSON rather than truncating.
namespace player_persistence;

import std;
import math;
import os;
import json;
import core.logging;
import gameplay.item;
import gameplay.combat;
import gameplay.experience;
import entity.player;

const PLAYER_DATA_VERSION_26_3: i64 = 5023;
const PLAYER_MIN_DATA_VERSION:  i64 = 1451; // Java 1.13 "The Flattening"
const PLPERS_MAX_JSON_BYTES:    i64 = 1048576;
const PLPERS_MAX_ARRAY_ELEMS:   i64 = 256;

// Writes exact LivingWorld PersistedPlayer JSON schema:
// {"X":..,"Y":..,"Z":..,"Yaw":..,"Pitch":..,"Health":..,"Food":..,"Saturation":..,"Creative":..,
//  "Inventory":{"Items":[{"ID":..,"Count":..,"Meta":..,"NBT":null} x 46],"HeldSlot":..,"WindowID":0},
//  "xp_level":..,"xp_progress":..,"gamemode":..}
fn safe_num(v: f64, fallback: f64) -> f64 {
    return if is_finite(v) { v } else { fallback };
}

fn write_player_json(p: player::Player&, out: u8[>..]&) {
    out.push('{');
    json::format_key(out, "X"); json::format_number(out, safe_num(p.x, 0.0)); out.push(',');
    json::format_key(out, "Y"); json::format_number(out, safe_num(p.y, 64.0)); out.push(',');
    json::format_key(out, "Z"); json::format_number(out, safe_num(p.z, 0.0)); out.push(',');
    json::format_key(out, "Yaw"); json::format_number(out, safe_num(p.yaw, 0.0)); out.push(',');
    json::format_key(out, "Pitch"); json::format_number(out, safe_num(p.pitch, 0.0)); out.push(',');
    json::format_key(out, "Health"); json::format_number(out, safe_num(p.health, 0.0)); out.push(',');
    json::format_key(out, "Food"); json::format_int(out, p.hunger_state.food); out.push(',');
    json::format_key(out, "Saturation"); json::format_number(out, safe_num(p.hunger_state.saturation, 0.0)); out.push(',');
    json::format_key(out, "Creative"); json::format_bool(out, p.gamemode == 1); out.push(',');

    // Full 46-slot LivingWorld Inventory object
    json::format_key(out, "Inventory");
    out.append("{\"Items\":[");
    for i in player::INVENTORY_SIZE {
        if i > 0 { out.push(','); }
        let st = p.inventory[i];
        out.append("{\"ID\":");
        json::format_int(out, st.item_id);
        out.append(",\"Count\":");
        json::format_int(out, st.count);
        out.append(",\"Meta\":");
        json::format_int(out, st.durability);
        if !item::is_empty(st) && st.potion_id >= 0 {
            out.append(",\"PotionID\":");
            json::format_int(out, st.potion_id);
        }
        out.append(",\"NBT\":null}");
    }
    out.append("],\"HeldSlot\":");
    json::format_int(out, p.selected_slot);
    out.append(",\"WindowID\":0}");

    var has_ender = false;
    for i in player::ENDER_CHEST_SLOTS {
        if !item::is_empty(p.ender_chest[i]) {
            has_ender = true;
            break;
        }
    }
    if has_ender {
        out.push(',');
        json::format_key(out, "EnderItems");
        out.push('[');
        var first_ender = true;
        for i in player::ENDER_CHEST_SLOTS {
            let st = p.ender_chest[i];
            if item::is_empty(st) { continue; }
            if !first_ender { out.push(','); }
            first_ender = false;
            out.append("{\"Slot\":");
            json::format_int(out, i);
            out.append(",\"ID\":");
            json::format_int(out, st.item_id);
            out.append(",\"Count\":");
            json::format_int(out, st.count);
            out.append(",\"Meta\":");
            json::format_int(out, st.durability);
            if st.potion_id >= 0 {
                out.append(",\"PotionID\":");
                json::format_int(out, st.potion_id);
            }
            out.append(",\"NBT\":null}");
        }
        out.push(']');
    }

    // Phase 3 omitempty fields matching LivingWorld internal/player/persistence.go
    if p.xp_state.level != 0 {
        out.push(',');
        json::format_key(out, "xp_level");
        json::format_int(out, p.xp_state.level);
    }
    if p.xp_state.progress > 0.0 && is_finite(p.xp_state.progress) {
        out.push(',');
        json::format_key(out, "xp_progress");
        json::format_number(out, p.xp_state.progress);
    }
    // Always persist gamemode (including 0 = Survival) so servers with non-zero default_gamemode
    // never overwrite a player's saved Survival mode on reconnect.
    out.push(',');
    json::format_key(out, "gamemode");
    json::format_int(out, p.gamemode);

    if p.previous_gamemode >= 0 {
        out.push(',');
        json::format_key(out, "previous_gamemode");
        json::format_int(out, p.previous_gamemode);
    }
    if p.has_last_death {
        out.push(',');
        json::format_key(out, "last_death_x"); json::format_int(out, p.last_death_pos[0]); out.push(',');
        json::format_key(out, "last_death_y"); json::format_int(out, p.last_death_pos[1]); out.push(',');
        json::format_key(out, "last_death_z"); json::format_int(out, p.last_death_pos[2]);
        if p.last_death_dim != 0 {
            out.push(',');
            json::format_key(out, "last_death_dim"); json::format_int(out, p.last_death_dim);
        }
    }

    // Forward-compatible optional Goose extensions (omitted when default so clean saves match LivingWorld verbatim)
    if p.xp_state.total_xp != 0 {
        out.push(',');
        json::format_key(out, "xp_total");
        json::format_int(out, p.xp_state.total_xp);
    }
    if p.absorption > 0.0 && is_finite(p.absorption) {
        out.push(',');
        json::format_key(out, "absorption");
        json::format_number(out, p.absorption);
    }
    if is_finite(p.max_health) && p.max_health > 0.0 && p.max_health != 20.0 && !player::has_effect(p, player::EFFECT_HEALTH_BOOST) {
        out.push(',');
        json::format_key(out, "max_health");
        json::format_number(out, p.max_health);
    }
    if p.max_absorption > 0.0 && is_finite(p.max_absorption) {
        out.push(',');
        json::format_key(out, "max_absorption");
        json::format_number(out, p.max_absorption);
    }
    if p.air_supply != player::MAX_AIR_SUPPLY {
        out.push(',');
        json::format_key(out, "air_supply");
        json::format_int(out, p.air_supply);
    }
    let default_fire = if combat::is_bedrock_mechanics() {
        player::CLEARED_FIRE_TICKS_BEDROCK
    } else {
        player::CLEARED_FIRE_TICKS_JAVA
    };
    if p.fire_ticks != default_fire {
        out.push(',');
        json::format_key(out, "fire_ticks");
        json::format_int(out, p.fire_ticks);
    }
    if p.hunger_state.exhaustion > 0.0 && is_finite(p.hunger_state.exhaustion) {
        out.push(',');
        json::format_key(out, "exhaustion");
        json::format_number(out, p.hunger_state.exhaustion);
    }
    var has_eff = false;
    for eff in p.effects {
        let is_inst = eff.effect_id == player::EFFECT_INSTANT_HEALTH || eff.effect_id == player::EFFECT_INSTANT_DAMAGE;
        if !is_inst && eff.effect_id != player::EFFECT_NONE && (eff.infinite || eff.duration_ticks > 0) {
            has_eff = true;
            break;
        }
    }
    if has_eff {
        out.push(',');
        json::format_key(out, "effects");
        out.push('[');
        var first_eff = true;
        for eff in p.effects {
            let is_inst = eff.effect_id == player::EFFECT_INSTANT_HEALTH || eff.effect_id == player::EFFECT_INSTANT_DAMAGE;
            if is_inst || eff.effect_id == player::EFFECT_NONE || (!eff.infinite && eff.duration_ticks <= 0) { continue; }
            if !first_eff { out.push(','); }
            first_eff = false;
            out.push('{');
            json::format_key(out, "id"); json::format_int(out, eff.effect_id); out.push(',');
            json::format_key(out, "amplifier"); json::format_int(out, eff.amplifier); out.push(',');
            json::format_key(out, "duration"); json::format_int(out, if eff.infinite { player::EFFECT_DURATION_INFINITE } else { eff.duration_ticks });
            if !eff.show_particles {
                out.push(',');
                json::format_key(out, "show_particles"); json::format_bool(out, false);
            }
            out.push('}');
        }
        out.push(']');
    }

    if p.has_respawn_point && is_finite(p.respawn_x) && is_finite(p.respawn_y) && is_finite(p.respawn_z) {
        out.push(',');
        json::format_key(out, "has_respawn_point"); json::format_bool(out, true); out.push(',');
        json::format_key(out, "respawn_x"); json::format_number(out, p.respawn_x); out.push(',');
        json::format_key(out, "respawn_y"); json::format_number(out, p.respawn_y); out.push(',');
        json::format_key(out, "respawn_z"); json::format_number(out, p.respawn_z);
        if p.respawn_dim != 0 {
            out.push(',');
            json::format_key(out, "respawn_dim"); json::format_int(out, p.respawn_dim);
        }
        if p.respawn_forced {
            out.push(',');
            json::format_key(out, "respawn_forced"); json::format_bool(out, true);
        }
        if is_finite(p.respawn_angle) && p.respawn_angle != 0.0 {
            out.push(',');
            json::format_key(out, "respawn_angle"); json::format_number(out, p.respawn_angle);
        }
    }
    if p.times_slept_in_straw_bed > 0 {
        out.push(',');
        json::format_key(out, "times_slept_in_straw_bed");
        json::format_int(out, p.times_slept_in_straw_bed);
    }
    if p.adv_mask_lo != 0 {
        out.push(',');
        json::format_key(out, "advancements_lo");
        json::format_int(out, p.adv_mask_lo as! i64);
    }
    if p.adv_mask_hi != 0 {
        out.push(',');
        json::format_key(out, "advancements_hi");
        json::format_int(out, p.adv_mask_hi as! i64);
    }
    if p.dim != 0 {
        out.push(',');
        json::format_key(out, "Dimension");
        json::format_int(out, p.dim);
    }

    out.push('}');
}

fn is_safe_player_filename(name: const u8[:]) -> bool {
    if name.len == 0 || name.len > 200 || name == "." || name == ".." { return false; }
    let last = name[name.len - 1];
    if last == '.' || last == ' ' { return false; }
    for i in name.len {
        let b = name[i];
        if b < 32 || b == 127 || b == '/' || b == '\\' || b == ':' { return false; }
        if b == '<' || b == '>' || b == '"' || b == '|' || b == '?' || b == '*' { return false; }
        if b == '.' && i + 1 < name.len && name[i + 1] == '.' { return false; }
    }
    return true;
}

var g_quarantine_seq: u64 = 0;

fn quarantine_player_file(dir: const u8[:], path: const u8[:], filename: const u8[:]) -> bool {
    if dir.len == 0 || path.len == 0 || !is_safe_player_filename(filename) { return false; }
    var qdir: u8[>..] = [];
    format(qdir, dir, "/quarantine");
    if !make_dir(qdir) {
        var msg: u8[>..] = [];
        format(msg, "failed to create player quarantine directory: ", qdir);
        logging::warn("player_persistence", msg);
        return false;
    }
    g_quarantine_seq += 1;
    let seq = g_quarantine_seq;
    let stamp = time_ns();
    var dst: u8[>..] = [];
    format(dst, qdir, "/", stamp, ".", seq, ".", filename, ".bad");
    if !rename_file(path, dst) {
        var msg: u8[>..] = [];
        format(msg, "failed to quarantine corrupt player file ", path, " -> ", dst);
        logging::warn("player_persistence", msg);
        return false;
    }
    return true;
}

fn read_f64_field(root: json::Node?, key: u8[:], fallback: f64) -> f64 {
    let v, ok = json::as_f64(json::member(root, key));
    return if ok && is_finite(v) { v } else { fallback };
}

fn read_f64_pair(root: json::Node?, k1: u8[:], k2: u8[:], fallback: f64) -> f64 {
    let v1, ok1 = json::as_f64(json::member(root, k1));
    if ok1 && is_finite(v1) { return v1; }
    let v2, ok2 = json::as_f64(json::member(root, k2));
    if ok2 && is_finite(v2) { return v2; }
    return fallback;
}

fn read_i64_field(root: json::Node?, key: u8[:], fallback: i64) -> i64 {
    let node = json::member(root, key);
    let iv, iok = json::as_i64(node);
    if iok { return iv; }
    let fv, fok = json::as_f64(node);
    if fok && is_finite(fv) && fv >= -9007199254740991.0 && fv <= 9007199254740991.0 {
        return fv as! i64;
    }
    return fallback;
}

fn read_i64_pair(root: json::Node?, k1: u8[:], k2: u8[:], fallback: i64) -> i64 {
    let n1 = json::member(root, k1);
    if n1 {
        let iv, iok = json::as_i64(n1);
        if iok { return iv; }
        let fv, fok = json::as_f64(n1);
        if fok && is_finite(fv) && fv >= -9007199254740991.0 && fv <= 9007199254740991.0 {
            return fv as! i64;
        }
    }
    return read_i64_field(root, k2, fallback);
}

fn clamp_i32(v: i64, lo: i64, hi: i64) -> i32 {
    if v < lo { return lo as i32; }
    if v > hi { return hi as i32; }
    return v as i32;
}

fn clamp_f32(v: f64, lo: f64, hi: f64) -> f32 {
    if !is_finite(v) { return lo as f32; }
    if v < lo { return lo as f32; }
    if v > hi { return hi as f32; }
    return v as f32;
}

fn clamp_item_count(iid: u16, cnt: i64) -> u8 {
    if cnt < 1 { return 0; }
    var limit: i64 = 64;
    if iid < item::count() {
        let ms = item::max_stack(iid) as i64;
        if ms >= 1 && ms <= 64 { limit = ms; }
    }
    return if cnt > limit { limit as u8 } else { cnt as u8 };
}

fn clamp_potion_id(v: i64) -> i16 {
    if v >= 0 && v <= 32767 { return v as i16; }
    return -1;
}

fn clamp_f64(v: f64, lo: f64, hi: f64) -> f64 {
    if !is_finite(v) { return lo; }
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn validate_optional_player_data_version(root: json::Node?) -> bool {
    let dv_upper = json::member(root, "DataVersion");
    if dv_upper {
        let dv, ok = json::as_i64(dv_upper);
        if !ok || dv < PLAYER_MIN_DATA_VERSION || dv > PLAYER_DATA_VERSION_26_3 {
            return false;
        }
    }
    let dv_lower = json::member(root, "dataVersion");
    if dv_lower {
        let dv, ok = json::as_i64(dv_lower);
        if !ok || dv < PLAYER_MIN_DATA_VERSION || dv > PLAYER_DATA_VERSION_26_3 {
            return false;
        }
    }
    return true;
}

fn plpers_is_obj(n: json::Node?) -> bool {
    guard n else { return false; }
    return match n.val {
        Obj => true,
        _ => false,
    };
}

fn plpers_is_arr(n: json::Node?) -> bool {
    guard n else { return false; }
    return match n.val {
        Arr => true,
        _ => false,
    };
}

fn apply_player_json(raw: u8[:], p: player::Player&) -> bool {
    if raw.len == 0 || raw.len > PLPERS_MAX_JSON_BYTES { return false; }
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, _ = json::parse(raw, doc, decoded);
    guard root else { return false; }

    if !plpers_is_obj(root) { return false; }

    // Fail-closed DataVersion 5023 guard: reject future (> 5023), ancient (< 1451), or malformed DataVersion
    // before mutating any field of `p`.
    if !validate_optional_player_data_version(root) { return false; }

    p.dim = 0;
    let dim_val, dim_ok = json::as_i64(json::member(root, "Dimension"));
    if dim_ok && (dim_val == -1 || dim_val == 0 || dim_val == 1) {
        p.dim = dim_val as i32;
    }

    p.x = clamp_f64(read_f64_pair(root, "X", "x", safe_num(p.x, 0.0)), -30000000.0, 30000000.0);
    p.y = clamp_f64(read_f64_pair(root, "Y", "y", safe_num(p.y, 64.0)), -2048.0, 2048.0);
    p.z = clamp_f64(read_f64_pair(root, "Z", "z", safe_num(p.z, 0.0)), -30000000.0, 30000000.0);
    p.yaw = clamp_f32(read_f64_pair(root, "Yaw", "yaw", safe_num(p.yaw, 0.0)), -3.0e38, 3.0e38);
    p.pitch = clamp_f32(read_f64_pair(root, "Pitch", "pitch", safe_num(p.pitch, 0.0)), -90.0, 90.0);

    // Restore non-instant status effects BEFORE clamping Health so Health Boost > 20.0 is preserved,
    // and unconditionally clear prior effects/absorption/max_health to prevent stale state leaks.
    player::clear_effects(p);
    let eff_node = json::member(root, "effects");
    if eff_node && plpers_is_arr(eff_node) {
        var elem = eff_node.first;
        var eff_seen: i64 = 0;
        while elem && eff_seen < PLPERS_MAX_ARRAY_ELEMS {
            if plpers_is_obj(elem) {
                let eid = read_i64_field(elem, "id", 0);
                let amp = read_i64_field(elem, "amplifier", 0);
                let dur = read_i64_field(elem, "duration", 0);
                let sp_val, sp_ok = json::as_bool(json::member(elem, "show_particles"));
                let show_p = if sp_ok { sp_val } else { true };
                // Never execute instant heal/damage side effects during deserialization.
                let is_instant = eid == player::EFFECT_INSTANT_HEALTH || eid == player::EFFECT_INSTANT_DAMAGE;
                if !is_instant && eid > 0 && eid <= player::EFFECT_MAX && (dur == player::EFFECT_DURATION_INFINITE || dur > 0) {
                    let a = if amp < 0 { 0 } else if amp > 255 { 255 } else { amp };
                    if dur == player::EFFECT_DURATION_INFINITE {
                        let _ = player::apply_effect_opts(p, eid as u8, a as u8, player::EFFECT_DURATION_INFINITE, show_p, true);
                    } else {
                        let d = clamp_i32(dur, 1, 2147483647);
                        let _ = player::apply_effect_opts(p, eid as u8, a as u8, d, show_p, false);
                    }
                }
            }
            eff_seen++;
            elem .= elem.next;
        }
    }

    let mh_raw, mh_ok = json::as_f64(json::member(root, "max_health"));
    if mh_ok && is_finite(mh_raw) && mh_raw > 0.0 && !player::has_effect(p, player::EFFECT_HEALTH_BOOST) {
        p.max_health = clamp_f32(mh_raw, 1.0, 1024.0);
    }

    let hp = clamp_f32(read_f64_pair(root, "Health", "health", safe_num(p.health, 20.0)), 0.0, 1024.0);
    if hp <= 0.0 {
        // Preserve dead state on reconnect instead of reviving Health: 0 players.
        p.health = 0.0;
        p.alive = false;
        player::clear_effects(p);
    } else {
        p.health = if hp > p.max_health { p.max_health } else { hp };
        p.alive = true;
        // Deserialize saved absorption / max_absorption AFTER effects so damaged shields cannot refill on reconnect.
        let ma_node = json::member(root, "max_absorption");
        if ma_node {
            let ma_v, ma_ok = json::as_f64(ma_node);
            if ma_ok && is_finite(ma_v) {
                p.max_absorption = clamp_f32(ma_v, 0.0, 1024.0);
            }
        }
        let ab_node = json::member(root, "absorption");
        if ab_node {
            let ab_v, ab_ok = json::as_f64(ab_node);
            if ab_ok && is_finite(ab_v) {
                let cap = if p.max_absorption > 0.0 { p.max_absorption } else { 1024.0 };
                let ab_c = clamp_f32(ab_v, 0.0, cap);
                p.absorption = ab_c;
                if ab_c > p.max_absorption { p.max_absorption = ab_c; }
            }
        } else if p.absorption > p.max_absorption {
            p.absorption = p.max_absorption;
        }
    }

    let food = read_i64_pair(root, "Food", "food", p.hunger_state.food);
    p.hunger_state.food = clamp_i32(food, 0, 20);
    p.hunger_state.saturation = clamp_f32(read_f64_pair(root, "Saturation", "saturation", safe_num(p.hunger_state.saturation, 0.0)), 0.0, 20.0);
    p.hunger_state.exhaustion = clamp_f32(read_f64_field(root, "exhaustion", 0.0), 0.0, 40.0);

    let gm_node = json::member(root, "gamemode");
    if gm_node {
        let gm = read_i64_field(root, "gamemode", -1);
        if gm >= 0 && gm <= 3 { p.gamemode = gm as i32; }
    } else {
        let cr, cr_ok = json::as_bool(json::member(root, "Creative"));
        if cr_ok {
            p.gamemode = if cr { 1 } else { 0 };
        }
    }
    let old_mode = read_i64_field(root, "previous_gamemode", -1);
    p.previous_gamemode = if old_mode >= 0 && old_mode <= 3 { old_mode as i32 } else { -1 };
    let dx, dx_ok = json::as_i64(json::member(root, "last_death_x"));
    let dy, dy_ok = json::as_i64(json::member(root, "last_death_y"));
    let dz, dz_ok = json::as_i64(json::member(root, "last_death_z"));
    p.has_last_death = dx_ok && dy_ok && dz_ok
        && dx >= -33554432 && dx <= 33554431 && dz >= -33554432 && dz <= 33554431
        && dy >= -2048 && dy <= 2047;
    if p.has_last_death {
        p.last_death_pos = [dx as i32, dy as i32, dz as i32];
        p.last_death_dim = 0;
        let ddim_val, ddim_ok = json::as_i64(json::member(root, "last_death_dim"));
        if ddim_ok && (ddim_val == -1 || ddim_val == 0 || ddim_val == 1) {
            p.last_death_dim = ddim_val as i32;
        }
    } else {
        p.last_death_dim = 0;
    }

    let sel = read_i64_field(root, "selected_slot", p.selected_slot);
    if sel >= 0 && sel < 9 { p.selected_slot = sel as u8; }
    else if p.selected_slot >= 9 { p.selected_slot = 0; }

    let air = read_i64_field(root, "air_supply", player::MAX_AIR_SUPPLY);
    p.air_supply = clamp_i32(air, -20, player::MAX_AIR_SUPPLY) as i16;
    let cleared_fire = if combat::is_bedrock_mechanics() {
        player::CLEARED_FIRE_TICKS_BEDROCK
    } else {
        player::CLEARED_FIRE_TICKS_JAVA
    };
    let fire = read_i64_field(root, "fire_ticks", cleared_fire);
    p.fire_ticks = clamp_i32(fire, cleared_fire, 2147483647);
    p.on_fire = p.fire_ticks > 0;

    // XP restore: support xp_total, legacy total_xp, and xp_level/xp_progress with strict bounds.
    var total_xp_raw = read_i64_field(root, "xp_total", -1);
    if total_xp_raw < 0 {
        total_xp_raw = read_i64_field(root, "total_xp", -1);
    }
    // Cap level at 21863 so experience::total_xp_for_level fits within signed i32.
    let xp_level = clamp_i32(read_i64_field(root, "xp_level", 0), 0, 21863);
    var xp_prog = clamp_f32(read_f64_field(root, "xp_progress", 0.0), 0.0, 1.0);
    if xp_prog >= 1.0 { xp_prog = 0.9999; }
    if total_xp_raw > 0 {
        let total_xp = clamp_i32(total_xp_raw, 0, 2147483647);
        p.xp_state = experience::restore_state(total_xp, xp_level, xp_prog);
    } else if xp_level > 0 || xp_prog > 0.0 {
        let base = experience::total_xp_for_level(xp_level) as i64;
        let extra = (xp_prog * experience::xp_to_next_level(xp_level)) as i64;
        let total_xp = clamp_i32(base + extra, 0, 2147483647);
        p.xp_state = experience::restore_state(total_xp, xp_level, xp_prog);
    } else {
        p.xp_state = experience::State {};
    }

    // LivingWorld Inventory object: {"Items":[{"ID":..,"Count":..,"Meta":..,"NBT":null},...],"HeldSlot":..}
    let lw_inv = json::member(root, "Inventory");
    if plpers_is_obj(lw_inv) {
        let held = read_i64_field(lw_inv, "HeldSlot", p.selected_slot);
        if held >= 0 && held < 9 { p.selected_slot = held as u8; }
        let items_node = json::member(lw_inv, "Items");
        if items_node && plpers_is_arr(items_node) {
            for i in player::INVENTORY_SIZE {
                p.inventory[i] = item::empty_stack();
            }
            var elem = items_node.first;
            var slot_idx: i64 = 0;
            while elem && slot_idx < player::INVENTORY_SIZE {
                if plpers_is_obj(elem) {
                    let iid = read_i64_pair(elem, "ID", "id", 0);
                    let cnt = read_i64_pair(elem, "Count", "count", 0);
                    let dur = read_i64_pair(elem, "Meta", "durability", 0);
                    let pot = read_i64_pair(elem, "PotionID", "potion_id", -1);
                    if iid > 0 && iid <= 65535 && cnt > 0 {
                        let c = clamp_item_count(iid as u16, cnt);
                        let clamped_dur = if dur < -32768 { -32768 } else if dur > 32767 { 32767 } else { dur };
                        p.inventory[slot_idx] = item::ItemStack {
                            item_id:    iid as u16,
                            count:      c,
                            durability: clamped_dur as i16,
                            potion_id:  clamp_potion_id(pot),
                        };
                    }
                }
                slot_idx++;
                elem .= elem.next;
            }
        }
    } else {
        // Legacy sparse lowercase inventory array fallback
        let inv_node = json::member(root, "inventory");
        if inv_node && plpers_is_arr(inv_node) {
            for i in player::INVENTORY_SIZE {
                p.inventory[i] = item::empty_stack();
            }
            var elem = inv_node.first;
            var dense_idx: i64 = 0;
            while elem && dense_idx < PLPERS_MAX_ARRAY_ELEMS {
                if plpers_is_obj(elem) {
                    let slot_val = read_i64_field(elem, "slot", dense_idx);
                    let iid = read_i64_field(elem, "id", 0);
                    let cnt = read_i64_field(elem, "count", 0);
                    let dur = read_i64_field(elem, "durability", 0);
                    let pot = read_i64_pair(elem, "PotionID", "potion_id", -1);
                    if slot_val >= 0 && slot_val < player::INVENTORY_SIZE && iid > 0 && iid <= 65535 && cnt > 0 {
                        let c = clamp_item_count(iid as u16, cnt);
                        let clamped_dur = if dur < -32768 { -32768 } else if dur > 32767 { 32767 } else { dur };
                        p.inventory[slot_val] = item::ItemStack {
                            item_id:    iid as u16,
                            count:      c,
                            durability: clamped_dur as i16,
                            potion_id:  clamp_potion_id(pot),
                        };
                    }
                }
                dense_idx++;
                elem .= elem.next;
            }
        }
    }

    // Per-player 27-slot ender chest (sparse array; empty if absent in older saves)
    for i in player::ENDER_CHEST_SLOTS {
        p.ender_chest[i] = item::empty_stack();
    }
    let ender_node = json::member(root, "EnderItems");
    if ender_node && plpers_is_arr(ender_node) {
        var elem = ender_node.first;
        var ender_seen: i64 = 0;
        while elem && ender_seen < PLPERS_MAX_ARRAY_ELEMS {
            if plpers_is_obj(elem) {
                let slot_val = read_i64_pair(elem, "Slot", "slot", -1);
                let iid = read_i64_pair(elem, "ID", "id", 0);
                let cnt = read_i64_pair(elem, "Count", "count", 0);
                let dur = read_i64_pair(elem, "Meta", "durability", 0);
                let pot = read_i64_pair(elem, "PotionID", "potion_id", -1);
                if slot_val >= 0 && slot_val < player::ENDER_CHEST_SLOTS && iid > 0 && iid <= 65535 && cnt > 0 {
                    let c = clamp_item_count(iid as u16, cnt);
                    let clamped_dur = if dur < -32768 { -32768 } else if dur > 32767 { 32767 } else { dur };
                    p.ender_chest[slot_val] = item::ItemStack {
                        item_id:    iid as u16,
                        count:      c,
                        durability: clamped_dur as i16,
                        potion_id:  clamp_potion_id(pot),
                    };
                }
            }
            ender_seen++;
            elem .= elem.next;
        }
    }

    // Per-player respawn point (bed / /spawnpoint); reset first to avoid stale respawn leakage.
    p.has_respawn_point = false;
    p.respawn_x = 0.0;
    p.respawn_y = 64.0;
    p.respawn_z = 0.0;
    p.respawn_dim = 0;
    p.respawn_forced = false;
    p.respawn_angle = 0.0;
    let hrp_node = json::member(root, "has_respawn_point");
    let hrp, hrp_ok = json::as_bool(hrp_node);
    if hrp_ok && hrp {
        let rx, rx_ok = json::as_f64(json::member(root, "respawn_x"));
        let ry, ry_ok = json::as_f64(json::member(root, "respawn_y"));
        let rz, rz_ok = json::as_f64(json::member(root, "respawn_z"));
        if rx_ok && ry_ok && rz_ok && is_finite(rx) && is_finite(ry) && is_finite(rz) {
            p.has_respawn_point = true;
            p.respawn_x = clamp_f64(rx, -30000000.0, 30000000.0);
            p.respawn_y = clamp_f64(ry, -2048.0, 2048.0);
            p.respawn_z = clamp_f64(rz, -30000000.0, 30000000.0);
            let rdim_val, rdim_ok = json::as_i64(json::member(root, "respawn_dim"));
            if rdim_ok && (rdim_val == -1 || rdim_val == 0 || rdim_val == 1) {
                p.respawn_dim = rdim_val as i32;
            }
            let rf_val, rf_ok = json::as_bool(json::member(root, "respawn_forced"));
            if rf_ok {
                p.respawn_forced = rf_val;
            }
            let ra_val, ra_ok = json::as_f64(json::member(root, "respawn_angle"));
            if ra_ok && is_finite(ra_val) {
                p.respawn_angle = clamp_f32(ra_val, -3.0e38, 3.0e38);
            }
        }
    }
    let straw_sleeps = read_i64_field(root, "times_slept_in_straw_bed", 0);
    p.times_slept_in_straw_bed = clamp_i32(straw_sleeps, 0, 2147483647);

    p.adv_mask_lo = 0;
    let adv_lo_node = json::member(root, "advancements_lo");
    if adv_lo_node {
        let lo_v, lo_ok = json::as_i64(adv_lo_node);
        if lo_ok { p.adv_mask_lo = lo_v as! u64; }
    }
    p.adv_mask_hi = 0;
    let adv_hi_node = json::member(root, "advancements_hi");
    if adv_hi_node {
        let hi_v, hi_ok = json::as_i64(adv_hi_node);
        if hi_ok { p.adv_mask_hi = hi_v as! u64; }
    }

    return true;
}

fn save_player_file(dir: const u8[:], filename: const u8[:], p: player::Player&) -> bool {
    if dir.len == 0 || !is_safe_player_filename(filename) { return false; }
    let _ = make_dir(dir);
    var path: u8[>..] = [];
    format(path, dir, "/", filename);
    var out: u8[>..] = [];
    write_player_json(p, out);
    return write_file_atomic(path, out);
}

fn load_player_file(dir: const u8[:], filename: const u8[:], p: player::Player&) -> bool {
    if dir.len == 0 || !is_safe_player_filename(filename) { return false; }
    var path: u8[>..] = [];
    format(path, dir, "/", filename);
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
    if !apply_player_json(raw, p) {
        let _ = quarantine_player_file(dir, path, filename);
        return false;
    }
    return true;
}

fn save_player(dir: const u8[:], p: player::Player&) -> bool {
    if !is_safe_player_filename(p.username) { return false; }
    var fname: u8[>..] = [];
    format(fname, p.username, ".json");
    return save_player_file(dir, fname, p);
}

fn load_player(dir: const u8[:], p: player::Player&) -> bool {
    if !is_safe_player_filename(p.username) { return false; }
    var fname: u8[>..] = [];
    format(fname, p.username, ".json");
    return load_player_file(dir, fname, p);
}

fn save_player_by_uuid(dir: const u8[:], p: player::Player&) -> bool {
    var fname: u8[>..] = [];
    player::format_uuid(p.uuid, fname);
    fname.append(".json");
    return save_player_file(dir, fname, p);
}

fn load_player_by_uuid(dir: const u8[:], p: player::Player&) -> bool {
    var fname: u8[>..] = [];
    player::format_uuid(p.uuid, fname);
    fname.append(".json");
    return load_player_file(dir, fname, p);
}
