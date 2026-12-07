// Deterministic topological dependency resolver for LivingWorld extensions.
//
// Public invariants:
// - Fixed-capacity storage (`MAX_RESOLVE_NODES = 64`), zero heap allocations.
// - Hard layer DAG: imports only `std` and sibling `plugin.types`.
// - Deterministic Kahn's topological sort over hard and soft dependencies,
//   breaking zero-indegree ties lexicographically by `manifest.id` (then index).
// - Missing hard dependencies set `missing_dep_idx` and transition the dependent
//   record to `EXT_STATE_FAILED`; missing soft dependencies are skipped cleanly.
// - Cycles are detected in bounded O(N^2) steps without infinite loops.
namespace plugin;

import std;
import plugin.types;

const MAX_RESOLVE_NODES: i64 = 64;

struct ResolveResult {
    order:           u16[..64] = [],
    order_len:       u16       = 0,
    has_cycle:       bool      = false,
    missing_dep_idx: i32       = -1,
    ok:              bool      = false,
}

fn reset_resolve_result(out: ResolveResult&) {
    out.order.clear();
    out.order_len = 0;
    out.has_cycle = false;
    out.missing_dep_idx = -1;
    out.ok = false;
}

fn ext_id_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn ext_id_less(a: const u8[:], b: const u8[:]) -> bool {
    let n = if a.len < b.len { a.len } else { b.len };
    for i in n {
        if a[i] != b[i] { return a[i] < b[i]; }
    }
    return a.len < b.len;
}

fn find_record_by_id(records: ExtensionRecord[:], n: i64, target_id: const u8[:]) -> i64 {
    if target_id.len == 0 { return -1; }
    for i in n {
        if ext_id_eq(records[i].manifest.id, target_id) {
            return i;
        }
    }
    return -1;
}

fn ext_state_skipped(st: u8) -> bool {
    return st == EXT_STATE_FAILED || st == EXT_STATE_UNLOADED;
}

// Deterministic Kahn's topological sort over hard & soft dependencies.
// Skips `EXT_STATE_FAILED` and `EXT_STATE_UNLOADED` records so broken or
// unloaded extensions never block healthy dependent extensions.
// Returns `true` and populates `out.order` on success; returns `false` on
// invalid count, missing hard dependency on an active record, or dependency cycle.
fn resolve_load_order(records: ExtensionRecord[:], count: i64, out: ResolveResult&) -> bool {
    reset_resolve_result(out);

    if count < 0 || count > MAX_RESOLVE_NODES || count > records.len {
        return false;
    }
    let n = count;
    if n == 0 {
        out.ok = true;
        return true;
    }

    var active_count: i64 = 0;
    for i in n {
        if !ext_state_skipped(records[i].state) {
            active_count++;
        }
    }
    if active_count == 0 {
        out.ok = true;
        return true;
    }

    // Flattened N x N adjacency matrix (`edges[dep * n + node] == 1` means
    // `dep` must load before `node`), plus per-node in-degree and visited flags.
    var edges: u8[..4096] = [];
    let total_edges = n * n;
    for _ in total_edges {
        edges.push(0);
    }

    var indeg:   u16[..64] = [];
    var visited: u8[..64]  = [];
    for i in n {
        indeg.push(0);
        visited.push(if ext_state_skipped(records[i].state) { 1 } else { 0 });
    }

    // Build dependency graph for active (non-failed, non-unloaded) records only.
    for i in n {
        if ext_state_skipped(records[i].state) { continue; }
        let dep_count = records[i].manifest.deps.len;
        for d in dep_count {
            let dep_id = records[i].manifest.deps[d].id;
            let is_optional = records[i].manifest.deps[d].optional;
            if dep_id.len == 0 { continue; }

            let dep_idx = find_record_by_id(records, n, dep_id);
            if dep_idx < 0 || ext_state_skipped(records[dep_idx].state) {
                if !is_optional {
                    out.missing_dep_idx = i as i32;
                    out.ok = false;
                    records[i].state = EXT_STATE_FAILED;
                    return false;
                }
                continue;
            }

            if dep_idx == i {
                out.has_cycle = true;
                out.ok = false;
                return false;
            }

            let cell = dep_idx * n + i;
            if edges[cell] == 0 {
                edges[cell] = 1;
                indeg[i] = indeg[i] + 1;
            }
        }
    }

    // Bounded Kahn's loop: selects the lexicographically smallest ready node
    // at each step for deterministic cross-run load ordering.
    for _ in active_count {
        var best: i64 = -1;
        for i in n {
            if visited[i] != 0 || indeg[i] != 0 { continue; }
            if best < 0 || ext_id_less(records[i].manifest.id, records[best].manifest.id) {
                best = i;
            }
        }

        if best < 0 {
            out.has_cycle = true;
            out.ok = false;
            return false;
        }

        visited[best] = 1;
        out.order.push(best as u16);
        out.order_len = out.order_len + 1;

        let row_base = best * n;
        for v in n {
            if edges[row_base + v] == 1 && indeg[v] > 0 {
                indeg[v] = indeg[v] - 1;
            }
        }
    }

    if out.order.len != active_count {
        out.has_cycle = true;
        out.ok = false;
        return false;
    }

    out.ok = true;
    return true;
}
