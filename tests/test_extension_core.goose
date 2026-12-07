// M2 extension core tests: manifest, resolver, lifecycle, scheduler, registry (W2-09).
import std;
import lw from "../src";
import lw.core.config;
import lw.plugin.types;
import lw.plugin.manifest;
import lw.plugin.resolver;
import lw.plugin.lifecycle;
import lw.plugin.scheduler;
import lw.plugin.registry;
import lw.plugin.bridge;
import lw.server.extension_host;

fn make_manifest(id: const u8[:], name: const u8[:], ver: const u8[:]) -> plugin::ExtensionManifest {
    var m = plugin::ExtensionManifest {};
    plugin::copy_ext_64(m.id, id);
    plugin::copy_ext_64(m.name, name);
    plugin::copy_ext_32(m.version, ver);
    m.provider = plugin::PROVIDER_NATIVE;
    return m;
}

fn add_dep(m: plugin::ExtensionManifest&, dep_id: const u8[:], optional: bool) {
    var d = plugin::DependencySpec { optional: optional };
    plugin::copy_ext_64(d.id, dep_id);
    m.deps.push(d);
    m.dep_count = m.deps.len as u8;
}

fn test_manifest_validation_and_parsing() {
    assert(plugin::is_valid_ext_id("core.auth_1-beta"));
    assert(plugin::is_valid_ext_id("0ext"));
    assert(!plugin::is_valid_ext_id(""));
    assert(!plugin::is_valid_ext_id("UpperCase"));
    assert(!plugin::is_valid_ext_id("-leading-dash"));
    assert(!plugin::is_valid_ext_id("bad..traversal"));
    assert(!plugin::is_valid_ext_id("bad/slash"));

    assert(plugin::detect_provider_from_filename("extensions/demo/extension.yml") == plugin::PROVIDER_NATIVE);
    assert(plugin::detect_provider_from_filename("plugin.yml") == plugin::PROVIDER_BUKKIT);
    assert(plugin::detect_provider_from_filename("paper-plugin.yml") == plugin::PROVIDER_BUKKIT);
    assert(plugin::detect_provider_from_filename("fabric.mod.json") == plugin::PROVIDER_FABRIC);
    assert(plugin::detect_provider_from_filename("META-INF/neoforge.mods.toml") == plugin::PROVIDER_FORGE);
    assert(plugin::detect_provider_from_filename("pack.mcmeta") == plugin::PROVIDER_JAVA_DATAPACK);
    assert(plugin::detect_provider_from_filename("packs/bp/manifest.json") == plugin::PROVIDER_BEDROCK_ADDON);
    assert(plugin::detect_provider_from_filename("notes.txt") == plugin::PROVIDER_UNKNOWN);

    let kv = "# sample manifest\nid: \"demo.ext\"\nname: Demo Ext\nversion: 1.2.0\napiVersion: 1.0\nprovider: bukkit\ncapabilities: [commands, events, scheduler]\ndepends:\n  - core.lib\nsoftDepends: [opt.metrics]\nconflicts: [legacy.ext]\n";
    var m = plugin::ExtensionManifest {};
    assert(plugin::parse_extension_manifest_kv(kv, m));
    assert(m.id == "demo.ext");
    assert(m.name == "Demo Ext");
    assert(m.version == "1.2.0");
    assert(m.api_version == "1.0");
    assert(m.provider == plugin::PROVIDER_BUKKIT);
    assert(plugin::has_capability(m.capabilities, plugin::CAP_COMMANDS | plugin::CAP_EVENTS | plugin::CAP_SCHEDULER));
    assert(m.dep_count == 2 && m.deps.len == 2);
    assert(m.deps[0].id == "core.lib" && !m.deps[0].optional);
    assert(m.deps[1].id == "opt.metrics" && m.deps[1].optional);
    assert(m.conflict_count == 1 && m.conflicts[0] == "legacy.ext");

    var err: u8[..128] = "";
    assert(plugin::validate_manifest(m, err));
    assert(err.len == 0);

    var bad = m;
    bad.version.clear();
    assert(!plugin::validate_manifest(bad, err));
    assert(err.len > 0);

    var self_dep = make_manifest("self.mod", "Self", "1.0.0");
    add_dep(self_dep, "self.mod", false);
    assert(!plugin::validate_manifest(self_dep, err));
}

