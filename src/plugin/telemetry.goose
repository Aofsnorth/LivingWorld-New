// Milestone 9+10: Per-Extension Tick Telemetry, IPC/Circuit-Breaker Counters,
// Slow-Extension Offender Detection, and Zero-Heap Metrics Formatter.
//
// Public invariants:
// - Hard DAG rule: leaf `plugin` package (`std` only; zero imports from other `src/` packages).
// - Zero heap allocation: all extension slots, ring buffers, and formatted outputs use fixed-capacity storage.
// - Tick budget defaults to 2000us (2.0ms per extension per 50ms server tick).
namespace plugin;

import std;

const TELEMETRY_MAX_EXTS:        i64 = 64;
const TELEMETRY_RING_CAP:        i64 = 32;
const TELEMETRY_TICK_BUDGET_US:  u64 = 2000;
const TELEMETRY_OFFENDER_STREAK: u32 = 3;
const TELEMETRY_ERR_INVALID:     i32 = -1;
const TELEMETRY_ERR_FULL:        i32 = -2;

struct ExtensionTelemetry {
    ext_id:               u8[..48]  = "",
    ring_us:              u64[..32] = [],
    ring_head:            i64       = 0,
    ring_sum_us:          u64       = 0,
    sample_count:         u64       = 0,
    last_us:              u64       = 0,
    min_us:               u64       = 0,
    max_us:               u64       = 0,
    total_us:             u64       = 0,
    overrun_count:        u64       = 0,
    consecutive_overruns: u32       = 0,
    ipc_frames_sent:      u64       = 0,
    ipc_frames_dropped:   u64       = 0,
    cb_trips:             u32       = 0,
    cb_open:              bool      = false,
    active:               bool      = false,
}

struct ExtensionTelemetryStore {
    tick_budget_us:            u64                      = TELEMETRY_TICK_BUDGET_US,
    offender_streak_threshold: u32                      = TELEMETRY_OFFENDER_STREAK,
    total_overruns:            u64                      = 0,
    total_ipc_drops:           u64                      = 0,
    total_cb_trips:            u64                      = 0,
    entries:                   ExtensionTelemetry[..64] = [],
}

// ==================== Internal Helpers ====================

fn tel_bytes_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn tel_append_256(dst: u8[..256]&, src: const u8[:]) -> bool {
    if dst.len + src.len > 256 { return false; }
    for i in src.len { dst.push(src[i]); }
    return true;
}

fn tel_append_1024(dst: u8[..1024]&, src: const u8[:]) -> bool {
    if dst.len + src.len > 1024 { return false; }
    for i in src.len { dst.push(src[i]); }
    return true;
}

fn tel_append_u64_256(dst: u8[..256]&, value: u64) -> bool {
    var digits: u8[..24] = "";
    var v = value;
    if v == 0 {
        digits.push(48);
    } else {
        while v > 0 {
            let d = (v % 10) as u8;
            digits.push(48 + d);
            v = v / 10;
        }
    }
    if dst.len + digits.len > 256 { return false; }
    var i = digits.len - 1;
    while i >= 0 {
        dst.push(digits[i]);
        i--;
    }
    return true;
}

fn tel_append_u64_1024(dst: u8[..1024]&, value: u64) -> bool {
    var digits: u8[..24] = "";
    var v = value;
    if v == 0 {
        digits.push(48);
    } else {
        while v > 0 {
            let d = (v % 10) as u8;
            digits.push(48 + d);
            v = v / 10;
        }
    }
    if dst.len + digits.len > 1024 { return false; }
    var i = digits.len - 1;
    while i >= 0 {
        dst.push(digits[i]);
        i--;
    }
    return true;
}

// ==================== Registration & Recording ====================

fn telemetry_find(store: ExtensionTelemetryStore&, ext_id: const u8[:]) -> i32 {
    for i in store.entries.len {
        if store.entries[i].active && tel_bytes_eq(store.entries[i].ext_id, ext_id) {
            return i as i32;
        }
    }
    return -1;
}

fn telemetry_register(store: ExtensionTelemetryStore&, ext_id: const u8[:]) -> i32 {
    if ext_id.len == 0 || ext_id.len > 48 { return TELEMETRY_ERR_INVALID; }
    let existing = telemetry_find(store, ext_id);
    if existing >= 0 { return existing; }
    if store.entries.len >= TELEMETRY_MAX_EXTS { return TELEMETRY_ERR_FULL; }
    var rec = ExtensionTelemetry { active: true };
    for i in ext_id.len { rec.ext_id.push(ext_id[i]); }
    let idx = store.entries.len;
    store.entries.push(rec);
    return idx as i32;
}

