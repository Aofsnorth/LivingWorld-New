// World block & tick manipulation commands (/setblock, /fill, /tick).
namespace command;

import std;
import math;
import gameplay.blocks;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser;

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

var g_worldborder = WorldBorderState {};
var g_data_storage = DataStorageStore {};

fn reset_world_cmd_state() {
    g_worldborder = WorldBorderState {};
    g_data_storage.entries.clear();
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
    for i in g_data_storage.entries.len {
        if eq_ci(g_data_storage.entries[i].storage_id, sid) && g_data_storage.entries[i].key_path == path {
            return i;
        }
    }
    return -1;
}

fn dispatch_world_blocks(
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
    // --- /setblock ------------------------------------------------------------------
    if cmd == "setblock" {
        if !check_perm_level(sender, is_console, perms, "setblock", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "setblock"); return true; }
        if nargs < 4 {
            res.ok = false;
            set_out(res, "Usage: /setblock <x> <y> <z> <block> [replace|keep|destroy]");
            return true;
        }
        let bx, by, bz = sender_pos(pmgr, sender);
        let x, ox = parse_coord_int(args.tokens[1], bx);
        let y, oy = parse_coord_int(args.tokens[2], by);
        let z, oz = parse_coord_int(args.tokens[3], bz);
        if !ox || !oy || !oz {
            res.ok = false;
            set_out(res, "Coordinates must be numbers or ~");
            return true;
        }
        let bid, ok_b = resolve_block_name(args.tokens[4]);
        if !ok_b {
            res.ok = false;
            set_out(res, "Unknown block name");
            return true;
        }
        var mode: u8[..32] = "replace";
        if nargs >= 5 {
            mode = lower_copy32(args.tokens[5]);
            if mode != "replace" && mode != "keep" && mode != "destroy" {
                res.ok = false;
                set_out(res, "Usage: /setblock <x> <y> <z> <block> [replace|keep|destroy]");
                return true;
            }
        }
        let old_bid = world::get_block(w, x, y, z);
        if mode == "keep" && old_bid != blocks::AIR {
            res.ok = false;
            set_out(res, "Block already occupied (keep mode)");
            return true;
        }
        if mode == "replace" && old_bid == bid {
            res.ok = false;
            set_out(res, "Could not set the block");
            return true;
        }
        world::set_block(w, x, y, z, bid);
        res.action = CommandActionKind.SetBlock;
        res.x1 = x;
        res.y1 = y;
        res.z1 = z;
        res.block_id = bid;
        var buf: u8[>..] = [];
        format(buf, "Set block at ", x, " ", y, " ", z);
        set_out(res, buf);
        return true;
    }

    // --- /fill ----------------------------------------------------------------------
    if cmd == "fill" {
        if !check_perm_level(sender, is_console, perms, "fill", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "fill"); return true; }
        if nargs < 7 {
            res.ok = false;
            set_out(res, "Usage: /fill <x1> <y1> <z1> <x2> <y2> <z2> <block> [replace|keep|destroy|hollow|outline]");
            return true;
        }
        let bx, by, bz = sender_pos(pmgr, sender);
        let ax, o1 = parse_coord_int(args.tokens[1], bx);
        let ay, o2 = parse_coord_int(args.tokens[2], by);
        let az, o3 = parse_coord_int(args.tokens[3], bz);
        let cx, o4 = parse_coord_int(args.tokens[4], bx);
        let cy, o5 = parse_coord_int(args.tokens[5], by);
        let cz, o6 = parse_coord_int(args.tokens[6], bz);
        if !o1 || !o2 || !o3 || !o4 || !o5 || !o6 {
            res.ok = false;
            set_out(res, "Coordinates must be numbers or ~");
            return true;
        }
        let bid, ok_b = resolve_block_name(args.tokens[7]);
        if !ok_b {
            res.ok = false;
            set_out(res, "Unknown block name");
            return true;
        }
        var mode: u8[..32] = "replace";
        if nargs >= 8 {
            mode = lower_copy32(args.tokens[8]);
            if mode != "replace" && mode != "keep" && mode != "destroy" && mode != "hollow" && mode != "outline" {
                res.ok = false;
                set_out(res, "Usage: /fill <x1> <y1> <z1> <x2> <y2> <z2> <block> [replace|keep|destroy|hollow|outline]");
                return true;
            }
        }
        let x1 = if ax < cx { ax } else { cx };
        let x2 = if ax < cx { cx } else { ax };
        let y1 = if ay < cy { ay } else { cy };
        let y2 = if ay < cy { cy } else { ay };
        let z1 = if az < cz { az } else { cz };
        let z2 = if az < cz { cz } else { az };
        let dx64 = (x2 as i64) - x1 + 1;
        let dy64 = (y2 as i64) - y1 + 1;
        let dz64 = (z2 as i64) - z1 + 1;
        if dx64 > MAX_FILL_VOLUME || dy64 > MAX_FILL_VOLUME || dz64 > MAX_FILL_VOLUME || dx64 * dy64 > MAX_FILL_VOLUME || dx64 * dy64 * dz64 > MAX_FILL_VOLUME {
            res.ok = false;
            var buf: u8[>..] = [];
            format(buf, "Too many blocks (> ", MAX_FILL_VOLUME, ")");
            set_out(res, buf);
            return true;
        }
        var placed: i64 = 0;
        var x = x1;
        while x <= x2 {
            var y = y1;
            while y <= y2 {
                var z = z1;
                while z <= z2 {
                    let is_shell = x == x1 || x == x2 || y == y1 || y == y2 || z == z1 || z == z2;
                    if mode == "keep" {
                        if world::get_block(w, x, y, z) == blocks::AIR {
                            world::set_block(w, x, y, z, bid);
                            placed++;
                        }
                    } else if mode == "hollow" {
                        world::set_block(w, x, y, z, if is_shell { bid } else { blocks::AIR });
                        placed++;
                    } else if mode == "outline" {
                        if is_shell {
                            world::set_block(w, x, y, z, bid);
                            placed++;
                        }
                    } else {
                        world::set_block(w, x, y, z, bid);
                        placed++;
                    }
                    z++;
                }
                y++;
            }
            x++;
        }
        res.action = CommandActionKind.FillRegion;
        res.x1 = x1;
        res.y1 = y1;
        res.z1 = z1;
        res.x2 = x2;
        res.y2 = y2;
        res.z2 = z2;
        res.block_id = bid;
        res.arg_i32 = placed as i32;
        var buf: u8[>..] = [];
        format(buf, "Filled ", placed, " block(s)");
        set_out(res, buf);
        return true;
    }

    if cmd == "tick" {
        if !check_perm_level(sender, is_console, perms, "tick", permission::OP_LEVEL_ADMIN, false) {
            let _ = deny(res, "tick");
            return true;
        }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /tick <query|freeze|unfreeze|step|rate|sprint> [args]");
            return true;
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "query" {
            var buf: u8[>..] = [];
            if w.tick_frozen {
                format(buf, "The game is frozen (target tick rate: ", w.tick_rate, " per second)");
            } else {
                format(buf, "The game is running normally (target tick rate: ", w.tick_rate, " per second)");
            }
            set_out(res, buf);
            return true;
        }
        if sub == "freeze" {
            w.tick_frozen = true;
            w.tick_step_remaining = 0;
            w.tick_sprint_remaining = 0;
            w.tick_state_dirty = true;
            res.action = CommandActionKind.TickChange;
            res.arg_i32 = 0;
            set_out(res, "The game is frozen");
            return true;
        }
        if sub == "unfreeze" {
            w.tick_frozen = false;
            w.tick_step_remaining = 0;
            w.tick_state_dirty = true;
            res.action = CommandActionKind.TickChange;
            res.arg_i32 = 0;
            set_out(res, "The game is running normally");
            return true;
        }
        if sub == "step" {
            if nargs >= 2 {
                let arg2 = lower_copy32(args.tokens[2]);
                if arg2 == "stop" {
                    if w.tick_step_remaining > 0 {
                        w.tick_step_remaining = 0;
                        w.tick_state_dirty = true;
                        res.action = CommandActionKind.TickChange;
                        res.arg_i32 = 0;
                        set_out(res, "Stopped stepping");
                    } else {
                        res.ok = false;
                        set_out(res, "The game is not stepping");
                    }
                    return true;
                }
            }
            if !w.tick_frozen {
                res.ok = false;
                set_out(res, "The game must be frozen to step");
                return true;
            }
            var step_ticks: i32 = 1;
            if nargs >= 2 {
                let parsed, ok_t = parse_tick_duration(args.tokens[2]);
                if !ok_t || parsed <= 0 {
                    res.ok = false;
                    set_out(res, "Invalid tick duration; expected positive integer or <n>[t|s|d]");
                    return true;
                }
                step_ticks = parsed;
            }
            w.tick_step_remaining = step_ticks;
            w.tick_state_dirty = true;
            res.action = CommandActionKind.TickChange;
            res.arg_i32 = step_ticks;
            var buf: u8[>..] = [];
            format(buf, "Stepping ", step_ticks, " tick(s)");
            set_out(res, buf);
            return true;
        }
        if sub == "rate" {
            if nargs < 2 {
                res.ok = false;
                set_out(res, "Usage: /tick rate <1.0..10000.0>");
                return true;
            }
            let rate_val, ok_r = parse_f64(args.tokens[2]);
            if !ok_r || rate_val < 1.0 || rate_val > 10000.0 {
                res.ok = false;
                set_out(res, "Tick rate must be between 1.0 and 10000.0");
                return true;
            }
            w.tick_rate = rate_val as f32;
            w.tick_state_dirty = true;
            res.action = CommandActionKind.TickChange;
            res.arg_i32 = w.tick_step_remaining;
            var buf: u8[>..] = [];
            format(buf, "Set target tick rate to ", w.tick_rate, " per second.");
            set_out(res, buf);
            return true;
        }
        if sub == "sprint" {
            if nargs < 2 {
                res.ok = false;
                set_out(res, "Usage: /tick sprint <time|stop>");
                return true;
            }
            let arg2 = lower_copy32(args.tokens[2]);
            if arg2 == "stop" {
                if w.tick_sprint_remaining > 0 {
                    w.tick_sprint_remaining = 0;
                    set_out(res, "Stopped sprinting");
                } else {
                    res.ok = false;
                    set_out(res, "The game is not sprinting");
                }
                return true;
            }
            let sprint_ticks, ok_s = parse_tick_duration(args.tokens[2]);
            if !ok_s || sprint_ticks <= 0 {
                res.ok = false;
                set_out(res, "Invalid sprint duration; expected positive integer or <n>[t|s|d]");
                return true;
            }
            w.tick_frozen = false;
            w.tick_step_remaining = 0;
            w.tick_sprint_remaining = sprint_ticks;
            w.tick_state_dirty = true;
            res.action = CommandActionKind.TickChange;
            res.arg_i32 = 0;
            var buf: u8[>..] = [];
            format(buf, "Sprinting for ", sprint_ticks, " tick(s)");
            set_out(res, buf);
            return true;
        }
        res.ok = false;
        set_out(res, "Usage: /tick <query|freeze|unfreeze|step|rate|sprint> [args]");
        return true;
    }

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
        var snap: u16[>..] = [];
        var x = x1;
        while x <= x2 {
            var y = y1;
            while y <= y2 {
                var z = z1;
                while z <= z2 {
                    snap.push(world::get_block(w, x, y, z));
                    if move_mode {
                        world::set_block(w, x, y, z, blocks::AIR);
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
                        world::set_block(w, dx + (x - x1), dy + (y - y1), dz + (z - z1), bid);
                        copied++;
                    }
                    z++;
                }
                y++;
            }
            x++;
        }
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
            res.arg_i32 = g_worldborder.diameter as i32;
            var buf: u8[>..] = [];
            format(buf, "The world border is currently ", g_worldborder.diameter, " block(s) wide");
            set_out(res, buf);
            return true;
        }
        if sub == "set" && nargs >= 2 {
            let dist, ok = parse_f64(args.tokens[2]);
            if !ok || dist < 1.0 || dist > 59999968.0 {
                return fail_cmd(res, "World border diameter must be between 1 and 59999968");
            }
            g_worldborder.diameter = dist;
            res.arg_i32 = dist as i32;
            var buf: u8[>..] = [];
            format(buf, "Set the world border to ", dist, " block(s) wide");
            set_out(res, buf);
            return true;
        }
        if sub == "add" && nargs >= 2 {
            let delta, ok = parse_f64(args.tokens[2]);
            if !ok { return fail_cmd(res, "Invalid world border delta"); }
            let next = g_worldborder.diameter + delta;
            if next < 1.0 || next > 59999968.0 {
                return fail_cmd(res, "Resulting world border diameter out of bounds");
            }
            g_worldborder.diameter = next;
            res.arg_i32 = next as i32;
            var buf: u8[>..] = [];
            format(buf, "Set the world border to ", next, " block(s) wide");
            set_out(res, buf);
            return true;
        }
        if sub == "center" && nargs >= 3 {
            let bx, _, bz = sender_pos(pmgr, sender);
            let cx, ox = parse_coord_f64(args.tokens[2], bx);
            let cz, oz = parse_coord_f64(args.tokens[3], bz);
            if !ox || !oz { return fail_cmd(res, "Invalid center coordinates"); }
            g_worldborder.center_x = cx;
            g_worldborder.center_z = cz;
            res.fx = cx;
            res.fz = cz;
            var buf: u8[>..] = [];
            format(buf, "Set the center of the world border to ", cx, ", ", cz);
            set_out(res, buf);
            return true;
        }
        if sub == "damage" && nargs >= 3 {
            let dsub = lower_copy32(args.tokens[2]);
            let v, ok = parse_f64(args.tokens[3]);
            if !ok || v < 0.0 { return fail_cmd(res, "Invalid damage value"); }
            if dsub == "amount" {
                g_worldborder.damage_amount = v;
                set_out(res, "Set world border damage amount");
                return true;
            }
            if dsub == "buffer" {
                g_worldborder.damage_buffer = v;
                set_out(res, "Set world border damage buffer");
                return true;
            }
        }
        if sub == "warning" && nargs >= 3 {
            let wsub = lower_copy32(args.tokens[2]);
            let v, ok = parse_strict_i64(args.tokens[3]);
            if !ok || v < 0 { return fail_cmd(res, "Invalid warning value"); }
            if wsub == "distance" {
                g_worldborder.warning_dist = v as i32;
                res.arg_i32 = v as i32;
                set_out(res, "Set world border warning distance");
                return true;
            }
            if wsub == "time" {
                g_worldborder.warning_time = v as i32;
                res.arg_i32 = v as i32;
                set_out(res, "Set world border warning time");
                return true;
            }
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
        var buf: u8[>..] = [];
        format(buf, "Set the world spawn point to ", sx, ", ", sy, ", ", sz);
        set_out(res, buf);
        return true;
    }

    // --- /data <get|merge|remove> storage <id> [path] [value] -----------------------
    if cmd == "data" {
        if !check_perm_level(sender, is_console, perms, "data", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "data"); return true; }
        if nargs < 3 {
            return fail_cmd(res, "Usage: /data <get|merge|remove> storage <id> [path] [value]");
        }
        let op = lower_copy32(args.tokens[1]);
        let kind = lower_copy32(args.tokens[2]);
        if kind != "storage" {
            return fail_cmd(res, "Only 'storage' target is supported in /data");
        }
        let sid = args.tokens[3];
        if op == "merge" && nargs >= 5 {
            let key = args.tokens[4];
            let val = args.tokens[5];
            let idx = data_storage_find(sid, key);
            if idx >= 0 {
                copy_wb_128(g_data_storage.entries[idx].value_snbt, val);
            } else {
                var rec = DataStorageEntry {};
                copy_wb_64(rec.storage_id, sid);
                copy_wb_64(rec.key_path, key);
                copy_wb_128(rec.value_snbt, val);
                g_data_storage.entries.push(rec);
            }
            set_out(res, "Modified storage data");
            return true;
        }
        if op == "get" && nargs >= 4 {
            let key = args.tokens[4];
            let idx = data_storage_find(sid, key);
            if idx < 0 { return fail_cmd(res, "Found no elements matching path"); }
            set_extra(res, g_data_storage.entries[idx].value_snbt);
            var buf: u8[>..] = [];
            format(buf, "Storage ", sid, " ", key, " = ", g_data_storage.entries[idx].value_snbt);
            set_out(res, buf);
            return true;
        }
        if op == "remove" && nargs >= 4 {
            let key = args.tokens[4];
            let idx = data_storage_find(sid, key);
            if idx < 0 { return fail_cmd(res, "Nothing changed. The specified properties already have these values"); }
            let last = g_data_storage.entries.len - 1;
            if idx != last { g_data_storage.entries[idx] = g_data_storage.entries[last]; }
            let _ = g_data_storage.entries.pop();
            set_out(res, "Removed storage data");
            return true;
        }
        return fail_cmd(res, "Usage: /data <get|merge|remove> storage <id> [path] [value]");
    }

    return false;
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