fn test_resolver_topo_cycle_and_missing_dep() {
    // Topological order: app -> lib_b -> core_a; optional missing dep ignored.
    var recs: plugin::ExtensionRecord[..64] = [];
    var m_app = make_manifest("app", "App", "1.0");
    add_dep(m_app, "lib_b", false);
    add_dep(m_app, "opt_missing", true);
    var m_lib = make_manifest("lib_b", "LibB", "1.0");
    add_dep(m_lib, "core_a", false);
    let m_core = make_manifest("core_a", "CoreA", "1.0");

    recs.push(plugin::ExtensionRecord { manifest: m_app, state: plugin::EXT_STATE_VALIDATED });
    recs.push(plugin::ExtensionRecord { manifest: m_lib, state: plugin::EXT_STATE_VALIDATED });
    recs.push(plugin::ExtensionRecord { manifest: m_core, state: plugin::EXT_STATE_VALIDATED });

    var res = plugin::ResolveResult {};
    assert(plugin::resolve_load_order(recs, recs.len, res));
    assert(res.ok && !res.has_cycle && res.missing_dep_idx == -1);
    assert(res.order_len == 3);
    assert(res.order[0] == 2 && res.order[1] == 1 && res.order[2] == 0);

    // Cycle detection: x <-> y.
    var cyc: plugin::ExtensionRecord[..64] = [];
    var mx = make_manifest("x", "X", "1.0");
    add_dep(mx, "y", false);
    var my = make_manifest("y", "Y", "1.0");
    add_dep(my, "x", false);
    cyc.push(plugin::ExtensionRecord { manifest: mx, state: plugin::EXT_STATE_VALIDATED });
    cyc.push(plugin::ExtensionRecord { manifest: my, state: plugin::EXT_STATE_VALIDATED });
    assert(!plugin::resolve_load_order(cyc, cyc.len, res));
    assert(!res.ok && res.has_cycle);

    // Missing hard dependency fails and reports dependent index.
    var miss: plugin::ExtensionRecord[..64] = [];
    var mz = make_manifest("z", "Z", "1.0");
    add_dep(mz, "absent.core", false);
    miss.push(plugin::ExtensionRecord { manifest: mz, state: plugin::EXT_STATE_VALIDATED });
    assert(!plugin::resolve_load_order(miss, miss.len, res));
    assert(!res.ok && !res.has_cycle && res.missing_dep_idx == 0);
}

fn test_lifecycle_capabilities_and_quarantine() {
    var mgr = plugin::ExtensionManager {};
    plugin::manager_init(mgr, 2);

    let m_base = make_manifest("base", "Base", "1.0");
    var m_feat = make_manifest("feat", "Feat", "1.0");
    add_dep(m_feat, "base", false);

    let i_feat = plugin::register_discovered(mgr, m_feat);
    let i_base = plugin::register_discovered(mgr, m_base);
    assert(i_feat == 0 && i_base == 1);
    assert(plugin::register_discovered(mgr, m_base) == -1); // duplicate ID rejected

    assert(!plugin::load_extension(mgr, i_base)); // cannot skip validate/resolve
    assert(plugin::validate_all(mgr) == 2);
    assert(plugin::resolve_all(mgr));
    assert(plugin::load_all_in_order(mgr) == 2);
    assert(plugin::enable_all_in_order(mgr) == 2);
    assert(plugin::count_by_state(mgr, plugin::EXT_STATE_ENABLED) == 2);

    // Capability enforcement.
    assert(!plugin::ext_has_capability(mgr, i_feat, plugin::CAP_EVENTS));
    assert(plugin::grant_capabilities(mgr, i_feat, plugin::CAP_EVENTS | plugin::CAP_COMMANDS));
    assert(plugin::ext_has_capability(mgr, i_feat, plugin::CAP_EVENTS));
    assert(plugin::revoke_capabilities(mgr, i_feat, plugin::CAP_COMMANDS));
    assert(!plugin::ext_has_capability(mgr, i_feat, plugin::CAP_COMMANDS));

    // Disable -> re-enable roundtrip.
    assert(plugin::disable_extension(mgr, i_base));
    assert(mgr.records[i_base].state == plugin::EXT_STATE_DISABLED);
    assert(plugin::enable_extension(mgr, i_base));
    assert(mgr.records[i_base].state == plugin::EXT_STATE_ENABLED);

    // Fault quarantine at threshold=2 revokes capabilities and isolates extension.
    assert(!plugin::record_fault(mgr, i_feat, "transient error"));
    assert(mgr.records[i_feat].state == plugin::EXT_STATE_ENABLED);
    assert(plugin::record_fault(mgr, i_feat, "fatal panic"));
    assert(mgr.records[i_feat].state == plugin::EXT_STATE_FAILED);
    assert(!plugin::ext_has_capability(mgr, i_feat, plugin::CAP_EVENTS));
    assert(!plugin::grant_capabilities(mgr, i_feat, plugin::CAP_EVENTS));
    assert(mgr.records[i_base].state == plugin::EXT_STATE_ENABLED);

    assert(plugin::unload_all_reverse(mgr) == 2);
    assert(plugin::count_by_state(mgr, plugin::EXT_STATE_UNLOADED) == 2);
}

