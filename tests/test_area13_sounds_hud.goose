// Area 13 deterministic unit tests: Java 26.3 / Bedrock 26.66 sounds, sound categories,
// Wilderness Bound 26.3 block sound groups, particle IDs, entity animations, 128x128 maps,
// explorer map markers (abandoned_camp), and TUI protocol/MSPT/TPS banner formatting.

import std;
import binary;
import lw from "../src";
import lw.entity.sound;
import lw.protocol.codec;
import lw.protocol.resourcepack;
import lw.protocol.java_packets;
import lw.protocol.bedrock_packets;
import lw.server.tui;

fn str_has_sub(s: const u8[:], sub: const u8[:]) -> bool {
    if sub.len == 0 { return true; }
    if s.len < sub.len { return false; }
    let limit = s.len - sub.len + 1;
    for i in limit {
        var ok = true;
        for j in sub.len {
            if s[i + j] != sub[j] {
                ok = false;
                break;
            }
        }
        if ok { return true; }
    }
    return false;
}

fn test_sound_categories_and_events() {
    assert(sound::SOUND_CATEGORY_COUNT == 10);
    assert(sound::sound_category_id(sound::SoundCategory.Master) == 0);
    assert(sound::sound_category_id(sound::SoundCategory.Music) == 1);
    assert(sound::sound_category_id(sound::SoundCategory.Record) == 2);
    assert(sound::sound_category_id(sound::SoundCategory.Weather) == 3);
    assert(sound::sound_category_id(sound::SoundCategory.Block) == 4);
    assert(sound::sound_category_id(sound::SoundCategory.Hostile) == 5);
    assert(sound::sound_category_id(sound::SoundCategory.Neutral) == 6);
    assert(sound::sound_category_id(sound::SoundCategory.Player) == 7);
    assert(sound::sound_category_id(sound::SoundCategory.Ambient) == 8);
    assert(sound::sound_category_id(sound::SoundCategory.Voice) == 9);

    assert(sound::sound_category_name(sound::SoundCategory.Master) == "master");
    assert(sound::sound_category_name(sound::SoundCategory.Block) == "block");
    assert(sound::sound_category_name(sound::SoundCategory.Voice) == "voice");
    assert(sound::sound_category_id(sound::sound_category_from_name("hostile")) == 5);
    assert(sound::sound_category_id(sound::sound_category_from_name("ambient")) == 8);
    assert(sound::sound_category_id(sound::sound_category_from_name("voice")) == 9);

    assert(sound::SOUND_GENERIC_EXPLODE == "minecraft:entity.generic.explode");
    assert(sound::SOUND_DECORATED_POT_SHATTER == "minecraft:block.decorated_pot.shatter");
    assert(sound::SOUND_CAMPFIRE_CRACKLE == "minecraft:block.campfire.crackle");
    assert(sound::sound_for_kind("minecraft:zombie", sound::SoundKind.Ambient) == "minecraft:entity.zombie.ambient");
    assert(sound::sound_for_kind("minecraft:creeper", sound::SoundKind.Fuse) == "minecraft:entity.creeper.primed");
}

