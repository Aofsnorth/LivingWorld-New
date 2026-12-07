// World block & tick manipulation commands (/setblock, /fill, /tick).
namespace command;

import std;
import math;
import gameplay.blocks;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser.parser;
import command.selector.selector;

const MAX_DATA_STORAGE_ENTRIES: i64 = 256;
const MAX_BLOCK_DATA_ENTRIES:   i64 = 256;
const MAX_DATA_KEY_LEN:         i64 = 64;
const MAX_DATA_VAL_LEN:         i64 = 128;
const MAX_DATA_COMPOUND_PAIRS:  i64 = 64;

const CMDWB_MIN_DIAMETER: f64 = 1.0;
const CMDWB_MAX_DIAMETER: f64 = 59999968.0;
const CMDWB_MAX_CENTER:   f64 = 29999984.0;
const CMDWB_MAX_I32:      i64 = 2147483647;

struct WorldBorderState {
    center_x:      f64 = 0.0,
    center_z:      f64 = 0.0,
    diameter:      f64 = 59999968.0,
    damage_amount: f64 = 0.2,
    damage_buffer: f64 = 5.0,
    warning_dist:  i32 = 5,
    warning_time:  i32 = 15,
}

struct DataStorageEntry {
    storage_id: u8[..64]  = "",
    key_path:   u8[..64]  = "",
    value_snbt: u8[..128] = "",
}

root struct DataStorageStore {
    entries: DataStorageEntry[>..] = [],
}

struct BlockDataEntry {
    dim:        i32       = 0,
    x:          i32       = 0,
    y:          i32       = 0,
    z:          i32       = 0,
    key_path:   u8[..64]  = "",
    value_snbt: u8[..128] = "",
}

root struct BlockDataStore {
    entries: BlockDataEntry[>..] = [],
}

struct DataKvPair {
    key: u8[..64]  = "",
    val: u8[..128] = "",
}

var g_worldborder = WorldBorderState {};
var g_data_storage = DataStorageStore {};
var g_block_data = BlockDataStore {};

fn reset_world_cmd_state() {
    g_worldborder = WorldBorderState {};
    g_data_storage.entries.clear();
    g_block_data.entries.clear();
}

fn cmdwb_norm_zero(v: f64) -> f64 {
    return if v == 0.0 { 0.0 } else { v };
}

fn cmdwb_safe_diameter(d: f64) -> f64 {
    if !is_finite(d) { return CMDWB_MAX_DIAMETER; }
    if d < CMDWB_MIN_DIAMETER { return CMDWB_MIN_DIAMETER; }
    if d > CMDWB_MAX_DIAMETER { return CMDWB_MAX_DIAMETER; }
    return d;
}

fn cmdwb_diameter_i32(d: f64) -> i32 {
    let safe = cmdwb_safe_diameter(d);
    return floor(safe + 0.5) as i32;
}

fn cmdwb_parse_nonneg_i32(tok: const u8[:]) -> i32, bool {
    let v, ok = parse_strict_i64(tok);
    if !ok || v < 0 || v > CMDWB_MAX_I32 { return 0, false; }
    return v as i32, true;
}

fn copy_wb_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn copy_wb_128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 128 { src.len } else { 128 };
    for i in n { dst.push(src[i]); }
}

fn data_storage_find(sid: const u8[:], path: const u8[:]) -> i64 {
    if sid.len == 0 || sid.len > 64 || path.len == 0 || path.len > 64 {
        return -1;
    }
    for i in g_data_storage.entries.len {
        if eq_ci(g_data_storage.entries[i].storage_id, sid) && g_data_storage.entries[i].key_path == path {
            return i;
        }
    }
    return -1;
}

