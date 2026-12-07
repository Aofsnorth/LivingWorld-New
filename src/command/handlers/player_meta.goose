// Player status & progression commands (/effect, /kill, /advancement, /recipe).
namespace command;

import std;
import math;
import gameplay.combat;
import gameplay.permission;
import world.world;
import entity.player;
import entity.mob;
import entity.drops;
import command.parser.parser;
import command.selector.selector;
import command.state.advancement;
import command.state.recipe_book;

// =============================================================================
// Hard-DAG Domain State & Event Queues (ICR-XT4-01: zero src/protocol/* imports)
// =============================================================================

import command.state.player_meta_store;
import command.handlers.player_meta_score;

struct RecipeAdvEvent {
    username: u8[..32]  = "",
    adv_id:   u8[..128] = "",
    granted:  bool      = true,
}

root struct RecipeAdvQueue {
    events: RecipeAdvEvent[>..] = [],
}

var g_recipe_adv_queue: RecipeAdvQueue = RecipeAdvQueue {};

// =============================================================================
// Deferred Non-Player /kill Queue & Entity Selector Execution (W13-10 Parity)
// =============================================================================

const KILL_CAND_MOB:  u8 = 0;
const KILL_CAND_ITEM: u8 = 1;
const KILL_CAND_ORB:  u8 = 2;

struct PendingKillRequest {
    selector: u8[..160] = "",
    sender:   u8[..32]  = "",
    ox:       f64       = 0.0,
    oy:       f64       = 0.0,
    oz:       f64       = 0.0,
    dim:      i32       = 0,
}

root struct PendingKillQueue {
    requests: PendingKillRequest[>..] = [],
}

struct KillEntityCand {
    pool:  u8  = 0,
    idx:   i64 = 0,
    id:    i64 = 0,
    dist2: f64 = 0.0,
}

var g_pending_kill_queue: PendingKillQueue = PendingKillQueue {};

fn push_pending_kill_request(selector: const u8[:], sender: const u8[:], ox: f64, oy: f64, oz: f64, dim: i32) {
    if g_pending_kill_queue.requests.len >= 256 { return; }
    var req = PendingKillRequest { ox: ox, oy: oy, oz: oz, dim: dim };
    let slen = if selector.len > 160 { 160 } else { selector.len };
    for i in slen { req.selector.push(selector[i]); }
    let ulen = if sender.len > 32 { 32 } else { sender.len };
    for i in ulen { req.sender.push(sender[i]); }
    g_pending_kill_queue.requests.push(req);
}

fn has_pending_kill_requests() -> bool {
    return g_pending_kill_queue.requests.len > 0;
}

fn clear_pending_kill_requests() {
    g_pending_kill_queue.requests.clear();
}

fn selector_can_match_non_players(f: SelectorFilter&) -> bool {
    if f.kind != 'e' && f.kind != 'n' { return false; }
    if f.has_limit && f.limit <= 0 { return false; }
    if f.has_gamemode || f.has_level_min || f.has_level_max { return false; }
    if f.has_type && !f.type_neg && eq_ci(f.entity_type, "player") { return false; }
    return true;
}

fn kill_mob_short_name(m: mob::MobEntity&) -> const u8[:] {
    if m.vanilla_entity_id >= 0 {
        let vname = mob::vanilla_entity_short_name(m.vanilla_entity_id);
        if vname.len > 0 { return vname; }
    }
    return mob::canonical_short_name(m.species);
}

