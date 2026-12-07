// Vanilla Minecraft 26.3 target selector parser & player resolver
// Supports @p, @a, @r, @s, @e, and Java 26.3 @n (nearest single entity) with bracketed filter arguments:
//   name, gamemode, type, distance, x, y, z, dx, dy, dz, limit,
//   sort (nearest|furthest|arbitrary|random), level, tag, team, x_rotation, y_rotation.
//
// Invariants:
// - `resolve_targets_at` returns `(TargetList, true)` with at most 64 indices (`i64[..64]`), only
//   matching players with `online == true`, and returns `(empty, false)` on malformed syntax.
// - Filter evaluation is pure with respect to world/player state; `@r` uses deterministic hashing
//   (`deterministic_pick_index`) when no external RNG is supplied.
namespace command;

import std;
import math;
import entity.player;
import command.parser.parser;

import command.selector.meta;
import command.selector.parse;

fn single_tag_matches(entity: const u8[:], is_neg: bool, is_empty: bool, tag: const u8[:]) -> bool {
    if is_empty {
        let has_any = entity_tag_count(entity) > 0;
        if is_neg { return has_any; }
        return !has_any;
    }
    let matched = has_entity_tag(entity, tag);
    if is_neg { return !matched; }
    return matched;
}

fn entity_matches_tags_and_team(entity: const u8[:], f: SelectorFilter&) -> bool {
    if f.has_tag {
        if !single_tag_matches(entity, f.tag_neg, f.tag_empty, f.tag) { return false; }
        for i in f.extra_tags.len {
            if !single_tag_matches(entity, f.extra_tag_negs[i], f.extra_tag_empties[i], f.extra_tags[i]) {
                return false;
            }
        }
    }
    if f.has_team {
        let cur_team = get_entity_team(entity);
        if f.team_empty {
            let on_team = cur_team.len > 0;
            if f.team_neg {
                if !on_team { return false; }
            } else {
                if on_team { return false; }
            }
        } else {
            let matched = cur_team.len > 0 && eq_ci(cur_team, f.team);
            if f.team_neg {
                if matched { return false; }
            } else {
                if !matched { return false; }
            }
        }
        if f.extra_team_require_any && cur_team.len == 0 { return false; }
        for nt in f.extra_neg_teams {
            if cur_team.len > 0 && eq_ci(cur_team, nt) { return false; }
        }
    }
    return true;
}

fn selector_effective_sort(f: SelectorFilter&) -> u8 {
    if f.sort_mode != SELECTOR_SORT_DEFAULT {
        return f.sort_mode;
    }
    if f.kind == 'p' || f.kind == 'n' {
        return SELECTOR_SORT_NEAREST;
    }
    if f.kind == 'r' {
        return SELECTOR_SORT_RANDOM;
    }
    return SELECTOR_SORT_ARBITRARY;
}

// Vanilla Java EntitySelector.isWorldLimited(): coordinate (x/y/z), volume (dx/dy/dz),
// distance, or distance-based sort (nearest/furthest, including default @p/@n) restrict
// selection to the execution dimension; plain @a/@r/@e remain cross-dimensional.
fn selector_is_world_limited(f: SelectorFilter&) -> bool {
    if f.has_dist_min || f.has_dist_max { return true; }
    if f.has_dx || f.has_dy || f.has_dz { return true; }
    if f.has_x || f.has_y || f.has_z { return true; }
    let sort_m = selector_effective_sort(f);
    return sort_m == SELECTOR_SORT_NEAREST || sort_m == SELECTOR_SORT_FURTHEST;
}

fn player_matches_filter(p: player::Player&, f: SelectorFilter&, ox: f64, oy: f64, oz: f64) -> bool {
    if !p.online { return false; }
    // Vanilla Java 26.3: @p, @r, @e, @n require living targets; @a and @s include dead online players.
    if !p.alive && (f.kind == 'p' || f.kind == 'r' || f.kind == 'e' || f.kind == 'n') { return false; }
    if f.has_type {
        let is_player = eq_ci(f.entity_type, "player");
        if f.type_neg {
            if is_player { return false; }
        } else {
            if !is_player { return false; }
        }
        for nt in f.extra_neg_types {
            if eq_ci(nt, "player") { return false; }
        }
    }
    if f.has_name {
        let matched = eq_ci(p.username, f.name);
        if f.name_neg {
            if matched { return false; }
        } else {
            if !matched { return false; }
        }
        for nn in f.extra_neg_names {
            if eq_ci(p.username, nn) { return false; }
        }
    }
    if f.has_gamemode {
        let matched = p.gamemode == f.gamemode;
        if f.gamemode_neg {
            if matched { return false; }
        } else {
            if !matched { return false; }
        }
        for ng in f.extra_neg_gamemodes {
            if p.gamemode == ng { return false; }
        }
    }
    if !entity_matches_tags_and_team(p.username, f) { return false; }
    if f.has_level_min && p.xp_state.level < f.level_min { return false; }
    if f.has_level_max && p.xp_state.level > f.level_max { return false; }
    if !pos_in_selector_box(p.x, p.y, p.z, ox, oy, oz, f) { return false; }
    if !rot_matches_filter(p.yaw, p.pitch, f) { return false; }
    if f.has_dist_min || f.has_dist_max {
        let d, ok_d = sel_euclid_dist(p.x, p.y, p.z, ox, oy, oz);
        if !ok_d { return false; }
        if f.has_dist_min && !(d >= f.dist_min) { return false; }
        if f.has_dist_max && !(d <= f.dist_max) { return false; }
    }
    return true;
}

