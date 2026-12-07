// Interactive Alt-Screen Terminal UI (1:1 parity with LivingWorld server/tui.go).
// Displays live dual-protocol header (Java + Bedrock addresses, online count, uptime),
// scrollable colorized log viewport, and interactive command input bar with placeholder.
namespace tui;

import std;
import os;
import core.net;
import core.config;
import core.logging;
import core.version;
import gameplay.permission;
import command.command;
import world.world;
import entity.player;

var g_tui_up_buf:    u8[>..] = [];
var g_tui_proto_buf: u8[>..] = [];
var g_tui_perf_buf:  u8[>..] = [];
var g_tui_frame_buf: u8[>..] = [];
var g_tui_line_buf:  u8[>..] = [];

struct State {
    active:         bool            = false,
    start_ns:       i64             = 0,
    width:          i32             = 100,
    height:         i32             = 28,
    scroll_offset:  i64             = 0, // 0 = pinned to bottom (auto-follow newest logs)
    dirty:          bool            = true,
    last_render:    i64             = 0,
    last_ticks:     i64             = 0,
    last_sample_ns: i64             = 0,
    mspt_x10:       i64             = 500, // tenths of ms per tick (500 = 50.0ms)
    tps_x10:        i64             = 200, // tenths of TPS (200 = 20.0 TPS)
    work_mspt_x10:  i64             = 0,  // work-only MSPT in tenths of ms (excludes sleep)
    has_work_mspt:  bool            = false,
    input:          u8[..160]       = "",
    history:        u8[..160][..64] = [],
    history_idx:    i64             = -1,
    draft_input:    u8[..160]       = "",
}

fn copy_input160(dst: u8[..160]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 160 { src.len } else { 160 };
    for i in n { dst.push(src[i]); }
}

fn push_history(st: State&, cmd: const u8[:]) {
    if cmd.len == 0 { return; }
    if st.history.len > 0 && st.history[st.history.len - 1] == cmd {
        st.history_idx = -1;
        st.draft_input.clear();
        return;
    }
    var entry: u8[..160] = "";
    copy_input160(entry, cmd);
    if st.history.len >= 64 {
        var i: i64 = 1;
        while i < st.history.len {
            st.history[i - 1] = st.history[i];
            i++;
        }
        st.history[st.history.len - 1] = entry;
    } else {
        st.history.push(entry);
    }
    st.history_idx = -1;
    st.draft_input.clear();
}

fn history_up(st: State&) {
    if st.history.len == 0 { return; }
    if st.history_idx < 0 {
        copy_input160(st.draft_input, st.input);
        st.history_idx = st.history.len - 1;
    } else if st.history_idx > 0 {
        st.history_idx--;
    }
    copy_input160(st.input, st.history[st.history_idx]);
}

fn history_down(st: State&) {
    if st.history_idx < 0 { return; }
    if st.history_idx + 1 < st.history.len {
        st.history_idx++;
        copy_input160(st.input, st.history[st.history_idx]);
    } else {
        st.history_idx = -1;
        copy_input160(st.input, st.draft_input);
    }
}

fn set_work_mspt(st: State&, work_mspt_x10: i64) {
    let clamped = if work_mspt_x10 < 0 { 0 } else { work_mspt_x10 };
    st.work_mspt_x10 = clamped;
    st.has_work_mspt = true;
}

fn push_ansi(out: u8[>..]&, seq: const u8[:]) {
    out.push(27);
    out.append(seq);
}

