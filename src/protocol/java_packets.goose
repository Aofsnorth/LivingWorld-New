// Java Edition 26.1-26.3 (Protocols 775-777) wire packet encoders & decoders.
// Exact Protocol 777 packet IDs, 26.1+ Avatar entity metadata layout, Configuration,
// Play, Chunk Data + Light, Block Prediction Ack, Entity Sync, and Chat/Command codecs.
namespace java_packets;

import std;
import binary;
import protocol.codec;
import protocol.nbt;
import protocol.blockconv;
import gameplay.blocks;
import gameplay.item;
import world.chunk;
import entity.player;
import entity.mob;

// Java 26.1+ Entity Metadata Indices (Avatar class inserted between LivingEntity & Player)
const META_INDEX_FLAGS:       u8 = 0;
const META_INDEX_AIR_SUPPLY:  u8 = 1;
const META_INDEX_POSE:        u8 = 6;
const META_INDEX_ITEM_ENTITY: u8 = 8;
const META_INDEX_HEALTH:      u8 = 9;
const META_INDEX_MAIN_HAND:   u8 = 15;
const META_INDEX_SKIN_PARTS:  u8 = 16;

const META_TYPE_BYTE:       i32 = 0;
const META_TYPE_VARINT:     i32 = 1;
const META_TYPE_FLOAT:      i32 = 3;
const META_TYPE_ITEM_STACK: i32 = 7;
const META_TYPE_POSE:       i32 = 20;

const ENTITY_FLAG_ON_FIRE:   u8 = 0x01;
const ENTITY_FLAG_SNEAKING:  u8 = 0x02;
const ENTITY_FLAG_SPRINTING: u8 = 0x08;
const ENTITY_FLAG_SWIMMING:  u8 = 0x10;

const POSE_STANDING:  i32 = 0;
const POSE_SWIMMING:  i32 = 3;
const POSE_CROUCHING: i32 = 5;

// Clientbound Configuration Packet IDs (exact 26.3 / Protocol 777)
const CB_CFG_FINISH:        i32 = 3;
const CB_CFG_KEEP_ALIVE:    i32 = 4;
const CB_CFG_PING:          i32 = 5;
const CB_CFG_REGISTRY_DATA: i32 = 7;
const CB_CFG_UPDATE_TAGS:   i32 = 14;
const CB_CFG_KNOWN_PACKS:   i32 = 15;

// Serverbound Configuration Packet IDs (exact 26.3 / Protocol 777)
const SB_CFG_CLIENT_INFO: i32 = 0;
const SB_CFG_FINISH:      i32 = 3;
const SB_CFG_KEEP_ALIVE:  i32 = 4;
const SB_CFG_KNOWN_PACKS: i32 = 7;

// Clientbound Play Packet IDs (exact 26.3 / Protocol 777)
const CB_PLAY_SPAWN_ENTITY:      i32 = 1;
const CB_PLAY_ENTITY_ANIM:       i32 = 2;
const CB_PLAY_BLOCK_CHANGED_ACK: i32 = 4;
const CB_PLAY_BLOCK_DESTRUCTION: i32 = 5;
const CB_PLAY_BLOCK_UPDATE:      i32 = 8;
const CB_PLAY_CHANGE_DIFFICULTY: i32 = 10;
const CB_PLAY_CHUNK_BATCH_FIN:   i32 = 11;
const CB_PLAY_CHUNK_BATCH_START: i32 = 12;
const CB_PLAY_COMMANDS:          i32 = 16;
const CB_PLAY_SET_CONTENT:       i32 = 18;
const CB_PLAY_SET_DATA:          i32 = 19;
const CB_PLAY_SET_SLOT:          i32 = 20;
const CB_PLAY_DAMAGE_EVENT:      i32 = 25;
const CB_PLAY_ENTITY_EVENT:      i32 = 34;
const CB_PLAY_EXPLODE:           i32 = 36;
const CB_PLAY_FORGET_CHUNK:      i32 = 38;
const CB_PLAY_GAME_EVENT:        i32 = 39;
const CB_PLAY_HURT_ANIM:         i32 = 43;
const CB_PLAY_KEEP_ALIVE:        i32 = 45;
const CB_PLAY_CHUNK_DATA:        i32 = 46;
const CB_PLAY_LEVEL_EVENT:       i32 = 47;
const CB_PLAY_LOGIN:             i32 = 50;
const CB_PLAY_OPEN_SCREEN:       i32 = 60;
const CB_PLAY_PLAYER_ABILITIES:  i32 = 65;
const CB_PLAY_PLAYER_INFO_REM:   i32 = 70;
const CB_PLAY_PLAYER_INFO_ADD:   i32 = 71;
const CB_PLAY_SYNC_POS:          i32 = 73;
const CB_PLAY_REMOVE_ENTITIES:   i32 = 78;
const CB_PLAY_REMOVE_MOB_EFFECT: i32 = 79;
const CB_PLAY_RESPAWN:           i32 = 84;
const CB_PLAY_ROTATE_HEAD:       i32 = 85;
const CB_PLAY_SET_CHUNK_CENTER:  i32 = 96;
const CB_PLAY_SET_CHUNK_RADIUS:  i32 = 97;
const CB_PLAY_SET_DEFAULT_SPAWN: i32 = 99;
const CB_PLAY_ENTITY_META:       i32 = 101;
const CB_PLAY_SET_ENTITY_MOTION: i32 = 103;
const CB_PLAY_SET_EQUIPMENT:     i32 = 104;
const CB_PLAY_SET_EXPERIENCE:    i32 = 105;
const CB_PLAY_SET_HEALTH:        i32 = 106;
const CB_PLAY_SET_SIM_DIST:      i32 = 113;
const CB_PLAY_UPDATE_TIME:       i32 = 115;
const CB_PLAY_SOUND_ENTITY:      i32 = 118;
const CB_PLAY_SOUND:             i32 = 119;
const CB_PLAY_SWING_ANIMATION:   i32 = 123;
const CB_PLAY_SYSTEM_CHAT:       i32 = 124;
const CB_PLAY_TAKE_ITEM_ENTITY:  i32 = 127;
const CB_PLAY_ENTITY_TELEPORT:   i32 = 128;
const CB_PLAY_UPDATE_MOB_EFFECT: i32 = 135;
const CB_PLAY_WAYPOINT:          i32 = 141;