// Overflow-safe 3D Euclidean distance; returns (dist, true) for finite inputs or (0.0, false) on NaN/Inf.
fn sel_euclid_dist(ax: f64, ay: f64, az: f64, bx: f64, by: f64, bz: f64) -> f64, bool {
    if !is_finite(ax) || !is_finite(ay) || !is_finite(az)
        || !is_finite(bx) || !is_finite(by) || !is_finite(bz) {
        return 0.0, false;
    }
    let dx = abs(ax - bx);
    let dy = abs(ay - by);
    let dz = abs(az - bz);
    var m = dx;
    if dy > m { m = dy; }
    if dz > m { m = dz; }
    if !is_finite(m) {
        let hdx = abs(ax * 0.5 - bx * 0.5);
        let hdy = abs(ay * 0.5 - by * 0.5);
        let hdz = abs(az * 0.5 - bz * 0.5);
        var hm = hdx;
        if hdy > hm { hm = hdy; }
        if hdz > hm { hm = hdz; }
        if !is_finite(hm) || hm == 0.0 { return 0.0, false; }
        let sx = hdx / hm;
        let sy = hdy / hm;
        let sz = hdz / hm;
        return (hm * sqrt(sx * sx + sy * sy + sz * sz)) * 2.0, true;
    }
    if m == 0.0 { return 0.0, true; }
    let sx = dx / m;
    let sy = dy / m;
    let sz = dz / m;
    return m * sqrt(sx * sx + sy * sy + sz * sz), true;
}

fn sel_dist_comes_before(
    cand_d:      f64,
    cand_ok:     bool,
    existing_d:  f64,
    existing_ok: bool,
    furthest:    bool,
) -> bool {
    if !cand_ok { return false; }
    if !existing_ok { return true; }
    return if furthest { cand_d > existing_d } else { cand_d < existing_d };
}

fn dist_comes_before(cand_d: f64, existing_d: f64, furthest: bool) -> bool {
    if !is_finite(cand_d) { return false; }
    if !is_finite(existing_d) { return true; }
    return if furthest { cand_d > existing_d } else { cand_d < existing_d };
}

fn player_matches_filter_dim(
    p:        player::Player&,
    f:        SelectorFilter&,
    ox:       f64,
    oy:       f64,
    oz:       f64,
    exec_dim: i32,
) -> bool {
    if selector_is_world_limited(f) && p.dim != exec_dim { return false; }
    return player_matches_filter(p, f, ox, oy, oz);
}

var g_selector_rng_state: u64 = 0x9E3779B97F4A7C15;

fn selector_next_u64(sender: const u8[:]) -> u64 {
    var x = g_selector_rng_state + 0x9E3779B97F4A7C15;
    for i in sender.len {
        x = (x ^ sender[i]) * 1099511628211;
    }
    x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9;
    x = (x ^ (x >> 27)) * 0x94D049BB133111EB;
    x = x ^ (x >> 31);
    g_selector_rng_state = x;
    return x;
}

fn deterministic_pick_index(sender: const u8[:], count: i64) -> i64 {
    if count <= 1 { return 0; }
    return (selector_next_u64(sender) % (count as u64)) as i64;
}

