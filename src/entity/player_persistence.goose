// Atomic per-player JSON persistence using Goose stdlib `json` with exact float precision,
// full 46-slot inventory, active status effects, XP, hunger/exhaustion, and corrupt-file quarantine.
// Mirrors LivingWorld internal/player/persistence.go.
namespace player_persistence;

import std;
import math;
import os;
import json;
import gameplay.item;
import gameplay.experience;
import entity.player;

fn write_player_json(p: player::Player&, out: u8[>..]&) {
    out.append("{\n  ");
    json::format_key(out, "x"); json::format_number(out, p.x); out.append(",\n  ");
    json::format_key(out, "y"); json::format_number(out, p.y); out.append(",\n  ");
    json::format_key(out, "z"); json::format_number(out, p.z); out.append(",\n  ");
    json::format_key(out, "yaw"); json::format_number(out, p.yaw); out.append(",\n  ");
    json::format_key(out, "pitch"); json::format_number(out, p.pitch); out.append(",\n  ");
    json::format_key(out, "health"); json::format_number(out, p.health); out.append(",\n  ");
    json::format_key(out, "max_health"); json::format_number(out, p.max_health); out.append(",\n  ");
    json::format_key(out, "food"); json::format_int(out, p.hunger_state.food); out.append(",\n  ");
    json::format_key(out, "saturation"); json::format_number(out, p.hunger_state.saturation); out.append(",\n  ");
    json::format_key(out, "exhaustion"); json::format_number(out, p.hunger_state.exhaustion); out.append(",\n  ");
    json::format_key(out, "gamemode"); json::format_int(out, p.gamemode); out.append(",\n  ");
    json::format_key(out, "creative"); json::format_bool(out, p.gamemode == 1); out.append(",\n  ");
    json::format_key(out, "selected_slot"); json::format_int(out, p.selected_slot); out.append(",\n  ");
    json::format_key(out, "xp_level"); json::format_int(out, p.xp_state.level); out.append(",\n  ");
    json::format_key(out, "xp_progress"); json::format_number(out, p.xp_state.progress); out.append(",\n  ");
    json::format_key(out, "xp_total"); json::format_int(out, p.xp_state.total_xp); out.append(",\n  ");
    json::format_key(out, "air_supply"); json::format_int(out, p.air_supply); out.append(",\n  ");
    json::format_key(out, "fire_ticks"); json::format_int(out, p.fire_ticks); out.append(",\n  ");

    // 46-slot inventory (serialized as compact array of occupied slot entries)
    json::format_key(out, "inventory");
    out.push('[');
    var first_slot = true;
    for i in player::INVENTORY_SIZE {
        let st = p.inventory[i];
        if item::is_empty(st) { continue; }
        if !first_slot { out.push(','); }
        first_slot = false;
        out.push('{');
        json::format_key(out, "slot"); json::format_int(out, i); out.push(',');
        json::format_key(out, "id"); json::format_int(out, st.item_id); out.push(',');
        json::format_key(out, "count"); json::format_int(out, st.count); out.push(',');
        json::format_key(out, "durability"); json::format_int(out, st.durability);
        out.push('}');
    }
    out.append("],\n  ");

    // Active status effects
    json::format_key(out, "effects");
    out.push('[');
    var first_eff = true;
    for eff in p.effects {
        if eff.effect_id == player::EFFECT_NONE || eff.duration_ticks <= 0 { continue; }
        if !first_eff { out.push(','); }
        first_eff = false;
        out.push('{');
        json::format_key(out, "id"); json::format_int(out, eff.effect_id); out.push(',');
        json::format_key(out, "amplifier"); json::format_int(out, eff.amplifier); out.push(',');
        json::format_key(out, "duration"); json::format_int(out, eff.duration_ticks);
        out.push('}');
    }
    out.append("]\n}\n");
}

fn quarantine_player_file(dir: const u8[:], path: const u8[:], filename: const u8[:]) {
    var qdir: u8[>..] = [];
    format(qdir, dir, "/quarantine");
    let _ = make_dir(qdir);
    let stamp = time_ns();
    var dst: u8[>..] = [];
    format(dst, qdir, "/", stamp, ".", filename, ".bad");
    let _ = rename_file(path, dst);
}

