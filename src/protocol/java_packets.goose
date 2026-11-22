// Java Edition 26.1-26.3 (Protocols 775-777) wire packet encoders & decoders.
// Includes 26.1+ Avatar entity metadata layout, Configuration, Play, and Chunk Data + Light.
namespace java_packets;

import std;
import binary;
import protocol.codec;
import protocol.nbt;
import protocol.blockconv;
import world.chunk;
import entity.player;

// Java 26.1+ Entity Metadata Indices (Avatar class inserted between LivingEntity & Player)
const META_INDEX_FLAGS:      u8 = 0;
const META_INDEX_AIR_SUPPLY: u8 = 1;
const META_INDEX_POSE:       u8 = 6;
const META_INDEX_HEALTH:     u8 = 9;
const META_INDEX_MAIN_HAND:  u8 = 15;
const META_INDEX_SKIN_PARTS: u8 = 16;

const META_TYPE_BYTE:   i32 = 0;
const META_TYPE_VARINT: i32 = 1;
const META_TYPE_FLOAT:  i32 = 3;
const META_TYPE_POSE:   i32 = 20;

const ENTITY_FLAG_ON_FIRE:   u8 = 0x01;
const ENTITY_FLAG_SNEAKING:  u8 = 0x02;
const ENTITY_FLAG_SPRINTING: u8 = 0x08;
const ENTITY_FLAG_SWIMMING:  u8 = 0x10;

const POSE_STANDING:  i32 = 0;
const POSE_SWIMMING:  i32 = 3;
const POSE_CROUCHING: i32 = 5;

// Clientbound Configuration Packet IDs (775-777)
const CB_CFG_FINISH:      i32 = 0x03;
const CB_CFG_KNOWN_PACKS: i32 = 0x0E;

// Clientbound Play Packet IDs (775-777)
const CB_PLAY_SPAWN_ENTITY:    i32 = 0x01;
const CB_PLAY_ENTITY_ANIM:     i32 = 0x03;
const CB_PLAY_BLOCK_UPDATE:    i32 = 0x09;
const CB_PLAY_GAME_EVENT:      i32 = 0x22;
const CB_PLAY_KEEP_ALIVE:      i32 = 0x26;
const CB_PLAY_CHUNK_DATA:      i32 = 0x27;
const CB_PLAY_LOGIN:           i32 = 0x2B;
const CB_PLAY_PLAYER_INFO_REM: i32 = 0x3D;
const CB_PLAY_PLAYER_INFO_ADD: i32 = 0x3E;
const CB_PLAY_SYNC_POS:        i32 = 0x40;
const CB_PLAY_REMOVE_ENTITIES: i32 = 0x42;
const CB_PLAY_ENTITY_META:     i32 = 0x58;
const CB_PLAY_SET_EXPERIENCE:  i32 = 0x5C;
const CB_PLAY_SET_HEALTH:      i32 = 0x5D;
const CB_PLAY_UPDATE_TIME:     i32 = 0x64;
const CB_PLAY_SYSTEM_CHAT:     i32 = 0x6C;
const CB_PLAY_ENTITY_TELEPORT: i32 = 0x70;

// Serverbound Play Packet IDs (775-777)
const SB_PLAY_CHAT_CMD:      i32 = 0x04;
const SB_PLAY_CHAT_MSG:      i32 = 0x06;
const SB_PLAY_CLIENT_CMD:    i32 = 0x09;
const SB_PLAY_KEEP_ALIVE:    i32 = 0x18;
const SB_PLAY_MOVE_POS:      i32 = 0x1A;
const SB_PLAY_MOVE_POS_ROT:  i32 = 0x1B;
const SB_PLAY_MOVE_ROT:      i32 = 0x1C;
const SB_PLAY_PLAYER_ACTION: i32 = 0x24;
const SB_PLAY_SET_HELD:      i32 = 0x2F;
const SB_PLAY_USE_ITEM_ON:   i32 = 0x38;

fn encode_known_packs(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_i32(body, 1);
    codec::write_string(body, "minecraft");
    codec::write_string(body, "core");
    codec::write_string(body, "26.3");
    codec::frame_java_packet(out, CB_CFG_KNOWN_PACKS, body);
}

fn encode_finish_configuration(out: u8[>..]&) {
    var empty: u8[>..] = [];
    codec::frame_java_packet(out, CB_CFG_FINISH, empty);
}

