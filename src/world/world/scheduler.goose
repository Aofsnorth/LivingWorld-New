// World Manager Java 26.3 ScheduledTickSystem (TickPriority, deterministic sub-tick FIFO
// ordering, deduplication) and dirty/event queue drains.
//
// Public invariants:
// - `TickPriority` spans `[-3..3]` (clamped by `tick_priority_clamp`), where lower values execute earlier on the same tick.
// - Dirty/relit chunk queues deduplicate by `(dim, cx, cz)`; `drain_*` helpers append into `out` and clear the source queue.
namespace world;

import std;
import dictionary;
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

struct WorldChunkKey {
    world_id: i64 = 0,
    dim:      i32 = 0,
    cx:       i32 = 0,
    cz:       i32 = 0,
}

fn hash(k: WorldChunkKey) -> u64 {
    var h = sched_mix64((k.world_id as! u64) ^ ((k.dim as! u64) << 16));
    h = sched_mix64(h ^ ((k.cx as! u64) << 32) ^ (k.cz as! u64));
    return h;
}

var g_dirty_light_index: dictionary<WorldChunkKey, i64> = dictionary<WorldChunkKey, i64> {};
var g_relit_index:       dictionary<WorldChunkKey, i64> = dictionary<WorldChunkKey, i64> {};

fn queue_dirty_light(w: World&, dim: i32, cx: i32, cz: i32) {
    let wid = world_sched_id(w);
    if w.dirty_light.len == 0 && g_dirty_light_index.count > 4096 {
        g_dirty_light_index.clear();
        g_dirty_light_index.slots.clear();
    }
    let key = WorldChunkKey { world_id: wid, dim: dim, cx: cx, cz: cz };
    let slot = dict_probe(g_dirty_light_index, key);
    if slot >= 0 && slot < g_dirty_light_index.slots.len {
        let idx = g_dirty_light_index.slots[slot].val;
        if idx >= 0 && idx < w.dirty_light.len {
            let d = w.dirty_light[idx];
            if d.dim == dim && d.cx == cx && d.cz == cz { return; }
        }
        let new_idx = w.dirty_light.len;
        w.dirty_light.push(DirtyChunk { dim: dim, cx: cx, cz: cz });
        g_dirty_light_index.slots[slot].val = new_idx;
        return;
    }
    let new_idx = w.dirty_light.len;
    w.dirty_light.push(DirtyChunk { dim: dim, cx: cx, cz: cz });
    let _ = insert(g_dirty_light_index, key, new_idx);
}

fn push_relit_unique(w: World&, dim: i32, cx: i32, cz: i32) {
    let wid = world_sched_id(w);
    if w.relit_chunks.len == 0 && g_relit_index.count > 4096 {
        g_relit_index.clear();
        g_relit_index.slots.clear();
    }
    let key = WorldChunkKey { world_id: wid, dim: dim, cx: cx, cz: cz };
    let slot = dict_probe(g_relit_index, key);
    if slot >= 0 && slot < g_relit_index.slots.len {
        let idx = g_relit_index.slots[slot].val;
        if idx >= 0 && idx < w.relit_chunks.len {
            let r = w.relit_chunks[idx];
            if r.dim == dim && r.cx == cx && r.cz == cz { return; }
        }
        let new_idx = w.relit_chunks.len;
        w.relit_chunks.push(DirtyChunk { dim: dim, cx: cx, cz: cz });
        g_relit_index.slots[slot].val = new_idx;
        return;
    }
    let new_idx = w.relit_chunks.len;
    w.relit_chunks.push(DirtyChunk { dim: dim, cx: cx, cz: cz });
    let _ = insert(g_relit_index, key, new_idx);
}

fn drain_relit_chunks(w: World&, out: DirtyChunk[>..]&) {
    if w.relit_chunks.len == 0 { return; }
    let wid = world_sched_id(w);
    for r in w.relit_chunks {
        let _ = remove(g_relit_index, WorldChunkKey { world_id: wid, dim: r.dim, cx: r.cx, cz: r.cz });
        out.push(r);
    }
    w.relit_chunks.clear();
    if g_relit_index.count == 0 && g_relit_index.slots.len > 256 {
        g_relit_index.slots.clear();
    }
}

