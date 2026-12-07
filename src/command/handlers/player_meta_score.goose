// Player metadata, tag, title, scoreboard, and team commands (/attribute, /tag, /title, /scoreboard, /team).
namespace command;

import std;
import core.version;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser.parser;
import command.selector.selector;
import command.state.advancement;
import command.state.recipe_book;

// =============================================================================
// Hard-DAG Domain State & Event Queues (ICR-XT4-01: zero src/protocol/* imports)
// =============================================================================

import command.state.player_meta_store;
import command.state.parity_store;

const MAX_TITLE_EVENTS: i64 = 4096;
const MAX_HEALTH_CLAMP: f64 = 1024.0;
const MAX_ENTITY_TAGS:  i32 = 1024; // Vanilla Java 26.3 Entity.MAX_TAG_COUNT

fn is_valid_word_id32(s: const u8[:]) -> bool {
    if s.len == 0 || s.len > 32 { return false; }
    for i in s.len {
        if !is_brigadier_unquoted_char(s[i]) { return false; }
    }
    return true;
}

// Canonical Vanilla Java 26.3 ChatFormatting colors + "reset" (TeamColorArgument).
fn is_valid_team_color(c: const u8[:]) -> bool {
    return c == "reset"
        || c == "black" || c == "dark_blue" || c == "dark_green" || c == "dark_aqua"
        || c == "dark_red" || c == "dark_purple" || c == "gold" || c == "gray"
        || c == "dark_gray" || c == "blue" || c == "green" || c == "aqua"
        || c == "red" || c == "light_purple" || c == "yellow" || c == "white";
}

// Exact two's-complement 32-bit wrap matching Java int arithmetic without signed overflow UB.
fn wrap_i32_from_i64(v: i64) -> i32 {
    let u = (v as u64) & 0xFFFFFFFF;
    if u >= 0x80000000 {
        return ((u as i64) - 4294967296) as i32;
    }
    return u as i32;
}

// Java Math.floorDiv(int, int); caller must guarantee b != 0.
fn java_floor_div_i32(a: i32, b: i32) -> i32 {
    if b == 0 { return 0; }
    let la = a as i64;
    let lb = b as i64;
    var q = la / lb;
    let r = la % lb;
    if r != 0 && ((la < 0) != (lb < 0)) {
        q = q - 1;
    }
    return wrap_i32_from_i64(q);
}

// Java Math.floorMod(int, int); caller must guarantee b != 0.
fn java_floor_mod_i32(a: i32, b: i32) -> i32 {
    if b == 0 { return 0; }
    let la = a as i64;
    let lb = b as i64;
    var m = la % lb;
    if m != 0 && ((m < 0) != (lb < 0)) {
        m = m + lb;
    }
    return m as i32;
}

fn push_unique_str32(out: u8[..32][>..]&, val: const u8[:]) {
    if val.len == 0 || val.len > 32 { return; }
    for i in out.len {
        if eq_ci(out[i], val) { return; }
    }
    var item: u8[..32] = "";
    copy_m32(item, val);
    out.push(item);
}

// Resolve Vanilla minecraft:score_holder argument: selectors (@a/@p/@r/@s/@e/@n), wildcard (*),
// or literal player / fake-player names (e.g. #counter).
fn resolve_score_holders(
    pmgr:           player::Manager&,
    sender:         const u8[:],
    token:          const u8[:],
    allow_wildcard: bool,
    single_only:    bool,
    out:            u8[..32][>..]&,
) -> bool {
    out.clear();
    if token.len == 0 { return false; }
    if token == "*" {
        if !allow_wildcard || single_only { return false; }
        for s in g_pl9_store.scores {
            if s.holder.len > 0 {
                push_unique_str32(out, s.holder);
            }
        }
        return out.len > 0;
    }
    if token[0] == '@' {
        let targets, ok_sel = resolve_targets(pmgr, sender, token);
        if !ok_sel || targets.indices.len == 0 { return false; }
        if single_only && targets.indices.len != 1 { return false; }
        for pidx in targets.indices {
            push_unique_str32(out, pmgr.players[pidx].username);
        }
        return out.len > 0;
    }
    if token.len > 32 { return false; }
    push_unique_str32(out, token);
    return out.len > 0;
}

fn pl9_get_or_create_score(holder: const u8[:], obj: const u8[:]) -> i64 {
    let si = pl9_find_score(holder, obj);
    if si >= 0 { return si; }
    var sv = ScoreValue {};
    copy_m32(sv.holder, holder);
    copy_m32(sv.objective, obj);
    sv.value = 0;
    g_pl9_store.scores.push(sv);
    bump_score_rev();
    return g_pl9_store.scores.len - 1;
}

fn pl9_is_trigger_enabled(player_name: const u8[:], obj: const u8[:]) -> bool {
    for t in g_parity_store.triggers {
        if eq_ci(t.player, player_name) && eq_ci(t.objective, obj) {
            return t.enabled;
        }
    }
    return false;
}

fn cmdscore_purge_triggers_for_objective(obj: const u8[:]) {
    var ti: i64 = 0;
    while ti < g_parity_store.triggers.len {
        if g_parity_store.triggers[ti].objective.len > 0 && eq_ci(g_parity_store.triggers[ti].objective, obj) {
            let last = g_parity_store.triggers.len - 1;
            if ti != last { g_parity_store.triggers[ti] = g_parity_store.triggers[last]; }
            let _ = g_parity_store.triggers.pop();
        } else {
            ti++;
        }
    }
}

fn cmdscore_purge_triggers_for_holder(holder: const u8[:], obj: const u8[:]) {
    var ti: i64 = 0;
    while ti < g_parity_store.triggers.len {
        if g_parity_store.triggers[ti].player.len > 0
            && eq_ci(g_parity_store.triggers[ti].player, holder)
            && (obj.len == 0 || eq_ci(g_parity_store.triggers[ti].objective, obj))
        {
            let last = g_parity_store.triggers.len - 1;
            if ti != last { g_parity_store.triggers[ti] = g_parity_store.triggers[last]; }
            let _ = g_parity_store.triggers.pop();
        } else {
            ti++;
        }
    }
}

fn is_valid_score_operation(op: const u8[:]) -> bool {
    return op == "=" || op == "+=" || op == "-=" || op == "*="
        || op == "/=" || op == "%=" || op == "<" || op == ">" || op == "><";
}

fn score_is_finite(v: f64) -> bool {
    return v == v && (v - v) == 0.0;
}

fn clamp_f64_to_i32(v: f64) -> i32 {
    if !score_is_finite(v) { return 0; }
    if v >= 2147483647.0 { return 2147483647; }
    if v <= -2147483648.0 { return -2147483648; }
    return v as i32;
}