// Resolve a selector (@p, @a, @r, @s, @e, @n with optional args) or username using explicit origin & dimension.
fn resolve_targets_at_dim(
    pmgr:     player::Manager&,
    sender:   const u8[:],
    token:    const u8[:],
    base_x:   f64,
    base_y:   f64,
    base_z:   f64,
    exec_dim: i32,
) -> TargetList, bool {
    var out = TargetList {};
    if token.len == 0 { return out, false; }

    if token[0] != '@' {
        let idx = find_player_ci(pmgr, token);
        if idx >= 0 { out.indices.push(idx); }
        return out, true;
    }

    let f, ok = parse_selector(token);
    if !ok { return out, false; }

    var ox = base_x;
    var oy = base_y;
    var oz = base_z;
    if f.has_x { ox = f.ox; }
    if f.has_y { oy = f.oy; }
    if f.has_z { oz = f.oz; }

    if f.kind == 's' {
        if f.has_limit && f.limit <= 0 { return out, true; }
        let sidx = find_player_ci(pmgr, sender);
        if sidx >= 0 && player_matches_filter_dim(pmgr.players[sidx], f, ox, oy, oz, exec_dim) {
            out.indices.push(sidx);
        }
        return out, true;
    }

    // Determine effective sort mode & collect sorted top-64 (or reservoir-sampled 64 for random) before capping.
    let sort_m = selector_effective_sort(f);
    let is_dist_sort = sort_m == SELECTOR_SORT_NEAREST || sort_m == SELECTOR_SORT_FURTHEST;
    let furthest = sort_m == SELECTOR_SORT_FURTHEST;

    var cand_idx:      i64[..64]  = [];
    var cand_dist:     f64[..64]  = [];
    var cand_dist_ok:  bool[..64] = [];
    var total_matches: i64        = 0;
    for i in pmgr.players.len {
        if !player_matches_filter_dim(pmgr.players[i], f, ox, oy, oz, exec_dim) { continue; }
        total_matches++;
        if is_dist_sort {
            let d, ok_d = sel_euclid_dist(
                pmgr.players[i].x,
                pmgr.players[i].y,
                pmgr.players[i].z,
                ox,
                oy,
                oz,
            );
            if cand_idx.len < 64 {
                var pos = cand_idx.len;
                cand_idx.push(i);
                cand_dist.push(d);
                cand_dist_ok.push(ok_d);
                while pos > 0
                    && sel_dist_comes_before(d, ok_d, cand_dist[pos - 1], cand_dist_ok[pos - 1], furthest) {
                    cand_idx[pos] = cand_idx[pos - 1];
                    cand_dist[pos] = cand_dist[pos - 1];
                    cand_dist_ok[pos] = cand_dist_ok[pos - 1];
                    pos--;
                }
                cand_idx[pos] = i;
                cand_dist[pos] = d;
                cand_dist_ok[pos] = ok_d;
            } else if sel_dist_comes_before(d, ok_d, cand_dist[63], cand_dist_ok[63], furthest) {
                var pos: i64 = 63;
                while pos > 0
                    && sel_dist_comes_before(d, ok_d, cand_dist[pos - 1], cand_dist_ok[pos - 1], furthest) {
                    cand_idx[pos] = cand_idx[pos - 1];
                    cand_dist[pos] = cand_dist[pos - 1];
                    cand_dist_ok[pos] = cand_dist_ok[pos - 1];
                    pos--;
                }
                cand_idx[pos] = i;
                cand_dist[pos] = d;
                cand_dist_ok[pos] = ok_d;
            }
        } else if sort_m == SELECTOR_SORT_RANDOM {
            if cand_idx.len < 64 {
                cand_idx.push(i);
            } else {
                let r = (selector_next_u64(sender) % (total_matches as u64)) as i64;
                if r < 64 {
                    cand_idx[r] = i;
                }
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
            let pick = si + ((selector_next_u64(sender) % (rem as u64)) as i64);
            if pick != si && pick < cand_idx.len {
                let tmp = cand_idx[si];
                cand_idx[si] = cand_idx[pick];
                cand_idx[pick] = tmp;
            }
            si++;
        }
    }

    var max_out = cand_idx.len;
    if f.has_limit {
        if f.limit <= 0 {
            max_out = 0;
        } else if f.limit < max_out {
            max_out = f.limit;
        }
    } else if f.kind == 'p' || f.kind == 'r' || f.kind == 'n' {
        if max_out > 1 { max_out = 1; }
    }
    if max_out > 64 { max_out = 64; }

    for i in max_out {
        out.indices.push(cand_idx[i]);
    }
    return out, true;
}

// Resolve a selector (@p, @a, @r, @s, @e, @n with optional args) or username using explicit origin.
fn resolve_targets_at(
    pmgr:   player::Manager&,
    sender: const u8[:],
    token:  const u8[:],
    base_x: f64,
    base_y: f64,
    base_z: f64,
) -> TargetList, bool {
    let sdim = sender_dim(pmgr, sender);
    return resolve_targets_at_dim(pmgr, sender, token, base_x, base_y, base_z, sdim);
}

// Resolve a selector (@p, @a, @r, @s, @e, @n with optional args) or username into 0..N player indices.
// Returns (TargetList, selector_valid). selector_valid is false only on malformed @selector syntax.
fn resolve_targets(pmgr: player::Manager&, sender: const u8[:], token: const u8[:]) -> TargetList, bool {
    let sx, sy, sz = sender_pos(pmgr, sender);
    let sdim = sender_dim(pmgr, sender);
    return resolve_targets_at_dim(pmgr, sender, token, sx, sy, sz, sdim);
}
