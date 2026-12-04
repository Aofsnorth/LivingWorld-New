// Milestone 4 + Milestone 7 runtime tests:
// - `datapack_runtime`: bounded .mcfunction queue, depth cap 16, #load/#tick tags, recipes & loot
// - `bedrock_script_runtime`: .mcpack/.mcaddon archive, @minecraft/server 2.x events, intervals & IPC
// - `pack_translator`: Java 26.3 RP (97.1) <-> Bedrock 26.66 RP texture/model/sound/lang translation
import std;
import lw from "../src";
import lw.plugin.types;
import lw.plugin.datapack_loader;
import lw.plugin.datapack_runtime;
import lw.plugin.bedrock_addon;
import lw.plugin.bedrock_script_runtime;
import lw.plugin.bridge;
import lw.plugin.registry;
import lw.plugin.pack_translator;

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

fn test_datapack_runtime() {
    var rt = plugin::DatapackRuntime {};
    plugin::datapack_runtime_reset(rt);

    var s_init = plugin::McFunctionScript {};
    let n_init = plugin::parse_mcfunction("# boot\nsay init_start\nfunction demo:helper\n", s_init);
    check(n_init == 2, "parse_mcfunction skips comments");

    var s_helper = plugin::McFunctionScript {};
    let n_helper = plugin::parse_mcfunction("/say from_helper\n", s_helper);
    check(n_helper == 1, "parse_mcfunction strips leading slash");

    var s_tick = plugin::McFunctionScript {};
    let _ = plugin::parse_mcfunction("say tick_pulse\n", s_tick);

    check(plugin::datapack_register_function(rt, "demo:init", s_init), "register demo:init");
    check(plugin::datapack_register_function(rt, "demo:helper", s_helper), "register demo:helper");
    check(plugin::datapack_register_function(rt, "demo:tick", s_tick), "register demo:tick");
    check(plugin::datapack_add_tag_entry(rt, plugin::DP_TAG_LOAD, "demo:init"), "add #minecraft:load");
    check(plugin::datapack_add_tag_entry(rt, plugin::DP_TAG_TICK, "demo:tick"), "add #minecraft:tick");

    let q_load = plugin::datapack_run_load_tag(rt);
    check(q_load == 2, "#minecraft:load queues init + subfunction helper");
    check(plugin::datapack_pending_commands(rt) == 2, "2 pending commands after load");

    var item = plugin::DatapackExecItem {};
    check(plugin::datapack_pop_exec_command(rt, item), "pop first load cmd");
    check(eq_bytes(item.command, "say init_start") && item.depth == 0, "first cmd depth 0");
    check(plugin::datapack_pop_exec_command(rt, item), "pop nested helper cmd");
    check(eq_bytes(item.command, "say from_helper") && item.depth == 1, "nested cmd depth 1");

    let q_tick = plugin::datapack_run_tick_tag(rt);
    check(q_tick == 1 && rt.stats.ticks_run == 1, "#minecraft:tick schedules 1 cmd");
    check(plugin::datapack_pop_exec_command(rt, item) && eq_bytes(item.command, "say tick_pulse"), "pop tick cmd");

    // Depth cap 16 enforcement on self-recursive function
    var s_loop = plugin::McFunctionScript {};
    let _ = plugin::parse_mcfunction("say loop_step\nfunction demo:loop\n", s_loop);
    check(plugin::datapack_register_function(rt, "demo:loop", s_loop), "register recursive demo:loop");
    var budget: i32 = 0;
    let q_loop = plugin::datapack_queue_function(rt, "demo:loop", budget);
    check(q_loop == plugin::DP_MAX_CALL_DEPTH, "recursive call bounded exactly at depth cap 16");
    check(rt.stats.depth_limit_hits >= 1, "depth_limit_hits incremented");

    // Missing function tracking
    var miss_budget: i32 = 0;
    let q_miss = plugin::datapack_queue_function(rt, "demo:does_not_exist", miss_budget);
    check(q_miss == 0 && rt.stats.missing_function_hits == 1, "missing function increments counter");

    // Recipe & loot-table index
    check(plugin::datapack_register_recipe(rt, "demo:ruby_sword", "minecraft:crafting_shaped", "demo:ruby_sword", 1, "demo"), "register recipe");
    check(plugin::datapack_find_recipe(rt, "demo:ruby_sword") >= 0, "find recipe");
    check(plugin::datapack_register_loot_table(rt, "demo:chests/ruins", "minecraft:chest", 2, "demo"), "register loot table");
    check(plugin::datapack_find_loot_table(rt, "demo:chests/ruins") >= 0, "find loot table");
}

