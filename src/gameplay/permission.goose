// Hierarchical weighted RBAC permission engine with multi-parent DAG inheritance,
// cycle protection, case-insensitive keys, exact/prefix/global wildcard matching,
// weight-first precedence with user-level short-circuit, chat prefixes, and JSON persistence.
namespace permission;

import std;
import os;
import json;

const DOCUMENT_VERSION:  i32 = 1;
const MAX_GROUP_PARENTS: i64 = 16;
const MAX_GROUP_PERMS:   i64 = 64;
const MAX_USER_GROUPS:   i64 = 16;
const MAX_USER_PERMS:    i64 = 64;

struct PermRule {
    node:  u8[..64],
    allow: bool,
}

struct Group {
    name:        u8[..32],
    weight:      i32,
    prefix:      u8[..32],
    parents:     u8[..32][..16],
    permissions: PermRule[..64],
}

struct UserRecord {
    username:    u8[..32],
    is_op:       bool = false,
    groups:      u8[..32][..16],
    permissions: PermRule[..64],
}

root struct Engine {
    groups: Group[>..]      = [],
    users:  UserRecord[>..] = [],
}

fn is_ws(c: u8) -> bool {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

fn ascii_lower(c: u8) -> u8 {
    return if c >= 'A' && c <= 'Z' { c + 32 } else { c };
}

fn trim_bounds(src: const u8[:]) -> i64, i64 {
    var start: i64 = 0;
    while start < src.len && is_ws(src[start]) { start++; }
    var end = src.len;
    while end > start && is_ws(src[end - 1]) { end--; }
    return start, end;
}

fn copy_raw32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn copy_norm32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let start, end = trim_bounds(src);
    var i = start;
    while i < end && dst.len < 32 {
        dst.push(ascii_lower(src[i]));
        i++;
    }
}

fn copy_norm64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let start, end = trim_bounds(src);
    var i = start;
    while i < end && dst.len < 64 {
        dst.push(ascii_lower(src[i]));
        i++;
    }
}

fn make_name32(s: const u8[:]) -> u8[..32] {
    var out: u8[..32] = "";
    copy_norm32(out, s);
    return out;
}

fn make_rule(node: const u8[:], allow: bool) -> PermRule {
    var r = PermRule { node: "", allow: allow };
    copy_norm64(r.node, node);
    return r;
}

fn make_default_group() -> Group {
    var g_def = Group { name: "default", weight: 0, prefix: "", parents: [], permissions: [] };
    g_def.permissions.push(make_rule("livingworld.command.help", true));
    g_def.permissions.push(make_rule("livingworld.command.list", true));
    g_def.permissions.push(make_rule("livingworld.command.spawn", true));
    g_def.permissions.push(make_rule("livingworld.command.msg", true));
    return g_def;
}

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
    var g = Group { name: key, weight: weight, prefix: "", parents: [], permissions: [] };
    copy_raw32(g.prefix, prefix);
    eng.groups.push(g);
    return eng.groups.len - 1;
}

