// Area 13 deterministic unit tests: Java 26.3 / Bedrock 26.66 sounds, sound categories,
// Wilderness Bound 26.3 block sound groups, particle IDs, entity animations, 128x128 maps,
// explorer map markers (abandoned_camp), and TUI protocol/MSPT/TPS banner formatting.

import std;
import binary;
import os;
import lw from "../src";
import lw.core.config;
import lw.core.net;
import lw.entity.mob;
import lw.entity.player;
import lw.entity.sound;
import lw.gameplay.blocks;
import lw.gameplay.combat;
import lw.gameplay.item;
import lw.world.world;
import lw.protocol.codec;
import lw.protocol.resourcepack;
import lw.protocol.resourcepack_auto;
import lw.protocol.resourcepack_cooldown;
import lw.protocol.java_packets;
import lw.protocol.bedrock_packets;
import lw.protocol.bedrock;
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
    assert(sound::SOUND_CATEGORY_COUNT == 11);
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
    assert(sound::sound_category_id(sound::SoundCategory.Ui) == 10);

    assert(sound::sound_category_name(sound::SoundCategory.Master) == "master");
    assert(sound::sound_category_name(sound::SoundCategory.Block) == "block");
    assert(sound::sound_category_name(sound::SoundCategory.Voice) == "voice");
    assert(sound::sound_category_name(sound::SoundCategory.Ui) == "ui");
    assert(sound::sound_category_id(sound::sound_category_from_name("hostile")) == 5);
    assert(sound::sound_category_id(sound::sound_category_from_name("ambient")) == 8);
    assert(sound::sound_category_id(sound::sound_category_from_name("voice")) == 9);
    assert(sound::sound_category_id(sound::sound_category_from_name("ui")) == 10);

    assert(sound::SOUND_GENERIC_EXPLODE == "minecraft:entity.generic.explode");
    assert(sound::SOUND_DECORATED_POT_SHATTER == "minecraft:block.decorated_pot.shatter");
    assert(sound::SOUND_CAMPFIRE_CRACKLE == "minecraft:block.campfire.crackle");
    assert(sound::sound_for_kind("minecraft:zombie", sound::SoundKind.Ambient) == "minecraft:entity.zombie.ambient");
    assert(sound::sound_for_kind("minecraft:zombie", sound::SoundKind.Attack) == "");
    assert(sound::sound_for_kind("minecraft:drowned", sound::SoundKind.Attack) == "");
    assert(sound::sound_for_kind("minecraft:spider", sound::SoundKind.Attack) == "");
    assert(sound::sound_for_kind("minecraft:iron_golem", sound::SoundKind.Attack) == "minecraft:entity.iron_golem.attack");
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

    // Command history navigation (Up/Down arrow + draft preservation + consecutive dedupe)
    tui::push_history(st, "time set day");
    tui::push_history(st, "time set day"); // consecutive duplicate ignored
    tui::push_history(st, "weather clear");
    assert(st.history.len == 2);
    st.input.clear();
    st.input.append("op Al");
    tui::history_up(st);
    assert(st.input == "weather clear");
    tui::history_up(st);
    assert(st.input == "time set day");
    tui::history_up(st);
    assert(st.input == "time set day"); // clamped at oldest
    tui::history_down(st);
    assert(st.input == "weather clear");
    tui::history_down(st);
    assert(st.input == "op Al"); // restores draft input
    assert(st.history_idx == -1);

    // Bedrock Protocol 2225 i18n TextPacket translation encoding
    var i18n_params: u8[..64][..4] = [];
    var p0:          u8[..64]      = "1000";
    i18n_params.push(p0);
    var tr_batch: u8[>..] = [];
    bedrock_packets::encode_text_translation(tr_batch, "commands.time.set", i18n_params);
    var tr_raw: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(tr_batch, tr_raw));
    let tr_id, tr_off, tr_len, _, ok_tr = bedrock_packets::unwrap_game_batch_at(tr_raw, 0);
    assert(ok_tr && tr_id == bedrock_packets::PK_TEXT);
    let tr_body = tr_raw[tr_off..tr_off + tr_len];
    assert(tr_body[0] == 1); // NeedsTranslation = true
    assert(tr_body[1] == bedrock_packets::TEXT_CAT_PARAM);
    assert(tr_body[2] == bedrock_packets::TEXT_TYPE_TRANSLATION);
    let tr_key, n_tk, ok_tk = codec::read_string(tr_body, 3, 128);
    assert(ok_tk && tr_key == "commands.time.set");
    let tr_cnt, n_tc, ok_tc = codec::read_i32(tr_body, 3 + n_tk);
    assert(ok_tc && tr_cnt == 1);
    let tr_p0, _, ok_p0 = codec::read_string(tr_body, 3 + n_tk + n_tc, 128);
    assert(ok_p0 && tr_p0 == "1000");
}

