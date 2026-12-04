// Fail-closed extension security policy, capability gate, relative path traversal guard,
// SHA-256 hex validator, per-tick action budget guard, and audit counters.
//
// Public invariants:
// - Hard DAG rule: zero imports from any other `src/` package (stdlib only).
// - Zero heap allocation: all policy/audit structs are fixed-size value types.
// - Fail-closed defaults: network, native FFI, and unknown capability bits are denied by default.
namespace plugin;

import std;

// Internal capability bit positions mirroring `plugin.types` (`CAP_*`) without importing `src/`.
const SEC_CAP_COMMANDS:   u32 = 1;
const SEC_CAP_EVENTS:     u32 = 2;
const SEC_CAP_WORLD_READ: u32 = 4;
const SEC_CAP_FILESYSTEM: u32 = 256;
const SEC_CAP_NETWORK:    u32 = 512;
const SEC_CAP_SCHEDULER:  u32 = 1024;
const SEC_CAP_ALL_MASK:   u32 = 2047;

const SEC_DEFAULT_CAPS:                 u32 = SEC_CAP_COMMANDS | SEC_CAP_EVENTS | SEC_CAP_WORLD_READ | SEC_CAP_SCHEDULER;
const SEC_DEFAULT_MAX_ACTIONS_PER_TICK: u32 = 64;

struct SecurityPolicy {
    allow_network:        bool = false,
    allow_native_ffi:     bool = false,
    require_signed:       bool = false,
    max_actions_per_tick: u32  = SEC_DEFAULT_MAX_ACTIONS_PER_TICK,
    default_caps:         u32  = SEC_DEFAULT_CAPS,
}

struct SecurityAudit {
    denied_caps:      u64 = 0,
    denied_paths:     u64 = 0,
    budget_throttled: u64 = 0,
}

fn default_security_policy() -> SecurityPolicy {
    return SecurityPolicy {};
}

// Check whether `pol` and the extension's `granted` bitmask permit all bits in `req`.
// Unknown bits outside `SEC_CAP_ALL_MASK` and network requests when `!pol.allow_network` fail closed.
fn policy_allows_cap(pol: SecurityPolicy, granted: u32, req: u32) -> bool {
    if req == 0 { return true; }
    if (req & (~SEC_CAP_ALL_MASK)) != 0 { return false; }
    if (req & SEC_CAP_NETWORK) != 0 && !pol.allow_network { return false; }
    return (granted & req) == req;
}

fn policy_check_cap_audited(
    pol:     SecurityPolicy,
    granted: u32,
    req:     u32,
    audit:   SecurityAudit&,
) -> bool {
    if policy_allows_cap(pol, granted, req) { return true; }
    audit.denied_caps++;
    return false;
}

// Validate that `path` is a safe relative path within an extension data/pack root.
// Rejects empty paths, leading `/`, any `..`, `\`, `:`, NUL, or ASCII control bytes.
fn is_safe_rel_path(path: const u8[:]) -> bool {
    if path.len == 0 { return false; }
    if path[0] == '/' || path[0] == '\\' { return false; }
    for i in path.len {
        let c = path[i];
        if c == 0 || c < 32 || c == '\\' || c == ':' {
            return false;
        }
        if c == '.' && i + 1 < path.len && path[i + 1] == '.' {
            return false;
        }
    }
    return true;
}

fn check_safe_rel_path_audited(path: const u8[:], audit: SecurityAudit&) -> bool {
    if is_safe_rel_path(path) { return true; }
    audit.denied_paths++;
    return false;
}

fn is_ascii_hex_digit(c: u8) -> bool {
    return (c >= '0' && c <= '9')
        || (c >= 'a' && c <= 'f')
        || (c >= 'A' && c <= 'F');
}

// Validate a 64-character hexadecimal SHA-256 digest string.
fn is_valid_sha256_hex(h: const u8[:]) -> bool {
    if h.len != 64 { return false; }
    for i in 64 {
        if !is_ascii_hex_digit(h[i]) { return false; }
    }
    return true;
}

// Enforce per-tick host-action budget (`count` = actions already executed this tick).
fn check_tick_action_budget(pol: SecurityPolicy, count: u32) -> bool {
    return count < pol.max_actions_per_tick;
}

fn check_tick_action_budget_audited(
    pol:   SecurityPolicy,
    count: u32,
    audit: SecurityAudit&,
) -> bool {
    if check_tick_action_budget(pol, count) { return true; }
    audit.budget_throttled++;
    return false;
}

fn reset_security_audit(audit: SecurityAudit&) {
    audit.denied_caps = 0;
    audit.denied_paths = 0;
    audit.budget_throttled = 0;
}
