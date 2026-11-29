// Area 13 deterministic unit tests: Java 26.3 / Bedrock 26.66 sounds, sound categories,
// Wilderness Bound 26.3 block sound groups, particle IDs, entity animations, 128x128 maps,
// explorer map markers (abandoned_camp), and TUI protocol/MSPT/TPS banner formatting.

import std;
import binary;
import lw from "../src";
import lw.core.config;
import lw.entity.player;
import lw.entity.sound;
import lw.gameplay.blocks;
import lw.gameplay.combat;
import lw.world.world;
import lw.protocol.codec;
import lw.protocol.resourcepack;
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
    assert(bstack.len > 60 && bstack[0] == bedrock_packets::RAK_GAME_BATCH);
    var bstack_inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(bstack, bstack_inner));
    assert(str_has_sub(bstack_inner, "1.26.66"));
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

    // Also verify legacy u16le Downloading fallback still decodes cleanly
    var dl_legacy: u8[>..] = [];
    codec::write_u32(dl_legacy, 1);
    codec::write_string(dl_legacy, "downloading");
    binary::write_u16le(dl_legacy, 1);
    codec::write_string(dl_legacy, "11111111-2222-3333-4444-555555555555_1.0.0");
    var leg_ids: u8[..64][>..] = [];
    assert(bedrock_packets::decode_resource_pack_downloading_ids(dl_legacy, leg_ids));
    assert(leg_ids.len == 1 && leg_ids[0] == "11111111-2222-3333-4444-555555555555_1.0.0");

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

    // 2. Actionbar 1:1 Java PUA glyph formatting (U+E000..U+E010 -> UTF-8 0xEE 0x80 0x80..0x90)
    var bar: u8[>..] = [];
    bedrock_proto::format_cooldown_actionbar(0, bar);
    assert(bar.len == 3 && bar[0] == 0xEE && bar[1] == 0x80 && bar[2] == 0x80);
    bedrock_proto::format_cooldown_actionbar(8, bar);
    assert(bar.len == 3 && bar[0] == 0xEE && bar[1] == 0x80 && bar[2] == 0x88);
    bedrock_proto::format_cooldown_actionbar(15, bar);
    assert(bar.len == 3 && bar[0] == 0xEE && bar[1] == 0x80 && bar[2] == 0x8F);
    bedrock_proto::format_cooldown_actionbar(16, bar);
    assert(bar.len == 3 && bar[0] == 0xEE && bar[1] == 0x80 && bar[2] == 0x90);
    bedrock_proto::format_cooldown_actionbar(-3, bar);
    assert(bar.len == 3 && bar[0] == 0xEE && bar[1] == 0x80 && bar[2] == 0x80);
    bedrock_proto::format_cooldown_actionbar(99, bar);
    assert(bar.len == 3 && bar[0] == 0xEE && bar[1] == 0x80 && bar[2] == 0x90);

    // 3. Bedrock SetTitle (0x58) TITLE_ACTIONBAR wire encoding with PUA glyph U+E008
    bedrock_proto::format_cooldown_actionbar(8, bar);
    var title_batch: u8[>..] = [];
    bedrock_packets::encode_set_title(title_batch, bedrock_packets::TITLE_ACTIONBAR, bar, 0, 4, 0);
    var inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(title_batch, inner));
    let pk_id, off, blen, _, ok_u = bedrock_packets::unwrap_game_batch_at(inner, 0);
    assert(ok_u && pk_id == bedrock_packets::PK_SET_TITLE && blen > 0);
    let body = inner[off..off + blen];
    let act, n1, ok1 = codec::read_zigzag32(body, 0);
    assert(ok1 && act == bedrock_packets::TITLE_ACTIONBAR);
    let txt, n2, ok2 = codec::read_string(body, n1, 128);
    assert(ok2 && txt.len == 3 && txt[0] == 0xEE && txt[1] == 0x80 && txt[2] == 0x88);
    let fi, n3, ok3 = codec::read_zigzag32(body, n1 + n2);
    let st, n4, ok4 = codec::read_zigzag32(body, n1 + n2 + n3);
    let fo, _, ok5 = codec::read_zigzag32(body, n1 + n2 + n3 + n4);
    assert(ok3 && ok4 && ok5 && fi == 0 && st == 4 && fo == 0);

    // 4. Built-in optional Bedrock cooldown HUD resource pack ZIP loader
    var local_reg = resourcepack::Registry {};
    assert(!resourcepack::load_bedrock_pack_dir(local_reg, "packs/does_not_exist", false));
    assert(local_reg.packs.len == 0);
    assert(resourcepack::load_bedrock_pack_dir(local_reg, "packs/livingworld_java_cooldown", false));
    assert(local_reg.packs.len == 1);
    // Idempotent duplicate load check
    assert(resourcepack::load_bedrock_pack_dir(local_reg, "packs/livingworld_java_cooldown", false));
    assert(local_reg.packs.len == 1);
    let pk = local_reg.packs[0];
    assert(pk.uuid == "7c2f4b8e-91d4-4e6a-b5c3-2a8f0d1e9b47");
    assert(pk.version == "1.0.1");
    assert(!pk.mandatory);
    assert(pk.url.len == 0);
    assert(pk.size > 100);
    var chunk0: u8[>..] = [];
    let off0, ok0 = resourcepack::slice_chunk(local_reg, 0, 0, resourcepack::PACK_CHUNK_SIZE, chunk0);
    assert(ok0 && off0 == 0 && chunk0.len == pk.size);
    // Valid ZIP Local File Header magic (PK\x03\x04) and manifest/hud/icon/font entries
    assert(chunk0[0] == 0x50 && chunk0[1] == 0x4B && chunk0[2] == 0x03 && chunk0[3] == 0x04);
    assert(str_has_sub(chunk0, "manifest.json"));
    assert(str_has_sub(chunk0, "ui/hud_screen.json"));
    assert(str_has_sub(chunk0, "pack_icon.png"));
    assert(str_has_sub(chunk0, "font/glyph_E0.png"));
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
    print("[PASS] test_area13_sounds_hud");
}

fn main() {
    run_all();
}
