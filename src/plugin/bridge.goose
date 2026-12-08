// Native C99 Extension IPC Bridge FFI wrappers (`src/native/lw_ext_bridge.c`).
//
// Public invariants:
// - Hard DAG rule: zero imports from any other `src/` package (stdlib only).
// - Opaque generation-tagged `i32` handles only; never exposes raw C pointers to callers.
// - Bounds-checks all frame lengths against `BRIDGE_MAX_FRAME_BYTES` (16 KiB) before crossing FFI.
// - Zero dynamic allocation when no extension host sessions are created.
namespace plugin;

import std;

// ==================== ABI & Capacity Constants ====================

const BRIDGE_ABI_VERSION:            u32 = 1;
const BRIDGE_MAX_HOSTS:              u32 = 16;
const BRIDGE_RING_CAP:               u32 = 64;
const BRIDGE_MAX_FRAME_BYTES:        i64 = 16384;
const BRIDGE_FRAME_HEADER_BYTES:     i64 = 4;
const BRIDGE_MAX_CMDLINE_BYTES:      i64 = 4096;
const BRIDGE_MAX_WORKDIR_BYTES:      i64 = 1024;
const BRIDGE_CIRCUIT_FAIL_THRESHOLD: u32 = 3;
const BRIDGE_CIRCUIT_COOLDOWN_MS:    u64 = 30000;

// ==================== Active Host Transport Kinds ====================

const BRIDGE_TRANSPORT_NONE:  i32 = 0;
const BRIDGE_TRANSPORT_STDIO: i32 = 1;
const BRIDGE_TRANSPORT_TCP:   i32 = 2;

// ==================== Host Lifecycle & Circuit States ====================

const BRIDGE_STATE_STOPPED:      i32 = 0;
const BRIDGE_STATE_STARTING:     i32 = 1;
const BRIDGE_STATE_READY:        i32 = 2;
const BRIDGE_STATE_CIRCUIT_OPEN: i32 = 3;

// ==================== Status & Error Codes ====================

const BRIDGE_OK:                   i32 = 0;
const BRIDGE_ERR_INVALID_ARG:      i32 = -1;
const BRIDGE_ERR_INVALID_HANDLE:   i32 = -2;
const BRIDGE_ERR_HOST_TABLE_FULL:  i32 = -3;
const BRIDGE_ERR_OUT_OF_MEMORY:    i32 = -4;
const BRIDGE_ERR_RING_FULL:        i32 = -5;
const BRIDGE_ERR_RING_EMPTY:       i32 = -6;
const BRIDGE_ERR_FRAME_TOO_LARGE:  i32 = -7;
const BRIDGE_ERR_BUFFER_TOO_SMALL: i32 = -8;
const BRIDGE_ERR_CIRCUIT_OPEN:     i32 = -9;
const BRIDGE_ERR_SPAWN_FAILED:     i32 = -10;
const BRIDGE_ERR_IO:               i32 = -11;
const BRIDGE_ERR_NOT_RUNNING:      i32 = -12;
const BRIDGE_ERR_ALREADY_RUNNING:  i32 = -13;
const BRIDGE_ERR_EOF:              i32 = -14;

// ==================== Raw C99 FFI Declarations ====================