fn test_block_sound_groups_26_3() {
    // Wilderness Bound 26.3: poplar wood family -> Wood
    assert(sound::block_sound_group("minecraft:poplar_log") == sound::BlockSoundGroup.Wood);
    assert(sound::block_sound_group("minecraft:poplar_planks") == sound::BlockSoundGroup.Wood);
    assert(sound::block_sound_group("minecraft:poplar_stairs") == sound::BlockSoundGroup.Wood);
    assert(sound::block_sound_group("minecraft:poplar_slab") == sound::BlockSoundGroup.Wood);
    assert(sound::block_sound_group("minecraft:poplar_shelf") == sound::BlockSoundGroup.Wood);
    assert(sound::block_break_sound("minecraft:poplar_planks") == "minecraft:block.wood.break");
    assert(sound::block_place_sound("minecraft:poplar_planks") == "minecraft:block.wood.place");
    assert(sound::block_step_sound("minecraft:poplar_planks") == "minecraft:block.wood.step");

    // Poplar leaves & sapling -> Grass (not Wood)
    assert(sound::block_sound_group("minecraft:orange_poplar_leaves") == sound::BlockSoundGroup.Grass);
    assert(sound::block_sound_group("minecraft:poplar_sapling") == sound::BlockSoundGroup.Grass);
    assert(sound::block_break_sound("minecraft:orange_poplar_leaves") == "minecraft:block.grass.break");

    // Wilderness Bound 26.3: cushions & wool stairs/slabs -> Wool
    assert(sound::block_sound_group("minecraft:red_cushion") == sound::BlockSoundGroup.Wool);
    assert(sound::block_sound_group("white_cushion") == sound::BlockSoundGroup.Wool);
    assert(sound::block_sound_group("minecraft:blue_wool_stairs") == sound::BlockSoundGroup.Wool);
    assert(sound::block_sound_group("minecraft:green_wool_slab") == sound::BlockSoundGroup.Wool);
    assert(sound::block_break_sound("minecraft:red_cushion") == "minecraft:block.wool.break");
    assert(sound::block_place_sound("minecraft:red_cushion") == "minecraft:block.wool.place");
    assert(sound::block_step_sound("minecraft:red_cushion") == "minecraft:block.wool.step");

    // Wilderness Bound 26.3: straw_bed -> Straw (canonical grass break/place/step)
    assert(sound::block_sound_group("minecraft:straw_bed") == sound::BlockSoundGroup.Straw);
    assert(sound::block_sound_group("straw_bed") == sound::BlockSoundGroup.Straw);
    assert(sound::block_break_sound("minecraft:straw_bed") == "minecraft:block.grass.break");
    assert(sound::block_place_sound("minecraft:straw_bed") == "minecraft:block.grass.place");
    assert(sound::block_step_sound("minecraft:straw_bed") == "minecraft:block.grass.step");

    // Wilderness Bound 26.3: concrete stairs/slabs -> Stone; concrete powder -> Sand
    assert(sound::block_sound_group("minecraft:white_concrete_stairs") == sound::BlockSoundGroup.Stone);
    assert(sound::block_sound_group("minecraft:black_concrete_slab") == sound::BlockSoundGroup.Stone);
    assert(sound::block_break_sound("minecraft:white_concrete_stairs") == "minecraft:block.stone.break");
    assert(sound::block_place_sound("minecraft:black_concrete_slab") == "minecraft:block.stone.place");
    assert(sound::block_step_sound("minecraft:white_concrete_stairs") == "minecraft:block.stone.step");
    assert(sound::block_sound_group("minecraft:red_concrete_powder") == sound::BlockSoundGroup.Sand);

    // Decorated pot -> DecoratedPot
    assert(sound::block_sound_group("minecraft:decorated_pot") == sound::BlockSoundGroup.DecoratedPot);
    assert(sound::block_break_sound("minecraft:decorated_pot") == "minecraft:block.decorated_pot.break");
    assert(sound::block_place_sound("minecraft:decorated_pot") == "minecraft:block.decorated_pot.place");
    assert(sound::block_step_sound("minecraft:decorated_pot") == "minecraft:block.decorated_pot.step");
}

