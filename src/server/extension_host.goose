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
import os;
import core.config;
import core.logging;
import plugin.types;
import plugin.discovery;
import plugin.lifecycle;
import plugin.scheduler;
import plugin.registry;
import plugin.security;
import plugin.coexistence;
import plugin.telemetry;
import plugin.persistence;
import plugin.bridge;
import plugin.datapack_runtime;
import command.state.parity_store;

const EXT_DEFAULT_TICK_BUDGET_NS:  i64 = 2000000; // 2 ms max per-tick extension budget
const EXT_BREAKER_COOLDOWN_TICKS:  u64 = 200;     // 10 s recovery cooldown at 20 TPS
const svex_U64_MAX:                u64 = 18446744073709551615;
const EXT_MAX_SIDECARS:            i64 = 16;      // Fixed-capacity discovered sidecar table
const EXT_SIDECAR_POLL_MAX_FRAMES: u32 = 8;       // Bounded per-tick IPC frames per sidecar
const EXT_JS_LOAD_TIMEOUT_NS:      i64 = 3000000000;
const EXT_SIDECAR_STAGED:          u8  = 0;       // Discovered, not yet spawned
const EXT_SIDECAR_RUNNING:         u8  = 1;       // Active stdio subprocess attached
const EXT_SIDECAR_FAILED:          u8  = 2;       // Spawn or IPC failed (host_handle == -1)
const EXT_SIDECAR_STOPPED:         u8  = 3;       // Cleanly stopped via teardown

struct SidecarDescriptor {
    id:              u8[..64]  = "",
    root_path:       u8[..128] = "",
    entry_path:      u8[..128] = "",
    data_file:       u8[..128] = "",
    runtime:         u8[..32]  = "",
    protocol:        u8[..64]  = "",
    owner_idx:       u16       = 0,
    provider:        u8        = plugin::PROVIDER_NATIVE,
    host_handle:     i32       = -1,
    spawned:         bool      = false,
    active:          bool      = false,
    status:          u8        = EXT_SIDECAR_STAGED,
    last_error_code: i32       = plugin::BRIDGE_OK,
    last_error:      u8[..128] = "",
}

struct CircuitBreakerSlot {
    tripped:             bool = false,
    fault_streak:        u16  = 0,
    cooldown_until_tick: u64  = 0,
    saved_state:         u8   = plugin::EXT_STATE_DISCOVERED,
    saved_caps:          u32  = 0,
    has_saved_record:    bool = false,
}

struct ExtensionRuntime {
    enabled:             bool                            = false,
    initialized:         bool                            = false,
    tick_budget_ns:      i64                             = EXT_DEFAULT_TICK_BUDGET_NS,
    manager:             plugin::ExtensionManager        = plugin::ExtensionManager {},
    scheduler:           plugin::ExtScheduler            = plugin::ExtScheduler {},
    registry:            plugin::ContentRegistry         = plugin::ContentRegistry {},
    policy:              plugin::SecurityPolicy          = plugin::SecurityPolicy {},
    audit:               plugin::SecurityAudit           = plugin::SecurityAudit {},
    coexistence:         plugin::CoexistenceArbiter      = plugin::CoexistenceArbiter {},
    telemetry:           plugin::ExtensionTelemetryStore = plugin::ExtensionTelemetryStore {},
    kv:                  plugin::ExtKvStore              = plugin::ExtKvStore {},
    breakers:            CircuitBreakerSlot[..64]        = [],
    due_tags:            u32[..32]                       = [],
    due_owners:          u16[..32]                       = [],
    last_tick_tasks:     u16                             = 0,
    tick_actions:        u32                             = 0,
    total_ticks:         u64                             = 0,
    total_tasks_polled:  u64                             = 0,
    budget_skips:        u64                             = 0,
    circuit_trips:       u64                             = 0,
    circuit_recoveries:  u64                             = 0,
    conflict_blocks:     u64                             = 0,
    sidecars:            SidecarDescriptor[..16]         = [],
    discovered_count:    u32                             = 0,
    enabled_count:       u32                             = 0,
    auto_spawn_sidecars: bool                            = false,
    sidecars_running:    u32                             = 0,
    datapack_rt:         plugin::DatapackRuntime         = plugin::DatapackRuntime {},
    datapack_load_ran:   bool                            = false,
}

// Global dormant-by-default extension runtime host.
var g_ext_runtime = ExtensionRuntime {};
var g_ext_scan_scratch = plugin::DiskScanResult {};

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

fn ext_is_provider_enabled(p: config::ExtensionsProvidersConfig, provider: u8) -> bool {
    if provider == plugin::PROVIDER_NATIVE { return p.native_enabled; }
    if provider == plugin::PROVIDER_BUKKIT { return p.bukkit_enabled; }
    if provider == plugin::PROVIDER_FABRIC { return p.fabric_enabled; }
    if provider == plugin::PROVIDER_FORGE { return p.forge_enabled; }
    if provider == plugin::PROVIDER_NUKKIT { return p.nukkit_enabled; }
    if provider == plugin::PROVIDER_POCKETMINE { return p.pocketmine_enabled; }
    if provider == plugin::PROVIDER_DRAGONFLY { return p.dragonfly_enabled; }
    if provider == plugin::PROVIDER_ENDSTONE { return p.endstone_enabled; }
    if provider == plugin::PROVIDER_LEVILAMINA { return p.levilamina_enabled; }
    if provider == plugin::PROVIDER_BEDROCK_ADDON { return p.bedrock_addons_enabled; }
    if provider == plugin::PROVIDER_JAVA_DATAPACK { return p.java_data_packs_enabled; }
    return false;
}