// Vanilla Java 26.3 minecraft:time (min=0) parser: accepts <number>[t|s|d] (ticks, seconds, days).
fn parse_title_time_ticks(tok: const u8[:]) -> i32, bool {
    if tok.len == 0 { return 0, false; }
    let last = tok[tok.len - 1];
    var mult: f64 = 1.0;
    var num_slice = tok;
    if last == 't' || last == 'T' {
        mult = 1.0;
        num_slice = tok[..tok.len - 1];
    } else if last == 's' || last == 'S' {
        mult = 20.0;
        num_slice = tok[..tok.len - 1];
    } else if last == 'd' || last == 'D' {
        mult = 24000.0;
        num_slice = tok[..tok.len - 1];
    }
    if num_slice.len == 0 { return 0, false; }
    let v, ok = parse_f64(num_slice);
    if !ok || !score_is_finite(v) || v < 0.0 { return 0, false; }
    let ticks = v * mult;
    if !score_is_finite(ticks) || ticks < 0.0 { return 0, false; }
    if ticks >= 2147483647.0 { return 2147483647, true; }
    return (ticks + 0.5) as i32, true;
}

// Canonical Vanilla Java 26.3 default base values for player attributes.
fn default_player_attribute_base(attr: const u8[:], p: player::Player&) -> f64 {
    if attr == "max_health" || attr == "generic.max_health" { return p.max_health; }
    if attr == "movement_speed" || attr == "generic.movement_speed" { return 0.1; }
    if attr == "attack_damage" || attr == "generic.attack_damage" { return 1.0; }
    if attr == "attack_speed" || attr == "generic.attack_speed" { return 4.0; }
    if attr == "scale" || attr == "generic.scale" { return 1.0; }
    if attr == "gravity" || attr == "generic.gravity" { return 0.08; }
    if attr == "step_height" || attr == "generic.step_height" { return 0.6; }
    if attr == "block_interaction_range" || attr == "player.block_interaction_range" { return 4.5; }
    if attr == "entity_interaction_range" || attr == "player.entity_interaction_range" { return 3.0; }
    if attr == "jump_strength" || attr == "generic.jump_strength" { return 0.42; }
    if attr == "safe_fall_distance" || attr == "generic.safe_fall_distance" { return 3.0; }
    if attr == "fall_damage_multiplier" || attr == "generic.fall_damage_multiplier" { return 1.0; }
    if attr == "block_break_speed" || attr == "player.block_break_speed" { return 1.0; }
    if attr == "sneaking_speed" || attr == "player.sneaking_speed" { return 0.3; }
    if attr == "submerged_mining_speed" || attr == "player.submerged_mining_speed" { return 0.2; }
    if attr == "burning_time" || attr == "generic.burning_time" { return 1.0; }
    if attr == "max_absorption" || attr == "generic.max_absorption" { return p.max_absorption; }
    return 0.0;
}

fn effective_player_attribute_value(attr: const u8[:], base_val: f64, p: player::Player&) -> f64 {
    if attr == "movement_speed" || attr == "generic.movement_speed" {
        return base_val * player::movement_speed_multiplier(p);
    }
    if attr == "attack_speed" || attr == "generic.attack_speed" {
        return base_val * player::attack_speed_multiplier(p);
    }
    if attr == "attack_damage" || attr == "generic.attack_damage" {
        let v = base_val + player::melee_damage_modifier(p);
        return if v > 0.0 { v } else { 0.0 };
    }
    if attr == "luck" || attr == "generic.luck" {
        var v = base_val;
        let lk = player::effect_amplifier(p, player::EFFECT_LUCK);
        if lk >= 0 { v += lk + 1; }
        let ul = player::effect_amplifier(p, player::EFFECT_UNLUCK);
        if ul >= 0 { v -= ul + 1; }
        return v;
    }
    return base_val;
}