extern fn ext_abi_version_raw() -> u32 = "lw_ext_abi_version";
extern fn ext_host_create_raw(provider_kind: u8) -> i32 = "lw_ext_host_create";
extern fn ext_host_destroy_raw(handle: i32) -> i32 = "lw_ext_host_destroy";
extern fn ext_host_push_outbound_raw(handle: i32, data: const u8&, len: u32) -> i32 = "lw_ext_host_push_outbound";
extern fn ext_host_pop_outbound_raw(handle: i32, out_buf: u8&, out_cap: u32, out_len: u32&) -> i32 = "lw_ext_host_pop_outbound";
extern fn ext_host_push_inbound_raw(handle: i32, data: const u8&, len: u32) -> i32 = "lw_ext_host_push_inbound";
extern fn ext_host_pop_inbound_raw(handle: i32, out_buf: u8&, out_cap: u32, out_len: u32&) -> i32 = "lw_ext_host_pop_inbound";
extern fn ext_host_record_failure_raw(handle: i32, now_ms: u64) -> i32 = "lw_ext_host_record_failure";
extern fn ext_host_record_success_raw(handle: i32) -> i32 = "lw_ext_host_record_success";
extern fn ext_host_is_healthy_raw(handle: i32, now_ms: u64) -> i32 = "lw_ext_host_is_healthy";
extern fn ext_host_get_state_raw(handle: i32) -> i32 = "lw_ext_host_get_state";
extern fn ext_host_set_state_raw(handle: i32, state: u8) -> i32 = "lw_ext_host_set_state";
extern fn ext_host_spawn_stdio_bytes_raw(handle: i32, cmdline: const u8&, cmd_len: u32, workdir: const u8&, wd_len: u32) -> i32 = "lw_ext_host_spawn_stdio_bytes";
extern fn ext_host_connect_tcp_raw(handle: i32, port: u16) -> i32 = "lw_ext_host_connect_tcp";
extern fn ext_host_poll_io_raw(handle: i32, max_frames: u32) -> i32 = "lw_ext_host_poll_io";
extern fn ext_host_is_alive_raw(handle: i32) -> i32 = "lw_ext_host_is_alive";
extern fn ext_host_stop_process_raw(handle: i32) -> i32 = "lw_ext_host_stop_process";
extern fn ext_host_last_error_raw(handle: i32) -> i32 = "lw_ext_host_last_error";
extern fn ext_host_transport_kind_raw(handle: i32) -> i32 = "lw_ext_host_transport_kind";
extern fn ext_validate_wire_frame_raw(wire: const u8&, wire_len: u32, out_len: u32&) -> i32 = "lw_ext_validate_wire_frame";

// ==================== Safe Goose Wrappers ====================

fn lw_ext_abi_version() -> u32 {
    return ext_abi_version_raw();
}

fn lw_ext_host_create(provider_kind: u8) -> i32 {
    return ext_host_create_raw(provider_kind);
}

fn lw_ext_host_destroy(handle: i32) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    return ext_host_destroy_raw(handle);
}

fn lw_ext_host_push_outbound(handle: i32, payload: const u8[:]) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    if payload.len > BRIDGE_MAX_FRAME_BYTES { return BRIDGE_ERR_FRAME_TOO_LARGE; }
    if payload.len == 0 {
        let empty: u8 = 0;
        return ext_host_push_outbound_raw(handle, empty, 0);
    }
    return ext_host_push_outbound_raw(handle, payload[0], payload.len as! u32);
}

fn lw_ext_host_pop_outbound(handle: i32, out: u8[>..]&) -> i32 {
    out.clear();
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    var scratch: u8[16384] = [0; 16384];
    var out_len: u32       = 0;
    let rc = ext_host_pop_outbound_raw(handle, scratch[0], BRIDGE_MAX_FRAME_BYTES as! u32, out_len);
    if rc != BRIDGE_OK { return rc; }
    let n = out_len as i64;
    if n < 0 || n > BRIDGE_MAX_FRAME_BYTES { return BRIDGE_ERR_FRAME_TOO_LARGE; }
    if n > 0 { out.append(scratch[..n]); }
    return BRIDGE_OK;
}

fn lw_ext_host_push_inbound(handle: i32, payload: const u8[:]) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    if payload.len > BRIDGE_MAX_FRAME_BYTES { return BRIDGE_ERR_FRAME_TOO_LARGE; }
    if payload.len == 0 {
        let empty: u8 = 0;
        return ext_host_push_inbound_raw(handle, empty, 0);
    }
    return ext_host_push_inbound_raw(handle, payload[0], payload.len as! u32);
}