fn ext_enabled_provider_mask(p: config::ExtensionsProvidersConfig) -> u32 {
    var mask: u32 = 0;
    if p.native_enabled { mask |= plugin::disc_provider_bit(plugin::PROVIDER_NATIVE); }
    if p.bukkit_enabled { mask |= plugin::disc_provider_bit(plugin::PROVIDER_BUKKIT); }
    if p.fabric_enabled { mask |= plugin::disc_provider_bit(plugin::PROVIDER_FABRIC); }
    if p.forge_enabled { mask |= plugin::disc_provider_bit(plugin::PROVIDER_FORGE); }
    if p.nukkit_enabled { mask |= plugin::disc_provider_bit(plugin::PROVIDER_NUKKIT); }
    if p.pocketmine_enabled { mask |= plugin::disc_provider_bit(plugin::PROVIDER_POCKETMINE); }
    if p.dragonfly_enabled { mask |= plugin::disc_provider_bit(plugin::PROVIDER_DRAGONFLY); }
    if p.endstone_enabled { mask |= plugin::disc_provider_bit(plugin::PROVIDER_ENDSTONE); }
    if p.levilamina_enabled { mask |= plugin::disc_provider_bit(plugin::PROVIDER_LEVILAMINA); }
    if p.bedrock_addons_enabled { mask |= plugin::disc_provider_bit(plugin::PROVIDER_BEDROCK_ADDON); }
    if p.java_data_packs_enabled { mask |= plugin::disc_provider_bit(plugin::PROVIDER_JAVA_DATAPACK); }
    return mask;
}

fn ext_display_kind(item: const plugin::DiskExtensionMeta&) -> const u8[:] {
    if item.is_sidecar { return "sidecar"; }
    if item.provider == plugin::PROVIDER_NATIVE { return "native"; }
    if item.provider == plugin::PROVIDER_JAVA_DATAPACK { return "javaDataPacks"; }
    if item.provider == plugin::PROVIDER_BEDROCK_ADDON { return "bedrockAddons"; }
    return plugin::provider_name(item.provider);
}

fn ext_is_foreign_bytecode_archive(item: const plugin::DiskExtensionMeta&) -> bool {
    if !item.is_archive { return false; }
    return item.provider == plugin::PROVIDER_BUKKIT
        || item.provider == plugin::PROVIDER_FABRIC
        || item.provider == plugin::PROVIDER_FORGE
        || item.provider == plugin::PROVIDER_NUKKIT
        || item.provider == plugin::PROVIDER_POCKETMINE;
}

fn ext_join_rel_128(base: const u8[:], rel: const u8[:], out: u8[..128]&) {
    out.clear();
    if rel.len == 0 { return; }
    var tmp: u8[>..] = [];
    plugin::disc_join_path(base, rel, tmp);
    plugin::copy_ext_128(out, tmp);
}

fn ext_trim_trailing_sep(path: const u8[:]) -> const u8[:] {
    var end = path.len;
    while end > 1 && (path[end - 1] == 47 || path[end - 1] == 92) {
        if end == 3 && path[1] == 58 { break; }
        end--;
    }
    return path[..end];
}

fn ext_parent_dir(path: const u8[:], out: u8[..128]&) {
    out.clear();
    let clean = ext_trim_trailing_sep(path);
    var sep_idx: i64 = -1;
    for i in clean.len { if clean[i] == 47 || clean[i] == 92 { sep_idx = i; } }
    if sep_idx > 0 { plugin::copy_ext_128(out, clean[..sep_idx]); }
}

fn ext_paths_equal_norm(a: const u8[:], b: const u8[:]) -> bool {
    let na = ext_trim_trailing_sep(a);
    let nb = ext_trim_trailing_sep(b);
    if na.len != nb.len { return false; }
    for i in na.len {
        let ca = if na[i] == 92 { 47 } else { na[i] };
        let cb = if nb[i] == 92 { 47 } else { nb[i] };
        if ca != cb { return false; }
    }
    return true;
}

fn ext_build_sibling_dir(parent: const u8[:], leaf: const u8[:], out: u8[..128]&) {
    out.clear();
    if parent.len == 0 {
        plugin::copy_ext_128(out, leaf);
        return;
    }
    var tmp: u8[>..] = [];
    plugin::disc_join_path(parent, leaf, tmp);
    plugin::copy_ext_128(out, tmp);
}

const EXT_JS_SCRIPT_HOST_ENTRY: const u8[:] = "tools/hosts/js_script_host/js_host.mjs";

fn ext_dir_has_js_file(dir_path: const u8[:]) -> bool {
    if !is_dir(dir_path) { return false; }
    var listing: u8[>..] = [];
    if !list_dir(dir_path, listing) { return false; }
    var pos: i64 = 0;
    while pos < listing.len {
        var end = pos;
        while end < listing.len && listing[end] != 10 { end += 1; }
        var trim_end = end;
        if trim_end > pos && listing[trim_end - 1] == 13 { trim_end -= 1; }
        let name = listing[pos..trim_end];
        pos = if end < listing.len { end + 1 } else { listing.len };
        if name.len >= 3 && (plugin::disc_eq_ci(name[name.len - 3..], ".js") || (name.len >= 4 && plugin::disc_eq_ci(name[name.len - 4..], ".mjs"))) {
            return true;
        }
    }
    return false;
}

