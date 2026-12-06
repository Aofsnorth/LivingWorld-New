// Milestone 2+8 Deterministic Extension Event Bus.
//
// Public invariants:
// - Hard DAG rule: imports ONLY `std` (zero cross-layer `src/` dependencies).
// - Zero-heap fixed-capacity inline storage (`EVENT_BUS_CAP = 64`).
// - Deterministic traversal ordered by `(priority, reg_seq)` ascending.
// - Skips listeners with `ignore_cancelled == true` once an event is cancelled.
// - Enforces `EVENT_PRIORITY_MONITOR` read-only policy (cannot mutate cancellation).
namespace plugin;

import std;

// ==================== Event Priority Tiers ====================

const EVENT_PRIORITY_LOWEST:  u8 = 0;
const EVENT_PRIORITY_LOW:     u8 = 1;
const EVENT_PRIORITY_NORMAL:  u8 = 2;
const EVENT_PRIORITY_HIGH:    u8 = 3;
const EVENT_PRIORITY_HIGHEST: u8 = 4;
const EVENT_PRIORITY_MONITOR: u8 = 5;

const EVENT_BUS_CAP:    i64 = 64;
const EVENT_EXT_ID_CAP: i64 = 64;

const EVENT_BUS_ERR_INVALID: i32 = -1;
const EVENT_BUS_ERR_FULL:    i32 = -2;

fn event_priority_is_valid(priority: u8) -> bool {
    return priority <= EVENT_PRIORITY_MONITOR;
}

fn event_priority_is_readonly(priority: u8) -> bool {
    return priority == EVENT_PRIORITY_MONITOR;
}

fn event_priority_name(priority: u8) -> const u8[:] {
    if priority == EVENT_PRIORITY_LOWEST { return "lowest"; }
    if priority == EVENT_PRIORITY_LOW { return "low"; }
    if priority == EVENT_PRIORITY_NORMAL { return "normal"; }
    if priority == EVENT_PRIORITY_HIGH { return "high"; }
    if priority == EVENT_PRIORITY_HIGHEST { return "highest"; }
    if priority == EVENT_PRIORITY_MONITOR { return "monitor"; }
    return "unknown";
}

// ==================== Value Structs ====================

struct EventListener {
    extension_id:     u8[..64] = "",
    event_kind:       u16      = 0,
    priority:         u8       = EVENT_PRIORITY_NORMAL,
    ignore_cancelled: bool     = false,
    active:           bool     = false,
    reg_seq:          u64      = 0,
}

struct EventBus {
    listeners:          EventListener[..64] = [],
    active_count:       u16                 = 0,
    next_seq:           u64                 = 1,
    total_dispatched:   u64                 = 0,
    total_cancelled:    u64                 = 0,
    monitor_violations: u64                 = 0,
}

struct EventDispatchBatch {
    indices:  i32[..64]  = [],
    readonly: bool[..64] = [],
    count:    u16        = 0,
}

// ==================== Internal Helpers ====================

fn eb_bytes_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    var i: i64 = 0;
    while i < a.len {
        if a[i] != b[i] { return false; }
        i += 1;
    }
    return true;
}

fn eb_copy_ext_id(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    var i: i64 = 0;
    while i < src.len && i < EVENT_EXT_ID_CAP {
        dst.push(src[i]);
        i += 1;
    }
}

// ==================== Event Bus Lifecycle & Registration ====================

fn event_bus_init(bus: EventBus&) {
    bus.listeners.clear();
    bus.active_count = 0;
    bus.next_seq = 1;
    bus.total_dispatched = 0;
    bus.total_cancelled = 0;
    bus.monitor_violations = 0;
}

