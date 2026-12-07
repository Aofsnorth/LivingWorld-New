// Vanilla Java 26.3 /damage command implementation:
// /damage <target> <amount> [<damageType>] [at <location> | by <entity> [from <cause>]]
namespace command;

import std;
import math;
import entity.player;
import entity.mob;
import command.parser.parser;
import command.selector.selector;

const DAMAGE_USAGE: const u8[:] = "Usage: /damage <target> <amount> [<damageType>] [at <location> | by <entity> [from <cause>]]";

fn dmg_is_finite(v: f64) -> bool {
    return v == v && (v - v) == 0.0;
}

fn dmgtype_copy160(dst: u8[..160]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 160 { src.len } else { 160 };
    for i in n { dst.push(src[i]); }
}

// Canonical 51 vanilla Java 26.3 damage types -> protocol IDs 0..50
// (verified against data/minecraft/damage_type/*.json alphabetical order).
fn damage_type_protocol_id(dtype: const u8[:]) -> i32 {
    if dtype == "arrow" { return 0; }
    if dtype == "bad_respawn_point" { return 1; }
    if dtype == "cactus" { return 2; }
    if dtype == "campfire" { return 3; }
    if dtype == "cramming" { return 4; }
    if dtype == "dragon_breath" { return 5; }
    if dtype == "drown" { return 6; }
    if dtype == "dry_out" { return 7; }
    if dtype == "ender_pearl" { return 8; }
    if dtype == "explosion" { return 9; }
    if dtype == "fall" { return 10; }
    if dtype == "falling_anvil" { return 11; }
    if dtype == "falling_block" { return 12; }
    if dtype == "falling_stalactite" { return 13; }
    if dtype == "fireball" { return 14; }
    if dtype == "fireworks" { return 15; }
    if dtype == "fly_into_wall" { return 16; }
    if dtype == "freeze" { return 17; }
    if dtype == "generic" { return 18; }
    if dtype == "generic_kill" { return 19; }
    if dtype == "hot_floor" { return 20; }
    if dtype == "in_fire" { return 21; }
    if dtype == "in_wall" { return 22; }
    if dtype == "indirect_magic" { return 23; }
    if dtype == "lava" { return 24; }
    if dtype == "lightning_bolt" { return 25; }
    if dtype == "mace_smash" { return 26; }
    if dtype == "magic" { return 27; }
    if dtype == "mob_attack" { return 28; }
    if dtype == "mob_attack_no_aggro" { return 29; }
    if dtype == "mob_projectile" { return 30; }
    if dtype == "on_fire" { return 31; }
    if dtype == "out_of_world" { return 32; }
    if dtype == "outside_border" { return 33; }
    if dtype == "player_attack" { return 34; }
    if dtype == "player_explosion" { return 35; }
    if dtype == "sonic_boom" { return 36; }
    if dtype == "spear" { return 37; }
    if dtype == "spit" { return 38; }
    if dtype == "stalagmite" { return 39; }
    if dtype == "starve" { return 40; }
    if dtype == "sting" { return 41; }
    if dtype == "sulfur_cube_hot" { return 42; }
    if dtype == "sweet_berry_bush" { return 43; }
    if dtype == "thorns" { return 44; }
    if dtype == "thrown" { return 45; }
    if dtype == "trident" { return 46; }
    if dtype == "unattributed_fireball" { return 47; }
    if dtype == "wind_charge" { return 48; }
    if dtype == "wither" { return 49; }
    if dtype == "wither_skull" { return 50; }
    return -1;
}