fn assert_invalid_pack_response(body: const u8[:]) {
    let _, ok = bedrock_packets::decode_resource_pack_client_response(body);
    assert(!ok);
    var ids:      u8[..64][>..] = [];
    var sentinel: u8[..64]      = "existing";
    ids.push(sentinel);
    assert(!bedrock_packets::decode_resource_pack_downloading_ids(body, ids));
    assert(ids.len == 1 && ids[0] == "existing");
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
    // Verify PackUUID in ResourcePacksInfo uses Bedrock mce::UUID wire order (MSB u64le + LSB u64le)
    var binfo_inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(binfo, binfo_inner));
    let rpi_id, rpi_off, rpi_len, _, rpi_ok = bedrock_packets::unwrap_game_batch_at(binfo_inner, 0);
    assert(rpi_ok && rpi_id == bedrock_packets::PK_RESOURCE_PACKS_INFO && rpi_len > 38);
    let rpi_body = binfo_inner[rpi_off..rpi_off + rpi_len];
    // Header: 4 bools + 16-byte WorldTemplateUUID + 1-byte empty WorldTemplateVersion + 1-byte VarUInt32(1) = 22 bytes
    assert(rpi_body[21] == 1);
    // UUID "11111111-2222-3333-4444-555555555555" -> MSB u64le ends with 0x11 and starts with 0x33, LSB u64le starts with 0x55 and ends with 0x44
    assert(rpi_body[22] == 0x33 && rpi_body[29] == 0x11 && rpi_body[30] == 0x55 && rpi_body[37] == 0x44);

    var bstack: u8[>..] = [];
    bedrock_packets::encode_resource_pack_stack(bstack);
    assert(bstack.len > 20 && bstack[0] == bedrock_packets::RAK_GAME_BATCH);
    var bstack_inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(bstack, bstack_inner));
    assert(str_has_sub(bstack_inner, "11111111-2222-3333-4444-555555555555"));
    assert(!str_has_sub(bstack_inner, "1.21."));

    // Client Downloading response (Protocol 2225 Cereal: VarUInt32(1) + "downloading" + VarUInt32(count) + pack_id)
    var dl_body: u8[>..] = [];
    codec::write_u32(dl_body, 1);
    codec::write_string(dl_body, "downloading");
    codec::write_u32(dl_body, 1);
    codec::write_string(dl_body, "11111111-2222-3333-4444-555555555555_1.0.0");
    let dl_st, dl_ok = bedrock_packets::decode_resource_pack_client_response(dl_body);
    assert(dl_ok && dl_st == 1);
    var req_ids: u8[..64][>..] = [];
    assert(bedrock_packets::decode_resource_pack_downloading_ids(dl_body, req_ids));
    assert(req_ids.len == 1 && req_ids[0] == "11111111-2222-3333-4444-555555555555_1.0.0");
    assert(resourcepack::find_by_pack_id(resourcepack::g_packs, "11111111-2222-3333-4444-555555555555_1.0.0") == 0);
    assert(resourcepack::find_by_pack_id(resourcepack::g_packs, "11111111-2222-3333-4444-555555555555") == 0);
    var ver_reg = resourcepack::Registry {};
    resourcepack::register_pack(ver_reg, "22222222-3333-4444-5555-666666666666", "1.0.0_rc1", url, "Underscore Ver", payload, false);
    assert(resourcepack::find_by_pack_id(ver_reg, "22222222-3333-4444-5555-666666666666_1.0.0_rc1") == 0);
    assert(resourcepack::find_by_pack_id(ver_reg, "22222222-3333-4444-5555-666666666666_1.0.0_rc2") == -1);

    // Pre-Cereal u16le count is obsolete. Reject it without partial output.
    var dl_legacy: u8[>..] = [];
    codec::write_u32(dl_legacy, 1);
    codec::write_string(dl_legacy, "downloading");
    binary::write_u16le(dl_legacy, 1);
    codec::write_string(dl_legacy, "11111111-2222-3333-4444-555555555555_1.0.0");
    assert_invalid_pack_response(dl_legacy);
    dl_legacy[13] = 2; // First legacy ID valid, second missing.
    assert_invalid_pack_response(dl_legacy);

    // Independent literal Cereal vector (selector, name length, name,
    // count, pack lengths/bytes), not generated by the decoder's codec.
    var dl_two: u8[>..] = [1, 11];
    dl_two.append("downloading");
    var dl_two_tail: u8[>..] = [2, 1, 65, 1, 66];
    dl_two.append(dl_two_tail);
    var two_ids: u8[..64][>..] = [];
    assert(bedrock_packets::decode_resource_pack_downloading_ids(dl_two, two_ids));
    assert(two_ids.len == 2 && two_ids[0] == "A" && two_ids[1] == "B");
    for n in dl_two.len { assert_invalid_pack_response(dl_two[..n]); }
    dl_two.push(0);
    assert_invalid_pack_response(dl_two);

    // Local pack count and ID length limits: keep the existing 32/64 bounds.
    var max_list: u8[>..] = [1, 11];
    max_list.append("downloading");
    max_list.push(32);
    for _ in 32 {
        max_list.push(64);
        for _ in 64 { max_list.push(65); }
    }
    var max_ids: u8[..64][>..] = [];
    assert(bedrock_packets::decode_resource_pack_downloading_ids(max_list, max_ids));
    assert(max_ids.len == 32 && max_ids[31].len == 64);
    max_list[13] = 33;
    assert_invalid_pack_response(max_list);
    max_list[13] = 0;
    assert_invalid_pack_response(max_list);
    max_list[13] = 32;
    max_list[14] = 65;
    assert_invalid_pack_response(max_list);
    max_list[14] = 0;
    assert_invalid_pack_response(max_list);

    // Noncanonical/overflowing VarUInt32 values cannot wrap into a valid tag,
    // count or length. No legacy bare status byte may advance the handshake.
    var bare_status: u8[>..] = [4];
    assert_invalid_pack_response(bare_status);
    var overlong_tag: u8[>..] = [0x80, 0, 6, 99, 97, 110, 99, 101, 108];
    assert_invalid_pack_response(overlong_tag);
    var overlong_name: u8[>..] = [0, 0x86, 0];
    overlong_name.append("cancel");
    assert_invalid_pack_response(overlong_name);
    var overlong_count: u8[>..] = [1, 11];
    overlong_count.append("downloading");
    var overlong_count_tail: u8[>..] = [0x81, 0x80, 0x80, 0x80, 0x10, 1, 65];
    overlong_count.append(overlong_count_tail);
    assert_invalid_pack_response(overlong_count);
    var overlong_length: u8[>..] = [1, 11];
    overlong_length.append("downloading");
    var overlong_length_tail: u8[>..] = [1, 0x81, 0, 65];
    overlong_length.append(overlong_length_tail);
    assert_invalid_pack_response(overlong_length);

    // All non-list alternatives require the matching name and exact EOF.
    var cancel_body: u8[>..] = [0, 6];
    cancel_body.append("cancel");
    let cancel_st, cancel_ok = bedrock_packets::decode_resource_pack_client_response(cancel_body);
    assert(cancel_ok && cancel_st == 0);
    cancel_body[0] = 3;
    assert_invalid_pack_response(cancel_body);
    cancel_body[0] = 0;
    cancel_body.push(0);
    assert_invalid_pack_response(cancel_body);
    var finished_body: u8[>..] = [2, 19];
    finished_body.append("downloadingfinished");
    let finished_st, finished_ok = bedrock_packets::decode_resource_pack_client_response(finished_body);
    assert(finished_ok && finished_st == 2);
    var stack_body: u8[>..] = [3, 25];
    stack_body.append("resourcepackstackfinished");
    let stack_st, stack_ok = bedrock_packets::decode_resource_pack_client_response(stack_body);
    assert(stack_ok && stack_st == 3);
    stack_body.push(0);
    assert_invalid_pack_response(stack_body);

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