fn kill_entity_matches(
    short_name: const u8[:],
    ex:         f64, ey: f64, ez: f64, edim: i32, yaw: f32, pitch: f32,
    ox:         f64, oy: f64, oz: f64, exec_dim: i32,
    f:          SelectorFilter&,
) -> bool {
    if f.has_type {
        let matched = eq_ci(short_name, f.entity_type);
        if (f.type_neg && matched) || (!f.type_neg && !matched) { return false; }
    }
    for nt in f.extra_neg_types {
        if eq_ci(short_name, nt) { return false; }
    }
    if f.has_name {
        let matched = eq_ci(short_name, f.name);
        if (f.name_neg && matched) || (!f.name_neg && !matched) { return false; }
    }
    for nn in f.extra_neg_names {
        if eq_ci(short_name, nn) { return false; }
    }
    if !entity_matches_tags_and_team(short_name, f) { return false; }
    if selector_is_world_limited(f) && edim != exec_dim { return false; }
    if !pos_in_selector_box(ex, ey, ez, ox, oy, oz, f) { return false; }
    if !rot_matches_filter(yaw, pitch, f) { return false; }
    if f.has_dist_min || f.has_dist_max {
        let dx = ex - ox;
        let dy = ey - oy;
        let dz = ez - oz;
        let d = sqrt(dx * dx + dy * dy + dz * dz);
        if !is_finite(d) { return false; }
        if f.has_dist_min && !(d >= f.dist_min) { return false; }
        if f.has_dist_max && !(d <= f.dist_max) { return false; }
    }
    return true;
}

fn kill_mob_in_place(m: mob::MobEntity&) {
    m.health = 0.0;
    m.alive = false;
    m.despawn = true;
    m.despawn_notified = false;
    m.death_notified = false;
    m.provoked = false;
    m.anger_target_id = -1;
    m.target_entity_id = -1;
}

fn collect_kill_entity_cands(
    f:    SelectorFilter&, ox: f64, oy: f64, oz: f64, exec_dim: i32,
    mobs: mob::Store&, drop_store: drops::Store&, out: KillEntityCand[>..]&,
) {
    out.clear();
    for i in mobs.mobs.len {
        if !mobs.mobs[i].alive { continue; }
        let sname = kill_mob_short_name(mobs.mobs[i]);
        if !kill_entity_matches(sname, mobs.mobs[i].x, mobs.mobs[i].y, mobs.mobs[i].z, mobs.mobs[i].dim, mobs.mobs[i].yaw, mobs.mobs[i].head_pitch, ox, oy, oz, exec_dim, f) {
            continue;
        }
        let dx = mobs.mobs[i].x - ox;
        let dy = mobs.mobs[i].y - oy;
        let dz = mobs.mobs[i].z - oz;
        out.push(KillEntityCand { pool: KILL_CAND_MOB, idx: i, id: 0, dist2: dx * dx + dy * dy + dz * dz });
    }
    for i in drop_store.items.len {
        if !drop_store.items[i].alive { continue; }
        if !kill_entity_matches("item", drop_store.items[i].x, drop_store.items[i].y, drop_store.items[i].z, drop_store.items[i].dim, 0.0, 0.0, ox, oy, oz, exec_dim, f) {
            continue;
        }
        let dx = drop_store.items[i].x - ox;
        let dy = drop_store.items[i].y - oy;
        let dz = drop_store.items[i].z - oz;
        out.push(KillEntityCand { pool: KILL_CAND_ITEM, idx: i, id: drop_store.items[i].id, dist2: dx * dx + dy * dy + dz * dz });
    }
    for i in drop_store.orbs.len {
        if !drop_store.orbs[i].alive { continue; }
        if !kill_entity_matches("experience_orb", drop_store.orbs[i].x, drop_store.orbs[i].y, drop_store.orbs[i].z, drop_store.orbs[i].dim, 0.0, 0.0, ox, oy, oz, exec_dim, f) {
            continue;
        }
        let dx = drop_store.orbs[i].x - ox;
        let dy = drop_store.orbs[i].y - oy;
        let dz = drop_store.orbs[i].z - oz;
        out.push(KillEntityCand { pool: KILL_CAND_ORB, idx: i, id: drop_store.orbs[i].id, dist2: dx * dx + dy * dy + dz * dz });
    }
}