fn dispatch_world_border_data(
    cmd:        const u8[:],
    args:       ArgList&,
    nargs:      i64,
    sender:     const u8[:],
    is_console: bool,
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    res:        CommandResult&,
) -> bool {
    // --- /clone <x1 y1 z1> <x2 y2 z2> <dx dy dz> [replace|masked] [normal|force|move]
    if cmd == "clone" {
        if !check_perm_level(sender, is_console, perms, "clone", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "clone"); return true; }
        if nargs < 9 {
            return fail_cmd(res, "Usage: /clone <x1> <y1> <z1> <x2> <y2> <z2> <dx> <dy> <dz> [replace|masked] [normal|force|move]");
        }
        let bx, by, bz = sender_pos(pmgr, sender);
        let ax, o1 = parse_coord_int(args.tokens[1], bx);
        let ay, o2 = parse_coord_int(args.tokens[2], by);
        let az, o3 = parse_coord_int(args.tokens[3], bz);
        let cx, o4 = parse_coord_int(args.tokens[4], bx);
        let cy, o5 = parse_coord_int(args.tokens[5], by);
        let cz, o6 = parse_coord_int(args.tokens[6], bz);
        let dx, o7 = parse_coord_int(args.tokens[7], bx);
        let dy, o8 = parse_coord_int(args.tokens[8], by);
        let dz, o9 = parse_coord_int(args.tokens[9], bz);
        if !o1 || !o2 || !o3 || !o4 || !o5 || !o6 || !o7 || !o8 || !o9 {
            return fail_cmd(res, "Coordinates must be numbers or ~");
        }
        var masked = false;
        if nargs >= 10 {
            let fm = lower_copy32(args.tokens[10]);
            if fm == "masked" {
                masked = true;
            } else if fm != "replace" {
                return fail_cmd(res, "Expected 'replace' or 'masked' for /clone");
            }
        }
        var move_mode = false;
        if nargs >= 11 {
            let cm = lower_copy32(args.tokens[11]);
            if cm == "move" {
                move_mode = true;
            } else if cm != "normal" && cm != "force" {
                return fail_cmd(res, "Expected 'normal', 'force', or 'move' for /clone");
            }
        }
        let x1 = if ax < cx { ax } else { cx };
        let x2 = if ax < cx { cx } else { ax };
        let y1 = if ay < cy { ay } else { cy };
        let y2 = if ay < cy { cy } else { ay };
        let z1 = if az < cz { az } else { cz };
        let z2 = if az < cz { cz } else { az };
        let sx_len = (x2 as i64) - x1 + 1;
        let sy_len = (y2 as i64) - y1 + 1;
        let sz_len = (z2 as i64) - z1 + 1;
        if sx_len > MAX_FILL_VOLUME || sy_len > MAX_FILL_VOLUME || sz_len > MAX_FILL_VOLUME || sx_len * sy_len > MAX_FILL_VOLUME || sx_len * sy_len * sz_len > MAX_FILL_VOLUME {
            return fail_cmd(res, "Too many blocks to clone");
        }
        let cdim = sender_dim(pmgr, sender);
        var snap: u16[>..] = [];
        var x = x1;
        while x <= x2 {
            var y = y1;
            while y <= y2 {
                var z = z1;
                while z <= z2 {
                    snap.push(world::get_block_dim(w, cdim, x, y, z));
                    if move_mode {
                        world::set_block_dim(w, cdim, x, y, z, blocks::AIR);
                    }
                    z++;
                }
                y++;
            }
            x++;
        }
        var copied: i32 = 0;
        var si:     i64 = 0;
        x = x1;
        while x <= x2 {
            var y = y1;
            while y <= y2 {
                var z = z1;
                while z <= z2 {
                    let bid = snap[si];
                    si++;
                    if !(masked && bid == blocks::AIR) {
                        let tx = dx + (x - x1);
                        let ty = dy + (y - y1);
                        let tz = dz + (z - z1);
                        let prev = world::get_block_dim(w, cdim, tx, ty, tz);
                        world::set_block_dim(w, cdim, tx, ty, tz, bid);
                        if prev == bid {
                            // Match Vanilla /clone barrier+state broadcast even when dest already held bid.
                            w.block_changes.push(world::BlockChange {
                                dim:       cdim,
                                x:         tx,
                                y:         ty,
                                z:         tz,
                                old_state: prev,
                                new_state: bid,
                            });
                        }
                        copied++;
                    }
                    z++;
                }
                y++;
            }
            x++;
        }
        res.action = CommandActionKind.FillRegion;
        res.x1 = dx;
        res.y1 = dy;
        res.z1 = dz;
        res.x2 = dx + (x2 - x1);
        res.y2 = dy + (y2 - y1);
        res.z2 = dz + (z2 - z1);
        res.dim = cdim;
        res.arg_i32 = copied;
        var buf: u8[>..] = [];
        format(buf, "Cloned ", copied, " block(s)");
        set_out(res, buf);
        return true;
    }

    // --- /worldborder ---------------------------------------------------------------
    if cmd == "worldborder" {
        if !check_perm_level(sender, is_console, perms, "worldborder", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "worldborder"); return true; }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /worldborder <get|set|add|center|damage|warning> ...");
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "get" {
            if nargs != 1 { return fail_cmd(res, "Usage: /worldborder get"); }
            let cur_diam = cmdwb_safe_diameter(g_worldborder.diameter);
            res.arg_i32 = cmdwb_diameter_i32(cur_diam);
            var buf: u8[>..] = [];
            format(buf, "The world border is currently ", cur_diam, " block(s) wide");
            set_out(res, buf);
            return true;
        }
        if sub == "set" {
            if nargs < 2 || nargs > 3 {
                return fail_cmd(res, "Usage: /worldborder set <distance> [time]");
            }
            let dist, ok = parse_f64(args.tokens[2]);
            if !ok || !is_finite(dist) || dist < CMDWB_MIN_DIAMETER || dist > CMDWB_MAX_DIAMETER {
                return fail_cmd(res, "World border diameter must be between 1 and 59999968");
            }
            var time_sec: i32 = 0;
            if nargs == 3 {
                let t, tok_ok = cmdwb_parse_nonneg_i32(args.tokens[3]);
                if !tok_ok {
                    return fail_cmd(res, "World border time must be a non-negative 32-bit integer");
                }
                time_sec = t;
            }
            g_worldborder.diameter = dist;
            res.arg_i32 = cmdwb_diameter_i32(dist);
            var buf: u8[>..] = [];
            if time_sec > 0 {
                format(buf, "Set the world border to ", dist, " block(s) wide over ", time_sec, " second(s)");
            } else {
                format(buf, "Set the world border to ", dist, " block(s) wide");
            }
            set_out(res, buf);
            return true;
        }
        if sub == "add" {
            if nargs < 2 || nargs > 3 {
                return fail_cmd(res, "Usage: /worldborder add <distance> [time]");
            }
            let delta, ok = parse_f64(args.tokens[2]);
            if !ok || !is_finite(delta) || delta < -CMDWB_MAX_DIAMETER || delta > CMDWB_MAX_DIAMETER {
                return fail_cmd(res, "Invalid world border delta");
            }
            var time_sec: i32 = 0;
            if nargs == 3 {
                let t, tok_ok = cmdwb_parse_nonneg_i32(args.tokens[3]);
                if !tok_ok {
                    return fail_cmd(res, "World border time must be a non-negative 32-bit integer");
                }
                time_sec = t;
            }
            if !is_finite(g_worldborder.diameter) {
                return fail_cmd(res, "Resulting world border diameter out of bounds");
            }
            let next = g_worldborder.diameter + delta;
            if !is_finite(next) || next < CMDWB_MIN_DIAMETER || next > CMDWB_MAX_DIAMETER {
                return fail_cmd(res, "Resulting world border diameter out of bounds");
            }
            g_worldborder.diameter = next;
            res.arg_i32 = cmdwb_diameter_i32(next);
            var buf: u8[>..] = [];
            if time_sec > 0 {
                format(buf, "Set the world border to ", next, " block(s) wide over ", time_sec, " second(s)");
            } else {
                format(buf, "Set the world border to ", next, " block(s) wide");
            }
            set_out(res, buf);
            return true;
        }
        if sub == "center" {
            if nargs != 3 {
                return fail_cmd(res, "Usage: /worldborder center <x> <z>");
            }
            let bx, _, bz = sender_pos(pmgr, sender);
            let cx, ox = parse_coord_f64(args.tokens[2], bx);
            let cz, oz = parse_coord_f64(args.tokens[3], bz);
            if !ox || !oz || !is_finite(cx) || !is_finite(cz)
                || cx < -CMDWB_MAX_CENTER || cx > CMDWB_MAX_CENTER
                || cz < -CMDWB_MAX_CENTER || cz > CMDWB_MAX_CENTER {
                return fail_cmd(res, "World border center must be between -29999984 and 29999984");
            }
            let clean_cx = cmdwb_norm_zero(cx);
            let clean_cz = cmdwb_norm_zero(cz);
            g_worldborder.center_x = clean_cx;
            g_worldborder.center_z = clean_cz;
            res.fx = clean_cx;
            res.fz = clean_cz;
            var buf: u8[>..] = [];
            format(buf, "Set the center of the world border to ", clean_cx, ", ", clean_cz);
            set_out(res, buf);
            return true;
        }
        if sub == "damage" {
            if nargs != 3 {
                return fail_cmd(res, "Usage: /worldborder damage <amount|buffer> <value>");
            }
            let dsub = lower_copy32(args.tokens[2]);
            if dsub != "amount" && dsub != "buffer" {
                return fail_cmd(res, "Usage: /worldborder damage <amount|buffer> <value>");
            }
            let v, ok = parse_f64(args.tokens[3]);
            if !ok || !is_finite(v) || v < 0.0 {
                return fail_cmd(res, "Invalid damage value");
            }
            let clean_v = cmdwb_norm_zero(v);
            if dsub == "amount" {
                g_worldborder.damage_amount = clean_v;
                set_out(res, "Set world border damage amount");
                return true;
            }
            g_worldborder.damage_buffer = clean_v;
            set_out(res, "Set world border damage buffer");
            return true;
        }
        if sub == "warning" {
            if nargs != 3 {
                return fail_cmd(res, "Usage: /worldborder warning <distance|time> <value>");
            }
            let wsub = lower_copy32(args.tokens[2]);
            if wsub != "distance" && wsub != "time" {
                return fail_cmd(res, "Usage: /worldborder warning <distance|time> <value>");
            }
            let v, ok = cmdwb_parse_nonneg_i32(args.tokens[3]);
            if !ok {
                return fail_cmd(res, "Invalid warning value");
            }
            if wsub == "distance" {
                g_worldborder.warning_dist = v;
                res.arg_i32 = v;
                set_out(res, "Set world border warning distance");
                return true;
            }
            g_worldborder.warning_time = v;
            res.arg_i32 = v;
            set_out(res, "Set world border warning time");
            return true;
        }
        return fail_cmd(res, "Usage: /worldborder <get|set|add|center|damage|warning> ...");
    }

    // --- /setworldspawn [x y z] [angle] ---------------------------------------------
    if cmd == "setworldspawn" {
        if !check_perm_level(sender, is_console, perms, "setworldspawn", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "setworldspawn"); return true; }
        let bx, by, bz = sender_pos(pmgr, sender);
        var sx = floor(bx) as i32;
        var sy = floor(by) as i32;
        var sz = floor(bz) as i32;
        if nargs >= 3 {
            let nx, ox = parse_coord_int(args.tokens[1], bx);
            let ny, oy = parse_coord_int(args.tokens[2], by);
            let nz, oz = parse_coord_int(args.tokens[3], bz);
            if !ox || !oy || !oz { return fail_cmd(res, "Invalid coordinates for /setworldspawn"); }
            sx = nx;
            sy = ny;
            sz = nz;
        }
        w.spawn_x = sx;
        w.spawn_y = sy;
        w.spawn_z = sz;
        res.x1 = sx;
        res.y1 = sy;
        res.z1 = sz;
        res.dim = sender_dim(pmgr, sender);
        var buf: u8[>..] = [];
        format(buf, "Set the world spawn point to ", sx, ", ", sy, ", ", sz);
        set_out(res, buf);
        return true;
    }

    // --- /data <get|merge|remove|modify> <block|entity|storage> ... -----------------
    if cmd == "data" {
        return dispatch_data(args, nargs, sender, is_console, w, pmgr, perms, res);
    }

    return false;
}