fn test_scheduler_tasks_budget_and_cancel() {
    var sched = plugin::ExtScheduler {};
    sched.max_per_tick = 2;

    assert(plugin::schedule_repeating(sched, 1, 10, 0, 0, 99) == 0); // zero period rejected
    let t1 = plugin::schedule_delayed(sched, 1, 10, 5, 101);
    let t2 = plugin::schedule_repeating(sched, 1, 10, 5, 3, 102);
    let t3 = plugin::schedule_delayed(sched, 2, 10, 5, 201);
    assert(t1 != 0 && t2 != 0 && t3 != 0);
    assert(plugin::active_task_count(sched) == 3);

    var tags:   u32[..32] = [];
    var owners: u16[..32] = [];
    assert(plugin::poll_due_tasks(sched, 14, tags, owners) == 0);

    // At tick 15, 3 tasks are due but max_per_tick == 2 caps dispatch.
    assert(plugin::poll_due_tasks(sched, 15, tags, owners) == 2);
    assert(tags.len == 2 && owners.len == 2);
    assert(tags[0] == 101 && tags[1] == 102);

    // Deferred 3rd task fires on tick 16 via round-robin cursor.
    assert(plugin::poll_due_tasks(sched, 16, tags, owners) == 1);
    assert(tags[0] == 201 && owners[0] == 2);
    assert(plugin::active_task_count(sched) == 1); // only repeating t2 remains

    // Repeating task fires again at tick 18 (15 + 3).
    assert(plugin::poll_due_tasks(sched, 18, tags, owners) == 1);
    assert(tags[0] == 102 && owners[0] == 1);

    // Owner cancellation clears remaining tasks for owner 1.
    let t4 = plugin::schedule_delayed(sched, 1, 18, 10, 104);
    assert(t4 != 0);
    assert(plugin::cancel_by_owner(sched, 1) == 2);
    assert(plugin::active_task_count(sched) == 0);
    assert(!plugin::cancel_task(sched, t4));
}

fn test_registry_namespaced_conflicts_and_unregister() {
    var reg = plugin::ContentRegistry {};
    let s1 = plugin::register_content(reg, 1, plugin::CONTENT_BLOCK, "demo", "ruby_ore");
    let s2 = plugin::register_content(reg, 1, plugin::CONTENT_ITEM, "demo", "ruby_ore");
    assert(s1 >= 0 && s2 >= 0);
    assert(plugin::find_content(reg, plugin::CONTENT_BLOCK, "demo", "ruby_ore") == s1);
    assert(plugin::active_content_count(reg) == 2);

    // Duplicate conflict rejected for same (kind, ns, key).
    assert(plugin::register_content(reg, 2, plugin::CONTENT_BLOCK, "demo", "ruby_ore") == plugin::REG_ERR_DUPLICATE);
    // Reserved minecraft namespace rejected by default, allowed with override.
    assert(plugin::register_content(reg, 2, plugin::CONTENT_ITEM, "minecraft", "custom") == plugin::REG_ERR_RESERVED_NAMESPACE);
    assert(plugin::register_content(reg, 2, plugin::CONTENT_ITEM, "BadNS", "key") == plugin::REG_ERR_INVALID_ARG);
    reg.allow_minecraft_override = true;
    assert(plugin::register_content(reg, 2, plugin::CONTENT_ITEM, "minecraft", "custom") >= 0);

    // Owner unregister removes only owner 1's entries and frees duplicate conflict.
    assert(plugin::unregister_by_owner(reg, 1) == 2);
    assert(plugin::find_content(reg, plugin::CONTENT_BLOCK, "demo", "ruby_ore") == -1);
    assert(plugin::active_content_count(reg) == 1);
    assert(plugin::register_content(reg, 2, plugin::CONTENT_BLOCK, "demo", "ruby_ore") >= 0);
}