fn add_group_parent(eng: Engine&, group_name: const u8[:], parent_name: const u8[:]) {
    let gidx = find_group_index(eng, group_name);
    let pkey = make_name32(parent_name);
    if gidx < 0 || pkey.len == 0 { return; }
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

fn ensure_user(eng: Engine&, username: const u8[:]) -> i64 {
    let key = make_name32(username);
    if key.len == 0 { return -1; }
    let idx = find_user_index(eng, key);
    if idx >= 0 { return idx; }
    var u = UserRecord { username: key, is_op: false, groups: [], permissions: [] };
    eng.users.push(u);
    return eng.users.len - 1;
}

fn set_op(eng: Engine&, username: const u8[:], is_op_flag: bool) {
    let idx = ensure_user(eng, username);
    if idx < 0 { return; }
    eng.users[idx].is_op = is_op_flag;
}

fn is_op(eng: Engine&, username: const u8[:]) -> bool {
    let idx = find_user_index(eng, username);
    return idx >= 0 && eng.users[idx].is_op;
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

// Match specificity matching Go permission.go:
// -1 = no match, 1 = "*", 100 + prefix.len = "prefix.*" (matches both "prefix" and "prefix.*"),
// 1000 + node.len = exact match.
fn match_specificity(pattern: const u8[:], node: const u8[:]) -> i32 {
    var p: u8[..64] = "";
    copy_norm64(p, pattern);
    var n: u8[..64] = "";
    copy_norm64(n, node);
    if p.len == 0 || n.len == 0 { return -1; }
    if p == "*" { return 1; }
    if p == n { return 1000 + (p.len as i32); }
    if p.len >= 3 && p[p.len - 1] == '*' && p[p.len - 2] == '.' {
        let pref = p[..p.len - 2];
        if pref.len > 0 {
            if n == pref { return 100 + (pref.len as i32); }
            if n.len > pref.len && n[..pref.len] == pref && n[pref.len] == '.' {
                return 100 + (pref.len as i32);
            }
        }
    }
    return -1;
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

// Full Go-parity RBAC evaluation:
// 1) operator_override / user.is_op => true
// 2) direct user permissions short-circuit group inheritance
// 3) group DAG traversal (default + user groups): weight > best_weight FIRST,
//    then specificity > best_spec, then negation (!allow && best_allow).
fn allowed(
    eng:               Engine&,
    username:          const u8[:],
    node:              const u8[:],
    operator_override: bool,
    default_allowed:   bool,
) -> bool {
    if operator_override { return true; }

    var target_node: u8[..64] = "";
    copy_norm64(target_node, node);
    if target_node.len == 0 { return default_allowed; }

    let uidx = find_user_index(eng, username);
    if uidx >= 0 {
        if eng.users[uidx].is_op { return true; }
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

    let def_idx = find_group_index(eng, "default");
    if def_idx >= 0 { queue.push(def_idx); }
    if uidx >= 0 {
        for gname in eng.users[uidx].groups {
            let gidx = find_group_index(eng, gname);
            if gidx >= 0 && queue.len < 128 { queue.push(gidx); }
        }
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
        if visited.len < 128 { visited.push(gidx); }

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
            let pidx = find_group_index(eng, pname);
            if pidx >= 0 && queue.len < 128 { queue.push(pidx); }
        }
    }

    return if best_matched { best_allow } else { default_allowed };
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
            let gidx = find_group_index(eng, gname);
            if gidx >= 0 && queue.len < 128 { queue.push(gidx); }
        }
    }
    let def_idx = find_group_index(eng, "default");
    if def_idx >= 0 && queue.len < 128 { queue.push(def_idx); }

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
        if visited.len < 128 { visited.push(gidx); }

        if eng.groups[gidx].prefix.len > 0 && (!has_prefix || eng.groups[gidx].weight > best_weight) {
            has_prefix = true;
            best_weight = eng.groups[gidx].weight;
            copy_raw32(best_prefix, eng.groups[gidx].prefix);
        }

        for pname in eng.groups[gidx].parents {
            let pidx = find_group_index(eng, pname);
            if pidx >= 0 && queue.len < 128 { queue.push(pidx); }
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
fn encode_json(eng: Engine&, out: u8[>..]&) {
    out.append("{\n  \"version\": ");
    json::format_int(out, DOCUMENT_VERSION);
    out.append(",\n  \"groups\": {");

    for gi in eng.groups.len {
        if gi > 0 { out.push(','); }
        out.append("\n    ");
        json::format_key(out, eng.groups[gi].name);
        out.append(" {\n      \"weight\": ");
        json::format_int(out, eng.groups[gi].weight);
        out.append(",\n      \"prefix\": ");
        json::format_string(out, eng.groups[gi].prefix);
        out.append(",\n      \"parents\": [");
        for pi in eng.groups[gi].parents.len {
            if pi > 0 { out.append(", "); }
            json::format_string(out, eng.groups[gi].parents[pi]);
        }
        out.append("],\n      \"permissions\": {");
        for ri in eng.groups[gi].permissions.len {
            if ri > 0 { out.append(", "); }
            json::format_key(out, eng.groups[gi].permissions[ri].node);
            out.push(' ');
            json::format_bool(out, eng.groups[gi].permissions[ri].allow);
        }
        out.append("}\n    }");
    }

    out.append("\n  },\n  \"users\": {");
    for ui in eng.users.len {
        if ui > 0 { out.push(','); }
        out.append("\n    ");
        json::format_key(out, eng.users[ui].username);
        out.append(" {\n      \"is_op\": ");
        json::format_bool(out, eng.users[ui].is_op);
        out.append(",\n      \"groups\": [");
        for gi in eng.users[ui].groups.len {
            if gi > 0 { out.append(", "); }
            json::format_string(out, eng.users[ui].groups[gi]);
        }
        out.append("],\n      \"permissions\": {");
        for ri in eng.users[ui].permissions.len {
            if ri > 0 { out.append(", "); }
            json::format_key(out, eng.users[ui].permissions[ri].node);
            out.push(' ');
            json::format_bool(out, eng.users[ui].permissions[ri].allow);
        }
        out.append("}\n    }");
    }
    out.append("\n  }\n}\n");
}

// Decode a permissions.json document into eng (replacing current state on success).
fn decode_json(raw: const u8[:], eng: Engine&) -> bool {
    var r = json::reader(raw);
    var scratch: u8[>..] = [];
    var parsed = Engine {};
    var doc_ver: i64 = 0;

    json::each_member(r) { top_key =>
        if top_key == "version" {
            doc_ver = json::read_int(r);
        } else if top_key == "groups" {
            json::each_member(r) { gname =>
                let gkey = make_name32(gname);
                var g = Group { name: gkey, weight: 0, prefix: "", parents: [], permissions: [] };
                json::each_member(r) { field =>
                    if field == "weight" {
                        g.weight = json::read_int(r) as i32;
                    } else if field == "prefix" {
                        let s = json::read_string(r, scratch);
                        copy_raw32(g.prefix, s);
                    } else if field == "parents" {
                        json::each_element(r) {
                            let ps = json::read_string(r, scratch);
                            let pk = make_name32(ps);
                            if pk.len > 0 && g.parents.len < MAX_GROUP_PARENTS {
                                g.parents.push(pk);
                            }
                        };
                    } else if field == "permissions" {
                        json::each_member(r) { pnode =>
                            let allow = json::read_bool(r);
                            let rule = make_rule(pnode, allow);
                            if rule.node.len > 0 && g.permissions.len < MAX_GROUP_PERMS {
                                g.permissions.push(rule);
                            }
                        };
                    } else {
                        json::skip(r);
                    }
                };
                if g.name.len > 0 {
                    parsed.groups.push(g);
                }
            };
        } else if top_key == "users" {
            json::each_member(r) { uname =>
                let ukey = make_name32(uname);
                var u = UserRecord { username: ukey, is_op: false, groups: [], permissions: [] };
                json::each_member(r) { field =>
                    if field == "is_op" {
                        u.is_op = json::read_bool(r);
                    } else if field == "groups" {
                        json::each_element(r) {
                            let gs = json::read_string(r, scratch);
                            let gk = make_name32(gs);
                            if gk.len > 0 && u.groups.len < MAX_USER_GROUPS {
                                u.groups.push(gk);
                            }
                        };
                    } else if field == "permissions" {
                        json::each_member(r) { pnode =>
                            let allow = json::read_bool(r);
                            let rule = make_rule(pnode, allow);
                            if rule.node.len > 0 && u.permissions.len < MAX_USER_PERMS {
                                u.permissions.push(rule);
                            }
                        };
                    } else {
                        json::skip(r);
                    }
                };
                if u.username.len > 0 {
                    parsed.users.push(u);
                }
            };
        } else {
            json::skip(r);
        }
    };

    if !json::finish(r) { return false; }
    if doc_ver != 0 && doc_ver != DOCUMENT_VERSION { return false; }

    // Always guarantee a "default" group exists.
    if find_group_index(parsed, "default") < 0 {
        parsed.groups.push(make_default_group());
    }

    eng.groups.clear();
    for g in parsed.groups { eng.groups.push(g); }
    eng.users.clear();
    for u in parsed.users { eng.users.push(u); }
    return true;
}

fn ensure_parent_dir(path: const u8[:]) {
    var last_sep: i64 = -1;
    for i in path.len {
        if path[i] == '/' || path[i] == '\\' { last_sep = i; }
    }
    if last_sep > 0 {
        let _ = make_dir(path[..last_sep]);
    }
}

fn save_file(eng: Engine&, path: const u8[:]) -> bool {
    ensure_parent_dir(path);
    var out: u8[>..] = [];
    encode_json(eng, out);
    return write_file_atomic(path, out);
}

fn load_file(eng: Engine&, path: const u8[:]) -> bool {
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
    return decode_json(raw, eng);
}

// Load permissions.json if present, or initialize defaults and atomically write it.
fn load_or_create_file(eng: Engine&, path: const u8[:]) -> bool {
    if !file_exists(path) {
        init_defaults(eng);
        return save_file(eng, path);
    }
    return load_file(eng, path);
}