fn data_err(res: CommandResult&, msg: const u8[:]) -> bool {
    res.ok = false;
    set_out(res, msg);
    return false;
}

fn data_block_find(dim: i32, x: i32, y: i32, z: i32, path: const u8[:]) -> i64 {
    if path.len == 0 || path.len > MAX_DATA_KEY_LEN { return -1; }
    for i in g_block_data.entries.len {
        if g_block_data.entries[i].dim == dim && g_block_data.entries[i].x == x && g_block_data.entries[i].y == y && g_block_data.entries[i].z == z && g_block_data.entries[i].key_path == path {
            return i;
        }
    }
    return -1;
}

fn data_f64_to_i32(v: f64) -> i32 {
    let fl = floor(v);
    if fl <= -2147483648.0 { return -2147483648; }
    if fl >= 2147483647.0 { return 2147483647; }
    return fl as i32;
}

fn data_dim_id(dim: i32) -> const u8[:] {
    if dim == world::DIM_NETHER { return "minecraft:the_nether"; }
    if dim == world::DIM_END { return "minecraft:the_end"; }
    return "minecraft:overworld";
}

fn data_is_builtin_block_key(k: const u8[:]) -> bool {
    return k == "id" || k == "x" || k == "y" || k == "z";
}

fn data_parse_block_pos(args: ArgList&, start: i64, sender: const u8[:], pmgr: player::Manager&, res: CommandResult&) -> i32, i32, i32, i32, bool {
    let bx, by, bz = sender_pos(pmgr, sender);
    let x, ox = parse_coord_int(args.tokens[start], bx);
    let y, oy = parse_coord_int(args.tokens[start + 1], by);
    let z, oz = parse_coord_int(args.tokens[start + 2], bz);
    if !ox || !oy || !oz { return 0, 0, 0, 0, data_err(res, "Coordinates must be numbers or ~"); }
    let dim = sender_dim(pmgr, sender);
    let min_y: i32 = if dim == world::DIM_OVERWORLD { -64 } else { 0 };
    let max_y: i32 = if dim == world::DIM_NETHER { 127 } else if dim == world::DIM_END { 255 } else { 319 };
    if x < -30000000 || x >= 30000000 || z < -30000000 || z >= 30000000 || y < min_y || y > max_y {
        return 0, 0, 0, 0, data_err(res, "That position is out of this world!");
    }
    return dim, x, y, z, true;
}

fn data_parse_snbt_number(tok: const u8[:]) -> f64, bool {
    if tok.len == 0 { return 0.0, false; }
    let last = ascii_lower(tok[tok.len - 1]);
    if tok.len > 1 && (last == 'b' || last == 's' || last == 'l' || last == 'f' || last == 'd') {
        let body = tok[..tok.len - 1];
        if last == 'b' || last == 's' {
            let v, ok = parse_strict_i64(body);
            let lim: i64 = if last == 'b' { 127 } else { 32767 };
            if !ok || v < -lim - 1 || v > lim { return 0.0, false; }
            return parse_f64(body);
        }
        if last == 'l' {
            let v, ok = parse_strict_i64(body);
            return if ok { v } else { 0.0 }, ok;
        }
        let fv, ok_f = parse_f64(body);
        return fv, ok_f && fv == fv && (fv - fv) == 0.0;
    }
    let fv, ok_f = parse_f64(tok);
    if ok_f && fv == fv && (fv - fv) == 0.0 { return fv, true; }
    let iv, ok_i = parse_strict_i64(tok);
    return if ok_i { iv } else { 0.0 }, ok_i;
}

fn data_finish_get(label: const u8[:], path: const u8[:], vbuf: const u8[:], is_num: bool, nv: f64, has_scale: bool, scale_tok: const u8[:], is_entity: bool, res: CommandResult&) -> bool {
    var buf: u8[>..] = [];
    if has_scale {
        let scale, ok_sc = parse_f64(scale_tok);
        if !ok_sc || !(scale == scale && (scale - scale) == 0.0) { return fail_cmd(res, "Invalid scale factor"); }
        if !is_num { return fail_cmd(res, "Can't get scaled value of non-numeric tag"); }
        let scaled = nv * scale;
        if !(scaled == scaled && (scaled - scaled) == 0.0) { return fail_cmd(res, "Scaled value overflow"); }
        res.arg_i32 = data_f64_to_i32(scaled);
        res.fx = scaled;
        var sbuf: u8[>..] = [];
        let fl = floor(scaled);
        if scaled >= -2147483647.0 && scaled <= 2147483646.0 && abs(scaled - fl) < 0.000001 {
            format(sbuf, fl as i64);
        } else if scaled >= -2147483647.0 && scaled <= 2147483646.0 && abs(scaled - (fl + 1.0)) < 0.000001 {
            format(sbuf, (fl + 1.0) as i64);
        } else {
            format(sbuf, scaled);
        }
        set_extra(res, sbuf);
        format(buf, label, " ", path, " = ", sbuf, " (scale ", scale, ")");
        set_out(res, buf);
        return true;
    }
    if is_num { res.arg_i32 = data_f64_to_i32(nv); res.fx = nv; }
    set_extra(res, vbuf);
    if is_entity { format(buf, label, " has the following entity data: ", vbuf); } else { format(buf, label, " ", path, " = ", vbuf); }
    set_out(res, buf);
    return true;
}

fn data_append_snbt_key(out: u8[>..]&, key: const u8[:]) {
    var quote = key.len == 0;
    for i in key.len { if !is_brigadier_unquoted_char(key[i]) { quote = true; break; } }
    if !quote { out.append(key); return; }
    out.push('"');
    for i in key.len {
        if key[i] == '\\' || key[i] == '"' { out.push('\\'); }
        out.push(key[i]);
    }
    out.push('"');
}

