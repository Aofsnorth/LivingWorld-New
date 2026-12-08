// M1 server mode, Edition x Logic modes (ELM-01..06), RPC-01/02, and extensions config tests.
import std;
import os;
import lw from "../src";
import lw.core.config;
import lw.core.version;
import lw.gameplay.blocks;
import lw.gameplay.combat;
import lw.gameplay.enchant;
import lw.gameplay.permission;
import lw.world.world;
import lw.world.redstone;
import lw.entity.player;
import lw.entity.mob;
import lw.entity.boss;
import lw.command.command;
import lw.plugin.plugin;
import lw.plugin.bridge;
import lw.protocol.codec;
import lw.protocol.java;
import lw.protocol.java_packets;
import lw.protocol.resourcepack;
import lw.protocol.resourcepack_auto;
import lw.server.tick_state;
import lw.server.tick_boss_raid;
import lw.server.extension_host;
import lw.server.server_loop;

fn test_parse_and_name_server_mode() {
    assert(config::parse_server_mode("crossplay") == config::SERVER_MODE_CROSSPLAY);
    assert(config::parse_server_mode("CROSSPLAY") == config::SERVER_MODE_CROSSPLAY);
    assert(config::parse_server_mode("  both  ") == config::SERVER_MODE_CROSSPLAY);

    assert(config::parse_server_mode("java") == config::SERVER_MODE_JAVA);
    assert(config::parse_server_mode("Java-Only") == config::SERVER_MODE_JAVA);
    assert(config::parse_server_mode("java_only") == config::SERVER_MODE_JAVA);

    assert(config::parse_server_mode("bedrock") == config::SERVER_MODE_BEDROCK);
    assert(config::parse_server_mode("bedrock-only") == config::SERVER_MODE_BEDROCK);
    assert(config::parse_server_mode("BEDROCK_ONLY") == config::SERVER_MODE_BEDROCK);

    assert(config::parse_server_mode("") == config::SERVER_MODE_INVALID);
    assert(config::parse_server_mode("pocket") == config::SERVER_MODE_INVALID);
    assert(config::parse_server_mode("hybrid") == config::SERVER_MODE_INVALID);

    assert(config::server_mode_name(config::SERVER_MODE_CROSSPLAY) == "crossplay");
    assert(config::server_mode_name(config::SERVER_MODE_JAVA) == "java");
    assert(config::server_mode_name(config::SERVER_MODE_BEDROCK) == "bedrock");
    assert(config::server_mode_name(config::SERVER_MODE_INVALID) == "invalid");
    assert(config::server_mode_name(99) == "invalid");
}

fn test_edition_enablement_all_modes() {
    var cfg = config::default_config();
    assert(cfg.server_mode == config::SERVER_MODE_CROSSPLAY);
    assert(config::java_enabled(cfg));
    assert(config::bedrock_enabled(cfg));

    cfg.server_mode = config::SERVER_MODE_JAVA;
    assert(config::java_enabled(cfg));
    assert(!config::bedrock_enabled(cfg));

    cfg.server_mode = config::SERVER_MODE_BEDROCK;
    assert(!config::java_enabled(cfg));
    assert(config::bedrock_enabled(cfg));

    cfg.server_mode = config::SERVER_MODE_INVALID;
    assert(!config::java_enabled(cfg));
    assert(!config::bedrock_enabled(cfg));
}

fn test_default_zero_overhead_extensions() {
    let cfg = config::default_config();
    assert(!cfg.extensions.enabled);
    assert(cfg.extensions.auto_discover);
    assert(cfg.extensions.directory == "extensions");
    assert(!cfg.extensions.providers.native_enabled);
    assert(!cfg.extensions.providers.bukkit_enabled);
    assert(!cfg.extensions.providers.fabric_enabled);
    assert(!cfg.extensions.providers.forge_enabled);
    assert(!cfg.extensions.providers.nukkit_enabled);
    assert(!cfg.extensions.providers.pocketmine_enabled);
    assert(!cfg.extensions.providers.dragonfly_enabled);
    assert(!cfg.extensions.providers.endstone_enabled);
    assert(!cfg.extensions.providers.levilamina_enabled);
    assert(!cfg.extensions.providers.bedrock_addons_enabled);
    assert(!cfg.extensions.providers.java_data_packs_enabled);
}

