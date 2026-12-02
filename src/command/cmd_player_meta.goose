// Player status & progression commands (/effect, /kill, /advancement, /recipe).
namespace command;

import std;
import gameplay.combat;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser;
import command.selector;
import command.advancement;
import command.recipe_book;

// =============================================================================
// Hard-DAG Domain State & Event Queues (ICR-XT4-01: zero src/protocol/* imports)
// =============================================================================

import command.cmd_player_meta_store;
import command.cmd_player_meta_score;

struct RecipeAdvEvent {
    username: u8[..32]  = "",
    adv_id:   u8[..128] = "",
    granted:  bool      = true,
}

root struct RecipeAdvQueue {
    events: RecipeAdvEvent[>..] = [],
}

var g_recipe_adv_queue: RecipeAdvQueue = RecipeAdvQueue {};

fn is_valid_resloc_char(ch: u8) -> bool {
    return (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '_' || ch == '.' || ch == '/' || ch == '-';
}

// Accepts `minecraft:recipes/<path>` or `recipes/<path>` and writes canonical `minecraft:recipes/<path>`.
fn normalize_recipe_advancement_id(raw: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if raw.len == 0 || raw.len > 118 { return false; }
    var lower: u8[>..] = [];
    for i in raw.len {
        var c = raw[i];
        if c >= 'A' && c <= 'Z' { c += 32; }
        lower.push(c);
    }
    var path_start: i64 = -1;
    if lower.len > 18 && lower[0..18] == "minecraft:recipes/" {
        path_start = 18;
    } else if lower.len > 8 && lower[0..8] == "recipes/" {
        path_start = 8;
    } else {
        return false;
    }
    var prev_dot = false;
    for i in path_start..lower.len {
        let c = lower[i];
        if !is_valid_resloc_char(c) { return false; }
        if c == '.' && prev_dot { return false; }
        prev_dot = c == '.';
    }
    out.append("minecraft:recipes/");
    out.append(lower[path_start..]);
    return out.len <= 128;
}

fn push_recipe_adv_event(username: const u8[:], adv_id: const u8[:], granted: bool) {
    if g_recipe_adv_queue.events.len >= 4096 { return; }
    var ev = RecipeAdvEvent { granted: granted };
    let ulen = if username.len > 32 { 32 } else { username.len };
    for i in ulen { ev.username.push(username[i]); }
    let alen = if adv_id.len > 128 { 128 } else { adv_id.len };
    for i in alen { ev.adv_id.push(adv_id[i]); }
    g_recipe_adv_queue.events.push(ev);
}

fn has_pending_recipe_advancements() -> bool {
    return g_recipe_adv_queue.events.len > 0;
}

fn take_pending_recipe_advancements(username: const u8[:], out: RecipeAdvEvent[>..]&) {
    out.clear();
    if g_recipe_adv_queue.events.len == 0 { return; }
    var keep: RecipeAdvEvent[>..] = [];
    for ev in g_recipe_adv_queue.events {
        if eq_ci(ev.username, username) {
            out.push(ev);
        } else {
            keep.push(ev);
        }
    }
    g_recipe_adv_queue.events.clear();
    for ev in keep {
        g_recipe_adv_queue.events.push(ev);
    }
}

fn dispatch_player_meta(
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
    // --- /effect --------------------------------------------------------------------
    if cmd == "effect" {
        if !check_perm_level(sender, is_console, perms, "effect", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "effect"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /effect <give|clear> <targets> [effect] [seconds] [amplifier]");
            return true;
        }
        let first_lc = lower_copy32(args.tokens[1]);
        // Vanilla 26.3 syntax: /effect clear [targets] [effect]
        if first_lc == "clear" {
            let target_tok: const u8[:] = if nargs >= 2 { args.tokens[2] } else { sender };
            let targets, ok_sel = resolve_targets(pmgr, sender, target_tok);
            if !ok_sel || targets.indices.len == 0 {
                res.ok = false;
                set_out(res, "Player not found");
                return true;
            }
            for pidx in targets.indices {
                player::clear_effects(pmgr.players[pidx]);
            }
            let first_p = targets.indices[0];
            res.action = CommandActionKind.EffectChange;
            set_target(res, pmgr.players[first_p].username);
            res.arg_i32 = 0;
            var buf: u8[>..] = [];
            if targets.indices.len == 1 {
                format(buf, "Cleared effects on ", pmgr.players[first_p].username);
            } else {
                format(buf, "Cleared effects on ", targets.indices.len, " player(s)");
            }
            set_out(res, buf);
            return true;
        }

        // Java 26.3: "/effect give <targets> <effect> [sec] [amp]" | Bedrock 26.10: "/effect <targets> <effect|clear> [sec] [amp]".
        var target_idx_arg: i64 = 1;
        var eff_idx_arg:    i64 = 2;
        var sec_idx_arg:    i64 = 3;
        var amp_idx_arg:    i64 = 4;
        if first_lc == "give" {
            if nargs < 3 {
                res.ok = false;
                set_out(res, "Usage: /effect give <targets> <effect> [seconds] [amplifier]");
                return true;
            }
            target_idx_arg = 2;
            eff_idx_arg = 3;
            sec_idx_arg = 4;
            amp_idx_arg = 5;
        } else if nargs < 2 {
            res.ok = false;
            set_out(res, "Usage: /effect <give|clear> <targets> [effect] [seconds] [amplifier]");
            return true;
        }

        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[target_idx_arg]);
        if !ok_sel || targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        let eff_tok = lower_copy32(args.tokens[eff_idx_arg]);
        if first_lc != "give" && eff_tok == "clear" {
            for pidx in targets.indices {
                player::clear_effects(pmgr.players[pidx]);
            }
            let first_p = targets.indices[0];
            res.action = CommandActionKind.EffectChange;
            set_target(res, pmgr.players[first_p].username);
            res.arg_i32 = 0;
            var buf: u8[>..] = [];
            if targets.indices.len == 1 {
                format(buf, "Cleared effects on ", pmgr.players[first_p].username);
            } else {
                format(buf, "Cleared effects on ", targets.indices.len, " player(s)");
            }
            set_out(res, buf);
            return true;
        }
        let eid = player::effect_id_by_name(eff_tok);
        if eid == player::EFFECT_NONE {
            res.ok = false;
            set_out(res, "Unknown status effect");
            return true;
        }
        var secs: i64 = 30;
        if nargs >= sec_idx_arg {
            let stok = lower_copy32(args.tokens[sec_idx_arg]);
            if stok == "infinite" {
                secs = 1000000;
            } else {
                let s, ok = parse_strict_i64(args.tokens[sec_idx_arg]);
                if ok { secs = s; }
            }
        }
        if secs < 1 { secs = 1; }
        if secs > 1000000 { secs = 1000000; }
        var amp: i64 = 0;
        if nargs >= amp_idx_arg {
            let a, ok = parse_strict_i64(args.tokens[amp_idx_arg]);
            if ok { amp = a; }
        }
        if amp < 0 { amp = 0; }
        if amp > 255 { amp = 255; }
        for pidx in targets.indices {
            let p .= pmgr.players[pidx];
            if first_lc == "give" && eid == player::EFFECT_INSTANT_HEALTH && !combat::is_bedrock_mechanics() {
                // Java instantaneous command duration is ticks (default one), not seconds.
                let duration = if nargs >= sec_idx_arg { secs as i32 } else { 1 };
                let _ = player::queue_command_instant_health(p, amp as u8, duration);
            } else {
                let _ = player::apply_effect(p, eid, amp as u8, (secs * 20) as i32);
            }
        }
        let first_p = targets.indices[0];
        res.action = CommandActionKind.EffectChange;
        set_target(res, pmgr.players[first_p].username);
        res.arg_i32 = eid;
        var buf: u8[>..] = [];
        if targets.indices.len == 1 {
            format(buf, "Applied ", eff_tok, " to ", pmgr.players[first_p].username, " for ", secs, "s");
        } else {
            format(buf, "Applied ", eff_tok, " to ", targets.indices.len, " player(s)");
        }
        set_out(res, buf);
        return true;
    }

    // --- /kill [targets] ------------------------------------------------------------
    if cmd == "kill" {
        if !check_perm_level(sender, is_console, perms, "kill", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "kill"); return true; }
        let target_tok: const u8[:] = if nargs >= 1 { args.tokens[1] } else { sender };
        let targets, ok_sel = resolve_targets(pmgr, sender, target_tok);
        if !ok_sel || targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "No entity was found");
            return true;
        }
        for pidx in targets.indices {
            pmgr.players[pidx].health = 0.0;
            pmgr.players[pidx].alive = false;
        }
        let first_p = targets.indices[0];
        res.action = CommandActionKind.KillTarget;
        set_target(res, pmgr.players[first_p].username);
        res.arg_i32 = targets.indices.len as i32;
        var buf: u8[>..] = [];
        if targets.indices.len == 1 {
            format(buf, "Killed ", pmgr.players[first_p].username);
        } else {
            format(buf, "Killed ", targets.indices.len, " entities");
        }
        set_out(res, buf);
        return true;
    }

    // --- /advancement <grant|revoke> <targets> <everything|only|from|through|until> [adv]
    if cmd == "advancement" {
        if !check_perm_level(sender, is_console, perms, "advancement", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "advancement"); return true; }
        if nargs < 3 {
            res.ok = false;
            set_out(res, "Usage: /advancement <grant|revoke> <targets> <everything|only|from|through|until> [advancement]");
            return true;
        }
        let op = lower_copy32(args.tokens[1]);
        if op != "grant" && op != "revoke" {
            res.ok = false;
            set_out(res, "Usage: /advancement <grant|revoke> <targets> <everything|only|from|through|until> [advancement]");
            return true;
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
        if !ok_sel || targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        let mode = lower_copy32(args.tokens[3]);
        var adv_idx: i64 = -1;
        if mode != "everything" {
            if nargs < 4 {
                res.ok = false;
                set_out(res, "Missing advancement ID");
                return true;
            }
            adv_idx = find_advancement_index(args.tokens[4]);
            if adv_idx < 0 {
                var recipe_adv_id: u8[>..] = [];
                if normalize_recipe_advancement_id(args.tokens[4], recipe_adv_id) {
                    if mode != "only" && mode != "from" && mode != "through" && mode != "until" {
                        res.ok = false;
                        set_out(res, "Invalid advancement mode (use everything|only|from|through|until)");
                        return true;
                    }
                    let granting = op == "grant";
                    for pidx in targets.indices {
                        push_recipe_adv_event(pmgr.players[pidx].username, recipe_adv_id, granting);
                    }
                    let first_p = targets.indices[0];
                    res.action = CommandActionKind.AdvancementChange;
                    set_target(res, pmgr.players[first_p].username);
                    set_extra(res, recipe_adv_id);
                    res.arg_i32 = targets.indices.len as i32;
                    var rbuf: u8[>..] = [];
                    format(
                        rbuf,
                        if granting { "Granted " } else { "Revoked " },
                        recipe_adv_id,
                        " for ",
                        targets.indices.len,
                        " player(s)",
                    );
                    set_out(res, rbuf);
                    return true;
                }
                res.ok = false;
                set_out(res, "Unknown advancement");
                return true;
            }
        }
        let mask_lo, mask_hi, ok_mode = adv_mode_masks(mode, adv_idx);
        if !ok_mode {
            res.ok = false;
            set_out(res, "Invalid advancement mode (use everything|only|from|through|until)");
            return true;
        }
        let granting = op == "grant";
        var total_changed: i32 = 0;
        for pidx in targets.indices {
            total_changed += adv_apply_masks(g_advancements, pmgr.players[pidx].username, mask_lo, mask_hi, granting);
        }
        let first_p = targets.indices[0];
        res.action = CommandActionKind.AdvancementChange;
        set_target(res, pmgr.players[first_p].username);
        res.arg_i32 = total_changed;
        var buf: u8[>..] = [];
        format(
            buf,
            if granting { "Granted " } else { "Revoked " },
            total_changed,
            " advancement(s) for ",
            targets.indices.len,
            " player(s)",
        );
        set_out(res, buf);
        return true;
    }

    // --- /recipe <give|take> <targets> <*|recipe> -----------------------------------
    if cmd == "recipe" {
        if !check_perm_level(sender, is_console, perms, "recipe", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "recipe"); return true; }
        if nargs < 3 {
            res.ok = false;
            set_out(res, "Usage: /recipe <give|take> <targets> <*|recipe>");
            return true;
        }
        let op = lower_copy32(args.tokens[1]);
        if op != "give" && op != "take" {
            res.ok = false;
            set_out(res, "Usage: /recipe <give|take> <targets> <*|recipe>");
            return true;
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
        if !ok_sel || targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        let rec_tok = args.tokens[3];
        let unlocking = op == "give";
        var total_changed: i32 = 0;
        if rec_tok == "*" {
            for pidx in targets.indices {
                total_changed += if unlocking {
                    unlock_all_recipes(g_recipe_book, pmgr.players[pidx].username)
                } else {
                    lock_all_recipes(g_recipe_book, pmgr.players[pidx].username)
                };
            }
        } else {
            let ridx = find_recipe_index(rec_tok);
            if ridx < 0 {
                res.ok = false;
                set_out(res, "Unknown recipe");
                return true;
            }
            for pidx in targets.indices {
                total_changed += if unlocking {
                    unlock_recipe(g_recipe_book, pmgr.players[pidx].username, rec_tok)
                } else {
                    lock_recipe(g_recipe_book, pmgr.players[pidx].username, rec_tok)
                };
            }
        }
        let first_p = targets.indices[0];
        res.action = CommandActionKind.RecipeChange;
        set_target(res, pmgr.players[first_p].username);
        res.arg_i32 = total_changed;
        var buf: u8[>..] = [];
        format(
            buf,
            if unlocking { "Unlocked " } else { "Removed " },
            total_changed,
            " recipe(s) for ",
            targets.indices.len,
            " player(s)",
        );
        set_out(res, buf);
        return true;
    }

    if dispatch_player_meta_score(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return true; }
    return dispatch_player_meta_audio(cmd, args, nargs, sender, is_console, w, pmgr, perms, res);
}
