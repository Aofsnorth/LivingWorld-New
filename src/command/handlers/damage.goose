// Vanilla Java 26.3 /damage command implementation:
// /damage <target> <amount> [<damageType>] [at <location> | by <entity> [from <cause>]]
namespace command;

import std;
import math;
import gameplay.permission;
import gameplay.combat;
import world.world;
import entity.player;
import entity.mob;
import command.parser.parser;
import command.selector.selector;

import command.handlers.damage_types;

fn resolve_single_player_source(
    pmgr:   player::Manager&,
    sender: const u8[:],
    token:  const u8[:],
    res:    CommandResult&,
) -> i64, bool {
    let targets, ok = resolve_targets(pmgr, sender, token);
    if !ok {
        let _ = fail_cmd(res, "Invalid entity selector");
        return -1, false;
    }
    if targets.indices.len == 0 {
        let _ = fail_cmd(res, "No entity was found");
        return -1, false;
    }
    if targets.indices.len > 1 {
        let _ = fail_cmd(res, "Only one entity is allowed, but the provided selector allows more than one");
        return -1, false;
    }
    let idx = targets.indices[0];
    if idx < 0 || idx >= pmgr.players.len {
        let _ = fail_cmd(res, "No entity was found");
        return -1, false;
    }
    return idx, true;
}

// Resolve a single entity (player OR mob), handling @n by picking the single nearest entity across both.
// Returns (is_player, idx, ok).
fn resolve_single_entity_with_mobs(
    pmgr:   player::Manager&,
    mobs:   mob::Store&,
    sender: const u8[:],
    token:  const u8[:],
    res:    CommandResult&,
) -> bool, i64, bool {
    let p_targets, ok_pt = resolve_targets(pmgr, sender, token);
    let m_targets, ok_mt = resolve_mob_targets(mobs, pmgr, sender, token);
    if !ok_pt || !ok_mt {
        let _ = fail_cmd(res, "Invalid entity selector");
        return false, -1, false;
    }
    // For @n or any single-entity selector (limit=1), pick the single winning entity across players and mobs.
    if token.len >= 2 && token[0] == '@' && p_targets.indices.len == 1 && m_targets.indices.len == 1 {
        let f, ok_f = parse_selector(token);
        if ok_f && (f.kind == 'n' || (f.has_limit && f.limit == 1)) {
            var ox, oy, oz = sender_pos(pmgr, sender);
            if f.has_x { ox = f.ox; }
            if f.has_y { oy = f.oy; }
            if f.has_z { oz = f.oz; }
            let pi = p_targets.indices[0];
            let mi = m_targets.indices[0];
            if pi < 0 || pi >= pmgr.players.len {
                if mi >= 0 && mi < mobs.mobs.len { return false, mi, true; }
                let _ = fail_cmd(res, "No entity was found");
                return false, -1, false;
            }
            if mi < 0 || mi >= mobs.mobs.len {
                return true, pi, true;
            }
            let pdx = pmgr.players[pi].x - ox;
            let pdy = pmgr.players[pi].y - oy;
            let pdz = pmgr.players[pi].z - oz;
            let mdx = mobs.mobs[mi].x - ox;
            let mdy = mobs.mobs[mi].y - oy;
            let mdz = mobs.mobs[mi].z - oz;
            let pd2 = pdx * pdx + pdy * pdy + pdz * pdz;
            let md2 = mdx * mdx + mdy * mdy + mdz * mdz;
            if !dmg_is_finite(pd2) && dmg_is_finite(md2) { return false, mi, true; }
            if !dmg_is_finite(md2) { return true, pi, true; }
            var sort_m = f.sort_mode;
            if sort_m == SELECTOR_SORT_DEFAULT && f.kind == 'n' {
                sort_m = SELECTOR_SORT_NEAREST;
            }
            if sort_m == SELECTOR_SORT_FURTHEST {
                if pd2 >= md2 { return true, pi, true; }
                return false, mi, true;
            }
            if sort_m == SELECTOR_SORT_NEAREST {
                if pd2 <= md2 { return true, pi, true; }
                return false, mi, true;
            }
            return true, pi, true;
        }
    }
    let total = p_targets.indices.len + m_targets.indices.len;
    if total == 0 {
        let _ = fail_cmd(res, "No entity was found");
        return false, -1, false;
    }
    if total > 1 {
        let _ = fail_cmd(res, "Only one entity is allowed, but the provided selector allows more than one");
        return false, -1, false;
    }
    if p_targets.indices.len == 1 {
        let pi = p_targets.indices[0];
        if pi < 0 || pi >= pmgr.players.len {
            let _ = fail_cmd(res, "No entity was found");
            return false, -1, false;
        }
        return true, pi, true;
    }
    let mi = m_targets.indices[0];
    if mi < 0 || mi >= mobs.mobs.len {
        let _ = fail_cmd(res, "No entity was found");
        return false, -1, false;
    }
    return false, mi, true;
}

