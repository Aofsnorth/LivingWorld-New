// Milestone 4 Bedrock Script API Runtime foundation (`@minecraft/server` 2.x).
// Hard DAG rule: leaf `plugin` package only (`std`, `plugin.types`, `plugin.manifest`,
// `plugin.bedrock_addon`, `plugin.bridge`, `plugin.security`); ZERO cross-layer `src/` imports, zero heap.
// All event subscriptions, interval registrations, and ABI v1 IPC dispatches are capability-gated.
namespace plugin;

import std;
import plugin.types;
import plugin.manifest;
import plugin.bedrock_addon;
import plugin.bridge;
import plugin.security;

// ==================== Archive, Script API & IPC Constants ====================

const BSR_ARCHIVE_UNKNOWN: u8 = 0;
const BSR_ARCHIVE_MCPACK:  u8 = 1;
const BSR_ARCHIVE_MCADDON: u8 = 2;

const BSR_SCRIPT_API_MIN_MAJOR: u16 = 2;
const BSR_MAX_SUBSCRIPTIONS:    i64 = 32;
const BSR_MAX_INTERVALS:        i64 = 16;
const BSR_IPC_HEADER_BYTES:     i64 = 16;
const BSR_MAX_IPC_FRAME:        i64 = 1024;
const BSR_MAX_IPC_PAYLOAD:      i64 = 1008;
const BSR_MAX_PATH_LEN:         i64 = 128;
const BSR_U32_MAX:              u32 = 0xFFFFFFFF;
const BSR_U64_MAX:              u64 = 0xFFFFFFFFFFFFFFFF;

const BSR_PHASE_BEFORE: u8 = 0;
const BSR_PHASE_AFTER:  u8 = 1;

const BSR_EVT_CHAT_SEND:          u16 = 1;
const BSR_EVT_PLAYER_BREAK_BLOCK: u16 = 2;
const BSR_EVT_PLAYER_PLACE_BLOCK: u16 = 3;
const BSR_EVT_ENTITY_HIT_ENTITY:  u16 = 4;
const BSR_EVT_PLAYER_JOIN:        u16 = 5;
const BSR_EVT_PLAYER_LEAVE:       u16 = 6;
const BSR_EVT_ITEM_USE:           u16 = 7;
const BSR_EVT_COMMAND_EXEC:       u16 = 8;

const BSR_OP_EVENT_BEFORE:  u8  = 1;
const BSR_OP_EVENT_AFTER:   u8  = 2;
const BSR_OP_INTERVAL_TICK: u8  = 3;
const BSR_OP_HOST_COMMAND:  u8  = 4;
const BSR_FLAG_CANCELLABLE: u16 = 1;

// ==================== Pack Archive Descriptor & Runtime Structs ====================

struct BedrockPackArchive {
    archive_kind:     u8                   = BSR_ARCHIVE_UNKNOWN,
    path:             u8[..128]            = "",
    behavior_pack:    BedrockAddonManifest = BedrockAddonManifest {},
    resource_pack:    BedrockAddonManifest = BedrockAddonManifest {},
    has_bp:           bool                 = false,
    has_rp:           bool                 = false,
    script_api_major: u16                  = 2,
    script_api_minor: u16                  = 0,
    script_api_patch: u16                  = 0,
    granted_caps:     u32                  = 0,
    valid:            bool                 = false,
}

struct ScriptEventSub {
    sub_id:     u32  = 0,
    phase:      u8   = BSR_PHASE_AFTER,
    event_kind: u16  = 0,
    active:     bool = false,
}

struct ScriptIntervalTask {
    task_id:        u32  = 0,
    interval_ticks: u32  = 1,
    next_run_tick:  u64  = 0,
    active:         bool = false,
}

struct BedrockScriptRuntime {
    host_handle:    i32 = 0,
    abi_version:    u32 = BRIDGE_ABI_VERSION,
    granted_caps:   u32 = 0,
    next_sub_id:    u32 = 1,
    next_task_id:   u32 = 1,
    subs:           ScriptEventSub[..32],
    intervals:      ScriptIntervalTask[..16],
    frames_sent:    u64 = 0,
    frames_dropped: u64 = 0,
}

