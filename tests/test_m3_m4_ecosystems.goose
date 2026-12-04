// M3+M4 ecosystem tests: security, datapack_loader, bedrock_addon, bukkit_compat (W3-09).
import std;
import lw from "../src";
import lw.plugin.types;
import lw.plugin.registry;
import lw.plugin.security;
import lw.plugin.datapack_loader;
import lw.plugin.bedrock_addon;
import lw.plugin.bukkit_compat;

fn test_security_policy_and_guards() {
    var pol = plugin::default_security_policy();
    assert(!pol.allow_network);
    assert(!pol.allow_native_ffi);
    assert(!pol.require_signed);
    assert(pol.max_actions_per_tick == plugin::SEC_DEFAULT_MAX_ACTIONS_PER_TICK);
    assert(pol.default_caps == plugin::SEC_DEFAULT_CAPS);

    let granted = pol.default_caps | plugin::SEC_CAP_NETWORK;
    assert(plugin::policy_allows_cap(pol, granted, 0));
    assert(plugin::policy_allows_cap(pol, granted, plugin::SEC_CAP_COMMANDS | plugin::SEC_CAP_EVENTS));
    assert(!plugin::policy_allows_cap(pol, granted, plugin::SEC_CAP_FILESYSTEM));
    assert(!plugin::policy_allows_cap(pol, granted, plugin::SEC_CAP_NETWORK));
    assert(!plugin::policy_allows_cap(pol, plugin::SEC_CAP_ALL_MASK, 4096));

    var audit = plugin::SecurityAudit {};
    assert(!plugin::policy_check_cap_audited(pol, granted, plugin::SEC_CAP_NETWORK, audit));
    assert(audit.denied_caps == 1);

    pol.allow_network = true;
    assert(plugin::policy_allows_cap(pol, granted, plugin::SEC_CAP_NETWORK));

    // Path traversal & absolute/Windows path rejections.
    assert(plugin::is_safe_rel_path("data/demo/function/init.mcfunction"));
    assert(plugin::is_safe_rel_path("config.yml"));
    assert(!plugin::is_safe_rel_path(""));
    assert(!plugin::is_safe_rel_path("../etc/passwd"));
    assert(!plugin::is_safe_rel_path("data/../../etc/passwd"));
    assert(!plugin::is_safe_rel_path("/abs"));
    assert(!plugin::is_safe_rel_path("C:\\win"));
    assert(!plugin::is_safe_rel_path("sub\\file.txt"));
    assert(!plugin::check_safe_rel_path_audited("../etc/passwd", audit));
    assert(audit.denied_paths == 1);

    // SHA-256 hex validation.
    let valid_sha = "0123456789abcdefABCDEF0123456789abcdef0123456789abcdef0123456789";
    assert(plugin::is_valid_sha256_hex(valid_sha));
    assert(!plugin::is_valid_sha256_hex("0123456789abcdef"));
    assert(!plugin::is_valid_sha256_hex("0123456789abcdefABCDEF0123456789abcdef0123456789abcdef012345678g"));
    assert(!plugin::is_valid_sha256_hex("0123456789abcdefABCDEF0123456789abcdef0123456789abcdef01234567890"));

    // Per-tick action budget guard.
    assert(plugin::check_tick_action_budget(pol, 0));
    assert(plugin::check_tick_action_budget(pol, pol.max_actions_per_tick - 1));
    assert(!plugin::check_tick_action_budget(pol, pol.max_actions_per_tick));
    assert(!plugin::check_tick_action_budget_audited(pol, pol.max_actions_per_tick, audit));
    assert(audit.budget_throttled == 1);

    plugin::reset_security_audit(audit);
    assert(audit.denied_caps == 0 && audit.denied_paths == 0 && audit.budget_throttled == 0);
}