fn test_bridge_abi_v1_framing_and_ring() {
    assert(plugin::lw_ext_abi_version() == plugin::BRIDGE_ABI_VERSION);

    var out_len: u32 = 0;

    // Truncated header (< 4 bytes) and zero-length header fail closed.
    var short_hdr: u8[3] = [1, 0, 0];
    assert(plugin::lw_ext_validate_wire_frame(short_hdr[..], out_len) == plugin::BRIDGE_ERR_INVALID_ARG);
    var zero_hdr: u8[4] = [0, 0, 0, 0];
    assert(plugin::lw_ext_validate_wire_frame(zero_hdr[..], out_len) == plugin::BRIDGE_ERR_INVALID_ARG);

    // Oversize length headers (16385 = 0x4001 and 0xFFFFFFFF) rejected with FRAME_TOO_LARGE.
    var over_16k: u8[5] = [1, 64, 0, 0, 123];
    assert(plugin::lw_ext_validate_wire_frame(over_16k[..], out_len) == plugin::BRIDGE_ERR_FRAME_TOO_LARGE);
    var max_u32: u8[4] = [255, 255, 255, 255];
    assert(plugin::lw_ext_validate_wire_frame(max_u32[..], out_len) == plugin::BRIDGE_ERR_FRAME_TOO_LARGE);

    // Truncated body reports BUFFER_TOO_SMALL and expected payload length.
    var trunc_body: u8[6] = [10, 0, 0, 0, 123, 125];
    assert(plugin::lw_ext_validate_wire_frame(trunc_body[..], out_len) == plugin::BRIDGE_ERR_BUFFER_TOO_SMALL);
    assert(out_len == 10);

    // Trailing '\n' (0x0A) inside frame payload rejected fail-closed.
    var nl_frame: u8[7] = [3, 0, 0, 0, 123, 125, 10];
    assert(plugin::lw_ext_validate_wire_frame(nl_frame[..], out_len) == plugin::BRIDGE_ERR_INVALID_ARG);

    // Valid minimal 1-byte payload accepted.
    var ok_one: u8[5] = [1, 0, 0, 0, 42];
    assert(plugin::lw_ext_validate_wire_frame(ok_one[..], out_len) == plugin::BRIDGE_OK);
    assert(out_len == 1);

    // Wire encoder rejects empty, trailing '\n', and >16384 B; round-trips valid frames.
    var wire: u8[>..] = [];
    assert(plugin::lw_ext_encode_wire_frame("", wire) == plugin::BRIDGE_ERR_INVALID_ARG);
    assert(plugin::lw_ext_encode_wire_frame("{\"abi\":1}\n", wire) == plugin::BRIDGE_ERR_INVALID_ARG);
    assert(plugin::lw_ext_encode_wire_frame("{\"abi\":1}", wire) == plugin::BRIDGE_OK);
    assert(wire.len == 13 && wire[0] == 9 && wire[1] == 0 && wire[2] == 0 && wire[3] == 0);
    assert(plugin::lw_ext_validate_wire_frame(wire[..], out_len) == plugin::BRIDGE_OK);
    assert(out_len == 9);

    var big: u8[16385] = [65; 16385];
    assert(plugin::lw_ext_encode_wire_frame(big[..], wire) == plugin::BRIDGE_ERR_FRAME_TOO_LARGE);
    assert(plugin::lw_ext_encode_wire_frame(big[..16384], wire) == plugin::BRIDGE_OK);
    assert(wire.len == 16388);
    assert(plugin::lw_ext_validate_wire_frame(wire[..], out_len) == plugin::BRIDGE_OK);
    assert(out_len == 16384);

    // Ring buffer rejects >16384 B and preserves exact 16384 B boundary.
    let h = plugin::lw_ext_host_create(plugin::PROVIDER_BUKKIT);
    assert(h > 0);
    assert(plugin::lw_ext_host_push_outbound(h, big[..]) == plugin::BRIDGE_ERR_FRAME_TOO_LARGE);
    assert(plugin::lw_ext_host_push_inbound(h, big[..]) == plugin::BRIDGE_ERR_FRAME_TOO_LARGE);
    assert(plugin::lw_ext_host_push_outbound(h, big[..16384]) == plugin::BRIDGE_OK);
    var popped: u8[>..] = [];
    assert(plugin::lw_ext_host_pop_outbound(h, popped) == plugin::BRIDGE_OK);
    assert(popped.len == 16384 && popped[0] == 65 && popped[16383] == 65);
    assert(plugin::lw_ext_host_destroy(h) == plugin::BRIDGE_OK);
}

