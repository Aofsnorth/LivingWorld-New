// RBAC Permission evaluation engine, group inheritance, and user management.
//
// Public invariants:
// - Deterministic evaluation: all group/user keys are trimmed and ASCII-lowercased (`make_name32`, capped at 32 B).
// - Enforces fixed inline caps (`MAX_GROUP_PARENTS = 16`, `MAX_GROUP_PERMS = 64`, `MAX_USER_GROUPS = 16`, `MAX_USER_PERMS = 64`)
//   and cycle-safe multi-parent DAG traversal with weight-first precedence.
namespace permission;

import std;
import gameplay.permission.types;

const MAX_PERMISSION_GROUPS: i64 = 128;  // Matches 128-entry BFS queue/visited cap in allowed_with_level.
const MAX_PERMISSION_USERS:  i64 = 4096; // High-water cap preventing unbounded username churn in soak runs.

fn init_defaults(eng: Engine&) {
    eng.groups.clear();
    eng.users.clear();

    eng.groups.push(make_default_group());

    var g_vip = Group { name: "vip", weight: 10, prefix: "[VIP] ", parents: [], permissions: [] };
    g_vip.parents.push(make_name32("default"));
    g_vip.permissions.push(make_rule("livingworld.command.tp", true));
    g_vip.permissions.push(make_rule("livingworld.command.home", true));
    eng.groups.push(g_vip);

    var g_mod = Group { name: "moderator", weight: 50, prefix: "[Mod] ", parents: [], permissions: [] };
    g_mod.parents.push(make_name32("vip"));
    g_mod.permissions.push(make_rule("livingworld.command.kick", true));
    g_mod.permissions.push(make_rule("livingworld.command.ban", true));
    g_mod.permissions.push(make_rule("livingworld.command.gamemode", true));
    g_mod.permissions.push(make_rule("livingworld.command.time", true));
    g_mod.permissions.push(make_rule("livingworld.command.weather", true));
    eng.groups.push(g_mod);

    var g_adm = Group { name: "admin", weight: 100, prefix: "[Admin] ", parents: [], permissions: [] };
    g_adm.parents.push(make_name32("moderator"));
    g_adm.permissions.push(make_rule("*", true));
    eng.groups.push(g_adm);
}

fn find_group_index(eng: Engine&, name: const u8[:]) -> i64 {
    let key = make_name32(name);
    if key.len == 0 { return -1; }
    for i in eng.groups.len {
        if eng.groups[i].name == key { return i; }
    }
    return -1;
}

fn find_user_index(eng: Engine&, username: const u8[:]) -> i64 {
    let key = make_name32(username);
    if key.len == 0 { return -1; }
    for i in eng.users.len {
        if eng.users[i].username == key { return i; }
    }
    return -1;
}

fn ensure_group(eng: Engine&, name: const u8[:], weight: i32, prefix: const u8[:]) -> i64 {
    let key = make_name32(name);
    if key.len == 0 { return -1; }
    let idx = find_group_index(eng, key);
    if idx >= 0 {
        eng.groups[idx].weight = weight;
        copy_raw32(eng.groups[idx].prefix, prefix);
        return idx;
    }
    if eng.groups.len >= MAX_PERMISSION_GROUPS { return -1; }
    var g = Group { name: key, weight: weight, prefix: "", parents: [], permissions: [] };
    copy_raw32(g.prefix, prefix);
    eng.groups.push(g);
    return eng.groups.len - 1;
}

fn add_group_parent(eng: Engine&, group_name: const u8[:], parent_name: const u8[:]) {
    let gidx = find_group_index(eng, group_name);
    let pkey = make_name32(parent_name);
    if gidx < 0 || pkey.len == 0 || eng.groups[gidx].name == pkey { return; }
    for p in eng.groups[gidx].parents {
        if p == pkey { return; }
    }
    if eng.groups[gidx].parents.len < MAX_GROUP_PARENTS {
        eng.groups[gidx].parents.push(pkey);
    }
}

fn set_group_permission(eng: Engine&, group_name: const u8[:], node: const u8[:], allow: bool) {
    let gidx = find_group_index(eng, group_name);
    let rule = make_rule(node, allow);
    if gidx < 0 || rule.node.len == 0 { return; }
    for &r in eng.groups[gidx].permissions {
        if r.node == rule.node {
            r.allow = allow;
            return;
        }
    }
    if eng.groups[gidx].permissions.len < MAX_GROUP_PERMS {
        eng.groups[gidx].permissions.push(rule);
    }
}

fn is_default_user_record(u: const UserRecord&) -> bool {
    return !u.is_op
        && u.op_level == OP_LEVEL_NONE
        && !u.bypasses_player_limit
        && u.groups.len == 0
        && u.permissions.len == 0;
}