fn telemetry_record_tick(store: ExtensionTelemetryStore&, ext_id: const u8[:], duration_us: u64) -> i32 {
    let idx = telemetry_register(store, ext_id);
    if idx < 0 { return idx; }
    let slot = idx as i64;
    if store.entries[slot].ring_us.len < TELEMETRY_RING_CAP {
        store.entries[slot].ring_us.push(duration_us);
        store.entries[slot].ring_sum_us = store.entries[slot].ring_sum_us + duration_us;
    } else {
        let head = store.entries[slot].ring_head;
        let evicted = store.entries[slot].ring_us[head];
        store.entries[slot].ring_sum_us = store.entries[slot].ring_sum_us - evicted + duration_us;
        store.entries[slot].ring_us[head] = duration_us;
        store.entries[slot].ring_head = (head + 1) % TELEMETRY_RING_CAP;
    }
    if store.entries[slot].sample_count == 0 {
        store.entries[slot].min_us = duration_us;
        store.entries[slot].max_us = duration_us;
    } else {
        if duration_us < store.entries[slot].min_us { store.entries[slot].min_us = duration_us; }
        if duration_us > store.entries[slot].max_us { store.entries[slot].max_us = duration_us; }
    }
    store.entries[slot].sample_count = store.entries[slot].sample_count + 1;
    store.entries[slot].last_us = duration_us;
    store.entries[slot].total_us = store.entries[slot].total_us + duration_us;
    if duration_us > store.tick_budget_us {
        store.entries[slot].overrun_count = store.entries[slot].overrun_count + 1;
        store.entries[slot].consecutive_overruns = store.entries[slot].consecutive_overruns + 1;
        store.total_overruns = store.total_overruns + 1;
    } else {
        store.entries[slot].consecutive_overruns = 0;
    }
    return idx;
}

fn telemetry_record_ipc(store: ExtensionTelemetryStore&, ext_id: const u8[:], dropped: bool) -> bool {
    let idx = telemetry_register(store, ext_id);
    if idx < 0 { return false; }
    let slot = idx as i64;
    if dropped {
        store.entries[slot].ipc_frames_dropped = store.entries[slot].ipc_frames_dropped + 1;
        store.total_ipc_drops = store.total_ipc_drops + 1;
    } else {
        store.entries[slot].ipc_frames_sent = store.entries[slot].ipc_frames_sent + 1;
    }
    return true;
}

fn telemetry_record_cb_trip(store: ExtensionTelemetryStore&, ext_id: const u8[:], is_open: bool) -> bool {
    let idx = telemetry_register(store, ext_id);
    if idx < 0 { return false; }
    let slot = idx as i64;
    store.entries[slot].cb_open = is_open;
    if is_open {
        store.entries[slot].cb_trips = store.entries[slot].cb_trips + 1;
        store.total_cb_trips = store.total_cb_trips + 1;
    }
    return true;
}

fn telemetry_reset_extension(store: ExtensionTelemetryStore&, ext_id: const u8[:]) -> bool {
    let idx = telemetry_find(store, ext_id);
    if idx < 0 { return false; }
    let slot = idx as i64;
    store.entries[slot].ring_us.clear();
    store.entries[slot].ring_head = 0;
    store.entries[slot].ring_sum_us = 0;
    store.entries[slot].sample_count = 0;
    store.entries[slot].last_us = 0;
    store.entries[slot].min_us = 0;
    store.entries[slot].max_us = 0;
    store.entries[slot].total_us = 0;
    store.entries[slot].overrun_count = 0;
    store.entries[slot].consecutive_overruns = 0;
    store.entries[slot].ipc_frames_sent = 0;
    store.entries[slot].ipc_frames_dropped = 0;
    store.entries[slot].cb_trips = 0;
    store.entries[slot].cb_open = false;
    return true;
}

// ==================== Ring Stats & Offender Detection ====================

fn telemetry_ring_avg_us(rec: ExtensionTelemetry&) -> u64 {
    if rec.ring_us.len == 0 { return 0; }
    return rec.ring_sum_us / (rec.ring_us.len as u64);
}

fn telemetry_ring_min_us(rec: ExtensionTelemetry&) -> u64 {
    if rec.ring_us.len == 0 { return 0; }
    var m = rec.ring_us[0];
    for i in rec.ring_us.len {
        if rec.ring_us[i] < m { m = rec.ring_us[i]; }
    }
    return m;
}

