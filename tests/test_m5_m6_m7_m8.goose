// M5-M8 ecosystem & coexistence tests: Nukkit, PMMP, Bedrock hosts, Fabric/Quilt,
// Forge/NeoForge, Cross-Edition capability negotiation, and Coexistence arbiter (W4-09).
import std;
import lw from "../src";
import lw.plugin.types;
import lw.plugin.nukkit_compat;
import lw.plugin.pmmp_compat;
import lw.plugin.bedrock_hosts_compat;
import lw.plugin.fabric_quilt_compat;
import lw.plugin.forge_neoforge_compat;
import lw.plugin.cross_edition;
import lw.plugin.coexistence;

fn test_nukkit_compat() {
    let yml = "name: NukkitEconomy\nversion: 1.4.2\nmain: cn.nukkit.demo.EconomyPlugin\napi: [\"1.0.14\"]\nload: STARTUP\ndepend: [VaultNK, ScoreboardAPI]\n";
    var meta = plugin::NukkitPluginMeta {};
    assert(plugin::parse_nukkit_plugin_yml(yml, meta));
    assert(meta.name == "NukkitEconomy");
    assert(meta.version == "1.4.2");
    assert(meta.main_class == "cn.nukkit.demo.EconomyPlugin");
    assert(meta.api_version == "1.0.14");
    assert(meta.load_order == plugin::NUKKIT_LOAD_STARTUP);
    assert(meta.depend_count == 2 && meta.depends.len == 2);

    var bad = plugin::NukkitPluginMeta {};
    assert(!plugin::parse_nukkit_plugin_yml("version: 1.0.0\n", bad));

    var manifest = plugin::ExtensionManifest {};
    assert(plugin::nukkit_meta_to_manifest(meta, manifest));
    assert(manifest.provider == plugin::PROVIDER_NUKKIT);
    assert(manifest.id == "nukkiteconomy");
    assert(manifest.version == "1.4.2");
    assert(manifest.capabilities == plugin::NUKKIT_DEFAULT_CAPS);
    assert(manifest.dep_count == 2);

    // Bidirectional Nukkit <-> LivingWorld event mapping.
    assert(plugin::nukkit_event_name_to_kind("cn.nukkit.event.player.PlayerJoinEvent") == plugin::NUKKIT_EV_PLAYER_JOIN);
    assert(plugin::nukkit_event_name_to_kind("PlayerChatEvent") == plugin::NUKKIT_EV_CHAT);
    assert(plugin::nukkit_event_name_to_kind("BlockBreakEvent") == plugin::NUKKIT_EV_BLOCK_BREAK);
    assert(plugin::nukkit_event_name_to_kind("UnknownCustomEvent") == -1);
    assert(plugin::event_kind_to_nukkit_name(999) == "");

    for k in 17 {
        let ev_name = plugin::event_kind_to_nukkit_name(k as i32);
        assert(ev_name.len > 0);
        assert(plugin::nukkit_event_name_to_kind(ev_name) == (k as i32));
    }
}

fn test_pmmp_compat() {
    let yml = "name: PmmpFactions\nversion: 5.2.0\nmain: Acme\\Factions\\Main\napi: 5.15.0\nmcpe-protocol: 944\ndepend: [FormAPI, InvMenu]\n";
    var meta = plugin::PmmpPluginMeta {};
    assert(plugin::parse_pmmp_plugin_yml(yml, meta));
    assert(meta.name == "PmmpFactions");
    assert(meta.version == "5.2.0");
    assert(meta.api_version == "5.15.0");
    assert(meta.mcpe_protocol == 944);
    assert(meta.depend_count == 2);

    var manifest = plugin::ExtensionManifest {};
    assert(plugin::pmmp_meta_to_manifest(meta, manifest));
    assert(manifest.provider == plugin::PROVIDER_POCKETMINE);
    assert(manifest.id == "pmmpfactions");
    assert(manifest.capabilities == plugin::PMMP_DEFAULT_CAPS);
    assert(manifest.dep_count == 2);

    // PHAR stub validation.
    assert(plugin::is_valid_phar_stub("<?php Phar::mapPhar(); __HALT_COMPILER(); ?>"));
    assert(plugin::is_valid_phar_stub("<?php __halt_compiler(); ?>"));
    assert(!plugin::is_valid_phar_stub("not a phar archive"));
    assert(!plugin::is_valid_phar_stub(""));

    // Bidirectional PMMP <-> LivingWorld event mapping.
    assert(plugin::pmmp_event_name_to_kind("pocketmine\\event\\player\\PlayerJoinEvent") == plugin::PMMP_EV_PLAYER_JOIN);
    assert(plugin::pmmp_event_name_to_kind("PlayerChatEvent") == plugin::PMMP_EV_CHAT);
    assert(plugin::pmmp_event_name_to_kind("UnknownPmmpEvent") == -1);
    assert(plugin::event_kind_to_pmmp_name(999) == "");

    for k in 17 {
        let ev_name = plugin::event_kind_to_pmmp_name(k as i32);
        assert(ev_name.len > 0);
        assert(plugin::pmmp_event_name_to_kind(ev_name) == (k as i32));
    }
}

