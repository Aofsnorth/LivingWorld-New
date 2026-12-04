// Wave 9 unit tests for M2+M8 extension auto-discovery (`discovery.goose`)
// and M3 Sponge API 11+ / Folia region-aware scheduler (`sponge_folia_compat.goose`).
import std;
import lw from "../src";
import lw.plugin.types;
import lw.plugin.discovery;
import lw.plugin.sponge_folia_compat;

var g_pass: i64 = 0;
var g_fail: i64 = 0;

fn check(cond: bool, msg: const u8[:]) {
    if cond {
        g_pass++;
    } else {
        g_fail++;
        var out: u8[>..] = [];
        format(out, "FAIL: ", msg, "\n");
        print(out);
    }
}

fn eq_bytes(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn test_discovery_detect_provider() {
    check(plugin::discovery_detect_provider("manifest.json") == plugin::PROVIDER_BEDROCK_ADDON, "manifest.json -> bedrock_addon");
    check(plugin::discovery_detect_provider("packs/BP/MANIFEST.JSON") == plugin::PROVIDER_BEDROCK_ADDON, "uppercase path MANIFEST.JSON");
    check(plugin::discovery_detect_provider("addons/demo.MCPACK") == plugin::PROVIDER_BEDROCK_ADDON, ".mcpack -> bedrock_addon");
    check(plugin::discovery_detect_provider("addons\\bundle.mcaddon") == plugin::PROVIDER_BEDROCK_ADDON, "backslash .mcaddon -> bedrock_addon");

    check(plugin::discovery_detect_provider("plugin.yml") == plugin::PROVIDER_BUKKIT, "plugin.yml -> bukkit");
    check(plugin::discovery_detect_provider("plugins/Core/PAPER-PLUGIN.YML") == plugin::PROVIDER_BUKKIT, "paper-plugin.yml CI -> bukkit");
    check(plugin::discovery_detect_provider("META-INF/sponge_plugins.json") == plugin::PROVIDER_BUKKIT, "sponge_plugins.json -> bukkit");

    check(plugin::discovery_detect_provider("fabric.mod.json") == plugin::PROVIDER_FABRIC, "fabric.mod.json -> fabric");
    check(plugin::discovery_detect_provider("mods/Quilt/QUILT.MOD.JSON") == plugin::PROVIDER_FABRIC, "quilt.mod.json CI -> fabric");

    check(plugin::discovery_detect_provider("META-INF/mods.toml") == plugin::PROVIDER_FORGE, "mods.toml -> forge");
    check(plugin::discovery_detect_provider("META-INF/NEOFORGE.MODS.TOML") == plugin::PROVIDER_FORGE, "neoforge.mods.toml CI -> forge");

    check(plugin::discovery_detect_provider("datapacks/rpg/PACK.MCMETA") == plugin::PROVIDER_JAVA_DATAPACK, "pack.mcmeta CI -> java_datapack");
    check(plugin::discovery_detect_provider("plugins/NUKKIT.YML") == plugin::PROVIDER_NUKKIT, "nukkit.yml CI -> nukkit");
    check(plugin::discovery_detect_provider("plugins/Endstone_demo.py") == plugin::PROVIDER_ENDSTONE, "endstone marker -> endstone");
    check(plugin::discovery_detect_provider("plugins/LeviLamina.json") == plugin::PROVIDER_LEVILAMINA, "levilamina marker -> levilamina");
    check(plugin::discovery_detect_provider("plugins/pocketmine.yml") == plugin::PROVIDER_POCKETMINE, "pocketmine.yml -> pocketmine");
    check(plugin::discovery_detect_provider("plugins/dragonfly.toml") == plugin::PROVIDER_DRAGONFLY, "dragonfly.toml -> dragonfly");
    check(plugin::discovery_detect_provider("plugins/livingworld.ext.json") == plugin::PROVIDER_NATIVE, "livingworld.ext.json -> native");
    check(plugin::discovery_detect_provider("readme.txt") == plugin::PROVIDER_UNKNOWN, "unknown file -> unknown");
    check(plugin::discovery_detect_provider("") == plugin::PROVIDER_UNKNOWN, "empty path -> unknown");
}

fn test_mode_isolation() {
    // Java mode: allows native + Java providers, rejects Bedrock-only providers
    check(plugin::is_provider_allowed_in_mode(plugin::PROVIDER_NATIVE, "java"), "native allowed in java");
    check(plugin::is_provider_allowed_in_mode(plugin::PROVIDER_BUKKIT, "java"), "bukkit allowed in java");
    check(plugin::is_provider_allowed_in_mode(plugin::PROVIDER_FABRIC, "JAVA"), "fabric allowed in JAVA CI");
    check(plugin::is_provider_allowed_in_mode(plugin::PROVIDER_FORGE, "java"), "forge allowed in java");
    check(plugin::is_provider_allowed_in_mode(plugin::PROVIDER_JAVA_DATAPACK, "java"), "datapack allowed in java");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_NUKKIT, "java"), "nukkit blocked in java");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_POCKETMINE, "java"), "pocketmine blocked in java");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_DRAGONFLY, "java"), "dragonfly blocked in java");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_ENDSTONE, "java"), "endstone blocked in java");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_LEVILAMINA, "java"), "levilamina blocked in java");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_BEDROCK_ADDON, "java"), "bedrock_addon blocked in java");

    // Bedrock mode: allows native + Bedrock providers, rejects Java-only providers
    check(plugin::is_provider_allowed_in_mode(plugin::PROVIDER_NATIVE, "bedrock"), "native allowed in bedrock");
    check(plugin::is_provider_allowed_in_mode(plugin::PROVIDER_NUKKIT, "BEDROCK"), "nukkit allowed in BEDROCK CI");
    check(plugin::is_provider_allowed_in_mode(plugin::PROVIDER_ENDSTONE, "bedrock"), "endstone allowed in bedrock");
    check(plugin::is_provider_allowed_in_mode(plugin::PROVIDER_LEVILAMINA, "bedrock"), "levilamina allowed in bedrock");
    check(plugin::is_provider_allowed_in_mode(plugin::PROVIDER_BEDROCK_ADDON, "bedrock"), "bedrock_addon allowed in bedrock");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_BUKKIT, "bedrock"), "bukkit blocked in bedrock");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_FABRIC, "bedrock"), "fabric blocked in bedrock");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_FORGE, "bedrock"), "forge blocked in bedrock");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_JAVA_DATAPACK, "bedrock"), "datapack blocked in bedrock");

    // Crossplay allows all known providers, rejects unknown; invalid modes reject all
    check(plugin::is_provider_allowed_in_mode(plugin::PROVIDER_FABRIC, "crossplay"), "fabric allowed in crossplay");
    check(plugin::is_provider_allowed_in_mode(plugin::PROVIDER_BEDROCK_ADDON, "CrossPlay"), "bedrock_addon allowed in crossplay CI");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_UNKNOWN, "crossplay"), "unknown provider rejected in crossplay");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_NATIVE, "invalid"), "invalid mode rejects native");
    check(!plugin::is_provider_allowed_in_mode(plugin::PROVIDER_BUKKIT, ""), "empty mode rejects bukkit");
}

