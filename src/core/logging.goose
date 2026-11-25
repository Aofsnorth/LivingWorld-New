// Structured timestamped console logger with 2000-line TUI ring-buffer capture.
// 1:1 parity with LivingWorld internal/infrastructure/logging.
namespace logging;

import std;
import os;
import core.net;

const RING_CAP: i64 = 2000;
const LINE_MAX: i64 = 240;

enum Level {
    Debug,
    Info,
    Warn,
    Error,
    Fatal,
}

fn level_rank(l: Level) -> i32 {
    return match l {
        Debug => 0,
        Info => 1,
        Warn => 2,
        Error => 3,
        Fatal => 4,
    };
}

fn level_name(l: Level) -> const u8[:] {
    return match l {
        Debug => "DEBUG",
        Info => "INFO",
        Warn => "WARN",
        Error => "ERROR",
        Fatal => "FATAL",
    };
}

var debug_enabled: bool            = false;
var tui_active:    bool            = false;
var color_enabled: bool            = false;
var min_level:     Level           = Level.Info;
var ring_lines:    u8[..240][2000] = [""; 2000];
var ring_write:    i64             = 0;
var ring_count:    i64             = 0;
var ring_dirty:    bool            = false;

fn set_level(l: Level) {
    min_level = l;
    debug_enabled = level_rank(l) <= level_rank(Level.Debug);
}

fn set_color_enabled(on: bool) {
    color_enabled = on;
}

fn clear() {
    ring_write = 0;
    ring_count = 0;
    ring_dirty = true;
}

fn push_line(line: const u8[:]) {
    let slot = ring_write % RING_CAP;
    ring_lines[slot].clear();
    let n = if line.len < LINE_MAX { line.len } else { LINE_MAX };
    for i in n { ring_lines[slot].push(line[i]); }
    ring_write++;
    if ring_count < RING_CAP { ring_count++; }
    ring_dirty = true;
}

fn format_timestamp(out: u8[>..]&) {
    let start = out.len;
    net::local_time_hms(out);
    if out.len == start {
        // Fallback UTC HH:MM:SS from os::time_ns().
        let secs = time_ns() / 1000000000;
        let day_secs = ((secs % 86400) + 86400) % 86400;
        let hh = day_secs / 3600;
        let mm = (day_secs % 3600) / 60;
        let ss = day_secs % 60;
        if hh < 10 { out.push('0'); }
        format(out, hh, ":");
        if mm < 10 { out.push('0'); }
        format(out, mm, ":");
        if ss < 10 { out.push('0'); }
        format(out, ss);
    }
}

fn emit(level: const u8[:], tag: const u8[:], msg: const u8[:]) {
    var ts: u8[>..] = [];
    format_timestamp(ts);
    var line: u8[>..] = [];
    format(line, ts, " [", level, "] [", tag, "] ", msg);
    push_line(line);
    if !tui_active {
        if color_enabled {
            var colored: u8[>..] = [];
            format(colored, "\x1b[90m", ts, "\x1b[0m [", level, "] [", tag, "] ", msg);
            print(colored);
        } else {
            print(line);
        }
    }
}

fn raw(line: const u8[:]) {
    push_line(line);
    if !tui_active {
        print(line);
    }
}

fn info(tag: const u8[:], msg: const u8[:]) {
    if level_rank(Level.Info) < level_rank(min_level) { return; }
    emit("INFO", tag, msg);
}

fn warn(tag: const u8[:], msg: const u8[:]) {
    if level_rank(Level.Warn) < level_rank(min_level) { return; }
    emit("WARN", tag, msg);
}

fn err(tag: const u8[:], msg: const u8[:]) {
    if level_rank(Level.Error) < level_rank(min_level) { return; }
    emit("ERROR", tag, msg);
}

fn debug(tag: const u8[:], msg: const u8[:]) {
    if !debug_enabled && level_rank(Level.Debug) < level_rank(min_level) { return; }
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