fn test_bedrock_script_runtime() {
    check(plugin::detect_bedrock_archive_kind("my_pack.mcpack") == plugin::BSR_ARCHIVE_MCPACK, "detect .mcpack");
    check(plugin::detect_bedrock_archive_kind("bundle.MCADDON") == plugin::BSR_ARCHIVE_MCADDON, "detect .mcaddon CI");
    check(plugin::detect_bedrock_archive_kind("bad.zip") == plugin::BSR_ARCHIVE_UNKNOWN, "reject .zip");

    let bp_json = "{\"format_version\":2,\"header\":{\"name\":\"DemoBP\",\"uuid\":\"11111111-2222-3333-4444-555555555555\",\"version\":[1,0,0],\"min_engine_version\":[1,21,0]},\"modules\":[{\"type\":\"script\",\"uuid\":\"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee\",\"version\":[1,0,0],\"entry\":\"scripts/main.js\"}],\"dependencies\":[{\"uuid\":\"66666666-7777-8888-9999-000000000000\",\"version\":[1,0,0]}]}";
    let rp_json = "{\"format_version\":2,\"header\":{\"name\":\"DemoRP\",\"uuid\":\"66666666-7777-8888-9999-000000000000\",\"version\":[1,0,0],\"min_engine_version\":[1,21,0]},\"modules\":[{\"type\":\"resources\",\"uuid\":\"12345678-1234-1234-1234-1234567890ab\",\"version\":[1,0,0]}]}";

    var arch = plugin::BedrockPackArchive {};
    let caps = plugin::CAP_EVENTS | plugin::CAP_WORLD_READ | plugin::CAP_WORLD_WRITE | plugin::CAP_SCHEDULER | plugin::CAP_COMMANDS;
    check(plugin::init_bedrock_pack_archive(arch, "packs/demo.mcaddon", bp_json, rp_json, 2, 0, 0, caps), "init .mcaddon archive with @minecraft/server 2.0.0");
    check(arch.valid && arch.has_bp && arch.has_rp, "archive has valid BP and RP");

    var bad_arch = plugin::BedrockPackArchive {};
    check(!plugin::init_bedrock_pack_archive(bad_arch, "packs/old.mcpack", bp_json, "", 1, 14, 0, caps), "reject @minecraft/server 1.x (< 2.x)");

    let host = plugin::lw_ext_host_create(plugin::PROVIDER_BEDROCK_ADDON);
    check(host > 0, "create bridge host handle");
    var rt = plugin::BedrockScriptRuntime { subs: [], intervals: [] };
    check(plugin::bsr_runtime_init(rt, host, caps), "init BedrockScriptRuntime");
    let sub1 = plugin::bsr_subscribe_event(rt, plugin::BSR_PHASE_BEFORE, plugin::BSR_EVT_CHAT_SEND);
    let sub2 = plugin::bsr_subscribe_event(rt, plugin::BSR_PHASE_AFTER, plugin::BSR_EVT_PLAYER_BREAK_BLOCK);
    check(sub1 > 0 && sub2 > 0, "subscribe before/after script events");

    let sent = plugin::bsr_dispatch_event(rt, plugin::BSR_PHASE_BEFORE, plugin::BSR_EVT_CHAT_SEND, "hello");
    check(sent == 1 && rt.frames_sent == 1, "dispatch before chatSend event");
    check(plugin::bsr_unsubscribe_event(rt, sub1), "unsubscribe sub1");
    check(plugin::bsr_dispatch_event(rt, plugin::BSR_PHASE_BEFORE, plugin::BSR_EVT_CHAT_SEND, "hello") == 0, "no frames after unsubscribe");

    // Interval scheduler
    let tid = plugin::bsr_run_interval(rt, 5, 100);
    check(tid > 0, "register runInterval task");
    check(plugin::bsr_tick_intervals(rt, 104) == 0, "not due before tick 105");
    check(plugin::bsr_tick_intervals(rt, 105) == 1, "fires at tick 105");
    check(plugin::bsr_clear_run(rt, tid), "clearRun cancels interval");
    check(plugin::bsr_tick_intervals(rt, 110) == 0, "does not fire after clearRun");

    // ABI v1 IPC binary framing
    var frame: u8[..1024] = [];
    check(plugin::bsr_encode_ipc_frame(frame, plugin::BSR_OP_EVENT_BEFORE, plugin::BSR_EVT_CHAT_SEND, sub2, plugin::BSR_FLAG_CANCELLABLE, "abc"), "encode IPC frame");
    check(frame.len == plugin::BSR_IPC_HEADER_BYTES + 3, "IPC frame length = 16 + 3");
    check(frame[0] == 76 && frame[1] == 87 && frame[2] == 66 && frame[3] == 83, "IPC magic LWBS");
    check(frame[4] == plugin::BRIDGE_ABI_VERSION as u8 && frame[5] == plugin::BSR_OP_EVENT_BEFORE, "IPC ABI v1 & opcode");
    check(frame[16] == 'a' && frame[17] == 'b' && frame[18] == 'c', "IPC payload bytes preserved");
    let _ = plugin::lw_ext_host_destroy(host);
}