fn test_discovery_table() {
    var t = plugin::DiscoveryTable {};
    plugin::discovery_table_reset(t);

    check(plugin::discovery_register(t, "zeta_mod", "mods/zeta", "fabric.mod.json", "crossplay") == 0, "register zeta_mod");
    check(plugin::discovery_register(t, "alpha_pack", "packs/alpha", "manifest.json", "crossplay") == 1, "register alpha_pack");
    check(plugin::discovery_register(t, "mid_plugin", "plugins/mid", "paper-plugin.yml", "java") == 2, "register mid_plugin");
    check(plugin::discovery_register(t, "zeta_mod", "mods/dup", "fabric.mod.json", "crossplay") == plugin::DISC_ERR_DUPLICATE, "reject duplicate id");
    check(plugin::discovery_register(t, "blocked_nk", "plugins/nk", "nukkit.yml", "java") == plugin::DISC_ERR_MODE_BLOCKED, "reject mode-blocked nukkit in java");
    check(plugin::discovery_register(t, "bad_file", "plugins/bad", "notes.txt", "crossplay") == plugin::DISC_ERR_UNKNOWN_PROV, "reject unknown provider");
    check(plugin::discovery_register(t, "", "plugins/empty", "plugin.yml", "java") == plugin::DISC_ERR_INVALID_ARG, "reject empty id");
    check(t.rejected_mode_count == 1 && t.rejected_unknown_count == 1, "rejection counters accurate");
    check(plugin::discovery_allowed_count(t) == 3, "3 allowed entries registered");

    plugin::discovery_sort_by_id(t);
    check(eq_bytes(t.entries[0].id, "alpha_pack"), "sorted[0] == alpha_pack");
    check(eq_bytes(t.entries[1].id, "mid_plugin"), "sorted[1] == mid_plugin");
    check(eq_bytes(t.entries[2].id, "zeta_mod"), "sorted[2] == zeta_mod");
    check(plugin::discovery_find_by_id(t, "mid_plugin") == 1, "find_by_id after sort");
}

