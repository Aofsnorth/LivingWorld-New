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
import command.parser;
import command.selector;

const DAMAGE_USAGE: const u8[:] = "Usage: /damage <target> <amount> [<damageType>] [at <location> | by <entity> [from <cause>]]";

// Canonical 51 vanilla Java 26.3 damage types (verified against data/minecraft/damage_type/*.json).
fn is_valid_damage_type(dtype: const u8[:]) -> bool {
    return dtype == "arrow"
        || dtype == "bad_respawn_point"
        || dtype == "cactus"
        || dtype == "campfire"
        || dtype == "cramming"
        || dtype == "dragon_breath"
        || dtype == "drown"
        || dtype == "dry_out"
        || dtype == "ender_pearl"
        || dtype == "explosion"
        || dtype == "fall"
        || dtype == "falling_anvil"
        || dtype == "falling_block"
        || dtype == "falling_stalactite"
        || dtype == "fireball"
        || dtype == "fireworks"
        || dtype == "fly_into_wall"
        || dtype == "freeze"
        || dtype == "generic"
        || dtype == "generic_kill"
        || dtype == "hot_floor"
        || dtype == "in_fire"
        || dtype == "in_wall"
        || dtype == "indirect_magic"
        || dtype == "lava"
        || dtype == "lightning_bolt"
        || dtype == "mace_smash"
        || dtype == "magic"
        || dtype == "mob_attack"
        || dtype == "mob_attack_no_aggro"
        || dtype == "mob_projectile"
        || dtype == "on_fire"
        || dtype == "out_of_world"
        || dtype == "outside_border"
        || dtype == "player_attack"
        || dtype == "player_explosion"
        || dtype == "sonic_boom"
        || dtype == "spear"
        || dtype == "spit"
        || dtype == "stalagmite"
        || dtype == "starve"
        || dtype == "sting"
        || dtype == "sulfur_cube_hot"
        || dtype == "sweet_berry_bush"
        || dtype == "thorns"
        || dtype == "thrown"
        || dtype == "trident"
        || dtype == "unattributed_fireball"
        || dtype == "wind_charge"
        || dtype == "wither"
        || dtype == "wither_skull";
}

// Vanilla Java 26.3 #minecraft:bypasses_armor tag (19 damage types).
fn damage_type_bypasses_armor(dtype: const u8[:]) -> bool {
    return dtype == "on_fire"
        || dtype == "in_wall"
        || dtype == "cramming"
        || dtype == "drown"
        || dtype == "fly_into_wall"
        || dtype == "generic"
        || dtype == "wither"
        || dtype == "dragon_breath"
        || dtype == "starve"
        || dtype == "fall"
        || dtype == "ender_pearl"
        || dtype == "freeze"
        || dtype == "stalagmite"
        || dtype == "magic"
        || dtype == "indirect_magic"
        || dtype == "out_of_world"
        || dtype == "generic_kill"
        || dtype == "sonic_boom"
        || dtype == "outside_border";
}

// Vanilla Java 26.3 #minecraft:bypasses_invulnerability & #minecraft:bypasses_resistance tag.
fn damage_type_bypasses_invulnerability(dtype: const u8[:]) -> bool {
    return dtype == "out_of_world" || dtype == "generic_kill";
}

// Vanilla Java 26.3 #minecraft:is_fire tag.
fn damage_type_is_fire(dtype: const u8[:]) -> bool {
    return dtype == "in_fire"
        || dtype == "campfire"
        || dtype == "on_fire"
        || dtype == "lava"
        || dtype == "hot_floor"
        || dtype == "sulfur_cube_hot"
        || dtype == "unattributed_fireball"
        || dtype == "fireball";
}

fn mob_matches_filter(m: mob::MobEntity&, f: SelectorFilter&, ox: f64, oy: f64, oz: f64) -> bool {
    if !m.alive { return false; }
    if f.has_gamemode || f.has_level_min || f.has_level_max { return false; }
    let short_name = mob::canonical_short_name(m.species);
    if f.has_type {
        let matched = eq_ci(short_name, f.entity_type);
        if f.type_neg {
            if matched { return false; }
        } else {
            if !matched { return false; }
        }
    }
    if f.has_name {
        let matched = eq_ci(short_name, f.name);
        if f.name_neg {
            if matched { return false; }
        } else {
            if !matched { return false; }
        }
    }
    if !entity_matches_tags_and_team(short_name, f) { return false; }
    if !pos_in_selector_box(m.x, m.y, m.z, ox, oy, oz, f) { return false; }
    if !rot_matches_filter(m.yaw, m.head_pitch, f) { return false; }
    if f.has_dist_min || f.has_dist_max {
        let dx = m.x - ox;
        let dy = m.y - oy;
        let dz = m.z - oz;
        let d = sqrt(dx * dx + dy * dy + dz * dz);
        if f.has_dist_min && d < f.dist_min { return false; }
        if f.has_dist_max && d > f.dist_max { return false; }
    }
    return true;
}

