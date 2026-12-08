// Milestone 3 Sponge API 11+ metadata parser and Folia region-aware scheduler.
//
// Public invariants:
// - Hard DAG rule: imports ONLY `std` (zero cross-layer `src/` deps).
// - Zero-heap fixed-capacity value structs; all parsers and schedulers are total and panic-free.
// - Folia region keys map chunk `(cx, cz)` to 32x32-chunk regions `(cx >> 5, cz >> 5)`.
namespace plugin;

import std;

const MAX_SPONGE_DEPS:            i64 = 8;
const FOLIA_MAX_REGION_TASKS:     i64 = 64;
const FOLIA_REGION_SHIFT:         i32 = 5;
const FOLIA_TASK_ERR_UNSUPPORTED: i32 = -1;
const FOLIA_TASK_ERR_FULL:        i32 = -2;
const PLSF_MAX_API_MAJOR:         u32 = 1000000;
const PLSF_MAX_TASK_ID:           u32 = 2147483647;
const PLSF_U64_MAX:               u64 = 0xFFFFFFFFFFFFFFFF;

// ==================== Sponge API 11+ Metadata ====================

struct SpongePluginMeta {
    id:           u8[..64]      = "",
    name:         u8[..64]      = "",
    version:      u8[..32]      = "",
    entrypoint:   u8[..128]     = "",
    api_version:  u8[..16]      = "",
    dep_count:    u8            = 0,
    dependencies: u8[..64][..8] = [],
}

fn sf_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn sf_copy_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn sf_skip_ws(s: const u8[:], pos: i64&) {
    while pos < s.len && (s[pos] == ' ' || s[pos] == '\t' || s[pos] == '\r' || s[pos] == '\n') { pos++; }
}

fn sf_read_json_str(s: const u8[:], pos: i64&, out_s: i64&, out_e: i64&) -> bool {
    sf_skip_ws(s, pos);
    if pos >= s.len || s[pos] != '"' { return false; }
    pos++;
    out_s = pos;
    while pos < s.len {
        if s[pos] == '\\' && pos + 1 < s.len {
            pos = pos + 2;
            continue;
        }
        if s[pos] == '"' {
            out_e = pos;
            pos++;
            return true;
        }
        pos++;
    }
    return false;
}

fn sf_skip_json_value(s: const u8[:], pos: i64&) {
    sf_skip_ws(s, pos);
    if pos >= s.len { return; }
    if s[pos] == '"' {
        var a: i64 = 0;
        var b: i64 = 0;
        let _ = sf_read_json_str(s, pos, a, b);
        return;
    }
    if s[pos] == '{' || s[pos] == '[' {
        let open = s[pos];
        let close = if open == '{' { '}' } else { ']' };
        var depth: i32 = 0;
        var in_str = false;
        while pos < s.len {
            let c = s[pos];
            if in_str && c == '\\' && pos + 1 < s.len { pos = pos + 2; continue; }
            if c == '"' { in_str = !in_str; }
            if !in_str && c == open { depth++; }
            if !in_str && c == close {
                depth--;
                pos++;
                if depth <= 0 { return; }
                continue;
            }
            pos++;
        }
        return;
    }
    while pos < s.len && s[pos] != ',' && s[pos] != '}' && s[pos] != ']' && s[pos] != ' ' && s[pos] != '\t' && s[pos] != '\r' && s[pos] != '\n' { pos++; }
}

fn sf_push_dep(meta: SpongePluginMeta&, dep_id: const u8[:]) {
    if dep_id.len == 0 || meta.dependencies.len >= MAX_SPONGE_DEPS { return; }
    var buf: u8[..64] = "";
    sf_copy_64(buf, dep_id);
    meta.dependencies.push(buf);
    meta.dep_count = meta.dependencies.len as u8;
}