fn apply_damage_to_player(
    p:                           player::Player&,
    parsed:                      ParsedDamageCmd&,
    attacker_name:               const u8[:],
    cause_eid:                   i32,
    direct_eid:                  i32,
    difficulty:                  i32,
    caused_by_living_non_player: bool,
    res:                         CommandResult&,
) -> bool {
    let eff_amount = if damage_type_scales_with_difficulty(parsed.dtype, caused_by_living_non_player) {
        scale_damage_for_difficulty(parsed.amount, difficulty)
    } else {
        parsed.amount
    };
    if !p.alive || !dmg_is_finite(p.health) || p.health <= 0.0 || !dmg_is_finite(eff_amount) || !(eff_amount > 0.0) {
        return fail_cmd(res, "Unable to apply damage");
    }
    let amt_clamped = if eff_amount > 1.0e30 { 1.0e30 } else { eff_amount };
    let amt_f32 = amt_clamped as f32;
    if !dmg_is_finite(amt_f32) || !(amt_f32 > 0.0) {
        return fail_cmd(res, "Unable to apply damage");
    }

    let bypass_invuln = damage_type_bypasses_invulnerability(parsed.dtype);
    let bypass_armor = damage_type_bypasses_armor(parsed.dtype);

    if !bypass_invuln {
        // Allow strictly stronger hits during active hurt I-frames (delta damage handled by apply_damage_with_epf_cause).
        if p.gamemode == 1
            || p.gamemode == 3
            || (p.invuln_ticks > 0 && !player::can_override_iframe(p, amt_clamped)) {
            return fail_cmd(res, "Unable to apply damage");
        }
        if damage_type_is_fire(parsed.dtype) && player::has_effect(p, player::EFFECT_FIRE_RESISTANCE) {
            return fail_cmd(res, "Unable to apply damage");
        }
    }

    if bypass_invuln {
        if p.gamemode == 3 {
            // #minecraft:bypasses_invulnerability (out_of_world, generic_kill) damages spectators in Java 26.3.
            p.gamemode = 1;
            let _ = player::apply_env_damage(p, amt_f32, parsed.dtype, true);
            p.gamemode = 3;
        } else {
            let _ = player::apply_env_damage(p, amt_f32, parsed.dtype, true);
        }
        if attacker_name.len > 0 {
            player::record_damage_cause(p, parsed.dtype, attacker_name);
        }
    } else {
        let dealt = player::apply_damage_with_epf_cause(p, amt_clamped, false, bypass_armor, 0, parsed.dtype);
        if !dmg_is_finite(dealt) || !(dealt > 0.0) {
            return fail_cmd(res, "Unable to apply damage");
        }
        if attacker_name.len > 0 {
            player::record_damage_cause(p, parsed.dtype, attacker_name);
        }
    }

    res.action = CommandActionKind.DamageTarget;
    res.dim = p.dim;
    set_target(res, p.username);
    set_extra(res, parsed.dtype);
    res.arg_i32 = 1;
    res.arg_i64 = damage_type_protocol_id(parsed.dtype);
    res.x1 = cause_eid;
    res.y1 = direct_eid;
    res.z1 = if parsed.has_at { 1 } else { 0 };
    if parsed.has_at {
        res.fx = parsed.at_x;
        res.fy = parsed.at_y;
        res.fz = parsed.at_z;
    } else {
        res.fx = p.x;
        res.fy = p.y;
        res.fz = p.z;
    }
    var buf: u8[>..] = [];
    format(buf, "Applied ", parsed.amount, " damage to ", p.username);
    set_out(res, buf);
    return true;
}

