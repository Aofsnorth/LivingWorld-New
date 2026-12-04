// M7+M8 Cross-Edition Coexistence E2E Test (Wave 11):
// Simulates 5 ecosystems coexisting in Crossplay mode (Native Goose, Java Data Pack,
// Bukkit/Paper, Bedrock Add-on/Script, Fabric/Mod) verifying deterministic priority,
// cross-edition routing, pack translation, per-extension KV isolation, and telemetry budgets.
import std;
import lw from "../src";
import lw.plugin.types;
import lw.plugin.coexistence;
import lw.plugin.cross_edition;
import lw.plugin.pack_translator;
import lw.plugin.datapack_loader;
import lw.plugin.datapack_runtime;
import lw.plugin.bridge;
import lw.plugin.bedrock_script_runtime;
import lw.plugin.persistence;
import lw.plugin.telemetry;

fn bytes_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn check(cond: bool, label: const u8[:], failures: i32&) {
    if !cond {
        print("FAIL:");
        print(label);
        failures = failures + 1;
    }
}

fn test_coexistence_priority_and_commands(failures: i32&) {
    var arb = plugin::CoexistenceArbiter {};

    // 5 coexisting ecosystems subscribing to event_kind=1 in scrambled order
    check(plugin::subscribe_event(arb, 0, plugin::PROVIDER_NATIVE, 1, plugin::PRIO_HIGHEST, false), "sub native", failures);
    check(plugin::subscribe_event(arb, 1, plugin::PROVIDER_JAVA_DATAPACK, 1, plugin::PRIO_LOW, false), "sub datapack", failures);
    check(plugin::subscribe_event(arb, 2, plugin::PROVIDER_BUKKIT, 1, plugin::PRIO_HIGH, false), "sub bukkit", failures);
    check(plugin::subscribe_event(arb, 3, plugin::PROVIDER_BEDROCK_ADDON, 1, plugin::PRIO_NORMAL, false), "sub bedrock", failures);
    check(plugin::subscribe_event(arb, 4, plugin::PROVIDER_FABRIC, 1, plugin::PRIO_LOWEST, false), "sub fabric", failures);

    var owners:    u16[..64] = [];
    var providers: u8[..64]  = [];
    let count = plugin::plan_event_dispatch(arb, 1, owners, providers);
    check(count == 5, "plan_event_dispatch count == 5", failures);
    check(owners[0] == 4 && providers[0] == plugin::PROVIDER_FABRIC, "order[0] fabric LOWEST", failures);
    check(owners[1] == 1 && providers[1] == plugin::PROVIDER_JAVA_DATAPACK, "order[1] datapack LOW", failures);
    check(owners[2] == 3 && providers[2] == plugin::PROVIDER_BEDROCK_ADDON, "order[2] bedrock NORMAL", failures);
    check(owners[3] == 2 && providers[3] == plugin::PROVIDER_BUKKIT, "order[3] bukkit HIGH", failures);
    check(owners[4] == 0 && providers[4] == plugin::PROVIDER_NATIVE, "order[4] native HIGHEST", failures);

    // Command arbitration with primary + namespaced fallback
    check(plugin::register_cmd_route(arb, 2, plugin::PROVIDER_BUKKIT, "spawn") == plugin::CMD_ROUTE_OK_PRIMARY, "cmd primary bukkit", failures);
    check(plugin::register_cmd_route(arb, 0, plugin::PROVIDER_NATIVE, "spawn") == plugin::CMD_ROUTE_OK_FALLBACK, "cmd fallback native", failures);
    check(plugin::register_cmd_route(arb, 4, plugin::PROVIDER_FABRIC, "warp") == plugin::CMD_ROUTE_OK_PRIMARY, "cmd primary fabric", failures);

    var out_owner: u16 = 99;
    var out_prov:  u8  = 255;
    check(plugin::resolve_cmd_route(arb, "spawn", out_owner, out_prov) && out_owner == 2 && out_prov == plugin::PROVIDER_BUKKIT, "resolve bare spawn", failures);
    check(plugin::resolve_cmd_route(arb, "native:spawn", out_owner, out_prov) && out_owner == 0 && out_prov == plugin::PROVIDER_NATIVE, "resolve native:spawn", failures);
    check(plugin::resolve_cmd_route(arb, "warp", out_owner, out_prov) && out_owner == 4 && out_prov == plugin::PROVIDER_FABRIC, "resolve warp", failures);
}