fn event_bus_register(
    bus:              EventBus&,
    extension_id:     const u8[:],
    event_kind:       u16,
    priority:         u8,
    ignore_cancelled: bool,
) -> i32 {
    if extension_id.len == 0 || extension_id.len > EVENT_EXT_ID_CAP {
        return EVENT_BUS_ERR_INVALID;
    }
    if !event_priority_is_valid(priority) {
        return EVENT_BUS_ERR_INVALID;
    }

    // Reuse an inactive slot first to avoid growing past fixed capacity.
    var slot: i64 = -1;
    var i:    i64 = 0;
    while i < bus.listeners.len {
        if !bus.listeners[i].active {
            slot = i;
            break;
        }
        i += 1;
    }

    if slot < 0 && bus.listeners.len >= EVENT_BUS_CAP {
        return EVENT_BUS_ERR_FULL;
    }

    var entry: EventListener = EventListener {};
    eb_copy_ext_id(entry.extension_id, extension_id);
    entry.event_kind = event_kind;
    entry.priority = priority;
    entry.ignore_cancelled = ignore_cancelled;
    entry.active = true;
    entry.reg_seq = bus.next_seq;
    bus.next_seq += 1;

    if slot >= 0 {
        bus.listeners[slot] = entry;
        bus.active_count += 1;
        return slot as i32;
    }

    let idx: i64 = bus.listeners.len;
    bus.listeners.push(entry);
    bus.active_count += 1;
    return idx as i32;
}

fn event_bus_unregister_extension(bus: EventBus&, extension_id: const u8[:]) -> i64 {
    if extension_id.len == 0 { return 0; }
    var removed: i64 = 0;
    var i:       i64 = 0;
    while i < bus.listeners.len {
        if bus.listeners[i].active && eb_bytes_eq(bus.listeners[i].extension_id, extension_id) {
            bus.listeners[i].active = false;
            if bus.active_count > 0 { bus.active_count -= 1; }
            removed += 1;
        }
        i += 1;
    }
    return removed;
}

// ==================== Deterministic Traversal & Policy ====================

fn event_bus_can_mutate(listener: const EventListener&) -> bool {
    return listener.active && !event_priority_is_readonly(listener.priority);
}

fn event_bus_apply_cancel(
    bus:                 EventBus&,
    listener_idx:        i32,
    currently_cancelled: bool,
    wants_cancel:        bool,
) -> bool {
    let idx: i64 = listener_idx;
    if idx < 0 || idx >= bus.listeners.len { return currently_cancelled; }
    if !bus.listeners[idx].active { return currently_cancelled; }
    if currently_cancelled && bus.listeners[idx].ignore_cancelled { return currently_cancelled; }
    if event_priority_is_readonly(bus.listeners[idx].priority) {
        if wants_cancel != currently_cancelled {
            bus.monitor_violations += 1;
        }
        return currently_cancelled;
    }
    return wants_cancel;
}

fn event_bus_collect_ordered(
    bus:          const EventBus&,
    event_kind:   u16,
    is_cancelled: bool,
    out_batch:    EventDispatchBatch&,
) -> i64 {
    out_batch.indices.clear();
    out_batch.readonly.clear();
    out_batch.count = 0;

    var picked: bool[..64] = [];
    var k:      i64        = 0;
    while k < bus.listeners.len {
        picked.push(false);
        k += 1;
    }

    var prio: u8 = EVENT_PRIORITY_LOWEST;
    while prio <= EVENT_PRIORITY_MONITOR {
        while true {
            var best_idx: i64 = -1;
            var best_seq: u64 = 0;
            var i:        i64 = 0;
            while i < bus.listeners.len {
                if !picked[i] && bus.listeners[i].active && bus.listeners[i].event_kind == event_kind
                    && bus.listeners[i].priority == prio {
                    if !(is_cancelled && bus.listeners[i].ignore_cancelled) {
                        if best_idx < 0 || bus.listeners[i].reg_seq < best_seq {
                            best_idx = i;
                            best_seq = bus.listeners[i].reg_seq;
                        }
                    } else {
                        picked[i] = true;
                    }
                }
                i += 1;
            }
            if best_idx < 0 { break; }
            picked[best_idx] = true;
            if out_batch.indices.len < EVENT_BUS_CAP {
                out_batch.indices.push(best_idx as i32);
                out_batch.readonly.push(event_priority_is_readonly(prio));
                out_batch.count += 1;
            }
        }
        if prio == EVENT_PRIORITY_MONITOR { break; }
        prio += 1;
    }

    return out_batch.count;
}

fn event_bus_record_dispatch(bus: EventBus&, was_cancelled: bool) {
    bus.total_dispatched += 1;
    if was_cancelled {
        bus.total_cancelled += 1;
    }
}