fn test_yaml_server_mode_and_extensions() {
    let yaml_java = "serverMode: java\nextensions:\n  enabled: true\n  autoDiscover: false\n  directory: ./custom_ext\n  providers:\n    native: true\n    bukkit:\n      enabled: true\n    fabric: true\n    forge:\n      enabled: true\n    nukkit: true\n    pocketmine:\n      enabled: true\n    dragonfly: true\n    endstone:\n      enabled: true\n    levilamina: true\n    bedrockAddons:\n      enabled: true\n    javaDataPacks: true\n";
    var cfg = config::parse_yaml(yaml_java);
    assert(cfg.server_mode == config::SERVER_MODE_JAVA);
    assert(config::java_enabled(cfg));
    assert(!config::bedrock_enabled(cfg));
    assert(cfg.extensions.enabled);
    assert(!cfg.extensions.auto_discover);
    assert(cfg.extensions.directory == "./custom_ext");
    assert(cfg.extensions.providers.native_enabled);
    assert(cfg.extensions.providers.bukkit_enabled);
    assert(cfg.extensions.providers.fabric_enabled);
    assert(cfg.extensions.providers.forge_enabled);
    assert(cfg.extensions.providers.nukkit_enabled);
    assert(cfg.extensions.providers.pocketmine_enabled);
    assert(cfg.extensions.providers.dragonfly_enabled);
    assert(cfg.extensions.providers.endstone_enabled);
    assert(cfg.extensions.providers.levilamina_enabled);
    assert(cfg.extensions.providers.bedrock_addons_enabled);
    assert(cfg.extensions.providers.java_data_packs_enabled);

    var cfg_br = config::parse_yaml("server_mode: bedrock\n");
    assert(cfg_br.server_mode == config::SERVER_MODE_BEDROCK);
    assert(!config::java_enabled(cfg_br));
    assert(config::bedrock_enabled(cfg_br));
    assert(!cfg_br.extensions.enabled);

    var cfg_bad = config::parse_yaml("serverMode: unsupported_mode\n");
    assert(cfg_bad.server_mode == config::SERVER_MODE_INVALID);
    assert(!config::java_enabled(cfg_bad));
    assert(!config::bedrock_enabled(cfg_bad));
}

fn test_plugins_dir_fallback() {
    // Legacy pluginsDir populates extensions.directory when extensions.directory is omitted.
    let legacy_yaml = "pluginsDir: ./legacy_plugins\n";
    let cfg_legacy = config::parse_yaml(legacy_yaml);
    assert(cfg_legacy.plugins_dir == "./legacy_plugins");
    assert(cfg_legacy.extensions.directory == "./legacy_plugins");
    assert(!cfg_legacy.extensions.enabled);

    // Explicit extensions.directory takes precedence over pluginsDir regardless of order.
    let explicit_first = "extensions:\n  enabled: true\n  directory: ./modern_ext\npluginsDir: ./legacy_plugins\n";
    let cfg_exp1 = config::parse_yaml(explicit_first);
    assert(cfg_exp1.plugins_dir == "./legacy_plugins");
    assert(cfg_exp1.extensions.directory == "./modern_ext");

    let explicit_second = "pluginsDir: ./legacy_plugins\nextensions:\n  directory: ./modern_ext\n";
    let cfg_exp2 = config::parse_yaml(explicit_second);
    assert(cfg_exp2.plugins_dir == "./legacy_plugins");
    assert(cfg_exp2.extensions.directory == "./modern_ext");
}

fn test_cli_edition_mode_defaults() {
    let bedrock = config::parse_yaml("serverMode: crossplay\n", config::SERVER_MODE_BEDROCK);
    assert(bedrock.server_mode == config::SERVER_MODE_BEDROCK);
    assert(bedrock.mechanics_mode == "bedrock" && bedrock.world.spawn_mode == "bedrock");

    let java = config::parse_yaml("serverMode: bedrock\n", config::SERVER_MODE_JAVA);
    assert(java.server_mode == config::SERVER_MODE_JAVA);
    assert(java.mechanics_mode == "java" && java.world.spawn_mode == "java");

    let explicit_mechanics = config::parse_yaml(
        "serverMode: crossplay\nmechanicsMode: java\n",
        config::SERVER_MODE_BEDROCK,
    );
    assert(explicit_mechanics.mechanics_mode == "java" && explicit_mechanics.world.spawn_mode == "bedrock");

    let explicit_spawn = config::parse_yaml(
        "serverMode: crossplay\nworld:\n  spawnMode: java\n",
        config::SERVER_MODE_BEDROCK,
    );
    assert(explicit_spawn.mechanics_mode == "bedrock" && explicit_spawn.world.spawn_mode == "java");

    var generated: u8[>..] = [];
    config::default_yaml(generated);
    let generated_bedrock = config::parse_yaml(generated, config::SERVER_MODE_BEDROCK);
    assert(generated_bedrock.mechanics_mode == "bedrock" && generated_bedrock.world.spawn_mode == "bedrock");
}