fn test_cross_edition_and_pack_translation(failures: i32&) {
    let java_caps = plugin::negotiate_client_caps(plugin::EDITION_JAVA_26_3, true, false);
    let bedrock_caps = plugin::negotiate_client_caps(plugin::EDITION_BEDROCK_26_66, true, true);
    check(plugin::client_has_cap(java_caps, plugin::CLIENT_CAP_RESOURCE_PACK), "java rp cap", failures);
    check(plugin::client_has_cap(bedrock_caps, plugin::CLIENT_CAP_RESOURCE_PACK), "bedrock rp cap", failures);

    var tr = plugin::CrossEditionTranslator {};
    let mid = plugin::register_cross_mapping(tr, 1, "rpg", "ruby_blade", 701, 1042, 512, true);
    check(mid >= 0, "register cross mapping", failures);

    var j_state: u16 = 0;
    var j_cmd:   i32 = 0;
    var b_id:    u16 = 0;
    check(plugin::resolve_java_fallback(tr, 1, "rpg", "ruby_blade", j_state, j_cmd) && j_state == 701 && j_cmd == 1042, "java fallback", failures);
    check(plugin::resolve_bedrock_fallback(tr, 1, "rpg", "ruby_blade", b_id) && b_id == 512, "bedrock fallback", failures);

    var tex_out:  u8[..128] = "";
    var snd_out:  u8[..64]  = "";
    var lang_out: u8[..64]  = "";
    check(plugin::normalize_java_to_bedrock_texture("assets/rpg/textures/item/ruby_blade.png", tex_out) && tex_out.len > 0, "tex translate", failures);
    check(plugin::map_java_sound_to_bedrock("rpg", "sword.slash", snd_out) && snd_out.len > 0, "sound translate", failures);
    check(plugin::translate_java_lang_key_to_bedrock("item.rpg.ruby_blade", lang_out) && lang_out.len > 0, "lang translate", failures);

    var plan = plugin::PackTranslationPlan {};
    let idx = plugin::register_pack_model(plan, "rpg", "ruby_blade", "minecraft:diamond_sword", 1042, "rpg:item/ruby_blade", "attachable.rpg.ruby_blade");
    check(idx >= 0 && plugin::find_pack_model_by_cmd(plan, "minecraft:diamond_sword", 1042) == idx, "pack model lookup", failures);
}

fn test_datapack_and_bedrock_runtimes(failures: i32&) {
    var dp_rt = plugin::DatapackRuntime {};
    plugin::datapack_runtime_reset(dp_rt);
    var script = plugin::McFunctionScript {};
    let parsed = plugin::parse_mcfunction("say hello\nsay crossplay\n", script);
    check(parsed == 2, "mcfunction parsed 2 lines", failures);
    check(plugin::datapack_register_function(dp_rt, "rpg:init", script), "dp register fn", failures);
    check(plugin::datapack_add_tag_entry(dp_rt, plugin::DP_TAG_LOAD, "rpg:init"), "dp load tag", failures);
    let queued = plugin::datapack_run_load_tag(dp_rt);
    check(queued == 2 && plugin::datapack_pending_commands(dp_rt) == 2, "dp queued 2 cmds", failures);
    var item = plugin::DatapackExecItem {};
    check(plugin::datapack_pop_exec_command(dp_rt, item) && bytes_eq(item.command, "say hello"), "dp pop cmd 1", failures);
    check(plugin::datapack_pop_exec_command(dp_rt, item) && bytes_eq(item.command, "say crossplay"), "dp pop cmd 2", failures);

    let host_handle = plugin::lw_ext_host_create(plugin::PROVIDER_BEDROCK_ADDON);
    check(host_handle > 0, "bsr host create", failures);
    var bsr = plugin::BedrockScriptRuntime { subs: [], intervals: [] };
    check(plugin::bsr_runtime_init(bsr, host_handle, plugin::CAP_ALL_MASK), "bsr init", failures);
    let sub_id = plugin::bsr_subscribe_event(bsr, plugin::BSR_PHASE_AFTER, plugin::BSR_EVT_PLAYER_JOIN);
    check(sub_id > 0, "bsr subscribe", failures);
    check(plugin::bsr_dispatch_event(bsr, plugin::BSR_PHASE_AFTER, plugin::BSR_EVT_PLAYER_JOIN, "Alex") == 1, "bsr dispatch", failures);
    let task_id = plugin::bsr_run_interval(bsr, 5, 10);
    check(task_id > 0 && plugin::bsr_tick_intervals(bsr, 15) == 1, "bsr interval tick", failures);
    let _ = plugin::lw_ext_host_destroy(host_handle);
}

