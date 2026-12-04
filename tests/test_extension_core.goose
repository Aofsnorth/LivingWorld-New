// M2 extension core tests: manifest, resolver, lifecycle, scheduler, registry (W2-09).
import std;
import lw from "../src";
import lw.plugin.types;
import lw.plugin.manifest;
import lw.plugin.resolver;
import lw.plugin.lifecycle;
import lw.plugin.scheduler;
import lw.plugin.registry;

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

fn main() {
    print("=== M2 Extension Core Tests ===");
    test_manifest_validation_and_parsing();
    test_resolver_topo_cycle_and_missing_dep();
    test_lifecycle_capabilities_and_quarantine();
    test_scheduler_tasks_budget_and_cancel();
    test_registry_namespaced_conflicts_and_unregister();
    print("[PASS] test_extension_core");
}
