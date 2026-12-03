// World Manager Java 26.3 ScheduledTickSystem (TickPriority, deterministic sub-tick FIFO
// ordering, deduplication) and dirty/event queue drains.
//
// Public invariants:
// - `TickPriority` spans `[-3..3]` (clamped by `tick_priority_clamp`), where lower values execute earlier on the same tick.
// - Dirty/relit chunk queues deduplicate by `(dim, cx, cz)`; `drain_*` helpers append into `out` and clear the source queue.
namespace world;

import std;
import world.world.types;

// Java 26.3 net.minecraft.world.ticks.TickPriority values (-3..3, lower runs first).
const TICK_KIND_FIRE:               u8 = 4;
const TICK_PRIORITY_EXTREMELY_HIGH: i8 = -3;
const TICK_PRIORITY_VERY_HIGH:      i8 = -2;
const TICK_PRIORITY_HIGH:           i8 = -1;
const TICK_PRIORITY_NORMAL:         i8 = 0;
const TICK_PRIORITY_LOW:            i8 = 1;
const TICK_PRIORITY_VERY_LOW:       i8 = 2;
const TICK_PRIORITY_EXTREMELY_LOW:  i8 = 3;

enum TickPriority {
    ExtremelyHigh,
    VeryHigh,
    High,
    Normal,
    Low,
    VeryLow,
    ExtremelyLow,
}

fn tick_priority_value(p: TickPriority) -> i8 {
    if p == TickPriority.ExtremelyHigh { return TICK_PRIORITY_EXTREMELY_HIGH; }
    if p == TickPriority.VeryHigh { return TICK_PRIORITY_VERY_HIGH; }
    if p == TickPriority.High { return TICK_PRIORITY_HIGH; }
    if p == TickPriority.Normal { return TICK_PRIORITY_NORMAL; }
    if p == TickPriority.Low { return TICK_PRIORITY_LOW; }
    if p == TickPriority.VeryLow { return TICK_PRIORITY_VERY_LOW; }
    return TICK_PRIORITY_EXTREMELY_LOW;
}

fn tick_priority_clamp(v: i8) -> i8 {
    if v <= TICK_PRIORITY_EXTREMELY_HIGH { return TICK_PRIORITY_EXTREMELY_HIGH; }
    if v >= TICK_PRIORITY_EXTREMELY_LOW { return TICK_PRIORITY_EXTREMELY_LOW; }
    return v;
}

fn tick_priority_from_i8(v: i8) -> TickPriority {
    let c = tick_priority_clamp(v);
    if c == TICK_PRIORITY_EXTREMELY_HIGH { return TickPriority.ExtremelyHigh; }
    if c == TICK_PRIORITY_VERY_HIGH { return TickPriority.VeryHigh; }
    if c == TICK_PRIORITY_HIGH { return TickPriority.High; }
    if c == TICK_PRIORITY_NORMAL { return TickPriority.Normal; }
    if c == TICK_PRIORITY_LOW { return TickPriority.Low; }
    if c == TICK_PRIORITY_VERY_LOW { return TickPriority.VeryLow; }
    return TickPriority.ExtremelyLow;
}

fn queue_dirty_light(w: World&, dim: i32, cx: i32, cz: i32) {
    for d in w.dirty_light {
        if d.dim == dim && d.cx == cx && d.cz == cz { return; }
    }
    w.dirty_light.push(DirtyChunk { dim: dim, cx: cx, cz: cz });
}

fn push_relit_unique(w: World&, dim: i32, cx: i32, cz: i32) {
    for r in w.relit_chunks {
        if r.dim == dim && r.cx == cx && r.cz == cz { return; }
    }
    w.relit_chunks.push(DirtyChunk { dim: dim, cx: cx, cz: cz });
}

fn drain_relit_chunks(w: World&, out: DirtyChunk[>..]&) {
    for r in w.relit_chunks { out.push(r); }
    w.relit_chunks.clear();
}

fn drain_relit_chunks_budgeted(w: World&, out: DirtyChunk[>..]&, max_chunks: i32) {
    if max_chunks <= 0 || w.relit_chunks.len == 0 { return; }
    let limit: i64 = max_chunks;
    let n = if limit < w.relit_chunks.len { limit } else { w.relit_chunks.len };
    for i in n {
        out.push(w.relit_chunks[i]);
    }
    if n >= w.relit_chunks.len {
        w.relit_chunks.clear();
    } else {
        let rem = w.relit_chunks.len - n;
        for i in rem {
            w.relit_chunks[i] = w.relit_chunks[n + i];
        }
        for _ in n {
            let _ = w.relit_chunks.pop();
        }
    }
}