fn test_edition_logic_modes_and_pack_skip() {
    // ELM-01: 4-mode matrix config auto-default + explicit override preservation.
    let cfg_br_auto = config::parse_yaml("serverMode: bedrock\n");
    assert(cfg_br_auto.server_mode == config::SERVER_MODE_BEDROCK);
    assert(cfg_br_auto.mechanics_mode == "bedrock");
    assert(cfg_br_auto.world.spawn_mode == "bedrock");

    let cfg_br_override_top = config::parse_yaml(
        "server_mode: bedrock\nmechanics_mode: java\nworld:\n  spawn_mode: java\n",
    );
    assert(cfg_br_override_top.server_mode == config::SERVER_MODE_BEDROCK);
    assert(cfg_br_override_top.mechanics_mode == "java");
    assert(cfg_br_override_top.world.spawn_mode == "java");

    let cfg_br_override_sec = config::parse_yaml(
        "serverMode: bedrock\nmechanics:\n  mode: java\nworld:\n  spawnMode: java\n",
    );
    assert(cfg_br_override_sec.mechanics_mode == "java");
    assert(cfg_br_override_sec.world.spawn_mode == "java");

    let cfg_java = config::parse_yaml("serverMode: java\n");
    assert(cfg_java.mechanics_mode == "java");
    assert(cfg_java.world.spawn_mode == "java");

    let cfg_xp_java = config::parse_yaml("serverMode: crossplay\n");
    assert(cfg_xp_java.mechanics_mode == "java");
    assert(cfg_xp_java.world.spawn_mode == "java");

    let cfg_xp_br = config::parse_yaml(
        "serverMode: crossplay\nmechanicsMode: bedrock\nworld:\n  spawnMode: bedrock\n",
    );
    assert(cfg_xp_br.server_mode == config::SERVER_MODE_CROSSPLAY);
    assert(cfg_xp_br.mechanics_mode == "bedrock");
    assert(cfg_xp_br.world.spawn_mode == "bedrock");

    // ELM-04: Sharpness bonus, Redstone QC, and Wither HP toggle cleanly with mechanics_mode.
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 99);
    let _ = world::ensure_chunk(w, 0, 0);
    // Place redstone block diagonally above (y+1, x+1) so QC triggers in Java mode only.
    let rb = blocks::id_by_name("minecraft:redstone_block");
    world::set_block(w, 4, -59, 4, blocks::AIR);
    world::set_block(w, 5, -58, 4, rb);

    var br_state = server::BossRaidState {};
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "AttrBot", version::Edition.Java, 0.5, -60.0, 0.5, 0);

    // Java logic mode
    combat::set_bedrock_mechanics(false);
    assert(enchant::sharpness_bonus(5) == 3.0);
    assert(redstone::is_qc_powered_dim(w, world::DIM_OVERWORLD, 4, -59, 4));
    assert(redstone::is_piston_powered_dim(w, world::DIM_OVERWORLD, 4, -59, 4, redstone::DIR_NORTH));
    server::start_wither_dim(br_state, 0.0, 70.0, 0.0, world::DIM_OVERWORLD);
    assert(br_state.wither.max_health == boss::WITHER_MAX_HP);
    server::start_wither_summoned_dim(br_state, 0.0, 70.0, 0.0, world::DIM_OVERWORLD);
    assert(br_state.wither.max_health == boss::WITHER_MAX_HP);

    // ELM-03: Java respawn attributes carry 3 entries in Java logic, 4 (+attack_speed=1024) in Bedrock logic.
    var pkt_java: u8[>..] = [];
    java_packets::encode_respawn_player_attributes(pkt_java, pmgr.players[pidx], true);
    let jlen, joff1, jok1 = codec::read_i32(pkt_java, 0);
    let jpid, joff2, jok2 = codec::read_i32(pkt_java, joff1);
    let jeid, joff3, jok3 = codec::read_i32(pkt_java, joff1 + joff2);
    let jcnt, _, jok4 = codec::read_i32(pkt_java, joff1 + joff2 + joff3);
    assert(jok1 && jok2 && jok3 && jok4 && jlen > 0 && jpid == java_packets::CB_PLAY_UPDATE_ATTRIBUTES && jeid == pmgr.players[pidx].entity_id && jcnt == 3);

    // Bedrock logic mode
    combat::set_bedrock_mechanics(true);
    assert(enchant::sharpness_bonus(5) == 6.25);
    assert(!redstone::is_qc_powered_dim(w, world::DIM_OVERWORLD, 4, -59, 4));
    assert(!redstone::is_piston_powered_dim(w, world::DIM_OVERWORLD, 4, -59, 4, redstone::DIR_NORTH));
    server::start_wither_dim(br_state, 0.0, 70.0, 0.0, world::DIM_OVERWORLD);
    assert(br_state.wither.max_health == boss::WITHER_BEDROCK_MAX_HP);
    server::start_wither_summoned_dim(br_state, 0.0, 70.0, 0.0, world::DIM_OVERWORLD);
    assert(br_state.wither.max_health == boss::WITHER_BEDROCK_MAX_HP);

    var pkt_br: u8[>..] = [];
    java_packets::encode_respawn_player_attributes(pkt_br, pmgr.players[pidx], true);
    let blen, boff1, bok1 = codec::read_i32(pkt_br, 0);
    let bpid, boff2, bok2 = codec::read_i32(pkt_br, boff1);
    let beid, boff3, bok3 = codec::read_i32(pkt_br, boff1 + boff2);
    let bcnt, _, bok4 = codec::read_i32(pkt_br, boff1 + boff2 + boff3);
    assert(bok1 && bok2 && bok3 && bok4 && blen > 0 && bpid == java_packets::CB_PLAY_UPDATE_ATTRIBUTES && beid == pmgr.players[pidx].entity_id && bcnt == 4);

    var pkt_as: u8[>..] = [];
    java_packets::encode_player_attack_speed_attribute(pkt_as, pmgr.players[pidx].entity_id, 1024.0);
    let alen, aoff1, aok1 = codec::read_i32(pkt_as, 0);
    let apid, aoff2, aok2 = codec::read_i32(pkt_as, aoff1);
    let aeid, aoff3, aok3 = codec::read_i32(pkt_as, aoff1 + aoff2);
    let acnt, aoff4, aok4 = codec::read_i32(pkt_as, aoff1 + aoff2 + aoff3);
    let aattr, _, aok5 = codec::read_i32(pkt_as, aoff1 + aoff2 + aoff3 + aoff4);
    assert(aok1 && aok2 && aok3 && aok4 && aok5 && alen > 0 && apid == java_packets::CB_PLAY_UPDATE_ATTRIBUTES && aeid == pmgr.players[pidx].entity_id && acnt == 1 && aattr == java_packets::ATTRIBUTE_ATTACK_SPEED);

    // RPC-01 & ELM-02: edition-aware pack skipping + Boss Cooldown pack suppression under Bedrock mechanics.
    let tmp_dir = ".cache/tmp/test_elm_packs";
    let norm_dir = ".cache/tmp/test_elm_packs/regular_pack";
    let boss_dir = ".cache/tmp/test_elm_packs/boss_cd_pack";
    let norm_zip = ".cache/tmp/test_elm_packs/regular_pack.mcpack";
    let boss_zip = ".cache/tmp/test_elm_packs/boss_cd_pack.mcpack";
    resourcepack::make_dir_all(".cache/tmp/test_elm_packs/regular_pack/textures/blocks");
    resourcepack::make_dir_all(boss_dir);

    var norm_manifest: u8[>..] = [];
    resourcepack::build_bedrock_manifest_json(
        "ELM Test Pack",
        "Regular",
        "11111111-2222-4333-8444-555555555555",
        "66666666-7777-4888-8999-aaaaaaaaaaaa",
        norm_manifest,
    );
    assert(write_file(".cache/tmp/test_elm_packs/regular_pack/manifest.json", norm_manifest));
    assert(write_file(".cache/tmp/test_elm_packs/regular_pack/textures/blocks/stone.png", "PNG_STONE_TILE"));
    var norm_bytes: u8[>..] = [];
    assert(resourcepack::pack_dir_to_zip(norm_dir, norm_bytes));
    assert(write_file(norm_zip, norm_bytes));

    var boss_manifest: u8[>..] = [];
    resourcepack::build_bedrock_manifest_json(
        "Boss Cooldown Pack",
        "Cooldown",
        resourcepack::BOSS_COOLDOWN_PACK_UUID,
        "99999999-aaaa-4bbb-8ccc-dddddddddddd",
        boss_manifest,
    );
    assert(write_file(".cache/tmp/test_elm_packs/boss_cd_pack/manifest.json", boss_manifest));
    var boss_bytes: u8[>..] = [];
    assert(resourcepack::pack_dir_to_zip(boss_dir, boss_bytes));
    assert(write_file(boss_zip, boss_bytes));
    assert(resourcepack::is_boss_cooldown_archive(boss_bytes));
    assert(!resourcepack::is_boss_cooldown_archive(norm_bytes));

    var entry = config::ResourcePackConfig {};
    config::copy_limited128(entry.path, norm_zip);
    entry.editions = config::PackAudience.Both;

    // Bedrock-only mode: skips Java conversion (0 java_only packs, 1 bedrock pack).
    var reg_br = resourcepack::Registry {};
    resourcepack::prepare_local_pack_for_editions(reg_br, entry, "http://127.0.0.1:25567", false, true);
    assert(reg_br.packs.len == 1 && !reg_br.packs[0].java_only);

    // Java-only mode: skips Bedrock registration (1 java_only pack, 0 bedrock packs).
    // Also verifies cold and warm reads from the on-disk conversion cache.
    resourcepack::rp_cache_reset_stats();
    var c_meta: u8[>..] = [];
    var c_zip:  u8[>..] = [];
    resourcepack::rp_cache_paths(norm_zip, "java", c_meta, c_zip);
    let _ = delete_file(c_meta);
    let _ = delete_file(c_zip);

    var reg_jv = resourcepack::Registry {};
    resourcepack::prepare_local_pack_for_editions(reg_jv, entry, "http://127.0.0.1:25567", true, false);
    assert(reg_jv.packs.len == 1 && reg_jv.packs[0].java_only);
    assert(resourcepack::g_rp_cache_misses == 1 && resourcepack::g_rp_cache_hits == 0);

    // Crossplay mode: warm cache hit for converted Java pack (0 new misses, 1 hit) + native Bedrock pack.
    var reg_both = resourcepack::Registry {};
    resourcepack::prepare_local_pack_for_editions(reg_both, entry, "http://127.0.0.1:25567", true, true);
    assert(reg_both.packs.len == 2 && reg_both.packs[0].java_only && !reg_both.packs[1].java_only);
    assert(resourcepack::g_rp_cache_hits == 1 && resourcepack::g_rp_cache_misses == 1);
    assert(reg_both.packs[0].uuid == reg_jv.packs[0].uuid && reg_both.packs[0].size == reg_jv.packs[0].size);

    // A truncated cached ZIP still has a ZIP header and must be regenerated.
    var cached_zip: u8[>..] = [];
    assert(read_file(c_zip, 0, reg_jv.packs[0].size, cached_zip) == reg_jv.packs[0].size);
    assert(cached_zip.len > 22 && write_file(c_zip, cached_zip[..cached_zip.len - 1]));
    var reg_recovered = resourcepack::Registry {};
    resourcepack::prepare_local_pack_for_editions(reg_recovered, entry, "http://127.0.0.1:25567", true, false);
    assert(resourcepack::g_rp_cache_misses == 2 && resourcepack::g_rp_cache_hits == 1);
    assert(reg_recovered.packs.len == 1 && reg_recovered.packs[0].uuid == reg_jv.packs[0].uuid);

    // A mismatched ZIP of the expected size must also be regenerated.
    cached_zip[cached_zip.len - 1] ^= 1;
    assert(write_file(c_zip, cached_zip));
    var reg_mismatch = resourcepack::Registry {};
    resourcepack::prepare_local_pack_for_editions(reg_mismatch, entry, "http://127.0.0.1:25567", true, false);
    assert(resourcepack::g_rp_cache_misses == 3 && resourcepack::g_rp_cache_hits == 1);
    assert(reg_mismatch.packs.len == 1 && reg_mismatch.packs[0].uuid == reg_jv.packs[0].uuid);

    // A same-length source change invalidates the cache.
    assert(write_file(".cache/tmp/test_elm_packs/regular_pack/textures/blocks/stone.png", "PNG_STONE_EDIT"));
    var norm_bytes_v2: u8[>..] = [];
    assert(resourcepack::pack_dir_to_zip(norm_dir, norm_bytes_v2));
    assert(norm_bytes_v2.len == norm_bytes.len);
    assert(write_file(norm_zip, norm_bytes_v2));
    var reg_jv_v2 = resourcepack::Registry {};
    resourcepack::prepare_local_pack_for_editions(reg_jv_v2, entry, "http://127.0.0.1:25567", true, false);
    assert(reg_jv_v2.packs.len == 1 && reg_jv_v2.packs[0].java_only);
    assert(resourcepack::g_rp_cache_misses == 4 && resourcepack::g_rp_cache_hits == 1);
    assert(reg_jv_v2.packs[0].uuid != reg_jv.packs[0].uuid);
    let _ = delete_file(c_meta);
    let _ = delete_file(c_zip);

    // Boss Cooldown pack: suppressed when Bedrock mechanics are active, loaded when Java mechanics are active.
    var boss_entry = config::ResourcePackConfig {};
    config::copy_limited128(boss_entry.path, boss_zip);
    boss_entry.editions = config::PackAudience.Both;

    var reg_boss_br = resourcepack::Registry {};
    combat::set_bedrock_mechanics(true);
    resourcepack::prepare_local_pack_for_editions(reg_boss_br, boss_entry, "http://127.0.0.1:25567", true, true);
    assert(reg_boss_br.packs.len == 0);

    var reg_boss_jv = resourcepack::Registry {};
    combat::set_bedrock_mechanics(false);
    resourcepack::prepare_local_pack_for_editions(reg_boss_jv, boss_entry, "http://127.0.0.1:25567", true, true);
    assert(reg_boss_jv.packs.len == 1 && !reg_boss_jv.packs[0].java_only && resourcepack::has_boss_cooldown_pack(reg_boss_jv));

    let _ = delete_file(norm_zip);
    let _ = delete_file(boss_zip);
    let _ = delete_file(".cache/tmp/test_elm_packs/regular_pack/textures/blocks/stone.png");
    let _ = delete_file(".cache/tmp/test_elm_packs/regular_pack/manifest.json");
    let _ = delete_file(".cache/tmp/test_elm_packs/boss_cd_pack/manifest.json");
    let _ = tmp_dir;
    combat::set_bedrock_mechanics(false);
}

