// Operator allowlist (config/ops.txt) and server whitelist management.
namespace access;

import std;
import os;
import core.config;

root struct AccessList {
    enabled: bool          = false,
    entries: u8[..32][>..] = [],
}

fn contains(list: AccessList&, username: const u8[:]) -> bool {
    for e in list.entries {
        if e == username { return true; }
    }
    return false;
}

fn add(list: AccessList&, username: const u8[:]) {
    if username.len == 0 || contains(list, username) { return; }
    var name: u8[..32] = "";
    let n = if username.len < 32 { username.len } else { 32 };
    for i in n { name.push(username[i]); }
    list.entries.push(name);
}

fn load_file(list: AccessList&, path: const u8[:]) -> bool {
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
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

fn save_file(list: AccessList&, path: const u8[:]) -> bool {
    var out: u8[>..] = [];
    for e in list.entries {
        format(out, e, "\n");
    }
    return write_file_atomic(path, out);
}
