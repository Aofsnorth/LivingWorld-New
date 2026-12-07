// RBAC Permission JSON persistence (encode/decode/save/load).
//
// Public invariants:
// - Versioned JSON schema (`DOCUMENT_VERSION = 1`); `decode_json` parses into a fresh `Engine` and replaces `eng`
//   only on success, enforcing `MAX_GROUP_PARENTS`, `MAX_GROUP_PERMS`, `MAX_USER_GROUPS`, and `MAX_USER_PERMS`.
namespace permission;

import std;
import os;
import json;
import gameplay.permission.types;
import gameplay.permission.engine;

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
        out.append(",\n      \"op_level\": ");
        let eff_lvl = if eng.users[ui].op_level > OP_LEVEL_NONE {
            clamp_op_level(eng.users[ui].op_level)
        } else if eng.users[ui].is_op {
            OP_LEVEL_OWNER
        } else {
            OP_LEVEL_NONE
        };
        json::format_int(out, eff_lvl);
        out.append(",\n      \"bypasses_player_limit\": ");
        json::format_bool(out, eng.users[ui].bypasses_player_limit);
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
    var cap_exceeded = false;

    json::each_member(r) { top_key =>
        if top_key == "version" {
            doc_ver = json::read_int(r);
        } else if top_key == "groups" {
            json::each_member(r) { gname =>
                let gkey = make_name32(gname);
                var g = Group { name: gkey, weight: 0, prefix: "", parents: [], permissions: [] };
                json::each_member(r) { field =>
                    if field == "weight" {
                        let w64 = json::read_int(r);
                        let wcl = if w64 < -2147483648 { -2147483648 } else if w64 > 2147483647 { 2147483647 } else { w64 };
                        g.weight = wcl as i32;
                    } else if field == "prefix" {
                        let s = json::read_string(r, scratch);
                        copy_raw32(g.prefix, s);
                    } else if field == "parents" {
                        json::each_element(r) {
                            let ps = json::read_string(r, scratch);
                            let pk = make_name32(ps);
                            if pk.len > 0 && pk != g.name {
                                var dup_p = false;
                                for ep in g.parents {
                                    if ep == pk { dup_p = true; break; }
                                }
                                if !dup_p && g.parents.len < MAX_GROUP_PARENTS {
                                    g.parents.push(pk);
                                }
                            }
                        };
                    } else if field == "permissions" {
                        json::each_member(r) { pnode =>
                            let allow = json::read_bool(r);
                            let rule = make_rule(pnode, allow);
                            if rule.node.len > 0 {
                                var updated = false;
                                for &er in g.permissions {
                                    if er.node == rule.node {
                                        er.allow = rule.allow;
                                        updated = true;
                                        break;
                                    }
                                }
                                if !updated && g.permissions.len < MAX_GROUP_PERMS {
                                    g.permissions.push(rule);
                                }
                            }
                        };
                    } else {
                        json::skip(r);
                    }
                };
                if g.name.len > 0 {
                    let eidx = find_group_index(parsed, g.name);
                    if eidx >= 0 {
                        parsed.groups[eidx] = g;
                    } else if parsed.groups.len < MAX_PERMISSION_GROUPS {
                        parsed.groups.push(g);
                    } else {
                        cap_exceeded = true;
                    }
                }
            };
        } else if top_key == "users" {
            json::each_member(r) { uname =>
                let ukey = make_name32(uname);
                var u = UserRecord { username: ukey, is_op: false, op_level: OP_LEVEL_NONE, bypasses_player_limit: false, groups: [], permissions: [] };
                var has_op_level = false;
                json::each_member(r) { field =>
                    if field == "is_op" {
                        u.is_op = json::read_bool(r);
                    } else if field == "op_level" {
                        let lvl = json::read_int(r);
                        let cl = if lvl < 0 { 0 } else if lvl > 4 { 4 } else { lvl };
                        u.op_level = cl as u8;
                        has_op_level = true;
                    } else if field == "bypasses_player_limit" {
                        u.bypasses_player_limit = json::read_bool(r);
                    } else if field == "groups" {
                        json::each_element(r) {
                            let gs = json::read_string(r, scratch);
                            let gk = make_name32(gs);
                            if gk.len > 0 {
                                var dup_g = false;
                                for eg in u.groups {
                                    if eg == gk { dup_g = true; break; }
                                }
                                if !dup_g && u.groups.len < MAX_USER_GROUPS {
                                    u.groups.push(gk);
                                }
                            }
                        };
                    } else if field == "permissions" {
                        json::each_member(r) { pnode =>
                            let allow = json::read_bool(r);
                            let rule = make_rule(pnode, allow);
                            if rule.node.len > 0 {
                                var updated = false;
                                for &er in u.permissions {
                                    if er.node == rule.node {
                                        er.allow = rule.allow;
                                        updated = true;
                                        break;
                                    }
                                }
                                if !updated && u.permissions.len < MAX_USER_PERMS {
                                    u.permissions.push(rule);
                                }
                            }
                        };
                    } else {
                        json::skip(r);
                    }
                };
                if has_op_level {
                    u.is_op = u.op_level > OP_LEVEL_NONE;
                } else if u.is_op {
                    u.op_level = OP_LEVEL_OWNER;
                }
                if u.username.len > 0 {
                    let eidx = find_user_index(parsed, u.username);
                    if eidx >= 0 {
                        parsed.users[eidx] = u;
                    } else if parsed.users.len < MAX_PERMISSION_USERS {
                        parsed.users.push(u);
                    } else {
                        cap_exceeded = true;
                    }
                }
            };
        } else {
            json::skip(r);
        }
    };

    if !json::finish(r) { return false; }
    if cap_exceeded { return false; }
    if doc_ver != 0 && doc_ver != DOCUMENT_VERSION { return false; }

    // Always guarantee a "default" group exists within MAX_PERMISSION_GROUPS.
    if find_group_index(parsed, "default") < 0 {
        if parsed.groups.len >= MAX_PERMISSION_GROUPS { return false; }
        parsed.groups.push(make_default_group());
    }

    eng.groups.clear();
    for g in parsed.groups { eng.groups.push(g); }
    eng.users.clear();
    for u in parsed.users { eng.users.push(u); }
    return true;
}

fn ensure_parent_dir(path: const u8[:]) {
    var i: i64 = 0;
    while i < path.len {
        if (path[i] == '/' || path[i] == '\\') && i > 0
            && path[i - 1] != '/' && path[i - 1] != '\\' {
            if !(i == 2 && path[1] == ':') {
                let _ = make_dir(path[..i]);
            }
        }
        i++;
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