// ==================== 1. .mcpack / .mcaddon Pack Archive Descriptor ====================

fn detect_bedrock_archive_kind(filename: const u8[:]) -> u8 {
    if ext_ends_with_ci(filename, ".mcpack") { return BSR_ARCHIVE_MCPACK; }
    if ext_ends_with_ci(filename, ".mcaddon") { return BSR_ARCHIVE_MCADDON; }
    return BSR_ARCHIVE_UNKNOWN;
}

fn init_bedrock_pack_archive(
    out:          BedrockPackArchive&,
    path:         const u8[:],
    bp_json:      const u8[:],
    rp_json:      const u8[:],
    api_major:    u16,
    api_minor:    u16,
    api_patch:    u16,
    granted_caps: u32,
) -> bool {
    out = BedrockPackArchive {};
    if path.len == 0 || path.len > BSR_MAX_PATH_LEN { return false; }
    out.archive_kind = detect_bedrock_archive_kind(path);
    if out.archive_kind == BSR_ARCHIVE_UNKNOWN { return false; }
    copy_ext_128(out.path, path);
    out.script_api_major = api_major;
    out.script_api_minor = api_minor;
    out.script_api_patch = api_patch;
    out.granted_caps = granted_caps & CAP_ALL_MASK;

    if bp_json.len > 0 {
        if !parse_bedrock_manifest_json(bp_json, out.behavior_pack) { return false; }
        if !(out.behavior_pack.has_data_module || out.behavior_pack.has_script_module) { return false; }
        out.has_bp = true;
    }
    if rp_json.len > 0 {
        if !parse_bedrock_manifest_json(rp_json, out.resource_pack) { return false; }
        if !out.resource_pack.has_resources_module { return false; }
        out.has_rp = true;
    }
    if !out.has_bp && !out.has_rp { return false; }
    if out.archive_kind == BSR_ARCHIVE_MCADDON && out.has_bp && out.has_rp {
        if !validate_bedrock_addon_pair(out.behavior_pack, out.resource_pack) { return false; }
    }
    if out.has_bp && out.behavior_pack.has_script_module {
        if out.script_api_major < BSR_SCRIPT_API_MIN_MAJOR { return false; }
        if !is_safe_rel_path(out.behavior_pack.script_entry) { return false; }
    }
    out.valid = true;
    return true;
}

// ==================== 2. Capability Gating ====================

fn bsr_required_cap_for_event(event_kind: u16) -> u32 {
    if event_kind == BSR_EVT_CHAT_SEND || event_kind == BSR_EVT_PLAYER_JOIN || event_kind == BSR_EVT_PLAYER_LEAVE {
        return CAP_EVENTS;
    }
    if event_kind == BSR_EVT_PLAYER_BREAK_BLOCK || event_kind == BSR_EVT_PLAYER_PLACE_BLOCK {
        return CAP_EVENTS | CAP_WORLD_WRITE;
    }
    if event_kind == BSR_EVT_ENTITY_HIT_ENTITY { return CAP_EVENTS | CAP_ENTITIES; }
    if event_kind == BSR_EVT_ITEM_USE { return CAP_EVENTS | CAP_INVENTORY; }
    if event_kind == BSR_EVT_COMMAND_EXEC { return CAP_COMMANDS; }
    return 0;
}

fn bsr_has_capability(rt: const BedrockScriptRuntime&, req_cap: u32) -> bool {
    return req_cap != 0 && (rt.granted_caps & req_cap) == req_cap;
}

// ==================== 3. @minecraft/server 2.x Subscriptions & runInterval ====================

