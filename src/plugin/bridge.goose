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
const BRIDGE_CIRCUIT_FAIL_THRESHOLD: u32 = 3;
const BRIDGE_CIRCUIT_COOLDOWN_MS:    u64 = 30000;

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

fn bridge_state_name(state: i32) -> const u8[:] {
    if state == BRIDGE_STATE_STOPPED { return "stopped"; }
    if state == BRIDGE_STATE_STARTING { return "starting"; }
    if state == BRIDGE_STATE_READY { return "ready"; }
    if state == BRIDGE_STATE_CIRCUIT_OPEN { return "circuit_open"; }
    return "unknown";
}