fn test_pack_translator() {
    var plan = plugin::PackTranslationPlan {};
    check(plan.java_rp_major == 97 && plan.java_rp_minor == 1 && plan.bedrock_rp_format == 2, "RP format 97.1 <-> Bedrock v2");

    // Texture normalization Java <-> Bedrock + traversal guard
    var tex: u8[..128] = "";
    check(plugin::normalize_java_to_bedrock_texture("assets/minecraft/textures/item/ruby.png", tex), "normalize vanilla java item texture");
    check(eq_bytes(tex, "textures/items/ruby"), "vanilla java item -> textures/items/ruby");
    check(plugin::normalize_java_to_bedrock_texture("assets/rpg/textures/block/ore.png", tex), "normalize custom java block texture");
    check(eq_bytes(tex, "textures/rpg/blocks/ore"), "custom java block -> textures/rpg/blocks/ore");
    check(!plugin::normalize_java_to_bedrock_texture("assets/rpg/textures/../secret.png", tex), "reject .. traversal java->bedrock");

    check(plugin::normalize_bedrock_to_java_texture("textures/items/ruby", "rpg", tex), "normalize bedrock item texture");
    check(eq_bytes(tex, "assets/rpg/textures/item/ruby.png"), "bedrock item -> assets/rpg/textures/item/ruby.png");
    check(!plugin::normalize_bedrock_to_java_texture("textures/../escape", "rpg", tex), "reject .. traversal bedrock->java");

    // Sound mapping round-trip
    var snd: u8[..64] = "";
    check(plugin::map_java_sound_to_bedrock("rpg", "sword.slash", snd), "map java sound -> bedrock");
    check(snd.len > 0, "mapped bedrock sound non-empty");
    var j_ns:  u8[..32] = "";
    var j_key: u8[..64] = "";
    check(plugin::map_bedrock_sound_to_java(snd, j_ns, j_key), "map bedrock sound -> java");
    check(eq_bytes(j_ns, "rpg") && eq_bytes(j_key, "sword.slash"), "sound round-trip preserves ns & key");

    // Lang key translation round-trip
    var lk: u8[..64] = "";
    check(plugin::translate_java_lang_key_to_bedrock("item.rpg.ruby_sword", lk), "translate java lang key -> bedrock");
    check(lk.len > 0, "bedrock lang key non-empty");
    var j_lk: u8[..64] = "";
    check(plugin::translate_bedrock_lang_key_to_java(lk, j_lk), "translate bedrock lang key -> java");
    check(eq_bytes(j_lk, "item.rpg.ruby_sword"), "lang key round-trip exact");

    // Model / Sound / Lang registration & duplicate conflict rejection
    let m0 = plugin::register_pack_model(plan, "rpg", "ruby_sword", "minecraft:diamond_sword", 1001, "rpg:item/ruby_sword", "attachables/rpg_ruby_sword.json");
    check(m0 == 0, "register pack model");
    check(plugin::find_pack_model_by_id(plan, "rpg", "ruby_sword") == 0, "find model by id");
    check(plugin::find_pack_model_by_cmd(plan, "minecraft:diamond_sword", 1001) == 0, "find model by base_item+CMD");
    check(plugin::register_pack_model(plan, "rpg", "other_sword", "minecraft:diamond_sword", 1001, "rpg:item/other", "attachables/other.json") == plugin::REG_ERR_DUPLICATE, "reject duplicate CMD conflict");
    check(plugin::register_pack_sound(plan, "rpg:sword.slash", "rpg.sword.slash", "sounds/rpg/slash", 1.0, 1.0) == 0, "register pack sound");
    check(plugin::register_pack_lang(plan, "item.rpg.ruby_sword", "Ruby Sword") == 0, "register pack lang");
}

fn main() {
    test_datapack_runtime();
    test_bedrock_script_runtime();
    test_pack_translator();
    var summary: u8[>..] = [];
    format(summary, "test_datapack_script_pack: ", g_pass, " passed, ", g_fail, " failed\n");
    print(summary);
    assert(g_fail == 0);
}