fn data_extract_snbt_key(s: const u8[:], pos: i64&, out_key: u8[..64]&) -> bool {
    out_key.clear();
    skip_snbt_ws(s, pos);
    if pos >= s.len { return false; }
    if s[pos] == '"' || s[pos] == '\'' {
        let q = s[pos];
        pos++;
        while pos < s.len {
            let c = s[pos];
            if c == '\\' {
                if pos + 1 >= s.len || out_key.len >= MAX_DATA_KEY_LEN { return false; }
                out_key.push(s[pos + 1]);
                pos += 2;
                continue;
            }
            if c == q { pos++; return out_key.len > 0; }
            if out_key.len >= MAX_DATA_KEY_LEN { return false; }
            out_key.push(c);
            pos++;
        }
        return false;
    }
    let ks, ke = parse_snbt_unquoted_token(s, pos);
    if ke <= ks || ke - ks > MAX_DATA_KEY_LEN { return false; }
    for i in ks..ke { out_key.push(s[i]); }
    return true;
}

fn data_upsert_pair(pairs: DataKvPair[>..]&, key: const u8[:], val: const u8[:]) -> bool {
    for i in pairs.len { if pairs[i].key == key { copy_wb_128(pairs[i].val, val); return true; } }
    if pairs.len >= MAX_DATA_COMPOUND_PAIRS { return false; }
    var kv = DataKvPair {};
    copy_wb_64(kv.key, key);
    copy_wb_128(kv.val, val);
    pairs.push(kv);
    return true;
}

fn data_parse_compound_pairs(raw: const u8[:], pairs: DataKvPair[>..]&) -> bool {
    pairs.clear();
    let sk, ok_s = parse_snbt(raw);
    let is_cmp = match sk { Compound => true, _ => false };
    if !ok_s || !is_cmp { return false; }
    var pos: i64 = 0;
    skip_snbt_ws(raw, pos);
    if pos >= raw.len || raw[pos] != '{' { return false; }
    pos++;
    skip_snbt_ws(raw, pos);
    if pos < raw.len && raw[pos] == '}' { return true; }
    loop {
        var key: u8[..64] = "";
        if !data_extract_snbt_key(raw, pos, key) { return false; }
        skip_snbt_ws(raw, pos);
        if pos >= raw.len || raw[pos] != ':' { return false; }
        pos++;
        skip_snbt_ws(raw, pos);
        let vs = pos;
        let _, ok_v = parse_snbt_value(raw, pos, 1);
        if !ok_v || pos <= vs || pos - vs > MAX_DATA_VAL_LEN { return false; }
        if !data_upsert_pair(pairs, key, raw[vs..pos]) { return false; }
        skip_snbt_ws(raw, pos);
        if pos >= raw.len { return false; }
        if raw[pos] == ',' {
            pos++;
            skip_snbt_ws(raw, pos);
            if pos < raw.len && raw[pos] == '}' { return true; }
            continue;
        }
        return raw[pos] == '}';
    }
}

fn data_is_balanced_list(s: const u8[:]) -> bool {
    if s.len < 2 || s[0] != '[' || s[s.len - 1] != ']' { return false; }
    var depth: i32 = 0;
    var q:     u8  = 0;
    var esc = false;
    for i in s.len {
        let c = s[i];
        if esc { esc = false; continue; }
        if q != 0 { if c == '\\' { esc = true; } else if c == q { q = 0; } continue; }
        if c == '"' || c == '\'' { q = c; } else if c == '[' { depth++; } else if c == ']' {
            depth--;
            if depth < 0 || (depth == 0 && i != s.len - 1) { return false; }
        }
    }
    return depth == 0 && q == 0 && !esc;
}

fn data_format_storage_compound(sid: const u8[:], out: u8[>..]&) -> i32 {
    out.clear();
    out.push('{');
    var count: i32 = 0;
    for i in g_data_storage.entries.len {
        if eq_ci(g_data_storage.entries[i].storage_id, sid) {
            if count > 0 { out.push(','); }
            data_append_snbt_key(out, g_data_storage.entries[i].key_path);
            out.push(':');
            out.append(g_data_storage.entries[i].value_snbt);
            count++;
        }
    }
    out.push('}');
    return count;
}

fn data_format_block_compound(w: world::World&, dim: i32, x: i32, y: i32, z: i32, out: u8[>..]&) -> u16, i32 {
    let bid = world::get_block_dim(w, dim, x, y, z);
    var bname: u8[>..] = [];
    blocks::append_name(bid, bname);
    out.clear();
    format(out, "{id:\"", bname, "\",x:", x, ",y:", y, ",z:", z);
    var count: i32 = 4;
    for i in g_block_data.entries.len {
        if g_block_data.entries[i].dim == dim && g_block_data.entries[i].x == x && g_block_data.entries[i].y == y && g_block_data.entries[i].z == z && !data_is_builtin_block_key(g_block_data.entries[i].key_path) {
            out.push(',');
            data_append_snbt_key(out, g_block_data.entries[i].key_path);
            out.push(':');
            out.append(g_block_data.entries[i].value_snbt);
            count++;
        }
    }
    out.push('}');
    return bid, count;
}

fn data_read_block_field(w: world::World&, dim: i32, x: i32, y: i32, z: i32, path: const u8[:], out: u8[>..]&) -> u16, bool, bool, f64 {
    let bid = world::get_block_dim(w, dim, x, y, z);
    out.clear();
    if path == "id" { var bname: u8[>..] = []; blocks::append_name(bid, bname); format(out, "\"", bname, "\""); return bid, true, false, 0.0; }
    if path == "x" { format(out, x); let v: f64 = x; return bid, true, true, v; }
    if path == "y" { format(out, y); let v: f64 = y; return bid, true, true, v; }
    if path == "z" { format(out, z); let v: f64 = z; return bid, true, true, v; }
    let idx = data_block_find(dim, x, y, z, path);
    if idx < 0 { return bid, false, false, 0.0; }
    out.append(g_block_data.entries[idx].value_snbt);
    let nv, is_num = data_parse_snbt_number(out);
    return bid, true, is_num, nv;
}

fn data_format_player_compound(pmgr: player::Manager&, pidx: i64, out: u8[>..]&) {
    let slot_i: i32         = pmgr.players[pidx].selected_slot;
    let air_i:  i32         = pmgr.players[pidx].air_supply;
    let og:     const u8[:] = if pmgr.players[pidx].on_ground { "1b" } else { "0b" };
    var p1: u8[>..] = [];
    var p2: u8[>..] = [];
    var p3: u8[>..] = [];
    format(p1, "{Pos:[", pmgr.players[pidx].x, "d,", pmgr.players[pidx].y, "d,", pmgr.players[pidx].z, "d],Health:", pmgr.players[pidx].health, "f");
    format(p2, ",foodLevel:", pmgr.players[pidx].hunger_state.food, ",playerGameType:", pmgr.players[pidx].gamemode, ",SelectedItemSlot:", slot_i, ",XpLevel:", pmgr.players[pidx].xp_state.level);
    format(p3, ",Air:", air_i, "s,Fire:", pmgr.players[pidx].fire_ticks, "s,OnGround:", og, ",Dimension:\"", data_dim_id(pmgr.players[pidx].dim), "\"}");
    out.clear();
    out.append(p1);
    out.append(p2);
    out.append(p3);
}