fn encode_login_play(out: u8[>..]&, entity_id: i32, max_players: i32, view_dist: i32, sim_dist: i32, gamemode: u8, hashed_seed: i64) {
    var body: u8[>..] = [];
    binary::write_i32be(body, entity_id);
    body.push(0); // is_hardcore
    codec::write_i32(body, 1); // dimension count
    codec::write_string(body, "minecraft:overworld");
    codec::write_i32(body, max_players);
    codec::write_i32(body, view_dist);
    codec::write_i32(body, sim_dist);
    body.push(0); // reduced_debug_info
    body.push(1); // enable_respawn_screen
    body.push(0); // do_limited_crafting
    codec::write_i32(body, 0); // dimension_type id
    codec::write_string(body, "minecraft:overworld");
    binary::write_i64be(body, hashed_seed);
    body.push(gamemode);
    body.push(0xFF); // previous gamemode = -1
    body.push(0); // is_debug
    body.push(0); // is_flat
    body.push(0); // has_death_location
    codec::write_i32(body, 0); // portal_cooldown
    body.push(0); // enforces_secure_chat
    codec::frame_java_packet(out, CB_PLAY_LOGIN, body);
}

fn encode_sync_player_pos(out: u8[>..]&, x: f64, y: f64, z: f64, yaw: f32, pitch: f32, teleport_id: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, teleport_id);
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    binary::write_f64be(body, 0.0); // vx
    binary::write_f64be(body, 0.0); // vy
    binary::write_f64be(body, 0.0); // vz
    binary::write_f32be(body, yaw);
    binary::write_f32be(body, pitch);
    binary::write_i32be(body, 0); // relative flags
    codec::frame_java_packet(out, CB_PLAY_SYNC_POS, body);
}

fn encode_keep_alive(out: u8[>..]&, keep_alive_id: i64) {
    var body: u8[>..] = [];
    binary::write_i64be(body, keep_alive_id);
    codec::frame_java_packet(out, CB_PLAY_KEEP_ALIVE, body);
}

fn encode_set_health(out: u8[>..]&, health: f32, food: i32, saturation: f32) {
    var body: u8[>..] = [];
    binary::write_f32be(body, health);
    codec::write_i32(body, food);
    binary::write_f32be(body, saturation);
    codec::frame_java_packet(out, CB_PLAY_SET_HEALTH, body);
}

fn encode_set_experience(out: u8[>..]&, progress: f32, level: i32, total_xp: i32) {
    var body: u8[>..] = [];
    binary::write_f32be(body, progress);
    codec::write_i32(body, level);
    codec::write_i32(body, total_xp);
    codec::frame_java_packet(out, CB_PLAY_SET_EXPERIENCE, body);
}