fn test_bedrock_hosts_compat() {
    // Endstone pyproject.toml
    let pyproj = "[project]\nname = \"endstone-greeter\"\nversion = \"0.5.1\"\n[project.entry-points.\"endstone\"]\ngreeter = \"endstone_greeter:GreeterPlugin\"\n[tool.endstone]\napi-version = \"0.5\"\n";
    var emeta = plugin::EndstonePluginMeta {};
    assert(plugin::parse_endstone_pyproject(pyproj, emeta));
    assert(emeta.name == "endstone-greeter");
    assert(emeta.version == "0.5.1");
    assert(emeta.api_version == "0.5");
    assert(emeta.is_python);

    var eman = plugin::ExtensionManifest {};
    assert(plugin::endstone_meta_to_manifest(emeta, eman));
    assert(eman.provider == plugin::PROVIDER_ENDSTONE);
    assert(eman.id == "endstone-greeter");

    // Dragonfly Go module
    var dfmeta = plugin::DragonflyModuleMeta {
        name:         "DfProtect",
        version:      "1.2.0",
        go_module:    "github.com/example/df-protect",
        handler_mask: plugin::DF_HANDLER_CHAT | plugin::DF_HANDLER_BLOCK_BREAK | plugin::DF_HANDLER_COMMAND,
    };
    var dfman = plugin::ExtensionManifest {};
    assert(plugin::dragonfly_meta_to_manifest(dfmeta, dfman));
    assert(dfman.provider == plugin::PROVIDER_DRAGONFLY);
    assert(dfman.id == "dfprotect");

    // LeviLamina: pure API accept vs BDS-hook reject
    let ll_pure = "{\"name\":\"PureChat\",\"version\":\"1.0.0\",\"entry\":\"purechat.js\",\"type\":\"lse-quickjs\"}";
    var ll_ok = plugin::LeviLaminaMeta {};
    assert(plugin::parse_levilamina_manifest(ll_pure, ll_ok));
    assert(!ll_ok.uses_bds_hooks);
    var reason: u8[..128] = "";
    assert(plugin::levilamina_check_feasibility(ll_ok, reason));
    var llman = plugin::ExtensionManifest {};
    assert(plugin::levilamina_meta_to_manifest(ll_ok, llman, reason));
    assert(llman.provider == plugin::PROVIDER_LEVILAMINA);

    let ll_hook = "{\"name\":\"BdsPatcher\",\"version\":\"1.0.0\",\"entry\":\"patch.dll\",\"type\":\"preload-native\"}";
    var ll_bad = plugin::LeviLaminaMeta {};
    assert(plugin::parse_levilamina_manifest(ll_hook, ll_bad));
    assert(!plugin::levilamina_check_feasibility(ll_bad, reason));
    assert(reason.len > 0);
    assert(!plugin::levilamina_meta_to_manifest(ll_bad, llman, reason));
}

fn test_fabric_quilt_compat() {
    // Tier 1: pure server-side Fabric mod without mixins
    let srv_json = "{\"schemaVersion\":1,\"id\":\"lw_server_utils\",\"version\":\"2.0.0\",\"name\":\"LW Server Utils\",\"environment\":\"server\",\"entrypoints\":{\"server\":[\"dev.lw.ServerInit\"]},\"depends\":{\"fabricloader\":\">=0.16.0\"}}";
    var smeta = plugin::FabricModMeta {};
    assert(plugin::parse_fabric_mod_json(srv_json, smeta));
    assert(smeta.id == "lw_server_utils");
    assert(smeta.env_mode == plugin::FABRIC_ENV_SERVER);
    assert(!smeta.has_mixins);
    assert(plugin::fabric_classify_compat_tier(smeta) == plugin::FABRIC_TIER_SERVER_API);

    var sman = plugin::ExtensionManifest {};
    assert(plugin::fabric_meta_to_manifest(smeta, sman));
    assert(sman.provider == plugin::PROVIDER_FABRIC);
    assert(sman.id == "lw_server_utils");

    // Tier 0: client-only mod rejected
    let cli_json = "{\"schemaVersion\":1,\"id\":\"hud_tweaks\",\"version\":\"1.0.0\",\"environment\":\"client\"}";
    var cmeta = plugin::FabricModMeta {};
    assert(plugin::parse_fabric_mod_json(cli_json, cmeta));
    assert(cmeta.env_mode == plugin::FABRIC_ENV_CLIENT);
    assert(plugin::fabric_classify_compat_tier(cmeta) == plugin::FABRIC_TIER_UNSUPPORTED);
    assert(!plugin::fabric_meta_to_manifest(cmeta, sman));

    // Tier 0: mixin-dependent mod rejected
    let mix_json = "{\"schemaVersion\":1,\"id\":\"core_mixin\",\"version\":\"1.0.0\",\"environment\":\"server\",\"mixins\":[\"core.mixins.json\"]}";
    var mmeta = plugin::FabricModMeta {};
    assert(plugin::parse_fabric_mod_json(mix_json, mmeta));
    assert(mmeta.has_mixins);
    assert(plugin::fabric_classify_compat_tier(mmeta) == plugin::FABRIC_TIER_UNSUPPORTED);
    assert(!plugin::fabric_meta_to_manifest(mmeta, sman));
}