fn start(st: State&) -> bool {
    if !net::tui_init() {
        return false;
    }
    let now = clock_ns();
    st.active = true;
    st.start_ns = now;
    st.scroll_offset = 0;
    st.dirty = true;
    st.last_ticks = 0;
    st.last_sample_ns = now;
    st.mspt_x10 = 500;
    st.tps_x10 = 200;
    st.work_mspt_x10 = 0;
    st.has_work_mspt = false;
    st.input.clear();
    st.history.clear();
    st.history_idx = -1;
    st.draft_input.clear();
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
    let s_clamped = if secs < 0 { 0 } else { secs };
    let h = s_clamped / 3600;
    let m = (s_clamped % 3600) / 60;
    let s = s_clamped % 60;
    if h > 0 {
        format(out, h, "h", m, "m", s, "s");
    } else if m > 0 {
        format(out, m, "m", s, "s");
    } else {
        format(out, s, "s");
    }
}

fn format_tenths(val_x10: i64, out: u8[>..]&) {
    let clamped = if val_x10 < 0 { 0 } else { val_x10 };
    let whole = clamped / 10;
    let frac = clamped % 10;
    format(out, whole, ".", frac);
}

fn update_perf(st: State&, ticks: i64, now_ns: i64) {
    if st.last_sample_ns <= 0 {
        st.last_sample_ns = now_ns;
        st.last_ticks = ticks;
        return;
    }
    let dt_ns = now_ns - st.last_sample_ns;
    let dticks = ticks - st.last_ticks;
    if dticks <= 0 || dt_ns < 500000000 {
        return;
    }
    // MSPT in tenths of a millisecond: (dt_ns / dticks) / 100_000
    var mspt = (dt_ns / dticks) / 100000;
    if mspt < 0 { mspt = 0; }
    // TPS in tenths of a tick/sec: (dticks * 10_000_000_000) / dt_ns, capped at 20.0 (200)
    var tps: i64 = 200;
    if dticks < 900000000 {
        tps = (dticks * 10000000000) / dt_ns;
    }
    if tps < 0 { tps = 0; }
    if tps > 200 { tps = 200; }
    st.mspt_x10 = mspt;
    st.tps_x10 = tps;
    st.last_ticks = ticks;
    st.last_sample_ns = now_ns;
}

fn format_protocol_banner(out: u8[>..]&) {
    let cur = version::current();
    format(
        out,
        "Java ",
        cur.java_builds,
        " (",
        cur.java_protocol,
        ") | Bedrock ",
        cur.bedrock_builds,
        " (",
        cur.bedrock_protocol,
        ")",
    );
}

fn format_perf_stats(mspt_x10: i64, tps_x10: i64, out: u8[>..]&) {
    out.append("TPS ");
    format_tenths(tps_x10, out);
    out.append(" | MSPT ");
    format_tenths(mspt_x10, out);
    out.append("ms");
}

// Appends `line` to `out` while preserving strictly safe ANSI SGR color sequences (`ESC[...m`),
// stripping all other CSI/OSC/ESC and C0/DEL control bytes, and truncating at `max_cols` visible columns.
fn append_ansi_trunc(out: u8[>..]&, line: const u8[:], max_cols: i64) {
    if max_cols <= 0 { return; }
    var i:    i64 = 0;
    var cols: i64 = 0;
    var allow_cont = false;
    while i < line.len {
        let b = line[i];
        if b == 27 {
            allow_cont = false;
            if i + 1 < line.len && line[i + 1] == '[' {
                let seq_start = i;
                var k = i + 2;
                var sgr_params_ok = true;
                var terminated = false;
                var final_b: u8 = 0;
                while k < line.len {
                    let c = line[k];
                    k++;
                    if c >= 0x40 && c <= 0x7E {
                        terminated = true;
                        final_b = c;
                        break;
                    }
                    if !((c >= '0' && c <= '9') || c == ';' || c == ':') {
                        sgr_params_ok = false;
                    }
                }
                if terminated && final_b == 'm' && sgr_params_ok && (k - seq_start) <= 32 {
                    out.append(line[seq_start..k]);
                }
                i = k;
                continue;
            }
            if i + 1 < line.len && line[i + 1] == ']' {
                i += 2;
                while i < line.len {
                    let c = line[i];
                    if c == 0x07 { i++; break; }
                    if c == 27 && i + 1 < line.len && line[i + 1] == '\\' { i += 2; break; }
                    i++;
                }
                continue;
            }
            if i + 1 < line.len && line[i + 1] >= 0x40 && line[i + 1] <= 0x5F {
                i += 2;
                continue;
            }
            i++;
            continue;
        }
        if b < 0x20 || b == 0x7F {
            allow_cont = false;
            i++;
            continue;
        }
        if (b & 0xC0) != 0x80 {
            // UTF-8 leading byte or ASCII char
            if cols >= max_cols { break; }
            cols++;
            allow_cont = (b & 0x80) != 0;
            out.push(b);
        } else if allow_cont {
            out.push(b);
        }
        i++;
    }
}