fn lw_ext_host_pop_inbound(handle: i32, out: u8[>..]&) -> i32 {
    out.clear();
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    var scratch: u8[16384] = [0; 16384];
    var out_len: u32       = 0;
    let rc = ext_host_pop_inbound_raw(handle, scratch[0], BRIDGE_MAX_FRAME_BYTES as! u32, out_len);
    if rc != BRIDGE_OK { return rc; }
    let n = out_len as i64;
    if n < 0 || n > BRIDGE_MAX_FRAME_BYTES { return BRIDGE_ERR_FRAME_TOO_LARGE; }
    if n > 0 { out.append(scratch[..n]); }
    return BRIDGE_OK;
}

fn lw_ext_host_record_failure(handle: i32, now_ms: u64) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    return ext_host_record_failure_raw(handle, now_ms);
}

fn lw_ext_host_record_success(handle: i32) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    return ext_host_record_success_raw(handle);
}

fn lw_ext_host_is_healthy(handle: i32, now_ms: u64) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    return ext_host_is_healthy_raw(handle, now_ms);
}

fn lw_ext_host_get_state(handle: i32) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    return ext_host_get_state_raw(handle);
}

fn lw_ext_host_set_state(handle: i32, state: u8) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    return ext_host_set_state_raw(handle, state);
}

fn lw_ext_host_spawn_stdio(handle: i32, cmdline: const u8[:], workdir: const u8[:]) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    if cmdline.len <= 0 || cmdline.len > BRIDGE_MAX_CMDLINE_BYTES { return BRIDGE_ERR_INVALID_ARG; }
    if workdir.len < 0 || workdir.len > BRIDGE_MAX_WORKDIR_BYTES { return BRIDGE_ERR_INVALID_ARG; }
    let empty: u8 = 0;
    if workdir.len == 0 {
        return ext_host_spawn_stdio_bytes_raw(handle, cmdline[0], cmdline.len as! u32, empty, 0);
    }
    return ext_host_spawn_stdio_bytes_raw(handle, cmdline[0], cmdline.len as! u32, workdir[0], workdir.len as! u32);
}

fn lw_ext_host_connect_tcp(handle: i32, port: u16) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    if port == 0 { return BRIDGE_ERR_INVALID_ARG; }
    return ext_host_connect_tcp_raw(handle, port);
}

fn lw_ext_host_poll_io(handle: i32, max_frames: u32) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    return ext_host_poll_io_raw(handle, max_frames);
}

fn lw_ext_host_is_alive(handle: i32) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    return ext_host_is_alive_raw(handle);
}

fn lw_ext_host_stop_process(handle: i32) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    return ext_host_stop_process_raw(handle);
}

fn lw_ext_host_last_error(handle: i32) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    return ext_host_last_error_raw(handle);
}

fn lw_ext_host_transport_kind(handle: i32) -> i32 {
    if handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    return ext_host_transport_kind_raw(handle);
}

fn lw_ext_validate_wire_frame(wire: const u8[:], out_len: u32&) -> i32 {
    out_len = 0;
    if wire.len < BRIDGE_FRAME_HEADER_BYTES { return BRIDGE_ERR_INVALID_ARG; }
    if wire.len > 1048576 { return BRIDGE_ERR_FRAME_TOO_LARGE; }
    return ext_validate_wire_frame_raw(wire[0], wire.len as! u32, out_len);
}

fn lw_ext_encode_wire_frame(payload: const u8[:], out: u8[>..]&) -> i32 {
    out.clear();
    if payload.len <= 0 { return BRIDGE_ERR_INVALID_ARG; }
    if payload.len > BRIDGE_MAX_FRAME_BYTES { return BRIDGE_ERR_FRAME_TOO_LARGE; }
    if payload[payload.len - 1] == 10 { return BRIDGE_ERR_INVALID_ARG; }
    let n = payload.len as! u32;
    var hdr: u8[4] = [
        (n & 255) as u8,
        ((n >> 8) & 255) as u8,
        ((n >> 16) & 255) as u8,
        ((n >> 24) & 255) as u8,
    ];
    out.append(hdr[..]);
    out.append(payload);
    return BRIDGE_OK;
}