// Resolve an @e[...] or @n[...] target selector against living mobs in mob::Store at an explicit origin.
fn resolve_mob_targets_at(
    mobs:   mob::Store&,
    pmgr:   player::Manager&,
    sender: const u8[:],
    token:  const u8[:],
    base_x: f64,
    base_y: f64,
    base_z: f64,
) -> TargetList, bool {
    let _ = pmgr.players.len;
    var out = TargetList {};
    if token.len == 0 { return out, false; }
    if token[0] != '@' { return out, true; }

    let f, ok = parse_selector(token);
    if !ok { return out, false; }
    if f.kind != 'e' && f.kind != 'n' { return out, true; }

    var ox = base_x;
    var oy = base_y;
    var oz = base_z;
    if f.has_x { ox = f.ox; }
    if f.has_y { oy = f.oy; }
    if f.has_z { oz = f.oz; }

    var cand_idx:   i64[..64] = [];
    var cand_dist2: f64[..64] = [];
    for i in mobs.mobs.len {
        if !mob_matches_filter(mobs.mobs[i], f, ox, oy, oz) { continue; }
        if cand_idx.len >= 64 { break; }
        let dx = mobs.mobs[i].x - ox;
        let dy = mobs.mobs[i].y - oy;
        let dz = mobs.mobs[i].z - oz;
        cand_idx.push(i);
        cand_dist2.push(dx * dx + dy * dy + dz * dz);
    }
    if cand_idx.len == 0 { return out, true; }

    var sort_m = f.sort_mode;
    if sort_m == SELECTOR_SORT_DEFAULT {
        if f.kind == 'n' {
            sort_m = SELECTOR_SORT_NEAREST;
        } else {
            sort_m = SELECTOR_SORT_ARBITRARY;
        }
    }
    if sort_m == SELECTOR_SORT_NEAREST || sort_m == SELECTOR_SORT_FURTHEST {
        var i: i64 = 1;
        while i < cand_idx.len {
            let ki = cand_idx[i];
            let kd = cand_dist2[i];
            var j = i - 1;
            while j >= 0 {
                let swap = if sort_m == SELECTOR_SORT_NEAREST {
                    cand_dist2[j] > kd
                } else {
                    cand_dist2[j] < kd
                };
                if !swap { break; }
                cand_idx[j + 1] = cand_idx[j];
                cand_dist2[j + 1] = cand_dist2[j];
                j--;
            }
            cand_idx[j + 1] = ki;
            cand_dist2[j + 1] = kd;
            i++;
        }
    } else if sort_m == SELECTOR_SORT_RANDOM && cand_idx.len > 1 {
        let pick = deterministic_pick_index(sender, cand_idx.len);
        if pick != 0 {
            let tmp = cand_idx[0];
            cand_idx[0] = cand_idx[pick];
            cand_idx[pick] = tmp;
        }
    }

    var max_out = cand_idx.len;
    if f.has_limit {
        if f.limit < max_out { max_out = f.limit; }
    } else if f.kind == 'n' {
        if max_out > 1 { max_out = 1; }
    }
    for i in max_out {
        out.indices.push(cand_idx[i]);
    }
    return out, true;
}

// Resolve an @e[...] or @n[...] target selector against living mobs in mob::Store from sender_pos.
fn resolve_mob_targets(
    mobs:   mob::Store&,
    pmgr:   player::Manager&,
    sender: const u8[:],
    token:  const u8[:],
) -> TargetList, bool {
    let sx, sy, sz = sender_pos(pmgr, sender);
    return resolve_mob_targets_at(mobs, pmgr, sender, token, sx, sy, sz);
}

struct ParsedDamageCmd {
    amount:   f64      = 0.0,
    dtype:    u8[..32] = "",
    has_at:   bool     = false,
    at_x:     f64      = 0.0,
    at_y:     f64      = 0.0,
    at_z:     f64      = 0.0,
    has_by:   bool     = false,
    by_tok:   u8[..96] = "",
    has_from: bool     = false,
    from_tok: u8[..96] = "",
}