fn test_bridge_subprocess_fail_closed_and_lifecycle() {
    // Invalid handles fail closed across every transport entrypoint.
    assert(plugin::lw_ext_host_spawn_stdio(0, "echo hi", "") == plugin::BRIDGE_ERR_INVALID_HANDLE);
    assert(plugin::lw_ext_host_connect_tcp(-1, 9000) == plugin::BRIDGE_ERR_INVALID_HANDLE);
    assert(plugin::lw_ext_host_poll_io(0, 4) == plugin::BRIDGE_ERR_INVALID_HANDLE);
    assert(plugin::lw_ext_host_is_alive(0) == plugin::BRIDGE_ERR_INVALID_HANDLE);
    assert(plugin::lw_ext_host_stop_process(0) == plugin::BRIDGE_ERR_INVALID_HANDLE);
    assert(plugin::lw_ext_host_last_error(0) == plugin::BRIDGE_ERR_INVALID_HANDLE);
    assert(plugin::lw_ext_host_transport_kind(0) == plugin::BRIDGE_ERR_INVALID_HANDLE);

    let h = plugin::lw_ext_host_create(plugin::PROVIDER_BUKKIT);
    assert(h > 0);
    assert(plugin::lw_ext_host_is_alive(h) == 0);
    assert(plugin::lw_ext_host_transport_kind(h) == plugin::BRIDGE_TRANSPORT_NONE);
    assert(plugin::bridge_transport_name(plugin::BRIDGE_TRANSPORT_NONE) == "none");
    assert(plugin::bridge_transport_name(plugin::BRIDGE_TRANSPORT_STDIO) == "stdio");
    assert(plugin::bridge_transport_name(plugin::BRIDGE_TRANSPORT_TCP) == "tcp");
    assert(plugin::lw_ext_host_poll_io(h, 4) == plugin::BRIDGE_ERR_NOT_RUNNING);
    assert(plugin::lw_ext_host_stop_process(h) == plugin::BRIDGE_OK);

    // Invalid command lines & workdirs fail closed with INVALID_ARG.
    assert(plugin::lw_ext_host_spawn_stdio(h, "", "") == plugin::BRIDGE_ERR_INVALID_ARG);
    assert(plugin::lw_ext_host_spawn_stdio(h, "   \t  ", "") == plugin::BRIDGE_ERR_INVALID_ARG);
    assert(plugin::lw_ext_host_spawn_stdio(h, "echo hi\n", "") == plugin::BRIDGE_ERR_INVALID_ARG);
    var cr_cmd: u8[4] = [97, 13, 98, 99];
    assert(plugin::lw_ext_host_spawn_stdio(h, cr_cmd[..], "") == plugin::BRIDGE_ERR_INVALID_ARG);
    var nul_cmd: u8[4] = [97, 0, 98, 99];
    assert(plugin::lw_ext_host_spawn_stdio(h, nul_cmd[..], "") == plugin::BRIDGE_ERR_INVALID_ARG);
    assert(plugin::lw_ext_host_spawn_stdio(h, "echo", "bad\ndir") == plugin::BRIDGE_ERR_INVALID_ARG);
    assert(plugin::lw_ext_host_connect_tcp(h, 0) == plugin::BRIDGE_ERR_INVALID_ARG);
    assert(plugin::lw_ext_host_is_alive(h) == 0);

    // Missing executable fails closed with SPAWN_FAILED on both Windows and POSIX.
    assert(plugin::lw_ext_host_spawn_stdio(h, "__lw_nonexistent_ext_host_9999__", "") == plugin::BRIDGE_ERR_SPAWN_FAILED);
    assert(plugin::lw_ext_host_last_error(h) == plugin::BRIDGE_ERR_SPAWN_FAILED);
    assert(plugin::lw_ext_host_is_alive(h) == 0);
    assert(plugin::lw_ext_host_transport_kind(h) == plugin::BRIDGE_TRANSPORT_NONE);

    // Open circuit blocks spawning and loopback TCP attachment.
    assert(plugin::lw_ext_host_set_state(h, 3) == plugin::BRIDGE_OK);
    assert(plugin::lw_ext_host_spawn_stdio(h, "__lw_nonexistent_ext_host_9999__", "") == plugin::BRIDGE_ERR_CIRCUIT_OPEN);
    assert(plugin::lw_ext_host_connect_tcp(h, 19001) == plugin::BRIDGE_ERR_CIRCUIT_OPEN);

    assert(plugin::lw_ext_host_destroy(h) == plugin::BRIDGE_OK);
    assert(plugin::lw_ext_host_is_alive(h) == plugin::BRIDGE_ERR_INVALID_HANDLE);
    assert(plugin::lw_ext_host_poll_io(h, 1) == plugin::BRIDGE_ERR_INVALID_HANDLE);
    assert(plugin::lw_ext_host_stop_process(h) == plugin::BRIDGE_ERR_INVALID_HANDLE);
}

