// Player management commands (/gamemode, /tp, /give, /xp; delegates meta commands to cmd_player_meta).
namespace command;

import std;
import gameplay.item;
import gameplay.container;
import gameplay.permission;
import gameplay.experience;
import world.world;
import entity.player;
import command.parser.parser;
import command.selector.selector;
import command.handlers.player_meta;

fn strip_item_components(tok: const u8[:]) -> const u8[:] {
    for i in tok.len {
        if tok[i] == '[' { return tok[..i]; }
    }
    return tok;
}

fn copy_tok192(src: const u8[:]) -> u8[..192] {
    var out: u8[..192] = "";
    let n = if src.len < 192 { src.len } else { 192 };
    for i in n { out.push(src[i]); }
    return out;
}

fn lower_copy192(src: const u8[:]) -> u8[..192] {
    var out: u8[..192] = "";
    let n = if src.len < 192 { src.len } else { 192 };
    for i in n {
        let c = src[i];
        if c >= 'A' && c <= 'Z' {
            out.push(c + 32);
        } else {
            out.push(c);
        }
    }
    return out;
}

fn canonical_minecraft_id(id: const u8[:]) -> u8[..96] {
    let bare = strip_minecraft_prefix(id);
    var out: u8[..96] = "minecraft:";
    for i in bare.len {
        if out.len < 96 { out.push(bare[i]); }
    }
    return out;
}

fn match_at(hay: const u8[:], pos: i64, needle: const u8[:]) -> bool {
    if pos < 0 || pos + needle.len > hay.len { return false; }
    for j in needle.len {
        if hay[pos + j] != needle[j] { return false; }
    }
    return true;
}

// Extracts the potion ID from item component specs such as:
//   potion[potion_contents={potion:"minecraft:long_turtle_master"}]
//   splash_potion[minecraft:potion_contents={potion:'swiftness'}]
//   lingering_potion[potion_contents="minecraft:healing"]
fn extract_potion_contents_id(tok: const u8[:]) -> u8[..96], bool {
    let lc = lower_copy192(tok);
    var lb: i64 = -1;
    for i in lc.len {
        if lc[i] == '[' {
            lb = i;
            break;
        }
    }
    if lb < 0 { return "", false; }

    let key = "potion_contents";
    var pos: i64 = -1;
    var i:   i64 = lb + 1;
    while i + key.len <= lc.len {
        if match_at(lc, i, key) {
            pos = i + key.len;
            break;
        }
        i++;
    }
    if pos < 0 { return "", false; }

    while pos < lc.len && (lc[pos] == ' ' || lc[pos] == '\t') { pos++; }
    if pos >= lc.len || lc[pos] != '=' { return "", false; }
    pos++;
    while pos < lc.len && (lc[pos] == ' ' || lc[pos] == '\t') { pos++; }
    if pos >= lc.len { return "", false; }

    if lc[pos] == '{' {
        pos++;
        let pkey = "potion";
        var found: i64 = -1;
        while pos < lc.len && lc[pos] != '}' {
            let prev = lc[pos - 1];
            let boundary = prev == '{' || prev == ',' || prev == ' ' || prev == '\t';
            if boundary && match_at(lc, pos, pkey) {
                var after = pos + pkey.len;
                while after < lc.len && (lc[after] == ' ' || lc[after] == '\t') { after++; }
                if after < lc.len && lc[after] == ':' {
                    found = after + 1;
                    break;
                }
            }
            pos++;
        }
        if found < 0 { return "", false; }
        pos = found;
        while pos < lc.len && (lc[pos] == ' ' || lc[pos] == '\t') { pos++; }
        if pos >= lc.len { return "", false; }
    }

    var quote: u8 = 0;
    if lc[pos] == '"' || lc[pos] == '\'' {
        quote = lc[pos];
        pos++;
    }
    var out: u8[..96] = "";
    while pos < lc.len {
        let c = lc[pos];
        if quote != 0 {
            if c == quote { break; }
        } else {
            if c == ',' || c == '}' || c == ']' || c == ' ' || c == '\t' { break; }
        }
        if out.len < 96 { out.push(c); }
        pos++;
    }
    if out.len == 0 { return "", false; }
    return out, true;
}