fn test_particle_and_animation_constants() {
    // Exact Java 26.3 particle_type protocol IDs from registries.json
    assert(sound::PARTICLE_CRIT == 13);
    assert(sound::PARTICLE_ENCHANTED_HIT == 25);
    assert(sound::PARTICLE_EXPLOSION == 30);
    assert(sound::PARTICLE_EXPLOSION_EMITTER == 29);
    assert(sound::PARTICLE_FLAME == 39);
    assert(sound::PARTICLE_VILLAGER_HAPPY == 53);
    assert(sound::PARTICLE_HEART == 55);
    assert(sound::PARTICLE_PORTAL == 70);
    assert(sound::PARTICLE_SMOKE == 72);
    assert(sound::PARTICLE_CAMPFIRE_COSY_SMOKE == 87);
    assert(sound::PARTICLE_CAMPFIRE_SIGNAL_SMOKE == 88);

    assert(sound::particle_name(sound::PARTICLE_CRIT) == "minecraft:crit");
    assert(sound::particle_name(sound::PARTICLE_ENCHANTED_HIT) == "minecraft:enchanted_hit");
    assert(sound::particle_name(sound::PARTICLE_EXPLOSION) == "minecraft:explosion");
    assert(sound::particle_name(sound::PARTICLE_EXPLOSION_EMITTER) == "minecraft:explosion_emitter");
    assert(sound::particle_name(sound::PARTICLE_FLAME) == "minecraft:flame");
    assert(sound::particle_name(sound::PARTICLE_VILLAGER_HAPPY) == "minecraft:happy_villager");
    assert(sound::particle_name(sound::PARTICLE_HEART) == "minecraft:heart");
    assert(sound::particle_name(sound::PARTICLE_PORTAL) == "minecraft:portal");
    assert(sound::particle_name(sound::PARTICLE_SMOKE) == "minecraft:smoke");
    assert(sound::particle_name(sound::PARTICLE_CAMPFIRE_COSY_SMOKE) == "minecraft:campfire_cosy_smoke");
    assert(sound::particle_name(sound::PARTICLE_CAMPFIRE_SIGNAL_SMOKE) == "minecraft:campfire_signal_smoke");

    assert(sound::particle_id_by_name("crit") == 13);
    assert(sound::particle_id_by_name("minecraft:enchanted_hit") == 25);
    assert(sound::particle_id_by_name("minecraft:explosion") == 30);
    assert(sound::particle_id_by_name("minecraft:explosion_emitter") == 29);
    assert(sound::particle_id_by_name("minecraft:flame") == 39);
    assert(sound::particle_id_by_name("minecraft:happy_villager") == 53);
    assert(sound::particle_id_by_name("minecraft:heart") == 55);
    assert(sound::particle_id_by_name("minecraft:portal") == 70);
    assert(sound::particle_id_by_name("minecraft:smoke") == 72);
    assert(sound::particle_id_by_name("minecraft:campfire_cosy_smoke") == 87);
    assert(sound::particle_id_by_name("minecraft:campfire_signal_smoke") == 88);
    assert(sound::particle_id_by_name("minecraft:nonexistent") == -1);

    // Entity animation IDs & Java -> Bedrock mapping
    assert(sound::ANIM_SWING_MAIN_HAND == 0);
    assert(sound::ANIM_WAKE_UP == 2);
    assert(sound::ANIM_SWING_OFF_HAND == 3);
    assert(sound::ANIM_CRITICAL_HIT == 4);
    assert(sound::ANIM_MAGIC_CRITICAL_HIT == 5);
    assert(sound::java_to_bedrock_anim(sound::ANIM_SWING_MAIN_HAND) == sound::BEDROCK_ANIM_SWING_ARM);
    assert(sound::java_to_bedrock_anim(sound::ANIM_SWING_OFF_HAND) == sound::BEDROCK_ANIM_SWING_ARM);
    assert(sound::java_to_bedrock_anim(sound::ANIM_WAKE_UP) == sound::BEDROCK_ANIM_WAKE_UP);
    assert(sound::java_to_bedrock_anim(sound::ANIM_CRITICAL_HIT) == sound::BEDROCK_ANIM_CRITICAL_HIT);
    assert(sound::java_to_bedrock_anim(sound::ANIM_MAGIC_CRITICAL_HIT) == sound::BEDROCK_ANIM_MAGIC_CRITICAL_HIT);
}

fn test_map_canvas_and_abandoned_camp_marker() {
    assert(sound::MAP_WIDTH == 128);
    assert(sound::MAP_HEIGHT == 128);
    assert(sound::MAP_PIXEL_COUNT == 16384);

    // Base color * 4 + shade
    let grass_base = sound::block_map_base_color("minecraft:grass_block");
    assert(grass_base == sound::MAP_COLOR_GRASS);
    assert(sound::map_color_byte(grass_base, sound::MAP_SHADE_NORMAL) == 5);
    assert(sound::map_color_byte(sound::MAP_COLOR_NONE, sound::MAP_SHADE_BRIGHT) == 0);
    assert(sound::block_map_base_color("minecraft:orange_poplar_leaves") == sound::MAP_COLOR_COLOR_ORANGE);
    assert(sound::block_map_base_color("minecraft:straw_bed") == sound::MAP_COLOR_COLOR_YELLOW);

    var canvas = sound::MapCanvas {};
    sound::map_init(canvas, 7, 1, 100, -200);
    assert(canvas.map_id == 7 && canvas.scale == 1 && canvas.center_x == 100 && canvas.center_z == -200);

    let px_color = sound::map_color_byte(sound::MAP_COLOR_WATER, sound::MAP_SHADE_BRIGHT);
    assert(sound::map_set_pixel(canvas, 0, 0, px_color));
    assert(sound::map_set_pixel(canvas, 127, 127, px_color));
    assert(!sound::map_set_pixel(canvas, -1, 0, px_color));
    assert(!sound::map_set_pixel(canvas, 128, 0, px_color));
    assert(!sound::map_set_pixel(canvas, 0, 128, px_color));
    assert(sound::map_get_pixel(canvas, 0, 0) == px_color);
    assert(sound::map_get_pixel(canvas, 127, 127) == px_color);
    assert(sound::map_get_pixel(canvas, 128, 0) == 0);

    // Explorer map marker for abandoned_camp
    // scale=1 -> blocks_per_px=2 -> ((160 - 100) * 2) / 2 = 60, ((-240 - (-200)) * 2) / 2 = -40
    assert(sound::map_add_abandoned_camp_marker(canvas, 160, -240));
    assert(canvas.markers.len == 1);
    let mk = canvas.markers[0];
    assert(mk.kind == sound::MapMarkerKind.AbandonedCamp);
    assert(sound::map_marker_type_id(mk.kind) == 34);
    assert(sound::map_marker_structure_id(mk.kind) == "minecraft:abandoned_camp");
    assert(mk.x == 60);
    assert(mk.z == -40);
    assert(mk.label == "Abandoned Camp");

    // Out-of-bounds marker clamps to [-128, 127]
    assert(sound::map_world_to_marker_coord(5000, 0, 0) == 127);
    assert(sound::map_world_to_marker_coord(-5000, 0, 0) == -128);
}