fn bridge_state_name(state: i32) -> const u8[:] {
    if state == BRIDGE_STATE_STOPPED { return "stopped"; }
    if state == BRIDGE_STATE_STARTING { return "starting"; }
    if state == BRIDGE_STATE_READY { return "ready"; }
    if state == BRIDGE_STATE_CIRCUIT_OPEN { return "circuit_open"; }
    return "unknown";
}

fn bridge_transport_name(kind: i32) -> const u8[:] {
    if kind == BRIDGE_TRANSPORT_NONE { return "none"; }
    if kind == BRIDGE_TRANSPORT_STDIO { return "stdio"; }
    if kind == BRIDGE_TRANSPORT_TCP { return "tcp"; }
    return "unknown";
}

// ==================== Live Sidecar Event Dispatch & Action Queue (EXT-01 / EXT-04) ====================

const SIDECAR_ACT_NONE:         u8  = 0;
const SIDECAR_ACT_RUN_COMMAND:  u8  = 1;
const SIDECAR_ACT_SEND_MESSAGE: u8  = 2;
const SIDECAR_ACT_SET_BLOCK:    u8  = 3;
const SIDECAR_ACT_SPAWN_ENTITY: u8  = 4;
const SIDECAR_MAX_LIVE_HOSTS:   i64 = 16;
const SIDECAR_MAX_ACTIONS:      i64 = 64;
const SIDECAR_CHAT_WAIT_NS:     i64 = 25000000;

struct SidecarAction {
    kind:   u8        = SIDECAR_ACT_NONE,
    text:   u8[..256] = "",
    target: u8[..64]  = "",
    x:      i32       = 0,
    y:      i32       = 64,
    z:      i32       = 0,
    dim:    i32       = 0,
}

var g_live_sidecar_handles:    i32[..SIDECAR_MAX_LIVE_HOSTS]        = [];
var g_pending_sidecar_actions: SidecarAction[..SIDECAR_MAX_ACTIONS] = [];
var g_sidecar_rpc_seq:         u64                                  = 10;

fn bridge_register_live_host(handle: i32) {
    if handle <= 0 { return; }
    for i in g_live_sidecar_handles.len {
        if g_live_sidecar_handles[i] == handle { return; }
    }
    if g_live_sidecar_handles.len < SIDECAR_MAX_LIVE_HOSTS {
        g_live_sidecar_handles.push(handle);
    }
}

fn bridge_unregister_live_host(handle: i32) {
    var i: i64 = 0;
    while i < g_live_sidecar_handles.len {
        if g_live_sidecar_handles[i] == handle {
            let last = g_live_sidecar_handles.len - 1;
            if i != last { g_live_sidecar_handles[i] = g_live_sidecar_handles[last]; }
            let _ = g_live_sidecar_handles.pop();
            continue;
        }
        i += 1;
    }
}

fn bridge_clear_live_hosts() {
    g_live_sidecar_handles.clear();
    g_pending_sidecar_actions.clear();
}

fn bridge_has_sidecar_actions() -> bool {
    return g_pending_sidecar_actions.len > 0;
}

fn bridge_drain_sidecar_actions(out: SidecarAction[>..]&) -> i64 {
    let n = g_pending_sidecar_actions.len;
    for i in n {
        out.push(g_pending_sidecar_actions[i]);
    }
    g_pending_sidecar_actions.clear();
    return n;
}

fn br_append_json_escaped(out: u8[>..]&, s: const u8[:]) {
    for i in s.len {
        let c = s[i];
        if c == 34 { out.append("\\\""); }
        else if c == 92 { out.append("\\\\"); }
        else if c == 10 { out.append("\\n"); }
        else if c == 13 { out.append("\\r"); }
        else if c == 9 { out.append("\\t"); }
        else if c >= 32 { out.push(c); }
    }
}