fn data_read_player_field(pmgr: player::Manager&, pidx: i64, path: const u8[:], out: u8[>..]&) -> bool, bool, f64 {
    out.clear();
    if path == "Pos" { format(out, "[", pmgr.players[pidx].x, "d,", pmgr.players[pidx].y, "d,", pmgr.players[pidx].z, "d]"); return true, false, 0.0; }
    if path == "Pos[0]" { format(out, pmgr.players[pidx].x, "d"); return true, true, pmgr.players[pidx].x; }
    if path == "Pos[1]" { format(out, pmgr.players[pidx].y, "d"); return true, true, pmgr.players[pidx].y; }
    if path == "Pos[2]" { format(out, pmgr.players[pidx].z, "d"); return true, true, pmgr.players[pidx].z; }
    if path == "Health" { format(out, pmgr.players[pidx].health, "f"); let v: f64 = pmgr.players[pidx].health; return true, true, v; }
    if path == "foodLevel" { format(out, pmgr.players[pidx].hunger_state.food); let v: f64 = pmgr.players[pidx].hunger_state.food; return true, true, v; }
    if path == "playerGameType" { format(out, pmgr.players[pidx].gamemode); let v: f64 = pmgr.players[pidx].gamemode; return true, true, v; }
    if path == "SelectedItemSlot" { let si: i32 = pmgr.players[pidx].selected_slot; format(out, si); let v: f64 = si; return true, true, v; }
    if path == "XpLevel" { format(out, pmgr.players[pidx].xp_state.level); let v: f64 = pmgr.players[pidx].xp_state.level; return true, true, v; }
    if path == "Air" { let ai: i32 = pmgr.players[pidx].air_supply; format(out, ai, "s"); let v: f64 = ai; return true, true, v; }
    if path == "Fire" { format(out, pmgr.players[pidx].fire_ticks, "s"); let v: f64 = pmgr.players[pidx].fire_ticks; return true, true, v; }
    if path == "OnGround" { let og = pmgr.players[pidx].on_ground; out.append(if og { "1b" } else { "0b" }); return true, true, if og { 1.0 } else { 0.0 }; }
    if path == "Dimension" { format(out, "\"", data_dim_id(pmgr.players[pidx].dim), "\""); return true, false, 0.0; }
    return false, false, 0.0;
}

fn data_resolve_single_player(pmgr: player::Manager&, sender: const u8[:], token: const u8[:], res: CommandResult&) -> i64 {
    let targets, ok_sel = resolve_targets(pmgr, sender, token);
    if !ok_sel { let _ = data_err(res, "Invalid entity selector"); return -1; }
    if targets.indices.len == 0 { let _ = data_err(res, "No entity was found"); return -1; }
    if targets.indices.len > 1 { let _ = data_err(res, "Only one entity is allowed, but the provided selector allows more than one"); return -1; }
    return targets.indices[0];
}

fn data_kv_set(is_block: bool, sid: const u8[:], dim: i32, x: i32, y: i32, z: i32, key: const u8[:], val: const u8[:], res: CommandResult&) -> bool {
    if key.len == 0 || key.len > MAX_DATA_KEY_LEN { return data_err(res, if is_block { "Block key path must be 1..64 bytes" } else { "Storage key path must be 1..64 bytes" }); }
    if is_block && data_is_builtin_block_key(key) { return data_err(res, "Cannot modify read-only block metadata field"); }
    if val.len == 0 || val.len > MAX_DATA_VAL_LEN { return data_err(res, "Data value must be 1..128 bytes"); }
    if is_block {
        let idx = data_block_find(dim, x, y, z, key);
        if idx >= 0 { copy_wb_128(g_block_data.entries[idx].value_snbt, val); return true; }
        if g_block_data.entries.len >= MAX_BLOCK_DATA_ENTRIES { return data_err(res, "Block data limit reached (256 entries)"); }
        var rec = BlockDataEntry { dim: dim, x: x, y: y, z: z };
        copy_wb_64(rec.key_path, key);
        copy_wb_128(rec.value_snbt, val);
        g_block_data.entries.push(rec);
        return true;
    }
    let idx = data_storage_find(sid, key);
    if idx >= 0 { copy_wb_128(g_data_storage.entries[idx].value_snbt, val); return true; }
    if g_data_storage.entries.len >= MAX_DATA_STORAGE_ENTRIES { return data_err(res, "Storage data limit reached (256 entries)"); }
    var rec = DataStorageEntry {};
    copy_wb_64(rec.storage_id, sid);
    copy_wb_64(rec.key_path, key);
    copy_wb_128(rec.value_snbt, val);
    g_data_storage.entries.push(rec);
    return true;
}

fn data_kv_merge_snbt(is_block: bool, sid: const u8[:], dim: i32, x: i32, y: i32, z: i32, raw: const u8[:], res: CommandResult&) -> bool {
    var pairs: DataKvPair[>..] = [];
    if !data_parse_compound_pairs(raw, pairs) { return data_err(res, "Invalid SNBT compound for /data merge"); }
    if pairs.len == 0 { return data_err(res, "Nothing changed. The specified properties already have these values"); }
    var mut_cnt: i64 = 0;
    var needed:  i64 = 0;
    for i in pairs.len {
        if is_block && data_is_builtin_block_key(pairs[i].key) { continue; }
        mut_cnt++;
        let found = if is_block { data_block_find(dim, x, y, z, pairs[i].key) } else { data_storage_find(sid, pairs[i].key) };
        if found < 0 { needed++; }
    }
    if is_block && mut_cnt == 0 { return data_err(res, "Cannot modify read-only block metadata field"); }
    if is_block && g_block_data.entries.len + needed > MAX_BLOCK_DATA_ENTRIES { return data_err(res, "Block data limit reached (256 entries)"); }
    if !is_block && g_data_storage.entries.len + needed > MAX_DATA_STORAGE_ENTRIES { return data_err(res, "Storage data limit reached (256 entries)"); }
    for i in pairs.len {
        if is_block && data_is_builtin_block_key(pairs[i].key) { continue; }
        if !data_kv_set(is_block, sid, dim, x, y, z, pairs[i].key, pairs[i].val, res) { return false; }
    }
    return true;
}

fn data_kv_remove(is_block: bool, sid: const u8[:], dim: i32, x: i32, y: i32, z: i32, key: const u8[:], res: CommandResult&) -> bool {
    if key.len == 0 || key.len > MAX_DATA_KEY_LEN { return data_err(res, if is_block { "Block key path must be 1..64 bytes" } else { "Storage key path must be 1..64 bytes" }); }
    if is_block {
        let idx = data_block_find(dim, x, y, z, key);
        if idx < 0 { return data_err(res, "Nothing changed. The specified properties already have these values"); }
        let last = g_block_data.entries.len - 1;
        if idx != last { g_block_data.entries[idx] = g_block_data.entries[last]; }
        let _ = g_block_data.entries.pop();
        return true;
    }
    let idx = data_storage_find(sid, key);
    if idx < 0 { return data_err(res, "Nothing changed. The specified properties already have these values"); }
    let last = g_data_storage.entries.len - 1;
    if idx != last { g_data_storage.entries[idx] = g_data_storage.entries[last]; }
    let _ = g_data_storage.entries.pop();
    return true;
}

fn data_unquote_snbt_string(raw: const u8[:], out: u8[>..]&) {
    out.clear();
    if raw.len >= 2 && (raw[0] == '"' || raw[0] == '\'') && raw[raw.len - 1] == raw[0] {
        var i: i64 = 1;
        while i < raw.len - 1 {
            if raw[i] == '\\' && i + 1 < raw.len - 1 {
                out.push(raw[i + 1]);
                i += 2;
                continue;
            }
            out.push(raw[i]);
            i++;
        }
        return;
    }
    out.append(raw);
}