fn test_datapack_loader() {
    let mcmeta = "{\"pack\":{\"pack_format\":121,\"supported_formats\":{\"min_inclusive\":110,\"max_inclusive\":121},\"description\":\"Java 26.3 Demo Pack\"}}";
    var meta = plugin::DataPackMeta {};
    assert(plugin::parse_pack_mcmeta(mcmeta, meta));
    assert(meta.valid);
    assert(meta.pack_format == plugin::DATAPACK_FORMAT_26_3);
    assert(meta.min_format == 110 && meta.max_format == 121);
    assert(meta.description == "Java 26.3 Demo Pack");

    var bad_meta = plugin::DataPackMeta {};
    assert(!plugin::parse_pack_mcmeta("{\"other\":{}}", bad_meta));
    assert(!bad_meta.valid);

    let mcfunc = "# startup function\n\n   \n  say hello world\n# inline comment line\ngive @a minecraft:apple 1\n  \ntime set day\n";
    var script = plugin::McFunctionScript {};
    let count = plugin::parse_mcfunction(mcfunc, script);
    assert(count == 3 && script.line_count == 3 && !script.truncated);
    assert(script.lines[0].text == "say hello world");
    assert(script.lines[1].text == "give @a minecraft:apple 1");
    assert(script.lines[2].text == "time set day");

    var reg = plugin::ContentRegistry {};
    assert(plugin::register_datapack_entry(reg, 1, "data/demo/recipe/emerald_sword.json") >= 0);
    assert(plugin::register_datapack_entry(reg, 1, "data/demo/loot_table/chests/bonus.json") >= 0);
    assert(plugin::register_datapack_entry(reg, 1, "data/demo/function/init.mcfunction") >= 0);
    assert(plugin::find_content(reg, plugin::CONTENT_RECIPE, "demo", "emerald_sword") >= 0);
    assert(plugin::find_content(reg, plugin::CONTENT_LOOT_TABLE, "demo", "chests/bonus") >= 0);
    assert(plugin::find_content(reg, plugin::CONTENT_COMMAND, "demo", "init") >= 0);
    assert(plugin::active_content_count(reg) == 3);

    // Reject traversal, bad prefix, and unsupported categories.
    assert(plugin::register_datapack_entry(reg, 1, "data/demo/../evil.json") == plugin::REG_ERR_INVALID_ARG);
    assert(plugin::register_datapack_entry(reg, 1, "assets/demo/recipe/a.json") == plugin::REG_ERR_INVALID_ARG);
    assert(plugin::register_datapack_entry(reg, 1, "data/demo/unknown/a.json") == plugin::REG_ERR_INVALID_ARG);
}

fn test_bedrock_addon() {
    let bp_json = "{\"format_version\":2,\"header\":{\"name\":\"Demo BP\",\"uuid\":\"11111111-2222-3333-4444-555555555555\",\"version\":[1,2,3]},\"modules\":[{\"type\":\"data\",\"uuid\":\"aaaa1111-2222-3333-4444-555555555555\",\"version\":[1,2,3]},{\"type\":\"script\",\"language\":\"javascript\",\"entry\":\"scripts/main.js\",\"uuid\":\"bbbb1111-2222-3333-4444-555555555555\",\"version\":[1,2,3]}],\"dependencies\":[{\"uuid\":\"99999999-8888-7777-6666-555555555555\",\"version\":[1,0,0]}]}";
    let rp_json = "{\"format_version\":2,\"header\":{\"name\":\"Demo RP\",\"uuid\":\"99999999-8888-7777-6666-555555555555\",\"version\":[1,0,0]},\"modules\":[{\"type\":\"resources\",\"uuid\":\"cccc1111-2222-3333-4444-555555555555\",\"version\":[1,0,0]}]}";

    var bp = plugin::BedrockAddonManifest {};
    var rp = plugin::BedrockAddonManifest {};
    assert(plugin::parse_bedrock_manifest_json(bp_json, bp));
    assert(bp.valid && bp.format_version == 2);
    assert(bp.name == "Demo BP");
    assert(bp.uuid == "11111111-2222-3333-4444-555555555555");
    assert(bp.version_major == 1 && bp.version_minor == 2 && bp.version_patch == 3);
    assert(bp.has_data_module && bp.has_script_module && !bp.has_resources_module);
    assert(bp.script_entry == "scripts/main.js");
    assert(bp.has_dep && bp.dep_uuid == "99999999-8888-7777-6666-555555555555");

    assert(plugin::parse_bedrock_manifest_json(rp_json, rp));
    assert(rp.valid && rp.has_resources_module && !rp.has_data_module);

    assert(plugin::validate_bedrock_addon_pair(bp, rp));
    assert(!plugin::validate_bedrock_addon_pair(bp, bp));

    let unlinked_rp_json = "{\"format_version\":2,\"header\":{\"name\":\"Other RP\",\"uuid\":\"00000000-0000-0000-0000-000000000000\",\"version\":[1,0,0]},\"modules\":[{\"type\":\"resources\",\"uuid\":\"dddd1111-2222-3333-4444-555555555555\",\"version\":[1,0,0]}]}";
    var unlinked_rp = plugin::BedrockAddonManifest {};
    assert(plugin::parse_bedrock_manifest_json(unlinked_rp_json, unlinked_rp));
    assert(!plugin::validate_bedrock_addon_pair(bp, unlinked_rp));

    var bad_addon = plugin::BedrockAddonManifest {};
    assert(!plugin::parse_bedrock_manifest_json("{\"format_version\":2}", bad_addon));

    var reg = plugin::ContentRegistry {};
    assert(plugin::register_bedrock_addon_content(reg, 2, plugin::CONTENT_BLOCK, "demo:ruby_block") >= 0);
    assert(plugin::register_bedrock_addon_content(reg, 2, plugin::CONTENT_ITEM, "demo:ruby_gem") >= 0);
    assert(plugin::find_content(reg, plugin::CONTENT_BLOCK, "demo", "ruby_block") >= 0);
    assert(plugin::find_content(reg, plugin::CONTENT_ITEM, "demo", "ruby_gem") >= 0);
    assert(plugin::register_bedrock_addon_content(reg, 2, plugin::CONTENT_BLOCK, "no_colon") == plugin::REG_ERR_INVALID_ARG);
    assert(plugin::register_bedrock_addon_content(reg, 2, plugin::CONTENT_BLOCK, "a:b:c") == plugin::REG_ERR_INVALID_ARG);
    assert(plugin::register_bedrock_addon_content(reg, 2, plugin::CONTENT_BLOCK, "minecraft:stone") == plugin::REG_ERR_RESERVED_NAMESPACE);
}