fn ext_find_bedrock_js_addon_root(root_path: const u8[:], out_root: u8[..128]&) -> bool {
    out_root.clear();
    if root_path.len == 0 || !file_exists(EXT_JS_SCRIPT_HOST_ENTRY) { return false; }
    var probe: u8[>..] = [];
    format(probe, root_path, "/scripts");
    if ext_dir_has_js_file(probe) {
        plugin::copy_ext_128(out_root, root_path);
        return true;
    }
    probe.clear();
    format(probe, root_path, "/behavior_pack/scripts");
    if ext_dir_has_js_file(probe) {
        var bp: u8[>..] = [];
        format(bp, root_path, "/behavior_pack");
        plugin::copy_ext_128(out_root, bp);
        return true;
    }
    return false;
}

fn ext_record_js_addon_sidecar(rt: ExtensionRuntime&, owner_idx: u16, id: const u8[:], addon_root: const u8[:]) -> bool {
    if rt.sidecars.len >= EXT_MAX_SIDECARS { return false; }
    var desc = SidecarDescriptor {};
    plugin::copy_ext_64(desc.id, id);
    plugin::copy_ext_128(desc.root_path, ".");
    plugin::copy_ext_128(desc.entry_path, EXT_JS_SCRIPT_HOST_ENTRY);
    plugin::copy_ext_128(desc.data_file, addon_root);
    plugin::copy_ext_32(desc.runtime, "node");
    plugin::copy_ext_64(desc.protocol, "lw.js_script_host");
    desc.owner_idx = owner_idx;
    desc.provider = plugin::PROVIDER_BEDROCK_ADDON;
    desc.active = true;
    rt.sidecars.push(desc);
    return true;
}

fn ext_sync_datapack_functions_to_commands(rt: ExtensionRuntime&) -> i32 {
    var added: i32 = 0;
    for fi in rt.datapack_rt.functions.len {
        let fn_ent .= rt.datapack_rt.functions[fi];
        for li in fn_ent.script.lines.len {
            if command::g_parity_store.functions.len >= command::PARST_MAX_FUNCTIONS { break; }
            var fe = command::FunctionEntry {};
            command::copy_p64(fe.id, fn_ent.id);
            command::copy_p128(fe.command_line, fn_ent.script.lines[li].text);
            command::g_parity_store.functions.push(fe);
            added += 1;
        }
    }
    for li in rt.datapack_rt.load_tag.len {
        if command::g_parity_store.functions.len >= command::PARST_MAX_FUNCTIONS { break; }
        var fe = command::FunctionEntry {};
        command::copy_p64(fe.id, "#minecraft:load");
        command::copy_p128(fe.command_line, rt.datapack_rt.load_tag[li]);
        command::g_parity_store.functions.push(fe);
        added += 1;
    }
    for ti in rt.datapack_rt.tick_tag.len {
        if command::g_parity_store.functions.len >= command::PARST_MAX_FUNCTIONS { break; }
        var fe = command::FunctionEntry {};
        command::copy_p64(fe.id, "#minecraft:tick");
        command::copy_p128(fe.command_line, rt.datapack_rt.tick_tag[ti]);
        command::g_parity_store.functions.push(fe);
        added += 1;
    }
    return added;
}

fn ext_record_sidecar(rt: ExtensionRuntime&, owner_idx: u16, item: const plugin::DiskExtensionMeta&) -> bool {
    if rt.sidecars.len >= EXT_MAX_SIDECARS { return false; }
    var desc = SidecarDescriptor {};
    plugin::copy_ext_64(desc.id, item.id);
    plugin::copy_ext_128(desc.root_path, item.root_path);
    ext_join_rel_128(item.root_path, item.entry, desc.entry_path);
    ext_join_rel_128(item.root_path, item.data_file, desc.data_file);
    plugin::copy_ext_32(desc.runtime, item.ipc_runtime);
    plugin::copy_ext_64(desc.protocol, item.ipc_protocol);
    desc.owner_idx = owner_idx;
    desc.provider = item.provider;
    desc.active = true;
    rt.sidecars.push(desc);
    return true;
}

fn ext_host_sidecar_count(rt: const ExtensionRuntime&) -> i32 {
    var n: i32 = 0;
    for i in rt.sidecars.len { if rt.sidecars[i].active { n++; } }
    return n;
}

fn ext_host_find_sidecar(rt: const ExtensionRuntime&, ext_id: const u8[:]) -> i32 {
    if ext_id.len == 0 { return -1; }
    for i in rt.sidecars.len {
        if rt.sidecars[i].active && plugin::disc_lex_cmp(rt.sidecars[i].id, ext_id) == 0 { return i as i32; }
    }
    return -1;
}

// Opt-in guard via LIVINGWORLD_EXT_AUTO_SPAWN / LW_EXT_AUTO_SPAWN (default false).
fn ext_sidecar_auto_spawn_env() -> bool {
    var val: u8[>..] = [];
    if !env("LIVINGWORLD_EXT_AUTO_SPAWN", val) || val.len == 0 {
        val.clear();
        if !env("LW_EXT_AUTO_SPAWN", val) || val.len == 0 { return false; }
    }
    return plugin::disc_eq_ci(val, "1") || plugin::disc_eq_ci(val, "true") || plugin::disc_eq_ci(val, "yes") || plugin::disc_eq_ci(val, "on");
}

fn ext_sidecar_safe_arg(s: const u8[:]) -> bool {
    for i in s.len { if s[i] < 32 || s[i] == 127 || s[i] == 34 || s[i] == 39 { return false; } }
    return true;
}

fn ext_sidecar_safe_runtime(s: const u8[:]) -> bool {
    if !ext_sidecar_safe_arg(s) { return false; }
    for i in s.len { if s[i] == 92 || s[i] == 47 || s[i] == 32 || s[i] == 9 { return false; } }
    return true;
}