fn apply_damage_to_mob(
    mobs:         mob::Store&,
    midx:         i64,
    parsed:       ParsedDamageCmd&,
    attacker_eid: i32,
    cause_eid:    i32,
    direct_eid:   i32,
    has_src_pos:  bool,
    src_x:        f64,
    src_z:        f64,
    res:          CommandResult&,
) -> bool {
    if midx < 0
        || midx >= mobs.mobs.len
        || !mobs.mobs[midx].alive
        || !dmg_is_finite(mobs.mobs[midx].health)
        || mobs.mobs[midx].health <= 0.0
        || !dmg_is_finite(parsed.amount)
        || !(parsed.amount > 0.0) {
        return fail_cmd(res, "Unable to apply damage");
    }
    let bypass_invuln = damage_type_bypasses_invulnerability(parsed.dtype);
    let amt_clamped = if parsed.amount > 1.0e30 { 1.0e30 } else { parsed.amount };
    let amt_f32 = amt_clamped as f32;
    if !dmg_is_finite(amt_f32) || !(amt_f32 > 0.0) {
        return fail_cmd(res, "Unable to apply damage");
    }
    if !bypass_invuln && damage_type_is_fire(parsed.dtype) && mob::def_by_id(mobs.mobs[midx].species).fire_immune {
        return fail_cmd(res, "Unable to apply damage");
    }
    let was_in_iframe = mobs.mobs[midx].invuln_ticks > 0;
    if !bypass_invuln && was_in_iframe && !mob::can_override_iframe(mobs.mobs[midx], amt_f32) {
        return fail_cmd(res, "Unable to apply damage");
    }

    var kb_x: f64 = 0.0;
    var kb_z: f64 = 0.0;
    if has_src_pos && !damage_type_no_knockback(parsed.dtype) {
        let dx = mobs.mobs[midx].x - src_x;
        let dz = mobs.mobs[midx].z - src_z;
        let dist = sqrt(dx * dx + dz * dz);
        if dmg_is_finite(dist) && dist > 0.0001 {
            kb_x = (dx / dist) * 0.4;
            kb_z = (dz / dist) * 0.4;
        }
    }

    let mob_name = mob::canonical_short_name(mobs.mobs[midx].species);
    let mx = mobs.mobs[midx].x;
    let my = mobs.mobs[midx].y;
    let mz = mobs.mobs[midx].z;
    let mdim = mobs.mobs[midx].dim;
    let prev_invuln = mobs.mobs[midx].invuln_ticks;
    if bypass_invuln {
        mobs.mobs[midx].invuln_ticks = 0;
    }
    let _, applied, _ = mob::damage_mob_by_attacker(mobs, midx, attacker_eid, amt_f32, kb_x, kb_z);
    if !applied {
        if bypass_invuln && midx < mobs.mobs.len { mobs.mobs[midx].invuln_ticks = prev_invuln; }
        return fail_cmd(res, "Unable to apply damage");
    }
    if bypass_invuln {
        if midx < mobs.mobs.len && mobs.mobs[midx].alive { mobs.mobs[midx].invuln_ticks = prev_invuln; }
    } else if !was_in_iframe && midx < mobs.mobs.len && mobs.mobs[midx].alive {
        mobs.mobs[midx].invuln_ticks = combat::INVULN_TICKS;
    }

    res.action = CommandActionKind.DamageTarget;
    res.dim = mdim;
    set_target(res, mob_name);
    set_extra(res, parsed.dtype);
    res.arg_i32 = 1;
    res.arg_i64 = damage_type_protocol_id(parsed.dtype);
    res.x1 = cause_eid;
    res.y1 = direct_eid;
    res.z1 = if parsed.has_at { 1 } else { 0 };
    if parsed.has_at {
        res.fx = parsed.at_x;
        res.fy = parsed.at_y;
        res.fz = parsed.at_z;
    } else {
        res.fx = mx;
        res.fy = my;
        res.fz = mz;
    }
    var buf: u8[>..] = [];
    format(buf, "Applied ", parsed.amount, " damage to ", mob_name);
    set_out(res, buf);
    return true;
}

