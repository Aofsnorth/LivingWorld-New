// Bedrock Edition Protocol 2225 player/item spawning, despawn, respawn, and actor link codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import protocol.bedrock_packets.entities_items;
import protocol.bedrock_packets.entities_skins;

const ADD_PLAYER_BASE_ABILITIES:   u32 = 0x3F;
const SPAWN_INTERNAL_GM_SPECTATOR: i32 = 3;
const SPAWN_BEDROCK_GM_SPECTATOR:  i32 = 6;

// Maps internal/Java gamemode (3 = Spectator) to Bedrock wire GameType (6 = Spectator); idempotent.
fn spawn_pkt_wire_gamemode(gm: i32) -> i32 {
    if gm == SPAWN_INTERNAL_GM_SPECTATOR { return SPAWN_BEDROCK_GM_SPECTATOR; }
    return gm;
}

// Module-level non-aliasing scratch buffer for player/item spawn, despawn, respawn, and link packet bodies.
var g_bespawn_body: u8[>..] = [];

fn encode_remove_actor(out: u8[>..]&, unique_id: i64) {
    g_bespawn_body.clear();
    codec::write_zigzag64(g_bespawn_body, unique_id);
    wrap_game_batch(out, PK_REMOVE_ACTOR, g_bespawn_body);
}

fn encode_respawn(out: u8[>..]&, x: f32, y: f32, z: f32, state: u8, runtime_id: u64) {
    g_bespawn_body.clear();
    binary::write_f32le(g_bespawn_body, x);
    binary::write_f32le(g_bespawn_body, y);
    binary::write_f32le(g_bespawn_body, z);
    g_bespawn_body.push(state);
    codec::write_i64(g_bespawn_body, runtime_id as! i64);
    wrap_game_batch(out, PK_RESPAWN, g_bespawn_body);
}

// Encode Bedrock AddItemActor (0x0F) so dropped items render with their real item model & throw velocity.
fn encode_add_item_actor(
    out:          u8[>..]&,
    entity_id:    i64,
    java_item_id: u16,
    count:        u8,
    x:            f32,
    y:            f32,
    z:            f32,
    vx:           f32,
    vy:           f32,
    vz:           f32,
) {
    g_bespawn_body.clear();
    codec::write_zigzag64(g_bespawn_body, entity_id);
    codec::write_i64(g_bespawn_body, entity_id);
    write_item_instance(g_bespawn_body, java_item_id, count);
    binary::write_f32le(g_bespawn_body, x);
    binary::write_f32le(g_bespawn_body, y);
    binary::write_f32le(g_bespawn_body, z);
    binary::write_f32le(g_bespawn_body, vx);
    binary::write_f32le(g_bespawn_body, vy);
    binary::write_f32le(g_bespawn_body, vz);
    // Explicitly omit HasGravity so Bedrock does not fight server-authoritative 20Hz MoveActorAbsolute updates.
    codec::write_u32(g_bespawn_body, 3);
    // Key 0: Flags (type 7 = Int64)
    codec::write_u32(g_bespawn_body, ENTITY_DATA_FLAGS);
    codec::write_u32(g_bespawn_body, ENTITY_DATA_TYPE_INT64);
    g_bespawn_body.push(ENTITY_DATA_TYPE_INT64 as u8);
    let one: i64 = 1;
    codec::write_zigzag64(g_bespawn_body, one << ENTITY_FLAG_HAS_COLLISION);
    // Key 53: Width (type 3 = Float32) = 0.25
    codec::write_u32(g_bespawn_body, ENTITY_DATA_BB_WIDTH);
    codec::write_u32(g_bespawn_body, ENTITY_DATA_TYPE_FLOAT);
    g_bespawn_body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(g_bespawn_body, 0.25);
    // Key 54: Height (type 3 = Float32) = 0.25
    codec::write_u32(g_bespawn_body, ENTITY_DATA_BB_HEIGHT);
    codec::write_u32(g_bespawn_body, ENTITY_DATA_TYPE_FLOAT);
    g_bespawn_body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(g_bespawn_body, 0.25);
    g_bespawn_body.push(0); // FromFishing = false
    wrap_game_batch(out, PK_ADD_ITEM_ACTOR, g_bespawn_body);
}

// Encode Bedrock TakeItemActor (0x11) to play the fly-to-player pickup animation and remove the drop.
fn encode_take_item_actor(out: u8[>..]&, item_runtime_id: u64, taker_runtime_id: u64) {
    g_bespawn_body.clear();
    codec::write_i64(g_bespawn_body, item_runtime_id as! i64);
    codec::write_i64(g_bespawn_body, taker_runtime_id as! i64);
    wrap_game_batch(out, PK_TAKE_ITEM_ACTOR, g_bespawn_body);
}