fn encode_update_time(out: u8[>..]&, world_age: i64, daytime: i64, advance: bool) {
    var body: u8[>..] = [];
    binary::write_i64be(body, world_age);
    binary::write_i64be(body, daytime);
    body.push(if advance { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_UPDATE_TIME, body);
}

fn encode_game_event(out: u8[>..]&, event: u8, value: f32) {
    var body: u8[>..] = [];
    body.push(event);
    binary::write_f32be(body, value);
    codec::frame_java_packet(out, CB_PLAY_GAME_EVENT, body);
}

fn encode_block_update(out: u8[>..]&, x: i32, y: i32, z: i32, canonical_state: u16) {
    var body: u8[>..] = [];
    binary::write_u64be(body, codec::pack_pos(x, y, z));
    codec::write_i32(body, blockconv::canonical_to_java(canonical_state));
    codec::frame_java_packet(out, CB_PLAY_BLOCK_UPDATE, body);
}

fn encode_system_chat(out: u8[>..]&, message: const u8[:], overlay: bool) {
    var body: u8[>..] = [];
    nbt::begin_network_compound(body);
    nbt::write_string(body, "text", message);
    nbt::end_compound(body);
    body.push(if overlay { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_SYSTEM_CHAT, body);
}

// Encode Java 26.1+ Player Entity Metadata (flags, pose, health, main_hand=15, skin_parts=16)
fn encode_player_metadata(out: u8[>..]&, p: player::Player&) {
    var body: u8[>..] = [];
    codec::write_i32(body, p.entity_id);
    // Flags (index 0, Byte)
    var flags: u8 = 0;
    if p.sprinting { flags = flags | ENTITY_FLAG_SPRINTING; }
    body.push(META_INDEX_FLAGS);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(flags);
    // Health (index 9, Float)
    body.push(META_INDEX_HEALTH);
    codec::write_i32(body, META_TYPE_FLOAT);
    binary::write_f32be(body, p.health);
    // Main hand (index 15, Byte: 1=Right)
    body.push(META_INDEX_MAIN_HAND);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(1);
    // Displayed Skin Parts (index 16, Byte: 0x7F = all layers visible)
    body.push(META_INDEX_SKIN_PARTS);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(0x7F);
    // End of metadata marker
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

// Encode full 24-section Java Chunk Data & Update Light packet (single-value or direct 15-bit palette).
fn encode_chunk_data_with_light(out: u8[>..]&, c: chunk::Chunk&) {
    var body: u8[>..] = [];
    binary::write_i32be(body, c.cx);
    binary::write_i32be(body, c.cz);

    // Heightmaps compound (minimal empty network NBT)
    nbt::begin_network_compound(body);
    nbt::end_compound(body);

    // Build section byte array (24 sections)
    var sec_data: u8[>..] = [];
    for s in chunk::SECTIONS {
        let base_y = chunk::MIN_Y + s * 16;
        var non_air: i16 = 0;
        let first = c.blocks[chunk::block_index(0, base_y, 0)];
        var uniform = true;

        for dy in 16 {
            for dz in 16 {
                for dx in 16 {
                    let b = c.blocks[chunk::block_index(dx as i32, base_y + dy as i32, dz as i32)];
                    if b != 0 { non_air++; }
                    if b != first { uniform = false; }
                }
            }
        }
        binary::write_i16be(sec_data, non_air);
        if uniform {
            // Single-valued block palette (bits_per_entry = 0)
            sec_data.push(0);
            codec::write_i32(sec_data, blockconv::canonical_to_java(first));
            codec::write_i32(sec_data, 0); // data array length = 0 longs
        } else {
            // Direct palette (bits_per_entry = 15 -> 4 entries per u64 = 1024 longs)
            sec_data.push(15);
            codec::write_i32(sec_data, 1024);
            var cur_long: u64 = 0;
            var bit_pos:  u64 = 0;
            var entry_in_long = 0;
            for dy in 16 {
                for dz in 16 {
                    for dx in 16 {
                        let st = blockconv::canonical_to_java(c.blocks[chunk::block_index(dx as i32, base_y + dy as i32, dz as i32)]) as! u64;
                        cur_long = cur_long | ((st & 0x7FFF) << bit_pos);
                        bit_pos += 15;
                        entry_in_long++;
                        if entry_in_long == 4 {
                            binary::write_u64be(sec_data, cur_long);
                            cur_long = 0;
                            bit_pos = 0;
                            entry_in_long = 0;
                        }
                    }
                }
            }
        }
        // Biomes: single-valued palette (plains = 1)
        sec_data.push(0);
        codec::write_i32(sec_data, 1);
        codec::write_i32(sec_data, 0);
    }

    codec::write_i32(body, sec_data.len as i32);
    body.append(sec_data);

    // Block entities count = 0
    codec::write_i32(body, 0);

    // Light masks (sky_mask, block_mask, empty_sky_mask, empty_block_mask) + empty arrays
    codec::write_i32(body, 0);
    codec::write_i32(body, 0);
    codec::write_i32(body, 0);
    codec::write_i32(body, 0);
    codec::write_i32(body, 0); // sky light array count
    codec::write_i32(body, 0); // block light array count

    codec::frame_java_packet(out, CB_PLAY_CHUNK_DATA, body);
}

// Serverbound decoders
fn decode_move_pos(payload: const u8[:]) -> f64, f64, f64, bool, bool {
    let x, ok1 = binary::read_f64be(payload, 0);
    let y, ok2 = binary::read_f64be(payload, 8);
    let z, ok3 = binary::read_f64be(payload, 16);
    let fl, ok4 = binary::read_u8(payload, 24);
    if !ok1 || !ok2 || !ok3 || !ok4 { return 0.0, 0.0, 0.0, false, false; }
    return x, y, z, (fl & 1) != 0, true;
}

fn decode_player_action(payload: const u8[:]) -> i32, i32, i32, i32, bool {
    let status, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 { return 0, 0, 0, 0, false; }
    let packed, ok2 = binary::read_u64be(payload, n1);
    if !ok2 { return 0, 0, 0, 0, false; }
    let x, y, z = codec::unpack_pos(packed);
    return status, x, y, z, true;
}