fn test_kv_isolation_and_telemetry(failures: i32&) {
    var kv = plugin::ExtKvStore {};
    plugin::kv_store_init(kv, 1);

    check(plugin::kv_put(kv, "native_core", "mode", "native_v1"), "kv put native", failures);
    check(plugin::kv_put(kv, "datapack_rpg", "mode", "dp_v1"), "kv put datapack", failures);
    check(plugin::kv_put(kv, "bukkit_econ", "mode", "bukkit_v1"), "kv put bukkit", failures);
    check(plugin::kv_put(kv, "bedrock_pack", "mode", "bedrock_v1"), "kv put bedrock", failures);
    check(plugin::kv_put(kv, "fabric_rpg", "mode", "fabric_v1"), "kv put fabric", failures);

    var val: u8[..128] = "";
    check(plugin::kv_get(kv, "native_core", "mode", val) && bytes_eq(val, "native_v1"), "kv get native", failures);
    check(plugin::kv_get(kv, "fabric_rpg", "mode", val) && bytes_eq(val, "fabric_v1"), "kv get fabric", failures);
    check(plugin::kv_delete_namespace(kv, "bukkit_econ") == 1, "kv delete bukkit ns", failures);
    check(!plugin::kv_get(kv, "bukkit_econ", "mode", val), "kv bukkit deleted", failures);
    check(plugin::kv_get(kv, "bedrock_pack", "mode", val) && bytes_eq(val, "bedrock_v1"), "kv bedrock intact", failures);

    var encoded: u8[..32768] = "";
    let nbytes = plugin::kv_encode_binary(kv, encoded);
    var decoded = plugin::ExtKvStore {};
    check(nbytes > 0 && plugin::kv_decode_binary(encoded, decoded), "kv round-trip", failures);
    check(plugin::kv_get(decoded, "datapack_rpg", "mode", val) && bytes_eq(val, "dp_v1"), "kv decoded datapack", failures);

    var tel = plugin::ExtensionTelemetryStore {};
    let _ = plugin::telemetry_record_tick(tel, "native_core", 350);
    let _ = plugin::telemetry_record_tick(tel, "datapack_rpg", 420);
    let _ = plugin::telemetry_record_tick(tel, "bedrock_pack", 500);
    let _ = plugin::telemetry_record_tick(tel, "fabric_rpg", 610);
    let _ = plugin::telemetry_record_tick(tel, "bukkit_econ", 2800);
    let _ = plugin::telemetry_record_tick(tel, "bukkit_econ", 3100);
    let _ = plugin::telemetry_record_tick(tel, "bukkit_econ", 2950);
    check(plugin::telemetry_record_ipc(tel, "bukkit_econ", true), "tel ipc drop", failures);
    check(plugin::telemetry_record_cb_trip(tel, "bukkit_econ", true), "tel cb trip", failures);
    check(plugin::telemetry_count_offenders(tel) == 1, "tel 1 offender", failures);
    check(tel.total_ipc_drops == 1 && tel.total_cb_trips == 1, "tel counters", failures);

    var summary: u8[..1024] = "";
    check(plugin::telemetry_format_summary(tel, summary) && summary.len > 0, "tel format summary", failures);
}

fn main() {
    var failures: i32 = 0;
    test_coexistence_priority_and_commands(failures);
    test_cross_edition_and_pack_translation(failures);
    test_datapack_and_bedrock_runtimes(failures);
    test_kv_isolation_and_telemetry(failures);

    assert(failures == 0);
    print("[PASS] test_cross_edition_coexistence_e2e (5 ecosystems, priority, routing, pack, KV, telemetry)");
}