fn test_tui_banner_and_perf_stats() {
    var banner: u8[>..] = [];
    tui::format_protocol_banner(banner);
    assert(banner == "Java 26.3 (777) | Bedrock 26.66 (2225)");
    assert(!str_has_sub(banner, "2193"));
    assert(!str_has_sub(banner, "26.52"));
    assert(!str_has_sub(banner, "26.50"));

    // MSPT / TPS calculation: 20 ticks in 1_000_000_000 ns -> 50.0ms MSPT, 20.0 TPS
    var st = tui::State {};
    tui::update_perf(st, 0, 1000000000);
    tui::update_perf(st, 20, 2000000000);
    assert(st.mspt_x10 == 500);
    assert(st.tps_x10 == 200);

    var perf: u8[>..] = [];
    tui::format_perf_stats(st.mspt_x10, st.tps_x10, perf);
    assert(perf == "TPS 20.0 | MSPT 50.0ms");

    // Slow tick case: 10 ticks in 1_000_000_000 ns -> 100.0ms MSPT, 10.0 TPS
    tui::update_perf(st, 30, 3000000000);
    assert(st.mspt_x10 == 1000);
    assert(st.tps_x10 == 100);
    perf.clear();
    tui::format_perf_stats(st.mspt_x10, st.tps_x10, perf);
    assert(perf == "TPS 10.0 | MSPT 100.0ms");
}

