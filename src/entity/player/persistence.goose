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
import gameplay.item;
import gameplay.combat;
import gameplay.experience;
import entity.player;

// Writes exact LivingWorld PersistedPlayer JSON schema:
// {"X":..,"Y":..,"Z":..,"Yaw":..,"Pitch":..,"Health":..,"Food":..,"Saturation":..,"Creative":..,
//  "Inventory":{"Items":[{"ID":..,"Count":..,"Meta":..,"NBT":null} x 46],"HeldSlot":..,"WindowID":0},
//  "xp_level":..,"xp_progress":..,"gamemode":..}
fn write_player_json(p: player::Player&, out: u8[>..]&) {
    out.push('{');
    json::format_key(out, "X"); json::format_number(out, p.x); out.push(',');
    json::format_key(out, "Y"); json::format_number(out, p.y); out.push(',');
    json::format_key(out, "Z"); json::format_number(out, p.z); out.push(',');
    json::format_key(out, "Yaw"); json::format_number(out, p.yaw); out.push(',');
    json::format_key(out, "Pitch"); json::format_number(out, p.pitch); out.push(',');
    json::format_key(out, "Health"); json::format_number(out, p.health); out.push(',');
    json::format_key(out, "Food"); json::format_int(out, p.hunger_state.food); out.push(',');
    json::format_key(out, "Saturation"); json::format_number(out, p.hunger_state.saturation); out.push(',');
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
    if p.xp_state.progress > 0.0 {
        out.push(',');
        json::format_key(out, "xp_progress");
        json::format_number(out, p.xp_state.progress);
    }
    if p.gamemode != 0 {
        out.push(',');
        json::format_key(out, "gamemode");
        json::format_int(out, p.gamemode);
    }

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
    if p.hunger_state.exhaustion > 0.0 {
        out.push(',');
        json::format_key(out, "exhaustion");
        json::format_number(out, p.hunger_state.exhaustion);
    }
    var has_eff = false;
    for eff in p.effects {
        if eff.effect_id != player::EFFECT_NONE && (eff.infinite || eff.duration_ticks > 0) {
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
            if eff.effect_id == player::EFFECT_NONE || (!eff.infinite && eff.duration_ticks <= 0) { continue; }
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

    if p.has_respawn_point {
        out.push(',');
        json::format_key(out, "has_respawn_point"); json::format_bool(out, true); out.push(',');
        json::format_key(out, "respawn_x"); json::format_number(out, p.respawn_x); out.push(',');
        json::format_key(out, "respawn_y"); json::format_number(out, p.respawn_y); out.push(',');
        json::format_key(out, "respawn_z"); json::format_number(out, p.respawn_z);
        if p.respawn_dim != 0 {
            out.push(',');
            json::format_key(out, "respawn_dim"); json::format_int(out, p.respawn_dim);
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

fn clamp_potion_id(v: i64) -> i16 {
    if v >= 0 && v <= 32767 { return v as i16; }
    return -1;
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

    p.dim = 0;
    let dim_val, dim_ok = json::as_i64(json::member(root, "Dimension"));
    if dim_ok && (dim_val == -1 || dim_val == 0 || dim_val == 1) {
        p.dim = dim_val as i32;
    }

    p.x = read_f64_pair(root, "X", "x", p.x);
    p.y = read_f64_pair(root, "Y", "y", p.y);
    p.z = read_f64_pair(root, "Z", "z", p.z);
    p.yaw = read_f64_pair(root, "Yaw", "yaw", p.yaw) as f32;
    p.pitch = read_f64_pair(root, "Pitch", "pitch", p.pitch) as f32;

    let max_hp = read_f64_field(root, "max_health", p.max_health) as f32;
    if max_hp > 0.0 { p.max_health = max_hp; }
    let hp = read_f64_pair(root, "Health", "health", p.health) as f32;
    if hp > 0.0 {
        p.health = if hp > p.max_health { p.max_health } else { hp };
        p.alive = true;
    }

    let food = read_i64_pair(root, "Food", "food", p.hunger_state.food);
    p.hunger_state.food = clamp_i32(food, 0, 20);
    let sat = read_f64_pair(root, "Saturation", "saturation", p.hunger_state.saturation) as f32;
    p.hunger_state.saturation = if sat < 0.0 { 0.0 } else { sat };
    let exh = read_f64_field(root, "exhaustion", p.hunger_state.exhaustion) as f32;
    p.hunger_state.exhaustion = if exh < 0.0 { 0.0 } else { exh };

    let gm = read_i64_field(root, "gamemode", p.gamemode);
    if gm >= 0 && gm <= 3 { p.gamemode = gm as i32; }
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

    let air = read_i64_field(root, "air_supply", p.air_supply);
    if air >= -20 && air <= 300 { p.air_supply = air as i16; }
    let fire = read_i64_field(root, "fire_ticks", p.fire_ticks);
    let cleared_fire = if combat::is_bedrock_mechanics() {
        player::CLEARED_FIRE_TICKS_BEDROCK
    } else {
        player::CLEARED_FIRE_TICKS_JAVA
    };
    p.fire_ticks = clamp_i32(fire, cleared_fire, 2147483647);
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
        p.xp_state = experience::restore_state(total_xp, xp_level, xp_prog);
    } else if xp_level > 0 || xp_prog > 0.0 {
        let base = experience::total_xp_for_level(xp_level);
        let extra = (xp_prog * experience::xp_to_next_level(xp_level)) as i32;
        p.xp_state = experience::restore_state(base + extra, xp_level, xp_prog);
    } else if total_xp_raw == 0 {
        p.xp_state = experience::State {};
    }

    // LivingWorld Inventory object: {"Items":[{"ID":..,"Count":..,"Meta":..,"NBT":null},...],"HeldSlot":..}
    let lw_inv = json::member(root, "Inventory");
    if lw_inv {
        let held = read_i64_field(lw_inv, "HeldSlot", p.selected_slot);
        if held >= 0 && held < 9 { p.selected_slot = held as u8; }
        let items_node = json::member(lw_inv, "Items");
        if items_node {
            for i in player::INVENTORY_SIZE {
                p.inventory[i] = item::empty_stack();
            }
            var elem = items_node.first;
            var slot_idx: i64 = 0;
            while elem && slot_idx < player::INVENTORY_SIZE {
                let iid = read_i64_pair(elem, "ID", "id", 0);
                let cnt = read_i64_pair(elem, "Count", "count", 0);
                let dur = read_i64_pair(elem, "Meta", "durability", 0);
                let pot = read_i64_pair(elem, "PotionID", "potion_id", -1);
                if iid > 0 && iid <= 65535 && cnt > 0 {
                    let c = if cnt > 64 { 64 } else { cnt };
                    let clamped_dur = if dur < -32768 { -32768 } else if dur > 32767 { 32767 } else { dur };
                    p.inventory[slot_idx] = item::ItemStack {
                        item_id:    iid as u16,
                        count:      c as u8,
                        durability: clamped_dur as i16,
                        potion_id:  clamp_potion_id(pot),
                    };
                }
                slot_idx++;
                elem .= elem.next;
            }
        }
    } else {
        // Legacy sparse lowercase inventory array fallback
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
                let pot = read_i64_pair(elem, "PotionID", "potion_id", -1);
                if slot_val >= 0 && slot_val < player::INVENTORY_SIZE && iid > 0 && iid <= 65535 && cnt > 0 {
                    let c = if cnt > 64 { 64 } else { cnt };
                    let clamped_dur = if dur < -32768 { -32768 } else if dur > 32767 { 32767 } else { dur };
                    p.inventory[slot_val] = item::ItemStack {
                        item_id:    iid as u16,
                        count:      c as u8,
                        durability: clamped_dur as i16,
                        potion_id:  clamp_potion_id(pot),
                    };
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
    if ender_node {
        var elem = ender_node.first;
        while elem {
            let slot_val = read_i64_pair(elem, "Slot", "slot", -1);
            let iid = read_i64_pair(elem, "ID", "id", 0);
            let cnt = read_i64_pair(elem, "Count", "count", 0);
            let dur = read_i64_pair(elem, "Meta", "durability", 0);
            let pot = read_i64_pair(elem, "PotionID", "potion_id", -1);
            if slot_val >= 0 && slot_val < player::ENDER_CHEST_SLOTS && iid > 0 && iid <= 65535 && cnt > 0 {
                let c = if cnt > 64 { 64 } else { cnt };
                let clamped_dur = if dur < -32768 { -32768 } else if dur > 32767 { 32767 } else { dur };
                p.ender_chest[slot_val] = item::ItemStack {
                    item_id:    iid as u16,
                    count:      c as u8,
                    durability: clamped_dur as i16,
                    potion_id:  clamp_potion_id(pot),
                };
            }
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
            let sp_val, sp_ok = json::as_bool(json::member(elem, "show_particles"));
            let show_p = if sp_ok { sp_val } else { true };
            if eid > 0 && eid <= player::EFFECT_MAX && (dur == player::EFFECT_DURATION_INFINITE || dur > 0) {
                let a = if amp < 0 { 0 } else if amp > 255 { 255 } else { amp };
                if dur == player::EFFECT_DURATION_INFINITE {
                    let _ = player::apply_effect_opts(p, eid as u8, a as u8, player::EFFECT_DURATION_INFINITE, show_p, true);
                } else {
                    let d = clamp_i32(dur, 1, 2147483647);
                    let _ = player::apply_effect_opts(p, eid as u8, a as u8, d, show_p, false);
                }
            }
            elem .= elem.next;
        }
    }

    // Per-player respawn point (bed / /spawnpoint)
    let hrp_node = json::member(root, "has_respawn_point");
    let hrp, hrp_ok = json::as_bool(hrp_node);
    if hrp_ok && hrp {
        let rx, rx_ok = json::as_f64(json::member(root, "respawn_x"));
        let ry, ry_ok = json::as_f64(json::member(root, "respawn_y"));
        let rz, rz_ok = json::as_f64(json::member(root, "respawn_z"));
        if rx_ok && ry_ok && rz_ok && is_finite(rx) && is_finite(ry) && is_finite(rz) {
            p.has_respawn_point = true;
            p.respawn_x = rx;
            p.respawn_y = ry;
            p.respawn_z = rz;
            p.respawn_dim = 0;
            let rdim_val, rdim_ok = json::as_i64(json::member(root, "respawn_dim"));
            if rdim_ok && (rdim_val == -1 || rdim_val == 0 || rdim_val == 1) {
                p.respawn_dim = rdim_val as i32;
            }
        }
    }
    let straw_sleeps = read_i64_field(root, "times_slept_in_straw_bed", p.times_slept_in_straw_bed);
    if straw_sleeps > 0 {
        p.times_slept_in_straw_bed = clamp_i32(straw_sleeps, 0, 2147483647);
    }

    let adv_lo_node = json::member(root, "advancements_lo");
    if adv_lo_node {
        let lo_v, lo_ok = json::as_i64(adv_lo_node);
        if lo_ok { p.adv_mask_lo = lo_v as! u64; }
    }
    let adv_hi_node = json::member(root, "advancements_hi");
    if adv_hi_node {
        let hi_v, hi_ok = json::as_i64(adv_hi_node);
        if hi_ok { p.adv_mask_hi = hi_v as! u64; }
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