fn drain_block_changes(w: World&, out: BlockChange[>..]&) {
    for bc in w.block_changes { out.push(bc); }
    w.block_changes.clear();
}

fn drain_due_gravity(w: World&, out: ScheduledTick[>..]&) {
    for st in w.due_gravity { out.push(st); }
    w.due_gravity.clear();
}

fn drain_due_redstone(w: World&, out: ScheduledTick[>..]&) {
    for st in w.due_redstone { out.push(st); }
    w.due_redstone.clear();
}

fn drain_due_fluids(w: World&, out: ScheduledTick[>..]&) {
    for st in w.due_fluids { out.push(st); }
    w.due_fluids.clear();
}

var g_due_fire: ScheduledTick[>..<] = [];

fn push_due_fire(st: ScheduledTick) {
    g_due_fire.push(st);
}

fn drain_due_fire(w: World&, out: ScheduledTick[>..]&) {
    let _ = w.age;
    for st in g_due_fire { out.push(st); }
    g_due_fire.clear();
}

// ============================================================================
// World.scheduled: Stable Priority Queue with Deterministic FIFO Tie-Breaking
// ============================================================================
// Keeps w.scheduled[0] as the earliest (due_tick, priority, insertion_order)
// entry so tick.goose can peek w.scheduled[0].due_tick in O(1).

fn sched_less(a: ScheduledTick, b: ScheduledTick) -> bool {
    if a.due_tick != b.due_tick { return a.due_tick < b.due_tick; }
    return a.priority < b.priority;
}

fn sched_remove_at(w: World&, idx: i64) {
    var i = idx;
    while i + 1 < w.scheduled.len {
        w.scheduled[i] = w.scheduled[i + 1];
        i++;
    }
    let _ = w.scheduled.pop();
}

// Inserts st at the first index where existing > st, preserving FIFO order for
// equal (due_tick, priority).
fn sched_insert_stable(w: World&, st: ScheduledTick) {
    var lo: i64 = 0;
    var hi: i64 = w.scheduled.len;
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        // Advance past elements <= st so equal (due_tick, priority) stay ahead (FIFO).
        if sched_less(st, w.scheduled[mid]) {
            hi = mid;
        } else {
            lo = mid + 1;
        }
    }
    w.scheduled.push(st);
    var i = w.scheduled.len - 1;
    while i > lo {
        w.scheduled[i] = w.scheduled[i - 1];
        i--;
    }
    w.scheduled[lo] = st;
}

fn has_scheduled_tick(w: World&, dim: i32, x: i32, y: i32, z: i32, kind: u8) -> bool {
    for idx in w.scheduled.len {
        let cur = w.scheduled[idx];
        if cur.dim == dim && cur.x == x && cur.y == y && cur.z == z && cur.kind == kind {
            return true;
        }
    }
    return false;
}

fn scheduled_tick_count(w: World&) -> i64 {
    return w.scheduled.len;
}

fn schedule_tick(w: World&, dim: i32, x: i32, y: i32, z: i32, delay_ticks: i64, kind: u8, priority: i8) {
    let prio = tick_priority_clamp(priority);
    let due = w.age + (if delay_ticks > 0 { delay_ticks } else { 1 });
    // Deduplicate identical (dim, x, y, z, kind)
    for idx in w.scheduled.len {
        let cur = w.scheduled[idx];
        if cur.dim == dim && cur.x == x && cur.y == y && cur.z == z && cur.kind == kind {
            if due < cur.due_tick || (due == cur.due_tick && prio < cur.priority) {
                sched_remove_at(w, idx);
                let updated = ScheduledTick {
                    dim:      dim,
                    x:        x,
                    y:        y,
                    z:        z,
                    due_tick: due,
                    kind:     kind,
                    priority: prio,
                };
                sched_insert_stable(w, updated);
            }
            return;
        }
    }
    if w.scheduled.len >= 4096 { return; }
    let entry = ScheduledTick {
        dim:      dim,
        x:        x,
        y:        y,
        z:        z,
        due_tick: due,
        kind:     kind,
        priority: prio,
    };
    sched_insert_stable(w, entry);
}

fn schedule_tick_priority(
    w:           World&,
    dim:         i32,
    x:           i32,
    y:           i32,
    z:           i32,
    delay_ticks: i64,
    kind:        u8,
    priority:    TickPriority,
) {
    schedule_tick(w, dim, x, y, z, delay_ticks, kind, tick_priority_value(priority));
}

fn pop_scheduled_tick(w: World&) -> ScheduledTick, bool {
    if w.scheduled.len == 0 { return ScheduledTick {}, false; }
    let top = w.scheduled[0];
    sched_remove_at(w, 0);
    return top, true;
}