fn dispatch_player_meta_score(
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
    // --- /attribute <target> <attribute> <get|base get|base set <value>|base reset> -
    if cmd == "attribute" {
        if !check_perm_level(sender, is_console, perms, "attribute", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "attribute"); return true; }
        if nargs < 3 {
            return fail_cmd(res, "Usage: /attribute <target> <attribute> <get|base get|base set <value>|base reset>");
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len != 1 {
            return fail_cmd(res, "Exactly one entity is required for /attribute");
        }
        let pidx = targets.indices[0];
        let uname = pmgr.players[pidx].username;
        if uname.len == 0 || uname.len > 32 {
            return fail_cmd(res, "Entity name must be 1..32 bytes");
        }
        if args.tokens[2].len == 0 || args.tokens[2].len > 74 {
            return fail_cmd(res, "Attribute name must be 1..64 bytes");
        }
        let attr_lc = lower_copy96(args.tokens[2]);
        let attr = strip_minecraft_prefix(attr_lc);
        if attr.len == 0 || attr.len > 64 {
            return fail_cmd(res, "Attribute name must be 1..64 bytes");
        }
        let sub = lower_copy32(args.tokens[3]);
        var aidx: i64 = -1;
        for i in g_pl9_store.attrs.len {
            if g_pl9_store.attrs[i].entity.len > 0 && eq_ci(g_pl9_store.attrs[i].entity, uname) && g_pl9_store.attrs[i].attr == attr {
                aidx = i;
                break;
            }
        }
        if sub == "get" || (sub == "base" && nargs >= 4 && lower_copy32(args.tokens[4]) == "get") {
            let is_base = sub == "base";
            let base_val = if aidx >= 0 {
                g_pl9_store.attrs[aidx].base
            } else {
                default_player_attribute_base(attr, pmgr.players[pidx])
            };
            let cur_val = if is_base {
                base_val
            } else {
                effective_player_attribute_value(attr, base_val, pmgr.players[pidx])
            };
            var scale: f64 = 1.0;
            let scale_arg: i64 = if is_base { 5 } else { 4 };
            if nargs >= scale_arg {
                let sc, ok_sc = parse_f64(args.tokens[scale_arg]);
                if !ok_sc || !score_is_finite(sc) { return fail_cmd(res, "Invalid attribute scale"); }
                scale = sc;
            }
            res.arg_i32 = clamp_f64_to_i32(cur_val * scale);
            var buf: u8[>..] = [];
            format(buf, "Attribute ", attr, " for ", uname, " is ", cur_val);
            set_out(res, buf);
            return true;
        }
        if sub == "base" && nargs >= 4 && lower_copy32(args.tokens[4]) == "reset" {
            if aidx >= 0 {
                let last = g_pl9_store.attrs.len - 1;
                if aidx != last { g_pl9_store.attrs[aidx] = g_pl9_store.attrs[last]; }
                let _ = g_pl9_store.attrs.pop();
            }
            if attr == "max_health" || attr == "generic.max_health" {
                pmgr.players[pidx].max_health = 20.0;
                if pmgr.players[pidx].health > pmgr.players[pidx].max_health {
                    pmgr.players[pidx].health = pmgr.players[pidx].max_health;
                }
            }
            let def_v = default_player_attribute_base(attr, pmgr.players[pidx]);
            res.arg_i32 = clamp_f64_to_i32(def_v);
            var buf: u8[>..] = [];
            format(buf, "Base value of ", attr, " for ", uname, " reset to ", def_v);
            set_out(res, buf);
            return true;
        }
        if sub == "base" && nargs >= 5 && lower_copy32(args.tokens[4]) == "set" {
            let v, ok_v = parse_f64(args.tokens[5]);
            if !ok_v || !score_is_finite(v) { return fail_cmd(res, "Invalid attribute value"); }
            var stored = v;
            let is_max_hp = attr == "max_health" || attr == "generic.max_health";
            if is_max_hp {
                if stored < 1.0 { stored = 1.0; }
                else if stored > MAX_HEALTH_CLAMP { stored = MAX_HEALTH_CLAMP; }
            }
            if aidx >= 0 {
                g_pl9_store.attrs[aidx].base = stored;
            } else {
                var rec = AttrEntry {};
                copy_m32(rec.entity, uname);
                copy_m64(rec.attr, attr);
                rec.base = stored;
                g_pl9_store.attrs.push(rec);
            }
            if is_max_hp {
                pmgr.players[pidx].max_health = stored as f32;
                if pmgr.players[pidx].health > pmgr.players[pidx].max_health {
                    pmgr.players[pidx].health = pmgr.players[pidx].max_health;
                }
            }
            res.arg_i32 = clamp_f64_to_i32(stored);
            var buf: u8[>..] = [];
            format(buf, "Base value of ", attr, " for ", uname, " set to ", stored);
            set_out(res, buf);
            return true;
        }
        return fail_cmd(res, "Usage: /attribute <target> <attribute> <get|base get|base set <value>|base reset>");
    }

    // --- /tag <targets> <add <name>|remove <name>|list> -----------------------------
    if cmd == "tag" {
        if !check_perm_level(sender, is_console, perms, "tag", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "tag"); return true; }
        if nargs < 2 { return fail_cmd(res, "Usage: /tag <targets> <add <name>|remove <name>|list>"); }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len == 0 { return fail_cmd(res, "No entity was found"); }
        let sub = lower_copy32(args.tokens[2]);
        if sub == "add" && nargs == 3 {
            let tname = args.tokens[3];
            if !is_valid_word_id32(tname) { return fail_cmd(res, "Tag name must be 1..32 word bytes"); }
            var added: i32 = 0;
            for pidx in targets.indices {
                let uname = pmgr.players[pidx].username;
                if uname.len == 0 || uname.len > 32 { continue; }
                var exists = false;
                var ent_tag_cnt: i32 = 0;
                for e in g_pl9_store.tags {
                    if e.entity.len > 0 && eq_ci(e.entity, uname) {
                        ent_tag_cnt++;
                        if eq_ci(e.tag, tname) { exists = true; break; }
                    }
                }
                if !exists && ent_tag_cnt < MAX_ENTITY_TAGS {
                    var rec = TagEntry {};
                    copy_m32(rec.entity, uname);
                    copy_m32(rec.tag, tname);
                    g_pl9_store.tags.push(rec);
                    add_entity_tag(uname, tname);
                    added++;
                }
            }
            if added == 0 { return fail_cmd(res, "Target either already has the tag or has too many tags"); }
            res.arg_i32 = added;
            var buf: u8[>..] = [];
            if targets.indices.len == 1 {
                format(buf, "Added tag '", tname, "' to ", pmgr.players[targets.indices[0]].username);
            } else {
                format(buf, "Added tag '", tname, "' to ", targets.indices.len, " entities");
            }
            set_out(res, buf);
            return true;
        }
        if sub == "remove" && nargs == 3 {
            let tname = args.tokens[3];
            if !is_valid_word_id32(tname) { return fail_cmd(res, "Tag name must be 1..32 word bytes"); }
            var removed: i32 = 0;
            for pidx in targets.indices {
                let uname = pmgr.players[pidx].username;
                if uname.len == 0 || uname.len > 32 { continue; }
                var ti: i64 = 0;
                while ti < g_pl9_store.tags.len {
                    if g_pl9_store.tags[ti].entity.len > 0 && eq_ci(g_pl9_store.tags[ti].entity, uname) && eq_ci(g_pl9_store.tags[ti].tag, tname) {
                        let last = g_pl9_store.tags.len - 1;
                        if ti != last { g_pl9_store.tags[ti] = g_pl9_store.tags[last]; }
                        let _ = g_pl9_store.tags.pop();
                        remove_entity_tag(uname, tname);
                        removed++;
                    } else {
                        ti++;
                    }
                }
            }
            if removed == 0 { return fail_cmd(res, "Target does not have this tag"); }
            res.arg_i32 = removed;
            var buf: u8[>..] = [];
            if targets.indices.len == 1 {
                format(buf, "Removed tag '", tname, "' from ", pmgr.players[targets.indices[0]].username);
            } else {
                format(buf, "Removed tag '", tname, "' from ", targets.indices.len, " entities");
            }
            set_out(res, buf);
            return true;
        }
        if sub == "list" && nargs == 2 {
            // Vanilla TagCommand.listTags deduplicates tags across multiple entities via HashSet.
            var uniq: u8[..32][>..] = [];
            for pidx in targets.indices {
                let uname = pmgr.players[pidx].username;
                for e in g_pl9_store.tags {
                    if e.entity.len > 0 && eq_ci(e.entity, uname) {
                        push_unique_str32(uniq, e.tag);
                    }
                }
            }
            let cnt = uniq.len as i32;
            var buf: u8[>..] = [];
            if targets.indices.len == 1 {
                let uname = pmgr.players[targets.indices[0]].username;
                if cnt == 0 {
                    format(buf, uname, " has no tags");
                } else {
                    format(buf, uname, " has ", cnt, " tag(s): ");
                    for i in uniq.len {
                        if i > 0 { buf.append(", "); }
                        buf.append(uniq[i]);
                    }
                }
            } else {
                if cnt == 0 {
                    format(buf, "There are no tags on the ", targets.indices.len, " entities");
                } else {
                    format(buf, "The ", targets.indices.len, " entities have ", cnt, " total tag(s): ");
                    for i in uniq.len {
                        if i > 0 { buf.append(", "); }
                        buf.append(uniq[i]);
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
            if nargs != 5 { return fail_cmd(res, "Usage: /title <targets> times <fadeIn> <stay> <fadeOut>"); }
            let a, oa = parse_title_time_ticks(args.tokens[3]);
            let b, ob = parse_title_time_ticks(args.tokens[4]);
            let c, oc = parse_title_time_ticks(args.tokens[5]);
            if !oa || !ob || !oc { return fail_cmd(res, "Invalid title times"); }
            fi = a;
            st = b;
            fo = c;
        } else if sub == "title" || sub == "subtitle" || sub == "actionbar" {
            if nargs < 3 { return fail_cmd(res, "Missing title text"); }
            join_args(args, 3, txt);
        } else if sub == "clear" || sub == "reset" {
            if nargs != 2 { return fail_cmd(res, "Usage: /title <targets> <clear|reset>"); }
        } else {
            return fail_cmd(res, "Unknown /title subcommand");
        }
        for pidx in targets.indices {
            if g_pl9_store.title_events.len >= MAX_TITLE_EVENTS { break; }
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
            if sub == "list" && nargs == 2 {
                let cnt = g_pl9_store.objectives.len as i32;
                res.arg_i32 = cnt;
                var buf: u8[>..] = [];
                if cnt == 0 {
                    buf.append("There are no objectives");
                } else {
                    format(buf, "There are ", cnt, " objective(s): ");
                    for i in g_pl9_store.objectives.len {
                        if i > 0 { buf.append(", "); }
                        let dn: const u8[:] = if g_pl9_store.objectives[i].display_name.len > 0 {
                            g_pl9_store.objectives[i].display_name
                        } else {
                            g_pl9_store.objectives[i].name
                        };
                        format(buf, "[", dn, "]");
                    }
                }
                set_out(res, buf);
                return true;
            }
            if sub == "add" && nargs >= 4 {
                let oname = args.tokens[3];
                let crit = args.tokens[4];
                if !is_valid_word_id32(oname) { return fail_cmd(res, "Objective name must be 1..32 word bytes"); }
                if crit.len == 0 || crit.len > 32 { return fail_cmd(res, "Objective criteria must be 1..32 bytes"); }
                if pl9_find_objective(oname) >= 0 { return fail_cmd(res, "An objective already exists by that name"); }
                var obj = ScoreObjective {};
                copy_m32(obj.name, oname);
                copy_m32(obj.criteria, crit);
                if nargs >= 5 {
                    var dn_buf: u8[>..] = [];
                    join_args(args, 5, dn_buf);
                    copy_m64(obj.display_name, dn_buf);
                } else {
                    copy_m64(obj.display_name, oname);
                }
                var buf: u8[>..] = [];
                format(buf, "Created new objective [", obj.display_name, "]");
                g_pl9_store.objectives.push(obj);
                bump_score_rev();
                res.arg_i32 = g_pl9_store.objectives.len as i32;
                set_out(res, buf);
                return true;
            }
            if sub == "modify" && nargs >= 5 {
                let oname = args.tokens[3];
                if oname.len == 0 || oname.len > 32 { return fail_cmd(res, "Unknown scoreboard objective"); }
                let oi = pl9_find_objective(oname);
                if oi < 0 {
                    var ebuf: u8[>..] = [];
                    format(ebuf, "Unknown scoreboard objective '", oname, "'");
                    return fail_cmd(res, ebuf);
                }
                let prop = lower_copy32(args.tokens[4]);
                if prop == "displayname" {
                    var dn_buf: u8[>..] = [];
                    join_args(args, 5, dn_buf);
                    copy_m64(g_pl9_store.objectives[oi].display_name, dn_buf);
                    bump_score_rev();
                    var buf: u8[>..] = [];
                    format(buf, "Changed the display name of ", g_pl9_store.objectives[oi].name, " to [", g_pl9_store.objectives[oi].display_name, "]");
                    set_out(res, buf);
                    return true;
                }
                return fail_cmd(res, "Unsupported objective modify option (supported: displayname)");
            }
            if sub == "remove" && nargs == 3 {
                let oname = args.tokens[3];
                if oname.len == 0 || oname.len > 32 { return fail_cmd(res, "Unknown scoreboard objective"); }
                let oi = pl9_find_objective(oname);
                if oi < 0 {
                    var ebuf: u8[>..] = [];
                    format(ebuf, "Unknown scoreboard objective '", oname, "'");
                    return fail_cmd(res, ebuf);
                }
                var removed_dn: u8[..64] = "";
                copy_m64(removed_dn, if g_pl9_store.objectives[oi].display_name.len > 0 {
                    g_pl9_store.objectives[oi].display_name
                } else {
                    g_pl9_store.objectives[oi].name
                });
                let last = g_pl9_store.objectives.len - 1;
                if oi != last { g_pl9_store.objectives[oi] = g_pl9_store.objectives[last]; }
                let _ = g_pl9_store.objectives.pop();
                if eq_ci(g_pl9_store.display_sidebar, oname) { g_pl9_store.display_sidebar.clear(); }
                if eq_ci(g_pl9_store.display_list, oname) { g_pl9_store.display_list.clear(); }
                if eq_ci(g_pl9_store.display_belowname, oname) { g_pl9_store.display_belowname.clear(); }
                var si: i64 = 0;
                while si < g_pl9_store.scores.len {
                    if g_pl9_store.scores[si].objective.len > 0 && eq_ci(g_pl9_store.scores[si].objective, oname) {
                        let slast = g_pl9_store.scores.len - 1;
                        if si != slast { g_pl9_store.scores[si] = g_pl9_store.scores[slast]; }
                        let _ = g_pl9_store.scores.pop();
                    } else {
                        si++;
                    }
                }
                cmdscore_purge_triggers_for_objective(oname);
                bump_score_rev();
                res.arg_i32 = g_pl9_store.objectives.len as i32;
                var buf: u8[>..] = [];
                format(buf, "Removed objective [", removed_dn, "]");
                set_out(res, buf);
                return true;
            }
            if sub == "setdisplay" && (nargs == 3 || nargs == 4) {
                let slot = lower_copy32(args.tokens[3]);
                let raw_oname: const u8[:] = if nargs == 4 { args.tokens[4] } else { "" };
                var canon_obj: u8[..32] = "";
                if raw_oname.len > 0 {
                    if raw_oname.len > 32 {
                        var ebuf: u8[>..] = [];
                        format(ebuf, "Unknown scoreboard objective '", raw_oname, "'");
                        return fail_cmd(res, ebuf);
                    }
                    let oi = pl9_find_objective(raw_oname);
                    if oi < 0 {
                        var ebuf: u8[>..] = [];
                        format(ebuf, "Unknown scoreboard objective '", raw_oname, "'");
                        return fail_cmd(res, ebuf);
                    }
                    copy_m32(canon_obj, g_pl9_store.objectives[oi].name);
                }
                // Canonical Vanilla Java 26.3 DisplaySlot names: sidebar, list, below_name.
                if slot == "sidebar" {
                    if canon_obj.len == 0 && g_pl9_store.display_sidebar.len == 0 {
                        return fail_cmd(res, "Nothing changed. That display slot is already empty");
                    }
                    if canon_obj.len > 0 && eq_ci(g_pl9_store.display_sidebar, canon_obj) {
                        return fail_cmd(res, "Nothing changed. That display slot is already showing that objective");
                    }
                    copy_m32(g_pl9_store.display_sidebar, canon_obj);
                } else if slot == "list" {
                    if canon_obj.len == 0 && g_pl9_store.display_list.len == 0 {
                        return fail_cmd(res, "Nothing changed. That display slot is already empty");
                    }
                    if canon_obj.len > 0 && eq_ci(g_pl9_store.display_list, canon_obj) {
                        return fail_cmd(res, "Nothing changed. That display slot is already showing that objective");
                    }
                    copy_m32(g_pl9_store.display_list, canon_obj);
                } else if slot == "below_name" {
                    if canon_obj.len == 0 && g_pl9_store.display_belowname.len == 0 {
                        return fail_cmd(res, "Nothing changed. That display slot is already empty");
                    }
                    if canon_obj.len > 0 && eq_ci(g_pl9_store.display_belowname, canon_obj) {
                        return fail_cmd(res, "Nothing changed. That display slot is already showing that objective");
                    }
                    copy_m32(g_pl9_store.display_belowname, canon_obj);
                } else {
                    var ebuf: u8[>..] = [];
                    format(ebuf, "Unknown display slot '", slot, "'");
                    return fail_cmd(res, ebuf);
                }
                bump_score_rev();
                var buf: u8[>..] = [];
                if canon_obj.len == 0 {
                    format(buf, "Cleared any objectives in display slot ", slot);
                } else {
                    format(buf, "Set display slot ", slot, " to show objective ", canon_obj);
                }
                set_out(res, buf);
                return true;
            }
            return fail_cmd(res, "Usage: /scoreboard objectives <list|add|modify|remove|setdisplay> ...");
        }
        if grp == "players" {
            if sub == "get" && nargs == 4 {
                let obj = args.tokens[4];
                if obj.len == 0 || obj.len > 32 || pl9_find_objective(obj) < 0 {
                    var ebuf: u8[>..] = [];
                    format(ebuf, "Unknown scoreboard objective '", obj, "'");
                    return fail_cmd(res, ebuf);
                }
                var holders: u8[..32][>..] = [];
                if !resolve_score_holders(pmgr, sender, args.tokens[3], false, true, holders) {
                    return fail_cmd(res, "No relevant score holders could be found");
                }
                let holder = holders[0];
                let si = pl9_find_score(holder, obj);
                if si < 0 {
                    var ebuf: u8[>..] = [];
                    format(ebuf, "Can't get value of ", obj, " for ", holder, "; none is set");
                    return fail_cmd(res, ebuf);
                }
                res.arg_i32 = g_pl9_store.scores[si].value;
                var buf: u8[>..] = [];
                format(buf, holder, " has ", res.arg_i32, " [", g_pl9_store.scores[si].objective, "]");
                set_out(res, buf);
                return true;
            }
            if (sub == "set" || sub == "add" || sub == "remove") && nargs == 5 {
                let obj = args.tokens[4];
                if obj.len == 0 || obj.len > 32 { return fail_cmd(res, "Objective name must be 1..32 bytes"); }
                let oi = pl9_find_objective(obj);
                if oi < 0 {
                    var ebuf: u8[>..] = [];
                    format(ebuf, "Unknown scoreboard objective '", obj, "'");
                    return fail_cmd(res, ebuf);
                }
                var canon_obj: u8[..32] = "";
                copy_m32(canon_obj, g_pl9_store.objectives[oi].name);
                let amt64, ok_a = parse_strict_i64(args.tokens[5]);
                if !ok_a || amt64 < -2147483648 || amt64 > 2147483647 {
                    return fail_cmd(res, "Invalid score amount");
                }
                // Vanilla Java 26.3 commands.json: players add/remove enforce integer(min=0).
                if (sub == "add" || sub == "remove") && amt64 < 0 {
                    return fail_cmd(res, "Score amount must be >= 0 for add/remove");
                }
                var holders: u8[..32][>..] = [];
                if !resolve_score_holders(pmgr, sender, args.tokens[3], true, false, holders) {
                    return fail_cmd(res, "No relevant score holders could be found");
                }
                let amt = amt64 as i32;
                var sum64:   i64 = 0;
                var last_nv: i32 = amt;
                for hi in holders.len {
                    let h = holders[hi];
                    let si = pl9_get_or_create_score(h, canon_obj);
                    let cur = g_pl9_store.scores[si].value as i64;
                    var nv: i32 = amt;
                    if sub == "set" {
                        nv = amt;
                    } else if sub == "add" {
                        nv = wrap_i32_from_i64(cur + amt64);
                    } else {
                        nv = wrap_i32_from_i64(cur - amt64);
                    }
                    g_pl9_store.scores[si].value = nv;
                    last_nv = nv;
                    sum64 += nv;
                }
                bump_score_rev();
                res.arg_i32 = if sub == "set" { amt } else { wrap_i32_from_i64(sum64) };
                var buf: u8[>..] = [];
                if holders.len == 1 {
                    if sub == "set" {
                        format(buf, "Set [", canon_obj, "] for ", holders[0], " to ", amt);
                    } else if sub == "add" {
                        format(buf, "Added ", amt, " to [", canon_obj, "] for ", holders[0], " (now ", last_nv, ")");
                    } else {
                        format(buf, "Removed ", amt, " from [", canon_obj, "] for ", holders[0], " (now ", last_nv, ")");
                    }
                } else {
                    if sub == "set" {
                        format(buf, "Set [", canon_obj, "] for ", holders.len, " entities to ", amt);
                    } else if sub == "add" {
                        format(buf, "Added ", amt, " to [", canon_obj, "] for ", holders.len, " entities");
                    } else {
                        format(buf, "Removed ", amt, " from [", canon_obj, "] for ", holders.len, " entities");
                    }
                }
                set_out(res, buf);
                return true;
            }
            if sub == "operation" && nargs == 7 {
                let tobj = args.tokens[4];
                let op = args.tokens[5];
                let sobj = args.tokens[7];
                if !is_valid_score_operation(op) { return fail_cmd(res, "Invalid operation"); }
                let toi = if tobj.len > 0 && tobj.len <= 32 { pl9_find_objective(tobj) } else { -1 };
                if toi < 0 {
                    var ebuf: u8[>..] = [];
                    format(ebuf, "Unknown scoreboard objective '", tobj, "'");
                    return fail_cmd(res, ebuf);
                }
                let soi = if sobj.len > 0 && sobj.len <= 32 { pl9_find_objective(sobj) } else { -1 };
                if soi < 0 {
                    var ebuf: u8[>..] = [];
                    format(ebuf, "Unknown scoreboard objective '", sobj, "'");
                    return fail_cmd(res, ebuf);
                }
                var canon_tobj: u8[..32] = "";
                var canon_sobj: u8[..32] = "";
                copy_m32(canon_tobj, g_pl9_store.objectives[toi].name);
                copy_m32(canon_sobj, g_pl9_store.objectives[soi].name);
                var targets_h: u8[..32][>..] = [];
                if !resolve_score_holders(pmgr, sender, args.tokens[3], true, false, targets_h) {
                    return fail_cmd(res, "No relevant score holders could be found");
                }
                var sources_h: u8[..32][>..] = [];
                if !resolve_score_holders(pmgr, sender, args.tokens[6], true, false, sources_h) {
                    return fail_cmd(res, "No relevant score holders could be found");
                }
                var sum64:   i64 = 0;
                var last_tv: i32 = 0;
                for ti_h in targets_h.len {
                    let th = targets_h[ti_h];
                    for si_h in sources_h.len {
                        let sh = sources_h[si_h];
                        let s_chk = pl9_find_score(sh, canon_sobj);
                        let sv_chk: i32 = if s_chk >= 0 { g_pl9_store.scores[s_chk].value } else { 0 };
                        if (op == "/=" || op == "%=") && sv_chk == 0 {
                            return fail_cmd(res, "Cannot divide by zero");
                        }
                        let t_idx = pl9_get_or_create_score(th, canon_tobj);
                        let s_idx = pl9_get_or_create_score(sh, canon_sobj);
                        let tv = g_pl9_store.scores[t_idx].value;
                        let sv = g_pl9_store.scores[s_idx].value;
                        if op == "=" {
                            g_pl9_store.scores[t_idx].value = sv;
                        } else if op == "+=" {
                            g_pl9_store.scores[t_idx].value = wrap_i32_from_i64((tv as i64) + sv);
                        } else if op == "-=" {
                            g_pl9_store.scores[t_idx].value = wrap_i32_from_i64((tv as i64) - sv);
                        } else if op == "*=" {
                            g_pl9_store.scores[t_idx].value = wrap_i32_from_i64((tv as i64) * sv);
                        } else if op == "/=" {
                            g_pl9_store.scores[t_idx].value = java_floor_div_i32(tv, sv);
                        } else if op == "%=" {
                            g_pl9_store.scores[t_idx].value = java_floor_mod_i32(tv, sv);
                        } else if op == "<" {
                            if sv < tv { g_pl9_store.scores[t_idx].value = sv; }
                        } else if op == ">" {
                            if sv > tv { g_pl9_store.scores[t_idx].value = sv; }
                        } else if op == "><" {
                            g_pl9_store.scores[t_idx].value = sv;
                            g_pl9_store.scores[s_idx].value = tv;
                        }
                        bump_score_rev();
                    }
                    let fin_idx = pl9_find_score(th, canon_tobj);
                    let fv: i32 = if fin_idx >= 0 { g_pl9_store.scores[fin_idx].value } else { 0 };
                    last_tv = fv;
                    sum64 += fv;
                }
                res.arg_i32 = wrap_i32_from_i64(sum64);
                var buf: u8[>..] = [];
                if targets_h.len == 1 {
                    format(buf, "Set [", canon_tobj, "] for ", targets_h[0], " to ", last_tv);
                } else {
                    format(buf, "Updated [", canon_tobj, "] for ", targets_h.len, " entities");
                }
                set_out(res, buf);
                return true;
            }
            if sub == "reset" && (nargs == 3 || nargs == 4) {
                let obj: const u8[:] = if nargs == 4 { args.tokens[4] } else { "" };
                if nargs == 4 && (obj.len == 0 || obj.len > 32 || pl9_find_objective(obj) < 0) {
                    var ebuf: u8[>..] = [];
                    format(ebuf, "Unknown scoreboard objective '", obj, "'");
                    return fail_cmd(res, ebuf);
                }
                var holders: u8[..32][>..] = [];
                if !resolve_score_holders(pmgr, sender, args.tokens[3], true, false, holders) {
                    return fail_cmd(res, "No relevant score holders could be found");
                }
                var removed_any = false;
                for hi in holders.len {
                    let h = holders[hi];
                    var si: i64 = 0;
                    while si < g_pl9_store.scores.len {
                        if g_pl9_store.scores[si].holder.len > 0 && eq_ci(g_pl9_store.scores[si].holder, h) && (obj.len == 0 || eq_ci(g_pl9_store.scores[si].objective, obj)) {
                            let slast = g_pl9_store.scores.len - 1;
                            if si != slast { g_pl9_store.scores[si] = g_pl9_store.scores[slast]; }
                            let _ = g_pl9_store.scores.pop();
                            removed_any = true;
                        } else {
                            si++;
                        }
                    }
                    cmdscore_purge_triggers_for_holder(h, obj);
                }
                if removed_any { bump_score_rev(); }
                res.arg_i32 = holders.len as i32;
                var buf: u8[>..] = [];
                if obj.len == 0 {
                    if holders.len == 1 {
                        format(buf, "Reset all scores for ", holders[0]);
                    } else {
                        format(buf, "Reset all scores for ", holders.len, " entities");
                    }
                } else {
                    if holders.len == 1 {
                        format(buf, "Reset [", obj, "] for ", holders[0]);
                    } else {
                        format(buf, "Reset [", obj, "] for ", holders.len, " entities");
                    }
                }
                set_out(res, buf);
                return true;
            }
            if sub == "enable" && nargs == 4 {
                let obj = args.tokens[4];
                if obj.len == 0 || obj.len > 32 { return fail_cmd(res, "Unknown scoreboard objective"); }
                let oi = pl9_find_objective(obj);
                if oi < 0 {
                    var ebuf: u8[>..] = [];
                    format(ebuf, "Unknown scoreboard objective '", obj, "'");
                    return fail_cmd(res, ebuf);
                }
                if !eq_ci(g_pl9_store.objectives[oi].criteria, "trigger") {
                    return fail_cmd(res, "Enable only works on trigger-objectives");
                }
                var holders: u8[..32][>..] = [];
                if !resolve_score_holders(pmgr, sender, args.tokens[3], true, false, holders) {
                    return fail_cmd(res, "No relevant score holders could be found");
                }
                var canon_obj: u8[..32] = "";
                copy_m32(canon_obj, g_pl9_store.objectives[oi].name);
                var newly_enabled: i32 = 0;
                for hi in holders.len {
                    if !pl9_is_trigger_enabled(holders[hi], canon_obj) {
                        parity_enable_trigger(holders[hi], canon_obj);
                        if pl9_is_trigger_enabled(holders[hi], canon_obj) {
                            newly_enabled++;
                        }
                    }
                }
                if newly_enabled == 0 {
                    return fail_cmd(res, "Nothing changed. That trigger is already enabled");
                }
                res.arg_i32 = newly_enabled;
                var buf: u8[>..] = [];
                if holders.len == 1 {
                    format(buf, "Enabled trigger [", canon_obj, "] for ", holders[0]);
                } else {
                    format(buf, "Enabled trigger [", canon_obj, "] for ", holders.len, " entities");
                }
                set_out(res, buf);
                return true;
            }
            if sub == "list" && (nargs == 2 || nargs == 3) {
                var buf: u8[>..] = [];
                if nargs == 2 {
                    // Vanilla lists unique tracked score holders, not raw (holder, objective) rows.
                    var uniq: u8[..32][>..] = [];
                    for s in g_pl9_store.scores {
                        if s.holder.len > 0 { push_unique_str32(uniq, s.holder); }
                    }
                    let cnt = uniq.len as i32;
                    res.arg_i32 = cnt;
                    if cnt == 0 {
                        buf.append("There are no tracked entities");
                    } else {
                        format(buf, "There are ", cnt, " tracked entity/entities: ");
                        for i in uniq.len {
                            if i > 0 { buf.append(", "); }
                            buf.append(uniq[i]);
                        }
                    }
                    set_out(res, buf);
                    return true;
                }
                var holders: u8[..32][>..] = [];
                if !resolve_score_holders(pmgr, sender, args.tokens[3], false, true, holders) {
                    return fail_cmd(res, "No relevant score holders could be found");
                }
                let holder = holders[0];
                var cnt: i32 = 0;
                for s in g_pl9_store.scores {
                    if s.holder.len > 0 && eq_ci(s.holder, holder) { cnt++; }
                }
                res.arg_i32 = cnt;
                if cnt == 0 {
                    format(buf, holder, " has no scores to show");
                } else {
                    format(buf, holder, " has ", cnt, " score(s): ");
                    var written: i32 = 0;
                    for s in g_pl9_store.scores {
                        if s.holder.len > 0 && eq_ci(s.holder, holder) {
                            if written > 0 { buf.append(", "); }
                            format(buf, "[", s.objective, "]: ", s.value);
                            written++;
                        }
                    }
                }
                set_out(res, buf);
                return true;
            }
            return fail_cmd(res, "Usage: /scoreboard players <list|get|set|add|remove|operation|reset|enable> ...");
        }
        return fail_cmd(res, "Usage: /scoreboard <objectives|players> ...");
    }

    // --- /team <list|add|remove|empty|join|leave|modify> ----------------------------
    if cmd == "team" {
        if !check_perm_level(sender, is_console, perms, "team", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "team"); return true; }
        if nargs < 1 { return fail_cmd(res, "Usage: /team <list|add|remove|empty|join|leave|modify> ..."); }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "list" && (nargs == 1 || nargs == 2) {
            var buf: u8[>..] = [];
            if nargs == 1 {
                let cnt = g_pl9_store.teams.len as i32;
                res.arg_i32 = cnt;
                if cnt == 0 {
                    buf.append("There are no teams");
                } else {
                    format(buf, "There are ", cnt, " team(s): ");
                    for i in g_pl9_store.teams.len {
                        if i > 0 { buf.append(", "); }
                        format(buf, "[", g_pl9_store.teams[i].name, "]");
                    }
                }
                set_out(res, buf);
                return true;
            }
            let tname = args.tokens[2];
            let ti = if tname.len > 0 && tname.len <= 32 { pl9_find_team(tname) } else { -1 };
            if ti < 0 {
                var ebuf: u8[>..] = [];
                format(ebuf, "Unknown team '", tname, "'");
                return fail_cmd(res, ebuf);
            }
            var cnt: i32 = 0;
            for m in g_pl9_store.team_members {
                if m.team.len > 0 && eq_ci(m.team, tname) { cnt++; }
            }
            res.arg_i32 = cnt;
            if cnt == 0 {
                format(buf, "There are no members on team [", g_pl9_store.teams[ti].name, "]");
            } else {
                format(buf, "Team [", g_pl9_store.teams[ti].name, "] has ", cnt, " member(s): ");
                var written: i32 = 0;
                for m in g_pl9_store.team_members {
                    if m.team.len > 0 && eq_ci(m.team, tname) {
                        if written > 0 { buf.append(", "); }
                        buf.append(m.member);
                        written++;
                    }
                }
            }
            set_out(res, buf);
            return true;
        }
        if sub == "add" && nargs >= 2 {
            let tname = args.tokens[2];
            if !is_valid_word_id32(tname) { return fail_cmd(res, "Team name must be 1..32 word bytes"); }
            if pl9_find_team(tname) >= 0 { return fail_cmd(res, "A team already exists by that name"); }
            var t = TeamRecord {};
            copy_m32(t.name, tname);
            g_pl9_store.teams.push(t);
            res.arg_i32 = g_pl9_store.teams.len as i32;
            var buf: u8[>..] = [];
            format(buf, "Created team [", tname, "]");
            set_out(res, buf);
            return true;
        }
        if sub == "remove" && nargs == 2 {
            let tname = args.tokens[2];
            if tname.len == 0 || tname.len > 32 { return fail_cmd(res, "Unknown team"); }
            let ti = pl9_find_team(tname);
            if ti < 0 {
                var ebuf: u8[>..] = [];
                format(ebuf, "Unknown team '", tname, "'");
                return fail_cmd(res, ebuf);
            }
            var rname: u8[..32] = "";
            copy_m32(rname, g_pl9_store.teams[ti].name);
            let last = g_pl9_store.teams.len - 1;
            if ti != last { g_pl9_store.teams[ti] = g_pl9_store.teams[last]; }
            let _ = g_pl9_store.teams.pop();
            var mi: i64 = 0;
            while mi < g_pl9_store.team_members.len {
                if g_pl9_store.team_members[mi].team.len > 0 && eq_ci(g_pl9_store.team_members[mi].team, tname) {
                    set_entity_team(g_pl9_store.team_members[mi].member, "");
                    let mlast = g_pl9_store.team_members.len - 1;
                    if mi != mlast { g_pl9_store.team_members[mi] = g_pl9_store.team_members[mlast]; }
                    let _ = g_pl9_store.team_members.pop();
                } else {
                    mi++;
                }
            }
            res.arg_i32 = g_pl9_store.teams.len as i32;
            var buf: u8[>..] = [];
            format(buf, "Removed team [", rname, "]");
            set_out(res, buf);
            return true;
        }
        if sub == "join" && (nargs == 2 || nargs == 3) {
            let tname = args.tokens[2];
            let ti = if tname.len > 0 && tname.len <= 32 { pl9_find_team(tname) } else { -1 };
            if ti < 0 {
                var ebuf: u8[>..] = [];
                format(ebuf, "Unknown team '", tname, "'");
                return fail_cmd(res, ebuf);
            }
            var canon_team: u8[..32] = "";
            copy_m32(canon_team, g_pl9_store.teams[ti].name);
            var members: u8[..32][>..] = [];
            if nargs == 2 {
                // Vanilla Java 26.3: /team join <team> defaults to joining the executing entity (@s).
                if is_console || sender.len == 0 || sender.len > 32 {
                    return fail_cmd(res, "An entity is required to run this command here");
                }
                push_unique_str32(members, sender);
            } else {
                if !resolve_score_holders(pmgr, sender, args.tokens[3], true, false, members) {
                    return fail_cmd(res, "No relevant score holders could be found");
                }
            }
            for ki in members.len {
                let member = members[ki];
                var found = false;
                for &m in g_pl9_store.team_members {
                    if m.member.len > 0 && eq_ci(m.member, member) {
                        copy_m32(m.team, canon_team);
                        found = true;
                        break;
                    }
                }
                if !found {
                    var rec = TeamMember {};
                    copy_m32(rec.member, member);
                    copy_m32(rec.team, canon_team);
                    g_pl9_store.team_members.push(rec);
                }
                set_entity_team(member, canon_team);
            }
            res.arg_i32 = members.len as i32;
            var buf: u8[>..] = [];
            if members.len == 1 {
                format(buf, "Added ", members[0], " to team [", canon_team, "]");
            } else {
                format(buf, "Added ", members.len, " members to team [", canon_team, "]");
            }
            set_out(res, buf);
            return true;
        }
        if sub == "leave" && nargs == 2 {
            var members: u8[..32][>..] = [];
            if !resolve_score_holders(pmgr, sender, args.tokens[2], true, false, members) {
                return fail_cmd(res, "No relevant score holders could be found");
            }
            for ki in members.len {
                let member = members[ki];
                var mi: i64 = 0;
                while mi < g_pl9_store.team_members.len {
                    if g_pl9_store.team_members[mi].member.len > 0 && eq_ci(g_pl9_store.team_members[mi].member, member) {
                        let mlast = g_pl9_store.team_members.len - 1;
                        if mi != mlast { g_pl9_store.team_members[mi] = g_pl9_store.team_members[mlast]; }
                        let _ = g_pl9_store.team_members.pop();
                    } else {
                        mi++;
                    }
                }
                set_entity_team(member, "");
            }
            res.arg_i32 = members.len as i32;
            var buf: u8[>..] = [];
            if members.len == 1 {
                format(buf, "Removed ", members[0], " from any team");
            } else {
                format(buf, "Removed ", members.len, " members from any team");
            }
            set_out(res, buf);
            return true;
        }
        if sub == "empty" && nargs == 2 {
            let tname = args.tokens[2];
            let ti = if tname.len > 0 && tname.len <= 32 { pl9_find_team(tname) } else { -1 };
            if ti < 0 {
                var ebuf: u8[>..] = [];
                format(ebuf, "Unknown team '", tname, "'");
                return fail_cmd(res, ebuf);
            }
            var removed: i32 = 0;
            var mi:      i64 = 0;
            while mi < g_pl9_store.team_members.len {
                if g_pl9_store.team_members[mi].team.len > 0 && eq_ci(g_pl9_store.team_members[mi].team, tname) {
                    set_entity_team(g_pl9_store.team_members[mi].member, "");
                    let mlast = g_pl9_store.team_members.len - 1;
                    if mi != mlast { g_pl9_store.team_members[mi] = g_pl9_store.team_members[mlast]; }
                    let _ = g_pl9_store.team_members.pop();
                    removed++;
                } else {
                    mi++;
                }
            }
            if removed == 0 {
                return fail_cmd(res, "Nothing changed. That team is already empty");
            }
            res.arg_i32 = removed;
            var buf: u8[>..] = [];
            format(buf, "Removed ", removed, " member(s) from team [", g_pl9_store.teams[ti].name, "]");
            set_out(res, buf);
            return true;
        }
        if sub == "modify" && nargs >= 4 {
            let tname = args.tokens[2];
            let ti = if tname.len > 0 && tname.len <= 32 { pl9_find_team(tname) } else { -1 };
            if ti < 0 {
                var ebuf: u8[>..] = [];
                format(ebuf, "Unknown team '", tname, "'");
                return fail_cmd(res, ebuf);
            }
            let prop = lower_copy32(args.tokens[3]);
            var buf: u8[>..] = [];
            if prop == "color" && nargs == 4 {
                let c = lower_copy32(args.tokens[4]);
                if !is_valid_team_color(c) {
                    return fail_cmd(res, "Invalid team color");
                }
                if eq_ci(g_pl9_store.teams[ti].color, c) {
                    return fail_cmd(res, "Nothing changed. That team already has that color");
                }
                copy_m24(g_pl9_store.teams[ti].color, c);
                if c == "reset" {
                    format(buf, "Cleared the color for team [", g_pl9_store.teams[ti].name, "]");
                } else {
                    format(buf, "Updated the color for team [", g_pl9_store.teams[ti].name, "] to ", c);
                }
                set_out(res, buf);
                return true;
            }
            if prop == "friendlyfire" && nargs == 4 {
                let b = lower_copy32(args.tokens[4]);
                if b != "true" && b != "false" { return fail_cmd(res, "Expected true or false"); }
                let allow_ff = b == "true";
                if g_pl9_store.teams[ti].friendly_fire == allow_ff {
                    if allow_ff {
                        return fail_cmd(res, "Nothing changed. Friendly fire is already enabled for that team");
                    }
                    return fail_cmd(res, "Nothing changed. Friendly fire is already disabled for that team");
                }
                g_pl9_store.teams[ti].friendly_fire = allow_ff;
                if allow_ff {
                    format(buf, "Enabled friendly fire for team [", g_pl9_store.teams[ti].name, "]");
                } else {
                    format(buf, "Disabled friendly fire for team [", g_pl9_store.teams[ti].name, "]");
                }
                set_out(res, buf);
                return true;
            }
            if prop == "prefix" {
                var pbuf: u8[>..] = [];
                join_args(args, 4, pbuf);
                copy_m32(g_pl9_store.teams[ti].prefix, pbuf);
                format(buf, "Team prefix set to ", g_pl9_store.teams[ti].prefix);
                set_out(res, buf);
                return true;
            }
            if prop == "suffix" {
                var sbuf: u8[>..] = [];
                join_args(args, 4, sbuf);
                copy_m32(g_pl9_store.teams[ti].suffix, sbuf);
                format(buf, "Team suffix set to ", g_pl9_store.teams[ti].suffix);
                set_out(res, buf);
                return true;
            }
            return fail_cmd(res, "Unknown team option");
        }
        return fail_cmd(res, "Usage: /team <list|add|remove|empty|join|leave|modify> ...");
    }

    return false;
}
