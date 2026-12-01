// Player status & progression commands (/effect, /kill, /advancement, /recipe).
namespace command;

import std;
import core.version;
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

struct AttrEntry {
    entity: u8[..32] = "",
    attr:   u8[..64] = "",
    base:   f64      = 0.0,
}

struct TagEntry {
    entity: u8[..32] = "",
    tag:    u8[..32] = "",
}

struct TitleEvent {
    target:   u8[..32]  = "",
    kind:     u8[..16]  = "", // clear, reset, title, subtitle, actionbar, times
    text:     u8[..128] = "",
    fade_in:  i32       = 10,
    stay:     i32       = 70,
    fade_out: i32       = 20,
}

struct ScoreObjective {
    name:         u8[..32] = "",
    criteria:     u8[..32] = "dummy",
    display_name: u8[..64] = "",
}

struct ScoreValue {
    holder:    u8[..32] = "",
    objective: u8[..32] = "",
    value:     i32      = 0,
}

struct TeamRecord {
    name:          u8[..32] = "",
    color:         u8[..24] = "reset",
    friendly_fire: bool     = true,
    prefix:        u8[..32] = "",
    suffix:        u8[..32] = "",
}

struct TeamMember {
    member: u8[..32] = "",
    team:   u8[..32] = "",
}

struct BossbarRecord {
    id:      u8[..64]  = "",
    name:    u8[..128] = "",
    color:   u8[..16]  = "white",
    style:   u8[..24]  = "progress",
    value:   i32       = 0,
    max_val: i32       = 100,
    visible: bool      = true,
}

struct SoundCmdEvent {
    target: u8[..32] = "",
    sound:  u8[..64] = "",
    source: u8[..24] = "master",
    stop:   bool     = false,
    x:      f64      = 0.0,
    y:      f64      = 0.0,
    z:      f64      = 0.0,
    volume: f32      = 1.0,
    pitch:  f32      = 1.0,
}

struct ParticleCmdEvent {
    name:  u8[..64] = "",
    x:     f64      = 0.0,
    y:     f64      = 0.0,
    z:     f64      = 0.0,
    dx:    f64      = 0.0,
    dy:    f64      = 0.0,
    dz:    f64      = 0.0,
    speed: f64      = 0.0,
    count: i32      = 1,
}

root struct Pl9DomainStore {
    attrs:             AttrEntry[>..]        = [],
    tags:              TagEntry[>..]         = [],
    title_events:      TitleEvent[>..]       = [],
    objectives:        ScoreObjective[>..]   = [],
    scores:            ScoreValue[>..]       = [],
    display_sidebar:   u8[..32]              = "",
    display_list:      u8[..32]              = "",
    display_belowname: u8[..32]              = "",
    teams:             TeamRecord[>..]       = [],
    team_members:      TeamMember[>..]       = [],
    bossbars:          BossbarRecord[>..]    = [],
    sound_events:      SoundCmdEvent[>..]    = [],
    particle_events:   ParticleCmdEvent[>..] = [],
}

var g_pl9_store = Pl9DomainStore {};

fn reset_pl9_stores() {
    g_pl9_store.attrs.clear();
    g_pl9_store.tags.clear();
    g_pl9_store.title_events.clear();
    g_pl9_store.objectives.clear();
    g_pl9_store.scores.clear();
    g_pl9_store.display_sidebar.clear();
    g_pl9_store.display_list.clear();
    g_pl9_store.display_belowname.clear();
    g_pl9_store.teams.clear();
    g_pl9_store.team_members.clear();
    g_pl9_store.bossbars.clear();
    g_pl9_store.sound_events.clear();
    g_pl9_store.particle_events.clear();
}

fn pl9_clear_title_events() {
    g_pl9_store.title_events.clear();
}

fn pl9_clear_sound_events() {
    g_pl9_store.sound_events.clear();
}

