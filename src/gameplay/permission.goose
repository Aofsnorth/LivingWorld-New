// Hierarchical weighted RBAC permission engine with DAG parent inheritance,
// cycle protection, exact/prefix/global wildcard matching, and explicit negation.
namespace permission;

import std;

struct PermRule {
    node:  u8[..64],
    allow: bool,
}

struct Group {
    name:        u8[..32],
    weight:      i32,
    prefix:      u8[..32],
    parents:     u8[..32][..8],
    permissions: PermRule[..32],
}

struct UserRecord {
    username:    u8[..32],
    is_op:       bool = false,
    groups:      u8[..32][..8],
    permissions: PermRule[..32],
}

root struct Engine {
    groups: Group[>..]      = [],
    users:  UserRecord[>..] = [],
}

fn copy32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn copy64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn make_rule(node: const u8[:], allow: bool) -> PermRule {
    var r = PermRule { node: "", allow: allow };
    copy64(r.node, node);
    return r;
}

fn make_name32(s: const u8[:]) -> u8[..32] {
    var out: u8[..32] = "";
    copy32(out, s);
    return out;
}

fn init_defaults(eng: Engine&) {
    var g_def = Group { name: "default", weight: 0, prefix: "", parents: [], permissions: [] };
    g_def.permissions.push(make_rule("livingworld.command.help", true));
    g_def.permissions.push(make_rule("livingworld.command.list", true));
    g_def.permissions.push(make_rule("livingworld.command.spawn", true));
    g_def.permissions.push(make_rule("livingworld.command.msg", true));
    eng.groups.push(g_def);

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
    for i in eng.groups.len {
        if eng.groups[i].name == name { return i; }
    }
    return -1;
}

fn find_user_index(eng: Engine&, username: const u8[:]) -> i64 {
    for i in eng.users.len {
        if eng.users[i].username == username { return i; }
    }
    return -1;
}

fn ensure_user(eng: Engine&, username: const u8[:]) -> i64 {
    let idx = find_user_index(eng, username);
    if idx >= 0 { return idx; }
    var u = UserRecord { username: "", is_op: false, groups: [], permissions: [] };
    copy32(u.username, username);
    u.groups.push(make_name32("default"));
    eng.users.push(u);
    return eng.users.len - 1;
}

fn set_op(eng: Engine&, username: const u8[:], is_op: bool) {
    let idx = ensure_user(eng, username);
    eng.users[idx].is_op = is_op;
}

fn add_user_group(eng: Engine&, username: const u8[:], group_name: const u8[:]) {
    let idx = ensure_user(eng, username);
    for g in eng.users[idx].groups {
        if g == group_name { return; }
    }
    if eng.users[idx].groups.len < 8 {
        eng.users[idx].groups.push(make_name32(group_name));
    }
}

fn set_user_permission(eng: Engine&, username: const u8[:], node: const u8[:], allow: bool) {
    let idx = ensure_user(eng, username);
    for &r in eng.users[idx].permissions {
        if r.node == node {
            r.allow = allow;
            return;
        }
    }
    if eng.users[idx].permissions.len < 32 {
        eng.users[idx].permissions.push(make_rule(node, allow));
    }
}

// Match specificity: -1 = no match, 0 = "*", >0 = prefix length, 10000 = exact match.
fn match_specificity(pattern: const u8[:], node: const u8[:]) -> i32 {
    if pattern == node { return 10000; }
    if pattern == "*" { return 0; }
    if pattern.len >= 2 && pattern[pattern.len - 1] == '*' && pattern[pattern.len - 2] == '.' {
        let prefix = pattern[..pattern.len - 1];
        if node.len >= prefix.len && node[..prefix.len] == prefix {
            return prefix.len as i32;
        }
    }
    return -1;
}

fn eval_rules(rules: const PermRule[:], node: const u8[:], weight: i32, best_spec: i32&, best_weight: i32&, best_allow: bool&, found: bool&) {
    for r in rules {
        let spec = match_specificity(r.node, node);
        if spec < 0 { continue; }
        if !found || spec > best_spec || (spec == best_spec && weight > best_weight) || (spec == best_spec && weight == best_weight && !r.allow) {
            found = true;
            best_spec = spec;
            best_weight = weight;
            best_allow = r.allow;
        }
    }
}

fn has_permission(eng: Engine&, username: const u8[:], node: const u8[:]) -> bool {
    let uidx = find_user_index(eng, username);
    if uidx >= 0 && eng.users[uidx].is_op { return true; }

    var best_spec:   i32 = -1;
    var best_weight: i32 = -1000000;
    var best_allow = false;
    var found = false;

    // 1. Direct user permissions have highest weight (1_000_000)
    if uidx >= 0 {
        eval_rules(eng.users[uidx].permissions, node, 1000000, best_spec, best_weight, best_allow, found);
    }

    // 2. BFS over group DAG with visited set for cycle protection
    var queue:   i64[..64] = [];
    var visited: i64[..64] = [];
    if uidx >= 0 {
        for gname in eng.users[uidx].groups {
            let gidx = find_group_index(eng, gname);
            if gidx >= 0 && queue.len < 64 { queue.push(gidx); }
        }
    } else {
        let def_idx = find_group_index(eng, "default");
        if def_idx >= 0 { queue.push(def_idx); }
    }

    var head: i64 = 0;
    while head < queue.len {
        let gidx = queue[head];
        head++;
        var seen = false;
        for v in visited {
            if v == gidx {
                seen = true;
                break;
            }
        }
        if seen { continue; }
        if visited.len < 64 { visited.push(gidx); }

        eval_rules(eng.groups[gidx].permissions, node, eng.groups[gidx].weight, best_spec, best_weight, best_allow, found);
        for pname in eng.groups[gidx].parents {
            let pidx = find_group_index(eng, pname);
            if pidx >= 0 && queue.len < 64 { queue.push(pidx); }
        }
    }

    return found && best_allow;
}