// Player-only /damage dispatcher (invoked by command::dispatch).
fn dispatch_damage(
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
    if cmd != "damage" { return false; }
    let _ = w.seed;
    if !check_perm_level(sender, is_console, perms, "damage", permission::OP_LEVEL_GAMEMASTER, false) {
        res = deny(res, "damage");
        return true;
    }

    let parsed, ok_parse = parse_damage_args(args, nargs, pmgr, sender, res);
    if !ok_parse { return true; }

    let pidx, ok_tgt = resolve_single_player_source(pmgr, sender, args.tokens[1], res);
    if !ok_tgt { return true; }

    var attacker_name: u8[..32] = "";
    var cause_eid:     i32      = 0;
    var direct_eid:    i32      = 0;
    if parsed.has_by {
        let bidx, ok_by = resolve_single_player_source(pmgr, sender, parsed.by_tok, res);
        if !ok_by { return true; }
        attacker_name = pmgr.players[bidx].username;
        direct_eid = pmgr.players[bidx].entity_id;
        cause_eid = direct_eid;
        if parsed.has_from {
            let fidx, ok_from = resolve_single_player_source(pmgr, sender, parsed.from_tok, res);
            if !ok_from { return true; }
            attacker_name = pmgr.players[fidx].username;
            cause_eid = pmgr.players[fidx].entity_id;
        }
    }

    return apply_damage_to_player(pmgr.players[pidx], parsed, attacker_name, cause_eid, direct_eid, w.difficulty, false, res);
}

// Full /damage dispatcher supporting both players and living mobs in mob::Store.
fn dispatch_damage_with_mobs(
    cmd:        const u8[:],
    args:       ArgList&,
    nargs:      i64,
    sender:     const u8[:],
    is_console: bool,
    w:          world::World&,
    pmgr:       player::Manager&,
    mobs:       mob::Store&,
    perms:      permission::Engine&,
    res:        CommandResult&,
) -> bool {
    if cmd != "damage" { return false; }
    let _ = w.seed;
    if !check_perm_level(sender, is_console, perms, "damage", permission::OP_LEVEL_GAMEMASTER, false) {
        res = deny(res, "damage");
        return true;
    }

    let parsed, ok_parse = parse_damage_args(args, nargs, pmgr, sender, res);
    if !ok_parse { return true; }

    let tgt_is_player, tgt_idx, ok_tgt = resolve_single_entity_with_mobs(pmgr, mobs, sender, args.tokens[1], res);
    if !ok_tgt { return true; }

    var attacker_name: u8[..32] = "";
    var attacker_eid:  i32      = -1;
    var cause_eid:     i32      = 0;
    var direct_eid:    i32      = 0;
    var has_src_pos = parsed.has_at;
    var src_x = parsed.at_x;
    var src_z = parsed.at_z;
    var caused_by_living_non_player = false;

    if parsed.has_by {
        let by_is_player, bi, ok_by = resolve_single_entity_with_mobs(pmgr, mobs, sender, parsed.by_tok, res);
        if !ok_by { return true; }
        if by_is_player {
            attacker_name = pmgr.players[bi].username;
            attacker_eid = pmgr.players[bi].entity_id;
            direct_eid = pmgr.players[bi].entity_id;
            cause_eid = direct_eid;
            has_src_pos = true;
            src_x = pmgr.players[bi].x;
            src_z = pmgr.players[bi].z;
            caused_by_living_non_player = false;
        } else {
            attacker_name = lower_copy32(mob::canonical_short_name(mobs.mobs[bi].species));
            attacker_eid = mobs.mobs[bi].entity_id;
            direct_eid = mobs.mobs[bi].entity_id;
            cause_eid = direct_eid;
            has_src_pos = true;
            src_x = mobs.mobs[bi].x;
            src_z = mobs.mobs[bi].z;
            caused_by_living_non_player = true;
        }
        if parsed.has_from {
            let fr_is_player, fi, ok_fr = resolve_single_entity_with_mobs(pmgr, mobs, sender, parsed.from_tok, res);
            if !ok_fr { return true; }
            if fr_is_player {
                attacker_name = pmgr.players[fi].username;
                attacker_eid = pmgr.players[fi].entity_id;
                cause_eid = pmgr.players[fi].entity_id;
                caused_by_living_non_player = false;
            } else {
                attacker_name = lower_copy32(mob::canonical_short_name(mobs.mobs[fi].species));
                attacker_eid = mobs.mobs[fi].entity_id;
                cause_eid = mobs.mobs[fi].entity_id;
                caused_by_living_non_player = true;
            }
        }
    }

    if tgt_is_player {
        return apply_damage_to_player(pmgr.players[tgt_idx], parsed, attacker_name, cause_eid, direct_eid, w.difficulty, caused_by_living_non_player, res);
    }
    return apply_damage_to_mob(mobs, tgt_idx, parsed, attacker_eid, cause_eid, direct_eid, has_src_pos, src_x, src_z, res);
}