fn poll_input(
    st:      State&,
    w:       world::World&,
    players: player::Manager&,
    perms:   permission::Engine&,
    out_res: command::CommandResult&,
) -> bool {
    if !st.active { return false; }
    var loops = 0;
    while loops < 32 {
        let key = net::tui_poll_key();
        if key == 0 { break; }
        loops++;
        st.dirty = true;

        if key == 3 {
            // Ctrl+C -> graceful shutdown
            net::request_stop();
            return false;
        }
        if key == 8 {
            st.history_idx = -1;
            if st.input.len > 0 {
                let _ = st.input.pop();
            }
            continue;
        }
        if key == 1001 {
            // Up arrow -> previous command in history
            history_up(st);
            continue;
        }
        if key == 1002 {
            // Down arrow -> next command in history (or restore draft)
            history_down(st);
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
                push_history(st, trimmed);
                var echo: u8[>..] = [];
                format(echo, "❯ ", trimmed);
                logging::raw(echo);
                if trimmed == "stop" || trimmed == "exit" || trimmed == "quit" || trimmed == "/stop" {
                    st.input.clear();
                    net::request_stop();
                    return false;
                }
                let res = command::dispatch("console", true, trimmed, w, players, perms);
                if res.output.len > 0 {
                    logging::info("Server", res.output);
                }
                out_res = res;
                st.scroll_offset = 0;
                st.input.clear();
                if res.request_stop {
                    net::request_stop();
                    return false;
                }
                return true;
            }
            st.history_idx = -1;
            st.draft_input.clear();
            st.input.clear();
            continue;
        }
        if key >= 32 && key <= 126 && st.input.len < 158 {
            st.history_idx = -1;
            st.input.push(key as u8);
        }
    }
    return false;
}

