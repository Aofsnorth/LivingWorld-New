// Wave 10 unit tests for M2+M8 deterministic extension event bus (`event_bus.goose`).
import std;
import lw from "../src";
import lw.plugin.event_bus;

var g_pass: i64 = 0;
var g_fail: i64 = 0;

fn check(cond: bool, msg: const u8[:]) {
    if cond {
        g_pass++;
    } else {
        g_fail++;
        var out: u8[>..] = [];
        format(out, "FAIL: ", msg, "\n");
        print(out);
    }
}

fn eq_bytes(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn test_init_and_priorities() {
    check(plugin::event_priority_is_valid(plugin::EVENT_PRIORITY_LOWEST), "LOWEST valid");
    check(plugin::event_priority_is_valid(plugin::EVENT_PRIORITY_MONITOR), "MONITOR valid");
    check(!plugin::event_priority_is_valid(6), "priority 6 invalid");
    check(!plugin::event_priority_is_readonly(plugin::EVENT_PRIORITY_HIGHEST), "HIGHEST mutable");
    check(plugin::event_priority_is_readonly(plugin::EVENT_PRIORITY_MONITOR), "MONITOR readonly");
    check(eq_bytes(plugin::event_priority_name(plugin::EVENT_PRIORITY_LOWEST), "lowest"), "name lowest");
    check(eq_bytes(plugin::event_priority_name(plugin::EVENT_PRIORITY_LOW), "low"), "name low");
    check(eq_bytes(plugin::event_priority_name(plugin::EVENT_PRIORITY_NORMAL), "normal"), "name normal");
    check(eq_bytes(plugin::event_priority_name(plugin::EVENT_PRIORITY_HIGH), "high"), "name high");
    check(eq_bytes(plugin::event_priority_name(plugin::EVENT_PRIORITY_HIGHEST), "highest"), "name highest");
    check(eq_bytes(plugin::event_priority_name(plugin::EVENT_PRIORITY_MONITOR), "monitor"), "name monitor");
    check(eq_bytes(plugin::event_priority_name(99), "unknown"), "name unknown");

    var bus = plugin::EventBus {};
    plugin::event_bus_init(bus);
    check(bus.active_count == 0 && bus.next_seq == 1 && bus.monitor_violations == 0, "init zeroes bus");
    check(plugin::event_bus_register(bus, "", 1, plugin::EVENT_PRIORITY_NORMAL, false) == plugin::EVENT_BUS_ERR_INVALID, "reject empty ext id");
    check(plugin::event_bus_register(bus, "ext_bad", 1, 7, false) == plugin::EVENT_BUS_ERR_INVALID, "reject invalid priority");
}

fn test_deterministic_ordering() {
    var bus = plugin::EventBus {};
    plugin::event_bus_init(bus);

    let i_mon = plugin::event_bus_register(bus, "ext_mon", 10, plugin::EVENT_PRIORITY_MONITOR, false);
    let i_n1 = plugin::event_bus_register(bus, "ext_n1", 10, plugin::EVENT_PRIORITY_NORMAL, false);
    let i_low0 = plugin::event_bus_register(bus, "ext_l0", 10, plugin::EVENT_PRIORITY_LOWEST, false);
    let i_hi1 = plugin::event_bus_register(bus, "ext_h1", 10, plugin::EVENT_PRIORITY_HIGHEST, false);
    let i_n2 = plugin::event_bus_register(bus, "ext_n2", 10, plugin::EVENT_PRIORITY_NORMAL, false);
    let i_low1 = plugin::event_bus_register(bus, "ext_l1", 10, plugin::EVENT_PRIORITY_LOW, false);
    let i_hi0 = plugin::event_bus_register(bus, "ext_h0", 10, plugin::EVENT_PRIORITY_HIGH, false);
    let _ = plugin::event_bus_register(bus, "ext_other", 99, plugin::EVENT_PRIORITY_NORMAL, false);
    check(bus.active_count == 8, "8 listeners registered across LOWEST..MONITOR");

    var batch = plugin::EventDispatchBatch {};
    let n = plugin::event_bus_collect_ordered(bus, 10, false, batch);
    check(n == 7 && batch.count == 7, "collects only 7 listeners for event_kind 10");
    check(batch.indices[0] == i_low0 && !batch.readonly[0], "order[0] LOWEST");
    check(batch.indices[1] == i_low1 && !batch.readonly[1], "order[1] LOW");
    check(batch.indices[2] == i_n1 && !batch.readonly[2], "order[2] NORMAL seq 1");
    check(batch.indices[3] == i_n2 && !batch.readonly[3], "order[3] NORMAL seq 2");
    check(batch.indices[4] == i_hi0 && !batch.readonly[4], "order[4] HIGH");
    check(batch.indices[5] == i_hi1 && !batch.readonly[5], "order[5] HIGHEST");
    check(batch.indices[6] == i_mon && batch.readonly[6], "order[6] MONITOR readonly=true");
}

fn test_ignore_cancelled_and_monitor_policy() {
    var bus = plugin::EventBus {};
    plugin::event_bus_init(bus);

    let i_norm = plugin::event_bus_register(bus, "ext_norm", 5, plugin::EVENT_PRIORITY_NORMAL, false);
    let i_skip = plugin::event_bus_register(bus, "ext_skip", 5, plugin::EVENT_PRIORITY_HIGH, true);
    let i_mon = plugin::event_bus_register(bus, "ext_mon", 5, plugin::EVENT_PRIORITY_MONITOR, false);

    var b_open = plugin::EventDispatchBatch {};
    check(plugin::event_bus_collect_ordered(bus, 5, false, b_open) == 3, "all 3 run when not cancelled");

    var b_canc = plugin::EventDispatchBatch {};
    check(plugin::event_bus_collect_ordered(bus, 5, true, b_canc) == 2, "ignore_cancelled listener skipped when cancelled");
    check(b_canc.indices[0] == i_norm && b_canc.indices[1] == i_mon, "remaining order excludes ext_skip");
    check(i_skip >= 0, "ext_skip index valid");

    check(plugin::event_bus_can_mutate(bus.listeners[i_norm]), "NORMAL can mutate");
    check(!plugin::event_bus_can_mutate(bus.listeners[i_mon]), "MONITOR cannot mutate");

    var cancelled = false;
    cancelled = plugin::event_bus_apply_cancel(bus, i_norm, cancelled, true);
    check(cancelled && bus.monitor_violations == 0, "NORMAL can cancel event");

    // MONITOR attempting to un-cancel must be blocked and increment monitor_violations
    cancelled = plugin::event_bus_apply_cancel(bus, i_mon, cancelled, false);
    check(cancelled && bus.monitor_violations == 1, "MONITOR un-cancel blocked + violation=1");

    // MONITOR observing without changing state does not count as violation
    cancelled = plugin::event_bus_apply_cancel(bus, i_mon, cancelled, true);
    check(cancelled && bus.monitor_violations == 1, "MONITOR no-op does not increment violation");

    // NORMAL un-cancels, then MONITOR tries to cancel -> blocked + violation=2
    cancelled = plugin::event_bus_apply_cancel(bus, i_norm, cancelled, false);
    check(!cancelled, "NORMAL can un-cancel");
    cancelled = plugin::event_bus_apply_cancel(bus, i_mon, cancelled, true);
    check(!cancelled && bus.monitor_violations == 2, "MONITOR cancel blocked + violation=2");

    plugin::event_bus_record_dispatch(bus, true);
    plugin::event_bus_record_dispatch(bus, false);
    check(bus.total_dispatched == 2 && bus.total_cancelled == 1, "dispatch counters tracked");
}

fn test_unregister_and_capacity_overflow() {
    var bus = plugin::EventBus {};
    plugin::event_bus_init(bus);

    let _ = plugin::event_bus_register(bus, "ext_a", 1, plugin::EVENT_PRIORITY_LOW, false);
    let _ = plugin::event_bus_register(bus, "ext_a", 2, plugin::EVENT_PRIORITY_HIGH, false);
    let _ = plugin::event_bus_register(bus, "ext_b", 1, plugin::EVENT_PRIORITY_NORMAL, false);
    check(bus.active_count == 3, "3 active before unregister");

    let removed = plugin::event_bus_unregister_extension(bus, "ext_a");
    check(removed == 2 && bus.active_count == 1, "unregister ext_a removes 2 listeners");
    check(plugin::event_bus_unregister_extension(bus, "ext_a") == 0, "second unregister returns 0");

    var batch = plugin::EventDispatchBatch {};
    check(plugin::event_bus_collect_ordered(bus, 1, false, batch) == 1, "only ext_b remains on kind 1");

    // Fill remaining 63 slots to hit EVENT_BUS_CAP (64) and verify overflow rejection
    var fill_ok = true;
    var k: i64 = 0;
    while k < 63 {
        let rc = plugin::event_bus_register(bus, "ext_fill", 3, plugin::EVENT_PRIORITY_NORMAL, false);
        if rc < 0 { fill_ok = false; }
        k += 1;
    }
    check(fill_ok && bus.active_count == 64 && bus.listeners.len == plugin::EVENT_BUS_CAP, "filled to exact cap 64 via slot reuse");
    check(plugin::event_bus_register(bus, "ext_over", 3, plugin::EVENT_PRIORITY_NORMAL, false) == plugin::EVENT_BUS_ERR_FULL, "65th listener rejected with EVENT_BUS_ERR_FULL");

    check(plugin::event_bus_unregister_extension(bus, "ext_b") == 1 && bus.active_count == 63, "unregister ext_b frees 1 slot");
    let reused = plugin::event_bus_register(bus, "ext_reused", 3, plugin::EVENT_PRIORITY_HIGH, false);
    check(reused >= 0 && bus.active_count == 64, "new listener reuses freed slot");
}

fn main() {
    test_init_and_priorities();
    test_deterministic_ordering();
    test_ignore_cancelled_and_monitor_policy();
    test_unregister_and_capacity_overflow();
    var summary: u8[>..] = [];
    format(summary, "test_event_bus: ", g_pass, " passed, ", g_fail, " failed\n");
    print(summary);
    assert(g_fail == 0);
}
