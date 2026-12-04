// M9 Native Goose Tick Overhead Benchmark (Wave 11).
//
// Measures 10,000 ticks of `server::ext_runtime_tick`:
//   1. `extensions.enabled = false` (dormant fast-path)
//   2. `extensions.enabled = true`  (active empty tick loop)
//   3. `extensions.enabled = true`  (active tick loop with 1 repeating scheduled task)
// Prints total elapsed microseconds, nanoseconds/tick, and asserts all stay well under
// the 2 ms (2,000,000 ns) per-tick extension SLA budget.
import std;
import lw from "../src";
import lw.core.config;
import lw.plugin.types;
import lw.plugin.scheduler;
import lw.server.extension_host;

const BENCH_TICKS:             i64 = 10000;
const DORMANT_MAX_NS_PER_TICK: i64 = 50000;  // 50 us ceiling (fast-path is typically < 100 ns)
const ACTIVE_MAX_NS_PER_TICK:  i64 = 500000; // 500 us ceiling (4x headroom below 2 ms SLA)

fn print_metric(label: const u8[:], elapsed_ns: i64, ticks: i64, serviced: u64) {
    let total_us = elapsed_ns / 1000;
    let ns_per_tick = elapsed_ns / ticks;
    let us_whole = ns_per_tick / 1000;
    let us_frac = ns_per_tick % 1000;
    let zpad = if us_frac < 10 {
        "00"
    } else if us_frac < 100 {
        "0"
    } else {
        ""
    };
    var line: u8[>..] = [];
    format(
        line,
        "[BENCH] ",
        label,
        ": ticks=",
        ticks,
        " serviced=",
        serviced,
        " total_us=",
        total_us,
        " ns/tick=",
        ns_per_tick,
        " us/tick=",
        us_whole,
        ".",
        zpad,
        us_frac,
    );
    print(line, "\n");
}

fn bench_dormant() -> i64 {
    var cfg = config::Config {};
    cfg.extensions.enabled = false;
    var rt = server::ExtensionRuntime {};
    let ok = server::ext_runtime_init(rt, cfg);
    assert(!ok);
    assert(!rt.enabled);
    assert(!rt.initialized);

    var serviced_total: u64 = 0;
    let t0 = clock_ns();
    for i in BENCH_TICKS {
        serviced_total += server::ext_runtime_tick(rt, (i + 1) as u64);
    }
    let elapsed_ns = clock_ns() - t0;

    assert(serviced_total == 0);
    assert(rt.total_ticks == 0);
    print_metric("dormant(enabled=false)", elapsed_ns, BENCH_TICKS, serviced_total);

    let ns_per_tick = elapsed_ns / BENCH_TICKS;
    assert(ns_per_tick < DORMANT_MAX_NS_PER_TICK);
    return ns_per_tick;
}

fn bench_active_idle() -> i64 {
    var cfg = config::Config {};
    cfg.extensions.enabled = true;
    cfg.extensions.providers.native_enabled = true;
    var rt = server::ExtensionRuntime {};
    let ok = server::ext_runtime_init(rt, cfg);
    assert(ok);
    assert(rt.enabled);
    assert(rt.initialized);

    var serviced_total: u64 = 0;
    let t0 = clock_ns();
    for i in BENCH_TICKS {
        serviced_total += server::ext_runtime_tick(rt, (i + 1) as u64);
    }
    let elapsed_ns = clock_ns() - t0;

    assert(serviced_total == 0);
    assert(rt.total_ticks == BENCH_TICKS as u64);
    print_metric("active_idle(enabled=true,tasks=0)", elapsed_ns, BENCH_TICKS, serviced_total);

    let ns_per_tick = elapsed_ns / BENCH_TICKS;
    assert(ns_per_tick < ACTIVE_MAX_NS_PER_TICK);
    server::ext_runtime_shutdown(rt);
    assert(!rt.enabled);
    return ns_per_tick;
}

fn bench_active_dispatched() -> i64 {
    var cfg = config::Config {};
    cfg.extensions.enabled = true;
    cfg.extensions.providers.native_enabled = true;
    var rt = server::ExtensionRuntime {};
    let ok = server::ext_runtime_init(rt, cfg);
    assert(ok);

    let tid = plugin::insert_task(rt.scheduler, 0, 1, 1, 1001);
    assert(tid != 0);

    var serviced_total: u64 = 0;
    let t0 = clock_ns();
    for i in BENCH_TICKS {
        serviced_total += server::ext_runtime_tick(rt, (i + 1) as u64);
    }
    let elapsed_ns = clock_ns() - t0;

    assert(serviced_total == BENCH_TICKS as u64);
    assert(rt.total_ticks == BENCH_TICKS as u64);
    assert(rt.budget_skips == 0);
    print_metric("active_dispatched(enabled=true,tasks=1)", elapsed_ns, BENCH_TICKS, serviced_total);

    let ns_per_tick = elapsed_ns / BENCH_TICKS;
    assert(ns_per_tick < ACTIVE_MAX_NS_PER_TICK);
    assert(ns_per_tick < server::EXT_DEFAULT_TICK_BUDGET_NS);
    server::ext_runtime_shutdown(rt);
    assert(!rt.enabled);
    return ns_per_tick;
}

fn main() {
    let dormant_ns = bench_dormant();
    let idle_ns = bench_active_idle();
    let active_ns = bench_active_dispatched();
    assert(dormant_ns <= active_ns + 5000);
    var summary: u8[>..] = [];
    format(
        summary,
        "PASS bench_extension_overhead: dormant=",
        dormant_ns,
        "ns/tick idle=",
        idle_ns,
        "ns/tick active=",
        active_ns,
        "ns/tick (budget=2000000ns/tick)",
    );
    print(summary, "\n");
}