fn data_quote_snbt_string(raw: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    out.push('"');
    for i in raw.len {
        if raw[i] == '\\' || raw[i] == '"' {
            if out.len + 2 >= MAX_DATA_VAL_LEN { return false; }
            out.push('\\');
        }
        if out.len + 1 >= MAX_DATA_VAL_LEN { return false; }
        out.push(raw[i]);
    }
    out.push('"');
    return out.len <= MAX_DATA_VAL_LEN;
}

fn data_resolve_modify_source(args: ArgList&, si: i64, end_idx: i64, sender: const u8[:], w: world::World&, pmgr: player::Manager&, out: u8[>..]&, res: CommandResult&) -> bool {
    out.clear();
    if si > end_idx { return data_err(res, "Usage: /data modify ... <from|string> <storage|block|entity> ..."); }
    let skind = lower_copy32(args.tokens[si]);
    if skind == "storage" && (end_idx == si + 1 || end_idx == si + 2) {
        let sid = args.tokens[si + 1];
        if sid.len == 0 || sid.len > MAX_DATA_KEY_LEN { return data_err(res, "Storage ID must be 1..64 bytes"); }
        if end_idx == si + 1 { let _ = data_format_storage_compound(sid, out); } else {
            let idx = data_storage_find(sid, args.tokens[si + 2]);
            if idx < 0 { return data_err(res, "Found no elements matching path"); }
            out.append(g_data_storage.entries[idx].value_snbt);
        }
    } else if skind == "block" && (end_idx == si + 3 || end_idx == si + 4) {
        let sdim, sx, sy, sz, ok_p = data_parse_block_pos(args, si + 1, sender, pmgr, res);
        if !ok_p { return false; }
        if end_idx == si + 3 { let _, _ = data_format_block_compound(w, sdim, sx, sy, sz, out); } else {
            let _, found, _, _ = data_read_block_field(w, sdim, sx, sy, sz, args.tokens[si + 4], out);
            if !found { return data_err(res, "Found no elements matching path"); }
        }
    } else if skind == "entity" && (end_idx == si + 1 || end_idx == si + 2) {
        let pidx = data_resolve_single_player(pmgr, sender, args.tokens[si + 1], res);
        if pidx < 0 { return false; }
        if end_idx == si + 1 { data_format_player_compound(pmgr, pidx, out); } else {
            let found, _, _ = data_read_player_field(pmgr, pidx, args.tokens[si + 2], out);
            if !found { return data_err(res, "Found no elements matching path"); }
        }
    } else {
        return data_err(res, "Usage: /data modify ... <from|string> <storage|block|entity> ...");
    }
    return true;
}

fn data_resolve_modify_value(args: ArgList&, nargs: i64, mi: i64, sender: const u8[:], w: world::World&, pmgr: player::Manager&, out: u8[>..]&, res: CommandResult&) -> bool {
    out.clear();
    if mi > nargs { return data_err(res, "Expected 'value', 'from', or 'string' in /data modify"); }
    let mode = lower_copy32(args.tokens[mi]);
    if mode == "value" {
        if nargs != mi + 1 { return data_err(res, "Usage: /data modify ... <set|append|prepend|insert <idx>|merge> value <val>"); }
        let raw = args.tokens[mi + 1];
        if raw.len == 0 || raw.len > MAX_DATA_VAL_LEN { return data_err(res, "Data value must be 1..128 bytes"); }
        out.append(raw);
        return true;
    }
    if mode == "from" {
        if !data_resolve_modify_source(args, mi + 1, nargs, sender, w, pmgr, out, res) { return false; }
        if out.len > MAX_DATA_VAL_LEN { return data_err(res, "Data value exceeds 128-byte limit"); }
        return true;
    }
    if mode == "string" {
        if mi + 2 > nargs { return data_err(res, "Usage: /data modify ... string <storage|block|entity> ... [start] [end]"); }
        let si = mi + 1;
        let skind = lower_copy32(args.tokens[si]);
        let min_src_end: i64 = if skind == "block" { si + 3 } else if skind == "storage" || skind == "entity" { si + 1 } else { -1 };
        if min_src_end < 0 || nargs < min_src_end { return data_err(res, "Usage: /data modify ... string <storage|block|entity> ... [start] [end]"); }
        var src_end = nargs;
        var has_start = false;
        var has_end = false;
        var s_idx: i64 = 0;
        var e_idx: i64 = 0;
        if nargs >= min_src_end + 2 {
            let v2, ok2 = parse_strict_i64(args.tokens[nargs]);
            let v1, ok1 = parse_strict_i64(args.tokens[nargs - 1]);
            if ok1 && ok2 && nargs - 2 >= min_src_end && nargs - 2 <= min_src_end + 1 {
                src_end = nargs - 2;
                has_start = true;
                has_end = true;
                s_idx = v1;
                e_idx = v2;
            }
        }
        if !has_start && nargs >= min_src_end + 1 {
            let v1, ok1 = parse_strict_i64(args.tokens[nargs]);
            if ok1 && nargs - 1 >= min_src_end && nargs - 1 <= min_src_end + 1 {
                src_end = nargs - 1;
                has_start = true;
                s_idx = v1;
            }
        }
        var raw_src: u8[>..] = [];
        if !data_resolve_modify_source(args, si, src_end, sender, w, pmgr, raw_src, res) { return false; }
        var plain: u8[>..] = [];
        data_unquote_snbt_string(raw_src, plain);
        let plen = plain.len;
        var lo: i64 = 0;
        var hi: i64 = plen;
        if has_start {
            lo = if s_idx < 0 { plen + s_idx } else { s_idx };
            if lo < 0 { lo = 0; }
            if lo > plen { lo = plen; }
        }
        if has_end {
            hi = if e_idx < 0 { plen + e_idx } else { e_idx };
            if hi < 0 { hi = 0; }
            if hi > plen { hi = plen; }
        }
        if lo > hi { return data_err(res, "Invalid substring range"); }
        if !data_quote_snbt_string(plain[lo..hi], out) { return data_err(res, "Data value exceeds 128-byte limit"); }
        return true;
    }
    return data_err(res, "Expected 'value', 'from', or 'string' in /data modify");
}