fn parse_damage_args(
    args:   ArgList&,
    nargs:  i64,
    pmgr:   player::Manager&,
    sender: const u8[:],
    res:    CommandResult&,
) -> ParsedDamageCmd, bool {
    var parsed = ParsedDamageCmd {};
    if nargs < 2 {
        let _ = fail_cmd(res, DAMAGE_USAGE);
        return parsed, false;
    }

    let amt, ok_amt = parse_f64(args.tokens[2]);
    if !ok_amt || amt < 0.0 {
        let _ = fail_cmd(res, "Invalid damage amount (must be >= 0)");
        return parsed, false;
    }
    parsed.amount = amt;

    if nargs >= 3 {
        let raw_lc = lower_copy96(args.tokens[3]);
        let stripped = strip_minecraft_prefix(raw_lc);
        if !is_valid_damage_type(stripped) {
            let _ = fail_cmd(res, "Unknown damage type");
            return parsed, false;
        }
        parsed.dtype = lower_copy32(stripped);
    } else {
        parsed.dtype = lower_copy32("generic");
    }

    if nargs > 3 {
        let kw = lower_copy32(args.tokens[4]);
        if kw == "at" {
            if nargs != 7 {
                let _ = fail_cmd(res, DAMAGE_USAGE);
                return parsed, false;
            }
            let sx, sy, sz = sender_pos(pmgr, sender);
            let syaw, spitch = sender_rot(pmgr, sender);
            let eff_y = sy + (if g_exec_override.active && g_exec_override.anchor_eyes && args.tokens[5].len > 0 && args.tokens[5][0] == '^' { 1.62 } else { 0.0 });
            let ax, ay, az, ok_pos = parse_vec3_coords(
                args.tokens[5],
                args.tokens[6],
                args.tokens[7],
                sx,
                eff_y,
                sz,
                syaw,
                spitch,
                false,
            );
            if !ok_pos {
                let _ = fail_cmd(res, "Invalid location coordinates for /damage ... at <x> <y> <z>");
                return parsed, false;
            }
            parsed.has_at = true;
            parsed.at_x = ax;
            parsed.at_y = ay;
            parsed.at_z = az;
        } else if kw == "by" {
            if nargs != 5 && nargs != 7 {
                let _ = fail_cmd(res, DAMAGE_USAGE);
                return parsed, false;
            }
            parsed.has_by = true;
            parsed.by_tok = args.tokens[5];
            if nargs == 7 {
                let fkw = lower_copy32(args.tokens[6]);
                if fkw != "from" {
                    let _ = fail_cmd(res, DAMAGE_USAGE);
                    return parsed, false;
                }
                parsed.has_from = true;
                parsed.from_tok = args.tokens[7];
            }
        } else {
            let _ = fail_cmd(res, DAMAGE_USAGE);
            return parsed, false;
        }
    }

    return parsed, true;
}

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
    return targets.indices[0], true;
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
            let pdx = pmgr.players[pi].x - ox;
            let pdy = pmgr.players[pi].y - oy;
            let pdz = pmgr.players[pi].z - oz;
            let mdx = mobs.mobs[mi].x - ox;
            let mdy = mobs.mobs[mi].y - oy;
            let mdz = mobs.mobs[mi].z - oz;
            let pd2 = pdx * pdx + pdy * pdy + pdz * pdz;
            let md2 = mdx * mdx + mdy * mdy + mdz * mdz;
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
        return true, p_targets.indices[0], true;
    }
    return false, m_targets.indices[0], true;
}