fn sf_parse_deps_array(s: const u8[:], pos: i64&, meta: SpongePluginMeta&) {
    sf_skip_ws(s, pos);
    if pos >= s.len || s[pos] != '[' { sf_skip_json_value(s, pos); return; }
    pos++;
    while pos < s.len {
        sf_skip_ws(s, pos);
        if pos >= s.len || s[pos] == ']' { if pos < s.len { pos++; } return; }
        if s[pos] == '"' {
            var a: i64 = 0;
            var b: i64 = 0;
            if sf_read_json_str(s, pos, a, b) { sf_push_dep(meta, s[a..b]); }
        } else if s[pos] == '{' {
            pos++;
            var id_s:  i64 = 0;
            var id_e:  i64 = 0;
            var ver_s: i64 = 0;
            var ver_e: i64 = 0;
            while pos < s.len {
                sf_skip_ws(s, pos);
                if pos >= s.len || s[pos] == '}' { if pos < s.len { pos++; } break; }
                var ks: i64 = 0;
                var ke: i64 = 0;
                if !sf_read_json_str(s, pos, ks, ke) { break; }
                sf_skip_ws(s, pos);
                if pos < s.len && s[pos] == ':' { pos++; }
                sf_skip_ws(s, pos);
                let key = s[ks..ke];
                var vs: i64 = 0;
                var ve: i64 = 0;
                if (sf_eq(key, "id") || sf_eq(key, "version")) && sf_read_json_str(s, pos, vs, ve) {
                    if sf_eq(key, "id") { id_s = vs; id_e = ve; } else { ver_s = vs; ver_e = ve; }
                } else {
                    sf_skip_json_value(s, pos);
                }
                sf_skip_ws(s, pos);
                if pos < s.len && s[pos] == ',' { pos++; }
            }
            if id_e > id_s {
                let dep_id = s[id_s..id_e];
                sf_push_dep(meta, dep_id);
                if sf_eq(dep_id, "spongeapi") && ver_e > ver_s && meta.api_version.len == 0 {
                    let v = s[ver_s..ver_e];
                    let n = if v.len < 16 { v.len } else { 16 };
                    for i in n { meta.api_version.push(v[i]); }
                }
            }
        } else {
            let before = pos;
            sf_skip_json_value(s, pos);
            if pos == before { pos++; }
        }
        sf_skip_ws(s, pos);
        if pos < s.len && s[pos] == ',' { pos++; }
    }
}

fn sf_apply_field(meta: SpongePluginMeta&, key: const u8[:], val: const u8[:]) {
    if sf_eq(key, "id") { sf_copy_64(meta.id, val); return; }
    if sf_eq(key, "name") { sf_copy_64(meta.name, val); return; }
    if sf_eq(key, "version") {
        meta.version.clear();
        let n = if val.len < 32 { val.len } else { 32 };
        for i in n { meta.version.push(val[i]); }
    }
    if sf_eq(key, "entrypoint") {
        meta.entrypoint.clear();
        let n = if val.len < 128 { val.len } else { 128 };
        for i in n { meta.entrypoint.push(val[i]); }
    }
    if sf_eq(key, "apiVersion") || sf_eq(key, "api_version") {
        meta.api_version.clear();
        let n = if val.len < 16 { val.len } else { 16 };
        for i in n { meta.api_version.push(val[i]); }
    }
}

// Parses a Sponge API 11+ `sponge_plugins.json` document into `out`.
fn parse_sponge_plugins_json(json: const u8[:], out: SpongePluginMeta&) -> bool {
    out = SpongePluginMeta {};
    var pos: i64 = 0;
    sf_skip_ws(json, pos);
    if pos >= json.len || json[pos] != '{' { return false; }
    pos++;
    while pos < json.len {
        sf_skip_ws(json, pos);
        if pos >= json.len || json[pos] == '}' { break; }
        var ks: i64 = 0;
        var ke: i64 = 0;
        if !sf_read_json_str(json, pos, ks, ke) { break; }
        sf_skip_ws(json, pos);
        if pos < json.len && json[pos] == ':' { pos++; }
        sf_skip_ws(json, pos);
        let key = json[ks..ke];
        if sf_eq(key, "plugins") && pos < json.len && json[pos] == '[' {
            pos++;
            sf_skip_ws(json, pos);
            if pos < json.len && json[pos] == '{' { pos++; continue; }
        } else if sf_eq(key, "dependencies") {
            sf_parse_deps_array(json, pos, out);
        } else if pos < json.len && json[pos] == '"' {
            var vs: i64 = 0;
            var ve: i64 = 0;
            if sf_read_json_str(json, pos, vs, ve) { sf_apply_field(out, key, json[vs..ve]); }
        } else {
            sf_skip_json_value(json, pos);
        }
        sf_skip_ws(json, pos);
        if pos < json.len && json[pos] == ',' { pos++; }
    }
    if out.name.len == 0 && out.id.len > 0 { sf_copy_64(out.name, out.id); }
    return out.id.len > 0 && out.entrypoint.len > 0;
}

// Returns true when `meta.api_version` parses to Sponge API major version >= 11.
fn sponge_meta_is_api11_plus(meta: SpongePluginMeta&) -> bool {
    var major:  u32 = 0;
    var digits: u8  = 0;
    for i in meta.api_version.len {
        let c = meta.api_version[i];
        if c >= '0' && c <= '9' {
            if major < PLSF_MAX_API_MAJOR { major = major * 10 + (c - '0'); }
            digits++;
        } else if digits > 0 {
            break;
        }
    }
    return digits > 0 && major >= 11;
}