fn bridge_build_load_addon_json(addon_path: const u8[:], out: u8[>..]&) -> u64 {
    out.clear();
    g_sidecar_rpc_seq += 1;
    format(out, "{\"abi\":1,\"type\":\"load_addon\",\"seq\":", g_sidecar_rpc_seq, ",\"provider\":\"lw.host\",\"body\":{\"path\":\"");
    br_append_json_escaped(out, addon_path);
    out.append("\"}}");
    return g_sidecar_rpc_seq;
}

fn bridge_build_chat_event_json(actor: const u8[:], message: const u8[:], out: u8[>..]&) -> u64 {
    out.clear();
    g_sidecar_rpc_seq += 1;
    format(out, "{\"abi\":1,\"type\":\"dispatch_event\",\"seq\":", g_sidecar_rpc_seq, ",\"provider\":\"lw.host\",\"body\":{\"event\":\"chatSend\",\"phase\":\"both\",\"payload\":{\"sender\":{\"id\":\"");
    br_append_json_escaped(out, actor);
    out.append("\",\"name\":\"");
    br_append_json_escaped(out, actor);
    out.append("\"},\"message\":\"");
    br_append_json_escaped(out, message);
    out.append("\"}}}");
    return g_sidecar_rpc_seq;
}

fn br_ws(c: u8) -> bool {
    return c == 32 || c == 9 || c == 10 || c == 13;
}

fn br_skip_ws(src: const u8[:], pos: i64) -> i64 {
    var i = pos;
    while i < src.len && br_ws(src[i]) { i += 1; }
    return i;
}

fn br_parse_json_str_256(src: const u8[:], pos: i64, out: u8[..256]&, next_out: i64&) -> bool {
    var i = br_skip_ws(src, pos);
    if i >= src.len || src[i] != 34 { return false; }
    i += 1;
    out.clear();
    while i < src.len {
        let c = src[i];
        if c == 34 {
            next_out = i + 1;
            return true;
        }
        if c == 92 {
            i += 1;
            if i >= src.len { return false; }
            var e = src[i];
            if e == 110 { e = 10; }
            else if e == 114 { e = 13; }
            else if e == 116 { e = 9; }
            if out.len < 256 { out.push(e); }
            i += 1;
            continue;
        }
        if out.len < 256 { out.push(c); }
        i += 1;
    }
    return false;
}

fn br_parse_json_int(src: const u8[:], pos: i64, val_out: i32&, next_out: i64&) -> bool {
    var i = br_skip_ws(src, pos);
    if i >= src.len { return false; }
    var neg = false;
    if src[i] == 45 { neg = true; i += 1; }
    if i >= src.len || src[i] < 48 || src[i] > 57 { return false; }
    var acc: i64 = 0;
    while i < src.len && src[i] >= 48 && src[i] <= 57 {
        let d: i64 = src[i] - 48;
        if acc <= 200000000 { acc = acc * 10 + d; }
        i += 1;
    }
    if i < src.len && src[i] == 46 {
        i += 1;
        while i < src.len && src[i] >= 48 && src[i] <= 57 { i += 1; }
    }
    if neg { acc = -acc; }
    val_out = acc as i32;
    next_out = i;
    return true;
}

fn br_skip_json_val(src: const u8[:], pos: i64) -> i64 {
    var i = br_skip_ws(src, pos);
    if i >= src.len { return src.len; }
    if src[i] == 34 {
        var tmp: u8[..256] = "";
        var nx:  i64       = i;
        if br_parse_json_str_256(src, i, tmp, nx) { return nx; }
        return src.len;
    }
    if src[i] == 123 || src[i] == 91 {
        var depth: i32 = 0;
        var in_s = false;
        while i < src.len {
            let c = src[i];
            if in_s {
                if c == 92 { i += 2; continue; }
                if c == 34 { in_s = false; }
            } else if c == 34 {
                in_s = true;
            } else if c == 123 || c == 91 {
                depth += 1;
            } else if c == 125 || c == 93 {
                depth -= 1;
                if depth == 0 { return i + 1; }
            }
            i += 1;
        }
        return src.len;
    }
    while i < src.len && !br_ws(src[i]) && src[i] != 44 && src[i] != 125 && src[i] != 93 { i += 1; }
    return i;
}