fn bsr_runtime_init(rt: BedrockScriptRuntime&, host_handle: i32, granted_caps: u32) -> bool {
    rt.host_handle = 0;
    rt.abi_version = BRIDGE_ABI_VERSION;
    rt.granted_caps = 0;
    rt.next_sub_id = 1;
    rt.next_task_id = 1;
    rt.subs.clear();
    rt.intervals.clear();
    rt.frames_sent = 0;
    rt.frames_dropped = 0;
    if host_handle <= 0 { return false; }
    rt.host_handle = host_handle;
    rt.granted_caps = granted_caps & CAP_ALL_MASK;
    return true;
}

fn bsr_alloc_id(counter: u32&) -> u32 {
    let id = if counter == 0 { 1 } else { counter };
    counter = if id == BSR_U32_MAX { 1 } else { id + 1 };
    return id;
}

fn bsr_sat_add_u64(a: u64, b: u64) -> u64 {
    if a > BSR_U64_MAX - b { return BSR_U64_MAX; }
    return a + b;
}

fn bsr_subscribe_event(rt: BedrockScriptRuntime&, phase: u8, event_kind: u16) -> u32 {
    if phase != BSR_PHASE_BEFORE && phase != BSR_PHASE_AFTER { return 0; }
    if !bsr_has_capability(rt, bsr_required_cap_for_event(event_kind)) { return 0; }
    for i in rt.subs.len {
        if !rt.subs[i].active {
            let id = bsr_alloc_id(rt.next_sub_id);
            rt.subs[i] = ScriptEventSub { sub_id: id, phase: phase, event_kind: event_kind, active: true };
            return id;
        }
    }
    if rt.subs.len >= BSR_MAX_SUBSCRIPTIONS { return 0; }
    let id = bsr_alloc_id(rt.next_sub_id);
    rt.subs.push(ScriptEventSub { sub_id: id, phase: phase, event_kind: event_kind, active: true });
    return id;
}

fn bsr_unsubscribe_event(rt: BedrockScriptRuntime&, sub_id: u32) -> bool {
    if sub_id == 0 { return false; }
    for i in rt.subs.len {
        if rt.subs[i].active && rt.subs[i].sub_id == sub_id {
            rt.subs[i].active = false;
            return true;
        }
    }
    return false;
}

fn bsr_run_interval(rt: BedrockScriptRuntime&, interval_ticks: u32, current_tick: u64) -> u32 {
    if !bsr_has_capability(rt, CAP_SCHEDULER) { return 0; }
    let period:    u32 = if interval_ticks == 0 { 1 } else { interval_ticks };
    let period64:  u64 = period;
    let next_tick: u64 = bsr_sat_add_u64(current_tick, period64);
    for i in rt.intervals.len {
        if !rt.intervals[i].active {
            let id = bsr_alloc_id(rt.next_task_id);
            rt.intervals[i] = ScriptIntervalTask {
                task_id: id, interval_ticks: period, next_run_tick: next_tick, active: true,
            };
            return id;
        }
    }
    if rt.intervals.len >= BSR_MAX_INTERVALS { return 0; }
    let id = bsr_alloc_id(rt.next_task_id);
    rt.intervals.push(ScriptIntervalTask {
        task_id: id, interval_ticks: period, next_run_tick: next_tick, active: true,
    });
    return id;
}

fn bsr_clear_run(rt: BedrockScriptRuntime&, task_id: u32) -> bool {
    if task_id == 0 { return false; }
    for i in rt.intervals.len {
        if rt.intervals[i].active && rt.intervals[i].task_id == task_id {
            rt.intervals[i].active = false;
            return true;
        }
    }
    return false;
}

// ==================== 4. Bounded IPC Frame Encoder & Dispatcher (ABI v1) ====================

fn bsr_push_u16_le(dst: u8[..1024]&, v: u16) {
    dst.push((v & 255) as u8);
    dst.push(((v >> 8) & 255) as u8);
}

fn bsr_push_u32_le(dst: u8[..1024]&, v: u32) {
    dst.push((v & 255) as u8);
    dst.push(((v >> 8) & 255) as u8);
    dst.push(((v >> 16) & 255) as u8);
    dst.push(((v >> 24) & 255) as u8);
}

