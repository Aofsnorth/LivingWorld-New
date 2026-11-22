// Interactive Alt-Screen Terminal UI (ported 1:1 from LivingWorld server/tui.go).
// Displays live dual-protocol header (Java + Bedrock addresses, online count, uptime, TPS),
// scrollable log viewport, and interactive command input bar.
namespace tui;

import std;
import os;
import core.net;
import core.config;
import core.logging;
import gameplay.permission;
import gameplay.command;
import world.world;
import entity.player;

struct State {
    active:        bool      = false,
    start_ns:      i64       = 0,
    width:         i32       = 100,
    height:        i32       = 28,
    scroll_offset: i64       = 0, // 0 = pinned to bottom (auto-follow newest logs)
    dirty:         bool      = true,
    last_render:   i64       = 0,
    input:         u8[..160] = "",
}

fn push_ansi(out: u8[>..]&, seq: const u8[:]) {
    out.push(27);
    out.append(seq);
}

fn start(st: State&) -> bool {
    if !net::tui_init() {
        return false;
    }
    st.active = true;
    st.start_ns = clock_ns();
    st.scroll_offset = 0;
    st.dirty = true;
    st.input.clear();
    logging::tui_active = true;
    return true;
}

fn stop(st: State&) {
    if !st.active { return; }
    logging::tui_active = false;
    net::tui_shutdown();
    st.active = false;
}

fn format_uptime(secs: i64, out: u8[>..]&) {
    let h = secs / 3600;
    let m = (secs % 3600) / 60;
    let s = secs % 60;
    if h > 0 {
        format(out, h, "h", m, "m", s, "s");
    } else if m > 0 {
        format(out, m, "m", s, "s");
    } else {
        format(out, s, "s");
    }
}

fn poll_input(
    st:      State&,
    w:       world::World&,
    players: player::Manager&,
    perms:   permission::Engine&,
) {
    if !st.active { return; }
    var loops = 0;
    while loops < 32 {
        let key = net::tui_poll_key();
        if key == 0 { break; }
        loops++;
        st.dirty = true;

        if key == 3 {
            // Ctrl+C -> graceful shutdown
            net::request_stop();
            return;
        }
        if key == 8 {
            if st.input.len > 0 {
                let _ = st.input.pop();
            }
            continue;
        }
        if key == 1001 {
            // Up arrow
            st.scroll_offset++;
            continue;
        }
        if key == 1002 {
            // Down arrow
            if st.scroll_offset > 0 { st.scroll_offset--; }
            continue;
        }
        if key == 1003 {
            // PageUp
            st.scroll_offset += 8;
            continue;
        }
        if key == 1004 {
            // PageDown
            st.scroll_offset -= 8;
            if st.scroll_offset < 0 { st.scroll_offset = 0; }
            continue;
        }
        if key == 13 {
            // Enter -> submit command
            let trimmed = config::trim_ws(st.input);
            if trimmed.len > 0 {
                var echo: u8[>..] = [];
                format(echo, "❯ ", trimmed);
                logging::raw(echo);
                if trimmed == "stop" || trimmed == "exit" || trimmed == "quit" || trimmed == "/stop" {
                    st.input.clear();
                    net::request_stop();
                    return;
                }
                let res = command::dispatch("console", true, trimmed, w, players, perms);
                if res.output.len > 0 {
                    logging::info("console", res.output);
                }
                if res.request_stop {
                    st.input.clear();
                    net::request_stop();
                    return;
                }
                st.scroll_offset = 0;
            }
            st.input.clear();
            continue;
        }
        if key >= 32 && key <= 126 && st.input.len < 158 {
            st.input.push(key as u8);
        }
    }
}

fn render(st: State&, cfg: config::Config, online: i32, ticks: i64) {
    if !st.active { return; }

    let sz = net::tui_size();
    let w = (sz >> 16) as i32;
    let h = (sz & 0xFFFF) as i32;
    if w != st.width || h != st.height {
        st.width = w;
        st.height = h;
        st.dirty = true;
    }
    if logging::take_dirty() {
        st.dirty = true;
    }

    let now = clock_ns();
    if !st.dirty && (now - st.last_render) < 500000000 {
        return;
    }
    st.dirty = false;
    st.last_render = now;

    var up_str: u8[>..] = [];
    format_uptime((now - st.start_ns) / 1000000000, up_str);

    var frame: u8[>..] = [];
    // Home cursor
    push_ansi(frame, "[H");

    // Header Line 1: title
    push_ansi(frame, "[1;38;5;219m");
    frame.append("⬢ LivingWorld");
    push_ansi(frame, "[0;38;5;240m");
    frame.append("  dual-protocol (Java + Bedrock) · Goose Edition");
    push_ansi(frame, "[0m");
    push_ansi(frame, "[K");
    frame.append("\r\n");

    // Header Line 2: stats
    push_ansi(frame, "[38;5;117m");
    format(frame, "Java ", cfg.java.bind, ":", cfg.java.port, "   Bedrock ", cfg.bedrock.bind, ":", cfg.bedrock.port, "   ");
    push_ansi(frame, "[38;5;78m");
    format(frame, online, " online");
    push_ansi(frame, "[38;5;240m");
    format(frame, "   uptime ", up_str, "   ticks ", ticks, "   (type 'help', 'stop' to quit)");
    push_ansi(frame, "[0m");
    push_ansi(frame, "[K");
    frame.append("\r\n");

    // Header Line 3: horizontal rule
    push_ansi(frame, "[38;5;240m");
    let rule_w = if st.width > 0 && st.width <= 240 { st.width } else { 80 };
    for _ in rule_w {
        frame.append("─");
    }
    push_ansi(frame, "[0m");
    push_ansi(frame, "[K");
    frame.append("\r\n");

    // Log viewport (height - 4 lines)
    let vp_h: i64 = if st.height > 5 { (st.height - 4) as i64 } else { 3 };
    let total = logging::line_count();
    let max_scroll = if total > vp_h { total - vp_h } else { 0 };
    if st.scroll_offset > max_scroll { st.scroll_offset = max_scroll; }

    let end_idx = total - st.scroll_offset;
    let start_idx = if end_idx > vp_h { end_idx - vp_h } else { 0 };

    var row: i64 = 0;
    var idx = start_idx;
    while row < vp_h {
        if idx < end_idx {
            var ln: u8[>..] = [];
            logging::get_line(idx, ln);
            let max_cols: i64 = if st.width > 1 { (st.width - 1) as i64 } else { 79 };
            if ln.len > max_cols {
                frame.append(ln[..max_cols]);
            } else {
                frame.append(ln);
            }
            idx++;
        }
        push_ansi(frame, "[K");
        frame.append("\r\n");
        row++;
    }

    // Bottom Line: interactive command input prompt
    push_ansi(frame, "[1;38;5;219m");
    frame.append("❯ ");
    push_ansi(frame, "[0m");
    frame.append(st.input);
    push_ansi(frame, "[7m ");
    push_ansi(frame, "[0m");
    push_ansi(frame, "[K");

    net::tui_write(frame);
}