fn ext_sidecar_append_arg(out: u8[>..]&, arg: const u8[:]) {
    var has_space = false;
    for i in arg.len { if arg[i] == 32 || arg[i] == 9 { has_space = true; break; } }
    if has_space { out.push(34); }
    out.append(arg);
    if has_space { out.push(34); }
}

fn ext_sidecar_rel_entry(root: const u8[:], entry: const u8[:]) -> const u8[:] {
    let nr = ext_trim_trailing_sep(root);
    if nr.len == 0 || entry.len <= nr.len + 1 { return entry; }
    for i in nr.len {
        let ca = if nr[i] == 92 { 47 } else { nr[i] };
        let cb = if entry[i] == 92 { 47 } else { entry[i] };
        if ca != cb { return entry; }
    }
    if entry[nr.len] == 47 || entry[nr.len] == 92 { return entry[nr.len + 1..]; }
    return entry;
}

fn ext_sidecar_close_handle(h: i32) {
    if h > 0 { let _ = plugin::lw_ext_host_stop_process(h); let _ = plugin::lw_ext_host_destroy(h); }
}

fn ext_sidecar_err(err_out: u8[..128]&, msg: const u8[:], code: i32) -> i32 {
    plugin::copy_ext_128(err_out, msg);
    return code;
}

fn ext_sidecar_fail(rt: ExtensionRuntime&, idx: i64, code: i32, reason: const u8[:]) {
    rt.sidecars[idx].host_handle = -1;
    rt.sidecars[idx].spawned = false;
    rt.sidecars[idx].status = EXT_SIDECAR_FAILED;
    rt.sidecars[idx].last_error_code = code;
    plugin::copy_ext_128(rt.sidecars[idx].last_error, reason);
    let owner = rt.sidecars[idx].owner_idx as i64;
    if plugin::valid_ext_idx(rt.manager, owner) { plugin::copy_ext_128(rt.manager.records[owner].last_error, reason); }
    var wmsg: u8[>..] = [];
    format(wmsg, "Sidecar failed: ", rt.sidecars[idx].id, " (runtime=", rt.sidecars[idx].runtime, ", code=", code, "): ", reason);
    logging::warn("extensions", wmsg);
}

fn ext_sidecar_build_cmd(desc: const SidecarDescriptor&, out_cmd: u8[>..]&, err_out: u8[..128]&) -> i32 {
    out_cmd.clear();
    err_out.clear();
    if desc.runtime.len == 0 && desc.entry_path.len == 0 { return ext_sidecar_err(err_out, "sidecar missing runtime and entry path", plugin::BRIDGE_ERR_INVALID_ARG); }
    if !ext_sidecar_safe_runtime(desc.runtime) || !ext_sidecar_safe_arg(desc.entry_path) || !ext_sidecar_safe_arg(desc.root_path) {
        return ext_sidecar_err(err_out, "sidecar command contains disallowed characters", plugin::BRIDGE_ERR_INVALID_ARG);
    }
    if desc.root_path.len > 0 && !is_dir(desc.root_path) { return ext_sidecar_err(err_out, "sidecar root directory not found", plugin::BRIDGE_ERR_SPAWN_FAILED); }
    if desc.entry_path.len > 0 && !file_exists(desc.entry_path) { return ext_sidecar_err(err_out, "sidecar entry file not found", plugin::BRIDGE_ERR_SPAWN_FAILED); }
    let entry_arg = ext_sidecar_rel_entry(desc.root_path, desc.entry_path);
    if desc.runtime.len == 0 || plugin::disc_eq_ci(desc.runtime, "native") || plugin::disc_eq_ci(desc.runtime, "exec") || plugin::disc_eq_ci(desc.runtime, "binary") {
        if entry_arg.len == 0 { return ext_sidecar_err(err_out, "sidecar direct runtime requires entry path", plugin::BRIDGE_ERR_INVALID_ARG); }
        ext_sidecar_append_arg(out_cmd, entry_arg);
        return plugin::BRIDGE_OK;
    }
    let is_java = plugin::disc_eq_ci(desc.runtime, "java") || plugin::disc_eq_ci(desc.runtime, "jvm");
    let is_node = plugin::disc_eq_ci(desc.runtime, "node") || plugin::disc_eq_ci(desc.runtime, "nodejs");
    let is_php = plugin::disc_eq_ci(desc.runtime, "php") || plugin::disc_eq_ci(desc.runtime, "pocketmine-php");
    let is_py = plugin::disc_eq_ci(desc.runtime, "python") || plugin::disc_eq_ci(desc.runtime, "python3") || plugin::disc_eq_ci(desc.runtime, "py") || plugin::disc_eq_ci(desc.runtime, "endstone-python");
    if !is_java && !is_node && !is_php && !is_py {
        return ext_sidecar_err(err_out, "sidecar runtime not in allowlist", plugin::BRIDGE_ERR_INVALID_ARG);
    }
    if entry_arg.len == 0 { return ext_sidecar_err(err_out, "sidecar interpreter requires entry path", plugin::BRIDGE_ERR_INVALID_ARG); }
    if is_java {
        out_cmd.append("java");
        if entry_arg.len >= 4 && plugin::disc_eq_ci(entry_arg[entry_arg.len - 4..], ".jar") { out_cmd.append(" -jar"); }
    } else if is_node { out_cmd.append("node"); }
    else if is_php { out_cmd.append("php"); }
    else { out_cmd.append("python3"); }
    if entry_arg.len > 0 { out_cmd.push(32); ext_sidecar_append_arg(out_cmd, entry_arg); }
    return plugin::BRIDGE_OK;
}