fn apply_kill_cands(
    cands:   KillEntityCand[>..]&, f: SelectorFilter&, sender: const u8[:],
    has_cap: bool, cap: i64, mobs: mob::Store&, drop_store: drops::Store&, first_name: u8[..32]&,
) -> i32 {
    if cands.len == 0 || (has_cap && cap <= 0) { return 0; }
    if has_cap {
        let sort_m = selector_effective_sort(f);
        if sort_m == SELECTOR_SORT_NEAREST || sort_m == SELECTOR_SORT_FURTHEST {
            let furthest = sort_m == SELECTOR_SORT_FURTHEST;
            var i: i64 = 1;
            while i < cands.len {
                let key = cands[i];
                var j = i - 1;
                while j >= 0 && dist_comes_before(key.dist2, cands[j].dist2, furthest) {
                    cands[j + 1] = cands[j];
                    j--;
                }
                cands[j + 1] = key;
                i++;
            }
        } else if sort_m == SELECTOR_SORT_RANDOM && cands.len > 1 {
            let pick = deterministic_pick_index(sender, cands.len);
            if pick != 0 {
                let tmp = cands[0];
                cands[0] = cands[pick];
                cands[pick] = tmp;
            }
        }
    }
    let limit_n = if has_cap && cap < cands.len { cap } else { cands.len };
    var killed: i32 = 0;
    for i in limit_n {
        let c = cands[i];
        if c.pool == KILL_CAND_MOB {
            let sname = kill_mob_short_name(mobs.mobs[c.idx]);
            if first_name.len == 0 && sname.len > 0 { copy_u8_32(first_name, sname); }
            kill_mob_in_place(mobs.mobs[c.idx]);
            killed++;
        } else if c.pool == KILL_CAND_ITEM {
            if first_name.len == 0 { copy_u8_32(first_name, "item"); }
            if drops::remove_drop(drop_store, c.id) { killed++; }
        } else if c.pool == KILL_CAND_ORB {
            if first_name.len == 0 { copy_u8_32(first_name, "experience_orb"); }
            if drops::remove_orb(drop_store, c.id) { killed++; }
        }
    }
    return killed;
}

fn apply_kill_selector_entities(
    selector: const u8[:], sender: const u8[:],
    base_x:   f64, base_y: f64, base_z: f64, exec_dim: i32,
    mobs:     mob::Store&, drop_store: drops::Store&,
) -> i32 {
    if selector.len == 0 || selector[0] != '@' { return 0; }
    let f, ok = parse_selector(selector);
    if !ok || !selector_can_match_non_players(f) { return 0; }
    let ox = if f.has_x { f.ox } else { base_x };
    let oy = if f.has_y { f.oy } else { base_y };
    let oz = if f.has_z { f.oz } else { base_z };
    let has_cap = f.has_limit || f.kind == 'n';
    var cap: i64 = 1;
    if f.has_limit { cap = f.limit; }
    var cands: KillEntityCand[>..] = [];
    collect_kill_entity_cands(f, ox, oy, oz, exec_dim, mobs, drop_store, cands);
    var unused_name: u8[..32] = "";
    return apply_kill_cands(cands, f, sender, has_cap, cap, mobs, drop_store, unused_name);
}

fn flush_pending_kill_requests(mobs: mob::Store&, drop_store: drops::Store&) -> i32 {
    if g_pending_kill_queue.requests.len == 0 { return 0; }
    var batch: PendingKillRequest[>..] = [];
    for req in g_pending_kill_queue.requests { batch.push(req); }
    g_pending_kill_queue.requests.clear();
    var total: i32 = 0;
    for req in batch {
        total += apply_kill_selector_entities(req.selector, req.sender, req.ox, req.oy, req.oz, req.dim, mobs, drop_store);
    }
    return total;
}