fn test_sponge_metadata() {
    let valid_json = "{\"plugins\":[{\"id\":\"demo_sponge\",\"name\":\"Demo Sponge\",\"version\":\"1.2.0\",\"entrypoint\":\"com.example.DemoPlugin\",\"apiVersion\":\"11.0.0\",\"dependencies\":[{\"id\":\"spongeapi\",\"version\":\"11.0.0\"},{\"id\":\"economy\",\"version\":\"2.1.0\"}]}]}";
    var meta = plugin::SpongePluginMeta {};
    check(plugin::parse_sponge_plugins_json(valid_json, meta), "parse valid Sponge API 11 JSON");
    check(eq_bytes(meta.id, "demo_sponge") && eq_bytes(meta.entrypoint, "com.example.DemoPlugin"), "Sponge id & entrypoint parsed");
    check(eq_bytes(meta.api_version, "11.0.0") && meta.dep_count == 2, "Sponge api_version & 2 deps parsed");
    check(plugin::sponge_meta_is_api11_plus(meta), "API 11.0.0 passes api11_plus");

    let legacy_json = "{\"plugins\":[{\"id\":\"old_sponge\",\"entrypoint\":\"com.old.Main\",\"apiVersion\":\"8.1.0\"}]}";
    var old_meta = plugin::SpongePluginMeta {};
    check(plugin::parse_sponge_plugins_json(legacy_json, old_meta), "parse legacy Sponge API 8 JSON");
    check(!plugin::sponge_meta_is_api11_plus(old_meta), "API 8.1.0 rejected by api11_plus");

    var bad_meta = plugin::SpongePluginMeta {};
    check(!plugin::parse_sponge_plugins_json("{\"plugins\":[{\"id\":\"no_entry\"}]}", bad_meta), "reject Sponge JSON missing entrypoint");
}

fn test_folia_region_scheduler() {
    let r_zero = plugin::folia_chunk_to_region(0, 0);
    let r_pos = plugin::folia_chunk_to_region(32, 65);
    let r_neg = plugin::folia_chunk_to_region(-1, -33);
    check(r_zero.rx == 0 && r_zero.rz == 0, "region(0,0) == (0,0)");
    check(r_pos.rx == 1 && r_pos.rz == 2, "region(32,65) == (1,2)");
    check(r_neg.rx == -1 && r_neg.rz == -2, "region(-1,-33) == (-1,-2)");

    check(plugin::folia_check_supported(true) && !plugin::folia_check_supported(false), "folia_check_supported gate");

    var sched = plugin::FoliaRegionScheduler {};
    plugin::folia_scheduler_init(sched);

    let rej = plugin::folia_schedule_chunk_task(sched, false, 1, 100, 0, 0, 10, 0);
    check(rej == plugin::FOLIA_TASK_ERR_UNSUPPORTED && sched.rejected_unsupported == 1, "reject task when folia unsupported");

    let t1 = plugin::folia_schedule_chunk_task(sched, true, 7, 101, 35, 70, 10, 5);
    let t2 = plugin::folia_schedule_chunk_task(sched, true, 9, 202, -5, -10, 10, 0);
    check(t1 > 0 && t2 > 0, "schedule repeating + one-shot region tasks");

    var tags:   u32[..64] = [];
    var owners: u16[..64] = [];
    check(plugin::folia_tick_region(sched, 1, 2, 9, tags, owners) == 0, "not due at tick 9");
    check(plugin::folia_tick_region(sched, 1, 2, 10, tags, owners) == 1, "region (1,2) fires at tick 10");
    check(tags.len == 1 && tags[0] == 101 && owners[0] == 7, "fired tag=101 owner=7");
    check(plugin::folia_tick_region(sched, 1, 2, 15, tags, owners) == 1, "repeating task fires again at tick 15");
    check(plugin::folia_cancel_task(sched, t1 as u32), "cancel repeating task t1");
    check(plugin::folia_tick_region(sched, 1, 2, 20, tags, owners) == 0, "canceled task does not fire");

    check(plugin::folia_tick_region(sched, -1, -1, 10, tags, owners) == 1 && tags[0] == 202, "negative region (-1,-1) one-shot fires");
    check(plugin::folia_tick_region(sched, -1, -1, 11, tags, owners) == 0, "one-shot task deactivated after run");
    check(sched.total_executed == 3, "total_executed == 3");
}

fn main() {
    test_discovery_detect_provider();
    test_mode_isolation();
    test_discovery_table();
    test_sponge_metadata();
    test_folia_region_scheduler();
    var summary: u8[>..] = [];
    format(summary, "test_discovery_sponge_folia: ", g_pass, " passed, ", g_fail, " failed\n");
    print(summary);
    assert(g_fail == 0);
}
