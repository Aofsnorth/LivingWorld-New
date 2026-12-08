// Fixed-capacity, budget-capped tick scheduler for extensions and plugins.
//
// Public invariants:
// - Leaf plugin-layer module: zero imports from other `src/` packages.
// - Zero heap allocation: all tasks reside in fixed-capacity inline storage (`MAX_EXT_TASKS = 256`).
// - `poll_due_tasks` enforces `max_per_tick` (clamped to <= 32) with round-robin fairness so
//   extensions can never stall the authoritative 20 Hz tick loop.
namespace plugin;

import std;

const MAX_EXT_TASKS:      i64 = 256;
const MAX_EXT_POLL_BATCH: u16 = 32;
const PLSC_U64_MAX:       u64 = 0xFFFFFFFFFFFFFFFF;

fn plsc_sat_add_u64(a: u64, b: u64) -> u64 {
    if b > PLSC_U64_MAX - a { return PLSC_U64_MAX; }
    return a + b;
}

struct ExtTask {
    id:           u32  = 0,
    owner_idx:    u16  = 0,
    next_tick:    u64  = 0,
    period_ticks: u64  = 0,
    active:       bool = false,
    callback_tag: u32  = 0,
}

struct ExtScheduler {
    tasks:            ExtTask[..256] = [],
    next_task_id:     u32            = 1,
    max_per_tick:     u16            = 32,
    cursor:           i64            = 0,
    total_dispatched: u64            = 0,
}

fn plsh_id_in_use(sched: ExtScheduler&, id: u32) -> bool {
    for i in sched.tasks.len {
        if sched.tasks[i].active && sched.tasks[i].id == id {
            return true;
        }
    }
    return false;
}

fn alloc_task_id(sched: ExtScheduler&) -> u32 {
    var id:     u32 = if sched.next_task_id == 0 { 1 } else { sched.next_task_id };
    var probes: i64 = 0;
    while probes <= MAX_EXT_TASKS && plsh_id_in_use(sched, id) {
        id = if id == 0xFFFFFFFF { 1 } else { id + 1 };
        probes++;
    }
    sched.next_task_id = if id == 0xFFFFFFFF { 1 } else { id + 1 };
    return id;
}

fn insert_task(
    sched:        ExtScheduler&,
    owner_idx:    u16,
    next_tick:    u64,
    period_ticks: u64,
    tag:          u32,
) -> u32 {
    var slot: i64 = -1;
    for i in sched.tasks.len {
        if !sched.tasks[i].active {
            slot = i;
            break;
        }
    }

    if slot < 0 && sched.tasks.len >= MAX_EXT_TASKS {
        return 0;
    }

    let id = alloc_task_id(sched);
    let task = ExtTask {
        id:           id,
        owner_idx:    owner_idx,
        next_tick:    next_tick,
        period_ticks: period_ticks,
        active:       true,
        callback_tag: tag,
    };

    if slot >= 0 {
        sched.tasks[slot] = task;
    } else {
        sched.tasks.push(task);
    }
    return id;
}

// Schedules a one-shot task to fire at `current_tick + delay_ticks`.
// Returns the assigned non-zero task ID, or `0` if the scheduler is full.
fn schedule_delayed(
    sched:        ExtScheduler&,
    owner_idx:    u16,
    current_tick: u64,
    delay_ticks:  u64,
    tag:          u32,
) -> u32 {
    return insert_task(sched, owner_idx, plsc_sat_add_u64(current_tick, delay_ticks), 0, tag);
}

// Schedules a repeating task starting at `current_tick + delay_ticks` every `period_ticks`.
// Returns `0` if `period_ticks == 0` or the scheduler is full.
fn schedule_repeating(
    sched:        ExtScheduler&,
    owner_idx:    u16,
    current_tick: u64,
    delay_ticks:  u64,
    period_ticks: u64,
    tag:          u32,
) -> u32 {
    if period_ticks == 0 {
        return 0;
    }
    return insert_task(sched, owner_idx, plsc_sat_add_u64(current_tick, delay_ticks), period_ticks, tag);
}

// Cancels a single active task by its ID. Returns `true` if found and cancelled.
fn cancel_task(sched: ExtScheduler&, task_id: u32) -> bool {
    if task_id == 0 {
        return false;
    }
    for i in sched.tasks.len {
        if sched.tasks[i].active && sched.tasks[i].id == task_id {
            sched.tasks[i].active = false;
            return true;
        }
    }
    return false;
}

// Cancels all active tasks owned by `owner_idx`. Returns the number cancelled.
fn cancel_by_owner(sched: ExtScheduler&, owner_idx: u16) -> u32 {
    var cancelled: u32 = 0;
    for i in sched.tasks.len {
        if sched.tasks[i].active && sched.tasks[i].owner_idx == owner_idx {
            sched.tasks[i].active = false;
            cancelled++;
        }
    }
    return cancelled;
}

// Polls due tasks for `current_tick` into `out_tags` and `out_owners`, respecting `max_per_tick`.
// Uses a round-robin cursor so deferred tasks are serviced fairly on subsequent ticks.
fn poll_due_tasks(
    sched:        ExtScheduler&,
    current_tick: u64,
    out_tags:     u32[..32]&,
    out_owners:   u16[..32]&,
) -> u16 {
    out_tags.clear();
    out_owners.clear();

    let total = sched.tasks.len;
    if total == 0 {
        sched.cursor = 0;
        return 0;
    }

    let budget: u16 = if sched.max_per_tick > MAX_EXT_POLL_BATCH {
        MAX_EXT_POLL_BATCH
    } else {
        sched.max_per_tick
    };
    if budget == 0 {
        return 0;
    }

    var start = sched.cursor;
    if start < 0 || start >= total {
        start = 0;
    }

    var fired:   u16 = 0;
    var scanned: i64 = 0;
    var idx = start;

    while scanned < total && fired < budget {
        if sched.tasks[idx].active && sched.tasks[idx].next_tick <= current_tick {
            out_tags.push(sched.tasks[idx].callback_tag);
            out_owners.push(sched.tasks[idx].owner_idx);
            if sched.tasks[idx].period_ticks == 0 {
                sched.tasks[idx].active = false;
            } else {
                sched.tasks[idx].next_tick = plsc_sat_add_u64(current_tick, sched.tasks[idx].period_ticks);
            }
            fired++;
            sched.total_dispatched++;
        }
        idx++;
        if idx >= total {
            idx = 0;
        }
        scanned++;
    }

    sched.cursor = idx;
    return fired;
}

// Returns the number of currently active tasks in the scheduler.
fn active_task_count(sched: ExtScheduler&) -> u32 {
    var count: u32 = 0;
    for i in sched.tasks.len {
        if sched.tasks[i].active {
            count++;
        }
    }
    return count;
}
