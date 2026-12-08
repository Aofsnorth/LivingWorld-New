// Milestone 8 Multi-Provider Coexistence & Priority Arbitration.
//
// Public invariants:
// - Hard DAG rule: imports ONLY `std` and intra-package `plugin.types` (zero cross-layer `src/` deps).
// - Zero-heap fixed-capacity tables (`MAX_EVENT_SUBS = 256`, `MAX_CMD_ROUTES = 128`).
// - Deterministic event dispatch ordering by `(priority, owner_idx, provider)` across mixed providers.
// - Command registration never silently clobbers an existing primary route; collisions fall back to `provider:cmd`.
namespace plugin;

import std;
import plugin.types;

// ==================== Priority Tiers ====================

const PRIO_LOWEST:  u8 = 0;
const PRIO_LOW:     u8 = 1;
const PRIO_NORMAL:  u8 = 2;
const PRIO_HIGH:    u8 = 3;
const PRIO_HIGHEST: u8 = 4;
const PRIO_MONITOR: u8 = 5;

const MAX_EVENT_SUBS:    i64 = 256;
const MAX_CMD_ROUTES:    i64 = 128;
const MAX_DISPATCH_PLAN: i64 = 64;

// Command route registration return codes.
const CMD_ROUTE_OK_PRIMARY:    i32 = 0;
const CMD_ROUTE_OK_FALLBACK:   i32 = 1;
const CMD_ROUTE_ERR_INVALID:   i32 = -1;
const CMD_ROUTE_ERR_FULL:      i32 = -2;
const CMD_ROUTE_ERR_DUPLICATE: i32 = -3;

// ==================== Value Structs ====================

struct EventSub {
    owner_idx:        u16  = 0,
    provider:         u8   = PROVIDER_NATIVE,
    event_kind:       u8   = 0,
    priority:         u8   = PRIO_NORMAL,
    ignore_cancelled: bool = false,
    active:           bool = false,
}

struct DispatchStep {
    owner_idx:        u16  = 0,
    provider:         u8   = PROVIDER_NATIVE,
    priority:         u8   = PRIO_NORMAL,
    ignore_cancelled: bool = false,
    read_only:        bool = false,
}

struct CmdRoute {
    cmd:        u8[..64] = "",
    namespaced: u8[..96] = "",
    owner_idx:  u16      = 0,
    provider:   u8       = PROVIDER_NATIVE,
    is_primary: bool     = true,
    active:     bool     = false,
}

struct CoexistenceArbiter {
    subs:                    EventSub[..256] = [],
    sub_count:               u16             = 0,
    routes:                  CmdRoute[..128] = [],
    route_count:             u16             = 0,
    collision_count:         u32             = 0,
    dispatch_overflow_count: u32             = 0,
    last_plan_dropped:       u16             = 0,
}

// ==================== Internal Helpers ====================

fn coex_lower(c: u8) -> u8 {
    return if c >= 'A' && c <= 'Z' { c + 32 } else { c };
}

fn coex_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn coex_normalize_cmd(dst: u8[..64]&, raw: const u8[:]) -> bool {
    dst.clear();
    var a: i64 = 0;
    var b: i64 = raw.len;
    while a < b && (raw[a] == ' ' || raw[a] == '\t' || raw[a] == '/') { a++; }
    while b > a && (raw[b - 1] == ' ' || raw[b - 1] == '\t' || raw[b - 1] == '\r' || raw[b - 1] == '\n') { b--; }
    if a >= b || (b - a) > 63 { return false; }
    for i in a..b {
        let c = coex_lower(raw[i]);
        let ok = (c >= 'a' && c <= 'z')
            || (c >= '0' && c <= '9')
            || c == '_'
            || c == '-'
            || c == '.';
        if !ok {
            dst.clear();
            return false;
        }
        dst.push(c);
    }
    return dst.len > 0;
}

fn coex_build_namespaced(dst: u8[..96]&, provider: u8, cmd: const u8[:]) -> bool {
    dst.clear();
    let pfx = provider_name(provider);
    if pfx.len + 1 + cmd.len > 95 { return false; }
    for i in pfx.len { dst.push(pfx[i]); }
    dst.push(':');
    for i in cmd.len { dst.push(cmd[i]); }
    return true;
}