fn br_find_key_in_slice(src: const u8[:], start: i64, end: i64, key_lit: const u8[:]) -> i64 {
    if key_lit.len == 0 || end - start < key_lit.len + 3 { return -1; }
    var i = start;
    while i + key_lit.len + 2 < end {
        if src[i] == 34 && src[i + 1 + key_lit.len] == 34 {
            var eq = true;
            for k in key_lit.len {
                if src[i + 1 + k] != key_lit[k] { eq = false; break; }
            }
            if eq {
                let after = br_skip_ws(src, i + 2 + key_lit.len);
                if after < end && src[after] == 58 {
                    return br_skip_ws(src, after + 1);
                }
            }
        }
        i += 1;
    }
    return -1;
}

fn br_slice_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len { if a[i] != b[i] { return false; } }
    return true;
}

fn br_object_field(src: const u8[:], start: i64, key: const u8[:]) -> i64 {
    var pos = br_skip_ws(src, start);
    if pos >= src.len || src[pos] != 123 { return -1; }
    pos += 1;
    var name: u8[..256] = "";
    while pos < src.len {
        if !br_parse_json_str_256(src, pos, name, pos) { return -1; }
        pos = br_skip_ws(src, pos);
        if pos >= src.len || src[pos] != 58 { return -1; }
        pos = br_skip_ws(src, pos + 1);
        if br_slice_eq(name, key) { return pos; }
        pos = br_skip_ws(src, br_skip_json_val(src, pos));
        if pos >= src.len || src[pos] != 44 { return -1; }
        pos += 1;
    }
    return -1;
}

fn br_field_is(src: const u8[:], pos: i64, value: const u8[:]) -> bool {
    return pos >= 0 && pos < src.len && br_slice_eq(src[pos..br_skip_json_val(src, pos)], value);
}

fn br_reply_type(frame: const u8[:], seq: u64) -> i64 {
    if frame.len > BRIDGE_MAX_FRAME_BYTES || !br_field_is(frame, br_object_field(frame, 0, "abi"), "1") { return -1; }
    var seq_text: u8[>..] = [];
    format(seq_text, seq);
    if !br_field_is(frame, br_object_field(frame, 0, "seq"), seq_text) { return -1; }
    return br_object_field(frame, 0, "type");
}

// Returns 1 for a successful load, -1 for a rejected load, and 0 for unrelated replies.
fn bridge_load_addon_reply(frame: const u8[:], seq: u64) -> i32 {
    let type_pos = br_reply_type(frame, seq);
    if br_field_is(frame, type_pos, "\"error\"") { return -1; }
    if !br_field_is(frame, type_pos, "\"load_addon_result\"") { return 0; }
    let body = br_object_field(frame, 0, "body");
    return if body >= 0 && br_field_is(frame, br_object_field(frame, body, "ok"), "true") { 1 } else { -1 };
}

fn br_copy_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn br_copy_256(dst: u8[..256]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 256 { src.len } else { 256 };
    for i in n { dst.push(src[i]); }
}

fn br_parse_dim_name(name: const u8[:]) -> i32 {
    if br_slice_eq(name, "minecraft:the_nether") || br_slice_eq(name, "minecraft:nether") || br_slice_eq(name, "nether") {
        return -1;
    }
    if br_slice_eq(name, "minecraft:the_end") || br_slice_eq(name, "minecraft:end") || br_slice_eq(name, "end") {
        return 1;
    }
    return 0;
}

