// Case-insensitive operator allowlist (config/ops.txt) and server whitelist management.
// 1:1 parity with LivingWorld server/access.go.
//
// Public invariants:
// - Usernames are whitespace-trimmed, matched ASCII case-insensitively, deduplicated on insert,
//   and stored with original casing truncated to 32 bytes (`u8[..32]`); file paths cap at 128 bytes.
// - `remove_entry` uses O(1) swap-remove (unordered); `list_sorted` and `save_file` always emit
//   deterministic bytewise-ascending output via atomic file writes.
// - `allowed` permits all usernames whenever `enabled == false`.
namespace access;

import std;
import os;
import core.config;

root struct AccessList {
    enabled: bool           = false,
    path:    u8[..128]      = "",
    entries: u8[..32][>..<] = [],
}

var g_ops = AccessList {};
var g_whitelist = AccessList {};

fn copy_path(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 128 { src.len } else { 128 };
    for i in n { dst.push(src[i]); }
}

fn crac_has_ctrl(s: const u8[:]) -> bool {
    for c in s {
        if c < 32 || c == 127 { return true; }
    }
    return false;
}

fn find_index(list: AccessList&, username: const u8[:]) -> i64 {
    let clean = config::trim_ws(username);
    if clean.len == 0 || crac_has_ctrl(clean) { return -1; }
    let n = if clean.len < 32 { clean.len } else { 32 };
    let key = clean[0..n];
    for i in list.entries.len {
        if config::eq_ignore_case(list.entries[i], key) { return i; }
    }
    return -1;
}

// Case-insensitive membership check.
fn contains(list: AccessList&, username: const u8[:]) -> bool {
    return find_index(list, username) >= 0;
}

fn str_less(a: const u8[:], b: const u8[:]) -> bool {
    let n = if a.len < b.len { a.len } else { b.len };
    for i in n {
        if a[i] != b[i] { return a[i] < b[i]; }
    }
    return a.len < b.len;
}

// Legacy void add helper (case-insensitive dedup, preserves original casing).
fn add(list: AccessList&, username: const u8[:]) {
    let clean = config::trim_ws(username);
    if clean.len == 0 || crac_has_ctrl(clean) || find_index(list, clean) >= 0 { return; }
    var name: u8[..32] = "";
    let n = if clean.len < 32 { clean.len } else { 32 };
    for i in n { name.push(clean[i]); }
    list.entries.push(name);
}

// Return all entries in sorted ascending order (matches Go nameSet.List()).
fn list_sorted(list: AccessList&, out: u8[..32][>..]&) {
    let start = out.len;
    for e in list.entries {
        out.push(e);
    }
    // Insertion sort on out[start..] (deterministic bytewise ascending order).
    var i = start + 1;
    while i < out.len {
        var j = i;
        while j > start && str_less(out[j], out[j - 1]) {
            let tmp = out[j - 1];
            out[j - 1] = out[j];
            out[j] = tmp;
            j--;
        }
        i++;
    }
}

fn save_file(list: AccessList&, path: const u8[:]) -> bool {
    if path.len == 0 { return false; }
    var sorted: u8[..32][>..] = [];
    list_sorted(list, sorted);
    var out: u8[>..] = [];
    for e in sorted {
        format(out, e, "\n");
    }
    return write_file_atomic(path, out);
}

fn load_file(list: AccessList&, path: const u8[:]) -> bool {
    copy_path(list.path, path);
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
    list.entries.clear();
    var pos: i64 = 0;
    while pos < raw.len {
        var end = pos;
        while end < raw.len && raw[end] != '\n' { end++; }
        let line = config::trim_ws(config::strip_comment(raw[pos..end]));
        if line.len > 0 { add(list, line); }
        pos = end + 1;
    }
    return true;
}

// Insert entry (case-insensitive dedup) and persist if backed by a file path.
fn add_entry(list: AccessList&, username: const u8[:]) -> bool {
    let clean = config::trim_ws(username);
    if clean.len == 0 || crac_has_ctrl(clean) || find_index(list, clean) >= 0 { return false; }
    add(list, clean);
    if list.path.len > 0 {
        let _ = save_file(list, list.path);
    }
    return true;
}

// Remove entry (case-insensitive) and persist if backed by a file path.
fn remove_entry(list: AccessList&, username: const u8[:]) -> bool {
    let idx = find_index(list, username);
    if idx < 0 { return false; }
    let last = list.entries.len - 1;
    if idx != last {
        list.entries[idx] = list.entries[last];
    }
    let _ = list.entries.pop();
    if list.path.len > 0 {
        let _ = save_file(list, list.path);
    }
    return true;
}

// ==================== Operator List API (1:1 server/access.go) ====================

fn add_op(ops: AccessList&, username: const u8[:]) -> bool {
    return add_entry(ops, username);
}

fn remove_op(ops: AccessList&, username: const u8[:]) -> bool {
    return remove_entry(ops, username);
}

fn is_op(ops: AccessList&, username: const u8[:]) -> bool {
    return contains(ops, username);
}

fn list_ops(ops: AccessList&, out: u8[..32][>..]&) {
    list_sorted(ops, out);
}

fn load_ops_file(ops: AccessList&, path: const u8[:]) -> bool {
    return load_file(ops, path);
}

fn save_ops_file(ops: AccessList&, path: const u8[:]) -> bool {
    copy_path(ops.path, path);
    return save_file(ops, path);
}

// ==================== Whitelist API (1:1 server/access.go) ====================

fn is_whitelisted(wl: AccessList&, username: const u8[:]) -> bool {
    return contains(wl, username);
}

fn set_whitelist_enabled(wl: AccessList&, on: bool) {
    wl.enabled = on;
}

fn allowed(wl: AccessList&, username: const u8[:]) -> bool {
    return !wl.enabled || contains(wl, username);
}

fn load_whitelist_file(wl: AccessList&, path: const u8[:]) -> bool {
    return load_file(wl, path);
}

fn save_whitelist_file(wl: AccessList&, path: const u8[:]) -> bool {
    copy_path(wl.path, path);
    return save_file(wl, path);
}