fn apply_damage_to_player(
    p:             player::Player&,
    parsed:        ParsedDamageCmd&,
    attacker_name: const u8[:],
    res:           CommandResult&,
) -> bool {
    if !p.alive || parsed.amount <= 0.0 {
        return fail_cmd(res, "Unable to apply damage");
    }

    let bypass_invuln = damage_type_bypasses_invulnerability(parsed.dtype);
    let bypass_armor = damage_type_bypasses_armor(parsed.dtype);

    if !bypass_invuln {
        if p.gamemode == 1 || p.gamemode == 3 || p.invuln_ticks > 0 {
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
            let _ = player::apply_env_damage(p, parsed.amount as f32, parsed.dtype, true);
            p.gamemode = 3;
        } else {
            let _ = player::apply_env_damage(p, parsed.amount as f32, parsed.dtype, true);
        }
        if attacker_name.len > 0 {
            player::record_damage_cause(p, parsed.dtype, attacker_name);
        }
    } else {
        player::record_damage_cause(p, parsed.dtype, attacker_name);
        let dealt = player::apply_damage_with_epf(p, parsed.amount, false, bypass_armor, 0);
        if dealt <= 0.0 {
            return fail_cmd(res, "Unable to apply damage");
        }
    }

    res.action = CommandActionKind.DamageTarget;
    set_target(res, p.username);
    set_extra(res, parsed.dtype);
    res.arg_i32 = 1;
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
    has_src_pos:  bool,
    src_x:        f64,
    src_z:        f64,
    res:          CommandResult&,
) -> bool {
    if midx < 0 || midx >= mobs.mobs.len || !mobs.mobs[midx].alive || parsed.amount <= 0.0 {
        return fail_cmd(res, "Unable to apply damage");
    }
    let bypass_invuln = damage_type_bypasses_invulnerability(parsed.dtype);
    if !bypass_invuln && mobs.mobs[midx].invuln_ticks > 0 {
        return fail_cmd(res, "Unable to apply damage");
    }

    var kb_x: f64 = 0.0;
    var kb_z: f64 = 0.0;
    if has_src_pos {
        let dx = mobs.mobs[midx].x - src_x;
        let dz = mobs.mobs[midx].z - src_z;
        let dist = sqrt(dx * dx + dz * dz);
        if dist > 0.0001 {
            kb_x = (dx / dist) * 0.4;
            kb_z = (dz / dist) * 0.4;
        }
    }

    let mob_name = mob::canonical_short_name(mobs.mobs[midx].species);
    let mx = mobs.mobs[midx].x;
    let my = mobs.mobs[midx].y;
    let mz = mobs.mobs[midx].z;
    let _, _, _ = mob::damage_mob_by_attacker(mobs, midx, attacker_eid, parsed.amount as f32, kb_x, kb_z);
    if !bypass_invuln && mobs.mobs[midx].alive {
        mobs.mobs[midx].invuln_ticks = combat::INVULN_TICKS;
    }

    res.action = CommandActionKind.DamageTarget;
    set_target(res, mob_name);
    set_extra(res, parsed.dtype);
    res.arg_i32 = 1;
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
    if parsed.has_by {
        let bidx, ok_by = resolve_single_player_source(pmgr, sender, parsed.by_tok, res);
        if !ok_by { return true; }
        attacker_name = pmgr.players[bidx].username;
        if parsed.has_from {
            let fidx, ok_from = resolve_single_player_source(pmgr, sender, parsed.from_tok, res);
            if !ok_from { return true; }
            attacker_name = pmgr.players[fidx].username;
        }
    }

    return apply_damage_to_player(pmgr.players[pidx], parsed, attacker_name, res);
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
    var has_src_pos = parsed.has_at;
    var src_x = parsed.at_x;
    var src_z = parsed.at_z;

    if parsed.has_by {
        let by_is_player, bi, ok_by = resolve_single_entity_with_mobs(pmgr, mobs, sender, parsed.by_tok, res);
        if !ok_by { return true; }
        if by_is_player {
            attacker_name = pmgr.players[bi].username;
            attacker_eid = pmgr.players[bi].entity_id;
            has_src_pos = true;
            src_x = pmgr.players[bi].x;
            src_z = pmgr.players[bi].z;
        } else {
            attacker_name = lower_copy32(mob::canonical_short_name(mobs.mobs[bi].species));
            attacker_eid = mobs.mobs[bi].entity_id;
            has_src_pos = true;
            src_x = mobs.mobs[bi].x;
            src_z = mobs.mobs[bi].z;
        }
        if parsed.has_from {
            let fr_is_player, fi, ok_fr = resolve_single_entity_with_mobs(pmgr, mobs, sender, parsed.from_tok, res);
            if !ok_fr { return true; }
            if fr_is_player {
                attacker_name = pmgr.players[fi].username;
                attacker_eid = pmgr.players[fi].entity_id;
            } else {
                attacker_name = lower_copy32(mob::canonical_short_name(mobs.mobs[fi].species));
                attacker_eid = mobs.mobs[fi].entity_id;
            }
        }
    }

    if tgt_is_player {
        return apply_damage_to_player(pmgr.players[tgt_idx], parsed, attacker_name, res);
    }
    return apply_damage_to_mob(mobs, tgt_idx, parsed, attacker_eid, has_src_pos, src_x, src_z, res);
}