fn test_live_resource_pack_serving() {
    resourcepack::clear_packs(resourcepack::g_packs);
    var payload: u8[>..] = [];
    for i in 300 { payload.push((i % 251) as u8); }

    let uuid = "11111111-2222-3333-4444-555555555555";
    let ver = "1.0.0";
    let url = "https://cdn.example.invalid/livingworld-pack.zip";
    resourcepack::register_pack(resourcepack::g_packs, uuid, ver, url, "LivingWorld Pack", payload, true);

    assert(resourcepack::g_packs.packs.len == 1);
    let idx = resourcepack::find_by_pack_id(resourcepack::g_packs, "11111111-2222-3333-4444-555555555555_1.0.0");
    assert(idx == 0);
    let pk = resourcepack::g_packs.packs[0];
    assert(pk.uuid_bytes[0] == 0x11 && pk.uuid_bytes[15] == 0x55);
    assert(pk.sha256.len == 64);
    assert(resourcepack::find_by_uuid_bytes(resourcepack::g_packs, pk.uuid_bytes) == 0);

    // Multi-chunk slicing (chunk size = 128 -> 3 chunks: 128, 128, 44)
    assert(resourcepack::chunk_count(pk.size, 128) == 3);
    var c0: u8[>..] = [];
    let off0, ok0 = resourcepack::slice_chunk(resourcepack::g_packs, 0, 0, 128, c0);
    assert(ok0 && off0 == 0 && c0.len == 128 && c0[0] == 0 && c0[127] == 127);
    var c2: u8[>..] = [];
    let off2, ok2 = resourcepack::slice_chunk(resourcepack::g_packs, 0, 2, 128, c2);
    assert(ok2 && off2 == 256 && c2.len == 44 && c2[0] == 5);

    // Java 26.3 (777) ResourcePackPush (CB_CFG=9) + ResourcePackResponse (SB_CFG=6) round-trip
    var jpush: u8[>..] = [];
    java_packets::encode_config_resource_pack_push(jpush, pk.uuid_bytes, pk.url, pk.sha256, pk.mandatory, pk.prompt);
    assert(jpush.len > 60 && str_has_sub(jpush, url));

    var jresp_body: u8[>..] = [];
    for k in 16 { jresp_body.push(pk.uuid_bytes[k]); }
    codec::write_i32(jresp_body, java_packets::RP_STATUS_SUCCESSFULLY_LOADED);
    let dec_uuid, dec_st, dec_ok = java_packets::decode_config_resource_pack_response(jresp_body);
    assert(dec_ok && dec_st == java_packets::RP_STATUS_SUCCESSFULLY_LOADED);
    assert(dec_uuid[0] == 0x11 && dec_uuid[15] == 0x55);

    // Bedrock 26.66 (2225) ResourcePacksInfo, ResourcePackStack, Downloading decode,
    // ResourcePackDataInfo (0x52), ResourcePackChunkRequest (0x54), ResourcePackChunkData (0x53)
    var binfo: u8[>..] = [];
    bedrock_packets::encode_resource_packs_info(binfo);
    assert(binfo.len > 40 && binfo[0] == bedrock_packets::RAK_GAME_BATCH);

    var bstack: u8[>..] = [];
    bedrock_packets::encode_resource_pack_stack(bstack);
    assert(bstack.len > 60 && bstack[0] == bedrock_packets::RAK_GAME_BATCH);
    var bstack_inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(bstack, bstack_inner));
    assert(str_has_sub(bstack_inner, "1.26.66"));
    assert(!str_has_sub(bstack_inner, "1.21."));

    // Client Downloading response (Protocol 2225 variant 1 + "downloading" + u16le count + pack_id)
    var dl_body: u8[>..] = [];
    codec::write_u32(dl_body, 1);
    codec::write_string(dl_body, "downloading");
    binary::write_u16le(dl_body, 1);
    codec::write_string(dl_body, "11111111-2222-3333-4444-555555555555_1.0.0");
    let dl_st, dl_ok = bedrock_packets::decode_resource_pack_client_response(dl_body);
    assert(dl_ok && dl_st == 1);
    var req_ids: u8[..64][>..] = [];
    assert(bedrock_packets::decode_resource_pack_downloading_ids(dl_body, req_ids));
    assert(req_ids.len == 1 && req_ids[0] == "11111111-2222-3333-4444-555555555555_1.0.0");

    // ResourcePackDataInfo (0x52) + ResourcePackChunkRequest (0x54) + ResourcePackChunkData (0x53)
    var dinfo: u8[>..] = [];
    bedrock_packets::encode_resource_pack_data_info(dinfo, req_ids[0], 128, 3, pk.size as u64, pk.sha256_raw);
    assert(dinfo.len > 40 && dinfo[0] == bedrock_packets::RAK_GAME_BATCH);

    var creq: u8[>..] = [];
    codec::write_string(creq, req_ids[0]);
    binary::write_i32le(creq, 2);
    var out_pid: u8[>..] = [];
    let req_ci, ok_creq = bedrock_packets::decode_resource_pack_chunk_request(creq, out_pid);
    assert(ok_creq && req_ci == 2 && out_pid == req_ids[0]);

    var cdata: u8[>..] = [];
    bedrock_packets::encode_resource_pack_chunk_data(cdata, out_pid, req_ci, off2, c2);
    assert(cdata.len > 50 && cdata[0] == bedrock_packets::RAK_GAME_BATCH);

    // Clean up global pack registry so downstream tests see default empty state
    resourcepack::clear_packs(resourcepack::g_packs);
    assert(resourcepack::g_packs.packs.len == 0);
}

fn run_all() {
    test_sound_categories_and_events();
    test_block_sound_groups_26_3();
    test_particle_and_animation_constants();
    test_map_canvas_and_abandoned_camp_marker();
    test_tui_banner_and_perf_stats();
    test_live_resource_pack_serving();
    print("[PASS] test_area13_sounds_hud");
}

fn main() {
    run_all();
}