fn data_insert_into_list(cur: const u8[:], has_cur: bool, insert_idx: i64, src: const u8[:], out: u8[>..]&, res: CommandResult&) -> bool {
    out.clear();
    if !has_cur {
        if insert_idx != 0 && insert_idx != -1 { return data_err(res, "Invalid list index"); }
        if src.len + 2 > MAX_DATA_VAL_LEN { return data_err(res, "Data value exceeds 128-byte limit"); }
        out.push('['); out.append(src); out.push(']');
        return true;
    }
    if !data_is_balanced_list(cur) { return data_err(res, "Target path is not a list"); }
    var pfx: i64 = 1;
    skip_snbt_ws(cur, pfx);
    if pfx + 1 < cur.len - 1 && cur[pfx + 1] == ';' && (cur[pfx] == 'B' || cur[pfx] == 'I' || cur[pfx] == 'L') { pfx += 2; } else { pfx = 1; }
    var starts: i64[>..] = [];
    var ends:   i64[>..] = [];
    var pos = pfx;
    let body_end = cur.len - 1;
    skip_snbt_ws(cur, pos);
    while pos < body_end {
        let es = pos;
        var depth: i32 = 0;
        var q:     u8  = 0;
        var esc = false;
        while pos < body_end {
            let c = cur[pos];
            if esc { esc = false; pos++; continue; }
            if q != 0 {
                if c == '\\' { esc = true; } else if c == q { q = 0; }
                pos++;
                continue;
            }
            if c == '"' || c == '\'' { q = c; }
            else if c == '[' || c == '{' { depth++; }
            else if c == ']' || c == '}' { depth--; }
            else if c == ',' && depth == 0 { break; }
            pos++;
        }
        var ee = pos;
        while ee > es && (cur[ee - 1] == ' ' || cur[ee - 1] == '\t') { ee--; }
        starts.push(es);
        ends.push(ee);
        if pos < body_end && cur[pos] == ',' { pos++; }
        skip_snbt_ws(cur, pos);
    }
    let cnt = starts.len;
    var norm = insert_idx;
    if norm < 0 { norm = cnt + norm + 1; }
    if norm < 0 || norm > cnt { return data_err(res, "Invalid list index"); }
    out.append(cur[..pfx]);
    var wrote: i64 = 0;
    for i in cnt + 1 {
        if i == norm {
            if wrote > 0 { out.push(','); }
            out.append(src);
            wrote++;
        }
        if i < cnt {
            if wrote > 0 { out.push(','); }
            out.append(cur[starts[i]..ends[i]]);
            wrote++;
        }
        if out.len >= MAX_DATA_VAL_LEN { return data_err(res, "Data value exceeds 128-byte limit"); }
    }
    out.push(']');
    if out.len > MAX_DATA_VAL_LEN { return data_err(res, "Data value exceeds 128-byte limit"); }
    return true;
}

fn data_apply_modify_op(action: const u8[:], has_cur: bool, cur: const u8[:], src: const u8[:], insert_idx: i64, out: u8[>..]&, res: CommandResult&) -> bool {
    out.clear();
    if action == "set" {
        if src.len == 0 || src.len > MAX_DATA_VAL_LEN { return data_err(res, "Data value must be 1..128 bytes"); }
        out.append(src);
        return true;
    }
    if action == "insert" {
        return data_insert_into_list(cur, has_cur, insert_idx, src, out, res);
    }
    if action == "append" || action == "prepend" {
        if !has_cur {
            if src.len + 2 > MAX_DATA_VAL_LEN { return data_err(res, "Data value exceeds 128-byte limit"); }
            out.push('['); out.append(src); out.push(']');
            return true;
        }
        if !data_is_balanced_list(cur) { return data_err(res, "Target path is not a list"); }
        var pfx: i64 = 1;
        skip_snbt_ws(cur, pfx);
        if pfx + 1 < cur.len - 1 && cur[pfx + 1] == ';' && (cur[pfx] == 'B' || cur[pfx] == 'I' || cur[pfx] == 'L') { pfx += 2; } else { pfx = 1; }
        var is_pos = pfx;
        skip_snbt_ws(cur, is_pos);
        var ie_pos = cur.len - 1;
        while ie_pos > is_pos && (cur[ie_pos - 1] == ' ' || cur[ie_pos - 1] == '\t') { ie_pos--; }
        let ilen = ie_pos - is_pos;
        let sep: i64 = if ilen > 0 { 1 } else { 0 };
        if pfx + ilen + sep + src.len + 1 > MAX_DATA_VAL_LEN { return data_err(res, "Data value exceeds 128-byte limit"); }
        out.append(cur[..pfx]);
        if ilen == 0 { out.append(src); } else if action == "append" { out.append(cur[is_pos..ie_pos]); out.push(','); out.append(src); } else { out.append(src); out.push(','); out.append(cur[is_pos..ie_pos]); }
        out.push(']');
        return true;
    }
    if action == "merge" {
        var sp: DataKvPair[>..] = [];
        if !data_parse_compound_pairs(src, sp) { return data_err(res, "Expected SNBT compound for merge"); }
        var dp: DataKvPair[>..] = [];
        if has_cur && !data_parse_compound_pairs(cur, dp) { return data_err(res, "Target path is not a compound"); }
        for i in sp.len { if !data_upsert_pair(dp, sp[i].key, sp[i].val) { return data_err(res, "Compound merge exceeded key limit"); } }
        out.push('{');
        for i in dp.len {
            if i > 0 { out.push(','); }
            data_append_snbt_key(out, dp[i].key);
            out.push(':');
            out.append(dp[i].val);
            if out.len >= MAX_DATA_VAL_LEN { return data_err(res, "Data value exceeds 128-byte limit"); }
        }
        out.push('}');
        return true;
    }
    return data_err(res, "Expected 'set', 'append', 'prepend', 'insert', or 'merge' in /data modify");
}

fn data_kv_modify(is_block: bool, sid: const u8[:], dim: i32, x: i32, y: i32, z: i32, key_idx: i64, args: ArgList&, nargs: i64, sender: const u8[:], w: world::World&, pmgr: player::Manager&, res: CommandResult&) -> bool {
    let key = args.tokens[key_idx];
    if key.len == 0 || key.len > MAX_DATA_KEY_LEN { return data_err(res, if is_block { "Block key path must be 1..64 bytes" } else { "Storage key path must be 1..64 bytes" }); }
    if is_block && data_is_builtin_block_key(key) { return data_err(res, "Cannot modify read-only block metadata field"); }
    let action = lower_copy32(args.tokens[key_idx + 1]);
    var mi = key_idx + 2;
    var insert_idx: i64 = 0;
    if action == "insert" {
        if mi > nargs { return data_err(res, "Expected integer index after 'insert' in /data modify"); }
        let parsed_i, ok_i = parse_strict_i64(args.tokens[mi]);
        if !ok_i { return data_err(res, "Expected integer index after 'insert' in /data modify"); }
        insert_idx = parsed_i;
        mi++;
    }
    var src_val: u8[>..] = [];
    if !data_resolve_modify_value(args, nargs, mi, sender, w, pmgr, src_val, res) { return false; }
    let idx = if is_block { data_block_find(dim, x, y, z, key) } else { data_storage_find(sid, key) };
    var cur: u8[>..] = [];
    if idx >= 0 {
        if is_block { cur.append(g_block_data.entries[idx].value_snbt); } else { cur.append(g_data_storage.entries[idx].value_snbt); }
    }
    var next_val: u8[>..] = [];
    if !data_apply_modify_op(action, idx >= 0, cur, src_val, insert_idx, next_val, res) { return false; }
    if !data_kv_set(is_block, sid, dim, x, y, z, key, next_val, res) { return false; }
    set_extra(res, next_val);
    return true;
}