// ==================== Folia Region-Aware Scheduler ====================

struct FoliaRegionKey {
    rx: i32 = 0,
    rz: i32 = 0,
}

fn folia_chunk_to_region(cx: i32, cz: i32) -> FoliaRegionKey {
    return FoliaRegionKey { rx: cx >> FOLIA_REGION_SHIFT, rz: cz >> FOLIA_REGION_SHIFT };
}

struct FoliaRegionTask {
    task_id:   u32  = 0,
    owner_idx: u16  = 0,
    tag:       u32  = 0,
    region_x:  i32  = 0,
    region_z:  i32  = 0,
    next_tick: u64  = 0,
    interval:  u64  = 0,
    active:    bool = false,
}

struct FoliaRegionScheduler {
    tasks:                FoliaRegionTask[..64] = [],
    next_task_id:         u32                   = 1,
    total_executed:       u64                   = 0,
    rejected_unsupported: u64                   = 0,
}

fn folia_scheduler_init(sched: FoliaRegionScheduler&) {
    sched.tasks.clear();
    sched.next_task_id = 1;
    sched.total_executed = 0;
    sched.rejected_unsupported = 0;
}

fn folia_check_supported(folia_supported: bool) -> bool {
    return folia_supported;
}

// Schedules a region-scoped task for chunk `(cx, cz)` -> region `(cx >> 5, cz >> 5)`.
fn folia_schedule_chunk_task(sched: FoliaRegionScheduler&, folia_supported: bool, owner_idx: u16, tag: u32, cx: i32, cz: i32, run_at_tick: u64, interval: u64) -> i32 {
    if !folia_check_supported(folia_supported) {
        sched.rejected_unsupported++;
        return FOLIA_TASK_ERR_UNSUPPORTED;
    }
    let r = folia_chunk_to_region(cx, cz);
    var slot: i64 = -1;
    for i in sched.tasks.len {
        if !sched.tasks[i].active { slot = i; break; }
    }
    if slot < 0 && sched.tasks.len >= FOLIA_MAX_REGION_TASKS { return FOLIA_TASK_ERR_FULL; }
    if sched.next_task_id == 0 || sched.next_task_id > PLSF_MAX_TASK_ID { sched.next_task_id = 1; }
    let tid = sched.next_task_id;
    sched.next_task_id = if tid >= PLSF_MAX_TASK_ID { 1 } else { tid + 1 };
    let task = FoliaRegionTask { task_id: tid, owner_idx: owner_idx, tag: tag, region_x: r.rx, region_z: r.rz, next_tick: run_at_tick, interval: interval, active: true };
    if slot >= 0 { sched.tasks[slot] = task; } else { sched.tasks.push(task); }
    return tid as i32;
}

fn folia_cancel_task(sched: FoliaRegionScheduler&, task_id: u32) -> bool {
    for i in sched.tasks.len {
        if sched.tasks[i].active && sched.tasks[i].task_id == task_id { sched.tasks[i].active = false; return true; }
    }
    return false;
}

// Executes all due tasks belonging exclusively to region `(rx, rz)`.
fn folia_tick_region(sched: FoliaRegionScheduler&, rx: i32, rz: i32, current_tick: u64, out_tags: u32[..64]&, out_owners: u16[..64]&) -> u16 {
    out_tags.clear();
    out_owners.clear();
    var executed: u16 = 0;
    for i in sched.tasks.len {
        if !sched.tasks[i].active || sched.tasks[i].region_x != rx || sched.tasks[i].region_z != rz || current_tick < sched.tasks[i].next_tick { continue; }
        out_tags.push(sched.tasks[i].tag);
        out_owners.push(sched.tasks[i].owner_idx);
        if sched.tasks[i].interval > 0 {
            if sched.tasks[i].interval > PLSF_U64_MAX - current_tick {
                sched.tasks[i].next_tick = PLSF_U64_MAX;
            } else {
                sched.tasks[i].next_tick = current_tick + sched.tasks[i].interval;
            }
        } else {
            sched.tasks[i].active = false;
        }
        sched.total_executed++;
        executed++;
    }
    return executed;
}

fn folia_tick_chunk(sched: FoliaRegionScheduler&, cx: i32, cz: i32, current_tick: u64, out_tags: u32[..64]&, out_owners: u16[..64]&) -> u16 {
    let r = folia_chunk_to_region(cx, cz);
    return folia_tick_region(sched, r.rx, r.rz, current_tick, out_tags, out_owners);
}
