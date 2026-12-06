// Structured timestamped console logger with lazy 2000-line TUI ring-buffer capture
// and ANSI tag colorization (1:1 parity with LivingWorld internal/infrastructure/logging).
//
// Public invariants:
// - Ring buffer is bounded to `RING_CAP = 2000` lines and `LINE_MAX = 320` bytes/line, allocated lazily (0 static BSS).
// - `get_line(0)` returns the oldest retained line and `get_line(line_count() - 1)` the newest; out-of-range indices are no-ops.
// - `take_dirty()` atomically reads and clears `ring_dirty`; stdout printing is suppressed while `tui_active == true`.
namespace logging;

import std;
import os;
import core.net;

const RING_CAP: i64 = 2000;
const LINE_MAX: i64 = 320;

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

var debug_enabled: bool           = false;
var tui_active:    bool           = false;
var color_enabled: bool           = true;
var min_level:     Level          = Level.Info;
var ring_lines:    u8[..320][>..] = []; // lazy growable up to RING_CAP (0 bytes static BSS)
var ring_write:    i64            = 0;
var ring_count:    i64            = 0;
var ring_dirty:    bool           = false;

fn set_level(l: Level) {
    min_level = l;
    debug_enabled = level_rank(l) <= level_rank(Level.Debug);
}

fn set_color_enabled(on: bool) {
    color_enabled = on;
}

fn clear() {
    ring_lines.clear();
    ring_write = 0;
    ring_count = 0;
    ring_dirty = true;
}

// Append untrusted log text with ANSI escape sequences (CSI/OSC/ESC) stripped and C0/DEL controls mapped to space.
fn append_sanitized(out: u8[>..]&, src: const u8[:]) {
    var i: i64 = 0;
    while i < src.len {
        let b = src[i];
        if b == 27 {
            i++;
            if i < src.len && src[i] == '[' {
                i++;
                while i < src.len {
                    let c = src[i];
                    i++;
                    if c >= 0x40 && c <= 0x7E { break; }
                }
            } else if i < src.len && src[i] == ']' {
                i++;
                while i < src.len {
                    let c = src[i];
                    if c == 0x07 { i++; break; }
                    if c == 27 && i + 1 < src.len && src[i + 1] == '\\' { i += 2; break; }
                    i++;
                }
            } else if i < src.len && src[i] >= 0x40 && src[i] <= 0x5F {
                i++;
            }
            continue;
        }
        if b < 0x20 || b == 0x7F {
            out.push(' ');
        } else {
            out.push(b);
        }
        i++;
    }
}

fn push_line(line: const u8[:]) {
    let slot = ring_write % RING_CAP;
    if ring_lines.len <= slot {
        ring_lines.push("");
    }
    ring_lines[slot].clear();
    var n = if line.len < LINE_MAX { line.len } else { LINE_MAX };
    if n < line.len {
        // UTF-8 safe truncation: do not split inside a multi-byte sequence (10xxxxxx continuation).
        while n > 0 && (line[n] & 0xC0) == 0x80 {
            n--;
        }
        // Avoid leaving an unclosed trailing ANSI escape sequence when truncated at LINE_MAX.
        var scan = if n > 16 { n - 16 } else { 0 };
        var last_esc: i64 = -1;
        while scan < n {
            if line[scan] == 27 { last_esc = scan; }
            scan++;
        }
        if last_esc >= 0 {
            var closed = false;
            if last_esc + 1 < n && line[last_esc + 1] == '[' {
                var k = last_esc + 2;
                while k < n {
                    if line[k] >= 0x40 && line[k] <= 0x7E {
                        closed = true;
                        break;
                    }
                    k++;
                }
            }
            if !closed { n = last_esc; }
        }
    }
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

fn append_colored_level(out: u8[>..]&, level: const u8[:]) {
    if level == "DEBUG" {
        out.append("\x1b[90m[DEBUG]\x1b[0m");
    } else if level == "INFO" {
        out.append("\x1b[32m[INFO]\x1b[0m");
    } else if level == "WARN" {
        out.append("\x1b[33m[WARN]\x1b[0m");
    } else if level == "ERROR" {
        out.append("\x1b[31m[ERROR]\x1b[0m");
    } else if level == "FATAL" {
        out.append("\x1b[31m[FATAL]\x1b[0m");
    } else {
        out.push('[');
        append_sanitized(out, level);
        out.push(']');
    }
}

fn append_colored_tag(out: u8[>..]&, tag: const u8[:]) {
    if tag == "Server" || tag == "server" {
        out.append("\x1b[36m[Server]\x1b[0m");
    } else if tag == "Java" || tag == "java" {
        out.append("\x1b[36m[Java]\x1b[0m");
    } else if tag == "Bedrock" || tag == "bedrock" {
        out.append("\x1b[35m[Bedrock]\x1b[0m");
    } else if tag == "SkinBridge" || tag == "skinbridge" {
        out.append("\x1b[34m[SkinBridge]\x1b[0m");
    } else {
        out.push('[');
        append_sanitized(out, tag);
        out.push(']');
    }
}

fn emit(level: const u8[:], tag: const u8[:], msg: const u8[:]) {
    var ts: u8[>..] = [];
    format_timestamp(ts);
    if color_enabled {
        var colored: u8[>..] = [];
        format(colored, "\x1b[90m", ts, "\x1b[0m ");
        append_colored_level(colored, level);
        colored.push(' ');
        append_colored_tag(colored, tag);
        colored.push(' ');
        append_sanitized(colored, msg);
        push_line(colored);
        if !tui_active {
            print(colored);
        }
    } else {
        var line: u8[>..] = [];
        line.append(ts);
        line.append(" [");
        append_sanitized(line, level);
        line.append("] [");
        append_sanitized(line, tag);
        line.append("] ");
        append_sanitized(line, msg);
        push_line(line);
        if !tui_active {
            print(line);
        }
    }
}

fn raw(line: const u8[:]) {
    var clean: u8[>..] = [];
    append_sanitized(clean, line);
    push_line(clean);
    if !tui_active {
        print(clean);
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
    if slot < ring_lines.len {
        out.append(ring_lines[slot]);
    }
}

fn take_dirty() -> bool {
    let d = ring_dirty;
    ring_dirty = false;
    return d;
}