fn coex_build_namespaced_owner(dst: u8[..96]&, provider: u8, owner_idx: u16, cmd: const u8[:]) -> bool {
    dst.clear();
    var tmp: u8[>..] = [];
    format(tmp, provider_name(provider), "_", owner_idx, ":", cmd);
    if tmp.len > 95 { return false; }
    for i in tmp.len { dst.push(tmp[i]); }
    return true;
}

fn coex_sub_less(a: EventSub, b: EventSub) -> bool {
    if a.priority != b.priority { return a.priority < b.priority; }
    if a.owner_idx != b.owner_idx { return a.owner_idx < b.owner_idx; }
    return a.provider < b.provider;
}

// ==================== Event Subscription & Dispatch Planning ====================

fn subscribe_event(
    arb:              CoexistenceArbiter&,
    owner_idx:        u16,
    provider:         u8,
    event_kind:       u8,
    priority:         u8,
    ignore_cancelled: bool,
) -> bool {
    if priority > PRIO_MONITOR || provider > PROVIDER_JAVA_DATAPACK { return false; }

    var free_idx: i64 = -1;
    for i in arb.subs.len {
        if arb.subs[i].active {
            if arb.subs[i].owner_idx == owner_idx && arb.subs[i].provider == provider && arb.subs[i].event_kind == event_kind {
                arb.subs[i].priority = priority;
                arb.subs[i].ignore_cancelled = ignore_cancelled;
                return true;
            }
        } else if free_idx < 0 {
            free_idx = i;
        }
    }

    let entry = EventSub {
        owner_idx:        owner_idx,
        provider:         provider,
        event_kind:       event_kind,
        priority:         priority,
        ignore_cancelled: ignore_cancelled,
        active:           true,
    };

    if free_idx >= 0 {
        arb.subs[free_idx] = entry;
        arb.sub_count++;
        return true;
    }
    if arb.subs.len >= MAX_EVENT_SUBS { return false; }
    arb.subs.push(entry);
    arb.sub_count++;
    return true;
}

fn unsubscribe_owner(arb: CoexistenceArbiter&, owner_idx: u16) -> u32 {
    var removed: u32 = 0;
    for i in arb.subs.len {
        if arb.subs[i].active && arb.subs[i].owner_idx == owner_idx {
            arb.subs[i].active = false;
            if arb.sub_count > 0 { arb.sub_count--; }
            removed++;
        }
    }
    return removed;
}

fn coex_insert_plan(chosen: EventSub[..256]&, s: EventSub) -> bool {
    if chosen.len >= MAX_EVENT_SUBS {
        return false;
    }
    chosen.push(s);
    var j = chosen.len - 1;
    while j > 0 && coex_sub_less(chosen[j], chosen[j - 1]) {
        let tmp = chosen[j - 1];
        chosen[j - 1] = chosen[j];
        chosen[j] = tmp;
        j--;
    }
    return true;
}

fn plan_event_dispatch(
    arb:           CoexistenceArbiter&,
    event_kind:    u8,
    out_owners:    u16[..64]&,
    out_providers: u8[..64]&,
) -> u16 {
    out_owners.clear();
    out_providers.clear();
    arb.last_plan_dropped = 0;

    var chosen: EventSub[..256] = [];
    for i in arb.subs.len {
        let s = arb.subs[i];
        if !s.active || s.event_kind != event_kind || s.priority > PRIO_MONITOR { continue; }
        let _ = coex_insert_plan(chosen, s);
    }

    var limit: i64 = chosen.len;
    if limit > MAX_DISPATCH_PLAN {
        let dropped = (chosen.len - MAX_DISPATCH_PLAN) as u16;
        arb.last_plan_dropped = dropped;
        arb.dispatch_overflow_count = arb.dispatch_overflow_count + dropped;
        limit = MAX_DISPATCH_PLAN;
    }

    for i in limit {
        out_owners.push(chosen[i].owner_idx);
        out_providers.push(chosen[i].provider);
    }
    return limit as u16;
}

