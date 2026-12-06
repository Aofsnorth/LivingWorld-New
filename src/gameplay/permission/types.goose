// Hierarchical weighted RBAC permission engine with multi-parent DAG inheritance,
// cycle protection, case-insensitive keys, exact/prefix/global wildcard matching,
// weight-first precedence with user-level short-circuit, chat prefixes, and JSON persistence.
//
// Public invariants:
// - All group/user records use fixed-capacity inline arrays (`u8[..32]`, `u8[..64]`, caps `16`/`64`); `copy_norm*` trims and lowercases.
// - Operator levels follow Java 26.3 `0..4` (`OP_LEVEL_NONE`..`OP_LEVEL_OWNER`).
namespace permission;

import std;

const DOCUMENT_VERSION:  i32 = 1;
const MAX_GROUP_PARENTS: i64 = 16;
const MAX_GROUP_PERMS:   i64 = 64;
const MAX_USER_GROUPS:   i64 = 16;
const MAX_USER_PERMS:    i64 = 64;

// Vanilla Java 26.3 operator permission levels (0..4).
const OP_LEVEL_NONE:       u8 = 0; // Regular player (basic chat/info commands)
const OP_LEVEL_BYPASS:     u8 = 1; // Bypass spawn protection
const OP_LEVEL_GAMEMASTER: u8 = 2; // World/player cheat commands (/gamemode, /tp, /gamerule, ...)
const OP_LEVEL_ADMIN:      u8 = 3; // Moderation & access control (/op, /deop, /kick, /ban, /whitelist)
const OP_LEVEL_OWNER:      u8 = 4; // Full server control (/stop)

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
    username:              u8[..32],
    is_op:                 bool = false,
    op_level:              u8   = 0,
    bypasses_player_limit: bool = false,
    groups:                u8[..32][..16],
    permissions:           PermRule[..64],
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

fn utf8_trunc_len(src: const u8[:], start: i64, end: i64, max_bytes: i64) -> i64 {
    let avail = end - start;
    if avail <= max_bytes { return avail; }
    var n = max_bytes;
    while n > 0 && (src[start + n] & 0xC0) == 0x80 {
        n--;
    }
    return n;
}

fn copy_raw32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = utf8_trunc_len(src, 0, src.len, 32);
    for i in n { dst.push(src[i]); }
}

fn copy_norm32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let start, end = trim_bounds(src);
    let n = utf8_trunc_len(src, start, end, 32);
    for i in n { dst.push(ascii_lower(src[start + i])); }
}

fn copy_norm64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let start, end = trim_bounds(src);
    let n = utf8_trunc_len(src, start, end, 64);
    for i in n { dst.push(ascii_lower(src[start + i])); }
}

fn make_name32(s: const u8[:]) -> u8[..32] {
    var out: u8[..32] = "";
    copy_norm32(out, s);
    return out;
}

fn make_rule(node: const u8[:], allow: bool) -> PermRule {
    var r = PermRule { node: "", allow: allow };
    let start, end = trim_bounds(node);
    if end - start <= 64 {
        copy_norm64(r.node, node);
    }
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