fn dispatch_data_kv(is_block: bool, op: const u8[:], args: ArgList&, nargs: i64, sender: const u8[:], w: world::World&, pmgr: player::Manager&, res: CommandResult&) -> bool {
    let base: i64 = if is_block { 5 } else { 3 };
    if nargs < base { return fail_cmd(res, "Usage: /data <get|merge|remove|modify> <block|storage> ..."); }
    let sid: const u8[:] = args.tokens[3];
    var dim: i32     = 0;
    var x:   i32     = 0;
    var y:   i32     = 0;
    var z:   i32     = 0;
    var lbl: u8[>..] = [];
    if is_block {
        let pd, px, py, pz, ok_p = data_parse_block_pos(args, 3, sender, pmgr, res);
        if !ok_p { return true; }
        dim = pd; x = px; y = py; z = pz;
        res.x1 = x; res.y1 = y; res.z1 = z; res.dim = dim;
        format(lbl, x, ", ", y, ", ", z);
    } else {
        if sid.len == 0 || sid.len > MAX_DATA_KEY_LEN { return fail_cmd(res, "Storage ID must be 1..64 bytes"); }
        format(lbl, "Storage ", sid);
    }
    var buf: u8[>..] = [];
    if op == "get" && nargs == base {
        var snbt: u8[>..] = [];
        if is_block {
            let bid, cnt = data_format_block_compound(w, dim, x, y, z, snbt);
            res.block_id = bid; res.arg_i32 = cnt;
            format(buf, lbl, " has the following block data: ", snbt);
        } else {
            res.arg_i32 = data_format_storage_compound(sid, snbt);
            format(buf, lbl, " has the following contents: ", snbt);
        }
        set_extra(res, snbt);
        set_out(res, buf);
        return true;
    }
    if op == "get" && (nargs == base + 1 || nargs == base + 2) {
        let path = args.tokens[base + 1];
        if path.len == 0 || path.len > MAX_DATA_KEY_LEN { return fail_cmd(res, if is_block { "Block key path must be 1..64 bytes" } else { "Storage key path must be 1..64 bytes" }); }
        var vbuf: u8[>..] = [];
        var is_num = false;
        var nv: f64 = 0.0;
        if is_block {
            let bid, found, b_num, b_nv = data_read_block_field(w, dim, x, y, z, path, vbuf);
            res.block_id = bid;
            if !found { return fail_cmd(res, "Found no elements matching path"); }
            is_num = b_num; nv = b_nv;
        } else {
            let idx = data_storage_find(sid, path);
            if idx < 0 { return fail_cmd(res, "Found no elements matching path"); }
            vbuf.append(g_data_storage.entries[idx].value_snbt);
            let s_nv, s_num = data_parse_snbt_number(vbuf);
            is_num = s_num; nv = s_nv;
        }
        if nargs == base + 2 { return data_finish_get(lbl, path, vbuf, is_num, nv, true, args.tokens[base + 2], false, res); }
        return data_finish_get(lbl, path, vbuf, is_num, nv, false, "", false, res);
    }
    if is_block { res.block_id = world::get_block_dim(w, dim, x, y, z); }
    var ok_mut = false;
    var is_rem = false;
    if op == "merge" && nargs == base + 1 {
        if !data_kv_merge_snbt(is_block, sid, dim, x, y, z, args.tokens[base + 1], res) { return true; }
        ok_mut = true;
    } else if op == "merge" && nargs == base + 2 {
        if !data_kv_set(is_block, sid, dim, x, y, z, args.tokens[base + 1], args.tokens[base + 2], res) { return true; }
        ok_mut = true;
    } else if op == "remove" && nargs == base + 1 {
        if !data_kv_remove(is_block, sid, dim, x, y, z, args.tokens[base + 1], res) { return true; }
        ok_mut = true; is_rem = true;
    } else if op == "modify" && nargs >= base + 4 {
        if !data_kv_modify(is_block, sid, dim, x, y, z, base + 1, args, nargs, sender, w, pmgr, res) { return true; }
        ok_mut = true;
    }
    if !ok_mut { return fail_cmd(res, "Usage: /data <get|merge|remove|modify> <block|storage> ..."); }
    if is_block { format(buf, "Modified block data of ", lbl); set_out(res, buf); } else { set_out(res, if is_rem { "Removed storage data" } else { "Modified storage data" }); }
    return true;
}

fn dispatch_data_entity(op: const u8[:], args: ArgList&, nargs: i64, sender: const u8[:], pmgr: player::Manager&, res: CommandResult&) -> bool {
    let pidx = data_resolve_single_player(pmgr, sender, args.tokens[3], res);
    if pidx < 0 { return true; }
    set_target(res, pmgr.players[pidx].username);
    if op == "merge" || op == "remove" || op == "modify" {
        if nargs < 4 { return fail_cmd(res, "Usage: /data <get|merge|remove|modify> entity <target> ..."); }
        return fail_cmd(res, "Cannot modify player data");
    }
    if op == "get" && nargs == 3 {
        var snbt: u8[>..] = [];
        data_format_player_compound(pmgr, pidx, snbt);
        res.arg_i32 = 10;
        set_extra(res, snbt);
        var buf: u8[>..] = [];
        format(buf, pmgr.players[pidx].username, " has the following entity data: ", snbt);
        set_out(res, buf);
        return true;
    }
    if op == "get" && (nargs == 4 || nargs == 5) {
        let path = args.tokens[4];
        if path.len == 0 || path.len > MAX_DATA_KEY_LEN { return fail_cmd(res, "Entity NBT path must be 1..64 bytes"); }
        var vbuf: u8[>..] = [];
        let found, is_num, nv = data_read_player_field(pmgr, pidx, path, vbuf);
        if !found { return fail_cmd(res, "Found no elements matching path"); }
        if nargs == 5 { return data_finish_get(pmgr.players[pidx].username, path, vbuf, is_num, nv, true, args.tokens[5], true, res); }
        return data_finish_get(pmgr.players[pidx].username, path, vbuf, is_num, nv, false, "", true, res);
    }
    return fail_cmd(res, "Usage: /data <get|merge|remove|modify> entity <target> [path] [scale]");
}

fn dispatch_data(args: ArgList&, nargs: i64, sender: const u8[:], is_console: bool, w: world::World&, pmgr: player::Manager&, perms: permission::Engine&, res: CommandResult&) -> bool {
    if !check_perm_level(sender, is_console, perms, "data", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "data"); return true; }
    if nargs < 3 { return fail_cmd(res, "Usage: /data <get|merge|remove|modify> <block|entity|storage> ..."); }
    let op = lower_copy32(args.tokens[1]);
    if op != "get" && op != "merge" && op != "remove" && op != "modify" { return fail_cmd(res, "Usage: /data <get|merge|remove|modify> <block|entity|storage> ..."); }
    let kind = lower_copy32(args.tokens[2]);
    if kind == "storage" { return dispatch_data_kv(false, op, args, nargs, sender, w, pmgr, res); }
    if kind == "block" { return dispatch_data_kv(true, op, args, nargs, sender, w, pmgr, res); }
    if kind == "entity" { return dispatch_data_entity(op, args, nargs, sender, pmgr, res); }
    return fail_cmd(res, "Expected 'block', 'entity', or 'storage' target in /data");
}

// Parse Vanilla 26.3 tick duration token: plain integer, <n>t (ticks), <n>s (seconds * 20), <n>d (days * 24000).

fn parse_tick_duration(tok: const u8[:]) -> i32, bool {
    if tok.len == 0 { return 0, false; }
    let last = ascii_lower(tok[tok.len - 1]);
    var mult: f64 = 1.0;
    var num_slice = tok;
    if last == 't' {
        mult = 1.0;
        num_slice = tok[..tok.len - 1];
    } else if last == 's' {
        mult = 20.0;
        num_slice = tok[..tok.len - 1];
    } else if last == 'd' {
        mult = 24000.0;
        num_slice = tok[..tok.len - 1];
    }
    if num_slice.len == 0 { return 0, false; }
    let v, ok = parse_f64(num_slice);
    if !ok || v <= 0.0 { return 0, false; }
    let total = v * mult;
    if total < 1.0 || total > 2147483647.0 { return 0, false; }
    return (total + 0.000001) as i32, true;
}