// Serverbound Play Packet IDs (exact 26.3 / Protocol 777)
const SB_PLAY_ATTACK:            i32 = 1;
const SB_PLAY_CHAT_CMD:          i32 = 7;
const SB_PLAY_CHAT_CMD_SIGNED:   i32 = 8;
const SB_PLAY_CHAT_MSG:          i32 = 9;
const SB_PLAY_CLIENT_CMD:        i32 = 12;
const SB_PLAY_CLIENT_INFO:       i32 = 14;
const SB_PLAY_CONTAINER_CLICK:   i32 = 18;
const SB_PLAY_CONTAINER_CLOSE:   i32 = 19;
const SB_PLAY_INTERACT:          i32 = 26;
const SB_PLAY_KEEP_ALIVE:        i32 = 28;
const SB_PLAY_MOVE_POS:          i32 = 30;
const SB_PLAY_MOVE_POS_ROT:      i32 = 31;
const SB_PLAY_MOVE_ROT:          i32 = 32;
const SB_PLAY_MOVE_STATUS:       i32 = 33;
const SB_PLAY_PLAYER_ACTION:     i32 = 41;
const SB_PLAY_PLAYER_COMMAND:    i32 = 42;
const SB_PLAY_PLAYER_INPUT:      i32 = 43;
const SB_PLAY_PUNCH:             i32 = 46;
const SB_PLAY_SET_HELD:          i32 = 54;
const SB_PLAY_SET_CREATIVE_SLOT: i32 = 57;
const SB_PLAY_USE_ITEM_ON:       i32 = 66;
const SB_PLAY_USE_ITEM:          i32 = 67;

fn deg_to_angle(deg: f32) -> u8 {
    let v = ((deg * 256.0) / 360.0) as i32;
    return (v & 0xFF) as u8;
}

fn encode_known_packs(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_i32(body, 1);
    codec::write_string(body, "minecraft");
    codec::write_string(body, "core");
    codec::write_string(body, "26.3");
    codec::frame_java_packet(out, CB_CFG_KNOWN_PACKS, body);
}

fn encode_config_ping(out: u8[>..]&, id: i32) {
    var body: u8[>..] = [];
    binary::write_i32be(body, id);
    codec::frame_java_packet(out, CB_CFG_PING, body);
}

fn encode_finish_configuration(out: u8[>..]&) {
    var empty: u8[>..] = [];
    codec::frame_java_packet(out, CB_CFG_FINISH, empty);
}

// Exact Protocol 777 (26.3) ClientboundGameLogin wire layout.
fn encode_login_play(
    out:         u8[>..]&,
    entity_id:   i32,
    max_players: i32,
    view_dist:   i32,
    sim_dist:    i32,
    gamemode:    u8,
    hashed_seed: i64,
    online_mode: bool,
) {
    var body: u8[>..] = [];
    binary::write_i32be(body, entity_id);
    body.push(0); // isHardcore
    codec::write_i32(body, 1); // worldNames count
    codec::write_string(body, "minecraft:overworld");
    codec::write_i32(body, max_players);
    codec::write_i32(body, view_dist);
    codec::write_i32(body, sim_dist);
    body.push(0); // reducedDebugInfo
    body.push(1); // enableRespawnScreen
    body.push(0); // doLimitedCrafting
    // SpawnInfo
    codec::write_i32(body, 0); // dimension type ID in registry
    codec::write_string(body, "minecraft:overworld");
    binary::write_i64be(body, hashed_seed);
    codec::write_i32(body, gamemode); // GameType.STREAM_CODEC = VarInt
    codec::write_i32(body, 0); // previousGamemode (OPTIONAL_VAR_INT: 0 = empty)
    body.push(0); // isDebug
    body.push(0); // isFlat
    body.push(0); // hasLastDeathLocation
    codec::write_i32(body, 0); // portalCooldown
    codec::write_i32(body, 63); // seaLevel
    body.push(if online_mode { 1 } else { 0 }); // onlineMode (26.3)
    body.push(0); // enforcesSecureChat
    codec::frame_java_packet(out, CB_PLAY_LOGIN, body);
}

fn encode_player_abilities(out: u8[>..]&, gamemode: i32) {
    var flags: u8 = 0x00;
    if gamemode == 1 {
        flags = 0x0D; // invulnerable | allowFlying | instabuild
    } else if gamemode == 3 {
        flags = 0x07; // invulnerable | flying | allowFlying
    }
    var body: u8[>..] = [];
    body.push(flags);
    binary::write_f32be(body, 0.05); // flyingSpeed
    binary::write_f32be(body, 0.1);  // walkingSpeed / FOV modifier
    codec::frame_java_packet(out, CB_PLAY_PLAYER_ABILITIES, body);
}

fn encode_set_chunk_cache_radius(out: u8[>..]&, radius: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, radius);
    codec::frame_java_packet(out, CB_PLAY_SET_CHUNK_RADIUS, body);
}

fn encode_set_simulation_distance(out: u8[>..]&, dist: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, dist);
    codec::frame_java_packet(out, CB_PLAY_SET_SIM_DIST, body);
}

fn encode_set_chunk_cache_center(out: u8[>..]&, cx: i32, cz: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, cx);
    codec::write_i32(body, cz);
    codec::frame_java_packet(out, CB_PLAY_SET_CHUNK_CENTER, body);
}

// MC 26.1+ SetDefaultSpawnPosition: RespawnData = GlobalPos{Identifier, Position} + yaw + pitch
fn encode_set_default_spawn(out: u8[>..]&, x: i32, y: i32, z: i32, angle: f32) {
    var body: u8[>..] = [];
    codec::write_string(body, "minecraft:overworld");
    binary::write_u64be(body, codec::pack_pos(x, y, z));
    binary::write_f32be(body, angle);
    binary::write_f32be(body, 0.0);
    codec::frame_java_packet(out, CB_PLAY_SET_DEFAULT_SPAWN, body);
}

fn encode_block_changed_ack(out: u8[>..]&, sequence: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, sequence);
    codec::frame_java_packet(out, CB_PLAY_BLOCK_CHANGED_ACK, body);
}

fn encode_sync_player_pos(out: u8[>..]&, x: f64, y: f64, z: f64, yaw: f32, pitch: f32, teleport_id: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, teleport_id);
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    binary::write_f64be(body, 0.0);
    binary::write_f64be(body, 0.0);
    binary::write_f64be(body, 0.0);
    binary::write_f32be(body, yaw);
    binary::write_f32be(body, pitch);
    binary::write_i32be(body, 0);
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