fn ensure_user(eng: Engine&, username: const u8[:]) -> i64 {
    let key = make_name32(username);
    if key.len == 0 { return -1; }
    let idx = find_user_index(eng, key);
    if idx >= 0 { return idx; }
    var u = UserRecord { username: key, is_op: false, op_level: OP_LEVEL_NONE, bypasses_player_limit: false, groups: [], permissions: [] };
    if eng.users.len >= MAX_PERMISSION_USERS {
        for i in eng.users.len {
            if is_default_user_record(eng.users[i]) {
                eng.users[i] = u;
                return i;
            }
        }
        return -1;
    }
    eng.users.push(u);
    return eng.users.len - 1;
}

fn clamp_op_level(level: u8) -> u8 {
    return if level > OP_LEVEL_OWNER { OP_LEVEL_OWNER } else { level };
}

fn set_op(eng: Engine&, username: const u8[:], is_op_flag: bool) {
    let idx = if is_op_flag { ensure_user(eng, username) } else { find_user_index(eng, username) };
    if idx < 0 { return; }
    eng.users[idx].is_op = is_op_flag;
    eng.users[idx].op_level = if is_op_flag { OP_LEVEL_OWNER } else { OP_LEVEL_NONE };
    if !is_op_flag {
        eng.users[idx].bypasses_player_limit = false;
    }
}

fn set_op_level(eng: Engine&, username: const u8[:], level: u8) {
    let clamped = clamp_op_level(level);
    let idx = if clamped > OP_LEVEL_NONE { ensure_user(eng, username) } else { find_user_index(eng, username) };
    if idx < 0 { return; }
    eng.users[idx].op_level = clamped;
    eng.users[idx].is_op = clamped > OP_LEVEL_NONE;
    if clamped == OP_LEVEL_NONE {
        eng.users[idx].bypasses_player_limit = false;
    }
}

fn has_any_op(eng: Engine&) -> bool {
    for u in eng.users {
        if u.op_level > OP_LEVEL_NONE || u.is_op { return true; }
    }
    return false;
}

fn op_level_of(eng: Engine&, username: const u8[:]) -> u8 {
    let idx = find_user_index(eng, username);
    if idx < 0 { return OP_LEVEL_NONE; }
    if eng.users[idx].op_level > OP_LEVEL_NONE { return clamp_op_level(eng.users[idx].op_level); }
    if eng.users[idx].is_op { return OP_LEVEL_OWNER; }
    return OP_LEVEL_NONE;
}

fn is_op(eng: Engine&, username: const u8[:]) -> bool {
    return op_level_of(eng, username) > OP_LEVEL_NONE;
}

fn meets_op_level(eng: Engine&, username: const u8[:], required_level: u8, is_console: bool) -> bool {
    if is_console || required_level == OP_LEVEL_NONE { return true; }
    return op_level_of(eng, username) >= clamp_op_level(required_level);
}

fn can_bypass_spawn_protection(eng: Engine&, username: const u8[:]) -> bool {
    return op_level_of(eng, username) >= OP_LEVEL_BYPASS;
}

// Vanilla Java 26.3 DedicatedServer.isUnderSpawnProtection semantics (Overworld):
// disabled if radius <= 0, no operators exist, or player has op_level >= 1;
// otherwise Chebyshev distance max(|x - spawn_x|, |z - spawn_z|) <= radius.
fn is_protected_spawn_block(
    eng:      Engine&,
    username: const u8[:],
    block_x:  i32,
    block_z:  i32,
    spawn_x:  i32,
    spawn_z:  i32,
    radius:   i32,
) -> bool {
    if radius <= 0 { return false; }
    if !has_any_op(eng) { return false; }
    if can_bypass_spawn_protection(eng, username) { return false; }
    let bx64: i64 = block_x;
    let sx64: i64 = spawn_x;
    let bz64: i64 = block_z;
    let sz64: i64 = spawn_z;
    let dx = if bx64 >= sx64 { bx64 - sx64 } else { sx64 - bx64 };
    let dz = if bz64 >= sz64 { bz64 - sz64 } else { sz64 - bz64 };
    let dist = if dx > dz { dx } else { dz };
    let rad64: i64 = radius;
    return dist <= rad64;
}

// Dimension-aware variant matching DedicatedServer.isUnderSpawnProtection (Overworld dim == 0 only).
fn is_protected_spawn_block_in_dim(
    eng:      Engine&,
    username: const u8[:],
    dim:      i32,
    block_x:  i32,
    block_z:  i32,
    spawn_x:  i32,
    spawn_z:  i32,
    radius:   i32,
) -> bool {
    if dim != 0 { return false; }
    return is_protected_spawn_block(eng, username, block_x, block_z, spawn_x, spawn_z, radius);
}