fn ext_load_js_addon(handle: i32, addon_root: const u8[:]) -> const u8[:] {
    var request: u8[>..] = [];
    var reply:   u8[>..] = [];
    let seq = plugin::bridge_build_load_addon_json(addon_root, request);
    if plugin::lw_ext_host_push_outbound(handle, request) != plugin::BRIDGE_OK { return "failed to send JavaScript add-on load request"; }
    let start_ns = clock_ns();
    while clock_ns() - start_ns < EXT_JS_LOAD_TIMEOUT_NS {
        if plugin::lw_ext_host_poll_io(handle, 4) < 0 { return "JavaScript add-on IPC failed during load"; }
        while plugin::lw_ext_host_pop_inbound(handle, reply) == plugin::BRIDGE_OK {
            let result = plugin::bridge_load_addon_reply(reply, seq);
            if result < 0 { return "JavaScript sidecar rejected add-on load"; }
            if result > 0 {
                var cancelled = false;
                let _ = plugin::bridge_parse_inbound_frame(reply, cancelled);
                return "";
            }
        }
        if plugin::lw_ext_host_is_alive(handle) <= 0 { return "JavaScript sidecar exited during add-on load"; }
        sleep_ms(5);
    }
    return "JavaScript add-on load timed out";
}

// Fail-safe stdio spawn for a staged sidecar; guarded against double-spawn (`host_handle >= 0`).
fn ext_host_spawn_sidecar(rt: ExtensionRuntime&, sidecar_idx: i64) -> bool {
    if sidecar_idx < 0 || sidecar_idx >= rt.sidecars.len || !rt.sidecars[sidecar_idx].active || rt.sidecars[sidecar_idx].host_handle >= 0 { return false; }
    var cmdline: u8[>..]   = [];
    var err_buf: u8[..128] = "";
    let brc = ext_sidecar_build_cmd(rt.sidecars[sidecar_idx], cmdline, err_buf);
    if brc != plugin::BRIDGE_OK { ext_sidecar_fail(rt, sidecar_idx, brc, err_buf); return false; }
    let handle = plugin::lw_ext_host_create(rt.sidecars[sidecar_idx].provider);
    if handle <= 0 { ext_sidecar_fail(rt, sidecar_idx, handle, "failed to allocate bridge host slot"); return false; }
    let rc = plugin::lw_ext_host_spawn_stdio(handle, cmdline, rt.sidecars[sidecar_idx].root_path);
    if rc != plugin::BRIDGE_OK { ext_sidecar_close_handle(handle); ext_sidecar_fail(rt, sidecar_idx, rc, "failed to spawn sidecar stdio process"); return false; }
    if plugin::lw_ext_host_is_alive(handle) <= 0 { ext_sidecar_close_handle(handle); ext_sidecar_fail(rt, sidecar_idx, plugin::BRIDGE_ERR_EOF, "sidecar exited immediately on startup"); return false; }
    if plugin::disc_eq_ci(rt.sidecars[sidecar_idx].protocol, "lw.js_script_host") && rt.sidecars[sidecar_idx].data_file.len > 0 {
        let load_error = ext_load_js_addon(handle, rt.sidecars[sidecar_idx].data_file);
        if load_error.len > 0 {
            ext_sidecar_close_handle(handle);
            ext_sidecar_fail(rt, sidecar_idx, plugin::BRIDGE_ERR_SPAWN_FAILED, load_error);
            return false;
        }
    }
    rt.sidecars[sidecar_idx].host_handle = handle;
    rt.sidecars[sidecar_idx].spawned = true;
    rt.sidecars[sidecar_idx].status = EXT_SIDECAR_RUNNING;
    rt.sidecars[sidecar_idx].last_error_code = plugin::BRIDGE_OK;
    rt.sidecars[sidecar_idx].last_error.clear();
    rt.sidecars_running++;
    plugin::bridge_register_live_host(handle);
    var imsg: u8[>..] = [];
    format(imsg, "Sidecar spawned: ", rt.sidecars[sidecar_idx].id, " (handle=", handle, ", runtime=", rt.sidecars[sidecar_idx].runtime, ")");
    logging::info("extensions", imsg);
    return true;
}

fn ext_host_spawn_all_sidecars(rt: ExtensionRuntime&) -> u32 {
    var spawned: u32 = 0;
    for i in rt.sidecars.len { if rt.sidecars[i].active && rt.sidecars[i].host_handle < 0 && ext_host_spawn_sidecar(rt, i) { spawned++; } }
    return spawned;
}

// Stops and destroys a single sidecar handle idempotently (zero zombie processes).
fn ext_host_stop_sidecar(rt: ExtensionRuntime&, sidecar_idx: i64) -> bool {
    if sidecar_idx < 0 || sidecar_idx >= rt.sidecars.len { return false; }
    let h = rt.sidecars[sidecar_idx].host_handle;
    if h < 0 {
        rt.sidecars[sidecar_idx].spawned = false;
        if rt.sidecars[sidecar_idx].status == EXT_SIDECAR_RUNNING { rt.sidecars[sidecar_idx].status = EXT_SIDECAR_STOPPED; }
        return false;
    }
    plugin::bridge_unregister_live_host(h);
    ext_sidecar_close_handle(h);
    rt.sidecars[sidecar_idx].host_handle = -1;
    rt.sidecars[sidecar_idx].spawned = false;
    rt.sidecars[sidecar_idx].status = EXT_SIDECAR_STOPPED;
    if rt.sidecars_running > 0 { rt.sidecars_running--; }
    return true;
}