fn br_parse_action_obj(frame: const u8[:], obj_start: i64, obj_end: i64) -> bool {
    if g_pending_sidecar_actions.len >= SIDECAR_MAX_ACTIONS { return false; }
    var act_type: u8[..256] = "";
    var nx:       i64       = 0;
    var tpos = br_find_key_in_slice(frame, obj_start, obj_end, "type");
    if tpos < 0 { tpos = br_find_key_in_slice(frame, obj_start, obj_end, "kind"); }
    if tpos < 0 || !br_parse_json_str_256(frame, tpos, act_type, nx) { return false; }

    var act = SidecarAction {};
    var tmp: u8[..256] = "";
    let dim_pos = br_find_key_in_slice(frame, obj_start, obj_end, "dimension");
    if dim_pos >= 0 && br_parse_json_str_256(frame, dim_pos, tmp, nx) {
        act.dim = br_parse_dim_name(tmp);
    }

    if br_slice_eq(act_type, "run_command") || br_slice_eq(act_type, "runCommand") {
        let cpos = br_find_key_in_slice(frame, obj_start, obj_end, "command");
        if cpos < 0 || !br_parse_json_str_256(frame, cpos, act.text, nx) || act.text.len == 0 { return false; }
        act.kind = SIDECAR_ACT_RUN_COMMAND;
        g_pending_sidecar_actions.push(act);
        return true;
    }
    if br_slice_eq(act_type, "send_message") || br_slice_eq(act_type, "sendMessage") {
        let mpos = br_find_key_in_slice(frame, obj_start, obj_end, "message");
        if mpos < 0 || !br_parse_json_str_256(frame, mpos, act.text, nx) || act.text.len == 0 { return false; }
        let trg_pos = br_find_key_in_slice(frame, obj_start, obj_end, "target");
        if trg_pos >= 0 && br_parse_json_str_256(frame, trg_pos, tmp, nx) { br_copy_64(act.target, tmp); }
        act.kind = SIDECAR_ACT_SEND_MESSAGE;
        g_pending_sidecar_actions.push(act);
        return true;
    }
    if br_slice_eq(act_type, "set_block") || br_slice_eq(act_type, "setBlock") {
        var bpos = br_find_key_in_slice(frame, obj_start, obj_end, "block_id");
        if bpos < 0 { bpos = br_find_key_in_slice(frame, obj_start, obj_end, "block"); }
        if bpos < 0 || !br_parse_json_str_256(frame, bpos, act.text, nx) || act.text.len == 0 { return false; }
        let lpos = br_find_key_in_slice(frame, obj_start, obj_end, "location");
        let lo_s = if lpos >= 0 { lpos } else { obj_start };
        let lo_e = if lpos >= 0 { br_skip_json_val(frame, lpos) } else { obj_end };
        let xp = br_find_key_in_slice(frame, lo_s, lo_e, "x");
        let yp = br_find_key_in_slice(frame, lo_s, lo_e, "y");
        let zp = br_find_key_in_slice(frame, lo_s, lo_e, "z");
        if xp < 0 || yp < 0 || zp < 0 { return false; }
        var vx: i32 = 0;
        var vy: i32 = 0;
        var vz: i32 = 0;
        if !br_parse_json_int(frame, xp, vx, nx) || !br_parse_json_int(frame, yp, vy, nx) || !br_parse_json_int(frame, zp, vz, nx) {
            return false;
        }
        act.x = vx;
        act.y = vy;
        act.z = vz;
        act.kind = SIDECAR_ACT_SET_BLOCK;
        g_pending_sidecar_actions.push(act);
        return true;
    }
    if br_slice_eq(act_type, "spawn_entity") || br_slice_eq(act_type, "spawnEntity") {
        var epos = br_find_key_in_slice(frame, obj_start, obj_end, "type_id");
        if epos < 0 { epos = br_find_key_in_slice(frame, obj_start, obj_end, "entity"); }
        if epos < 0 { epos = br_find_key_in_slice(frame, obj_start, obj_end, "typeId"); }
        if epos < 0 || !br_parse_json_str_256(frame, epos, act.text, nx) || act.text.len == 0 { return false; }
        let lpos = br_find_key_in_slice(frame, obj_start, obj_end, "location");
        let lo_s = if lpos >= 0 { lpos } else { obj_start };
        let lo_e = if lpos >= 0 { br_skip_json_val(frame, lpos) } else { obj_end };
        let xp = br_find_key_in_slice(frame, lo_s, lo_e, "x");
        let yp = br_find_key_in_slice(frame, lo_s, lo_e, "y");
        let zp = br_find_key_in_slice(frame, lo_s, lo_e, "z");
        if xp >= 0 { let _ = br_parse_json_int(frame, xp, act.x, nx); }
        if yp >= 0 { let _ = br_parse_json_int(frame, yp, act.y, nx); }
        if zp >= 0 { let _ = br_parse_json_int(frame, zp, act.z, nx); }
        act.kind = SIDECAR_ACT_SPAWN_ENTITY;
        g_pending_sidecar_actions.push(act);
        return true;
    }
    return false;
}

