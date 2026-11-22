// Structured timestamped console logger with TUI ring-buffer capture.
namespace logging;

import std;
import os;

const RING_CAP: i64 = 256;

var debug_enabled: bool           = false;
var tui_active:    bool           = false;
var ring_lines:    u8[..180][256] = [""; 256];
var ring_write:    i64            = 0;
var ring_count:    i64            = 0;
var ring_dirty:    bool           = false;

fn push_line(line: const u8[:]) {
    let slot = ring_write % RING_CAP;
    ring_lines[slot].clear();
    let n = if line.len < 180 { line.len } else { 180 };
    for i in n { ring_lines[slot].push(line[i]); }
    ring_write++;
    if ring_count < RING_CAP { ring_count++; }
    ring_dirty = true;
}

fn emit(level: const u8[:], tag: const u8[:], msg: const u8[:]) {
    let ts = time_ns() / 1000000;
    var line: u8[>..] = [];
    format(line, "[", ts, "] [", level, "] [", tag, "] ", msg);
    push_line(line);
    if !tui_active {
        print(line);
    }
}

fn raw(line: const u8[:]) {
    push_line(line);
    if !tui_active {
        print(line);
    }
}

fn info(tag: const u8[:], msg: const u8[:]) {
    emit("INFO", tag, msg);
}

fn warn(tag: const u8[:], msg: const u8[:]) {
    emit("WARN", tag, msg);
}

fn err(tag: const u8[:], msg: const u8[:]) {
    emit("ERROR", tag, msg);
}

fn debug(tag: const u8[:], msg: const u8[:]) {
    if !debug_enabled { return; }
    emit("DEBUG", tag, msg);
}

fn line_count() -> i64 {
    return ring_count;
}

// Get chronological log line i (0 = oldest in ring, line_count()-1 = newest).
fn get_line(i: i64, out: u8[>..]&) {
    if i < 0 || i >= ring_count { return; }
    let start = if ring_write > RING_CAP { ring_write - RING_CAP } else { 0 };
    let slot = (start + i) % RING_CAP;
    out.append(ring_lines[slot]);
}

fn take_dirty() -> bool {
    let d = ring_dirty;
    ring_dirty = false;
    return d;
}