fn make_sidecar_desc(
    id:         const u8[:],
    runtime:    const u8[:],
    entry_path: const u8[:],
    root_path:  const u8[:],
    owner_idx:  u16,
    provider:   u8,
) -> server::SidecarDescriptor {
    var d = server::SidecarDescriptor {};
    plugin::copy_ext_64(d.id, id);
    plugin::copy_ext_128(d.root_path, root_path);
    plugin::copy_ext_128(d.entry_path, entry_path);
    plugin::copy_ext_32(d.runtime, runtime);
    d.owner_idx = owner_idx;
    d.provider = provider;
    d.active = true;
    return d;
}

fn test_sidecar_handle_init_and_guards() {
    let blank = server::SidecarDescriptor {};
    assert(blank.host_handle == -1);
    assert(!blank.spawned);
    assert(!blank.active);
    assert(blank.status == server::EXT_SIDECAR_STAGED);
    assert(blank.last_error_code == plugin::BRIDGE_OK);
    assert(blank.last_error.len == 0);

    var rt = server::ExtensionRuntime {};
    assert(!rt.auto_spawn_sidecars);
    assert(rt.sidecars_running == 0);
    assert(server::ext_host_sidecar_count(rt) == 0);
    assert(server::ext_host_find_sidecar(rt, "missing") == -1);

    // Default config keeps extension runtime dormant with zero sidecars launched.
    let dormant_cfg = config::default_config();
    assert(!server::ext_runtime_init(rt, dormant_cfg));
    assert(!rt.enabled && !rt.initialized);
    assert(rt.sidecars.len == 0 && rt.sidecars_running == 0);

    // Active runtime without discovery stages zero sidecars; I/O helpers fail closed.
    var cfg = config::default_config();
    cfg.extensions.enabled = true;
    cfg.extensions.auto_discover = false;
    assert(server::ext_runtime_init(rt, cfg));
    rt.sidecars.push(make_sidecar_desc("sc.staged", "python3", "__lw_missing_9999__.py", "", 0, plugin::PROVIDER_BUKKIT));
    assert(server::ext_host_sidecar_count(rt) == 1);
    assert(server::ext_host_find_sidecar(rt, "sc.staged") == 0);
    assert(rt.sidecars[0].host_handle == -1);

    var rx: u8[>..] = [];
    assert(server::ext_host_sidecar_read(rt, -1, rx) == plugin::BRIDGE_ERR_INVALID_ARG);
    assert(server::ext_host_sidecar_read(rt, 0, rx) == plugin::BRIDGE_ERR_NOT_RUNNING);
    assert(server::ext_host_sidecar_write(rt, 0, "{\"abi\":1}") == plugin::BRIDGE_ERR_NOT_RUNNING);
    assert(server::ext_host_sidecar_write(rt, 0, "") == plugin::BRIDGE_ERR_INVALID_ARG);
    assert(server::ext_host_sidecar_write(rt, 0, "{\"abi\":1}\n") == plugin::BRIDGE_ERR_INVALID_ARG);
    assert(server::ext_host_poll_sidecars(rt, 4) == 0);

    server::ext_runtime_shutdown(rt);
    assert(rt.sidecars.len == 0 && rt.sidecars_running == 0);
    assert(!rt.auto_spawn_sidecars && !rt.enabled && !rt.initialized);
}