fn test_bukkit_compat() {
    let bukkit_yml = "# Bukkit plugin\nname: DemoEconomy\nversion: 2.1.0\nmain: com.example.DemoEconomy\napi-version: \"1.21\"\ndepend: [Vault, ProtocolLib]\n";
    var bmeta = plugin::BukkitPluginMeta {};
    assert(plugin::parse_bukkit_plugin_yml(bukkit_yml, false, bmeta));
    assert(bmeta.name == "DemoEconomy");
    assert(bmeta.version == "2.1.0");
    assert(bmeta.main_class == "com.example.DemoEconomy");
    assert(bmeta.api_version == "1.21");
    assert(!bmeta.is_paper_plugin && !bmeta.folia_supported);
    assert(bmeta.depend_count == 2);
    assert(bmeta.depends[0] == "Vault" && bmeta.depends[1] == "ProtocolLib");

    let paper_yml = "name: PaperRegions\nversion: 3.0.0\nmain: io.example.PaperRegions\napi-version: 1.21.4\nfolia-supported: true\n";
    var pmeta = plugin::BukkitPluginMeta {};
    assert(plugin::parse_bukkit_plugin_yml(paper_yml, true, pmeta));
    assert(pmeta.is_paper_plugin && pmeta.folia_supported);
    assert(pmeta.name == "PaperRegions");

    var manifest = plugin::ExtensionManifest {};
    assert(plugin::bukkit_meta_to_manifest(bmeta, manifest));
    assert(manifest.provider == plugin::PROVIDER_BUKKIT);
    assert(manifest.id == "demoeconomy");
    assert(manifest.name == "DemoEconomy");
    assert(manifest.version == "2.1.0");
    assert(manifest.api_version == "1.21");
    assert(manifest.capabilities == plugin::BUKKIT_DEFAULT_CAPS);
    assert(manifest.dep_count == 2 && manifest.deps.len == 2);
    assert(manifest.deps[0].id == "vault" && !manifest.deps[0].optional);
    assert(manifest.deps[1].id == "protocollib" && !manifest.deps[1].optional);

    // Bidirectional Bukkit <-> LivingWorld event name mapping.
    assert(plugin::bukkit_event_name_to_kind("org.bukkit.event.player.PlayerJoinEvent") == plugin::BUKKIT_EV_PLAYER_JOIN);
    assert(plugin::bukkit_event_name_to_kind("AsyncChatEvent") == plugin::BUKKIT_EV_CHAT);
    assert(plugin::bukkit_event_name_to_kind("BlockBreakEvent") == plugin::BUKKIT_EV_BLOCK_BREAK);
    assert(plugin::bukkit_event_name_to_kind("EntityDamageByEntityEvent") == plugin::BUKKIT_EV_PLAYER_ATTACK);
    assert(plugin::bukkit_event_name_to_kind("UnknownCustomEvent") == -1);

    assert(plugin::event_kind_to_bukkit_name(plugin::BUKKIT_EV_PLAYER_JOIN) == "PlayerJoinEvent");
    assert(plugin::event_kind_to_bukkit_name(plugin::BUKKIT_EV_CHAT) == "AsyncPlayerChatEvent");
    assert(plugin::event_kind_to_bukkit_name(plugin::BUKKIT_EV_BLOCK_BREAK) == "BlockBreakEvent");
    assert(plugin::event_kind_to_bukkit_name(999) == "");

    // Round-trip invariant for all 17 mapped event kinds.
    for k in 17 {
        let ev_name = plugin::event_kind_to_bukkit_name(k as i32);
        assert(ev_name.len > 0);
        assert(plugin::bukkit_event_name_to_kind(ev_name) == (k as i32));
    }
}

fn main() {
    print("=== M3+M4 Ecosystem Tests ===");
    test_security_policy_and_guards();
    test_datapack_loader();
    test_bedrock_addon();
    test_bukkit_compat();
    print("[PASS] test_m3_m4_ecosystems");
}
