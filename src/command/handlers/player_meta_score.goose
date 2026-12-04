// Player status & progression commands (/effect, /kill, /advancement, /recipe).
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
                if !ok_sc { return fail_cmd(res, "Invalid attribute scale"); }
                scale = sc;
            }
            res.arg_i32 = (cur_val * scale) as i32;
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
            res.arg_i32 = def_v as i32;
            var buf: u8[>..] = [];
            format(buf, "Base value of ", attr, " for ", uname, " reset to ", def_v);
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
                if v >= 1.0 {
                    pmgr.players[pidx].max_health = v as f32;
                    if pmgr.players[pidx].health > pmgr.players[pidx].max_health {
                        pmgr.players[pidx].health = pmgr.players[pidx].max_health;
                    }
                }
            }
            res.arg_i32 = v as i32;
            var buf: u8[>..] = [];
            format(buf, "Base value of ", attr, " for ", uname, " set to ", v);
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
            if sub == "enable" && nargs >= 4 {
                let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[3]);
                if !ok_sel || targets.indices.len == 0 { return fail_cmd(res, "No player was found"); }
                let obj = args.tokens[4];
                let oi = pl9_find_objective(obj);
                if oi < 0 { return fail_cmd(res, "Unknown objective"); }
                if !eq_ci(g_pl9_store.objectives[oi].criteria, "trigger") {
                    return fail_cmd(res, "You can only enable trigger objectives");
                }
                for tidx in targets.indices {
                    parity_enable_trigger(pmgr.players[tidx].username, obj);
                }
                res.arg_i32 = targets.indices.len as i32;
                set_out(res, "Enabled trigger");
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

    return false;
}
