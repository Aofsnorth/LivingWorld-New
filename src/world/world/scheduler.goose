// World Manager min-heap ScheduledTickSystem and dirty/event queue drains.
namespace world;

import std;
import world.world.types;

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

// Min-heap ScheduledTickSystem helpers
fn sched_less(a: ScheduledTick, b: ScheduledTick) -> bool {
    if a.due_tick != b.due_tick { return a.due_tick < b.due_tick; }
    return a.priority < b.priority;
}

fn sched_sift_up(w: World&, start: i64) {
    var i = start;
    while i > 0 {
        let p = (i - 1) / 2;
        if sched_less(w.scheduled[i], w.scheduled[p]) {
            let tmp = w.scheduled[i];
            w.scheduled[i] = w.scheduled[p];
            w.scheduled[p] = tmp;
            i = p;
        } else {
            break;
        }
    }
}

fn schedule_tick(w: World&, dim: i32, x: i32, y: i32, z: i32, delay_ticks: i64, kind: u8, priority: i8) {
    let due = w.age + (if delay_ticks > 0 { delay_ticks } else { 1 });
    // Deduplicate identical (dim, x, y, z, kind)
    for idx in w.scheduled.len {
        if w.scheduled[idx].dim == dim
            && w.scheduled[idx].x == x
            && w.scheduled[idx].y == y
            && w.scheduled[idx].z == z
            && w.scheduled[idx].kind == kind {
            if due < w.scheduled[idx].due_tick {
                w.scheduled[idx].due_tick = due;
                sched_sift_up(w, idx);
            }
            return;
        }
    }
    if w.scheduled.len >= 4096 { return; }
    w.scheduled.push(ScheduledTick { dim: dim, x: x, y: y, z: z, due_tick: due, kind: kind, priority: priority });
    sched_sift_up(w, w.scheduled.len - 1);
}

fn pop_scheduled_tick(w: World&) -> ScheduledTick, bool {
    if w.scheduled.len == 0 { return ScheduledTick {}, false; }
    let top = w.scheduled[0];
    let last = w.scheduled.pop();
    if w.scheduled.len > 0 {
        w.scheduled[0] = last;
        var i: i64 = 0;
        while true {
            let l = i * 2 + 1;
            let r = i * 2 + 2;
            var smallest = i;
            if l < w.scheduled.len && sched_less(w.scheduled[l], w.scheduled[smallest]) { smallest = l; }
            if r < w.scheduled.len && sched_less(w.scheduled[r], w.scheduled[smallest]) { smallest = r; }
            if smallest == i { break; }
            let tmp = w.scheduled[i];
            w.scheduled[i] = w.scheduled[smallest];
            w.scheduled[smallest] = tmp;
            i = smallest;
        }
    }
    return top, true;
}