// Builds a full priority-ordered dispatch plan preserving `ignore_cancelled` and
// marking `PRIO_MONITOR` steps `read_only` so callers enforce cancellation immutability.
fn plan_event_dispatch_full(
    arb:        CoexistenceArbiter&,
    event_kind: u8,
    out_steps:  DispatchStep[..64]&,
) -> u16 {
    out_steps.clear();
    arb.last_plan_dropped = 0;

    var chosen: EventSub[..256] = [];
    for i in arb.subs.len {
        let s = arb.subs[i];
        if !s.active || s.event_kind != event_kind || s.priority > PRIO_MONITOR { continue; }
        let _ = coex_insert_plan(chosen, s);
    }

    var limit: i64 = chosen.len;
    if limit > MAX_DISPATCH_PLAN {
        let dropped = (chosen.len - MAX_DISPATCH_PLAN) as u16;
        arb.last_plan_dropped = dropped;
        arb.dispatch_overflow_count = arb.dispatch_overflow_count + dropped;
        limit = MAX_DISPATCH_PLAN;
    }

    for i in limit {
        let s = chosen[i];
        out_steps.push(DispatchStep {
            owner_idx:        s.owner_idx,
            provider:         s.provider,
            priority:         s.priority,
            ignore_cancelled: s.ignore_cancelled,
            read_only:        s.priority == PRIO_MONITOR,
        });
    }
    return limit as u16;
}

// Builds an untruncated priority-ordered dispatch plan up to `MAX_EVENT_SUBS` (256),
// avoiding the 64-slot cap of `plan_event_dispatch_full`.
fn plan_event_dispatch_all(
    arb:        CoexistenceArbiter&,
    event_kind: u8,
    out_steps:  DispatchStep[..256]&,
) -> u16 {
    out_steps.clear();
    arb.last_plan_dropped = 0;

    var chosen: EventSub[..256] = [];
    for i in arb.subs.len {
        let s = arb.subs[i];
        if !s.active || s.event_kind != event_kind || s.priority > PRIO_MONITOR { continue; }
        let _ = coex_insert_plan(chosen, s);
    }

    for i in chosen.len {
        let s = chosen[i];
        out_steps.push(DispatchStep {
            owner_idx:        s.owner_idx,
            provider:         s.provider,
            priority:         s.priority,
            ignore_cancelled: s.ignore_cancelled,
            read_only:        s.priority == PRIO_MONITOR,
        });
    }
    return chosen.len as u16;
}

// Returns false when a listener opted into `ignore_cancelled` and the event is already cancelled.
fn should_invoke_sub(step: DispatchStep, is_cancelled: bool) -> bool {
    return !(is_cancelled && step.ignore_cancelled);
}

// Applies a listener's cancellation decision while strictly preventing `PRIO_MONITOR`
// (or skipped `ignore_cancelled`) listeners from mutating cancellation state.
fn apply_sub_cancel_decision(step: DispatchStep, current_cancelled: bool, requested_cancelled: bool) -> bool {
    if !should_invoke_sub(step, current_cancelled) { return current_cancelled; }
    if step.priority == PRIO_MONITOR || step.read_only { return current_cancelled; }
    return requested_cancelled;
}

// ==================== Command Routing & Collision Arbitration ====================