fn test_forge_neoforge_compat() {
    let forge_toml = "modLoader=\"javafml\"\n[[mods]]\nmodId=\"forge_claims\"\nversion=\"1.8.0\"\ndisplayName=\"Forge Claims\"\nside=\"SERVER\"\n[[dependencies.forge_claims]]\nmodId=\"forge\"\n";
    var fmeta = plugin::ForgeModMeta {};
    assert(plugin::parse_mods_toml(forge_toml, false, fmeta));
    assert(!fmeta.is_neoforge);
    assert(fmeta.mod_id == "forge_claims");
    assert(fmeta.version == "1.8.0");
    assert(fmeta.side == plugin::FORGE_SIDE_SERVER);
    assert(plugin::forge_classify_compat_tier(fmeta) == plugin::FORGE_TIER_SUPPORTED);

    var fman = plugin::ExtensionManifest {};
    assert(plugin::forge_meta_to_manifest(fmeta, fman));
    assert(fman.provider == plugin::PROVIDER_FORGE);
    assert(fman.id == "forge_claims");

    let neo_toml = "modLoader=\"javafml\"\n[[mods]]\nmodId=\"neo_economy\"\nversion=\"2.1.0\"\ndisplayName=\"Neo Economy\"\n[[dependencies.neo_economy]]\nmodId=\"neoforge\"\n";
    var nmeta = plugin::ForgeModMeta {};
    assert(plugin::parse_mods_toml(neo_toml, true, nmeta));
    assert(nmeta.is_neoforge);
    assert(nmeta.mod_id == "neo_economy");
    assert(plugin::forge_classify_compat_tier(nmeta) == plugin::FORGE_TIER_SUPPORTED);
    assert(plugin::forge_meta_to_manifest(nmeta, fman));
    assert(fman.id == "neo_economy");

    let client_toml = "modLoader=\"javafml\"\n[[mods]]\nmodId=\"client_shader\"\nversion=\"1.0.0\"\nclientSideOnly=true\n";
    var cmeta = plugin::ForgeModMeta {};
    assert(plugin::parse_mods_toml(client_toml, true, cmeta));
    assert(cmeta.side == plugin::FORGE_SIDE_CLIENT);
    assert(plugin::forge_classify_compat_tier(cmeta) == plugin::FORGE_TIER_UNSUPPORTED);
}