fn is_valid_damage_type(dtype: const u8[:]) -> bool {
    return damage_type_protocol_id(dtype) >= 0;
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

// Vanilla Java 26.3 damage_type/*.json "scaling": "always" (4 types; all other 47 use "when_caused_by_living_non_player").
fn damage_type_scales_always(dtype: const u8[:]) -> bool {
    return dtype == "bad_respawn_point"
        || dtype == "explosion"
        || dtype == "player_explosion"
        || dtype == "sonic_boom";
}

// Vanilla Java 26.3 DamageSource.scalesWithDifficulty() semantics.
fn damage_type_scales_with_difficulty(dtype: const u8[:], caused_by_living_non_player: bool) -> bool {
    return damage_type_scales_always(dtype) || caused_by_living_non_player;
}

// Vanilla Java 26.3 Player.hurtServer difficulty scaling:
// Peaceful (0) = 0, Easy (1) = min(amount / 2 + 1, amount), Normal (2) = amount, Hard (3) = amount * 1.5.
fn scale_damage_for_difficulty(amount: f64, difficulty: i32) -> f64 {
    if !dmg_is_finite(amount) || !(amount > 0.0) { return 0.0; }
    if difficulty <= 0 { return 0.0; }
    if difficulty == 1 {
        let half_plus = amount * 0.5 + 1.0;
        return if half_plus < amount { half_plus } else { amount };
    }
    if difficulty >= 3 { return amount * 1.5; }
    return amount;
}

// Vanilla Java 26.3 #minecraft:no_knockback tag (30 damage types).
fn damage_type_no_knockback(dtype: const u8[:]) -> bool {
    return dtype == "explosion"
        || dtype == "player_explosion"
        || dtype == "bad_respawn_point"
        || dtype == "in_fire"
        || dtype == "lightning_bolt"
        || dtype == "on_fire"
        || dtype == "lava"
        || dtype == "hot_floor"
        || dtype == "sulfur_cube_hot"
        || dtype == "in_wall"
        || dtype == "cramming"
        || dtype == "drown"
        || dtype == "starve"
        || dtype == "cactus"
        || dtype == "fall"
        || dtype == "ender_pearl"
        || dtype == "fly_into_wall"
        || dtype == "out_of_world"
        || dtype == "generic"
        || dtype == "magic"
        || dtype == "wither"
        || dtype == "dragon_breath"
        || dtype == "dry_out"
        || dtype == "sweet_berry_bush"
        || dtype == "freeze"
        || dtype == "stalagmite"
        || dtype == "outside_border"
        || dtype == "generic_kill"
        || dtype == "campfire"
        || dtype == "spear";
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
    for nt in f.extra_neg_types {
        if eq_ci(short_name, nt) { return false; }
    }
    if f.has_name {
        let matched = eq_ci(short_name, f.name);
        if f.name_neg {
            if matched { return false; }
        } else {
            if !matched { return false; }
        }
    }
    for nn in f.extra_neg_names {
        if eq_ci(short_name, nn) { return false; }
    }
    if !entity_matches_tags_and_team(short_name, f) { return false; }
    if !pos_in_selector_box(m.x, m.y, m.z, ox, oy, oz, f) { return false; }
    if !rot_matches_filter(m.yaw, m.head_pitch, f) { return false; }
    if f.has_dist_min || f.has_dist_max {
        let dx = m.x - ox;
        let dy = m.y - oy;
        let dz = m.z - oz;
        let d = sqrt(dx * dx + dy * dy + dz * dz);
        if !dmg_is_finite(d) { return false; }
        if f.has_dist_min && !(d >= f.dist_min) { return false; }
        if f.has_dist_max && !(d <= f.dist_max) { return false; }
    }
    return true;
}

fn mob_matches_filter_dim(
    m:        mob::MobEntity&,
    f:        SelectorFilter&,
    ox:       f64,
    oy:       f64,
    oz:       f64,
    exec_dim: i32,
) -> bool {
    if selector_is_world_limited(f) && m.dim != exec_dim { return false; }
    return mob_matches_filter(m, f, ox, oy, oz);
}

// Resolve an @e[...] or @n[...] target selector against living mobs in mob::Store at an explicit origin & dimension.
fn resolve_mob_targets_at_dim(
    mobs:     mob::Store&,
    pmgr:     player::Manager&,
    sender:   const u8[:],
    token:    const u8[:],
    base_x:   f64,
    base_y:   f64,
    base_z:   f64,
    exec_dim: i32,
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

    let sort_m = selector_effective_sort(f);
    let is_dist_sort = sort_m == SELECTOR_SORT_NEAREST || sort_m == SELECTOR_SORT_FURTHEST;
    let furthest = sort_m == SELECTOR_SORT_FURTHEST;

    var cand_idx:   i64[..64] = [];
    var cand_dist2: f64[..64] = [];
    for i in mobs.mobs.len {
        if !mob_matches_filter_dim(mobs.mobs[i], f, ox, oy, oz, exec_dim) { continue; }
        if is_dist_sort {
            let dx = mobs.mobs[i].x - ox;
            let dy = mobs.mobs[i].y - oy;
            let dz = mobs.mobs[i].z - oz;
            let d2 = dx * dx + dy * dy + dz * dz;
            if cand_idx.len < 64 {
                var pos = cand_idx.len;
                cand_idx.push(i);
                cand_dist2.push(d2);
                while pos > 0 && dist_comes_before(d2, cand_dist2[pos - 1], furthest) {
                    cand_idx[pos] = cand_idx[pos - 1];
                    cand_dist2[pos] = cand_dist2[pos - 1];
                    pos--;
                }
                cand_idx[pos] = i;
                cand_dist2[pos] = d2;
            } else if dist_comes_before(d2, cand_dist2[63], furthest) {
                var pos: i64 = 63;
                while pos > 0 && dist_comes_before(d2, cand_dist2[pos - 1], furthest) {
                    cand_idx[pos] = cand_idx[pos - 1];
                    cand_dist2[pos] = cand_dist2[pos - 1];
                    pos--;
                }
                cand_idx[pos] = i;
                cand_dist2[pos] = d2;
            }
        } else if cand_idx.len < 64 {
            cand_idx.push(i);
        }
    }
    if cand_idx.len == 0 { return out, true; }

    if sort_m == SELECTOR_SORT_RANDOM && cand_idx.len > 1 {
        var si: i64 = 0;
        while si < cand_idx.len - 1 {
            let rem = cand_idx.len - si;
            let pick = si + deterministic_pick_index(sender, rem);
            if pick != si && pick >= 0 && pick < cand_idx.len {
                let tmp = cand_idx[si];
                cand_idx[si] = cand_idx[pick];
                cand_idx[pick] = tmp;
            }
            si++;
        }
    }

    var max_out = cand_idx.len;
    if f.has_limit {
        if f.limit < 0 { max_out = 0; }
        else if f.limit < max_out { max_out = f.limit; }
    } else if f.kind == 'n' {
        if max_out > 1 { max_out = 1; }
    }
    for i in max_out {
        out.indices.push(cand_idx[i]);
    }
    return out, true;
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
    let sdim = sender_dim(pmgr, sender);
    return resolve_mob_targets_at_dim(mobs, pmgr, sender, token, base_x, base_y, base_z, sdim);
}

// Resolve an @e[...] or @n[...] target selector against living mobs in mob::Store from sender_pos.
fn resolve_mob_targets(
    mobs:   mob::Store&,
    pmgr:   player::Manager&,
    sender: const u8[:],
    token:  const u8[:],
) -> TargetList, bool {
    let sx, sy, sz = sender_pos(pmgr, sender);
    let sdim = sender_dim(pmgr, sender);
    return resolve_mob_targets_at_dim(mobs, pmgr, sender, token, sx, sy, sz, sdim);
}

struct ParsedDamageCmd {
    amount:   f64       = 0.0,
    dtype:    u8[..32]  = "",
    has_at:   bool      = false,
    at_x:     f64       = 0.0,
    at_y:     f64       = 0.0,
    at_z:     f64       = 0.0,
    has_by:   bool      = false,
    by_tok:   u8[..160] = "",
    has_from: bool      = false,
    from_tok: u8[..160] = "",
}

fn parse_damage_args(
    args:   ArgList&,
    nargs:  i64,
    pmgr:   player::Manager&,
    sender: const u8[:],
    res:    CommandResult&,
) -> ParsedDamageCmd, bool {
    var parsed = ParsedDamageCmd {};
    if nargs < 2 || nargs >= args.tokens.len {
        let _ = fail_cmd(res, DAMAGE_USAGE);
        return parsed, false;
    }

    let amt, ok_amt = parse_f64(args.tokens[2]);
    if !ok_amt || !dmg_is_finite(amt) || amt < 0.0 {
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
            if !ok_pos || !dmg_is_finite(ax) || !dmg_is_finite(ay) || !dmg_is_finite(az) {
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
            dmgtype_copy160(parsed.by_tok, args.tokens[5]);
            if nargs == 7 {
                let fkw = lower_copy32(args.tokens[6]);
                if fkw != "from" {
                    let _ = fail_cmd(res, DAMAGE_USAGE);
                    return parsed, false;
                }
                parsed.has_from = true;
                dmgtype_copy160(parsed.from_tok, args.tokens[7]);
            }
        } else {
            let _ = fail_cmd(res, DAMAGE_USAGE);
            return parsed, false;
        }
    }

    return parsed, true;
}