// Encode Bedrock AddPlayer (0x0C) so Bedrock clients see Java (and other Bedrock) players.
fn encode_add_player(
    out:       u8[>..]&,
    uuid:      const u8[16],
    username:  const u8[:],
    entity_id: i64,
    x:         f32,
    feet_y:    f32,
    z:         f32,
    pitch:     f32,
    yaw:       f32,
    gamemode:  i32,
) {
    g_bespawn_body.clear();
    write_bedrock_uuid(g_bespawn_body, uuid);
    codec::write_string(g_bespawn_body, username);
    codec::write_i64(g_bespawn_body, entity_id); // EntityRuntimeID
    codec::write_string(g_bespawn_body, "");     // PlatformChatID
    binary::write_f32le(g_bespawn_body, x);
    binary::write_f32le(g_bespawn_body, feet_y);
    binary::write_f32le(g_bespawn_body, z);
    binary::write_f32le(g_bespawn_body, 0.0); // vx
    binary::write_f32le(g_bespawn_body, 0.0); // vy
    binary::write_f32le(g_bespawn_body, 0.0); // vz
    binary::write_f32le(g_bespawn_body, pitch);
    binary::write_f32le(g_bespawn_body, yaw);
    binary::write_f32le(g_bespawn_body, yaw); // HeadYaw
    write_item_instance(g_bespawn_body, 0, 0); // HeldItem = empty
    codec::write_zigzag32(g_bespawn_body, spawn_pkt_wire_gamemode(gamemode));
    codec::write_u32(g_bespawn_body, 6); // EntityMetadata: Flags, Name, Scale, Width, Height, AlwaysShowNameTag
    // Key 0: Flags (type 7 = Int64)
    codec::write_u32(g_bespawn_body, ENTITY_DATA_FLAGS);
    codec::write_u32(g_bespawn_body, ENTITY_DATA_TYPE_INT64);
    g_bespawn_body.push(ENTITY_DATA_TYPE_INT64 as u8);
    let one:   i64 = 1;
    let flags: i64 = (one << ENTITY_FLAG_CAN_CLIMB) | (one << ENTITY_FLAG_BREATHING) | (one << ENTITY_FLAG_HAS_COLLISION) | (one << ENTITY_FLAG_HAS_GRAVITY);
    codec::write_zigzag64(g_bespawn_body, flags);
    // Key 4: Name (type 4 = String)
    codec::write_u32(g_bespawn_body, ENTITY_DATA_NAME);
    codec::write_u32(g_bespawn_body, ENTITY_DATA_TYPE_STRING);
    g_bespawn_body.push(ENTITY_DATA_TYPE_STRING as u8);
    codec::write_string(g_bespawn_body, username);
    // Key 38: Scale (type 3 = Float32) = 1.0
    codec::write_u32(g_bespawn_body, ENTITY_DATA_SCALE);
    codec::write_u32(g_bespawn_body, ENTITY_DATA_TYPE_FLOAT);
    g_bespawn_body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(g_bespawn_body, 1.0);
    // Key 53: Width (type 3 = Float32) = 0.6
    codec::write_u32(g_bespawn_body, ENTITY_DATA_BB_WIDTH);
    codec::write_u32(g_bespawn_body, ENTITY_DATA_TYPE_FLOAT);
    g_bespawn_body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(g_bespawn_body, 0.6);
    // Key 54: Height (type 3 = Float32) = 1.8
    codec::write_u32(g_bespawn_body, ENTITY_DATA_BB_HEIGHT);
    codec::write_u32(g_bespawn_body, ENTITY_DATA_TYPE_FLOAT);
    g_bespawn_body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(g_bespawn_body, 1.8);
    // Key 81: AlwaysShowNameTag (type 0 = Byte) = 1
    codec::write_u32(g_bespawn_body, ENTITY_DATA_ALWAYS_SHOW_NAME);
    codec::write_u32(g_bespawn_body, ENTITY_DATA_TYPE_BYTE);
    g_bespawn_body.push(ENTITY_DATA_TYPE_BYTE as u8);
    g_bespawn_body.push(1);
    codec::write_u32(g_bespawn_body, 0); // EntityProperties IntProperties count = 0
    codec::write_u32(g_bespawn_body, 0); // EntityProperties FloatProperties count = 0
    // AbilityData: EntityUniqueID (i64le), PlayerPermissions (u8), CommandPermissions (u8), Layers (1)
    binary::write_i64le(g_bespawn_body, entity_id);
    g_bespawn_body.push(PLAYER_PERM_MEMBER);
    g_bespawn_body.push(CMD_PERM_NORMAL);
    codec::write_u32(g_bespawn_body, 1); // 1 base layer
    binary::write_u16le(g_bespawn_body, ABILITY_LAYER_BASE);
    binary::write_u32le(g_bespawn_body, ABILITY_ALL_MASK);
    binary::write_u32le(g_bespawn_body, ADD_PLAYER_BASE_ABILITIES);
    binary::write_f32le(g_bespawn_body, 0.05);
    binary::write_f32le(g_bespawn_body, 1.0);
    binary::write_f32le(g_bespawn_body, 0.1);
    codec::write_u32(g_bespawn_body, 0);     // EntityLinks count = 0
    g_bespawn_body.push(0);                  // PassengerBlockData (Optional = absent, Protocol 2225)
    codec::write_string(g_bespawn_body, ""); // DeviceID
    binary::write_i32le(g_bespawn_body, DEVICE_UNKNOWN);
    wrap_game_batch(out, PK_ADD_PLAYER, g_bespawn_body);
}

// Encode Bedrock SetActorLink (0x29): link_type 1 = Rider (mount), 0 = Remove (dismount).
fn encode_set_actor_link(out: u8[>..]&, ridden_id: i64, rider_id: i64, link_type: u8) {
    g_bespawn_body.clear();
    codec::write_zigzag64(g_bespawn_body, ridden_id);
    codec::write_zigzag64(g_bespawn_body, rider_id);
    g_bespawn_body.push(link_type);
    g_bespawn_body.push(1); // immediate = true
    g_bespawn_body.push(1); // rider_initiated = true
    binary::write_f32le(g_bespawn_body, 0.0); // vehicle_angular_velocity
    wrap_game_batch(out, PK_SET_ACTOR_LINK, g_bespawn_body);
}