// MC 26.1+ SetTime (WorldClock format):
// Long gameTime + VarInt(1) + VarInt(0 clockId=overworld) + VarLong(totalTicks) + Float(0) + Float(rate)
fn encode_update_time(out: u8[>..]&, world_age: i64, daytime: i64, advance: bool) {
    var body: u8[>..] = [];
    binary::write_i64be(body, world_age);
    codec::write_i32(body, 1);
    codec::write_i32(body, 0);
    codec::write_i64(body, daytime);
    binary::write_f32be(body, 0.0);
    binary::write_f32be(body, if advance { 1.0 } else { 0.0 });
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

// Player Info Update (AddPlayer + UpdateListed + UpdateGameMode + UpdateLatency)
fn encode_player_info_add(out: u8[>..]&, p: player::Player&) {
    var body: u8[>..] = [];
    body.push(0x1D); // bits: 0x01 AddPlayer | 0x04 UpdateGameMode | 0x08 UpdateListed | 0x10 UpdateLatency
    codec::write_i32(body, 1); // 1 player entry
    for i in 16 { body.push(p.uuid[i]); }
    codec::write_string(body, p.username);
    codec::write_i32(body, 0); // properties count
    codec::write_i32(body, p.gamemode);
    body.push(1); // listed = true
    codec::write_i32(body, 20); // latency ms
    codec::frame_java_packet(out, CB_PLAY_PLAYER_INFO_ADD, body);
}

fn encode_player_info_remove(out: u8[>..]&, uuid: const u8[16]) {
    var body: u8[>..] = [];
    codec::write_i32(body, 1);
    for i in 16 { body.push(uuid[i]); }
    codec::frame_java_packet(out, CB_PLAY_PLAYER_INFO_REM, body);
}

// Spawn a remote player entity (type ID 159 = minecraft:player in Java 26.3 / Protocol 777)
fn encode_spawn_player_entity(out: u8[>..]&, p: player::Player&) {
    var body: u8[>..] = [];
    codec::write_i32(body, p.entity_id);
    for i in 16 { body.push(p.uuid[i]); }
    codec::write_i32(body, 159); // minecraft:player in 26.3
    binary::write_f64be(body, p.x);
    binary::write_f64be(body, p.y);
    binary::write_f64be(body, p.z);
    body.push(0); // lpVec3 zero velocity byte in 26.3
    body.push(deg_to_angle(p.pitch));
    body.push(deg_to_angle(p.yaw));
    body.push(deg_to_angle(p.yaw)); // head yaw
    codec::write_i32(body, 0); // data
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, body);
}

// Map edition-agnostic MobKind to exact Java 26.3 (Protocol 777) entity type ID.
fn mob_kind_to_java_type(k: mob::MobKind) -> i32 {
    return match k {
        Cow => 30,
        Pig => 101,
        Sheep => 114,
        Chicken => 26,
        Horse => 67,
        Villager => 143,
        Wolf => 152,
        Bee => 11,
        IronGolem => 71,
        Zombie => 154,
        Skeleton => 118,
        Creeper => 32,
        Spider => 127,
        Enderman => 42,
        Slime => 120,
        Blaze => 14,
        Ghast => 58,
        Piglin => 102,
    };
}

// Spawn a non-player mob entity (exact Java 26.3 AddEntity wire layout).
fn encode_spawn_mob(out: u8[>..]&, m: mob::MobEntity&) {
    var body: u8[>..] = [];
    codec::write_i32(body, m.entity_id);
    // Deterministic pseudo-UUID from entity_id
    for i in 16 {
        let b = ((m.entity_id + i as i32 * 31) & 0xFF) as u8;
        body.push(if i == 6 { (b & 0x0F) | 0x40 } else if i == 8 { (b & 0x3F) | 0x80 } else { b });
    }
    codec::write_i32(body, mob_kind_to_java_type(m.kind));
    binary::write_f64be(body, m.x);
    binary::write_f64be(body, m.y);
    binary::write_f64be(body, m.z);
    body.push(0); // lpVec3 zero velocity byte in 26.3
    body.push(0); // pitch
    body.push(deg_to_angle(m.yaw));
    body.push(deg_to_angle(m.yaw)); // head yaw
    codec::write_i32(body, 0); // data
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, body);
}

// Spawn a dropped item entity (type 72 = minecraft:item in 26.3) + ItemStack metadata.
fn encode_spawn_item_entity(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64, stack: item::ItemStack) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    for i in 16 {
        let b = ((entity_id + i as i32 * 17) & 0xFF) as u8;
        body.push(if i == 6 { (b & 0x0F) | 0x40 } else if i == 8 { (b & 0x3F) | 0x80 } else { b });
    }
    codec::write_i32(body, 72); // minecraft:item in 26.3
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    body.push(0); // lpVec3 zero velocity
    body.push(0);
    body.push(0);
    body.push(0);
    codec::write_i32(body, 0);
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, body);

    // Follow up immediately with Entity Metadata (index 8 = ItemStack, type 7)
    var meta: u8[>..] = [];
    codec::write_i32(meta, entity_id);
    meta.push(META_INDEX_ITEM_ENTITY);
    codec::write_i32(meta, META_TYPE_ITEM_STACK);
    codec::write_i32(meta, stack.count);
    codec::write_i32(meta, stack.item_id);
    codec::write_i32(meta, 0); // components_to_add = 0
    codec::write_i32(meta, 0); // components_to_remove = 0
    meta.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, meta);
}

fn encode_hurt_animation(out: u8[>..]&, entity_id: i32, yaw: f32) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    binary::write_f32be(body, yaw);
    codec::frame_java_packet(out, CB_PLAY_HURT_ANIM, body);
}

fn encode_rotate_head(out: u8[>..]&, entity_id: i32, head_yaw: f32) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    body.push(deg_to_angle(head_yaw));
    codec::frame_java_packet(out, CB_PLAY_ROTATE_HEAD, body);
}

fn encode_take_item_entity(out: u8[>..]&, item_entity_id: i32, collector_entity_id: i32, count: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, item_entity_id);
    codec::write_i32(body, collector_entity_id);
    codec::write_i32(body, count);
    codec::frame_java_packet(out, CB_PLAY_TAKE_ITEM_ENTITY, body);
}

// Exact Protocol 777 (26.3) ClientboundRespawn packet.
fn encode_respawn(out: u8[>..]&, hashed_seed: i64, gamemode: u8, data_kept: u8) {
    var body: u8[>..] = [];
    codec::write_i32(body, 0); // dimension type ID 0 (overworld)
    codec::write_string(body, "minecraft:overworld");
    binary::write_i64be(body, hashed_seed);
    codec::write_i32(body, gamemode); // GameType.STREAM_CODEC = VarInt
    codec::write_i32(body, 0); // previousGamemode (OPTIONAL_VAR_INT: 0 = empty)
    body.push(0); // is_debug = false
    body.push(0); // is_flat = false
    body.push(0); // has_death_location = false
    codec::write_i32(body, 0); // portal cooldown
    codec::write_i32(body, 63); // sea level
    body.push(data_kept);
    codec::frame_java_packet(out, CB_PLAY_RESPAWN, body);
}

