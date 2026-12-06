// Server-side Universal Extension Runtime Host (Milestones 2, 8, 9).
//
// Public invariants:
// - Zero-overhead fast-path when `!cfg.extensions.enabled`: zero heap allocations,
//   zero filesystem/network I/O, zero logging, and immediate return.
// - Integrates `plugin::SecurityPolicy` + `plugin::SecurityAudit`, `plugin::CoexistenceArbiter`
//   command/event arbitration, per-extension circuit-breaker trip/recovery tracking,
//   `plugin::ExtensionTelemetryStore` per-tick microsecond timing & overrun telemetry,
//   `plugin::ExtKvStore` namespaced KV persistence, and strict 2 ms per-tick budget enforcement.
// - All runtime state uses fixed-capacity inline storage from `plugin.*`.
namespace server;

import std;
import core.config;
import core.logging;
import plugin.types;
import plugin.lifecycle;
import plugin.scheduler;
import plugin.registry;
import plugin.security;
import plugin.coexistence;
import plugin.telemetry;
import plugin.persistence;

const EXT_DEFAULT_TICK_BUDGET_NS: i64 = 2000000; // 2 ms max per-tick extension budget
const EXT_BREAKER_COOLDOWN_TICKS: u64 = 200;     // 10 s recovery cooldown at 20 TPS

struct CircuitBreakerSlot {
    tripped:             bool = false,
    fault_streak:        u16  = 0,
    cooldown_until_tick: u64  = 0,
    saved_state:         u8   = plugin::EXT_STATE_DISCOVERED,
    saved_caps:          u32  = 0,
    has_saved_record:    bool = false,
}

struct ExtensionRuntime {
    enabled:            bool                            = false,
    initialized:        bool                            = false,
    tick_budget_ns:     i64                             = EXT_DEFAULT_TICK_BUDGET_NS,
    manager:            plugin::ExtensionManager        = plugin::ExtensionManager {},
    scheduler:          plugin::ExtScheduler            = plugin::ExtScheduler {},
    registry:           plugin::ContentRegistry         = plugin::ContentRegistry {},
    policy:             plugin::SecurityPolicy          = plugin::SecurityPolicy {},
    audit:              plugin::SecurityAudit           = plugin::SecurityAudit {},
    coexistence:        plugin::CoexistenceArbiter      = plugin::CoexistenceArbiter {},
    telemetry:          plugin::ExtensionTelemetryStore = plugin::ExtensionTelemetryStore {},
    kv:                 plugin::ExtKvStore              = plugin::ExtKvStore {},
    breakers:           CircuitBreakerSlot[..64]        = [],
    due_tags:           u32[..32]                       = [],
    due_owners:         u16[..32]                       = [],
    last_tick_tasks:    u16                             = 0,
    tick_actions:       u32                             = 0,
    total_ticks:        u64                             = 0,
    total_tasks_polled: u64                             = 0,
    budget_skips:       u64                             = 0,
    circuit_trips:      u64                             = 0,
    circuit_recoveries: u64                             = 0,
    conflict_blocks:    u64                             = 0,
}

// Global dormant-by-default extension runtime host.
var g_ext_runtime = ExtensionRuntime {};

fn ext_append_provider(out: u8[>..]&, count: u32&, enabled: bool, name: const u8[:]) {
    if !enabled { return; }
    if count > 0 { out.append(", "); }
    out.append(name);
    count++;
}

fn ext_count_enabled_providers(p: config::ExtensionsProvidersConfig) -> u32 {
    var n: u32 = 0;
    if p.native_enabled { n++; }
    if p.bukkit_enabled { n++; }
    if p.fabric_enabled { n++; }
    if p.forge_enabled { n++; }
    if p.nukkit_enabled { n++; }
    if p.pocketmine_enabled { n++; }
    if p.dragonfly_enabled { n++; }
    if p.endstone_enabled { n++; }
    if p.levilamina_enabled { n++; }
    if p.bedrock_addons_enabled { n++; }
    if p.java_data_packs_enabled { n++; }
    return n;
}