fn set_bypasses_player_limit(eng: Engine&, username: const u8[:], bypass: bool) {
    let idx = if bypass { ensure_user(eng, username) } else { find_user_index(eng, username) };
    if idx < 0 { return; }
    eng.users[idx].bypasses_player_limit = bypass;
}

fn bypasses_player_limit(eng: Engine&, username: const u8[:]) -> bool {
    let idx = find_user_index(eng, username);
    if idx < 0 { return false; }
    return eng.users[idx].bypasses_player_limit;
}

fn can_join_when_full(eng: Engine&, username: const u8[:], online_players: i32, max_players: i32) -> bool {
    if online_players < max_players { return true; }
    return bypasses_player_limit(eng, username);
}

fn add_user_group(eng: Engine&, username: const u8[:], group_name: const u8[:]) {
    let idx = ensure_user(eng, username);
    let gkey = make_name32(group_name);
    if idx < 0 || gkey.len == 0 { return; }
    for g in eng.users[idx].groups {
        if g == gkey { return; }
    }
    if eng.users[idx].groups.len < MAX_USER_GROUPS {
        eng.users[idx].groups.push(gkey);
    }
}

fn set_user_permission(eng: Engine&, username: const u8[:], node: const u8[:], allow: bool) {
    let idx = ensure_user(eng, username);
    let rule = make_rule(node, allow);
    if idx < 0 || rule.node.len == 0 { return; }
    for &r in eng.users[idx].permissions {
        if r.node == rule.node {
            r.allow = allow;
            return;
        }
    }
    if eng.users[idx].permissions.len < MAX_USER_PERMS {
        eng.users[idx].permissions.push(rule);
    }
}

fn unset_user_permission(eng: Engine&, username: const u8[:], node: const u8[:]) -> bool {
    let idx = find_user_index(eng, username);
    var norm: u8[..64] = "";
    copy_norm64(norm, node);
    if idx < 0 || norm.len == 0 { return false; }
    for i in eng.users[idx].permissions.len {
        if eng.users[idx].permissions[i].node == norm {
            let last = eng.users[idx].permissions.len - 1;
            if i != last {
                eng.users[idx].permissions[i] = eng.users[idx].permissions[last];
            }
            let _ = eng.users[idx].permissions.pop();
            return true;
        }
    }
    return false;
}

// Match specificity matching Go permission.go:
// -1 = no match, 1 = "*", 100 + prefix.len = "prefix.*" (matches both "prefix" and "prefix.*"),
// 1000 + node.len = exact match.
fn eq_ignore_ascii_span(a: const u8[:], a0: i64, b: const u8[:], b0: i64, n: i64) -> bool {
    for i in n {
        if ascii_lower(a[a0 + i]) != ascii_lower(b[b0 + i]) {
            return false;
        }
    }
    return true;
}

fn match_specificity(pattern: const u8[:], node: const u8[:]) -> i32 {
    let ps, pe = trim_bounds(pattern);
    let ns, ne = trim_bounds(node);
    let plen = pe - ps;
    let nlen = ne - ns;
    if plen == 0 || nlen == 0 { return -1; }
    if plen == 1 && pattern[ps] == '*' { return 1; }
    if plen == nlen && eq_ignore_ascii_span(pattern, ps, node, ns, plen) {
        let cap = if plen > 1000000 { 1000000 } else { plen as i32 };
        return 1000 + cap;
    }
    if plen >= 3 && pattern[pe - 1] == '*' && pattern[pe - 2] == '.' {
        let pref_len = plen - 2;
        if pref_len > 0 {
            let cap = if pref_len > 1000000 { 1000000 } else { pref_len as i32 };
            if nlen == pref_len && eq_ignore_ascii_span(pattern, ps, node, ns, pref_len) {
                return 100 + cap;
            }
            if nlen > pref_len && node[ns + pref_len] == '.'
                && eq_ignore_ascii_span(pattern, ps, node, ns, pref_len) {
                return 100 + cap;
            }
        }
    }
    return -1;
}

fn bfs_enqueue_unique(queue: i64[..128]&, visited: i64[..128]&, idx: i64) {
    if idx < 0 || queue.len >= 128 || visited.len >= 128 { return; }
    for v in visited {
        if v == idx { return; }
    }
    visited.push(idx);
    queue.push(idx);
}