fn read_f64_field(root: json::Node?, key: u8[:], fallback: f64) -> f64 {
    let v, ok = json::as_f64(json::member(root, key));
    return if ok && is_finite(v) { v } else { fallback };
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

fn clamp_i32(v: i64, lo: i64, hi: i64) -> i32 {
    if v < lo { return lo as i32; }
    if v > hi { return hi as i32; }
    return v as i32;
}

fn apply_player_json(raw: u8[:], p: player::Player&) -> bool {
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, _ = json::parse(raw, doc, decoded);
    guard root else { return false; }

    let is_obj = match root.val {
        Obj => true,
        _ => false,
    };
    if !is_obj { return false; }

    p.x = read_f64_field(root, "x", p.x);
    p.y = read_f64_field(root, "y", p.y);
    p.z = read_f64_field(root, "z", p.z);
    p.yaw = read_f64_field(root, "yaw", p.yaw) as f32;
    p.pitch = read_f64_field(root, "pitch", p.pitch) as f32;

    let max_hp = read_f64_field(root, "max_health", p.max_health) as f32;
    if max_hp > 0.0 { p.max_health = max_hp; }
    let hp = read_f64_field(root, "health", p.health) as f32;
    if hp > 0.0 {
        p.health = if hp > p.max_health { p.max_health } else { hp };
        p.alive = true;
    }

    let food = read_i64_field(root, "food", p.hunger_state.food);
    p.hunger_state.food = clamp_i32(food, 0, 20);
    let sat = read_f64_field(root, "saturation", p.hunger_state.saturation) as f32;
    p.hunger_state.saturation = if sat < 0.0 { 0.0 } else { sat };
    let exh = read_f64_field(root, "exhaustion", p.hunger_state.exhaustion) as f32;
    p.hunger_state.exhaustion = if exh < 0.0 { 0.0 } else { exh };

    let gm = read_i64_field(root, "gamemode", p.gamemode);
    if gm >= 0 && gm <= 3 { p.gamemode = gm as i32; }

    let sel = read_i64_field(root, "selected_slot", p.selected_slot);
    if sel >= 0 && sel < 9 { p.selected_slot = sel as u8; }

    let air = read_i64_field(root, "air_supply", p.air_supply);
    if air >= -20 && air <= 300 { p.air_supply = air as i16; }
    let fire = read_i64_field(root, "fire_ticks", p.fire_ticks);
    p.fire_ticks = clamp_i32(fire, 0, 2147483647);
    p.on_fire = p.fire_ticks > 0;

    // XP restore: support xp_total, legacy total_xp, and xp_level/xp_progress with strict bounds.
    var total_xp_raw = read_i64_field(root, "xp_total", -1);
    if total_xp_raw < 0 {
        total_xp_raw = read_i64_field(root, "total_xp", -1);
    }
    let xp_level = clamp_i32(read_i64_field(root, "xp_level", 0), 0, 100000);
    var xp_prog = read_f64_field(root, "xp_progress", 0.0) as f32;
    if xp_prog < 0.0 { xp_prog = 0.0; }
    if xp_prog >= 1.0 { xp_prog = 0.9999; }
    if total_xp_raw > 0 {
        let total_xp = clamp_i32(total_xp_raw, 0, 2147483647);
        p.xp_state = experience::state_from_total_xp(total_xp);
    } else if xp_level > 0 || xp_prog > 0.0 {
        let base = experience::total_xp_for_level(xp_level);
        let extra = (xp_prog * experience::xp_to_next_level(xp_level)) as i32;
        p.xp_state = experience::state_from_total_xp(base + extra);
        p.xp_state.level = xp_level;
        p.xp_state.progress = xp_prog;
    } else if total_xp_raw == 0 {
        p.xp_state = experience::State {};
    }

    // Inventory array (46 slots)
    let inv_node = json::member(root, "inventory");
    if inv_node {
        for i in player::INVENTORY_SIZE {
            p.inventory[i] = item::empty_stack();
        }
        var elem = inv_node.first;
        var dense_idx: i64 = 0;
        while elem {
            let slot_val = read_i64_field(elem, "slot", dense_idx);
            let iid = read_i64_field(elem, "id", 0);
            let cnt = read_i64_field(elem, "count", 0);
            let dur = read_i64_field(elem, "durability", 0);
            if slot_val >= 0 && slot_val < player::INVENTORY_SIZE && iid > 0 && iid <= 65535 && cnt > 0 {
                let c = if cnt > 64 { 64 } else { cnt };
                let clamped_dur = if dur < -32768 { -32768 } else if dur > 32767 { 32767 } else { dur };
                p.inventory[slot_val] = item::ItemStack {
                    item_id:    iid as u16,
                    count:      c as u8,
                    durability: clamped_dur as i16,
                };
            }
            dense_idx++;
            elem .= elem.next;
        }
    }

    // Active status effects
    let eff_node = json::member(root, "effects");
    if eff_node {
        player::clear_effects(p);
        var elem = eff_node.first;
        while elem {
            let eid = read_i64_field(elem, "id", 0);
            let amp = read_i64_field(elem, "amplifier", 0);
            let dur = read_i64_field(elem, "duration", 0);
            if eid > 0 && eid <= player::EFFECT_WITHER && dur > 0 {
                let a = if amp < 0 { 0 } else if amp > 255 { 255 } else { amp };
                let d = clamp_i32(dur, 1, 2147483647);
                let _ = player::apply_effect(p, eid as u8, a as u8, d);
            }
            elem .= elem.next;
        }
    }

    return true;
}

fn save_player_file(dir: const u8[:], filename: const u8[:], p: player::Player&) -> bool {
    let _ = make_dir(dir);
    var path: u8[>..] = [];
    format(path, dir, "/", filename);
    var out: u8[>..] = [];
    write_player_json(p, out);
    return write_file_atomic(path, out);
}

fn load_player_file(dir: const u8[:], filename: const u8[:], p: player::Player&) -> bool {
    var path: u8[>..] = [];
    format(path, dir, "/", filename);
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
    if !apply_player_json(raw, p) {
        quarantine_player_file(dir, path, filename);
        return false;
    }
    return true;
}

fn save_player(dir: const u8[:], p: player::Player&) -> bool {
    var fname: u8[>..] = [];
    format(fname, p.username, ".json");
    return save_player_file(dir, fname, p);
}

fn load_player(dir: const u8[:], p: player::Player&) -> bool {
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