fn test_cross_edition() {
    let java_plain = plugin::negotiate_client_caps(plugin::EDITION_JAVA_26_3, false, false);
    assert(plugin::client_has_cap(java_plain, plugin::CLIENT_CAP_CUSTOM_CHANNELS));
    assert(plugin::client_has_cap(java_plain, plugin::CLIENT_CAP_OFFHAND_FULL));
    assert(!plugin::client_has_cap(java_plain, plugin::CLIENT_CAP_CUSTOM_FORMS));
    assert(!plugin::client_has_cap(java_plain, plugin::CLIENT_CAP_CUSTOM_ITEMS));

    let java_rp = plugin::negotiate_client_caps(plugin::EDITION_JAVA_26_3, true, true);
    assert(plugin::client_has_cap(java_rp, plugin::CLIENT_CAP_RESOURCE_PACK));
    assert(plugin::client_has_cap(java_rp, plugin::CLIENT_CAP_CUSTOM_ITEMS));
    assert(plugin::client_has_cap(java_rp, plugin::CLIENT_CAP_CUSTOM_BLOCKS));

    let bed_plain = plugin::negotiate_client_caps(plugin::EDITION_BEDROCK_26_66, false, false);
    assert(plugin::client_has_cap(bed_plain, plugin::CLIENT_CAP_CUSTOM_FORMS));
    assert(!plugin::client_has_cap(bed_plain, plugin::CLIENT_CAP_OFFHAND_FULL));

    let bed_full = plugin::negotiate_client_caps(plugin::EDITION_BEDROCK_26_66, true, true);
    assert(plugin::client_has_cap(bed_full, plugin::CLIENT_CAP_CUSTOM_BLOCKS));
    assert(plugin::client_has_cap(bed_full, plugin::CLIENT_CAP_CUSTOM_ITEMS));
    assert(plugin::client_has_cap(bed_full, plugin::CLIENT_CAP_CUSTOM_CHANNELS));

    var tr = plugin::CrossEditionTranslator {};
    let idx = plugin::register_cross_mapping(tr, 0, "demo", "ruby_ore", 120, 4201, 512, true);
    assert(idx >= 0);
    assert(plugin::active_cross_mapping_count(tr) == 1);

    var j_state: u16 = 0;
    var j_cmd:   i32 = 0;
    assert(plugin::resolve_java_fallback(tr, 0, "demo", "ruby_ore", j_state, j_cmd));
    assert(j_state == 120 && j_cmd == 4201);

    var b_id: u16 = 0;
    assert(plugin::resolve_bedrock_fallback(tr, 0, "demo", "ruby_ore", b_id));
    assert(b_id == 512);
    assert(!plugin::resolve_bedrock_fallback(tr, 0, "demo", "missing", b_id));

    assert(plugin::can_client_render_mapping(tr.mappings[idx], java_rp));
    assert(!plugin::can_client_render_mapping(tr.mappings[idx], java_plain));
    assert(plugin::unregister_cross_mapping(tr, 0, "demo", "ruby_ore"));
    assert(plugin::active_cross_mapping_count(tr) == 0);
}

fn test_coexistence() {
    var arb = plugin::CoexistenceArbiter {};
    // Subscribe across multiple providers & priorities out of order.
    assert(plugin::subscribe_event(arb, 30, plugin::PROVIDER_BUKKIT, 4, plugin::PRIO_HIGH, false));
    assert(plugin::subscribe_event(arb, 10, plugin::PROVIDER_NATIVE, 4, plugin::PRIO_LOWEST, false));
    assert(plugin::subscribe_event(arb, 25, plugin::PROVIDER_NUKKIT, 4, plugin::PRIO_NORMAL, false));
    assert(plugin::subscribe_event(arb, 20, plugin::PROVIDER_POCKETMINE, 4, plugin::PRIO_NORMAL, true));
    assert(plugin::subscribe_event(arb, 40, plugin::PROVIDER_FABRIC, 4, plugin::PRIO_MONITOR, true));

    var owners: u16[..64] = [];
    var provs:  u8[..64]  = [];
    let n = plugin::plan_event_dispatch(arb, 4, owners, provs);
    assert(n == 5);
    assert(owners[0] == 10 && provs[0] == plugin::PROVIDER_NATIVE);
    assert(owners[1] == 20 && provs[1] == plugin::PROVIDER_POCKETMINE);
    assert(owners[2] == 25 && provs[2] == plugin::PROVIDER_NUKKIT);
    assert(owners[3] == 30 && provs[3] == plugin::PROVIDER_BUKKIT);
    assert(owners[4] == 40 && provs[4] == plugin::PROVIDER_FABRIC);

    assert(plugin::unsubscribe_owner(arb, 25) == 1);
    assert(plugin::plan_event_dispatch(arb, 4, owners, provs) == 4);

    // Command collision detection & namespaced fallback resolution.
    assert(plugin::register_cmd_route(arb, 10, plugin::PROVIDER_BUKKIT, "home") == plugin::CMD_ROUTE_OK_PRIMARY);
    assert(plugin::register_cmd_route(arb, 20, plugin::PROVIDER_NUKKIT, "home") == plugin::CMD_ROUTE_OK_FALLBACK);
    assert(arb.collision_count == 1);
    assert(plugin::register_cmd_route(arb, 10, plugin::PROVIDER_BUKKIT, "home") == plugin::CMD_ROUTE_ERR_DUPLICATE);

    var out_owner: u16 = 0;
    var out_prov:  u8  = 0;
    assert(plugin::resolve_cmd_route(arb, "home", out_owner, out_prov));
    assert(out_owner == 10 && out_prov == plugin::PROVIDER_BUKKIT);
    assert(plugin::resolve_cmd_route(arb, "nukkit:home", out_owner, out_prov));
    assert(out_owner == 20 && out_prov == plugin::PROVIDER_NUKKIT);
}

fn main() {
    print("=== M5-M8 Ecosystem & Coexistence Tests ===");
    test_nukkit_compat();
    test_pmmp_compat();
    test_bedrock_hosts_compat();
    test_fabric_quilt_compat();
    test_forge_neoforge_compat();
    test_cross_edition();
    test_coexistence();
    print("[PASS] test_m5_m6_m7_m8");
}