fn test_footstep_sounds_and_cadence() {
    // Java 26.3 & Bedrock 1.26.66 step sound parity across core and extended materials
    assert(sound::block_step_sound("minecraft:grass_block") == "minecraft:block.grass.step");
    assert(sound::bedrock_block_step_sound("minecraft:grass_block") == "step.grass");
    assert(sound::block_step_sound("minecraft:stone") == "minecraft:block.stone.step");
    assert(sound::bedrock_block_step_sound("minecraft:stone") == "step.stone");
    assert(sound::block_step_sound("minecraft:sandstone") == "minecraft:block.stone.step");
    assert(sound::block_step_sound("minecraft:sand") == "minecraft:block.sand.step");
    assert(sound::bedrock_block_step_sound("minecraft:sand") == "step.sand");
    assert(sound::block_step_sound("minecraft:oak_stairs") == "minecraft:block.wood.step");
    assert(sound::bedrock_block_step_sound("minecraft:spruce_slab") == "step.wood");
    assert(sound::block_step_sound("minecraft:gravel") == "minecraft:block.gravel.step");
    assert(sound::bedrock_block_step_sound("minecraft:dirt") == "step.gravel");
    assert(sound::bedrock_block_step_sound("minecraft:podzol") == "step.gravel");
    assert(sound::block_step_sound("minecraft:snow_block") == "minecraft:block.snow.step");
    assert(sound::bedrock_block_step_sound("minecraft:snow_block") == "step.snow");
    assert(sound::bedrock_block_step_sound("minecraft:white_wool") == "step.cloth");
    assert(sound::block_step_sound("minecraft:deepslate") == "minecraft:block.deepslate.step");
    assert(sound::bedrock_block_step_sound("minecraft:deepslate") == "step.deepslate");
    assert(sound::block_step_sound("minecraft:nether_bricks") == "minecraft:block.nether_bricks.step");
    assert(sound::bedrock_block_step_sound("minecraft:nether_bricks") == "step.nether_brick");
    assert(sound::block_step_sound("minecraft:tuff") == "minecraft:block.tuff.step");
    assert(sound::bedrock_block_step_sound("minecraft:tuff") == "step.tuff");
    assert(sound::block_step_sound("minecraft:calcite") == "minecraft:block.calcite.step");
    assert(sound::bedrock_block_step_sound("minecraft:calcite") == "step.calcite");
    assert(sound::block_step_sound("minecraft:amethyst_block") == "minecraft:block.amethyst_block.step");
    assert(sound::bedrock_block_step_sound("minecraft:amethyst_block") == "step.amethyst_block");
    assert(sound::block_step_sound("minecraft:scaffolding") == "minecraft:block.scaffolding.step");
    assert(sound::bedrock_block_step_sound("minecraft:scaffolding") == "step.scaffolding");
    assert(sound::block_step_sound("minecraft:ladder") == "minecraft:block.ladder.step");
    assert(sound::bedrock_block_step_sound("minecraft:ladder") == "step.ladder");
    assert(sound::block_step_sound("minecraft:soul_sand") == "minecraft:block.soul_sand.step");
    assert(sound::bedrock_block_step_sound("minecraft:soul_sand") == "step.soul_sand");

    // Step cadence accumulator (~1.67 blocks) and suppression states
    var p = player::Player {};
    assert(!player::advance_step_distance(p, 0.0, 0.0, 1.0, 0.0, true));
    assert(player::advance_step_distance(p, 1.0, 0.0, 1.8, 0.0, true));
    // Airborne, sneaking, flying, swimming, spectator, and teleports do not emit steps
    p.step_dist = 1.6;
    assert(!player::advance_step_distance(p, 0.0, 0.0, 1.0, 0.0, false));
    p.sneaking = true;
    assert(!player::advance_step_distance(p, 0.0, 0.0, 1.0, 0.0, true));
    p.sneaking = false;
    p.flying = true;
    assert(!player::advance_step_distance(p, 0.0, 0.0, 1.0, 0.0, true));
    p.flying = false;
    p.gamemode = 3;
    assert(!player::advance_step_distance(p, 0.0, 0.0, 1.0, 0.0, true));
    p.gamemode = 0;
    assert(!player::advance_step_distance(p, 0.0, 0.0, 10.0, 0.0, true)); // teleport ignored

    // Supporting block lookup under player feet
    var w = world::World {};
    world::init(w, config::WorldConfig {}, 42);
    world::set_block(w, 4, 63, 4, blocks::GRASS_BLOCK);
    assert(player::step_block_under_feet(w, 4.5, 64.0, 4.5) == blocks::GRASS_BLOCK);
    world::set_block(w, 4, 63, 4, blocks::AIR);
    world::set_block(w, 4, 62, 4, blocks::AIR);
    assert(player::step_block_under_feet(w, 4.5, 64.0, 4.5) == blocks::AIR);
}