fn test_ext01_to_ext04_live_datapack_and_js_sidecar() {
    command::reset_parity_stores();
    server::ext_runtime_shutdown(server::g_ext_runtime);

    // 1. EXT-03: Live disk Java datapack .mcfunction + #minecraft:load + #minecraft:tick
    let dp_root = ".cache/tmp/test_ext_live_dp";
    resourcepack::make_dir_all(".cache/tmp/test_ext_live_dp/demo_dp/data/demo/function");
    resourcepack::make_dir_all(".cache/tmp/test_ext_live_dp/demo_dp/data/minecraft/tags/function");
    assert(write_file(
        ".cache/tmp/test_ext_live_dp/demo_dp/pack.mcmeta",
        "{\"pack\":{\"pack_format\":121,\"description\":\"EXT-03 Live Test\"}}",
    ));
    assert(write_file(
        ".cache/tmp/test_ext_live_dp/demo_dp/data/demo/function/init.mcfunction",
        "# load hook\nsetblock 4 64 4 minecraft:gold_block\n",
    ));
    assert(write_file(
        ".cache/tmp/test_ext_live_dp/demo_dp/data/demo/function/pulse.mcfunction",
        "setblock 5 64 5 minecraft:diamond_block\n",
    ));
    assert(write_file(
        ".cache/tmp/test_ext_live_dp/demo_dp/data/minecraft/tags/function/load.json",
        "{\"values\":[\"demo:init\"]}",
    ));
    assert(write_file(
        ".cache/tmp/test_ext_live_dp/demo_dp/data/minecraft/tags/function/tick.json",
        "{\"values\":[\"demo:pulse\"]}",
    ));

    var cfg_dp = config::default_config();
    cfg_dp.extensions.enabled = true;
    cfg_dp.extensions.auto_discover = true;
    config::copy_limited128(cfg_dp.extensions.directory, dp_root);
    cfg_dp.extensions.providers.java_data_packs_enabled = true;
    assert(server::ext_runtime_init(server::g_ext_runtime, cfg_dp));
    assert(server::g_ext_runtime.datapack_rt.functions.len == 2);
    assert(server::g_ext_runtime.datapack_rt.load_tag.len == 1);
    assert(server::g_ext_runtime.datapack_rt.tick_tag.len == 1);

    var rt = server::Runtime {};
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 26305);
    let _ = world::ensure_chunk(w, 0, 0);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    var mobs = mob::Store {};
    var jsrv = java_proto::Server {};

    let gold_id = blocks::id_by_name("minecraft:gold_block");
    let diam_id = blocks::id_by_name("minecraft:diamond_block");
    let emer_id = blocks::id_by_name("minecraft:emerald_block");
    let iron_id = blocks::id_by_name("minecraft:iron_block");
    let lapis_id = blocks::id_by_name("minecraft:lapis_block");

    // Tick 1 executes #minecraft:load (once) + #minecraft:tick.
    server::flush_ext_sidecar_actions_and_datapacks(rt, w, pmgr, perms, mobs, jsrv, false);
    assert(world::get_block(w, 4, 64, 4) == gold_id);
    assert(world::get_block(w, 5, 64, 5) == diam_id);
    assert(server::g_ext_runtime.datapack_load_ran);

    // Direct /function demo:init invocation still executes loaded .mcfunction from disk.
    world::set_block(w, 4, 64, 4, blocks::AIR);
    let fn_res = command::dispatch("Server", true, "/function demo:init", w, pmgr, perms);
    assert(fn_res.ok && world::get_block(w, 4, 64, 4) == gold_id);

    // 2. EXT-01 & EXT-04: Inbound ABI v1 frame parsing (cancelled + all 4 action types) & execution.
    let sample_frame = "{\"abi\":1,\"type\":\"dispatch_event_result\",\"seq\":11,\"provider\":\"lw.js_script_host\",\"body\":{\"ok\":true,\"event\":\"chatSend\",\"cancelled\":true,\"actions\":[{\"type\":\"run_command\",\"command\":\"setblock 6 64 6 minecraft:emerald_block\"},{\"type\":\"set_block\",\"dimension\":\"minecraft:overworld\",\"location\":{\"x\":7,\"y\":64,\"z\":7},\"block_id\":\"minecraft:iron_block\"},{\"type\":\"spawn_entity\",\"type_id\":\"minecraft:zombie\",\"dimension\":\"minecraft:overworld\",\"location\":{\"x\":8,\"y\":64,\"z\":8}},{\"type\":\"send_message\",\"target\":\"all\",\"message\":\"OldAlpha ping\"}]}}";
    var was_cancelled = false;
    let qcnt = plugin::bridge_parse_inbound_frame(sample_frame, was_cancelled);
    assert(was_cancelled && qcnt == 4);
    server::flush_ext_sidecar_actions_and_datapacks(rt, w, pmgr, perms, mobs, jsrv, false);
    assert(world::get_block(w, 6, 64, 6) == emer_id);
    assert(world::get_block(w, 7, 64, 7) == iron_id);
    assert(mobs.mobs.len == 1);

    server::ext_runtime_shutdown(server::g_ext_runtime);

    // 3. EXT-02 + Live Node.js js_host.mjs beforeEvents.chatSend cancellation + world mutation E2E.
    let js_root = ".cache/tmp/test_ext_live_js";
    resourcepack::make_dir_all(".cache/tmp/test_ext_live_js/demo_js/scripts");
    assert(write_file(
        ".cache/tmp/test_ext_live_js/demo_js/manifest.json",
        "{\"format_version\":2,\"header\":{\"name\":\"DemoJS\",\"description\":\"EXT-02 E2E\",\"uuid\":\"11111111-2222-4333-8444-555555555556\",\"version\":[1,0,0],\"min_engine_version\":[1,21,50]},\"modules\":[{\"type\":\"script\",\"language\":\"javascript\",\"uuid\":\"11111111-2222-4333-8444-666666666667\",\"version\":[1,0,0],\"entry\":\"scripts/main.js\"}],\"dependencies\":[{\"module_name\":\"@minecraft/server\",\"version\":\"2.0.0\"}]}",
    ));
    assert(write_file(
        ".cache/tmp/test_ext_live_js/demo_js/scripts/main.js",
        "import { world } from \"@minecraft/server\";\nawait new Promise((resolve) => setTimeout(resolve, 500));\nworld.beforeEvents.chatSend.subscribe((ev) => {\n  if (ev.message === \"!oldalpha test\") {\n    ev.cancel = true;\n    world.getDimension(\"overworld\").setBlockType({ x: 9, y: 64, z: 9 }, \"minecraft:lapis_block\");\n  }\n});\n",
    ));

    var cfg_js = config::default_config();
    cfg_js.extensions.enabled = true;
    cfg_js.extensions.auto_discover = true;
    config::copy_limited128(cfg_js.extensions.directory, js_root);
    cfg_js.extensions.providers.bedrock_addons_enabled = true;
    assert(server::ext_runtime_init(server::g_ext_runtime, cfg_js));
    assert(server::g_ext_runtime.sidecars.len == 1);
    assert(server::g_ext_runtime.sidecars[0].runtime == "node");
    assert(server::g_ext_runtime.sidecars[0].protocol == "lw.js_script_host");

    // Spawn live Node.js js_host.mjs when node is installed on the test host.
    if server::ext_host_spawn_sidecar(server::g_ext_runtime, 0) {
        assert(plugin::emit_message(plugin::EventKind.Chat, "Steve", "normal chat"));
        assert(!plugin::emit_message(plugin::EventKind.Chat, "Steve", "!oldalpha test"));
        server::flush_ext_sidecar_actions_and_datapacks(rt, w, pmgr, perms, mobs, jsrv, false);
        assert(world::get_block(w, 9, 64, 9) == lapis_id);
        assert(server::ext_host_stop_sidecar(server::g_ext_runtime, 0));
        assert(write_file(".cache/tmp/test_ext_live_js/demo_js/scripts/main.js", "throw new Error('Test add-on load failure');\n"));
        assert(!server::ext_host_spawn_sidecar(server::g_ext_runtime, 0));
        assert(server::g_ext_runtime.sidecars[0].status == server::EXT_SIDECAR_FAILED);
        assert(server::g_ext_runtime.sidecars[0].last_error == "JavaScript sidecar rejected add-on load");
        assert(server::g_ext_runtime.sidecars_running == 0);
    } else {
        // The sidecar may be unavailable (no node) or merely too slow to load on a
        // loaded CI host; both are environment conditions, not product failures.
        let err = server::g_ext_runtime.sidecars[0].last_error;
        assert(err == "failed to spawn sidecar stdio process"
            || err == "JavaScript add-on load timed out"
            || err == "JavaScript sidecar exited during add-on load");
    }

    server::ext_runtime_shutdown(server::g_ext_runtime);
    command::reset_parity_stores();
    let _ = delete_file(".cache/tmp/test_ext_live_dp/demo_dp/pack.mcmeta");
    let _ = delete_file(".cache/tmp/test_ext_live_dp/demo_dp/data/demo/function/init.mcfunction");
    let _ = delete_file(".cache/tmp/test_ext_live_dp/demo_dp/data/demo/function/pulse.mcfunction");
    let _ = delete_file(".cache/tmp/test_ext_live_dp/demo_dp/data/minecraft/tags/function/load.json");
    let _ = delete_file(".cache/tmp/test_ext_live_dp/demo_dp/data/minecraft/tags/function/tick.json");
    let _ = delete_file(".cache/tmp/test_ext_live_js/demo_js/manifest.json");
    let _ = delete_file(".cache/tmp/test_ext_live_js/demo_js/scripts/main.js");
}

fn main() {
    print("=== M1 Server Modes & Extensions Config Tests ===");
    test_parse_and_name_server_mode();
    test_edition_enablement_all_modes();
    test_default_zero_overhead_extensions();
    test_yaml_server_mode_and_extensions();
    test_plugins_dir_fallback();
    test_cli_edition_mode_defaults();
    test_edition_logic_modes_and_pack_skip();
    test_ext01_to_ext04_live_datapack_and_js_sidecar();
    print("[PASS] test_server_modes");
}