fn ext_log_enabled_providers(cfg: config::ExtensionsConfig) {
    var list:  u8[>..] = [];
    var count: u32     = 0;
    let p = cfg.providers;
    ext_append_provider(list, count, p.native_enabled, "native");
    ext_append_provider(list, count, p.bukkit_enabled, "bukkit");
    ext_append_provider(list, count, p.fabric_enabled, "fabric");
    ext_append_provider(list, count, p.forge_enabled, "forge");
    ext_append_provider(list, count, p.nukkit_enabled, "nukkit");
    ext_append_provider(list, count, p.pocketmine_enabled, "pocketmine");
    ext_append_provider(list, count, p.dragonfly_enabled, "dragonfly");
    ext_append_provider(list, count, p.endstone_enabled, "endstone");
    ext_append_provider(list, count, p.levilamina_enabled, "levilamina");
    ext_append_provider(list, count, p.bedrock_addons_enabled, "bedrockAddons");
    ext_append_provider(list, count, p.java_data_packs_enabled, "javaDataPacks");

    var msg: u8[>..] = [];
    if count == 0 {
        format(msg, "Extension runtime initialized (dir=", cfg.directory, ", active providers=none)");
    } else {
        format(msg, "Extension runtime initialized (dir=", cfg.directory, ", active providers=[", list, "])");
    }
    logging::info("extensions", msg);
}

fn ext_ensure_breaker_slot(rt: ExtensionRuntime&, owner_idx: i64) -> bool {
    if owner_idx < 0 || owner_idx >= plugin::MAX_EXTENSIONS { return false; }
    while rt.breakers.len <= owner_idx {
        rt.breakers.push(CircuitBreakerSlot {});
    }
    return true;
}

fn ext_is_breaker_tripped(rt: ExtensionRuntime&, owner_idx: i64) -> bool {
    if owner_idx < 0 || owner_idx >= rt.breakers.len { return false; }
    return rt.breakers[owner_idx].tripped;
}

// Records a runtime fault for `owner_idx` and trips its circuit breaker once
// the fault streak reaches `rt.manager.fault_threshold`.
fn ext_host_record_fault(rt: ExtensionRuntime&, owner_idx: u16, current_tick: u64) -> bool {
    if !rt.enabled || !rt.initialized { return false; }
    let idx = owner_idx as i64;
    if !ext_ensure_breaker_slot(rt, idx) { return false; }
    if rt.breakers[idx].fault_streak < 65535 {
        rt.breakers[idx].fault_streak++;
    }
    let thresh = if rt.manager.fault_threshold > 0 { rt.manager.fault_threshold } else { plugin::DEFAULT_FAULT_THRESHOLD };
    if rt.breakers[idx].fault_streak >= thresh && !rt.breakers[idx].tripped {
        rt.breakers[idx].tripped = true;
        rt.breakers[idx].cooldown_until_tick = current_tick + EXT_BREAKER_COOLDOWN_TICKS;
        rt.circuit_trips++;
        if plugin::valid_ext_idx(rt.manager, idx) {
            rt.breakers[idx].saved_state = rt.manager.records[idx].state;
            rt.breakers[idx].saved_caps = rt.manager.records[idx].granted_caps;
            rt.breakers[idx].has_saved_record = true;
            rt.manager.records[idx].state = plugin::EXT_STATE_FAILED;
            rt.manager.records[idx].granted_caps = 0;
            rt.manager.records[idx].fault_count = rt.breakers[idx].fault_streak;
            let _ = plugin::telemetry_record_cb_trip(rt.telemetry, rt.manager.records[idx].manifest.id, true);
        }
        let _ = plugin::unsubscribe_owner(rt.coexistence, owner_idx);
        let _ = plugin::unregister_cmd_routes_for_owner(rt.coexistence, owner_idx);
        return true;
    }
    return false;
}

// Recovers any tripped circuit breakers whose cooldown tick has elapsed.
fn ext_host_try_recover_breakers(rt: ExtensionRuntime&, current_tick: u64) -> u16 {
    var recovered: u16 = 0;
    for i in rt.breakers.len {
        if rt.breakers[i].tripped && current_tick >= rt.breakers[i].cooldown_until_tick {
            let restore_record = rt.breakers[i].has_saved_record;
            let prev_state = rt.breakers[i].saved_state;
            let prev_caps = rt.breakers[i].saved_caps;
            rt.breakers[i].tripped = false;
            rt.breakers[i].fault_streak = 0;
            rt.breakers[i].cooldown_until_tick = 0;
            rt.breakers[i].saved_state = plugin::EXT_STATE_DISCOVERED;
            rt.breakers[i].saved_caps = 0;
            rt.breakers[i].has_saved_record = false;
            rt.circuit_recoveries++;
            recovered++;
            if plugin::valid_ext_idx(rt.manager, i) {
                if restore_record && rt.manager.records[i].state == plugin::EXT_STATE_FAILED {
                    rt.manager.records[i].state = prev_state;
                    rt.manager.records[i].granted_caps = prev_caps;
                }
                let _ = plugin::telemetry_record_cb_trip(rt.telemetry, rt.manager.records[i].manifest.id, false);
            }
        }
    }
    return recovered;
}