fn test_bedrock_attack_cooldown_hud_and_pack() {
    // 1. Vanilla Java attack cooldown progress & 16-step quantization
    let sw0 = combat::attack_cooldown_progress(0, "minecraft:diamond_sword");
    let sw6 = combat::attack_cooldown_progress(6, "minecraft:diamond_sword");
    let sw12 = combat::attack_cooldown_progress(12, "minecraft:diamond_sword");
    assert(sw0 > 0.0 && sw0 < 0.1);
    assert(sw6 > 0.5 && sw6 < 0.6);
    assert(sw12 >= 1.0);
    assert(combat::attack_cooldown_step(sw0, 16) == 0);
    assert(combat::attack_cooldown_step(sw6, 16) == 8);
    assert(combat::attack_cooldown_step(sw12, 16) == 16);

    // The visual HUD samples at zero partial tick and can fill all 16 pixels
    // before the separate ready state. Combat strength retains its own formula.
    let sword_id = item::id_by_name("minecraft:diamond_sword");
    assert(bedrock_proto::cooldown_hud_progress(0, sword_id) == 0.0);
    assert(bedrock_proto::cooldown_hud_width(0.0) == 0);
    assert(bedrock_proto::cooldown_hud_width(0.5) == 8);
    assert(bedrock_proto::cooldown_hud_width(0.99) == 16);

    let ax0 = combat::attack_cooldown_progress(0, "minecraft:wooden_axe");
    let ax12 = combat::attack_cooldown_progress(12, "minecraft:wooden_axe");
    let ax25 = combat::attack_cooldown_progress(25, "minecraft:wooden_axe");
    assert(ax0 > 0.0 && ax0 < 0.05);
    assert(ax12 >= 0.49 && ax12 <= 0.51);
    assert(ax25 >= 1.0);

    let fist0 = combat::attack_cooldown_progress(0, "");
    let fist5 = combat::attack_cooldown_progress(5, "");
    assert(fist0 >= 0.09 && fist0 <= 0.11);
    assert(fist5 >= 1.0);

    // The experimental projection is numerical only; no marker transport.
    for step in 17 {
        assert(bedrock_proto::cooldown_hud_width((step + 0.25) / 17.0) == step);
    }

    // 2b. Vanilla Java crosshair living-entity raycast (3.0 reach Survival, 5.0 Creative)
    var pmgr = player::Manager {};
    var p_aim = player::Player {
        entity_id: 100,
        x:         0.0,
        y:         64.0,
        z:         0.0,
        yaw:       0.0, // looking along +Z
        pitch:     0.0,
        gamemode:  0,
        health:    20.0,
        alive:     true,
        online:    true,
    };
    pmgr.players.push(p_aim);
    var mobs = mob::Store {};
    mobs.mobs.push(mob::MobEntity {
        entity_id: 200,
        kind:      mob::MobKind.Zombie,
        species:   mob::MOB_ZOMBIE,
        x:         0.0,
        y:         64.0,
        z:         2.5,
        alive:     true,
        health:    20.0,
    });
    assert(bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    // Looking away (-Z) must not trigger full-target indicator
    pmgr.players[0].yaw = 180.0;
    assert(!bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    pmgr.players[0].yaw = 0.0;
    // Out of 3.0 survival reach, but inside 5.0 creative reach
    mobs.mobs[0].z = 4.2;
    assert(!bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    pmgr.players[0].gamemode = 1;
    assert(bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    // Dead mob must not trigger indicator
    mobs.mobs[0].alive = false;
    assert(!bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    // Another alive online player in reach triggers indicator; spectator does not
    pmgr.players[0].gamemode = 0;
    pmgr.players.push(player::Player {
        entity_id: 101,
        x:         0.0,
        y:         64.0,
        z:         2.0,
        gamemode:  0,
        health:    20.0,
        alive:     true,
        online:    true,
    });
    assert(bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    pmgr.players[1].gamemode = 3;
    assert(!bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    // Mounted player must not trigger full-target indicator on their own mount
    mobs.mobs[0].alive = true;
    mobs.mobs[0].z = 2.0;
    assert(bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    pmgr.players[0].riding_entity_id = 200;
    assert(!bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    pmgr.players[0].riding_entity_id = 0;
    // Solid block between player and mob occludes full-target indicator
    var w_aim = world::World {};
    world::init(w_aim, config::WorldConfig { world_type: "superflat", persistence: false }, 1);
    assert(bedrock_proto::crosshair_aiming_living_entity_in_world(pmgr.players[0], 0, pmgr, mobs, w_aim));
    world::set_block(w_aim, 0, 65, 1, 1);
    assert(!bedrock_proto::crosshair_aiming_living_entity_in_world(pmgr.players[0], 0, pmgr, mobs, w_aim));
    mobs.mobs[0].alive = false;

    // 2c. Attack speed status effects (Haste +10%/lvl, Mining Fatigue -10%/lvl) and HUD projection
    pmgr.players[0].selected_slot = 0;
    pmgr.players[0].inventory[0] = item::ItemStack { item_id: sword_id, count: 1 };
    pmgr.players[0].attack_ticks = 10;
    // Baseline diamond sword period = 12.5 ticks -> 10/12.5 = 0.8 -> step 13
    assert(abs(player::attack_speed_multiplier(pmgr.players[0]) - 1.0) < 0.0001);
    assert(abs(player::attack_cooldown_period_for_item(pmgr.players[0], sword_id) - 12.5) < 0.0001);
    assert(bedrock_proto::desired_cooldown_hud_step(pmgr.players[0], 0, pmgr, mobs) == 13);
    // Haste II (amp=1 -> 1.2x speed -> period 10.4167 ticks) -> 10/10.4167 = 0.96 -> step 16
    let _ = player::apply_effect(pmgr.players[0], player::EFFECT_HASTE, 1, 200);
    assert(abs(player::attack_speed_multiplier(pmgr.players[0]) - 1.2) < 0.0001);
    assert(bedrock_proto::desired_cooldown_hud_step(pmgr.players[0], 0, pmgr, mobs) == 16);
    // Mining Fatigue I (amp=0 -> 0.9x speed -> period 13.8889 ticks) -> 10/13.8889 = 0.72 -> step 12
    player::clear_effects(pmgr.players[0]);
    let _ = player::apply_effect(pmgr.players[0], player::EFFECT_MINING_FATIGUE, 0, 200);
    assert(abs(player::attack_speed_multiplier(pmgr.players[0]) - 0.9) < 0.0001);
    assert(bedrock_proto::desired_cooldown_hud_step(pmgr.players[0], 0, pmgr, mobs) == 12);
    // Mining Fatigue X (amp=9 -> 0.0x speed) -> progress stays 0.0, multiplier 0.2, step 0
    player::clear_effects(pmgr.players[0]);
    let _ = player::apply_effect(pmgr.players[0], player::EFFECT_MINING_FATIGUE, 9, 200);
    assert(player::attack_speed_multiplier(pmgr.players[0]) == 0.0);
    assert(player::attack_cooldown_strength_for_item(pmgr.players[0], sword_id) == 0.0);
    assert(abs(player::attack_cooldown_multiplier_for_item(pmgr.players[0], sword_id) - 0.2) < 0.0001);
    assert(bedrock_proto::desired_cooldown_hud_step(pmgr.players[0], 0, pmgr, mobs) == 0);
    player::clear_effects(pmgr.players[0]);
    // Spectator, sleeping, and dead players always hide the cooldown indicator (-1)
    pmgr.players[0].gamemode = 3;
    assert(bedrock_proto::desired_cooldown_hud_step(pmgr.players[0], 0, pmgr, mobs) == -1);
    pmgr.players[0].gamemode = 0;
    pmgr.players[0].sleeping = true;
    assert(bedrock_proto::desired_cooldown_hud_step(pmgr.players[0], 0, pmgr, mobs) == -1);
    pmgr.players[0].sleeping = false;
    pmgr.players[0].alive = false;
    assert(bedrock_proto::desired_cooldown_hud_step(pmgr.players[0], 0, pmgr, mobs) == -1);
    pmgr.players[0].alive = true;

    // 2d. Bedrock hotbar item change resets attack_ticks only for the selected slot
    var b_srv = bedrock_proto::Server {};
    b_srv.peers.push(bedrock_proto::BedrockPeer { active: true, player_idx: 0 });
    pmgr.players[0].attack_ticks = 15;
    bedrock_proto::set_bedrock_slot(b_srv, 0, pmgr, 0, 1, item::ItemStack { item_id: item::ITEM_WOODEN_AXE, count: 1 });
    assert(pmgr.players[0].attack_ticks == 15);
    bedrock_proto::set_bedrock_slot(b_srv, 0, pmgr, 0, 0, item::ItemStack { item_id: item::ITEM_WOODEN_AXE, count: 1 });
    assert(pmgr.players[0].attack_ticks == 0);

    // 2e. Respawn resets attack_ticks; spectator pauses attack_ticks progression
    pmgr.players[0].attack_ticks = 15;
    player::respawn(pmgr.players[0], 0.0, 64.0, 0.0);
    assert(pmgr.players[0].attack_ticks == 0);
    pmgr.players[0].gamemode = 3;
    pmgr.players[0].attack_ticks = 7;
    player::tick_all_with_rules(pmgr, 2, true);
    assert(pmgr.players[0].attack_ticks == 7);
    pmgr.players[0].gamemode = 0;
    player::tick_all_with_rules(pmgr, 2, true);
    assert(pmgr.players[0].attack_ticks == 8);

    // 3. The actual 2225 Text tip variant. It cannot be a system/chat or title packet.
    var tip_batch: u8[>..] = [];
    bedrock_packets::encode_text_tip(tip_batch, "Normal tip");
    var tip_inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(tip_batch, tip_inner));
    let tip_id, tip_off, tip_len, _, tip_ok = bedrock_packets::unwrap_game_batch_at(tip_inner, 0);
    assert(tip_ok && tip_id == bedrock_packets::PK_TEXT);
    let tip = tip_inner[tip_off..tip_off + tip_len];
    // Mojang MessageOnly selector, native tip, XUID, platform ID, absent filter.
    let expected: u8[] = [0, 0, 5, 10, 78, 111, 114, 109, 97, 108, 32, 116, 105, 112, 0, 0, 0];
    assert(tip == expected);

    // The native actionbar still carries its original text and durations.
    var title_batch: u8[>..] = [];
    bedrock_packets::encode_set_title(title_batch, bedrock_packets::TITLE_ACTIONBAR, "Normal actionbar", 0, 4, 0);
    var inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(title_batch, inner));
    let pk_id, off, blen, _, ok_u = bedrock_packets::unwrap_game_batch_at(inner, 0);
    assert(ok_u && pk_id == bedrock_packets::PK_SET_TITLE && blen > 0);
    let body = inner[off..off + blen];
    let act, n1, ok1 = codec::read_zigzag32(body, 0);
    assert(ok1 && act == bedrock_packets::TITLE_ACTIONBAR);
    let txt, n2, ok2 = codec::read_string(body, n1, 128);
    assert(ok2 && txt == "Normal actionbar");
    let fi, n3, ok3 = codec::read_zigzag32(body, n1 + n2);
    let st, n4, ok4 = codec::read_zigzag32(body, n1 + n2 + n3);
    let fo, _, ok5 = codec::read_zigzag32(body, n1 + n2 + n3 + n4);
    assert(ok3 && ok4 && ok5 && fi == 0 && st == 4 && fo == 0);

    // 4. Generated optional Bedrock-only cooldown archive; exercise both the
    // normal pack loader and the automatic conversion exclusion.
    var local_reg = resourcepack::Registry {};
    assert(!resourcepack::load_bedrock_pack_dir(local_reg, "packs/does_not_exist", false));
    assert(local_reg.packs.len == 0);
    var auto_entry = config::ResourcePackConfig {};
    config::copy_limited128(auto_entry.path, resourcepack::COOLDOWN_PACK_PATH);
    resourcepack::prepare_local_pack(local_reg, auto_entry, "http://127.0.0.1:25567");
    assert(local_reg.packs.len == 0);
    let candidate_primary = ".cache/bedrock-cooldown-v2/livingworld_bedrock_cooldown.mcpack";
    let candidate_wt = "../../bedrock-cooldown-v2/livingworld_bedrock_cooldown.mcpack";
    var chunk0:        u8[>..] = [];
    var candidate_buf: u8[>..] = [];
    var has_cached_archive = false;
    if read_file(candidate_primary, chunk0) {
        candidate_buf.append(candidate_primary);
        has_cached_archive = true;
    } else if read_file(candidate_wt, chunk0) {
        candidate_buf.append(candidate_wt);
        has_cached_archive = true;
    }
    if has_cached_archive {
        config::copy_limited128(auto_entry.path, candidate_buf);
        resourcepack::prepare_local_pack(local_reg, auto_entry, "http://127.0.0.1:25567");
        assert(local_reg.packs.len == 0);
        // Inspect the historical archive without registering it. All public
        // pack loaders and direct registration must reject its identity.
        assert(resourcepack::is_reserved_cooldown_archive(chunk0));
        var digest: u8[>..] = [];
        net::sha256_hex(chunk0, digest);
        assert(digest == resourcepack::COOLDOWN_PACK_SHA256);
        assert(!resourcepack::load_bedrock_pack_zip(local_reg, candidate_buf, false));
        assert(!resourcepack::register_native_bedrock_zip(local_reg, chunk0, "", false));
    } else {
        // Clean CI runners do not carry gitignored .cache/ archives; still verify direct quarantine.
        chunk0.append("PK\x03\x04");
    }
    resourcepack::register_bytes(local_reg, resourcepack::COOLDOWN_PACK_UUID, "1.0.5", chunk0, false);
    resourcepack::register_bytes(local_reg, "7C2F4B8E-91D4-4E6A-B5C3-2A8F0D1E9B47", "1.0.1", chunk0, false);
    assert(!resourcepack::register_java_pack(local_reg, resourcepack::COOLDOWN_PACK_UUID, "1.0.5", "https://example.invalid/p.zip", "", "", false));
    assert(local_reg.packs.len == 0 && local_reg.blob.len == 0);
    if has_cached_archive {
        // Valid ZIP Local File Header magic (PK\x03\x04), manifest, HUD and three image assets.
        assert(chunk0[0] == 0x50 && chunk0[1] == 0x4B && chunk0[2] == 0x03 && chunk0[3] == 0x04);
        assert(str_has_sub(chunk0, "manifest.json"));
        assert(str_has_sub(chunk0, "ui/hud_screen.json"));
        assert(str_has_sub(chunk0, "textures/ui/livingworld_cooldown/background.png"));
        assert(str_has_sub(chunk0, "textures/ui/livingworld_cooldown/progress.png"));
        assert(str_has_sub(chunk0, "textures/ui/livingworld_cooldown/full.png"));
        assert(!str_has_sub(chunk0, "font/glyph_E0.png"));
        assert(!str_has_sub(chunk0, "pack.mcmeta"));
        assert(!str_has_sub(chunk0, "hud_actionbar_text"));
        assert(str_has_sub(chunk0, "LWCD:off"));
    }
}

fn assert_boss_event_layout(
    pkt:          const u8[:],
    want_uid:     i64,
    want_type:    u8,
    want_title:   const u8[:],
    want_health:  f32,
    want_color:   u8,
    want_overlay: u8,
) {
    var inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(pkt, inner));
    let pk_id, off, blen, _, ok_u = bedrock_packets::unwrap_game_batch_at(inner, 0);
    assert(ok_u && pk_id == bedrock_packets::PK_BOSS_EVENT && pk_id == 0x4A && blen > 0);
    let body = inner[off..off + blen];

    let uid, n1, ok1 = codec::read_zigzag64(body, 0);
    assert(ok1 && uid == want_uid);
    assert(n1 < body.len);
    assert(body[n1] == want_type);

    let title, n2, ok2 = codec::read_string(body, n1 + 1, 128);
    assert(ok2 && title == want_title);

    let filtered, n3, ok3 = codec::read_string(body, n1 + 1 + n2, 128);
    assert(ok3 && filtered == "");

    let f_off = n1 + 1 + n2 + n3;
    assert(f_off + 6 == body.len);
    let health, ok4 = binary::read_f32le(body, f_off);
    assert(ok4 && abs(health - want_health) < 0.0001);
    assert(body[f_off + 4] == want_color);
    assert(body[f_off + 5] == want_overlay);
}

fn test_boss_cooldown_event_and_pack() {
    // 1. BossEventPacket (0x4A) 7-field Protocol 2225 Cereal layout for add, update_name, remove
    var add_pkt: u8[>..] = [];
    bedrock_packets::encode_boss_event_add(add_pkt, 42, "LWCD:08", 0.75, 3, 1);
    assert_boss_event_layout(add_pkt, 42, bedrock_packets::BOSS_EVENT_ADD, "LWCD:08", 0.75, 3, 1);

    var upd_pkt: u8[>..] = [];
    bedrock_packets::encode_boss_event_update_name(upd_pkt, -7, "LWCD:12");
    assert_boss_event_layout(upd_pkt, -7, bedrock_packets::BOSS_EVENT_UPDATE_NAME, "LWCD:12", 1.0, 0, 0);

    var rem_pkt: u8[>..] = [];
    bedrock_packets::encode_boss_event_remove(rem_pkt, 12345);
    assert_boss_event_layout(rem_pkt, 12345, bedrock_packets::BOSS_EVENT_REMOVE, "", 0.0, 0, 0);

    // 2. format_cooldown_boss_title for steps 0..17 ("LWCD:00".."LWCD:17")
    var title: u8[>..] = [];
    for step in 18 {
        bedrock_proto::format_cooldown_boss_title(title, step as i32);
        var exp: u8[>..] = [];
        exp.append("LWCD:");
        exp.push(('0' + (step / 10)) as u8);
        exp.push(('0' + (step % 10)) as u8);
        assert(title == exp);
    }
    bedrock_proto::format_cooldown_boss_title(title, 0);
    assert(title == "LWCD:00");
    bedrock_proto::format_cooldown_boss_title(title, 17);
    assert(title == "LWCD:17");

    // 3. has_boss_cooldown_pack checks BOSS_COOLDOWN_PACK_UUID with java_only == false
    var reg = resourcepack::Registry {};
    assert(!resourcepack::has_boss_cooldown_pack(reg));

    var dummy: u8[>..] = [1, 2, 3, 4];
    resourcepack::register_pack(reg, "11111111-2222-3333-4444-555555555555", "1.0.0", "", "Other", dummy, false);
    assert(!resourcepack::has_boss_cooldown_pack(reg));

    assert(resourcepack::register_java_pack(reg, "8f3c5a1b-4d2e-49a7-9c12-6e8b3f4a0d51", "1.0.0", "https://example.invalid/boss.zip", "", "", false));
    assert(!resourcepack::has_boss_cooldown_pack(reg));

    resourcepack::clear_packs(reg);
    resourcepack::register_pack(reg, resourcepack::BOSS_COOLDOWN_PACK_UUID, "1.0.0", "", "Boss Cooldown", dummy, false);
    assert(resourcepack::has_boss_cooldown_pack(reg));
}

fn test_bedrock_sweep_particle_and_eye_height() {
    // 1. SpawnParticleEffect (0x76) framing for `livingworld:sweep_attack` across all 3 Bedrock dimensions
    assert(bedrock_proto::BEDROCK_SWEEP_PARTICLE_ID == "livingworld:sweep_attack");
    let dims: u8[] = [
        bedrock_packets::BEDROCK_DIM_OVERWORLD as u8,
        bedrock_packets::BEDROCK_DIM_NETHER as u8,
        bedrock_packets::BEDROCK_DIM_END as u8,
    ];
    for d in dims {
        var pkt: u8[>..] = [];
        bedrock_packets::encode_spawn_particle_effect(pkt, d, -1, 10.5, 64.891, -4.25, "livingworld:sweep_attack");
        var inner: u8[>..] = [];
        assert(bedrock_packets::decompress_game_batch(pkt, inner));
        let pk_id, off, blen, _, ok_u = bedrock_packets::unwrap_game_batch_at(inner, 0);
        assert(ok_u && pk_id == bedrock_packets::PK_SPAWN_PARTICLE_EFFECT && pk_id == 0x76 && blen > 0);
        let body = inner[off..off + blen];
        assert(body[0] == d);
        let uid, n1, ok1 = codec::read_zigzag64(body, 1);
        assert(ok1 && uid == -1);
        let px, okx = binary::read_f32le(body, 1 + n1);
        let py, oky = binary::read_f32le(body, 1 + n1 + 4);
        let pz, okz = binary::read_f32le(body, 1 + n1 + 8);
        assert(okx && oky && okz);
        assert(abs(px - 10.5) < 0.001 && abs(py - 64.891) < 0.001 && abs(pz - (-4.25)) < 0.001);
        let pname, n2, ok2 = codec::read_string(body, 1 + n1 + 12, 64);
        assert(ok2 && pname == "livingworld:sweep_attack");
        // Optional[MoLangVariables] absent byte = 0 at exact packet end
        assert(1 + n1 + 12 + n2 + 1 == body.len && body[body.len - 1] == 0);
    }

    // 2. Java 26.3 Player.sweepAttack() yaw sign convention and pose eye_height * 0.55 offset
    var p = player::Player {
        entity_id: 10,
        x:         10.0,
        y:         64.0,
        z:         20.0,
        yaw:       0.0,
        pitch:     0.0,
    };
    let sx0, sy0, sz0 = bedrock_proto::bedrock_sweep_particle_pos(p);
    assert(abs(sx0 - 10.0) < 0.0001 && abs(sy0 - 64.891) < 0.0001 && abs(sz0 - 21.0) < 0.0001);
    p.yaw = 90.0; // west (-X)
    let sx90, sy90, sz90 = bedrock_proto::bedrock_sweep_particle_pos(p);
    assert(abs(sx90 - 9.0) < 0.0001 && abs(sy90 - 64.891) < 0.0001 && abs(sz90 - 20.0) < 0.0001);
    p.yaw = 180.0; // north (-Z)
    let sx180, _, sz180 = bedrock_proto::bedrock_sweep_particle_pos(p);
    assert(abs(sx180 - 10.0) < 0.0001 && abs(sz180 - 19.0) < 0.0001);
    p.yaw = -90.0; // east (+X)
    let sxm90, _, szm90 = bedrock_proto::bedrock_sweep_particle_pos(p);
    assert(abs(sxm90 - 11.0) < 0.0001 && abs(szm90 - 20.0) < 0.0001);

    p.yaw = 0.0;
    p.sneaking = true; // 1.27 * 0.55 = 0.6985
    let _, sy_sneak, _ = bedrock_proto::bedrock_sweep_particle_pos(p);
    assert(abs(sy_sneak - 64.6985) < 0.0001);
    p.swimming = true; // 0.4 * 0.55 = 0.22 (overrides sneaking)
    let _, sy_swim, _ = bedrock_proto::bedrock_sweep_particle_pos(p);
    assert(abs(sy_swim - 64.22) < 0.0001);
    p.swimming = false;
    p.elytra_flying = true; // 0.4 * 0.55 = 0.22
    let _, sy_elytra, _ = bedrock_proto::bedrock_sweep_particle_pos(p);
    assert(abs(sy_elytra - 64.22) < 0.0001);
    p.sleeping = true; // 0.2 * 0.55 = 0.11 (overrides all poses)
    let _, sy_sleep, _ = bedrock_proto::bedrock_sweep_particle_pos(p);
    assert(abs(sy_sleep - 64.11) < 0.0001);

    // 3. Headless server guard (udp_fd == -1) and out-of-bounds pidx safely no-op
    var srv = bedrock_proto::Server {};
    var pmgr = player::Manager {};
    pmgr.players.push(player::Player {
        entity_id: 300,
        x:         0.0,
        y:         64.0,
        z:         0.0,
        yaw:       0.0,
        pitch:     0.0,
        gamemode:  0,
        health:    20.0,
        alive:     true,
        online:    true,
    });
    bedrock_proto::emit_bedrock_sweep_fx(srv, 0, 0, pmgr);
    bedrock_proto::emit_bedrock_sweep_fx(srv, 0, -1, pmgr);

    // 4. cooldown_hud unified anticheat::player_eye_height (ICR-PL02-02C)
    // Target player at y=65.0 has pick AABB Y=[64.9, 66.9]: standing (65.62) & sneaking (65.27) hit,
    // while swimming/elytra (64.4) and sleeping (64.2) aim below the AABB.
    pmgr.players.push(player::Player {
        entity_id: 301,
        x:         0.0,
        y:         65.0,
        z:         2.0,
        gamemode:  0,
        health:    20.0,
        alive:     true,
        online:    true,
    });
    var mobs = mob::Store {};
    assert(bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    pmgr.players[0].sneaking = true;
    assert(bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    pmgr.players[0].swimming = true;
    assert(!bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    pmgr.players[0].swimming = false;
    pmgr.players[0].elytra_flying = true;
    assert(!bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    pmgr.players[0].elytra_flying = false;
    pmgr.players[0].sleeping = true;
    assert(!bedrock_proto::crosshair_aiming_living_entity(pmgr.players[0], 0, pmgr, mobs));
    pmgr.players[0].sleeping = false;
    pmgr.players[0].sneaking = false;

    // World occlusion variant: solid block at y=65 blocks standing ray (65.62), not swimming/elytra ray (64.4)
    pmgr.players[1].y = 64.0;
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 1);
    world::set_block(w, 0, 64, 1, blocks::AIR);
    world::set_block(w, 0, 65, 1, 1);
    assert(!bedrock_proto::crosshair_aiming_living_entity_in_world(pmgr.players[0], 0, pmgr, mobs, w));
    pmgr.players[0].swimming = true;
    assert(bedrock_proto::crosshair_aiming_living_entity_in_world(pmgr.players[0], 0, pmgr, mobs, w));
    pmgr.players[0].swimming = false;
    pmgr.players[0].elytra_flying = true;
    assert(bedrock_proto::crosshair_aiming_living_entity_in_world(pmgr.players[0], 0, pmgr, mobs, w));
}

fn run_all() {
    test_sound_categories_and_events();
    test_block_sound_groups_26_3();
    test_footstep_sounds_and_cadence();
    test_particle_and_animation_constants();
    test_map_canvas_and_abandoned_camp_marker();
    test_tui_banner_and_perf_stats();
    test_live_resource_pack_serving();
    test_bedrock_attack_cooldown_hud_and_pack();
    test_boss_cooldown_event_and_pack();
    test_bedrock_sweep_particle_and_eye_height();
    print("[PASS] test_area13_sounds_hud");
}

fn main() {
    run_all();
}