fn render(st: State&, cfg: config::Config&, online: i32, ticks: i64) {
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
    update_perf(st, ticks, now);
    if !st.dirty && (now - st.last_render) < 300000000 {
        return;
    }
    st.dirty = false;
    st.last_render = now;

    g_tui_up_buf.clear();
    format_uptime((now - st.start_ns) / 1000000000, g_tui_up_buf);

    if g_tui_proto_buf.len == 0 {
        format_protocol_banner(g_tui_proto_buf);
    }

    g_tui_perf_buf.clear();
    let display_mspt = if st.has_work_mspt { st.work_mspt_x10 } else { st.mspt_x10 };
    format_perf_stats(display_mspt, st.tps_x10, g_tui_perf_buf);

    g_tui_frame_buf.clear();
    // Home cursor
    push_ansi(g_tui_frame_buf, "[H");

    // Header Line 1: title + canonical Java 26.3 (777) | Bedrock 26.66 (2225) banner
    push_ansi(g_tui_frame_buf, "[1;38;5;219m");
    g_tui_frame_buf.append("⬢ LivingWorld");
    push_ansi(g_tui_frame_buf, "[0;38;5;240m");
    g_tui_frame_buf.append("  ");
    g_tui_frame_buf.append(g_tui_proto_buf);
    push_ansi(g_tui_frame_buf, "[0m");
    push_ansi(g_tui_frame_buf, "[K");
    g_tui_frame_buf.append("\r\n");

    // Header Line 2: stats + TPS/MSPT + uptime
    push_ansi(g_tui_frame_buf, "[38;5;117m");
    g_tui_frame_buf.append("Java ");
    config::format_host_port(cfg.java.bind, cfg.java.port, g_tui_frame_buf);
    g_tui_frame_buf.append("   Bedrock ");
    config::format_host_port(cfg.bedrock.bind, cfg.bedrock.port, g_tui_frame_buf);
    g_tui_frame_buf.append("   ");
    push_ansi(g_tui_frame_buf, "[38;5;78m");
    format(g_tui_frame_buf, online, " online   ", g_tui_perf_buf);
    push_ansi(g_tui_frame_buf, "[38;5;240m");
    format(g_tui_frame_buf, "   uptime ", g_tui_up_buf, "   (type 'help', 'stop' to quit)");
    push_ansi(g_tui_frame_buf, "[0m");
    push_ansi(g_tui_frame_buf, "[K");
    g_tui_frame_buf.append("\r\n");

    // Header Line 3: horizontal rule (exact LivingWorld dim 240)
    push_ansi(g_tui_frame_buf, "[38;5;240m");
    let rule_w = if st.width > 0 && st.width <= 300 { st.width } else { 80 };
    for _ in rule_w {
        g_tui_frame_buf.append("─");
    }
    push_ansi(g_tui_frame_buf, "[0m");
    push_ansi(g_tui_frame_buf, "[K");
    g_tui_frame_buf.append("\r\n");

    // Log viewport (height - 4 lines, min 3 — exact LivingWorld layout)
    let vp_h: i64 = if st.height > 7 { st.height - 4 } else { 3 };
    let total = logging::line_count();
    let max_scroll = if total > vp_h { total - vp_h } else { 0 };
    if st.scroll_offset > max_scroll { st.scroll_offset = max_scroll; }

    let end_idx = total - st.scroll_offset;
    let start_idx = if end_idx > vp_h { end_idx - vp_h } else { 0 };
    let max_cols: i64 = if st.width > 1 { st.width - 1 } else { 79 };

    var row: i64 = 0;
    var idx = start_idx;
    while row < vp_h {
        if idx < end_idx {
            g_tui_line_buf.clear();
            logging::get_line(idx, g_tui_line_buf);
            append_ansi_trunc(g_tui_frame_buf, g_tui_line_buf, max_cols);
            push_ansi(g_tui_frame_buf, "[0m");
            idx++;
        }
        push_ansi(g_tui_frame_buf, "[K");
        g_tui_frame_buf.append("\r\n");
        row++;
    }

    // Bottom Line: interactive command input bar (exact Charm bubbles/textinput style), clipped to terminal width
    let max_input_cols: i64 = if max_cols > 3 { max_cols - 3 } else { 1 };
    g_tui_frame_buf.append("❯ ");
    if st.input.len == 0 {
        // Focused empty placeholder with reverse-video cursor on first character
        push_ansi(g_tui_frame_buf, "[7m");
        g_tui_frame_buf.push('c');
        push_ansi(g_tui_frame_buf, "[0;38;5;240m");
        append_ansi_trunc(g_tui_frame_buf, "ommand… (help, list, say <text>, stop)", max_input_cols);
        push_ansi(g_tui_frame_buf, "[0m");
    } else {
        var in_start = if st.input.len > max_input_cols { st.input.len - max_input_cols } else { 0 };
        while in_start < st.input.len && (st.input[in_start] & 0xC0) == 0x80 {
            in_start++;
        }
        append_ansi_trunc(g_tui_frame_buf, st.input[in_start..], max_input_cols);
        push_ansi(g_tui_frame_buf, "[7m ");
        push_ansi(g_tui_frame_buf, "[0m");
    }
    push_ansi(g_tui_frame_buf, "[K");

    net::tui_write(g_tui_frame_buf);
}