fn dispatch_player_inv(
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
    // --- /give ----------------------------------------------------------------------
    if cmd == "give" {
        if !check_perm_level(sender, is_console, perms, "give", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "give"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /give <targets> <item> [count] | /give <item> [count]");
            return true;
        }
        var targets = TargetList {};
        var item_tok: u8[..192] = "";
        var cnt_tok:  u8[..96]  = "";
        if nargs == 1 {
            let sidx = find_player_ci(pmgr, sender);
            if sidx >= 0 { targets.indices.push(sidx); }
            item_tok = copy_tok192(args.tokens[1]);
        } else {
            let t_try, ok_try = resolve_targets(pmgr, sender, args.tokens[1]);
            if ok_try && t_try.indices.len > 0 {
                targets = t_try;
                item_tok = copy_tok192(args.tokens[2]);
                if nargs >= 3 { cnt_tok = args.tokens[3]; }
            } else {
                let direct_item = item::id_by_name(lower_copy96(strip_item_components(args.tokens[1])));
                if direct_item != item::ITEM_AIR {
                    let sidx = find_player_ci(pmgr, sender);
                    if sidx >= 0 { targets.indices.push(sidx); }
                    item_tok = copy_tok192(args.tokens[1]);
                    cnt_tok = args.tokens[2];
                }
            }
        }
        if targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        let iid = item::id_by_name(lower_copy96(strip_item_components(item_tok)));
        if iid == item::ITEM_AIR {
            res.ok = false;
            set_out(res, "Unknown item name");
            return true;
        }
        let pot_id, has_pot = extract_potion_contents_id(item_tok);
        var pot_canon: u8[..96] = "";
        var pot_proto: i16      = -1;
        if has_pot {
            if !item::is_valid_potion_type(pot_id) {
                res.ok = false;
                set_out(res, "Unknown potion type");
                return true;
            }
            pot_canon = canonical_minecraft_id(pot_id);
            let resolved_pid = container::potion_id_by_name(pot_canon);
            if resolved_pid >= 0 { pot_proto = resolved_pid as i16; }
        }
        var cnt: i64 = 1;
        if cnt_tok.len > 0 {
            let parsed, ok_cnt = parse_strict_i64(cnt_tok);
            if !ok_cnt || parsed < 1 {
                res.ok = false;
                set_out(res, "Invalid item count");
                return true;
            }
            cnt = parsed;
        }
        if cnt > 2304 { cnt = 2304; }
        let raw_max: i64 = item::max_stack(iid);
        let max_st:  i64 = if raw_max < 1 { 1 } else { raw_max };
        for pidx in targets.indices {
            var rem = cnt;
            while rem > 0 {
                let stack_cnt = if rem > max_st { max_st } else { rem };
                let _ = player::give_item(pmgr.players[pidx], item::ItemStack {
                    item_id:   iid,
                    count:     stack_cnt as u8,
                    potion_id: pot_proto,
                });
                rem -= stack_cnt;
            }
        }
        let first_p = targets.indices[0];
        res.action = CommandActionKind.GiveItem;
        set_target(res, pmgr.players[first_p].username);
        res.block_id = iid;
        res.arg_i32 = cnt as i32;
        var buf: u8[>..] = [];
        if targets.indices.len == 1 {
            if has_pot {
                format(buf, "Gave ", cnt, "x ", item_tok, " (", pot_canon, ") to ", pmgr.players[first_p].username);
            } else {
                format(buf, "Gave ", cnt, "x ", item_tok, " to ", pmgr.players[first_p].username);
            }
        } else {
            if has_pot {
                format(buf, "Gave ", cnt, "x ", item_tok, " (", pot_canon, ") to ", targets.indices.len, " player(s)");
            } else {
                format(buf, "Gave ", cnt, "x ", item_tok, " to ", targets.indices.len, " player(s)");
            }
        }
        set_out(res, buf);
        return true;
    }

    // --- /xp (alias: /experience) ---------------------------------------------------
    if cmd == "xp" {
        if !check_perm_level(sender, is_console, perms, "xp", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "xp"); return true; }
        if nargs < 2 {
            res.ok = false;
            set_out(res, "Usage: /xp <add|set|query> <targets> [amount[L]] [points|levels]");
            return true;
        }
        let sub = lower_copy32(args.tokens[1]);
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
        if !ok_sel || targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        if sub == "query" {
            let pidx = targets.indices[0];
            let cur = pmgr.players[pidx].xp_state;
            let orb_cnt = experience::count_orbs(cur.total_xp);
            let pct = (cur.progress * 100.0) as i32;
            res.arg_i32 = cur.level;
            res.arg_i64 = cur.total_xp;
            var buf: u8[>..] = [];
            format(
                buf,
                pmgr.players[pidx].username,
                " is at Level ",
                cur.level,
                " (",
                cur.total_xp,
                " total XP, ",
                pct,
                "% to next, ",
                orb_cnt,
                " orbs)",
            );
            set_out(res, buf);
            return true;
        }
        if sub != "add" && sub != "set" {
            res.ok = false;
            set_out(res, "Usage: /xp <add|set|query> <targets> [amount[L]] [points|levels]");
            return true;
        }
        if nargs < 3 {
            res.ok = false;
            set_out(res, "Usage: /xp <add|set> <targets> <amount[L]> [points|levels]");
            return true;
        }
        var raw_amt: const u8[:] = args.tokens[3];
        var is_levels = false;
        if raw_amt.len > 1 && (raw_amt[raw_amt.len - 1] == 'L' || raw_amt[raw_amt.len - 1] == 'l') {
            is_levels = true;
            raw_amt = raw_amt[..raw_amt.len - 1];
        }
        if nargs >= 4 {
            let unit = lower_copy32(args.tokens[4]);
            if unit.len > 0 && unit[0] == 'l' { is_levels = true; }
        }
        let val64, ok_val = parse_strict_i64(raw_amt);
        if !ok_val || val64 < -2147483648 || val64 > 2147483647 {
            res.ok = false;
            set_out(res, "Invalid XP amount");
            return true;
        }
        if sub == "set" && val64 < 0 {
            res.ok = false;
            set_out(res, "XP amount must be non-negative");
            return true;
        }
        let max_lvl64: i64 = experience::MAX_LEVEL_I32;
        var val: i32 = val64 as i32;
        if is_levels {
            if val64 > max_lvl64 { val = experience::MAX_LEVEL_I32; }
            else if val64 < -max_lvl64 { val = -experience::MAX_LEVEL_I32; }
        }
        for pidx in targets.indices {
            var next = pmgr.players[pidx].xp_state;
            if sub == "add" {
                if is_levels {
                    next = experience::add_levels(next, val);
                } else {
                    next = experience::add_points(next, val);
                }
            } else {
                if is_levels {
                    next = experience::state_from_total_xp(experience::total_xp_for_level(val));
                } else {
                    next = experience::state_from_total_xp(val);
                }
            }
            pmgr.players[pidx].xp_state = next;
        }
        let first_p = targets.indices[0];
        let fxp = pmgr.players[first_p].xp_state;
        res.action = CommandActionKind.XpChange;
        set_target(res, pmgr.players[first_p].username);
        res.arg_i32 = fxp.level;
        res.arg_i64 = fxp.total_xp;
        var buf: u8[>..] = [];
        if targets.indices.len == 1 {
            format(buf, pmgr.players[first_p].username, " XP: ", fxp.total_xp, " (level ", fxp.level, ")");
        } else {
            format(buf, "Updated XP for ", targets.indices.len, " player(s)");
        }
        set_out(res, buf);
        return true;
    }

    // --- /clear [targets] [item] [maxCount] -----------------------------------------
    if cmd == "clear" {
        if !check_perm_level(sender, is_console, perms, "clear", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "clear"); return true; }
        let target_tok: const u8[:] = if nargs >= 1 { args.tokens[1] } else { sender };
        let targets, ok_sel = resolve_targets(pmgr, sender, target_tok);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "Player not found");
        }
        var filter_item = false;
        var filter_iid: u16 = item::ITEM_AIR;
        if nargs >= 2 {
            let iid = item::id_by_name(lower_copy96(strip_item_components(args.tokens[2])));
            if iid == item::ITEM_AIR {
                return fail_cmd(res, "Unknown item name");
            }
            filter_item = true;
            filter_iid = iid;
        }
        var max_cnt: i32 = -1;
        if nargs >= 3 {
            let parsed, ok_m = parse_strict_i64(args.tokens[3]);
            if !ok_m || parsed < 0 || parsed > 1000000 {
                return fail_cmd(res, "Invalid maxCount");
            }
            max_cnt = parsed as i32;
        }
        var total_removed: i32 = 0;
        for pidx in targets.indices {
            var remaining = max_cnt;
            for si in player::INVENTORY_SIZE {
                let st = pmgr.players[pidx].inventory[si];
                if st.item_id == item::ITEM_AIR || st.count == 0 { continue; }
                if filter_item && st.item_id != filter_iid { continue; }
                let have: i32 = st.count;
                if max_cnt == 0 {
                    total_removed += have;
                } else if remaining < 0 || remaining >= have {
                    pmgr.players[pidx].inventory[si] = item::ItemStack {};
                    total_removed += have;
                    if remaining > 0 { remaining -= have; }
                } else if remaining > 0 {
                    pmgr.players[pidx].inventory[si].count = (have - remaining) as u8;
                    total_removed += remaining;
                    remaining = 0;
                }
            }
        }
        if max_cnt != 0 && total_removed > 0 {
            res.action = CommandActionKind.GiveItem;
            set_target(res, pmgr.players[targets.indices[0]].username);
        }
        res.arg_i32 = total_removed;
        var buf: u8[>..] = [];
        format(buf, "Cleared ", total_removed, " item(s)");
        set_out(res, buf);
        return true;
    }

    // --- /item <replace|override|fill> entity <targets> <slot> with <item> [count] --
    if cmd == "item" {
        if !check_perm_level(sender, is_console, perms, "item", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "item"); return true; }
        let mode = if nargs >= 1 { lower_copy32(args.tokens[1]) } else { lower_copy32("") };
        let valid_mode = mode == "replace" || mode == "override" || mode == "fill";
        if nargs < 6 || !valid_mode || lower_copy32(args.tokens[2]) != "entity" || lower_copy32(args.tokens[5]) != "with" {
            return fail_cmd(res, "Usage: /item <replace|override|fill> entity <targets> <slot> with <item> [count]");
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[3]);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "Player not found");
        }
        let slot_idx, ok_slot = resolve_item_slot_name(args.tokens[4]);
        if !ok_slot {
            return fail_cmd(res, "Unknown inventory slot");
        }
        let iid = item::id_by_name(lower_copy96(strip_item_components(args.tokens[6])));
        if iid == item::ITEM_AIR {
            return fail_cmd(res, "Unknown item name");
        }
        let raw_max: i64 = item::max_stack(iid);
        let max_st:  i64 = if raw_max < 1 { 1 } else if raw_max > 99 { 99 } else { raw_max };
        var cnt: i64 = 1;
        if nargs >= 7 {
            let parsed, ok_c = parse_strict_i64(args.tokens[7]);
            if !ok_c || parsed < 1 || parsed > max_st {
                return fail_cmd(res, "Invalid item count for item max stack");
            }
            cnt = parsed;
        }
        var modified: i32 = 0;
        for pidx in targets.indices {
            let idx_slot = if slot_idx < 0 { pmgr.players[pidx].selected_slot as i64 } else { slot_idx };
            if idx_slot < 0 || idx_slot >= player::INVENTORY_SIZE { continue; }
            if mode == "fill" {
                let cur = pmgr.players[pidx].inventory[idx_slot];
                if cur.item_id != item::ITEM_AIR && cur.count > 0 {
                    continue;
                }
            }
            pmgr.players[pidx].inventory[idx_slot] = item::ItemStack { item_id: iid, count: cnt as u8 };
            modified++;
        }
        res.action = CommandActionKind.GiveItem;
        set_target(res, pmgr.players[targets.indices[0]].username);
        res.block_id = iid;
        res.arg_i32 = modified;
        var buf: u8[>..] = [];
        let verb: const u8[:] = if mode == "fill" { "Filled" } else if mode == "override" { "Overrode" } else { "Replaced" };
        format(buf, verb, " slot ", args.tokens[4], " on ", modified, " player(s)");
        set_out(res, buf);
        return true;
    }

    // --- /enchant <targets> <enchantment> [level] -----------------------------------
    if cmd == "enchant" {
        if !check_perm_level(sender, is_console, perms, "enchant", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "enchant"); return true; }
        if nargs < 2 {
            return fail_cmd(res, "Usage: /enchant <targets> <enchantment> [level]");
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "No entity was found");
        }
        let ench_lc = lower_copy96(args.tokens[2]);
        let ench = strip_minecraft_prefix(ench_lc);
        let max_lvl = enchant_max_level(ench);
        if max_lvl <= 0 {
            return fail_cmd(res, "Unknown enchantment");
        }
        var lvl: i64 = 1;
        if nargs >= 3 {
            let parsed, ok_l = parse_strict_i64(args.tokens[3]);
            if !ok_l || parsed < 1 || parsed > max_lvl {
                return fail_cmd(res, "Invalid enchantment level");
            }
            lvl = parsed;
        }
        var applied: i32 = 0;
        for pidx in targets.indices {
            let hslot = pmgr.players[pidx].selected_slot as i64;
            if hslot < 0 || hslot >= player::INVENTORY_SIZE { continue; }
            if pmgr.players[pidx].inventory[hslot].item_id == item::ITEM_AIR { continue; }
            // Cap accumulated EPF at Vanilla maximum (20 => 80% max reduction) to prevent uncapped immunity.
            if ench == "protection" {
                let cur: i64 = if pmgr.players[pidx].protection_epf < 0 { 0 } else { pmgr.players[pidx].protection_epf };
                let sum = cur + lvl;
                pmgr.players[pidx].protection_epf = if sum > 20 { 20 } else { sum as i32 };
            } else if ench == "blast_protection" {
                let cur: i64 = if pmgr.players[pidx].blast_protection_epf < 0 { 0 } else { pmgr.players[pidx].blast_protection_epf };
                let sum = cur + lvl * 2;
                pmgr.players[pidx].blast_protection_epf = if sum > 20 { 20 } else { sum as i32 };
            } else if ench == "projectile_protection" {
                let cur: i64 = if pmgr.players[pidx].projectile_protection_epf < 0 { 0 } else { pmgr.players[pidx].projectile_protection_epf };
                let sum = cur + lvl * 2;
                pmgr.players[pidx].projectile_protection_epf = if sum > 20 { 20 } else { sum as i32 };
            } else if ench == "feather_falling" {
                pmgr.players[pidx].feather_falling_level = if lvl > 4 { 4 } else { lvl as i32 };
            }
            applied++;
        }
        if applied == 0 {
            return fail_cmd(res, "Target is not holding an item");
        }
        res.arg_i32 = applied;
        var buf: u8[>..] = [];
        format(buf, "Applied enchantment minecraft:", ench, " ", lvl, " to ", applied, " entity(ies)");
        set_out(res, buf);
        return true;
    }

    // --- /spawnpoint [targets] [x y z] [angle] --------------------------------------
    if cmd == "spawnpoint" {
        if !check_perm_level(sender, is_console, perms, "spawnpoint", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "spawnpoint"); return true; }
        let target_tok: const u8[:] = if nargs >= 1 { args.tokens[1] } else { sender };
        let targets, ok_sel = resolve_targets(pmgr, sender, target_tok);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "Player not found");
        }
        var sx, sy, sz = sender_pos(pmgr, sender);
        if nargs >= 4 {
            let nx, ox = parse_coord_f64(args.tokens[2], sx);
            let ny, oy = parse_coord_f64(args.tokens[3], sy);
            let nz, oz = parse_coord_f64(args.tokens[4], sz);
            if !ox || !oy || !oz {
                return fail_cmd(res, "Invalid coordinates for /spawnpoint");
            }
            sx = nx;
            sy = ny;
            sz = nz;
        }
        let sdim = sender_dim(pmgr, sender);
        for pidx in targets.indices {
            pmgr.players[pidx].has_respawn_point = true;
            pmgr.players[pidx].respawn_x = sx;
            pmgr.players[pidx].respawn_y = sy;
            pmgr.players[pidx].respawn_z = sz;
            pmgr.players[pidx].respawn_dim = sdim;
        }
        res.arg_i32 = targets.indices.len as i32;
        res.fx = sx;
        res.fy = sy;
        res.fz = sz;
        res.dim = sdim;
        var buf: u8[>..] = [];
        format(buf, "Set spawn point to ", sx, " ", sy, " ", sz, " for ", targets.indices.len, " player(s)");
        set_out(res, buf);
        return true;
    }

    // --- /ride <target> <mount <vehicle>|dismount> ----------------------------------
    if cmd == "ride" {
        if !check_perm_level(sender, is_console, perms, "ride", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "ride"); return true; }
        if nargs < 2 {
            return fail_cmd(res, "Usage: /ride <target> <mount <vehicle>|dismount>");
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len != 1 {
            return fail_cmd(res, "Exactly one rider entity is required");
        }
        let r_idx = targets.indices[0];
        let sub = lower_copy32(args.tokens[2]);
        if sub == "dismount" {
            if pmgr.players[r_idx].riding_entity_id < 0 {
                return fail_cmd(res, "Target is not riding any vehicle");
            }
            pmgr.players[r_idx].riding_entity_id = -1;
            res.arg_i32 = 0;
            var buf: u8[>..] = [];
            format(buf, pmgr.players[r_idx].username, " dismounted");
            set_out(res, buf);
            return true;
        }
        if sub == "mount" {
            if nargs < 3 {
                return fail_cmd(res, "Usage: /ride <target> mount <vehicle>");
            }
            let vehs, ok_v = resolve_targets(pmgr, sender, args.tokens[3]);
            if !ok_v || vehs.indices.len != 1 {
                return fail_cmd(res, "Exactly one vehicle entity is required");
            }
            let v_idx = vehs.indices[0];
            if v_idx == r_idx {
                return fail_cmd(res, "Entity cannot mount itself");
            }
            if pmgr.players[r_idx].dim != pmgr.players[v_idx].dim {
                return fail_cmd(res, "Cannot mount entity in another dimension");
            }
            let rider_eid = pmgr.players[r_idx].entity_id;
            var cur_vid = pmgr.players[v_idx].riding_entity_id;
            var hops: i64 = 0;
            while cur_vid >= 0 && hops < pmgr.players.len {
                if cur_vid == rider_eid {
                    return fail_cmd(res, "Cannot mount entity: ride cycle detected");
                }
                var next_vid: i32 = -1;
                for i in pmgr.players.len {
                    if pmgr.players[i].entity_id == cur_vid {
                        next_vid = pmgr.players[i].riding_entity_id;
                        break;
                    }
                }
                cur_vid = next_vid;
                hops++;
            }
            pmgr.players[r_idx].riding_entity_id = pmgr.players[v_idx].entity_id;
            res.arg_i32 = pmgr.players[v_idx].entity_id;
            var buf: u8[>..] = [];
            format(buf, pmgr.players[r_idx].username, " started riding ", pmgr.players[v_idx].username);
            set_out(res, buf);
            return true;
        }
        return fail_cmd(res, "Usage: /ride <target> <mount <vehicle>|dismount>");
    }

    return dispatch_player_meta(cmd, args, nargs, sender, is_console, w, pmgr, perms, res);
}