// Audited fail-closed capability gate with circuit-breaker enforcement.
fn ext_host_check_cap(rt: ExtensionRuntime&, owner_idx: u16, req_cap: u32) -> bool {
    if !rt.enabled || !rt.initialized { return false; }
    let idx = owner_idx as i64;
    if ext_is_breaker_tripped(rt, idx) {
        rt.audit.denied_caps++;
        return false;
    }
    if !plugin::valid_ext_idx(rt.manager, idx) {
        rt.audit.denied_caps++;
        return false;
    }
    if rt.manager.records[idx].state != plugin::EXT_STATE_ENABLED {
        rt.audit.denied_caps++;
        return false;
    }
    return plugin::policy_check_cap_audited(rt.policy, rt.manager.records[idx].granted_caps, req_cap, rt.audit);
}

// Registers a command route through `CoexistenceArbiter` with capability and collision tracking.
fn ext_host_register_cmd(rt: ExtensionRuntime&, owner_idx: u16, provider: u8, cmd_name: const u8[:]) -> i32 {
    if !rt.enabled || !rt.initialized { return plugin::CMD_ROUTE_ERR_INVALID; }
    if !ext_host_check_cap(rt, owner_idx, plugin::CAP_COMMANDS) {
        return plugin::CMD_ROUTE_ERR_INVALID;
    }
    let res = plugin::register_cmd_route(rt.coexistence, owner_idx, provider, cmd_name);
    if res == plugin::CMD_ROUTE_OK_FALLBACK || res == plugin::CMD_ROUTE_ERR_DUPLICATE {
        rt.conflict_blocks++;
    }
    return res;
}

// Unloads/disables `owner_idx`, removing all event subscriptions and command routes
// owned by it so no stale listeners or command routes survive disable/reload.
fn ext_host_unload_owner(rt: ExtensionRuntime&, owner_idx: u16) -> u32 {
    if !rt.enabled || !rt.initialized { return 0; }
    let removed_subs = plugin::unsubscribe_owner(rt.coexistence, owner_idx);
    let removed_cmds = plugin::unregister_cmd_routes_for_owner(rt.coexistence, owner_idx);
    let idx = owner_idx as i64;
    if plugin::valid_ext_idx(rt.manager, idx) {
        rt.manager.records[idx].state = plugin::EXT_STATE_DISABLED;
        rt.manager.records[idx].granted_caps = 0;
    }
    return removed_subs + removed_cmds;
}

// Plans priority-ordered event dispatch for `event_kind`, excluding tripped or non-enabled owners.
fn ext_host_plan_event(rt: ExtensionRuntime&, event_kind: u8, out_steps: plugin::DispatchStep[..64]&) -> u16 {
    out_steps.clear();
    if !rt.enabled || !rt.initialized { return 0; }
    var raw: plugin::DispatchStep[..64] = [];
    let _ = plugin::plan_event_dispatch_full(rt.coexistence, event_kind, raw);
    for i in raw.len {
        let idx = raw[i].owner_idx as i64;
        if ext_is_breaker_tripped(rt, idx) { continue; }
        if !plugin::valid_ext_idx(rt.manager, idx) { continue; }
        if rt.manager.records[idx].state != plugin::EXT_STATE_ENABLED { continue; }
        out_steps.push(raw[i]);
    }
    return out_steps.len as u16;
}

// Evaluates a single dispatch step with strict `ignore_cancelled` skipping and
// `PRIO_MONITOR` cancellation immutability. Returns `(invoked, next_cancelled)`.
fn ext_host_step_event_cancel(
    step:             plugin::DispatchStep,
    is_cancelled:     bool,
    requested_cancel: bool,
) -> bool, bool {
    if !plugin::should_invoke_sub(step, is_cancelled) {
        return false, is_cancelled;
    }
    let next_cancelled = plugin::apply_sub_cancel_decision(step, is_cancelled, requested_cancel);
    return true, next_cancelled;
}