fn ext_host_stop_all_sidecars(rt: ExtensionRuntime&) -> u32 {
    var stopped: u32 = 0;
    for i in rt.sidecars.len { if ext_host_stop_sidecar(rt, i) { stopped++; } }
    rt.sidecars_running = 0;
    return stopped;
}

// Non-blocking bounded stdio I/O poll across running sidecars; reaps exited/EOF children cleanly.
fn ext_host_poll_sidecars(rt: ExtensionRuntime&, max_frames_per_host: u32) -> i32 {
    var total_frames: i32 = 0;
    for i in rt.sidecars.len {
        let h = rt.sidecars[i].host_handle;
        if !rt.sidecars[i].active || h <= 0 { continue; }
        let rc = plugin::lw_ext_host_poll_io(h, max_frames_per_host);
        if rc < 0 || (rc == 0 && plugin::lw_ext_host_is_alive(h) == 0) {
            plugin::bridge_unregister_live_host(h);
            ext_sidecar_close_handle(h);
            if rt.sidecars_running > 0 { rt.sidecars_running--; }
            rt.telemetry.total_ipc_drops++;
            let code = if rc < 0 { rc } else { plugin::BRIDGE_ERR_EOF };
            let msg: const u8[:] = if code == plugin::BRIDGE_ERR_EOF { "sidecar exited or closed stdio" } else { "sidecar stdio poll error" };
            ext_sidecar_fail(rt, i, code, msg);
            continue;
        }
        if rc > 0 {
            var in_frame: u8[>..] = [];
            while plugin::lw_ext_host_pop_inbound(h, in_frame) == plugin::BRIDGE_OK {
                var cflag = false;
                let _ = plugin::bridge_parse_inbound_frame(in_frame, cflag);
                in_frame.clear();
            }
        }
        total_frames += rc;
    }
    return total_frames;
}

fn ext_host_sidecar_write(rt: const ExtensionRuntime&, sidecar_idx: i64, payload: const u8[:]) -> i32 {
    if sidecar_idx < 0 || sidecar_idx >= rt.sidecars.len || payload.len == 0 || payload[payload.len - 1] == 10 { return plugin::BRIDGE_ERR_INVALID_ARG; }
    let h = rt.sidecars[sidecar_idx].host_handle;
    if !rt.sidecars[sidecar_idx].active || h <= 0 { return plugin::BRIDGE_ERR_NOT_RUNNING; }
    return plugin::lw_ext_host_push_outbound(h, payload);
}

fn ext_host_sidecar_read(rt: const ExtensionRuntime&, sidecar_idx: i64, out: u8[>..]&) -> i32 {
    out.clear();
    if sidecar_idx < 0 || sidecar_idx >= rt.sidecars.len { return plugin::BRIDGE_ERR_INVALID_ARG; }
    let h = rt.sidecars[sidecar_idx].host_handle;
    if !rt.sidecars[sidecar_idx].active || h <= 0 { return plugin::BRIDGE_ERR_NOT_RUNNING; }
    return plugin::lw_ext_host_pop_inbound(h, out);
}

fn ext_log_dir_discovery(dir_path: const u8[:], res: const plugin::DiskScanResult&, start_idx: i64, end_idx: i64, log_empty: bool) {
    let count = end_idx - start_idx;
    if count <= 0 {
        if log_empty {
            var empty_msg: u8[>..] = [];
            format(empty_msg, "Discovered 0 extension(s) in ", dir_path);
            logging::info("extensions", empty_msg);
        }
        return;
    }
    var msg: u8[>..] = [];
    format(msg, "Discovered ", count, " extension(s) in ", dir_path, ": ");
    var i = start_idx;
    while i < end_idx {
        if i > start_idx { msg.append(", "); }
        format(msg, res.items[i].id, "@", res.items[i].version, " (", ext_display_kind(res.items[i]), ")");
        i++;
    }
    logging::info("extensions", msg);
}

fn ext_scan_and_log_dir(dir_path: const u8[:], dir_kind: u8, mode_str: const u8[:], prov_mask: u32, res: plugin::DiskScanResult&, log_empty: bool) -> u32 {
    if dir_path.len == 0 || !is_dir(dir_path) { return 0; }
    let start = res.items.len;
    let added = plugin::discovery_scan_dir(dir_path, dir_kind, mode_str, prov_mask, res);
    let end = res.items.len;
    plugin::disk_scan_sort_range(res, start, end);
    ext_log_dir_discovery(dir_path, res, start, end, log_empty);
    return added;
}