fn resolve_item_slot_name(raw: const u8[:]) -> i64, bool {
    let s = lower_copy32(raw);
    if s == "weapon.mainhand" || s == "weapon" { return -1, true; }
    if s == "weapon.offhand" { return player::SLOT_OFFHAND, true; }
    if s == "armor.feet" { return player::SLOT_BOOTS, true; }
    if s == "armor.legs" { return player::SLOT_LEGGINGS, true; }
    if s == "armor.chest" { return player::SLOT_CHESTPLATE, true; }
    if s == "armor.head" { return player::SLOT_HELMET, true; }
    if s.len > 7 && s[..7] == "hotbar." {
        let n, ok = parse_strict_i64(s[7..]);
        if ok && n >= 0 && n <= 8 { return n, true; }
    }
    if s.len > 10 && s[..10] == "inventory." {
        let n, ok = parse_strict_i64(s[10..]);
        if ok && n >= 0 && n <= 26 { return 9 + n, true; }
    }
    if s.len > 10 && s[..10] == "container." {
        let n, ok = parse_strict_i64(s[10..]);
        if ok && n >= 0 && n <= 35 { return n, true; }
    }
    return 0, false;
}

fn enchant_max_level(ench: const u8[:]) -> i64 {
    if ench == "sharpness" || ench == "smite" || ench == "bane_of_arthropods" || ench == "efficiency" || ench == "power" || ench == "impaling" || ench == "density" {
        return 5;
    }
    if ench == "protection" || ench == "fire_protection" || ench == "blast_protection" || ench == "projectile_protection" || ench == "feather_falling" || ench == "piercing" || ench == "breach" {
        return 4;
    }
    if ench == "unbreaking" || ench == "fortune" || ench == "looting" || ench == "respiration" || ench == "depth_strider" || ench == "thorns" || ench == "sweeping_edge" || ench == "quick_charge" || ench == "loyalty" || ench == "riptide" || ench == "luck_of_the_sea" || ench == "lure" || ench == "soul_speed" || ench == "swift_sneak" || ench == "wind_burst" || ench == "lunge" {
        return 3;
    }
    if ench == "knockback" || ench == "fire_aspect" || ench == "punch" || ench == "frost_walker" {
        return 2;
    }
    if ench == "silk_touch" || ench == "mending" || ench == "infinity" || ench == "flame" || ench == "aqua_affinity" || ench == "channeling" || ench == "multishot" || ench == "binding_curse" || ench == "vanishing_curse" {
        return 1;
    }
    return 0;
}