fn test_sidecar_spawn_failure_double_spawn_and_idempotent_shutdown() {
    var cfg = config::default_config();
    cfg.extensions.enabled = true;
    cfg.extensions.auto_discover = false;
    var rt = server::ExtensionRuntime {};
    assert(server::ext_runtime_init(rt, cfg));

    let owner_i = plugin::register_discovered(rt.manager, make_manifest("sc.owner", "Owner", "1.0.0"));
    assert(owner_i == 0);

    // 0: Unknown/unallowlisted executable binary fails fail-closed before spawn (BH-R1-244).
    rt.sidecars.push(make_sidecar_desc("sc.nobin", "__lw_nonexistent_sidecar_9999__", "", "", 0, plugin::PROVIDER_BUKKIT));
    assert(!server::ext_host_spawn_sidecar(rt, 0));
    assert(rt.sidecars[0].host_handle == -1 && !rt.sidecars[0].spawned);
    assert(rt.sidecars[0].status == server::EXT_SIDECAR_FAILED);
    assert(rt.sidecars[0].last_error_code == plugin::BRIDGE_ERR_INVALID_ARG);
    assert(rt.sidecars[0].last_error.len > 0);
    assert(rt.manager.records[0].last_error.len > 0);
    assert(rt.sidecars_running == 0);

    // 1: Missing script file fails before process launch.
    rt.sidecars.push(make_sidecar_desc("sc.noscript", "python3", "__lw_missing_sidecar_entry_9999__.py", "", 0, plugin::PROVIDER_ENDSTONE));
    assert(!server::ext_host_spawn_sidecar(rt, 1));
    assert(rt.sidecars[1].host_handle == -1 && !rt.sidecars[1].spawned);
    assert(rt.sidecars[1].status == server::EXT_SIDECAR_FAILED);
    assert(rt.sidecars[1].last_error_code == plugin::BRIDGE_ERR_SPAWN_FAILED);
    assert(rt.sidecars[1].last_error.len > 0);

    // 2: Empty runtime + empty entry rejected as invalid argument.
    rt.sidecars.push(make_sidecar_desc("sc.empty", "", "", "", 0, plugin::PROVIDER_NATIVE));
    assert(!server::ext_host_spawn_sidecar(rt, 2));
    assert(rt.sidecars[2].host_handle == -1 && rt.sidecars[2].last_error_code == plugin::BRIDGE_ERR_INVALID_ARG);

    // 3: Interpreter without entry script rejected as invalid argument.
    rt.sidecars.push(make_sidecar_desc("sc.noentry", "node", "", "", 0, plugin::PROVIDER_NATIVE));
    assert(!server::ext_host_spawn_sidecar(rt, 3));
    assert(rt.sidecars[3].host_handle == -1 && rt.sidecars[3].last_error_code == plugin::BRIDGE_ERR_INVALID_ARG);

    // 4: Missing root directory fails safely with SPAWN_FAILED.
    rt.sidecars.push(make_sidecar_desc("sc.nodir", "__lw_nonexistent_sidecar_9999__", "", "__lw_missing_dir_9999__", 0, plugin::PROVIDER_NATIVE));
    assert(!server::ext_host_spawn_sidecar(rt, 4));
    assert(rt.sidecars[4].host_handle == -1 && rt.sidecars[4].last_error_code == plugin::BRIDGE_ERR_SPAWN_FAILED);

    // 5: Disallowed quote character in runtime rejected fail-closed.
    rt.sidecars.push(make_sidecar_desc("sc.badchar", "bad\"cmd", "", "", 0, plugin::PROVIDER_NATIVE));
    assert(!server::ext_host_spawn_sidecar(rt, 5));
    assert(rt.sidecars[5].host_handle == -1 && rt.sidecars[5].last_error_code == plugin::BRIDGE_ERR_INVALID_ARG);

    // Out-of-bounds indices fail safely.
    assert(!server::ext_host_spawn_sidecar(rt, -1));
    assert(!server::ext_host_spawn_sidecar(rt, 99));
    assert(!server::ext_host_stop_sidecar(rt, -1));
    assert(!server::ext_host_stop_sidecar(rt, 99));

    // Double-spawn guard when host_handle >= 0 (both real handle > 0 and boundary 0).
    let live_h = plugin::lw_ext_host_create(plugin::PROVIDER_BUKKIT);
    assert(live_h > 0);
    var running_desc = make_sidecar_desc("sc.live", "__lw_nonexistent_sidecar_9999__", "", "", 0, plugin::PROVIDER_BUKKIT);
    running_desc.host_handle = live_h;
    running_desc.spawned = true;
    running_desc.status = server::EXT_SIDECAR_RUNNING;
    rt.sidecars.push(running_desc);
    rt.sidecars_running = 1;
    assert(!server::ext_host_spawn_sidecar(rt, 6));
    assert(rt.sidecars[6].host_handle == live_h && rt.sidecars[6].spawned && rt.sidecars[6].status == server::EXT_SIDECAR_RUNNING);

    var zero_desc = make_sidecar_desc("sc.zero", "__lw_nonexistent_sidecar_9999__", "", "", 0, plugin::PROVIDER_NATIVE);
    zero_desc.host_handle = 0;
    rt.sidecars.push(zero_desc);
    assert(!server::ext_host_spawn_sidecar(rt, 7));
    assert(rt.sidecars[7].host_handle == 0);

    // Batch spawn skips already-attached slots and fails safely on invalid ones.
    assert(server::ext_host_spawn_all_sidecars(rt) == 0);
    assert(rt.sidecars[6].host_handle == live_h);

    // Stopping a single sidecar destroys its native bridge handle and is idempotent.
    assert(server::ext_host_stop_sidecar(rt, 6));
    assert(rt.sidecars[6].host_handle == -1 && !rt.sidecars[6].spawned && rt.sidecars[6].status == server::EXT_SIDECAR_STOPPED);
    assert(plugin::lw_ext_host_is_alive(live_h) == plugin::BRIDGE_ERR_INVALID_HANDLE);
    assert(!server::ext_host_stop_sidecar(rt, 6));

    // Batch stop cleans remaining host_handle >= 0 slot and is idempotent.
    assert(server::ext_host_stop_all_sidecars(rt) == 1);
    assert(rt.sidecars[7].host_handle == -1 && rt.sidecars_running == 0);
    assert(server::ext_host_stop_all_sidecars(rt) == 0);
    assert(server::ext_runtime_tick(rt, 1) == 0);

    // Shutdown destroys any still-attached sidecar bridge handle and is safe to repeat.
    let shut_h = plugin::lw_ext_host_create(plugin::PROVIDER_FABRIC);
    assert(shut_h > 0);
    var shut_desc = make_sidecar_desc("sc.shut", "python3", "", "", 0, plugin::PROVIDER_FABRIC);
    shut_desc.host_handle = shut_h;
    shut_desc.spawned = true;
    shut_desc.status = server::EXT_SIDECAR_RUNNING;
    rt.sidecars.push(shut_desc);
    rt.sidecars_running = 1;

    server::ext_runtime_shutdown(rt);
    assert(plugin::lw_ext_host_is_alive(shut_h) == plugin::BRIDGE_ERR_INVALID_HANDLE);
    assert(rt.sidecars.len == 0 && rt.sidecars_running == 0 && !rt.enabled && !rt.initialized);

    // Repeated shutdown calls are clean no-ops.
    server::ext_runtime_shutdown(rt);
    server::ext_runtime_shutdown(rt);
    assert(rt.sidecars.len == 0 && rt.sidecars_running == 0);
}

fn main() {
    print("=== M2 Extension Core Tests ===");
    test_manifest_validation_and_parsing();
    test_resolver_topo_cycle_and_missing_dep();
    test_lifecycle_capabilities_and_quarantine();
    test_scheduler_tasks_budget_and_cancel();
    test_registry_namespaced_conflicts_and_unregister();
    test_bridge_abi_v1_framing_and_ring();
    test_bridge_subprocess_fail_closed_and_lifecycle();
    test_sidecar_handle_init_and_guards();
    test_sidecar_spawn_failure_double_spawn_and_idempotent_shutdown();
    print("[PASS] test_extension_core");
}