fn kill_format_result(res: CommandResult&, count: i32, single_name: const u8[:]) {
    res.arg_i32 = count;
    var buf: u8[>..] = [];
    if count == 1 {
        set_target(res, single_name);
        set_i18n1(res, "commands.kill.success.single", single_name);
        format(buf, "Killed ", single_name);
    } else {
        var cnt_buf: u8[>..] = [];
        format(cnt_buf, count);
        set_i18n1(res, "commands.kill.success.multiple", cnt_buf);
        format(buf, "Killed ", count, " entities");
    }
    set_out(res, buf);
}

// Synchronous /kill execution across players, mobs, dropped items, and XP orbs (incl. @n cross-pool tie-break).
fn dispatch_kill_with_entities(
    sender: const u8[:], is_console: bool, target_tok_raw: const u8[:],
    pmgr:   player::Manager&, mobs: mob::Store&, drop_store: drops::Store&,
    perms:  permission::Engine&, res: CommandResult&,
) -> bool {
    if !check_perm_level(sender, is_console, perms, "kill", permission::OP_LEVEL_GAMEMASTER, false) {
        res = deny(res, "kill");
        return true;
    }
    if target_tok_raw.len == 0 && is_console {
        res.ok = false;
        set_out(res, "No entity was found");
        return true;
    }
    let target_tok: const u8[:] = if target_tok_raw.len > 0 { target_tok_raw } else { sender };
    var sel_f = SelectorFilter {};
    var is_at = false;
    var can_non_player = false;
    if target_tok.len > 0 && target_tok[0] == '@' {
        is_at = true;
        let parsed, ok_f = parse_selector(target_tok);
        if !ok_f {
            res.ok = false;
            set_out(res, "Invalid entity selector");
            return true;
        }
        sel_f = parsed;
        can_non_player = selector_can_match_non_players(sel_f);
    }

    let sx, sy, sz = sender_pos(pmgr, sender);
    let sdim = sender_dim(pmgr, sender);
    let targets, ok_sel = resolve_targets_at_dim(pmgr, sender, target_tok, sx, sy, sz, sdim);
    if !ok_sel {
        res.ok = false;
        set_out(res, "Invalid entity selector");
        return true;
    }

    var first_name:   u8[..32] = "";
    var total_killed: i32      = 0;
    let ox = if sel_f.has_x { sel_f.ox } else { sx };
    let oy = if sel_f.has_y { sel_f.oy } else { sy };
    let oz = if sel_f.has_z { sel_f.oz } else { sz };
    let single_ent = is_at && can_non_player && (sel_f.kind == 'n' || (sel_f.has_limit && sel_f.limit == 1));
    if single_ent && targets.indices.len == 1 {
        let sort_m = selector_effective_sort(sel_f);
        var cands: KillEntityCand[>..] = [];
        var entity_wins = false;
        if sort_m == SELECTOR_SORT_NEAREST || sort_m == SELECTOR_SORT_FURTHEST {
            let furthest = sort_m == SELECTOR_SORT_FURTHEST;
            let pi = targets.indices[0];
            let pdx = pmgr.players[pi].x - ox;
            let pdy = pmgr.players[pi].y - oy;
            let pdz = pmgr.players[pi].z - oz;
            let pd2 = pdx * pdx + pdy * pdy + pdz * pdz;
            collect_kill_entity_cands(sel_f, ox, oy, oz, sdim, mobs, drop_store, cands);
            for c in cands {
                if dist_comes_before(c.dist2, pd2, furthest) {
                    entity_wins = true;
                    break;
                }
            }
        }
        if entity_wins {
            total_killed = apply_kill_cands(cands, sel_f, sender, true, 1, mobs, drop_store, first_name);
        } else {
            let pi = targets.indices[0];
            player::record_damage_cause(pmgr.players[pi], "void", "");
            player::finalize_player_death(pmgr.players[pi]);
            copy_u8_32(first_name, pmgr.players[pi].username);
            total_killed = 1;
        }
    } else {
        for pidx in targets.indices {
            player::record_damage_cause(pmgr.players[pidx], "void", "");
            player::finalize_player_death(pmgr.players[pidx]);
            if first_name.len == 0 { copy_u8_32(first_name, pmgr.players[pidx].username); }
            total_killed++;
        }
        if can_non_player {
            let has_cap = sel_f.has_limit || sel_f.kind == 'n';
            var rem_cap: i64 = if targets.indices.len == 0 { 1 } else { 0 };
            if sel_f.has_limit {
                rem_cap = sel_f.limit - targets.indices.len;
                if rem_cap < 0 { rem_cap = 0; }
            }
            if !has_cap || rem_cap > 0 {
                var cands: KillEntityCand[>..] = [];
                collect_kill_entity_cands(sel_f, ox, oy, oz, sdim, mobs, drop_store, cands);
                total_killed += apply_kill_cands(cands, sel_f, sender, has_cap, rem_cap, mobs, drop_store, first_name);
            }
        }
    }

    if total_killed == 0 {
        res.ok = false;
        res.action = CommandActionKind.None;
        set_out(res, "No entity was found");
        return true;
    }
    res.ok = true;
    res.action = CommandActionKind.KillTarget;
    res.dim = if targets.indices.len > 0 && total_killed == targets.indices.len { pmgr.players[targets.indices[0]].dim } else { sdim };
    res.fx = sx;
    res.fy = sy;
    res.fz = sz;
    set_extra(res, target_tok);
    kill_format_result(res, total_killed, first_name);
    return true;
}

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
            if nargs >= 3 {
                let clr_eff_tok = lower_copy32(args.tokens[3]);
                let clr_eid = player::effect_id_by_name(clr_eff_tok);
                if clr_eid == player::EFFECT_NONE {
                    res.ok = false;
                    set_out(res, "Unknown status effect");
                    return true;
                }
                var removed: i64 = 0;
                for pidx in targets.indices {
                    var did_rem = player::remove_effect(pmgr.players[pidx], clr_eid);
                    if clr_eid == player::EFFECT_INSTANT_HEALTH && (pmgr.players[pidx].command_instant_health.active || pmgr.players[pidx].command_instant_health.pending_add) {
                        player::cancel_command_instant_health(pmgr.players[pidx]);
                        did_rem = true;
                    }
                    if did_rem { removed++; }
                }
                if removed == 0 {
                    res.ok = false;
                    set_out(res, "Target doesn't have the requested effect");
                    return true;
                }
                let first_p = targets.indices[0];
                res.action = CommandActionKind.EffectChange;
                set_target(res, pmgr.players[first_p].username);
                res.arg_i32 = clr_eid;
                var buf: u8[>..] = [];
                if targets.indices.len == 1 {
                    format(buf, "Removed effect ", clr_eff_tok, " from ", pmgr.players[first_p].username);
                } else {
                    format(buf, "Removed effect ", clr_eff_tok, " from ", removed, " player(s)");
                }
                set_out(res, buf);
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

        // Java 26.3: "/effect give <targets> <effect> [sec] [amp]" | Bedrock 26.66: "/effect <targets> <effect|clear> [sec] [amp]".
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
        let is_instant = eid == player::EFFECT_INSTANT_HEALTH || eid == player::EFFECT_INSTANT_DAMAGE;
        var secs: i64 = if is_instant && !combat::is_bedrock_mechanics() { 1 } else { 30 };
        var is_infinite = false;
        if nargs >= sec_idx_arg {
            let stok = lower_copy32(args.tokens[sec_idx_arg]);
            if stok == "infinite" {
                secs = 1000000;
                is_infinite = true;
            } else {
                let s, ok = parse_strict_i64(args.tokens[sec_idx_arg]);
                if !ok || s < 1 || s > 1000000 {
                    res.ok = false;
                    set_out(res, "Invalid effect duration (expected 1..1000000 or infinite)");
                    return true;
                }
                secs = s;
            }
        }
        var amp: i64 = 0;
        if nargs >= amp_idx_arg {
            let a, ok = parse_strict_i64(args.tokens[amp_idx_arg]);
            if !ok || a < 0 || a > 255 {
                res.ok = false;
                set_out(res, "Invalid effect amplifier (expected 0..255)");
                return true;
            }
            amp = a;
        }
        var hide_particles = false;
        if nargs >= amp_idx_arg + 1 {
            let hide_tok = lower_copy32(args.tokens[amp_idx_arg + 1]);
            if hide_tok != "true" && hide_tok != "false" {
                res.ok = false;
                set_out(res, "Expected true or false for hideParticles");
                return true;
            }
            hide_particles = hide_tok == "true";
        }
        for pidx in targets.indices {
            let p .= pmgr.players[pidx];
            if first_lc == "give" && eid == player::EFFECT_INSTANT_HEALTH && !combat::is_bedrock_mechanics() {
                // Java instantaneous command duration is ticks (default one), not seconds.
                let duration = if nargs >= sec_idx_arg { secs as i32 } else { 1 };
                let _ = player::queue_command_instant_health(p, amp as u8, duration);
            } else if is_instant && !combat::is_bedrock_mechanics() {
                let duration = if nargs >= sec_idx_arg { secs as i32 } else { 1 };
                let _ = player::apply_effect(p, eid, amp as u8, duration);
            } else {
                let dur_ticks = if is_infinite { player::EFFECT_DURATION_INFINITE } else { (secs * 20) as i32 };
                let _ = player::apply_effect_opts(p, eid, amp as u8, dur_ticks, !hide_particles, is_infinite);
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
        if nargs > 1 {
            res.ok = false;
            set_out(res, "Usage: /kill [targets]");
            return true;
        }
        if nargs == 0 && is_console {
            res.ok = false;
            set_out(res, "No entity was found");
            return true;
        }
        let target_tok: const u8[:] = if nargs >= 1 { args.tokens[1] } else { sender };
        var sel_f = SelectorFilter {};
        var can_non_player = false;
        if target_tok.len > 0 && target_tok[0] == '@' {
            let parsed, ok_f = parse_selector(target_tok);
            if !ok_f {
                res.ok = false;
                set_out(res, "Invalid entity selector");
                return true;
            }
            sel_f = parsed;
            can_non_player = selector_can_match_non_players(sel_f);
        }
        let sx, sy, sz = sender_pos(pmgr, sender);
        let sdim = sender_dim(pmgr, sender);
        let targets, ok_sel = resolve_targets_at_dim(pmgr, sender, target_tok, sx, sy, sz, sdim);
        if !ok_sel {
            res.ok = false;
            set_out(res, "Invalid entity selector");
            return true;
        }
        if targets.indices.len == 0 && !can_non_player {
            res.ok = false;
            set_out(res, "No entity was found");
            return true;
        }
        for pidx in targets.indices {
            player::record_damage_cause(pmgr.players[pidx], "void", "");
            player::finalize_player_death(pmgr.players[pidx]);
        }
        res.ok = true;
        res.action = CommandActionKind.KillTarget;
        res.fx = sx;
        res.fy = sy;
        res.fz = sz;
        if can_non_player {
            set_extra(res, target_tok);
            let need_non_player = (!sel_f.has_limit || targets.indices.len < sel_f.limit)
                && (sel_f.kind != 'n' || targets.indices.len == 0);
            if need_non_player {
                push_pending_kill_request(target_tok, sender, sx, sy, sz, sdim);
            }
        }
        if targets.indices.len > 0 {
            let first_p = targets.indices[0];
            res.dim = pmgr.players[first_p].dim;
            kill_format_result(res, targets.indices.len as i32, pmgr.players[first_p].username);
        } else {
            res.dim = sdim;
            res.arg_i32 = 0;
            set_target(res, "");
            var buf: u8[>..] = [];
            format(buf, "Killed entities matching ", target_tok);
            set_out(res, buf);
        }
        return true;
    }

    // --- /advancement <grant|revoke> <targets> <everything|only|from|through|until> [adv] [criterion]
    if cmd == "advancement" {
        if !check_perm_level(sender, is_console, perms, "advancement", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "advancement"); return true; }
        if nargs < 3 {
            res.ok = false;
            set_out(res, "Usage: /advancement <grant|revoke> <targets> <everything|only|from|through|until> [advancement] [criterion]");
            return true;
        }
        let op = lower_copy32(args.tokens[1]);
        if op != "grant" && op != "revoke" {
            res.ok = false;
            set_out(res, "Usage: /advancement <grant|revoke> <targets> <everything|only|from|through|until> [advancement] [criterion]");
            return true;
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
        if !ok_sel || targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        let mode = lower_copy32(args.tokens[3]);
        if mode != "everything" && mode != "only" && mode != "from" && mode != "through" && mode != "until" {
            res.ok = false;
            set_out(res, "Invalid advancement mode (use everything|only|from|through|until)");
            return true;
        }
        if mode == "everything" && nargs >= 4 {
            res.ok = false;
            set_out(res, "Usage: /advancement <grant|revoke> <targets> everything");
            return true;
        }
        if mode != "everything" && mode != "only" && nargs >= 5 {
            res.ok = false;
            set_out(res, "Usage: /advancement <grant|revoke> <targets> <from|through|until> <advancement>");
            return true;
        }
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
        let granting = op == "grant";
        let first_p = targets.indices[0];
        if mode == "only" && nargs >= 5 {
            // Vanilla Java 26.3 Brigadier schema: criterion is brigadier:string (greedy).
            var crit_buf: u8[>..] = [];
            join_args(args, 5, crit_buf);
            if !adv_is_valid_criterion(adv_idx, crit_buf) {
                res.ok = false;
                var cbuf: u8[>..] = [];
                format(
                    cbuf,
                    "The advancement [",
                    advancement_spec_at(adv_idx).title,
                    "] does not contain the criterion '",
                    crit_buf,
                    "'",
                );
                set_out(res, cbuf);
                return true;
            }
            var total_changed: i32 = 0;
            for pidx in targets.indices {
                let changed = if granting {
                    adv_grant_criterion(g_advancements, pmgr.players[pidx].username, adv_idx, crit_buf)
                } else {
                    adv_revoke_criterion(g_advancements, pmgr.players[pidx].username, adv_idx, crit_buf)
                };
                if changed { total_changed++; }
            }
            var buf: u8[>..] = [];
            let fb_ok = adv_format_feedback(
                buf,
                granting,
                mode,
                adv_idx,
                crit_buf,
                total_changed,
                targets.indices.len as i32,
                pmgr.players[first_p].username,
            );
            res.ok = fb_ok;
            if fb_ok {
                res.action = CommandActionKind.AdvancementChange;
                set_target(res, pmgr.players[first_p].username);
                res.arg_i32 = total_changed;
            }
            set_out(res, buf);
            return true;
        }
        let mask_lo, mask_hi, ok_mode = adv_mode_masks(mode, adv_idx);
        if !ok_mode {
            res.ok = false;
            set_out(res, "Invalid advancement mode (use everything|only|from|through|until)");
            return true;
        }
        var total_changed: i32 = 0;
        for pidx in targets.indices {
            total_changed += adv_apply_masks(g_advancements, pmgr.players[pidx].username, mask_lo, mask_hi, granting);
        }
        var buf: u8[>..] = [];
        let fb_ok = adv_format_feedback(
            buf,
            granting,
            mode,
            adv_idx,
            "",
            total_changed,
            targets.indices.len as i32,
            pmgr.players[first_p].username,
        );
        res.ok = fb_ok;
        if fb_ok {
            res.action = CommandActionKind.AdvancementChange;
            set_target(res, pmgr.players[first_p].username);
            res.arg_i32 = total_changed;
        }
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