fn pl9_clear_particle_events() {
    g_pl9_store.particle_events.clear();
}

fn copy_m16(dst: u8[..16]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 16 { src.len } else { 16 };
    for i in n { dst.push(src[i]); }
}

fn copy_m24(dst: u8[..24]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 24 { src.len } else { 24 };
    for i in n { dst.push(src[i]); }
}

fn copy_m32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn copy_m64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn copy_m128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 128 { src.len } else { 128 };
    for i in n { dst.push(src[i]); }
}

fn pl9_find_objective(name: const u8[:]) -> i64 {
    for i in g_pl9_store.objectives.len {
        if eq_ci(g_pl9_store.objectives[i].name, name) { return i; }
    }
    return -1;
}

fn pl9_find_score(holder: const u8[:], obj: const u8[:]) -> i64 {
    for i in g_pl9_store.scores.len {
        if eq_ci(g_pl9_store.scores[i].holder, holder) && eq_ci(g_pl9_store.scores[i].objective, obj) {
            return i;
        }
    }
    return -1;
}

fn pl9_find_team(name: const u8[:]) -> i64 {
    for i in g_pl9_store.teams.len {
        if eq_ci(g_pl9_store.teams[i].name, name) { return i; }
    }
    return -1;
}

fn pl9_find_bossbar(id: const u8[:]) -> i64 {
    for i in g_pl9_store.bossbars.len {
        if eq_ci(g_pl9_store.bossbars[i].id, id) { return i; }
    }
    return -1;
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
            if p.edition == version::Edition.Java && first_lc == "give" && eid == player::EFFECT_INSTANT_HEALTH {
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

    // --- /attribute <target> <attribute> <get|base get|base set <value>> ------------
    if cmd == "attribute" {
        if !check_perm_level(sender, is_console, perms, "attribute", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "attribute"); return true; }
        if nargs < 3 {
            return fail_cmd(res, "Usage: /attribute <target> <attribute> <get|base get|base set <value>>");
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len != 1 {
            return fail_cmd(res, "Exactly one entity is required for /attribute");
        }
        let pidx = targets.indices[0];
        let uname = pmgr.players[pidx].username;
        let attr_lc = lower_copy96(args.tokens[2]);
        let attr = strip_minecraft_prefix(attr_lc);
        let sub = lower_copy32(args.tokens[3]);
        var aidx: i64 = -1;
        for i in g_pl9_store.attrs.len {
            if eq_ci(g_pl9_store.attrs[i].entity, uname) && g_pl9_store.attrs[i].attr == attr {
                aidx = i;
                break;
            }
        }
        if sub == "get" || (sub == "base" && nargs >= 4 && lower_copy32(args.tokens[4]) == "get") {
            let cur_val = if aidx >= 0 {
                g_pl9_store.attrs[aidx].base
            } else if attr == "max_health" || attr == "generic.max_health" {
                pmgr.players[pidx].max_health
            } else {
                0.0
            };
            res.arg_i32 = cur_val as i32;
            var buf: u8[>..] = [];
            format(buf, "Attribute ", attr, " for ", uname, " is ", cur_val);
            set_out(res, buf);
            return true;
        }
        if sub == "base" && nargs >= 5 && lower_copy32(args.tokens[4]) == "set" {
            let v, ok_v = parse_f64(args.tokens[5]);
            if !ok_v { return fail_cmd(res, "Invalid attribute value"); }
            if aidx >= 0 {
                g_pl9_store.attrs[aidx].base = v;
            } else {
                var rec = AttrEntry {};
                copy_m32(rec.entity, uname);
                copy_m64(rec.attr, attr);
                rec.base = v;
                g_pl9_store.attrs.push(rec);
            }
            if attr == "max_health" || attr == "generic.max_health" {
                if v >= 1.0 { pmgr.players[pidx].max_health = v as f32; }
            }
            res.arg_i32 = v as i32;
            var buf: u8[>..] = [];
            format(buf, "Base value of ", attr, " for ", uname, " set to ", v);
            set_out(res, buf);
            return true;
        }
        return fail_cmd(res, "Usage: /attribute <target> <attribute> <get|base get|base set <value>>");
    }

    // --- /tag <targets> <add <name>|remove <name>|list> -----------------------------
    if cmd == "tag" {
        if !check_perm_level(sender, is_console, perms, "tag", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "tag"); return true; }
        if nargs < 2 { return fail_cmd(res, "Usage: /tag <targets> <add <name>|remove <name>|list>"); }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len == 0 { return fail_cmd(res, "No entity was found"); }
        let sub = lower_copy32(args.tokens[2]);
        if sub == "add" && nargs >= 3 {
            let tname = args.tokens[3];
            var added: i32 = 0;
            for pidx in targets.indices {
                let uname = pmgr.players[pidx].username;
                var exists = false;
                for e in g_pl9_store.tags {
                    if eq_ci(e.entity, uname) && eq_ci(e.tag, tname) { exists = true; break; }
                }
                if !exists {
                    var rec = TagEntry {};
                    copy_m32(rec.entity, uname);
                    copy_m32(rec.tag, tname);
                    g_pl9_store.tags.push(rec);
                    add_entity_tag(uname, tname);
                    added++;
                }
            }
            if added == 0 { return fail_cmd(res, "Target already has tag"); }
            res.arg_i32 = added;
            set_out(res, "Added tag");
            return true;
        }
        if sub == "remove" && nargs >= 3 {
            let tname = args.tokens[3];
            var removed: i32 = 0;
            for pidx in targets.indices {
                let uname = pmgr.players[pidx].username;
                for &e in g_pl9_store.tags {
                    if eq_ci(e.entity, uname) && eq_ci(e.tag, tname) {
                        e.entity.clear();
                        e.tag.clear();
                        remove_entity_tag(uname, tname);
                        removed++;
                    }
                }
            }
            if removed == 0 { return fail_cmd(res, "Target does not have tag"); }
            res.arg_i32 = removed;
            set_out(res, "Removed tag");
            return true;
        }
        if sub == "list" {
            var cnt: i32     = 0;
            var buf: u8[>..] = [];
            buf.append("Tags: ");
            for pidx in targets.indices {
                let uname = pmgr.players[pidx].username;
                for e in g_pl9_store.tags {
                    if e.entity.len > 0 && eq_ci(e.entity, uname) {
                        if cnt > 0 { buf.append(", "); }
                        buf.append(e.tag);
                        cnt++;
                    }
                }
            }
            res.arg_i32 = cnt;
            set_out(res, buf);
            return true;
        }
        return fail_cmd(res, "Usage: /tag <targets> <add <name>|remove <name>|list>");
    }

    // --- /title <targets> <clear|reset|title|subtitle|actionbar|times> --------------
    if cmd == "title" {
        if !check_perm_level(sender, is_console, perms, "title", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "title"); return true; }
        if nargs < 2 { return fail_cmd(res, "Usage: /title <targets> <clear|reset|title|subtitle|actionbar|times> ..."); }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len == 0 { return fail_cmd(res, "No player was found"); }
        let sub = lower_copy32(args.tokens[2]);
        var fi:  i32     = 10;
        var st:  i32     = 70;
        var fo:  i32     = 20;
        var txt: u8[>..] = [];
        if sub == "times" {
            if nargs < 5 { return fail_cmd(res, "Usage: /title <targets> times <fadeIn> <stay> <fadeOut>"); }
            let a, oa = parse_strict_i64(args.tokens[3]);
            let b, ob = parse_strict_i64(args.tokens[4]);
            let c, oc = parse_strict_i64(args.tokens[5]);
            if !oa || !ob || !oc || a < 0 || b < 0 || c < 0 { return fail_cmd(res, "Invalid title times"); }
            fi = a as i32;
            st = b as i32;
            fo = c as i32;
        } else if sub == "title" || sub == "subtitle" || sub == "actionbar" {
            if nargs < 3 { return fail_cmd(res, "Missing title text"); }
            join_args(args, 3, txt);
        } else if sub != "clear" && sub != "reset" {
            return fail_cmd(res, "Unknown /title subcommand");
        }
        for pidx in targets.indices {
            var ev = TitleEvent {};
            copy_m32(ev.target, pmgr.players[pidx].username);
            copy_m16(ev.kind, sub);
            copy_m128(ev.text, txt);
            ev.fade_in = fi;
            ev.stay = st;
            ev.fade_out = fo;
            g_pl9_store.title_events.push(ev);
        }
        res.arg_i32 = targets.indices.len as i32;
        set_out(res, "Queued title update");
        return true;
    }

    // --- /scoreboard <objectives|players> ... ---------------------------------------
    if cmd == "scoreboard" {
        if !check_perm_level(sender, is_console, perms, "scoreboard", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "scoreboard"); return true; }
        if nargs < 2 { return fail_cmd(res, "Usage: /scoreboard <objectives|players> ..."); }
        let grp = lower_copy32(args.tokens[1]);
        let sub = lower_copy32(args.tokens[2]);
        if grp == "objectives" {
            if sub == "list" {
                res.arg_i32 = g_pl9_store.objectives.len as i32;
                set_out(res, "Listed scoreboard objectives");
                return true;
            }
            if sub == "add" && nargs >= 4 {
                if pl9_find_objective(args.tokens[3]) >= 0 { return fail_cmd(res, "Objective already exists"); }
                var obj = ScoreObjective {};
                copy_m32(obj.name, args.tokens[3]);
                copy_m32(obj.criteria, args.tokens[4]);
                if nargs >= 5 { copy_m64(obj.display_name, args.tokens[5]); } else { copy_m64(obj.display_name, args.tokens[3]); }
                g_pl9_store.objectives.push(obj);
                res.arg_i32 = g_pl9_store.objectives.len as i32;
                set_out(res, "Created objective");
                return true;
            }
            if sub == "remove" && nargs >= 3 {
                let oname = args.tokens[3];
                let oi = pl9_find_objective(oname);
                if oi < 0 { return fail_cmd(res, "Unknown objective"); }
                let last = g_pl9_store.objectives.len - 1;
                if oi != last { g_pl9_store.objectives[oi] = g_pl9_store.objectives[last]; }
                let _ = g_pl9_store.objectives.pop();
                if eq_ci(g_pl9_store.display_sidebar, oname) { g_pl9_store.display_sidebar.clear(); }
                if eq_ci(g_pl9_store.display_list, oname) { g_pl9_store.display_list.clear(); }
                if eq_ci(g_pl9_store.display_belowname, oname) { g_pl9_store.display_belowname.clear(); }
                for &s in g_pl9_store.scores {
                    if eq_ci(s.objective, oname) {
                        s.holder.clear();
                        s.objective.clear();
                        s.value = 0;
                    }
                }
                set_out(res, "Removed objective");
                return true;
            }
            if sub == "setdisplay" && nargs >= 3 {
                let slot = lower_copy32(args.tokens[3]);
                let oname: const u8[:] = if nargs >= 4 { args.tokens[4] } else { "" };
                if oname.len > 0 && pl9_find_objective(oname) < 0 { return fail_cmd(res, "Unknown objective"); }
                if slot == "sidebar" { copy_m32(g_pl9_store.display_sidebar, oname); }
                else if slot == "list" { copy_m32(g_pl9_store.display_list, oname); }
                else if slot == "belowname" { copy_m32(g_pl9_store.display_belowname, oname); }
                else { return fail_cmd(res, "Unknown display slot"); }
                set_out(res, "Updated display slot");
                return true;
            }
            return fail_cmd(res, "Usage: /scoreboard objectives <list|add|remove|setdisplay> ...");
        }
        if grp == "players" {
            if sub == "get" && nargs >= 4 {
                let si = pl9_find_score(args.tokens[3], args.tokens[4]);
                if si < 0 { return fail_cmd(res, "Can't get value of score; none is set"); }
                res.arg_i32 = g_pl9_store.scores[si].value;
                var buf: u8[>..] = [];
                format(buf, args.tokens[3], " has ", res.arg_i32, " [", args.tokens[4], "]");
                set_out(res, buf);
                return true;
            }
            if (sub == "set" || sub == "add" || sub == "remove") && nargs >= 5 {
                let holder = args.tokens[3];
                let obj = args.tokens[4];
                if pl9_find_objective(obj) < 0 { return fail_cmd(res, "Unknown objective"); }
                let amt64, ok_a = parse_strict_i64(args.tokens[5]);
                if !ok_a { return fail_cmd(res, "Invalid score amount"); }
                let amt = amt64 as i32;
                let si = pl9_find_score(holder, obj);
                var nv: i32 = amt;
                if si >= 0 {
                    if sub == "set" { nv = amt; }
                    else if sub == "add" { nv = g_pl9_store.scores[si].value + amt; }
                    else { nv = g_pl9_store.scores[si].value - amt; }
                    g_pl9_store.scores[si].value = nv;
                } else {
                    if sub == "remove" { nv = -amt; }
                    var sv = ScoreValue {};
                    copy_m32(sv.holder, holder);
                    copy_m32(sv.objective, obj);
                    sv.value = nv;
                    g_pl9_store.scores.push(sv);
                }
                res.arg_i32 = nv;
                set_out(res, "Updated score");
                return true;
            }
            if sub == "reset" && nargs >= 3 {
                let holder = args.tokens[3];
                let obj: const u8[:] = if nargs >= 4 { args.tokens[4] } else { "" };
                for &s in g_pl9_store.scores {
                    if eq_ci(s.holder, holder) && (obj.len == 0 || eq_ci(s.objective, obj)) {
                        s.holder.clear();
                        s.objective.clear();
                        s.value = 0;
                    }
                }
                set_out(res, "Reset score");
                return true;
            }
            if sub == "list" {
                var active: i32 = 0;
                for s in g_pl9_store.scores {
                    if s.holder.len > 0 { active++; }
                }
                res.arg_i32 = active;
                set_out(res, "Listed tracked players");
                return true;
            }
            return fail_cmd(res, "Usage: /scoreboard players <list|get|set|add|remove|reset> ...");
        }
        return fail_cmd(res, "Usage: /scoreboard <objectives|players> ...");
    }

    // --- /team <list|add|remove|empty|join|leave|modify> ----------------------------
    if cmd == "team" {
        if !check_perm_level(sender, is_console, perms, "team", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "team"); return true; }
        if nargs < 1 { return fail_cmd(res, "Usage: /team <list|add|remove|empty|join|leave|modify> ..."); }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "list" {
            res.arg_i32 = g_pl9_store.teams.len as i32;
            set_out(res, "Listed teams");
            return true;
        }
        if sub == "add" && nargs >= 2 {
            if pl9_find_team(args.tokens[2]) >= 0 { return fail_cmd(res, "Team already exists"); }
            var t = TeamRecord {};
            copy_m32(t.name, args.tokens[2]);
            g_pl9_store.teams.push(t);
            res.arg_i32 = g_pl9_store.teams.len as i32;
            set_out(res, "Created team");
            return true;
        }
        if sub == "remove" && nargs >= 2 {
            let tname = args.tokens[2];
            let ti = pl9_find_team(tname);
            if ti < 0 { return fail_cmd(res, "Unknown team"); }
            let last = g_pl9_store.teams.len - 1;
            if ti != last { g_pl9_store.teams[ti] = g_pl9_store.teams[last]; }
            let _ = g_pl9_store.teams.pop();
            for &m in g_pl9_store.team_members {
                if eq_ci(m.team, tname) {
                    set_entity_team(m.member, "");
                    m.member.clear();
                    m.team.clear();
                }
            }
            set_out(res, "Removed team");
            return true;
        }
        if sub == "join" && nargs >= 3 {
            if pl9_find_team(args.tokens[2]) < 0 { return fail_cmd(res, "Unknown team"); }
            let member = args.tokens[3];
            var found = false;
            for &m in g_pl9_store.team_members {
                if eq_ci(m.member, member) {
                    copy_m32(m.team, args.tokens[2]);
                    found = true;
                    break;
                }
            }
            if !found {
                var rec = TeamMember {};
                copy_m32(rec.member, member);
                copy_m32(rec.team, args.tokens[2]);
                g_pl9_store.team_members.push(rec);
            }
            set_entity_team(member, args.tokens[2]);
            res.arg_i32 = 1;
            set_out(res, "Added member to team");
            return true;
        }
        if sub == "leave" && nargs >= 2 {
            let member = args.tokens[2];
            var removed: i32 = 0;
            for &m in g_pl9_store.team_members {
                if eq_ci(m.member, member) {
                    m.member.clear();
                    m.team.clear();
                    removed++;
                }
            }
            set_entity_team(member, "");
            res.arg_i32 = removed;
            set_out(res, "Removed member from team");
            return true;
        }
        if sub == "empty" && nargs >= 2 {
            let tname = args.tokens[2];
            if pl9_find_team(tname) < 0 { return fail_cmd(res, "Unknown team"); }
            var removed: i32 = 0;
            for &m in g_pl9_store.team_members {
                if eq_ci(m.team, tname) {
                    set_entity_team(m.member, "");
                    m.member.clear();
                    m.team.clear();
                    removed++;
                }
            }
            res.arg_i32 = removed;
            set_out(res, "Emptied team");
            return true;
        }
        if sub == "modify" && nargs >= 4 {
            let ti = pl9_find_team(args.tokens[2]);
            if ti < 0 { return fail_cmd(res, "Unknown team"); }
            let prop = lower_copy32(args.tokens[3]);
            if prop == "color" { copy_m24(g_pl9_store.teams[ti].color, args.tokens[4]); }
            else if prop == "friendlyfire" {
                let b = lower_copy32(args.tokens[4]);
                if b != "true" && b != "false" { return fail_cmd(res, "Expected true or false"); }
                g_pl9_store.teams[ti].friendly_fire = b == "true";
            } else if prop == "prefix" { copy_m32(g_pl9_store.teams[ti].prefix, args.tokens[4]); }
            else if prop == "suffix" { copy_m32(g_pl9_store.teams[ti].suffix, args.tokens[4]); }
            else { return fail_cmd(res, "Unknown team option"); }
            set_out(res, "Modified team");
            return true;
        }
        return fail_cmd(res, "Usage: /team <list|add|remove|empty|join|leave|modify> ...");
    }

    // --- /bossbar <list|add|remove|get|set> ... -------------------------------------
    if cmd == "bossbar" {
        if !check_perm_level(sender, is_console, perms, "bossbar", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "bossbar"); return true; }
        if nargs < 1 { return fail_cmd(res, "Usage: /bossbar <list|add|remove|get|set> ..."); }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "list" {
            res.arg_i32 = g_pl9_store.bossbars.len as i32;
            set_out(res, "Listed bossbars");
            return true;
        }
        if sub == "add" && nargs >= 3 {
            if pl9_find_bossbar(args.tokens[2]) >= 0 { return fail_cmd(res, "Bossbar already exists"); }
            var bb = BossbarRecord {};
            copy_m64(bb.id, args.tokens[2]);
            copy_m128(bb.name, args.tokens[3]);
            g_pl9_store.bossbars.push(bb);
            res.arg_i32 = g_pl9_store.bossbars.len as i32;
            set_out(res, "Created custom bossbar");
            return true;
        }
        if sub == "remove" && nargs >= 2 {
            let bi = pl9_find_bossbar(args.tokens[2]);
            if bi < 0 { return fail_cmd(res, "Unknown bossbar"); }
            let last = g_pl9_store.bossbars.len - 1;
            if bi != last { g_pl9_store.bossbars[bi] = g_pl9_store.bossbars[last]; }
            let _ = g_pl9_store.bossbars.pop();
            set_out(res, "Removed custom bossbar");
            return true;
        }
        if sub == "get" && nargs >= 3 {
            let bi = pl9_find_bossbar(args.tokens[2]);
            if bi < 0 { return fail_cmd(res, "Unknown bossbar"); }
            let prop = lower_copy32(args.tokens[3]);
            if prop == "value" { res.arg_i32 = g_pl9_store.bossbars[bi].value; }
            else if prop == "max" { res.arg_i32 = g_pl9_store.bossbars[bi].max_val; }
            else if prop == "visible" { res.arg_i32 = if g_pl9_store.bossbars[bi].visible { 1 } else { 0 }; }
            else { return fail_cmd(res, "Unknown bossbar property"); }
            set_out(res, "Queried custom bossbar");
            return true;
        }
        if sub == "set" && nargs >= 4 {
            let bi = pl9_find_bossbar(args.tokens[2]);
            if bi < 0 { return fail_cmd(res, "Unknown bossbar"); }
            let prop = lower_copy32(args.tokens[3]);
            if prop == "value" {
                let v, ok = parse_strict_i64(args.tokens[4]);
                if !ok || v < 0 { return fail_cmd(res, "Invalid bossbar value"); }
                g_pl9_store.bossbars[bi].value = v as i32;
            } else if prop == "max" {
                let v, ok = parse_strict_i64(args.tokens[4]);
                if !ok || v < 1 { return fail_cmd(res, "Invalid bossbar max"); }
                g_pl9_store.bossbars[bi].max_val = v as i32;
            } else if prop == "visible" {
                let b = lower_copy32(args.tokens[4]);
                if b != "true" && b != "false" { return fail_cmd(res, "Expected true or false"); }
                g_pl9_store.bossbars[bi].visible = b == "true";
            } else if prop == "color" {
                copy_m16(g_pl9_store.bossbars[bi].color, args.tokens[4]);
            } else if prop == "style" {
                copy_m24(g_pl9_store.bossbars[bi].style, args.tokens[4]);
            } else if prop == "name" {
                copy_m128(g_pl9_store.bossbars[bi].name, args.tokens[4]);
            } else {
                return fail_cmd(res, "Unknown bossbar property");
            }
            set_out(res, "Updated custom bossbar");
            return true;
        }
        return fail_cmd(res, "Usage: /bossbar <list|add|remove|get|set> ...");
    }

    // --- /playsound <sound> <source> <targets> [x y z] [vol] [pitch] ----------------
    if cmd == "playsound" {
        if !check_perm_level(sender, is_console, perms, "playsound", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "playsound"); return true; }
        if nargs < 3 { return fail_cmd(res, "Usage: /playsound <sound> <source> <targets> [x y z] [volume] [pitch]"); }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[3]);
        if !ok_sel || targets.indices.len == 0 { return fail_cmd(res, "No player was found"); }
        var sx, sy, sz = sender_pos(pmgr, sender);
        if nargs >= 6 {
            let nx, ox = parse_coord_f64(args.tokens[4], sx);
            let ny, oy = parse_coord_f64(args.tokens[5], sy);
            let nz, oz = parse_coord_f64(args.tokens[6], sz);
            if !ox || !oy || !oz { return fail_cmd(res, "Invalid coordinates for /playsound"); }
            sx = nx; sy = ny; sz = nz;
        }
        var vol: f32 = 1.0;
        var pit: f32 = 1.0;
        if nargs >= 7 {
            let v, ok = parse_f64(args.tokens[7]);
            if !ok || v < 0.0 { return fail_cmd(res, "Invalid volume"); }
            vol = v as f32;
        }
        if nargs >= 8 {
            let p, ok = parse_f64(args.tokens[8]);
            if !ok || p < 0.0 || p > 2.0 { return fail_cmd(res, "Invalid pitch (0..2)"); }
            pit = p as f32;
        }
        for pidx in targets.indices {
            var ev = SoundCmdEvent {};
            copy_m32(ev.target, pmgr.players[pidx].username);
            copy_m64(ev.sound, args.tokens[1]);
            copy_m24(ev.source, args.tokens[2]);
            ev.stop = false;
            ev.x = sx; ev.y = sy; ev.z = sz;
            ev.volume = vol; ev.pitch = pit;
            g_pl9_store.sound_events.push(ev);
        }
        res.arg_i32 = targets.indices.len as i32;
        set_out(res, "Played sound");
        return true;
    }

    // --- /stopsound <targets> [source] [sound] --------------------------------------
    if cmd == "stopsound" {
        if !check_perm_level(sender, is_console, perms, "stopsound", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "stopsound"); return true; }
        if nargs < 1 { return fail_cmd(res, "Usage: /stopsound <targets> [source] [sound]"); }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len == 0 { return fail_cmd(res, "No player was found"); }
        let src: const u8[:] = if nargs >= 2 { args.tokens[2] } else { "*" };
        let snd: const u8[:] = if nargs >= 3 { args.tokens[3] } else { "" };
        for pidx in targets.indices {
            var ev = SoundCmdEvent {};
            copy_m32(ev.target, pmgr.players[pidx].username);
            copy_m24(ev.source, src);
            copy_m64(ev.sound, snd);
            ev.stop = true;
            g_pl9_store.sound_events.push(ev);
        }
        res.arg_i32 = targets.indices.len as i32;
        set_out(res, "Stopped sound");
        return true;
    }

    // --- /particle <name> [x y z] [dx dy dz] [speed] [count] ------------------------
    if cmd == "particle" {
        if !check_perm_level(sender, is_console, perms, "particle", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "particle"); return true; }
        if nargs < 1 { return fail_cmd(res, "Usage: /particle <name> [x y z] [dx dy dz] [speed] [count]"); }
        var ev = ParticleCmdEvent {};
        copy_m64(ev.name, args.tokens[1]);
        let sx, sy, sz = sender_pos(pmgr, sender);
        ev.x = sx; ev.y = sy; ev.z = sz;
        if nargs >= 4 {
            let nx, ox = parse_coord_f64(args.tokens[2], sx);
            let ny, oy = parse_coord_f64(args.tokens[3], sy);
            let nz, oz = parse_coord_f64(args.tokens[4], sz);
            if !ox || !oy || !oz { return fail_cmd(res, "Invalid coordinates for /particle"); }
            ev.x = nx; ev.y = ny; ev.z = nz;
        }
        if nargs >= 9 {
            let dx, o1 = parse_f64(args.tokens[5]);
            let dy, o2 = parse_f64(args.tokens[6]);
            let dz, o3 = parse_f64(args.tokens[7]);
            let sp, o4 = parse_f64(args.tokens[8]);
            let cnt, o5 = parse_strict_i64(args.tokens[9]);
            if !o1 || !o2 || !o3 || !o4 || !o5 || cnt < 0 { return fail_cmd(res, "Invalid /particle parameters"); }
            ev.dx = dx; ev.dy = dy; ev.dz = dz; ev.speed = sp; ev.count = cnt as i32;
        }
        g_pl9_store.particle_events.push(ev);
        res.arg_i32 = ev.count;
        set_out(res, "Displayed particle");
        return true;
    }

    return false;
}