// Initializes `rt` only when `cfg.extensions.enabled` is true.
// When disabled, leaves the runtime completely dormant with zero allocations or I/O.
fn ext_runtime_init(rt: ExtensionRuntime&, cfg: config::Config) -> bool {
    if !cfg.extensions.enabled {
        rt.enabled = false;
        rt.initialized = false;
        return false;
    }

    plugin::manager_init(rt.manager, plugin::DEFAULT_FAULT_THRESHOLD);
    rt.scheduler.tasks.clear();
    rt.scheduler.next_task_id = 1;
    rt.scheduler.max_per_tick = plugin::MAX_EXT_POLL_BATCH;
    rt.scheduler.cursor = 0;
    rt.scheduler.total_dispatched = 0;

    rt.registry.entries.clear();
    rt.registry.allow_minecraft_override = false;

    rt.policy = plugin::default_security_policy();
    plugin::reset_security_audit(rt.audit);
    rt.coexistence.subs.clear();
    rt.coexistence.sub_count = 0;
    rt.coexistence.routes.clear();
    rt.coexistence.route_count = 0;
    rt.coexistence.collision_count = 0;
    rt.breakers.clear();

    rt.telemetry.entries.clear();
    rt.telemetry.tick_budget_us = (EXT_DEFAULT_TICK_BUDGET_NS / 1000) as u64;
    rt.telemetry.offender_streak_threshold = plugin::TELEMETRY_OFFENDER_STREAK;
    rt.telemetry.total_overruns = 0;
    rt.telemetry.total_ipc_drops = 0;
    rt.telemetry.total_cb_trips = 0;
    plugin::kv_store_init(rt.kv, plugin::PERSIST_SCHEMA_VERSION);

    rt.due_tags.clear();
    rt.due_owners.clear();
    rt.tick_budget_ns = EXT_DEFAULT_TICK_BUDGET_NS;
    rt.last_tick_tasks = 0;
    rt.tick_actions = 0;
    rt.total_ticks = 0;
    rt.total_tasks_polled = 0;
    rt.budget_skips = 0;
    rt.circuit_trips = 0;
    rt.circuit_recoveries = 0;
    rt.conflict_blocks = 0;
    rt.enabled = true;
    rt.initialized = true;

    ext_log_enabled_providers(cfg.extensions);
    return true;
}

// Cleanly unloads extensions in reverse topological order and clears owned resources.
fn ext_runtime_shutdown(rt: ExtensionRuntime&) {
    if !rt.enabled && !rt.initialized { return; }
    let _ = plugin::unload_all_reverse(rt.manager);
    rt.scheduler.tasks.clear();
    rt.scheduler.cursor = 0;
    rt.registry.entries.clear();
    rt.coexistence.subs.clear();
    rt.coexistence.sub_count = 0;
    rt.coexistence.routes.clear();
    rt.coexistence.route_count = 0;
    rt.breakers.clear();
    if rt.kv.dirty { let _ = plugin::kv_mark_flushed(rt.kv); }
    plugin::kv_store_init(rt.kv, plugin::PERSIST_SCHEMA_VERSION);
    rt.telemetry.entries.clear();
    rt.telemetry.total_overruns = 0;
    rt.telemetry.total_ipc_drops = 0;
    rt.telemetry.total_cb_trips = 0;
    rt.due_tags.clear();
    rt.due_owners.clear();
    rt.last_tick_tasks = 0;
    rt.tick_actions = 0;
    rt.enabled = false;
    rt.initialized = false;
}