// Evaluate user-direct permissions (specificity-first, negation wins ties).
fn match_best_in_rules(rules: const PermRule[:], target_node: const u8[:]) -> bool, bool {
    var best_spec: i32 = -1;
    var best_allow = false;
    var matched = false;
    for r in rules {
        let spec = match_specificity(r.node, target_node);
        if spec < 0 { continue; }
        if !matched || spec > best_spec || (spec == best_spec && !r.allow && best_allow) {
            matched = true;
            best_spec = spec;
            best_allow = r.allow;
        }
    }
    return best_allow, matched;
}

// Full Go-parity + Vanilla 26.3 Op-Level (0..4) RBAC evaluation:
// 1) operator_override => true
// 2) op_level >= required_op_level (when required_op_level > 0) => true
// 3) direct user permissions short-circuit group inheritance
// 4) group DAG traversal (default + user groups): weight > best_weight FIRST,
//    then specificity > best_spec, then negation (!allow && best_allow).
fn allowed_with_level(
    eng:               Engine&,
    username:          const u8[:],
    node:              const u8[:],
    required_op_level: u8,
    operator_override: bool,
    default_allowed:   bool,
) -> bool {
    if operator_override { return true; }

    let ns, ne = trim_bounds(node);
    if ns == ne { return default_allowed; }
    let target_node = node[ns..ne];

    let uidx = find_user_index(eng, username);
    if uidx >= 0 {
        let lvl = op_level_of(eng, username);
        if required_op_level > OP_LEVEL_NONE && lvl >= clamp_op_level(required_op_level) {
            return true;
        }
        let dec, matched = match_best_in_rules(eng.users[uidx].permissions, target_node);
        if matched { return dec; }
    }

    var best_matched = false;
    var best_allow = default_allowed;
    var best_weight: i32 = -1073741824;
    var best_spec:   i32 = -1;

    // BFS over group DAG starting from "default" + user's assigned groups.
    var queue:   i64[..128] = [];
    var visited: i64[..128] = [];

    bfs_enqueue_unique(queue, visited, find_group_index(eng, "default"));
    if uidx >= 0 {
        for gname in eng.users[uidx].groups {
            bfs_enqueue_unique(queue, visited, find_group_index(eng, gname));
        }
    }

    var head: i64 = 0;
    while head < queue.len {
        let gidx = queue[head];
        head++;

        let gw = eng.groups[gidx].weight;
        for r in eng.groups[gidx].permissions {
            let spec = match_specificity(r.node, target_node);
            if spec < 0 { continue; }
            if !best_matched
                || gw > best_weight
                || (gw == best_weight && spec > best_spec)
                || (gw == best_weight && spec == best_spec && !r.allow && best_allow) {
                best_matched = true;
                best_weight = gw;
                best_spec = spec;
                best_allow = r.allow;
            }
        }

        for pname in eng.groups[gidx].parents {
            bfs_enqueue_unique(queue, visited, find_group_index(eng, pname));
        }
    }

    return if best_matched { best_allow } else { default_allowed };
}

fn allowed(
    eng:               Engine&,
    username:          const u8[:],
    node:              const u8[:],
    operator_override: bool,
    default_allowed:   bool,
) -> bool {
    return allowed_with_level(eng, username, node, OP_LEVEL_OWNER, operator_override, default_allowed);
}

fn has_permission(eng: Engine&, username: const u8[:], node: const u8[:]) -> bool {
    return allowed(eng, username, node, false, false);
}

// Resolve highest-weight non-empty chat prefix across user's group DAG and "default".
// On equal weight, child groups take precedence over parent groups (and user groups over "default"),
// matching Go permission.go's post-order DFS semantics.
fn prefix_for(eng: Engine&, username: const u8[:]) -> u8[..32] {
    var best_prefix: u8[..32] = "";
    var best_weight: i32      = -1073741824;
    var has_prefix = false;

    var queue:   i64[..128] = [];
    var visited: i64[..128] = [];

    let uidx = find_user_index(eng, username);
    if uidx >= 0 {
        for gname in eng.users[uidx].groups {
            bfs_enqueue_unique(queue, visited, find_group_index(eng, gname));
        }
    }
    bfs_enqueue_unique(queue, visited, find_group_index(eng, "default"));

    var head: i64 = 0;
    while head < queue.len {
        let gidx = queue[head];
        head++;

        if eng.groups[gidx].prefix.len > 0 && (!has_prefix || eng.groups[gidx].weight > best_weight) {
            has_prefix = true;
            best_weight = eng.groups[gidx].weight;
            copy_raw32(best_prefix, eng.groups[gidx].prefix);
        }

        for pname in eng.groups[gidx].parents {
            bfs_enqueue_unique(queue, visited, find_group_index(eng, pname));
        }
    }

    return best_prefix;
}

fn prefix(eng: Engine&, username: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    let p = prefix_for(eng, username);
    out.append(p);
    return out.len > 0;
}

// Serialize Engine state to formatted permissions.json document.