// Scans `cfg.extensions.directory` plus optional sibling standard directories
// (`plugins/`, `mods/`, `addons/`, `datapacks/`), registers provider-enabled
// entries into `rt.manager`, transitions eligible entries to `EXT_STATE_ENABLED`,
// and records discovered IPC sidecars into `rt.sidecars`.
fn ext_host_discover_and_load(rt: ExtensionRuntime&, cfg: config::Config) -> u32 {
    if !cfg.extensions.enabled || !cfg.extensions.auto_discover || !rt.initialized { return 0; }
    plugin::disk_scan_reset(g_ext_scan_scratch);
    let _ = ext_host_stop_all_sidecars(rt);
    rt.sidecars.clear();
    rt.discovered_count = 0;
    rt.enabled_count = 0;

    let mode_str = config::server_mode_name(cfg.server_mode);
    let prov_mask = ext_enabled_provider_mask(cfg.extensions.providers);

    var primary_dir: u8[..128] = "";
    if cfg.extensions.directory.len > 0 { plugin::copy_ext_128(primary_dir, cfg.extensions.directory); }
    else { plugin::copy_ext_128(primary_dir, "extensions"); }

    let _ = ext_scan_and_log_dir(primary_dir, plugin::DISC_DIR_EXTENSIONS, mode_str, prov_mask, g_ext_scan_scratch, true);

    var parent: u8[..128] = "";
    ext_parent_dir(primary_dir, parent);

    var plugins_dir:   u8[..128] = "";
    var mods_dir:      u8[..128] = "";
    var addons_dir:    u8[..128] = "";
    var datapacks_dir: u8[..128] = "";
    ext_build_sibling_dir(parent, "plugins", plugins_dir);
    ext_build_sibling_dir(parent, "mods", mods_dir);
    ext_build_sibling_dir(parent, "addons", addons_dir);
    ext_build_sibling_dir(parent, "datapacks", datapacks_dir);

    if !ext_paths_equal_norm(plugins_dir, primary_dir) {
        let _ = ext_scan_and_log_dir(plugins_dir, plugin::DISC_DIR_PLUGINS, mode_str, prov_mask, g_ext_scan_scratch, false);
    }
    if cfg.plugins_dir.len > 0
        && !ext_paths_equal_norm(cfg.plugins_dir, primary_dir)
        && !ext_paths_equal_norm(cfg.plugins_dir, plugins_dir) {
        let _ = ext_scan_and_log_dir(cfg.plugins_dir, plugin::DISC_DIR_PLUGINS, mode_str, prov_mask, g_ext_scan_scratch, false);
    }
    if !ext_paths_equal_norm(mods_dir, primary_dir) {
        let _ = ext_scan_and_log_dir(mods_dir, plugin::DISC_DIR_MODS, mode_str, prov_mask, g_ext_scan_scratch, false);
    }
    if !ext_paths_equal_norm(addons_dir, primary_dir) {
        let _ = ext_scan_and_log_dir(addons_dir, plugin::DISC_DIR_ADDONS, mode_str, prov_mask, g_ext_scan_scratch, false);
    }
    if !ext_paths_equal_norm(datapacks_dir, primary_dir) {
        let _ = ext_scan_and_log_dir(datapacks_dir, plugin::DISC_DIR_DATAPACKS, mode_str, prov_mask, g_ext_scan_scratch, false);
    }

    rt.discovered_count = g_ext_scan_scratch.items.len as u32;
    if g_ext_scan_scratch.items.len == 0 { return 0; }

    var reg_item_idxs:    i64[..64] = [];
    var reg_rec_idxs:     i64[..64] = [];
    var skipped_disabled: u32       = 0;

    for i in g_ext_scan_scratch.items.len {
        let item .= g_ext_scan_scratch.items[i];
        if !item.active { continue; }
        if !ext_is_provider_enabled(cfg.extensions.providers, item.provider) {
            skipped_disabled++;
            continue;
        }
        var m = plugin::ExtensionManifest {};
        plugin::copy_ext_64(m.id, item.id);
        if item.name.len > 0 { plugin::copy_ext_64(m.name, item.name); }
        else { plugin::copy_ext_64(m.name, item.id); }
        if item.version.len > 0 { plugin::copy_ext_32(m.version, item.version); }
        else { plugin::copy_ext_32(m.version, "1.0.0"); }
        plugin::copy_ext_32(m.api_version, item.api_version);
        m.provider = item.provider;
        m.capabilities = if item.has_cap_mask { item.capability_mask & rt.policy.default_caps } else { rt.policy.default_caps };

        let rec_idx = plugin::register_discovered(rt.manager, m);
        if rec_idx >= 0 && reg_rec_idxs.len < 64 {
            reg_item_idxs.push(i);
            reg_rec_idxs.push(rec_idx);
        }
    }

    if reg_rec_idxs.len > 0 {
        let _ = plugin::validate_all(rt.manager);
        let resolved_ok = plugin::resolve_all(rt.manager);
        if !resolved_ok {
            logging::warn("extensions", "Dependency resolution failed for one or more extensions; enabling independent validated entries");
        }

        var enable_order: i64[..64] = [];
        if resolved_ok && rt.manager.load_order.order.len > 0 {
            for oi in rt.manager.load_order.order.len {
                let target_rec = rt.manager.load_order.order[oi] as i64;
                for k in reg_rec_idxs.len {
                    if reg_rec_idxs[k] == target_rec {
                        enable_order.push(k);
                        break;
                    }
                }
            }
        }
        if enable_order.len == 0 {
            for k in reg_rec_idxs.len { enable_order.push(k); }
        }

        for eo in enable_order.len {
            let k = enable_order[eo];
            let rec_idx = reg_rec_idxs[k];
            let item .= g_ext_scan_scratch.items[reg_item_idxs[k]];
            let st = rt.manager.records[rec_idx].state;
            if st == plugin::EXT_STATE_FAILED {
                var wmsg: u8[>..] = [];
                format(wmsg, "Extension failed validation: ", item.id, " (", rt.manager.records[rec_idx].last_error, ")");
                logging::warn("extensions", wmsg);
                continue;
            }
            if !resolved_ok && st == plugin::EXT_STATE_VALIDATED && rt.manager.records[rec_idx].manifest.deps.len == 0 {
                rt.manager.records[rec_idx].state = plugin::EXT_STATE_RESOLVED;
            }
            if ext_is_foreign_bytecode_archive(item) {
                plugin::copy_ext_128(rt.manager.records[rec_idx].last_error, "archive discovered; requires external runtime sidecar");
                var amsg: u8[>..] = [];
                format(amsg, "Staged archive ", item.id, " (", plugin::provider_name(item.provider), ") awaiting external sidecar host");
                logging::info("extensions", amsg);
                continue;
            }
            if plugin::load_extension(rt.manager, rec_idx) && plugin::enable_extension(rt.manager, rec_idx) {
                let grant_mask = rt.manager.records[rec_idx].manifest.capabilities & rt.policy.default_caps & plugin::CAP_ALL_MASK;
                let _ = plugin::grant_capabilities(rt.manager, rec_idx, grant_mask);
                if item.is_sidecar && ext_record_sidecar(rt, rec_idx as u16, item) {
                    let sidx = rt.sidecars.len - 1;
                    var smsg: u8[>..] = [];
                    format(smsg, "Sidecar registered: ", rt.sidecars[sidx].id, "@", item.version, " (runtime=", rt.sidecars[sidx].runtime, ", protocol=", rt.sidecars[sidx].protocol, ", entry=", rt.sidecars[sidx].entry_path, ")");
                    logging::info("extensions", smsg);
                } else if item.provider == plugin::PROVIDER_BEDROCK_ADDON && !item.is_archive {
                    var js_root: u8[..128] = "";
                    if ext_find_bedrock_js_addon_root(item.root_path, js_root)
                        && ext_record_js_addon_sidecar(rt, rec_idx as u16, item.id, js_root) {
                        var jmsg: u8[>..] = [];
                        format(jmsg, "Bedrock Script API sidecar staged: ", item.id, " (addon=", js_root, ")");
                        logging::info("extensions", jmsg);
                    }
                } else if item.provider == plugin::PROVIDER_JAVA_DATAPACK && !item.is_archive && item.root_path.len > 0 {
                    let dp_fns = plugin::load_datapack_functions_dir(item.root_path, rt.datapack_rt);
                    if dp_fns > 0 {
                        var dmsg: u8[>..] = [];
                        format(dmsg, "Loaded ", dp_fns, " Java datapack function(s) from ", item.id);
                        logging::info("extensions", dmsg);
                    }
                }
            }
        }
    }

    if rt.datapack_rt.functions.len > 0 || rt.datapack_rt.load_tag.len > 0 || rt.datapack_rt.tick_tag.len > 0 {
        let _ = ext_sync_datapack_functions_to_commands(rt);
    }
    var spawned_sidecars: u32 = 0;
    if rt.auto_spawn_sidecars && rt.sidecars.len > 0 { spawned_sidecars = ext_host_spawn_all_sidecars(rt); }
    rt.enabled_count = plugin::count_by_state(rt.manager, plugin::EXT_STATE_ENABLED);
    var summary: u8[>..] = [];
    format(summary, "Extensions ready: ", rt.enabled_count, " enabled, ", reg_rec_idxs.len, " registered, ", skipped_disabled, " provider-disabled, ", rt.sidecars.len, " sidecar(s) staged, ", spawned_sidecars, " spawned");
    logging::info("extensions", summary);
    return rt.enabled_count;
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
        rt.breakers[idx].cooldown_until_tick = if current_tick > svex_U64_MAX - EXT_BREAKER_COOLDOWN_TICKS {
            svex_U64_MAX
        } else {
            current_tick + EXT_BREAKER_COOLDOWN_TICKS
        };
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
    let _ = plugin::cancel_by_owner(rt.scheduler, owner_idx);
    let _ = plugin::unregister_by_owner(rt.registry, owner_idx);
    for i in rt.sidecars.len {
        if rt.sidecars[i].active && rt.sidecars[i].owner_idx == owner_idx { let _ = ext_host_stop_sidecar(rt, i); }
    }
    let idx = owner_idx as i64;
    if plugin::valid_ext_idx(rt.manager, idx) {
        rt.manager.records[idx].state = plugin::EXT_STATE_DISABLED;
        rt.manager.records[idx].granted_caps = 0;
    }
    rt.enabled_count = plugin::count_by_state(rt.manager, plugin::EXT_STATE_ENABLED);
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
        if rt.sidecars.len > 0 { let _ = ext_host_stop_all_sidecars(rt); }
        rt.enabled = false;
        rt.initialized = false;
        return false;
    }
    let want_auto_spawn = rt.auto_spawn_sidecars || ext_sidecar_auto_spawn_env();
    if rt.sidecars.len > 0 { let _ = ext_host_stop_all_sidecars(rt); }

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
    rt.sidecars.clear();
    rt.discovered_count = 0;
    rt.enabled_count = 0;
    rt.auto_spawn_sidecars = want_auto_spawn;
    rt.sidecars_running = 0;
    plugin::datapack_runtime_reset(rt.datapack_rt);
    rt.datapack_load_ran = false;
    rt.enabled = true;
    rt.initialized = true;

    ext_log_enabled_providers(cfg.extensions);
    if cfg.extensions.auto_discover { let _ = ext_host_discover_and_load(rt, cfg); }
    return true;
}

// Cleanly unloads extensions in reverse topological order and clears owned resources.
fn ext_runtime_shutdown(rt: ExtensionRuntime&) {
    if rt.sidecars.len > 0 { let _ = ext_host_stop_all_sidecars(rt); }
    rt.sidecars.clear();
    rt.auto_spawn_sidecars = false;
    rt.sidecars_running = 0;
    plugin::bridge_clear_live_hosts();
    plugin::datapack_runtime_reset(rt.datapack_rt);
    rt.datapack_load_ran = false;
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
    rt.discovered_count = 0;
    rt.enabled_count = 0;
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
    let start_ns = clock_ns();
    if rt.sidecars_running > 0 {
        let _ = ext_host_poll_sidecars(rt, EXT_SIDECAR_POLL_MAX_FRAMES);
    }
    if rt.scheduler.tasks.len == 0 { return 0; }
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