fn encode_entity_teleport(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64, yaw: f32, pitch: f32, on_ground: bool) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    binary::write_f64be(body, 0.0);
    binary::write_f64be(body, 0.0);
    binary::write_f64be(body, 0.0);
    binary::write_f32be(body, yaw);
    binary::write_f32be(body, pitch);
    binary::write_i32be(body, 0); // relative flags
    body.push(if on_ground { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_ENTITY_TELEPORT, body);
}

fn encode_remove_entity(out: u8[>..]&, entity_id: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, 1);
    codec::write_i32(body, entity_id);
    codec::frame_java_packet(out, CB_PLAY_REMOVE_ENTITIES, body);
}

fn encode_entity_animation(out: u8[>..]&, entity_id: i32, hand: u8) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    body.push(hand);
    codec::frame_java_packet(out, CB_PLAY_SWING_ANIMATION, body);
}

// Encode Java 26.1+ Player Entity Metadata (flags, pose, health, main_hand=15, skin_parts=16)
fn encode_player_metadata(out: u8[>..]&, p: player::Player&) {
    var body: u8[>..] = [];
    codec::write_i32(body, p.entity_id);
    var flags: u8 = 0;
    if p.sneaking { flags = flags | ENTITY_FLAG_SNEAKING; }
    if p.sprinting { flags = flags | ENTITY_FLAG_SPRINTING; }
    var pose: i32 = POSE_STANDING;
    if p.sneaking { pose = POSE_CROUCHING; }
    body.push(META_INDEX_FLAGS);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(flags);
    body.push(META_INDEX_POSE);
    codec::write_i32(body, META_TYPE_POSE);
    codec::write_i32(body, pose);
    body.push(META_INDEX_HEALTH);
    codec::write_i32(body, META_TYPE_FLOAT);
    binary::write_f32be(body, p.health);
    body.push(META_INDEX_MAIN_HAND);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(1);
    body.push(META_INDEX_SKIN_PARTS);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(0x7F);
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

fn write_codec_bitset_u32(out: u8[>..]&, bits: u32) {
    if bits == 0 {
        codec::write_i32(out, 0);
        return;
    }
    var raw: u8[4] = [
        (bits & 0xFF) as u8,
        ((bits >> 8) & 0xFF) as u8,
        ((bits >> 16) & 0xFF) as u8,
        ((bits >> 24) & 0xFF) as u8,
    ];
    var end: i64 = 4;
    while end > 0 && raw[end - 1] == 0 { end--; }
    codec::write_i32(out, end as i32);
    for i in end { out.push(raw[i]); }
}

fn write_heightmap_9bit(out: u8[>..]&, hm_type: i32, heights: const i16[256]) {
    // 384-block world needs 9 bits/entry (0..511), 7 entries per u64 -> 37 longs for 256 columns.
    codec::write_i32(out, hm_type);
    codec::write_i32(out, 37);
    var cur: u64 = 0;
    var pos: u64 = 0;
    var cnt: i32 = 0;
    for z in 16 {
        for x in 16 {
            var v: i32 = heights[z * 16 + x] + 1 + 64;
            if v < 0 { v = 0; }
            if v > 511 { v = 511; }
            cur = cur | (((v as u64) & 0x1FF) << pos);
            pos += 9;
            cnt++;
            if cnt == 7 {
                binary::write_u64be(out, cur);
                cur = 0;
                pos = 0;
                cnt = 0;
            }
        }
    }
    if cnt > 0 { binary::write_u64be(out, cur); }
}

// Encode full 24-section Java 26.3 Chunk Data & Update Light packet:
// - Protocol 774+ VarInt heightmaps array: WORLD_SURFACE (1) + MOTION_BLOCKING (4)
// - Section header: Short(non_air) + Short(fluid_count)
// - Protocol 1.21.5+ PaletteContainer (no VarInt long-array length prefix)
// - Protocol 777 codecBitSet sky/block light masks + nibble arrays + above-world full-sky section
fn encode_chunk_data_with_light(out: u8[>..]&, c: chunk::Chunk&) {
    var body: u8[>..] = [];
    binary::write_i32be(body, c.cx);
    binary::write_i32be(body, c.cz);

    // Protocol 774+ heightmaps: WORLD_SURFACE (1) and MOTION_BLOCKING (4)
    codec::write_i32(body, 2);
    write_heightmap_9bit(body, 1, c.heightmap);
    write_heightmap_9bit(body, 4, c.motion_blocking);

    // Build section byte array (24 sections)
    var sec_data: u8[>..] = [];
    for s in chunk::SECTIONS {
        let base_y = chunk::MIN_Y + s * 16;
        var non_air:   i16 = 0;
        var fluid_cnt: i16 = 0;
        let first = c.blocks[chunk::block_index(0, base_y, 0)];
        var uniform = true;

        for dy in 16 {
            for dz in 16 {
                for dx in 16 {
                    let b = c.blocks[chunk::block_index(dx as i32, base_y + dy as i32, dz as i32)];
                    if !blocks::is_air_like(b) {
                        non_air++;
                        if blocks::is_fluid(b) { fluid_cnt++; }
                    }
                    if b != first { uniform = false; }
                }
            }
        }
        binary::write_i16be(sec_data, non_air);
        binary::write_i16be(sec_data, fluid_cnt);
        if uniform {
            // Single-value palette (1.21.5+: bits=0 + VarInt(value), no data length)
            sec_data.push(0);
            codec::write_i32(sec_data, blockconv::canonical_to_java(first));
        } else {
            // Indirect palette (bits 4..8): 4x smaller on the wire and immune to
            // Minecraft's global BlockState registry bit-width (16 bits in 26.3).
            var palette: i32[>..] = [];
            for dy in 16 {
                for dz in 16 {
                    for dx in 16 {
                        let st = blockconv::canonical_to_java(c.blocks[chunk::block_index(dx as i32, base_y + dy as i32, dz as i32)]);
                        var found = false;
                        for pi in palette.len {
                            if palette[pi] == st {
                                found = true;
                                break;
                            }
                        }
                        if !found { palette.push(st); }
                    }
                }
            }
            if palette.len <= 256 {
                var bits: u8 = 4;
                if palette.len > 128 {
                    bits = 8;
                } else if palette.len > 64 {
                    bits = 7;
                } else if palette.len > 32 {
                    bits = 6;
                } else if palette.len > 16 {
                    bits = 5;
                }
                sec_data.push(bits);
                codec::write_i32(sec_data, palette.len as i32);
                for pi in palette.len { codec::write_i32(sec_data, palette[pi]); }
                let entries_per_long: i32 = 64 / (bits as i32);
                let mask:             u64 = ((1 as u64) << bits) - 1;
                var cur_long:      u64 = 0;
                var bit_pos:       u64 = 0;
                var entry_in_long: i32 = 0;
                for dy in 16 {
                    for dz in 16 {
                        for dx in 16 {
                            let st = blockconv::canonical_to_java(c.blocks[chunk::block_index(dx as i32, base_y + dy as i32, dz as i32)]);
                            var pidx: u64 = 0;
                            for pi in palette.len {
                                if palette[pi] == st {
                                    pidx = pi as u64;
                                    break;
                                }
                            }
                            cur_long = cur_long | ((pidx & mask) << bit_pos);
                            bit_pos += bits;
                            entry_in_long++;
                            if entry_in_long == entries_per_long {
                                binary::write_u64be(sec_data, cur_long);
                                cur_long = 0;
                                bit_pos = 0;
                                entry_in_long = 0;
                            }
                        }
                    }
                }
                if entry_in_long > 0 { binary::write_u64be(sec_data, cur_long); }
            } else {
                // Direct/Global palette fallback (Minecraft 26.3 uses 16 bits/entry -> 4 entries/long)
                sec_data.push(16);
                var cur_long: u64 = 0;
                var bit_pos:  u64 = 0;
                var entry_in_long = 0;
                for dy in 16 {
                    for dz in 16 {
                        for dx in 16 {
                            let st = blockconv::canonical_to_java(c.blocks[chunk::block_index(dx as i32, base_y + dy as i32, dz as i32)]) as! u64;
                            cur_long = cur_long | ((st & 0xFFFF) << bit_pos);
                            bit_pos += 16;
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
        }
        // Real per-section 3D 4x4x4 biome palette from chunk.biomes[1536] (26.3 format)
        let bbase = (s as i64) * 64;
        var bpal: u8[>..] = [];
        for bi in 64 {
            let b = c.biomes[bbase + bi];
            var seen = false;
            for pi in bpal.len {
                if bpal[pi] == b {
                    seen = true;
                    break;
                }
            }
            if !seen { bpal.push(b); }
        }
        if bpal.len <= 1 {
            sec_data.push(0);
            codec::write_i32(sec_data, if bpal.len == 1 { bpal[0] } else { 41 });
        } else if bpal.len > 8 {
            // Direct palette (bbits = 7 covers all 67 biomes without truncation)
            let bbits: u8 = 7;
            sec_data.push(bbits);
            let b_per_long: i32 = 64 / (bbits as i32);
            let bmask:      u64 = ((1 as u64) << bbits) - 1;
            var bcur: u64 = 0;
            var bpos: u64 = 0;
            var bcnt: i32 = 0;
            for bi in 64 {
                let b = c.biomes[bbase + bi] as u64;
                bcur = bcur | ((b & bmask) << bpos);
                bpos += bbits;
                bcnt++;
                if bcnt == b_per_long {
                    binary::write_u64be(sec_data, bcur);
                    bcur = 0;
                    bpos = 0;
                    bcnt = 0;
                }
            }
            if bcnt > 0 { binary::write_u64be(sec_data, bcur); }
        } else {
            var bbits: u8 = 1;
            if bpal.len > 4 {
                bbits = 3;
            } else if bpal.len > 2 {
                bbits = 2;
            }
            sec_data.push(bbits);
            codec::write_i32(sec_data, bpal.len as i32);
            for pi in bpal.len { codec::write_i32(sec_data, bpal[pi]); }
            let b_per_long: i32 = 64 / (bbits as i32);
            let bmask:      u64 = ((1 as u64) << bbits) - 1;
            var bcur: u64 = 0;
            var bpos: u64 = 0;
            var bcnt: i32 = 0;
            for bi in 64 {
                let b = c.biomes[bbase + bi];
                var pidx: u64 = 0;
                for pi in bpal.len {
                    if bpal[pi] == b {
                        pidx = pi as u64;
                        break;
                    }
                }
                bcur = bcur | ((pidx & bmask) << bpos);
                bpos += bbits;
                bcnt++;
                if bcnt == b_per_long {
                    binary::write_u64be(sec_data, bcur);
                    bcur = 0;
                    bpos = 0;
                    bcnt = 0;
                }
            }
            if bcnt > 0 { binary::write_u64be(sec_data, bcur); }
        }
    }

    codec::write_i32(body, sec_data.len as i32);
    body.append(sec_data);
    codec::write_i32(body, 0); // block entities count

    // Light data: 26 mask bits (bit 0 = below world, bits 1..24 = 24 sections, bit 25 = above world)
    // Emit sky light for all 24 sections + above-world full-sky section (bits 1..25 = 0x03FFFFFE)
    // Emit block light for every section that has non-zero block light emitters (torches, lava, glowstone)
    let all_bits:       u32 = 0x03FFFFFF;
    let sky_mask:       u32 = 0x03FFFFFE;
    let empty_sky_mask: u32 = all_bits ^ sky_mask;
    var blk_mask:      u32 = 0;
    var blk_sec_count: i32 = 0;
    for s in chunk::SECTIONS {
        let base_y = chunk::MIN_Y + s * 16;
        var has_bl = false;
        for dy in 16 {
            for dz in 16 {
                for dx in 16 {
                    if c.block_light[chunk::block_index(dx as i32, base_y + dy as i32, dz as i32)] > 0 {
                        has_bl = true;
                        break;
                    }
                }
                if has_bl { break; }
            }
            if has_bl { break; }
        }
        if has_bl {
            blk_mask = blk_mask | ((1 as u32) << ((s + 1) as u32));
            blk_sec_count++;
        }
    }
    let empty_blk_mask: u32 = all_bits ^ blk_mask;
    write_codec_bitset_u32(body, sky_mask);       // sky light mask
    write_codec_bitset_u32(body, blk_mask);       // block light mask
    write_codec_bitset_u32(body, empty_sky_mask); // empty sky mask
    write_codec_bitset_u32(body, empty_blk_mask); // empty block mask

    // 25 sky light arrays (24 sections + 1 above-world full sky)
    codec::write_i32(body, 25);
    for s in chunk::SECTIONS {
        let base_y = chunk::MIN_Y + s * 16;
        codec::write_i32(body, 2048);
        for dy in 16 {
            for dz in 16 {
                var dx: i32 = 0;
                while dx < 16 {
                    let lo = c.sky_light[chunk::block_index(dx, base_y + dy as i32, dz as i32)] & 0x0F;
                    let hi = c.sky_light[chunk::block_index(dx + 1, base_y + dy as i32, dz as i32)] & 0x0F;
                    body.push(lo | (hi << 4));
                    dx += 2;
                }
            }
        }
    }
    // Above-world virtual section (full sky = 15)
    codec::write_i32(body, 2048);
    for _ in 2048 { body.push(0xFF); }

    // Block light arrays for sections with non-zero emitters
    codec::write_i32(body, blk_sec_count);
    for s in chunk::SECTIONS {
        if (blk_mask & ((1 as u32) << ((s + 1) as u32))) == 0 { continue; }
        let base_y = chunk::MIN_Y + s * 16;
        codec::write_i32(body, 2048);
        for dy in 16 {
            for dz in 16 {
                var dx: i32 = 0;
                while dx < 16 {
                    let lo = c.block_light[chunk::block_index(dx, base_y + dy as i32, dz as i32)] & 0x0F;
                    let hi = c.block_light[chunk::block_index(dx + 1, base_y + dy as i32, dz as i32)] & 0x0F;
                    body.push(lo | (hi << 4));
                    dx += 2;
                }
            }
        }
    }

    codec::frame_java_packet(out, CB_PLAY_CHUNK_DATA, body);
}

fn encode_set_container_slot(out: u8[>..]&, window_id: i32, state_id: i32, slot: i16, item_id: i32, count: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, window_id);
    codec::write_i32(body, state_id);
    binary::write_i16be(body, slot);
    if item_id <= 0 || count <= 0 {
        codec::write_i32(body, 0);
    } else {
        codec::write_i32(body, count);
        codec::write_i32(body, item_id);
        codec::write_i32(body, 0); // added components
        codec::write_i32(body, 0); // removed components
    }
    codec::frame_java_packet(out, CB_PLAY_SET_SLOT, body);
}

// Clientbound ContainerSetData (Protocol 777 ID 19): window_id (VarInt), property (i16be), value (i16be)
fn encode_set_container_data(out: u8[>..]&, window_id: i32, property: i16, value: i16) {
    var body: u8[>..] = [];
    codec::write_i32(body, window_id);
    binary::write_i16be(body, property);
    binary::write_i16be(body, value);
    codec::frame_java_packet(out, CB_PLAY_SET_DATA, body);
}

// Clientbound OpenScreen (Protocol 777 ID 60): window_id (VarInt), window_type (VarInt), title (Network NBT TAG_STRING)
fn encode_open_screen(out: u8[>..]&, window_id: i32, window_type: i32, title: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_i32(body, window_id);
    codec::write_i32(body, window_type);
    body.push(nbt::TAG_STRING);
    binary::write_u16be(body, title.len as u16);
    body.append(title);
    codec::frame_java_packet(out, CB_PLAY_OPEN_SCREEN, body);
}

// Decode Serverbound ContainerClick header: window_id (VarInt), state_id (VarInt), slot (i16be), button (i8), mode (VarInt)
fn decode_container_click(payload: const u8[:]) -> i32, i32, i16, i8, i32, bool {
    let win_id, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 { return 0, 0, 0, 0, 0, false; }
    let state_id, n2, ok2 = codec::read_i32(payload, n1);
    if !ok2 { return 0, 0, 0, 0, 0, false; }
    let off = n1 + n2;
    let slot, ok3 = binary::read_i16be(payload, off);
    if !ok3 || off + 3 > payload.len { return 0, 0, 0, 0, 0, false; }
    let button = payload[off + 2] as! i8;
    let mode, _, ok4 = codec::read_i32(payload, off + 3);
    if !ok4 { return 0, 0, 0, 0, 0, false; }
    return win_id, state_id, slot, button, mode, true;
}

// Decode Serverbound SetCreativeModeSlot (slot: i16be, count: VarInt, [item_id: VarInt])
fn decode_set_creative_slot(payload: const u8[:]) -> i16, i32, i32, bool {
    let slot, ok1 = binary::read_i16be(payload, 0);
    if !ok1 { return 0, 0, 0, false; }
    let count, n1, ok2 = codec::read_i32(payload, 2);
    if !ok2 { return 0, 0, 0, false; }
    if count <= 0 { return slot, 0, 0, true; }
    let item_id, _, ok3 = codec::read_i32(payload, 2 + n1);
    if !ok3 { return 0, 0, 0, false; }
    return slot, item_id, count, true;
}

// --- Serverbound Play Decoders ---

fn decode_move_pos(payload: const u8[:]) -> f64, f64, f64, bool, bool {
    if payload.len < 25 { return 0.0, 0.0, 0.0, false, false; }
    let x, ok1 = binary::read_f64be(payload, 0);
    let y, ok2 = binary::read_f64be(payload, 8);
    let z, ok3 = binary::read_f64be(payload, 16);
    let flags = payload[24];
    return x, y, z, (flags & 0x01) != 0, ok1 && ok2 && ok3;
}

fn decode_move_pos_rot(payload: const u8[:]) -> f64, f64, f64, f32, f32, bool, bool {
    if payload.len < 33 { return 0.0, 0.0, 0.0, 0.0, 0.0, false, false; }
    let x, ok1 = binary::read_f64be(payload, 0);
    let y, ok2 = binary::read_f64be(payload, 8);
    let z, ok3 = binary::read_f64be(payload, 16);
    let yaw, ok4 = binary::read_f32be(payload, 24);
    let pitch, ok5 = binary::read_f32be(payload, 28);
    let flags = payload[32];
    return x, y, z, yaw, pitch, (flags & 0x01) != 0, ok1 && ok2 && ok3 && ok4 && ok5;
}

fn decode_move_rot(payload: const u8[:]) -> f32, f32, bool, bool {
    if payload.len < 9 { return 0.0, 0.0, false, false; }
    let yaw, ok1 = binary::read_f32be(payload, 0);
    let pitch, ok2 = binary::read_f32be(payload, 4);
    let flags = payload[8];
    return yaw, pitch, (flags & 0x01) != 0, ok1 && ok2;
}

// Serverbound PlayerAction (status: VarInt, pos: u64, face: u8, sequence: VarInt)
fn decode_player_action(payload: const u8[:]) -> i32, i32, i32, i32, u8, i32, bool {
    let status, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 { return 0, 0, 0, 0, 0, 0, false; }
    let packed, ok2 = binary::read_u64be(payload, n1);
    if !ok2 || n1 + 9 > payload.len { return 0, 0, 0, 0, 0, 0, false; }
    let face = payload[n1 + 8];
    let seq, _, ok3 = codec::read_i32(payload, n1 + 9);
    if !ok3 { return 0, 0, 0, 0, 0, 0, false; }
    let x, y, z = codec::unpack_pos(packed);
    return status, x, y, z, face, seq, true;
}

// Serverbound UseItemOn (hand: VarInt, pos: u64, face: VarInt, cx/cy/cz: f32*3, inside: u8, worldBorderHit: u8, sequence: VarInt)
fn decode_use_item_on(payload: const u8[:]) -> i32, i32, i32, i32, i32, i32, bool {
    let hand, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 { return 0, 0, 0, 0, 0, 0, false; }
    let packed, ok2 = binary::read_u64be(payload, n1);
    if !ok2 { return 0, 0, 0, 0, 0, 0, false; }
    let face, n2, ok3 = codec::read_i32(payload, n1 + 8);
    if !ok3 { return 0, 0, 0, 0, 0, 0, false; }
    let off = n1 + 8 + n2 + 12 + 2; // 3 floats + inside + worldBorderHit
    let seq, _, ok4 = codec::read_i32(payload, off);
    let x, y, z = codec::unpack_pos(packed);
    return hand, x, y, z, face, if ok4 { seq } else { 0 }, true;
}

fn decode_use_item_on_full(payload: const u8[:]) -> i32, i32, i32, i32, i32, f32, i32, bool {
    let hand, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 { return 0, 0, 0, 0, 0, 0.5, 0, false; }
    let packed, ok2 = binary::read_u64be(payload, n1);
    if !ok2 { return 0, 0, 0, 0, 0, 0.5, 0, false; }
    let face, n2, ok3 = codec::read_i32(payload, n1 + 8);
    if !ok3 { return 0, 0, 0, 0, 0, 0.5, 0, false; }
    let foff = n1 + 8 + n2;
    let cy, cy_ok = binary::read_f32be(payload, foff + 4);
    let seq, _, ok4 = codec::read_i32(payload, foff + 14);
    let x, y, z = codec::unpack_pos(packed);
    return hand, x, y, z, face, if cy_ok { cy } else { 0.5 }, if ok4 { seq } else { 0 }, true;
}

fn decode_player_command(payload: const u8[:]) -> i32, i32, i32, bool {
    let eid, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 { return 0, 0, 0, false; }
    let action, n2, ok2 = codec::read_i32(payload, n1);
    if !ok2 { return 0, 0, 0, false; }
    let boost, _, ok3 = codec::read_i32(payload, n1 + n2);
    return eid, action, if ok3 { boost } else { 0 }, true;
}

fn decode_player_input(payload: const u8[:]) -> u8, bool {
    if payload.len < 1 { return 0, false; }
    return payload[0], true;
}

fn decode_move_status(payload: const u8[:]) -> bool, bool {
    if payload.len < 1 { return false, false; }
    return (payload[0] & 0x01) != 0, true;
}

// --- Additional Protocol 777 Clientbound Encoders ---

fn encode_login_compression(out: u8[>..]&, threshold: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, threshold);
    codec::frame_java_packet(out, 0x03, body);
}

fn encode_chunk_batch_start(out: u8[>..]&) {
    var empty: u8[>..] = [];
    codec::frame_java_packet(out, CB_PLAY_CHUNK_BATCH_START, empty);
}

fn encode_chunk_batch_finished(out: u8[>..]&, batch_size: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, batch_size);
    codec::frame_java_packet(out, CB_PLAY_CHUNK_BATCH_FIN, body);
}

// ForgetLevelChunk (ID 38): single packed ChunkPos.toLong() = (z << 32) | (x & 0xFFFFFFFF)
fn encode_forget_chunk(out: u8[>..]&, cx: i32, cz: i32) {
    var body: u8[>..] = [];
    let packed: i64 = ((cz as i64) << 32) | ((cx as i64) & 0xFFFFFFFF);
    binary::write_i64be(body, packed);
    codec::frame_java_packet(out, CB_PLAY_FORGET_CHUNK, body);
}

fn encode_change_difficulty(out: u8[>..]&, difficulty: u8, locked: bool) {
    var body: u8[>..] = [];
    body.push(difficulty);
    body.push(if locked { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_CHANGE_DIFFICULTY, body);
}

// Vanilla GameEvents: 1 = BeginRain, 2 = EndRain, 7 = RainLevel, 8 = ThunderLevel
fn encode_weather(out: u8[>..]&, raining: bool, thundering: bool) {
    encode_game_event(out, if raining { 1 } else { 2 }, 0.0);
    encode_game_event(out, 7, if raining { 1.0 } else { 0.0 });
    encode_game_event(out, 8, if raining && thundering { 1.0 } else { 0.0 });
}

fn write_slot_stack(body: u8[>..]&, st: item::ItemStack) {
    if item::is_empty(st) {
        codec::write_i32(body, 0);
    } else {
        codec::write_i32(body, st.count);
        codec::write_i32(body, st.item_id);
        codec::write_i32(body, 0); // components_to_add
        codec::write_i32(body, 0); // components_to_remove
    }
}

// Full 46-slot player inventory ContainerSetContent (ID 18)
fn encode_set_container_content_player(out: u8[>..]&, state_id: i32, p: player::Player&, carried: item::ItemStack) {
    var body: u8[>..] = [];
    codec::write_i32(body, 0); // window 0 = player inventory
    codec::write_i32(body, state_id);
    codec::write_i32(body, 46);
    // 0..4: crafting output + 2x2 grid (empty)
    for _ in 5 { write_slot_stack(body, item::empty_stack()); }
    // 5..8: armor (inventory[36..39])
    for i in 4 { write_slot_stack(body, p.inventory[36 + i]); }
    // 9..35: main inventory (inventory[9..35])
    for i in 27 { write_slot_stack(body, p.inventory[9 + i]); }
    // 36..44: hotbar (inventory[0..8])
    for i in 9 { write_slot_stack(body, p.inventory[i]); }
    // 45: offhand (inventory[40])
    write_slot_stack(body, p.inventory[40]);
    // carried item
    write_slot_stack(body, carried);
    codec::frame_java_packet(out, CB_PLAY_SET_CONTENT, body);
}

// Basic Brigadier Commands tree (ID 16) with root + core server commands
fn encode_commands_basic(out: u8[>..]&) {
    let cmds: const u8[:][10] = [
        "help", "list", "gamemode", "tp", "give", "time", "weather", "seed", "say", "stop",
    ];
    var body: u8[>..] = [];
    codec::write_i32(body, 11); // node 0 (root) + 10 literal nodes
    // Node 0: root (flags=0), children 1..10
    body.push(0x00);
    codec::write_i32(body, 10);
    for i in 10 { codec::write_i32(body, (i + 1) as i32); }
    // Nodes 1..10: literal (0x01) | executable (0x04) = 0x05
    for i in 10 {
        body.push(0x05);
        codec::write_i32(body, 0); // no children
        codec::write_string(body, cmds[i]);
    }
    codec::write_i32(body, 0); // root index = 0
    codec::frame_java_packet(out, CB_PLAY_COMMANDS, body);
}

fn encode_set_equipment(out: u8[>..]&, entity_id: i32, equip_slot: u8, stack: item::ItemStack) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    body.push(equip_slot & 0x7F); // single entry (bit 7 = 0)
    write_slot_stack(body, stack);
    codec::frame_java_packet(out, CB_PLAY_SET_EQUIPMENT, body);
}

fn encode_block_destruction(out: u8[>..]&, breaker_id: i32, x: i32, y: i32, z: i32, stage: u8) {
    var body: u8[>..] = [];
    codec::write_i32(body, breaker_id);
    binary::write_u64be(body, codec::pack_pos(x, y, z));
    body.push(stage);
    codec::frame_java_packet(out, CB_PLAY_BLOCK_DESTRUCTION, body);
}

fn encode_level_event(out: u8[>..]&, event: i32, x: i32, y: i32, z: i32, data: i32, global: bool) {
    var body: u8[>..] = [];
    binary::write_i32be(body, event);
    binary::write_u64be(body, codec::pack_pos(x, y, z));
    binary::write_i32be(body, data);
    body.push(if global { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_LEVEL_EVENT, body);
}

fn encode_sound(out: u8[>..]&, sound_name: const u8[:], source: i32, x: f64, y: f64, z: f64, volume: f32, pitch: f32, seed: i64) {
    var body: u8[>..] = [];
    codec::write_i32(body, 0); // direct SoundEvent (not registry ID)
    codec::write_string(body, sound_name);
    body.push(0); // fixedRange = false
    codec::write_i32(body, source);
    binary::write_i32be(body, (x * 8.0) as i32);
    binary::write_i32be(body, (y * 8.0) as i32);
    binary::write_i32be(body, (z * 8.0) as i32);
    binary::write_f32be(body, volume);
    binary::write_f32be(body, pitch);
    binary::write_i64be(body, seed);
    codec::frame_java_packet(out, CB_PLAY_SOUND, body);
}

fn encode_sound_entity(out: u8[>..]&, sound_name: const u8[:], source: i32, entity_id: i32, volume: f32, pitch: f32, seed: i64) {
    var body: u8[>..] = [];
    codec::write_i32(body, 0); // direct SoundEvent
    codec::write_string(body, sound_name);
    body.push(0); // fixedRange = false
    codec::write_i32(body, source);
    codec::write_i32(body, entity_id);
    binary::write_f32be(body, volume);
    binary::write_f32be(body, pitch);
    binary::write_i64be(body, seed);
    codec::frame_java_packet(out, CB_PLAY_SOUND_ENTITY, body);
}

fn encode_update_mob_effect(out: u8[>..]&, entity_id: i32, effect_id: i32, amplifier: i32, duration: i32, flags: u8) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    codec::write_i32(body, effect_id);
    codec::write_i32(body, amplifier);
    codec::write_i32(body, duration);
    body.push(flags);
    codec::frame_java_packet(out, CB_PLAY_UPDATE_MOB_EFFECT, body);
}

fn encode_remove_mob_effect(out: u8[>..]&, entity_id: i32, effect_id: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    codec::write_i32(body, effect_id);
    codec::frame_java_packet(out, CB_PLAY_REMOVE_MOB_EFFECT, body);
}

fn encode_entity_event(out: u8[>..]&, entity_id: i32, status: u8) {
    var body: u8[>..] = [];
    binary::write_i32be(body, entity_id);
    body.push(status);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_EVENT, body);
}

// 26.3 lpVec3 encoding for SetEntityMotion (ID 103)
fn encode_set_entity_motion(out: u8[>..]&, entity_id: i32, vx: f64, vy: f64, vz: f64) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    let ax = if vx < 0.0 { -vx } else { vx };
    let ay = if vy < 0.0 { -vy } else { vy };
    let az = if vz < 0.0 { -vz } else { vz };
    var mx = ax;
    if ay > mx { mx = ay; }
    if az > mx { mx = az; }
    if mx < 0.0001 {
        body.push(0);
    } else {
        var scale: i64 = (mx as i64) + 1;
        if scale < 1 { scale = 1; }
        let sf = scale as f64;
        let ix = ((vx / sf * 0.5 + 0.5) * 32766.0) as i64;
        let iy = ((vy / sf * 0.5 + 0.5) * 32766.0) as i64;
        let iz = ((vz / sf * 0.5 + 0.5) * 32766.0) as i64;
        let qx:        u64 = (ix & 0x7FFF) as u64;
        let qy:        u64 = (iy & 0x7FFF) as u64;
        let qz:        u64 = (iz & 0x7FFF) as u64;
        let low_scale: u64 = if scale <= 3 { scale as u64 } else { 0x04 | ((scale as u64) & 0x03) };
        let packed:    u64 = low_scale | (qx << 3) | (qy << 18) | (qz << 33);
        body.push((packed & 0xFF) as u8);
        body.push(((packed >> 8) & 0xFF) as u8);
        binary::write_u32be(body, ((packed >> 16) & 0xFFFFFFFF) as u32);
        if scale > 3 {
            codec::write_i32(body, (scale >> 2) as i32);
        }
    }
    codec::frame_java_packet(out, CB_PLAY_SET_ENTITY_MOTION, body);
}