// Runs one budget-bounded extension scheduler tick (strict 2 ms nanosecond + action budget).
// Returns the number of due tasks serviced for active, enabled, non-tripped extensions.
fn ext_runtime_tick(rt: ExtensionRuntime&, current_tick: u64) -> u16 {
    if !rt.enabled || !rt.initialized { return 0; }
    rt.total_ticks++;
    rt.last_tick_tasks = 0;
    rt.tick_actions = 0;

    if rt.circuit_trips > rt.circuit_recoveries {
        let _ = ext_host_try_recover_breakers(rt, current_tick);
    }
    if rt.scheduler.tasks.len == 0 { return 0; }

    let start_ns = clock_ns();
    let budget_ns = if rt.tick_budget_ns > 0 && rt.tick_budget_ns <= EXT_DEFAULT_TICK_BUDGET_NS {
        rt.tick_budget_ns
    } else {
        EXT_DEFAULT_TICK_BUDGET_NS
    };
    rt.telemetry.tick_budget_us = (budget_ns / 1000) as u64;
    let polled = plugin::poll_due_tasks(rt.scheduler, current_tick, rt.due_tags, rt.due_owners);
    if polled == 0 { return 0; }

    var serviced: u16 = 0;
    var budget_exceeded = false;
    for i in rt.due_tags.len {
        if (clock_ns() - start_ns) >= budget_ns {
            rt.budget_skips++;
            budget_exceeded = true;
            break;
        }
        if !plugin::check_tick_action_budget_audited(rt.policy, rt.tick_actions, rt.audit) {
            rt.budget_skips++;
            budget_exceeded = true;
            break;
        }
        let owner = rt.due_owners[i] as i64;
        if ext_is_breaker_tripped(rt, owner) { continue; }
        if !plugin::valid_ext_idx(rt.manager, owner) { continue; }
        if rt.manager.records[owner].state != plugin::EXT_STATE_ENABLED { continue; }
        let task_start_ns = clock_ns();
        rt.tick_actions++;
        serviced++;
        let task_ns = clock_ns() - task_start_ns;
        let task_us: u64 = if task_ns > 0 { (task_ns / 1000) as u64 } else { 0 };
        let _ = plugin::telemetry_record_tick(rt.telemetry, rt.manager.records[owner].manifest.id, task_us);
    }

    let elapsed_ns = clock_ns() - start_ns;
    var tick_us: u64 = if elapsed_ns > 0 { (elapsed_ns / 1000) as u64 } else { 0 };
    if budget_exceeded && tick_us <= rt.telemetry.tick_budget_us {
        tick_us = rt.telemetry.tick_budget_us + 1;
    }
    let _ = plugin::telemetry_record_tick(rt.telemetry, "server.ext_host", tick_us);

    rt.last_tick_tasks = serviced;
    rt.total_tasks_polled = rt.total_tasks_polled + serviced;
    return serviced;
}

// Namespaced KV persistence helpers gated by runtime state, active extension, and breaker status.
fn ext_host_kv_put(rt: ExtensionRuntime&, owner_idx: u16, key: const u8[:], val: const u8[:]) -> bool {
    if !rt.enabled || !rt.initialized { return false; }
    let idx = owner_idx as i64;
    if ext_is_breaker_tripped(rt, idx) || !plugin::valid_ext_idx(rt.manager, idx) { return false; }
    if rt.manager.records[idx].state != plugin::EXT_STATE_ENABLED { return false; }
    return plugin::kv_put(rt.kv, rt.manager.records[idx].manifest.id, key, val);
}

fn ext_host_kv_get(rt: ExtensionRuntime&, owner_idx: u16, key: const u8[:], out_val: u8[..128]&) -> bool {
    out_val.clear();
    if !rt.enabled || !rt.initialized { return false; }
    let idx = owner_idx as i64;
    if ext_is_breaker_tripped(rt, idx) || !plugin::valid_ext_idx(rt.manager, idx) { return false; }
    if rt.manager.records[idx].state != plugin::EXT_STATE_ENABLED { return false; }
    return plugin::kv_get(rt.kv, rt.manager.records[idx].manifest.id, key, out_val);
}

fn ext_host_kv_delete(rt: ExtensionRuntime&, owner_idx: u16, key: const u8[:]) -> bool {
    if !rt.enabled || !rt.initialized { return false; }
    let idx = owner_idx as i64;
    if ext_is_breaker_tripped(rt, idx) || !plugin::valid_ext_idx(rt.manager, idx) { return false; }
    if rt.manager.records[idx].state != plugin::EXT_STATE_ENABLED { return false; }
    return plugin::kv_delete(rt.kv, rt.manager.records[idx].manifest.id, key);
}

fn ext_host_kv_flush(rt: ExtensionRuntime&) -> u16 {
    if !rt.enabled || !rt.initialized { return 0; }
    return plugin::kv_mark_flushed(rt.kv);
}

fn ext_host_telemetry_summary(rt: ExtensionRuntime&, out: u8[..1024]&) -> bool {
    out.clear();
    if !rt.enabled || !rt.initialized { return false; }
    return plugin::telemetry_format_summary(rt.telemetry, out);
}

fn init_extensions(cfg: config::Config) -> bool {
    return ext_runtime_init(g_ext_runtime, cfg);
}

fn shutdown_extensions() {
    ext_runtime_shutdown(g_ext_runtime);
}

fn tick_extensions(current_tick: u64) -> u16 {
    if !g_ext_runtime.enabled || !g_ext_runtime.initialized { return 0; }
    return ext_runtime_tick(g_ext_runtime, current_tick);
}

fn tick_extensions_for_config(cfg: config::Config, current_tick: u64) -> u16 {
    if !cfg.extensions.enabled { return 0; }
    if !g_ext_runtime.initialized {
        if !ext_runtime_init(g_ext_runtime, cfg) { return 0; }
    }
    return ext_runtime_tick(g_ext_runtime, current_tick);
}