fn drain_relit_chunks_budgeted(w: World&, out: DirtyChunk[>..]&, max_chunks: i32) {
    if max_chunks <= 0 || w.relit_chunks.len == 0 { return; }
    let limit: i64 = max_chunks;
    if limit >= w.relit_chunks.len {
        drain_relit_chunks(w, out);
        return;
    }
    let wid = world_sched_id(w);
    for _ in limit {
        let r = w.relit_chunks.pop();
        let _ = remove(g_relit_index, WorldChunkKey { world_id: wid, dim: r.dim, cx: r.cx, cz: r.cz });
        out.push(r);
    }
    if g_relit_index.count == 0 && g_relit_index.slots.len > 256 {
        g_relit_index.slots.clear();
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

// Sentinel key in World.chunk_index (top nibble 0xF, disjoint from pack_chunk_key's 0x1..0x3)
// used to assign a stable per-World scheduler ID without altering World's struct layout.
const WORLD_SCHED_ID_SENTINEL: i64 = -1152921504606846976;

var g_next_world_sched_id: i64 = 1;

fn world_sched_id(w: World&) -> i64 {
    let slot = dict_probe(w.chunk_index, WORLD_SCHED_ID_SENTINEL);
    if slot >= 0 && slot < w.chunk_index.slots.len {
        return w.chunk_index.slots[slot].val;
    }
    let id = g_next_world_sched_id;
    if g_next_world_sched_id < wwsc_i64_max { g_next_world_sched_id++; }
    let _ = insert(w.chunk_index, WORLD_SCHED_ID_SENTINEL, id);
    return id;
}

const DUE_FIRE_MAX_CAP: i64 = 65536;

struct WorldDueFire {
    world_id: i64 = 0,
    tick:     ScheduledTick,
}

var g_due_fire:                  WorldDueFire[>..<] = [];
var g_last_popped_fire_world_id: i64                = 0;

fn push_due_fire(st: ScheduledTick) {
    if g_due_fire.len >= DUE_FIRE_MAX_CAP { return; }
    g_due_fire.push(WorldDueFire { world_id: g_last_popped_fire_world_id, tick: st });
}

fn drain_due_fire(w: World&, out: ScheduledTick[>..]&) {
    if g_due_fire.len == 0 { return; }
    let wid = world_sched_id(w);
    var keep: i64 = 0;
    for i in g_due_fire.len {
        let entry = g_due_fire[i];
        if entry.world_id == wid {
            out.push(entry.tick);
        } else {
            if keep != i {
                g_due_fire[keep] = entry;
            }
            keep++;
        }
    }
    while g_due_fire.len > keep {
        let _ = g_due_fire.pop();
    }
}

// ============================================================================
// World.scheduled: O(log N) Binary Min-Heap with Deterministic FIFO Tie-Breaking
// and O(1) (dim, x, y, z, kind) Deduplication
// ============================================================================
// Keeps w.scheduled[0] as the earliest (due_tick, priority, seq) entry so
// tick.goose can peek w.scheduled[0].due_tick in O(1) with zero O(N^2) shifts.

struct WorldSchedKey {
    world_id: i64 = 0,
    dim:      i32 = 0,
    x:        i32 = 0,
    y:        i32 = 0,
    z:        i32 = 0,
    kind:     u8  = 0,
}

fn sched_mix64(x: u64) -> u64 {
    var z = x + 0x9E3779B97F4A7C15;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

fn hash(k: WorldSchedKey) -> u64 {
    var h = sched_mix64((k.world_id as! u64) ^ ((k.dim as! u64) << 16) ^ k.kind);
    h = sched_mix64(h ^ (k.x as! u64));
    h = sched_mix64(h ^ ((k.y as! u64) << 32) ^ (k.z as! u64));
    return h;
}

const SCHED_MAX_CAP: i64 = 4096;
const wwsc_i64_max:  i64 = 9223372036854775807;

fn wwsc_saturating_due_tick(base_tick: i64, delay: i64) -> i64 {
    if base_tick > 0 && delay > wwsc_i64_max - base_tick {
        return wwsc_i64_max;
    }
    return base_tick + delay;
}

var g_next_sched_seq:  i64                            = 1;
var g_sched_index:     dictionary<WorldSchedKey, i64> = dictionary<WorldSchedKey, i64> {};
var g_sched_slot_wids: i64[>..<]                      = [];
var g_sched_seqs:      i64[>..<]                      = [];

fn sched_key_of(wid: i64, st: ScheduledTick) -> WorldSchedKey {
    return WorldSchedKey { world_id: wid, dim: st.dim, x: st.x, y: st.y, z: st.z, kind: st.kind };
}

fn sched_seq_base(wid: i64) -> i64 {
    var free_slot: i64 = -1;
    for i in g_sched_slot_wids.len {
        if g_sched_slot_wids[i] == wid {
            return i * SCHED_MAX_CAP;
        }
        if g_sched_slot_wids[i] == 0 && free_slot < 0 {
            free_slot = i;
        }
    }
    if free_slot >= 0 {
        g_sched_slot_wids[free_slot] = wid;
        return free_slot * SCHED_MAX_CAP;
    }
    let slot = g_sched_slot_wids.len;
    g_sched_slot_wids.push(wid);
    let target_len = (slot + 1) * SCHED_MAX_CAP;
    while g_sched_seqs.len < target_len {
        g_sched_seqs.push(0);
    }
    return slot * SCHED_MAX_CAP;
}

fn sched_release_world_slot(wid: i64) {
    for i in g_sched_slot_wids.len {
        if g_sched_slot_wids[i] == wid {
            g_sched_slot_wids[i] = 0;
            return;
        }
    }
}

fn sched_entry_less(a: ScheduledTick, seq_a: i64, b: ScheduledTick, seq_b: i64) -> bool {
    if a.due_tick != b.due_tick { return a.due_tick < b.due_tick; }
    if a.priority != b.priority { return a.priority < b.priority; }
    return seq_a < seq_b;
}

fn sched_index_set(wid: i64, st: ScheduledTick, idx: i64) {
    let key = sched_key_of(wid, st);
    let slot = dict_probe(g_sched_index, key);
    if slot >= 0 && slot < g_sched_index.slots.len {
        g_sched_index.slots[slot].val = idx;
    } else {
        let _ = insert(g_sched_index, key, idx);
    }
}

fn sched_sift_up(w: World&, wid: i64, base: i64, start: i64) {
    var i = start;
    let item = w.scheduled[i];
    let item_seq = g_sched_seqs[base + i];
    while i > 0 {
        let p = (i - 1) / 2;
        let parent = w.scheduled[p];
        let parent_seq = g_sched_seqs[base + p];
        if sched_entry_less(item, item_seq, parent, parent_seq) {
            w.scheduled[i] = parent;
            g_sched_seqs[base + i] = parent_seq;
            sched_index_set(wid, parent, i);
            i = p;
        } else {
            break;
        }
    }
    w.scheduled[i] = item;
    g_sched_seqs[base + i] = item_seq;
    sched_index_set(wid, item, i);
}

fn sched_sift_down(w: World&, wid: i64, base: i64, start: i64) {
    var i = start;
    let n = w.scheduled.len;
    let item = w.scheduled[i];
    let item_seq = g_sched_seqs[base + i];
    while true {
        let l = i * 2 + 1;
        if l >= n { break; }
        var smallest = l;
        let r = l + 1;
        if r < n && sched_entry_less(w.scheduled[r], g_sched_seqs[base + r], w.scheduled[l], g_sched_seqs[base + l]) {
            smallest = r;
        }
        let child = w.scheduled[smallest];
        let child_seq = g_sched_seqs[base + smallest];
        if !sched_entry_less(child, child_seq, item, item_seq) {
            break;
        }
        w.scheduled[i] = child;
        g_sched_seqs[base + i] = child_seq;
        sched_index_set(wid, child, i);
        i = smallest;
    }
    w.scheduled[i] = item;
    g_sched_seqs[base + i] = item_seq;
    sched_index_set(wid, item, i);
}

fn has_scheduled_tick(w: World&, dim: i32, x: i32, y: i32, z: i32, kind: u8) -> bool {
    if w.scheduled.len == 0 { return false; }
    let wid = world_sched_id(w);
    let slot = dict_probe(g_sched_index, WorldSchedKey { world_id: wid, dim: dim, x: x, y: y, z: z, kind: kind });
    if slot >= 0 && slot < g_sched_index.slots.len {
        let idx = g_sched_index.slots[slot].val;
        if idx >= 0 && idx < w.scheduled.len {
            let cur = w.scheduled[idx];
            return cur.dim == dim && cur.x == x && cur.y == y && cur.z == z && cur.kind == kind;
        }
    }
    return false;
}

fn scheduled_tick_count(w: World&) -> i64 {
    return w.scheduled.len;
}

fn schedule_tick(w: World&, dim: i32, x: i32, y: i32, z: i32, delay_ticks: i64, kind: u8, priority: i8) {
    let prio = tick_priority_clamp(priority);
    let d = if delay_ticks > 0 { delay_ticks } else { 1 };
    let due = wwsc_saturating_due_tick(w.age, d);
    let wid = world_sched_id(w);
    let key = WorldSchedKey { world_id: wid, dim: dim, x: x, y: y, z: z, kind: kind };
    // O(1) deduplication by (world_id, dim, x, y, z, kind)
    let slot = dict_probe(g_sched_index, key);
    if slot >= 0 && slot < g_sched_index.slots.len {
        let idx = g_sched_index.slots[slot].val;
        if idx >= 0 && idx < w.scheduled.len {
            let cur = w.scheduled[idx];
            if cur.dim == dim && cur.x == x && cur.y == y && cur.z == z && cur.kind == kind {
                if due < cur.due_tick || (due == cur.due_tick && prio < cur.priority) {
                    w.scheduled[idx].due_tick = due;
                    w.scheduled[idx].priority = prio;
                    let seq = g_next_sched_seq;
                    if g_next_sched_seq < wwsc_i64_max { g_next_sched_seq++; }
                    let base = sched_seq_base(wid);
                    if idx < SCHED_MAX_CAP {
                        g_sched_seqs[base + idx] = seq;
                        sched_sift_up(w, wid, base, idx);
                    }
                }
                return;
            }
        }
    }
    if w.scheduled.len >= SCHED_MAX_CAP { return; }
    let entry = ScheduledTick {
        dim:      dim,
        x:        x,
        y:        y,
        z:        z,
        due_tick: due,
        kind:     kind,
        priority: prio,
    };
    let idx = w.scheduled.len;
    let seq = g_next_sched_seq;
    if g_next_sched_seq < wwsc_i64_max { g_next_sched_seq++; }
    let base = sched_seq_base(wid);
    w.scheduled.push(entry);
    g_sched_seqs[base + idx] = seq;
    sched_sift_up(w, wid, base, idx);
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
    let wid = world_sched_id(w);
    let top = w.scheduled[0];
    if top.kind == TICK_KIND_FIRE {
        g_last_popped_fire_world_id = wid;
    }
    let _ = remove(g_sched_index, sched_key_of(wid, top));
    let base = sched_seq_base(wid);
    let last_idx = w.scheduled.len - 1;
    let last_seq = if last_idx < SCHED_MAX_CAP { g_sched_seqs[base + last_idx] } else { 0 };
    let last = w.scheduled.pop();
    if w.scheduled.len > 0 {
        w.scheduled[0] = last;
        g_sched_seqs[base] = last_seq;
        sched_sift_down(w, wid, base, 0);
    } else {
        sched_release_world_slot(wid);
        if g_sched_index.count == 0 && g_sched_index.slots.len > 256 {
            g_sched_index.slots.clear();
        }
    }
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

struct PqKey {
    dim:        i32 = 0,
    x:          i32 = 0,
    y:          i32 = 0,
    z:          i32 = 0,
    block_kind: u16 = 0,
}

fn hash(k: PqKey) -> u64 {
    var h = sched_mix64(((k.dim as! u64) << 16) ^ k.block_kind);
    h = sched_mix64(h ^ (k.x as! u64));
    h = sched_mix64(h ^ ((k.y as! u64) << 32) ^ (k.z as! u64));
    return h;
}

root struct PriorityTickQueue {
    ticks:          OrderedScheduledTick[>..<] = [],
    pending:        dictionary<PqKey, bool>    = dictionary<PqKey, bool> {},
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
    q.pending.clear();
    q.pending.slots.clear();
    q.next_sub_order = 0;
}

fn pq_len(q: PriorityTickQueue&) -> i64 {
    return q.ticks.len;
}

fn pq_has_pending(q: PriorityTickQueue&, dim: i32, x: i32, y: i32, z: i32, block_kind: u16) -> bool {
    if q.ticks.len == 0 { return false; }
    let slot = dict_probe(q.pending, PqKey { dim: dim, x: x, y: y, z: z, block_kind: block_kind });
    return slot >= 0;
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
    let key = PqKey { dim: dim, x: x, y: y, z: z, block_kind: block_kind };
    if dict_probe(q.pending, key) >= 0 {
        return false;
    }
    if q.ticks.len >= q.max_capacity {
        return false;
    }
    let delay = if delay_ticks > 0 { delay_ticks } else { 1 };
    let due = wwsc_saturating_due_tick(current_tick, delay);
    let order = q.next_sub_order;
    if q.next_sub_order < wwsc_i64_max { q.next_sub_order++; }
    q.ticks.push(OrderedScheduledTick {
        dim:            dim,
        x:              x,
        y:              y,
        z:              z,
        due_tick:       due,
        block_kind:     block_kind,
        priority:       tick_priority_value(priority),
        sub_tick_order: order,
    });
    let _ = insert(q.pending, key, true);
    pq_sift_up(q, q.ticks.len - 1);
    return true;
}

fn pq_pop(q: PriorityTickQueue&) -> OrderedScheduledTick, bool {
    if q.ticks.len == 0 { return OrderedScheduledTick {}, false; }
    let top = q.ticks[0];
    let _ = remove(q.pending, PqKey { dim: top.dim, x: top.x, y: top.y, z: top.z, block_kind: top.block_kind });
    let last = q.ticks.pop();
    if q.ticks.len > 0 {
        q.ticks[0] = last;
        pq_sift_down(q, 0);
    } else if q.pending.count == 0 && q.pending.slots.len > 256 {
        q.pending.slots.clear();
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