fn encode_waypoint_track(out: u8[>..]&, uuid: const u8[16], x: i32, y: i32, z: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, 0); // TRACK
    body.push(1); // isUUID = true
    for i in 16 { body.push(uuid[i]); }
    codec::write_string(body, "minecraft:default");
    body.push(0); // hasColor = false
    codec::write_i32(body, 1); // Type.VEC3I
    codec::write_i32(body, x);
    codec::write_i32(body, y);
    codec::write_i32(body, z);
    codec::frame_java_packet(out, CB_PLAY_WAYPOINT, body);
}

fn encode_waypoint_untrack(out: u8[>..]&, uuid: const u8[16]) {
    var body: u8[>..] = [];
    codec::write_i32(body, 1); // UNTRACK
    body.push(1); // isUUID = true
    for i in 16 { body.push(uuid[i]); }
    codec::write_string(body, "minecraft:default");
    body.push(0); // hasColor = false
    codec::write_i32(body, 0); // Type.EMPTY
    codec::frame_java_packet(out, CB_PLAY_WAYPOINT, body);
}

fn encode_explode(out: u8[>..]&, x: f64, y: f64, z: f64, radius: f32) {
    var body: u8[>..] = [];
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    binary::write_f32be(body, radius);
    codec::write_i32(body, 0); // blockCount
    body.push(0); // optional playerKnockback = false
    codec::write_i32(body, 22); // explosion_emitter particle ID
    codec::write_i32(body, 0); // direct SoundEvent
    codec::write_string(body, "minecraft:entity.generic.explode");
    body.push(0); // fixedRange = false
    codec::write_i32(body, 0); // blockParticles count = 0
    codec::frame_java_packet(out, CB_PLAY_EXPLODE, body);
}