// ============================================================================
// Java 26.3 PriorityTickQueue: O(log N) Min-Heap with Explicit sub_tick_order
// and (dim, x, y, z, block_kind) Deduplication
// ============================================================================

struct OrderedScheduledTick {
    dim:            i32 = 0,
    x:              i32 = 0,
    y:              i32 = 0,
    z:              i32 = 0,
    due_tick:       i64 = 0,
    block_kind:     u16 = 0,
    priority:       i8  = TICK_PRIORITY_NORMAL,
    sub_tick_order: i64 = 0,
}

root struct PriorityTickQueue {
    ticks:          OrderedScheduledTick[>..<] = [],
    next_sub_order: i64                        = 0,
    max_capacity:   i64                        = 65536,
}

fn ordered_tick_less(a: OrderedScheduledTick, b: OrderedScheduledTick) -> bool {
    if a.due_tick != b.due_tick { return a.due_tick < b.due_tick; }
    if a.priority != b.priority { return a.priority < b.priority; }
    return a.sub_tick_order < b.sub_tick_order;
}

fn pq_sift_up(q: PriorityTickQueue&, start: i64) {
    var i = start;
    while i > 0 {
        let p = (i - 1) / 2;
        if ordered_tick_less(q.ticks[i], q.ticks[p]) {
            let tmp = q.ticks[i];
            q.ticks[i] = q.ticks[p];
            q.ticks[p] = tmp;
            i = p;
        } else {
            break;
        }
    }
}

fn pq_sift_down(q: PriorityTickQueue&, start: i64) {
    var i = start;
    while true {
        let l = i * 2 + 1;
        let r = i * 2 + 2;
        var smallest = i;
        if l < q.ticks.len && ordered_tick_less(q.ticks[l], q.ticks[smallest]) { smallest = l; }
        if r < q.ticks.len && ordered_tick_less(q.ticks[r], q.ticks[smallest]) { smallest = r; }
        if smallest == i { break; }
        let tmp = q.ticks[i];
        q.ticks[i] = q.ticks[smallest];
        q.ticks[smallest] = tmp;
        i = smallest;
    }
}

fn pq_clear(q: PriorityTickQueue&) {
    q.ticks.clear();
    q.next_sub_order = 0;
}

fn pq_len(q: PriorityTickQueue&) -> i64 {
    return q.ticks.len;
}

fn pq_has_pending(q: PriorityTickQueue&, dim: i32, x: i32, y: i32, z: i32, block_kind: u16) -> bool {
    for idx in q.ticks.len {
        let cur = q.ticks[idx];
        if cur.dim == dim && cur.x == x && cur.y == y && cur.z == z && cur.block_kind == block_kind {
            return true;
        }
    }
    return false;
}

// Schedules a tick in Java 26.3 LevelChunkTicks semantics:
// - Deduplicates by (dim, x, y, z, block_kind) (ignores duplicate if already queued).
// - Orders by (due_tick, priority, sub_tick_order) for deterministic FIFO tie-breaking.
fn pq_schedule(
    q:            PriorityTickQueue&,
    dim:          i32,
    x:            i32,
    y:            i32,
    z:            i32,
    current_tick: i64,
    delay_ticks:  i64,
    block_kind:   u16,
    priority:     TickPriority,
) -> bool {
    if pq_has_pending(q, dim, x, y, z, block_kind) {
        return false;
    }
    if q.ticks.len >= q.max_capacity {
        return false;
    }
    let delay = if delay_ticks > 0 { delay_ticks } else { 1 };
    let order = q.next_sub_order;
    q.next_sub_order++;
    q.ticks.push(OrderedScheduledTick {
        dim:            dim,
        x:              x,
        y:              y,
        z:              z,
        due_tick:       current_tick + delay,
        block_kind:     block_kind,
        priority:       tick_priority_value(priority),
        sub_tick_order: order,
    });
    pq_sift_up(q, q.ticks.len - 1);
    return true;
}

fn pq_pop(q: PriorityTickQueue&) -> OrderedScheduledTick, bool {
    if q.ticks.len == 0 { return OrderedScheduledTick {}, false; }
    let top = q.ticks[0];
    let last = q.ticks.pop();
    if q.ticks.len > 0 {
        q.ticks[0] = last;
        pq_sift_down(q, 0);
    }
    return top, true;
}

fn pq_drain_due(q: PriorityTickQueue&, current_tick: i64, max_count: i64, out: OrderedScheduledTick[>..]&) -> i64 {
    var drained: i64 = 0;
    while q.ticks.len > 0 && q.ticks[0].due_tick <= current_tick && drained < max_count {
        let st, ok = pq_pop(q);
        if !ok { break; }
        out.push(st);
        drained++;
    }
    return drained;
}