// Parses an ABI v1 inbound sidecar JSON frame, detecting cancellation and queuing valid actions.
fn bridge_parse_inbound_frame(frame: const u8[:], out_cancelled: bool&) -> i32 {
    out_cancelled = false;
    if frame.len < 2 || frame.len > BRIDGE_MAX_FRAME_BYTES { return 0; }
    var cpos = br_find_key_in_slice(frame, 0, frame.len, "cancelled");
    if cpos < 0 { cpos = br_find_key_in_slice(frame, 0, frame.len, "cancel"); }
    if cpos >= 0 && cpos + 4 <= frame.len
        && frame[cpos] == 116 && frame[cpos + 1] == 114 && frame[cpos + 2] == 117 && frame[cpos + 3] == 101 {
        out_cancelled = true;
    }

    let apos = br_find_key_in_slice(frame, 0, frame.len, "actions");
    if apos < 0 || apos >= frame.len || frame[apos] != 91 { return 0; }
    let aend = br_skip_json_val(frame, apos);
    var queued: i32 = 0;
    var pos:    i64 = apos + 1;
    while pos < aend {
        pos = br_skip_ws(frame, pos);
        if pos >= aend || frame[pos] == 93 { break; }
        if frame[pos] == 123 {
            let oend = br_skip_json_val(frame, pos);
            if oend > pos && oend <= aend {
                if br_parse_action_obj(frame, pos, oend) { queued += 1; }
                pos = oend;
            } else {
                break;
            }
        } else {
            pos = br_skip_json_val(frame, pos);
        }
        pos = br_skip_ws(frame, pos);
        if pos < aend && frame[pos] == 44 { pos += 1; }
    }
    return queued;
}

// Forwards a player chat message to all live sidecar hosts before broadcast (EXT-01).
// Returns false if any sidecar cancels the chat event (e.g. `!prefix` commands).
fn bridge_dispatch_chat_event(actor: const u8[:], message: const u8[:]) -> bool {
    if g_live_sidecar_handles.len == 0 { return true; }
    var req:   u8[>..] = [];
    var reply: u8[>..] = [];
    let seq = bridge_build_chat_event_json(actor, message, req);
    var cancelled_any = false;
    for i in g_live_sidecar_handles.len {
        let h = g_live_sidecar_handles[i];
        if h <= 0 || lw_ext_host_is_alive(h) <= 0 { continue; }
        if lw_ext_host_push_outbound(h, req) != BRIDGE_OK { continue; }
        var got_reply = false;
        let start_ns = clock_ns();
        while clock_ns() - start_ns < SIDECAR_CHAT_WAIT_NS {
            if lw_ext_host_poll_io(h, 4) < 0 { break; }
            reply.clear();
            while lw_ext_host_pop_inbound(h, reply) == BRIDGE_OK {
                var cflag = false;
                let _ = bridge_parse_inbound_frame(reply, cflag);
                let type_pos = br_reply_type(reply, seq);
                if br_field_is(reply, type_pos, "\"dispatch_event_result\"") || br_field_is(reply, type_pos, "\"event_result\"") {
                    if cflag { cancelled_any = true; }
                    got_reply = true;
                }
                reply.clear();
            }
            if got_reply { break; }
            sleep_ms(1);
        }
    }
    return !cancelled_any;
}