fn register_cmd_route(
    arb:       CoexistenceArbiter&,
    owner_idx: u16,
    provider:  u8,
    cmd_name:  const u8[:],
) -> i32 {
    if provider > PROVIDER_JAVA_DATAPACK {
        return CMD_ROUTE_ERR_INVALID;
    }
    var norm: u8[..64] = "";
    if !coex_normalize_cmd(norm, cmd_name) {
        return CMD_ROUTE_ERR_INVALID;
    }

    var ns: u8[..96] = "";
    if !coex_build_namespaced(ns, provider, norm) {
        return CMD_ROUTE_ERR_INVALID;
    }

    var has_primary = false;
    var provider_ns_taken = false;
    var free_idx: i64 = -1;
    for i in arb.routes.len {
        if arb.routes[i].active {
            if arb.routes[i].owner_idx == owner_idx && arb.routes[i].provider == provider && coex_eq(arb.routes[i].cmd, norm) {
                return CMD_ROUTE_ERR_DUPLICATE;
            }
            if coex_eq(arb.routes[i].namespaced, ns) {
                provider_ns_taken = true;
            }
            if arb.routes[i].is_primary && coex_eq(arb.routes[i].cmd, norm) {
                has_primary = true;
            }
        } else if free_idx < 0 {
            free_idx = i;
        }
    }
    if provider_ns_taken {
        if !coex_build_namespaced_owner(ns, provider, owner_idx, norm) {
            return CMD_ROUTE_ERR_INVALID;
        }
        for i in arb.routes.len {
            if arb.routes[i].active && coex_eq(arb.routes[i].namespaced, ns) {
                return CMD_ROUTE_ERR_DUPLICATE;
            }
        }
    }

    var route = CmdRoute {
        owner_idx:  owner_idx,
        provider:   provider,
        is_primary: !has_primary,
        active:     true,
    };
    copy_ext_64(route.cmd, norm);
    for i in ns.len { route.namespaced.push(ns[i]); }

    if free_idx >= 0 {
        arb.routes[free_idx] = route;
    } else {
        if arb.routes.len >= MAX_CMD_ROUTES { return CMD_ROUTE_ERR_FULL; }
        arb.routes.push(route);
    }
    arb.route_count++;

    if has_primary {
        arb.collision_count++;
        return CMD_ROUTE_OK_FALLBACK;
    }
    return CMD_ROUTE_OK_PRIMARY;
}

fn resolve_cmd_route(
    arb:          CoexistenceArbiter&,
    raw_cmd:      const u8[:],
    out_owner:    u16&,
    out_provider: u8&,
) -> bool {
    var a: i64 = 0;
    var b: i64 = raw_cmd.len;
    while a < b && (raw_cmd[a] == ' ' || raw_cmd[a] == '\t' || raw_cmd[a] == '/') { a++; }
    while b > a && (raw_cmd[b - 1] == ' ' || raw_cmd[b - 1] == '\t' || raw_cmd[b - 1] == '\r' || raw_cmd[b - 1] == '\n') { b--; }
    if a >= b || (b - a) > 95 { return false; }

    var lowered: u8[..96] = "";
    var has_colon = false;
    for i in a..b {
        let c = coex_lower(raw_cmd[i]);
        if c == ':' { has_colon = true; }
        lowered.push(c);
    }

    for i in arb.routes.len {
        if !arb.routes[i].active { continue; }
        if has_colon {
            if coex_eq(arb.routes[i].namespaced, lowered) {
                out_owner = arb.routes[i].owner_idx;
                out_provider = arb.routes[i].provider;
                return true;
            }
        } else if arb.routes[i].is_primary && coex_eq(arb.routes[i].cmd, lowered) {
            out_owner = arb.routes[i].owner_idx;
            out_provider = arb.routes[i].provider;
            return true;
        }
    }
    return false;
}

// Removes all active command routes owned by `owner_idx` (e.g. on plugin disable/unload/fault).
// If a removed route held primary status for a command, promotes the earliest remaining active
// fallback route for that command to primary so bare `/cmd` dispatch stays live.
fn unregister_cmd_routes_for_owner(arb: CoexistenceArbiter&, owner_idx: u16) -> u32 {
    var removed: u32 = 0;
    for i in arb.routes.len {
        if arb.routes[i].active && arb.routes[i].owner_idx == owner_idx {
            let was_primary = arb.routes[i].is_primary;
            arb.routes[i].active = false;
            arb.routes[i].is_primary = false;
            if arb.route_count > 0 { arb.route_count--; }
            removed++;

            if was_primary {
                for j in arb.routes.len {
                    if arb.routes[j].active && arb.routes[j].owner_idx != owner_idx && coex_eq(arb.routes[j].cmd, arb.routes[i].cmd) {
                        arb.routes[j].is_primary = true;
                        break;
                    }
                }
            }
        }
    }
    return removed;
}