fn telemetry_ring_max_us(rec: ExtensionTelemetry&) -> u64 {
    if rec.ring_us.len == 0 { return 0; }
    var m = rec.ring_us[0];
    for i in rec.ring_us.len {
        if rec.ring_us[i] > m { m = rec.ring_us[i]; }
    }
    return m;
}

fn telemetry_is_offender(store: ExtensionTelemetryStore&, idx: i32) -> bool {
    if idx < 0 || idx >= store.entries.len { return false; }
    let slot = idx as i64;
    if !store.entries[slot].active { return false; }
    if store.entries[slot].cb_open { return true; }
    if store.entries[slot].consecutive_overruns >= store.offender_streak_threshold { return true; }
    if telemetry_ring_avg_us(store.entries[slot]) > store.tick_budget_us { return true; }
    return false;
}

fn telemetry_count_offenders(store: ExtensionTelemetryStore&) -> i32 {
    var count: i32 = 0;
    for i in store.entries.len {
        if telemetry_is_offender(store, i as i32) { count = count + 1; }
    }
    return count;
}

fn telemetry_find_worst_offender(store: ExtensionTelemetryStore&) -> i32 {
    var best_idx: i32 = -1;
    var best_avg: u64 = 0;
    var best_max: u64 = 0;
    for i in store.entries.len {
        let idx = i as i32;
        if !telemetry_is_offender(store, idx) { continue; }
        let avg = telemetry_ring_avg_us(store.entries[i]);
        let mx = telemetry_ring_max_us(store.entries[i]);
        if best_idx < 0 || avg > best_avg || (avg == best_avg && mx > best_max) {
            best_idx = idx;
            best_avg = avg;
            best_max = mx;
        }
    }
    return best_idx;
}

// ==================== Concise Text / Metrics Formatter ====================

fn telemetry_format_extension(store: ExtensionTelemetryStore&, idx: i32, out: u8[..256]&) -> bool {
    out.clear();
    if idx < 0 || idx >= store.entries.len { return false; }
    let slot = idx as i64;
    if !store.entries[slot].active { return false; }
    let avg = telemetry_ring_avg_us(store.entries[slot]);
    let rmin = telemetry_ring_min_us(store.entries[slot]);
    let rmax = telemetry_ring_max_us(store.entries[slot]);
    if !tel_append_256(out, store.entries[slot].ext_id) { return false; }
    if !tel_append_256(out, " avg=") || !tel_append_u64_256(out, avg) { return false; }
    if !tel_append_256(out, "us min=") || !tel_append_u64_256(out, rmin) { return false; }
    if !tel_append_256(out, "us max=") || !tel_append_u64_256(out, rmax) { return false; }
    if !tel_append_256(out, "us over=") || !tel_append_u64_256(out, store.entries[slot].overrun_count) { return false; }
    if !tel_append_256(out, " drop=") || !tel_append_u64_256(out, store.entries[slot].ipc_frames_dropped) { return false; }
    if !tel_append_256(out, " cb=") || !tel_append_u64_256(out, store.entries[slot].cb_trips) { return false; }
    if telemetry_is_offender(store, idx) {
        if !tel_append_256(out, " [SLOW]") { return false; }
    }
    return true;
}

fn telemetry_format_summary(store: ExtensionTelemetryStore&, out: u8[..1024]&) -> bool {
    out.clear();
    let offenders = telemetry_count_offenders(store);
    if !tel_append_1024(out, "exts=") || !tel_append_u64_1024(out, store.entries.len as u64) { return false; }
    if !tel_append_1024(out, " budget=") || !tel_append_u64_1024(out, store.tick_budget_us) { return false; }
    if !tel_append_1024(out, "us offenders=") || !tel_append_u64_1024(out, offenders as u64) { return false; }
    if !tel_append_1024(out, " over=") || !tel_append_u64_1024(out, store.total_overruns) { return false; }
    if !tel_append_1024(out, " drops=") || !tel_append_u64_1024(out, store.total_ipc_drops) { return false; }
    if !tel_append_1024(out, " cb=") || !tel_append_u64_1024(out, store.total_cb_trips) { return false; }
    var line: u8[..256] = "";
    for i in store.entries.len {
        if !store.entries[i].active { continue; }
        if !telemetry_format_extension(store, i as i32, line) { break; }
        if out.len + 1 + line.len > 1024 { break; }
        out.push(10);
        if !tel_append_1024(out, line) { break; }
    }
    return true;
}