fn bsr_encode_ipc_frame(
    buf:        u8[..1024]&,
    opcode:     u8,
    event_kind: u16,
    target_id:  u32,
    flags:      u16,
    payload:    const u8[:],
) -> bool {
    buf.clear();
    if payload.len > BSR_MAX_IPC_PAYLOAD || (BSR_IPC_HEADER_BYTES + payload.len) > BRIDGE_MAX_FRAME_BYTES {
        return false;
    }
    // 4-byte magic "LWBS" + ABI v1 + opcode + event_kind + target_id + payload_len + flags
    buf.push(76);
    buf.push(87);
    buf.push(66);
    buf.push(83);
    buf.push(BRIDGE_ABI_VERSION as u8);
    buf.push(opcode);
    bsr_push_u16_le(buf, event_kind);
    bsr_push_u32_le(buf, target_id);
    bsr_push_u16_le(buf, payload.len as u16);
    bsr_push_u16_le(buf, flags);
    for i in payload.len { buf.push(payload[i]); }
    return true;
}

fn bsr_dispatch_event(rt: BedrockScriptRuntime&, phase: u8, event_kind: u16, payload: const u8[:]) -> i32 {
    if rt.host_handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    if phase != BSR_PHASE_BEFORE && phase != BSR_PHASE_AFTER { return BRIDGE_ERR_INVALID_ARG; }
    if payload.len > BSR_MAX_IPC_PAYLOAD { return BRIDGE_ERR_FRAME_TOO_LARGE; }
    if !bsr_has_capability(rt, bsr_required_cap_for_event(event_kind)) { return 0; }

    let opcode: u8  = if phase == BSR_PHASE_BEFORE { BSR_OP_EVENT_BEFORE } else { BSR_OP_EVENT_AFTER };
    let flags:  u16 = if phase == BSR_PHASE_BEFORE { BSR_FLAG_CANCELLABLE } else { 0 };
    var dispatched: i32        = 0;
    var frame:      u8[..1024] = "";

    for i in rt.subs.len {
        if !rt.subs[i].active || rt.subs[i].phase != phase || rt.subs[i].event_kind != event_kind { continue; }
        if !bsr_encode_ipc_frame(frame, opcode, event_kind, rt.subs[i].sub_id, flags, payload) {
            rt.frames_dropped++;
            continue;
        }
        if lw_ext_host_push_outbound(rt.host_handle, frame[..]) == BRIDGE_OK {
            rt.frames_sent++;
            dispatched++;
        } else {
            rt.frames_dropped++;
        }
    }
    return dispatched;
}

fn bsr_tick_intervals(rt: BedrockScriptRuntime&, current_tick: u64) -> i32 {
    if rt.host_handle <= 0 { return BRIDGE_ERR_INVALID_HANDLE; }
    if !bsr_has_capability(rt, CAP_SCHEDULER) { return 0; }

    var tick_bytes: u8[..8] = "";
    for b in 8 {
        tick_bytes.push(((current_tick >> ((b * 8) as u64)) & 255) as u8);
    }

    var fired: i32        = 0;
    var frame: u8[..1024] = "";
    for i in rt.intervals.len {
        if !rt.intervals[i].active || current_tick < rt.intervals[i].next_run_tick { continue; }
        let period: u64 = rt.intervals[i].interval_ticks;
        rt.intervals[i].next_run_tick = bsr_sat_add_u64(current_tick, period);
        if !bsr_encode_ipc_frame(frame, BSR_OP_INTERVAL_TICK, 0, rt.intervals[i].task_id, 0, tick_bytes[..]) {
            rt.frames_dropped++;
            continue;
        }
        if lw_ext_host_push_outbound(rt.host_handle, frame[..]) == BRIDGE_OK {
            rt.frames_sent++;
            fired++;
        } else {
            rt.frames_dropped++;
        }
    }
    return fired;
}
