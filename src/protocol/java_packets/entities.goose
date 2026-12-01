// Java Edition Protocol 777 entity, mob, item drop, effect, sound, and explosion encoders.
namespace java_packets;

import std;
import binary;
import math;
import gameplay.item;
import entity.player;
import entity.mob;
import entity.vehicle.minecart;
import protocol.codec;
import protocol.nbt;
import protocol.java_packets.constants;

const CB_PLAY_BUNDLE_DELIMITER_ID: i32 = 0;

// Java 26.3 (Protocol 777) ClientboundPlayerInfoUpdatePacket (ID 71 / 0x47).
// Matches Vanilla 26.3 full join action bitmask 0xFF:
// 0x01 AddPlayer | 0x02 InitChat | 0x04 UpdateGameMode | 0x08 UpdateListed |
// 0x10 UpdateLatency | 0x20 UpdateDisplayName | 0x40 UpdateListOrder | 0x80 UpdateHat.
fn encode_player_info_add(out: u8[>..]&, p: player::Player&) {
    var body: u8[>..] = [];
    body.push(0xFF);
    codec::write_i32(body, 1); // 1 player entry
    for i in 16 { body.push(p.uuid[i]); }
    let name_len = if p.username.len > 16 { 16 } else { p.username.len };
    codec::write_string(body, p.username[0..name_len]);
    if p.skin_tex_val.len > 0 {
        codec::write_i32(body, 1); // 1 property ("textures")
        codec::write_string(body, "textures");
        codec::write_string(body, p.skin_tex_val);
        if p.skin_tex_sig.len > 0 {
            body.push(1); // isSigned = true
            codec::write_string(body, p.skin_tex_sig);
        } else {
            body.push(0); // isSigned = false
        }
    } else {
        codec::write_i32(body, 0); // properties count
    }
    body.push(0);               // 0x02 InitChat: has_signature = false
    codec::write_i32(body, p.gamemode); // 0x04 UpdateGameMode
    body.push(1);               // 0x08 UpdateListed: listed = true
    codec::write_i32(body, 20); // 0x10 UpdateLatency: latency ms
    body.push(0);               // 0x20 UpdateDisplayName: has_display_name = false
    codec::write_i32(body, 0);  // 0x40 UpdateListOrder: list_order = 0
    body.push(1);               // 0x80 UpdateHat: show_hat = true
    codec::frame_java_packet(out, CB_PLAY_PLAYER_INFO_ADD, body);
}

fn encode_player_info_gamemode(out: u8[>..]&, uuid: const u8[16], gamemode: i32) {
    var body: u8[>..] = [];
    body.push(0x04); // UpdateGameMode
    codec::write_i32(body, 1);
    for i in 16 { body.push(uuid[i]); }
    codec::write_i32(body, gamemode);
    codec::frame_java_packet(out, CB_PLAY_PLAYER_INFO_ADD, body);
}

fn encode_player_info_listed(out: u8[>..]&, uuid: const u8[16], listed: bool) {
    var body: u8[>..] = [];
    body.push(0x08); // UpdateListed
    codec::write_i32(body, 1);
    for i in 16 { body.push(uuid[i]); }
    body.push(if listed { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_PLAYER_INFO_ADD, body);
}

fn encode_player_info_latency(out: u8[>..]&, uuid: const u8[16], latency_ms: i32) {
    var body: u8[>..] = [];
    body.push(0x10); // UpdateLatency
    codec::write_i32(body, 1);
    for i in 16 { body.push(uuid[i]); }
    codec::write_i32(body, latency_ms);
    codec::frame_java_packet(out, CB_PLAY_PLAYER_INFO_ADD, body);
}

fn encode_player_info_remove(out: u8[>..]&, uuid: const u8[16]) {
    var body: u8[>..] = [];
    codec::write_i32(body, 1);
    for i in 16 { body.push(uuid[i]); }
    codec::frame_java_packet(out, CB_PLAY_PLAYER_INFO_REM, body);
}

fn encode_bundle_delimiter(out: u8[>..]&) {
    codec::frame_java_packet(out, CB_PLAY_BUNDLE_DELIMITER, "");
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

// Atomic bundled remote player spawn (Vanilla 26.3: BundleDelimiter + AddEntity + SetEntityData + BundleDelimiter).
fn encode_spawn_player_bundle(out: u8[>..]&, p: player::Player&) {
    encode_bundle_delimiter(out);
    encode_spawn_player_entity(out, p);
    encode_player_metadata(out, p);
    encode_bundle_delimiter(out);
}

// Atomic bundled remote player spawn with main-hand equipment.
fn encode_spawn_player_equip_bundle(out: u8[>..]&, p: player::Player&, main_hand: item::ItemStack) {
    encode_bundle_delimiter(out);
    encode_spawn_player_entity(out, p);
    encode_player_metadata(out, p);
    encode_set_equipment(out, p.entity_id, 0, main_hand);
    encode_bundle_delimiter(out);
}

// Spawn a dropped item entity (type 72 = minecraft:item in 26.3) + ItemStack metadata in a bundle.
fn encode_spawn_item_entity(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64, stack: item::ItemStack) {
    encode_bundle_delimiter(out);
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
    encode_bundle_delimiter(out);
}

// Spawn a falling block entity (type 52 = minecraft:falling_block in Java 26.3, data = Java block state ID).
fn encode_spawn_falling_block(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64, java_block_state: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    for i in 16 {
        let b = ((entity_id + i as i32 * 23) & 0xFF) as u8;
        body.push(if i == 6 { (b & 0x0F) | 0x40 } else if i == 8 { (b & 0x3F) | 0x80 } else { b });
    }
    codec::write_i32(body, 52); // minecraft:falling_block in 26.3
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    body.push(0); // lpVec3 zero velocity
    body.push(0);
    body.push(0);
    body.push(0);
    codec::write_i32(body, java_block_state);
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, body);
}

// Update Primed TNT fuse metadata (Java 26.3 PrimedTnt DATA_FUSE_ID = index 8, VarInt).
fn encode_tnt_fuse_meta(out: u8[>..]&, entity_id: i32, fuse_ticks: i32) {
    var meta: u8[>..] = [];
    codec::write_i32(meta, entity_id);
    meta.push(8); // PrimedTnt DATA_FUSE_ID
    codec::write_i32(meta, META_TYPE_VARINT);
    codec::write_i32(meta, fuse_ticks);
    meta.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, meta);
}

// Spawn a Primed TNT entity (type 136 = minecraft:tnt in Java 26.3) + fuse metadata in a bundle.
fn encode_spawn_tnt(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64, fuse_ticks: i32) {
    encode_bundle_delimiter(out);
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    for i in 16 {
        let b = ((entity_id + i as i32 * 29) & 0xFF) as u8;
        body.push(if i == 6 { (b & 0x0F) | 0x40 } else if i == 8 { (b & 0x3F) | 0x80 } else { b });
    }
    codec::write_i32(body, 136); // minecraft:tnt in Java 26.3
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    body.push(0); // lpVec3 zero velocity (followed by SetEntityMotion)
    body.push(0); // pitch
    body.push(0); // yaw
    body.push(0); // head yaw
    codec::write_i32(body, 0); // data
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, body);
    encode_tnt_fuse_meta(out, entity_id, fuse_ticks);
    encode_bundle_delimiter(out);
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

// Exact Protocol 777 (26.3) ClientboundPlayerCombatKillPacket (ID 69 / 0x45).
fn encode_player_combat_kill(out: u8[>..]&, player_id: i32, message: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_i32(body, player_id);
    // Network NBT Tag_String (0x08) text component
    body.push(0x08);
    binary::write_u16be(body, message.len as u16);
    body.append(message);
    codec::frame_java_packet(out, CB_PLAY_PLAYER_COMBAT_KILL, body);
}

fn encode_player_combat_kill_translate(out: u8[>..]&, player_id: i32, key: const u8[:], arg_text: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_i32(body, player_id);
    nbt::write_translate_component(body, key, arg_text);
    codec::frame_java_packet(out, CB_PLAY_PLAYER_COMBAT_KILL, body);
}

struct RespawnInfo {
    hashed_seed:       i64,
    gamemode:          i32,
    previous_gamemode: i32    = -1,
    is_flat:           bool   = false,
    has_death_pos:     bool   = false,
    death_pos:         i32[3] = [0; 3],
    sea_level:         i32    = 63,
    data_kept:         u8     = 0,
}

// Protocol 777 respawn in the Java adapter's Overworld.
fn encode_respawn(out: u8[>..]&, info: RespawnInfo) {
    var body: u8[>..] = [];
    codec::write_i32(body, 0); // dimension type ID 0 (overworld)
    codec::write_string(body, "minecraft:overworld");
    binary::write_i64be(body, info.hashed_seed);
    codec::write_i32(body, info.gamemode);
    codec::write_i32(body, info.previous_gamemode + 1); // 0 = absent
    body.push(0); // is_debug
    body.push(if info.is_flat { 1 } else { 0 });
    body.push(if info.has_death_pos { 1 } else { 0 });
    if info.has_death_pos {
        codec::write_string(body, "minecraft:overworld");
        binary::write_u64be(body, codec::pack_pos(info.death_pos[0], info.death_pos[1], info.death_pos[2]));
    }
    codec::write_i32(body, 0); // portal cooldown
    codec::write_i32(body, info.sea_level);
    body.push(info.data_kept);
    codec::frame_java_packet(out, CB_PLAY_RESPAWN, body);
}

// Smooth interpolated position+rotation sync (Java 26.3 ClientboundEntityPositionSyncPacket, ID 35).
// Uses PositionPath.Linear (type 0) so the client runs smooth 3-tick interpolation and walking animations.
fn encode_entity_position_sync(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64, yaw: f32, pitch: f32, on_ground: bool) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    codec::write_i32(body, 0); // PositionPath.Type.LINEAR
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    binary::write_f32be(body, yaw);
    binary::write_f32be(body, pitch);
    body.push(if on_ground { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_ENTITY_POS_SYNC, body);
}

// The respawn tracker uses the sampled path variant with one point over two ticks.
fn encode_respawn_position_sync(out: u8[>..]&, p: player::Player&) {
    var body: u8[>..] = [];
    codec::write_i32(body, p.entity_id);
    codec::write_i32(body, 1); // sampled position path
    codec::write_i32(body, 1); // one position
    binary::write_f64be(body, p.x);
    binary::write_f64be(body, p.y);
    binary::write_f64be(body, p.z);
    codec::write_i32(body, 2); // interpolation ticks
    binary::write_f32be(body, p.yaw);
    binary::write_f32be(body, p.pitch);
    body.push(if p.on_ground { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_ENTITY_POS_SYNC, body);
}

// The first post-respawn position delta establishes the tracked ground state.
fn encode_spawn_position_delta(out: u8[>..]&, entity_id: i32, on_ground: bool) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    for _ in 3 { binary::write_i16be(body, 0); }
    body.push(if on_ground { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_MOVE_ENTITY_POS, body);
}

// Smooth body yaw + pitch rotation without position change (Java 26.3 ClientboundMoveEntityPacket.Rot, ID 57).
fn encode_move_entity_rot(out: u8[>..]&, entity_id: i32, yaw: f32, pitch: f32, on_ground: bool) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    body.push(if on_ground { 1 } else { 0 });
    body.push(deg_to_angle(yaw));
    body.push(deg_to_angle(pitch));
    codec::frame_java_packet(out, CB_PLAY_MOVE_ENTITY_ROT, body);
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

// Java 26.3 (Protocol 777) ClientboundGameAnimate (packet 2):
//   entityId(VarInt), action(UnsignedByte: 2=leave_bed, 4=crit, 5=magic_crit).
fn encode_animate_effect(out: u8[>..]&, entity_id: i32, action: u8) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    body.push(action);
    codec::frame_java_packet(out, CB_PLAY_ANIMATE, body);
}

// Java 26.3 (Protocol 777) ClientboundGameSwingAnimation (packet 123):
//   entityId(VarInt), hand(VarInt: 0=MAIN_HAND, 1=OFF_HAND),
//   SwingAnimation{type(VarInt: 1=WHACK), duration(VarInt: 6=DEFAULT)}.
// Non-hand action IDs (e.g. 4=crit particles) route to ClientboundGameAnimate (packet 2).
fn encode_entity_animation(out: u8[>..]&, entity_id: i32, hand: u8) {
    if hand > 1 {
        encode_animate_effect(out, entity_id, hand);
        return;
    }
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    codec::write_i32(body, hand); // InteractionHand (0=MAIN_HAND, 1=OFF_HAND)
    codec::write_i32(body, 1);           // SwingAnimationType.WHACK = 1
    codec::write_i32(body, 6);           // SwingAnimation.DEFAULT.duration = 6
    codec::frame_java_packet(out, CB_PLAY_SWING_ANIMATION, body);
}

fn player_metadata_flags(p: player::Player&) -> u8 {
    var flags: u8 = 0;
    if p.on_fire { flags = flags | ENTITY_FLAG_ON_FIRE; }
    if p.sneaking { flags = flags | ENTITY_FLAG_SNEAKING; }
    if p.sprinting { flags = flags | ENTITY_FLAG_SPRINTING; }
    if p.swimming { flags = flags | ENTITY_FLAG_SWIMMING; }
    return flags;
}

// Encode Java 26.1+ Player Entity Metadata (flags, pose, health, main_hand=15, skin_parts=16)
fn encode_player_metadata(out: u8[>..]&, p: player::Player&) {
    var body: u8[>..] = [];
    codec::write_i32(body, p.entity_id);
    var pose: i32 = POSE_STANDING;
    if p.swimming { pose = POSE_SWIMMING; } else if p.sneaking { pose = POSE_CROUCHING; }
    body.push(META_INDEX_FLAGS);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(player_metadata_flags(p));
    body.push(META_INDEX_POSE);
    codec::write_i32(body, META_TYPE_POSE);
    codec::write_i32(body, pose);
    body.push(META_INDEX_HEALTH);
    codec::write_i32(body, META_TYPE_FLOAT);
    binary::write_f32be(body, p.health);
    body.push(META_INDEX_MAIN_HAND);
    codec::write_i32(body, META_TYPE_HUMANOID_ARM);
    codec::write_i32(body, if p.main_hand == 0 { 0 } else { 1 }); // HumanoidArm (0=LEFT, 1=RIGHT)
    body.push(META_INDEX_SKIN_PARTS);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(p.skin_parts);
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

// A newly tracked player starts with the client defaults for flags and pose.
fn encode_respawn_player_metadata(out: u8[>..]&, p: player::Player&) {
    var body: u8[>..] = [];
    codec::write_i32(body, p.entity_id);
    let flags = player_metadata_flags(p);
    if flags != 0 {
        body.push(META_INDEX_FLAGS);
        codec::write_i32(body, META_TYPE_BYTE);
        body.push(flags);
    }
    if p.swimming || p.sneaking {
        body.push(META_INDEX_POSE);
        codec::write_i32(body, META_TYPE_POSE);
        codec::write_i32(body, if p.swimming { POSE_SWIMMING } else { POSE_CROUCHING });
    }
    body.push(META_INDEX_HEALTH);
    codec::write_i32(body, META_TYPE_FLOAT);
    binary::write_f32be(body, p.health);
    if p.main_hand == 0 {
        body.push(META_INDEX_MAIN_HAND);
        codec::write_i32(body, META_TYPE_HUMANOID_ARM);
        codec::write_i32(body, 0);
    }
    body.push(META_INDEX_SKIN_PARTS);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(p.skin_parts);
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

// Registry IDs from the official Java 26.3 attribute report.
const ATTRIBUTE_BLOCK_INTERACTION_RANGE:  i32 = 8;
const ATTRIBUTE_ENTITY_INTERACTION_RANGE: i32 = 13;
const ATTRIBUTE_MOVEMENT_SPEED:           i32 = 26;

fn write_player_attribute(out: u8[>..]&, kind: i32, base: f64, modifier: const u8[:] = "", amount: f64 = 0.0) {
    codec::write_i32(out, kind);
    binary::write_f64be(out, base);
    codec::write_i32(out, if modifier.len > 0 { 1 } else { 0 });
    if modifier.len > 0 {
        codec::write_string(out, modifier);
        binary::write_f64be(out, amount);
        out.push(0); // AddValue
    }
}

fn write_player_entity_range(out: u8[>..]&, creative: bool) {
    let modifier: const u8[:] = if creative { "minecraft:creative_mode_entity_range" } else { "" };
    write_player_attribute(out, ATTRIBUTE_ENTITY_INTERACTION_RANGE, 3.0, modifier, 2.0);
}

fn encode_respawn_player_attributes(out: u8[>..]&, p: player::Player&, pairing: bool) {
    var body: u8[>..] = [];
    codec::write_i32(body, p.entity_id);
    codec::write_i32(body, 3);
    let creative = p.gamemode == 1;
    let speed: f32 = 0.1;
    if pairing { write_player_entity_range(body, creative); }
    write_player_attribute(body, ATTRIBUTE_MOVEMENT_SPEED, speed);
    if !pairing { write_player_entity_range(body, creative); }
    let modifier: const u8[:] = if creative { "minecraft:creative_mode_block_range" } else { "" };
    write_player_attribute(body, ATTRIBUTE_BLOCK_INTERACTION_RANGE, 4.5, modifier, 0.5);
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ATTRIBUTES, body);
}

// Java 26.3 (Protocol 777) packet IDs for Pick Block and Set Held Slot.
const SB_PLAY_PICK_ITEM_FROM_BLOCK: i32 = 36;
const CB_PLAY_SET_HELD_SLOT:        i32 = 107;

// Clientbound SetHeldSlot (Java 26.3 Protocol 777 ID 107): slot (VarInt 0..8).
fn encode_set_held_slot(out: u8[>..]&, slot: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, slot);
    codec::frame_java_packet(out, CB_PLAY_SET_HELD_SLOT, body);
}

// Encode Java 26.3 Wolf DATA_ANGER_END_TIME (index 22, VarLong: > gameTime = angry/red eyes, -1 = calm).
fn encode_wolf_anger_metadata(out: u8[>..]&, entity_id: i32, angry: bool) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    body.push(META_INDEX_WOLF_ANGER_END_TIME);
    codec::write_i32(body, META_TYPE_VARLONG);
    let end_time: i64 = if angry { 0x3FFFFFFFFFFFFFFF } else { -1 };
    codec::write_i64(body, end_time);
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

// Update a mob's LivingEntity health metadata (index 9, Float) — e.g. 0.0 to trigger client death animation.
fn encode_mob_health_metadata(out: u8[>..]&, entity_id: i32, health: f32) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    body.push(META_INDEX_HEALTH);
    codec::write_i32(body, META_TYPE_FLOAT);
    binary::write_f32be(body, health);
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

// Java 26.3 mob metadata update for on_fire (entity flags index 0) and Creeper ignited (index 18).
fn encode_mob_metadata(out: u8[>..]&, m: mob::MobEntity&) {
    var body: u8[>..] = [];
    codec::write_i32(body, m.entity_id);
    var flags: u8 = 0;
    if m.fire_ticks > 0 { flags = flags | ENTITY_FLAG_ON_FIRE; }
    body.push(META_INDEX_FLAGS);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(flags);
    if m.species == mob::MOB_CREEPER {
        const META_INDEX_CREEPER_IGNITED: u8  = 18;
        const META_TYPE_BOOL:             i32 = 8;
        body.push(META_INDEX_CREEPER_IGNITED);
        codec::write_i32(body, META_TYPE_BOOL);
        body.push(if m.fuse_progress > 0 { 1 } else { 0 });
    }
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

// Encode Java 26.3 AbstractHorse Entity Metadata (DATA_ID_FLAGS index 17: 0x02=TAME, 0x04=SADDLE)
// plus EquipmentSlot.SADDLE (slot 7) when saddled so the client renders and steers the horse.
fn encode_horse_metadata(out: u8[>..]&, m: mob::MobEntity&) {
    var body: u8[>..] = [];
    codec::write_i32(body, m.entity_id);
    var flags: u8 = 0;
    if m.tamed { flags = flags | 0x02; }
    if m.saddled { flags = flags | 0x04; }
    body.push(17); // AbstractHorse DATA_ID_FLAGS
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(flags);
    body.push(0xFF);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
    if m.saddled {
        let saddle_id = item::id_by_name("minecraft:saddle");
        if saddle_id != 0 {
            encode_set_equipment(out, m.entity_id, 7, item::ItemStack { item_id: saddle_id, count: 1 });
        }
    }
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

fn encode_block_event(out: u8[>..]&, x: i32, y: i32, z: i32, action_id: u8, action_param: u8, block_type_id: i32) {
    var body: u8[>..] = [];
    binary::write_u64be(body, codec::pack_pos(x, y, z));
    body.push(action_id);
    body.push(action_param);
    codec::write_i32(body, block_type_id);
    codec::frame_java_packet(out, CB_PLAY_BLOCK_EVENT, body);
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

// LpVec3 uses the scale and rounding of the official 26.3 codec.
const LP_VEC3_MAX: f64 = 17179869183.0;
const LP_VEC3_MIN: f64 = 1.0 / 32766.0;

fn lp_vec3_sanitize(v: f64) -> f64 {
    if v != v { return 0.0; }
    return max(-LP_VEC3_MAX, min(LP_VEC3_MAX, v));
}

fn lp_vec3_quantize(v: f64, scale: f64) -> u64 {
    return floor((v / scale * 0.5 + 0.5) * 32766.0 + 0.5) as u64;
}

fn encode_set_entity_motion(out: u8[>..]&, entity_id: i32, vx: f64, vy: f64, vz: f64) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    let x = lp_vec3_sanitize(vx);
    let y = lp_vec3_sanitize(vy);
    let z = lp_vec3_sanitize(vz);
    let ax = if x < 0.0 { -x } else { x };
    let ay = if y < 0.0 { -y } else { y };
    let az = if z < 0.0 { -z } else { z };
    var mx = ax;
    if ay > mx { mx = ay; }
    if az > mx { mx = az; }
    if mx < LP_VEC3_MIN {
        body.push(0);
    } else {
        let scale = ceil(mx) as i64;
        let sf = scale as f64;
        let qx = lp_vec3_quantize(x, sf);
        let qy = lp_vec3_quantize(y, sf);
        let qz = lp_vec3_quantize(z, sf);
        let low_scale: u64 = if scale <= 3 { scale as u64 } else { 0x04 | ((scale as u64) & 0x03) };
        let packed:    u64 = low_scale | (qx << 3) | (qy << 18) | (qz << 33);
        body.push((packed & 0xFF) as u8);
        body.push(((packed >> 8) & 0xFF) as u8);
        binary::write_u32be(body, ((packed >> 16) & 0xFFFFFFFF) as u32);
        if scale > 3 {
            codec::write_i32(body, (scale >> 2) as! i32);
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

// Clientbound Explode (Java 26.3 Protocol 777 ID 36):
// center (Vec3: 3x f64be), radius (f32be), blockCount (i32be / ByteBufCodecs.INT),
// playerKnockback (Optional<Vec3>), explosionParticle (ParticleOptions),
// explosionSound (Holder<SoundEvent>), blockParticles (WeightedList), playSound (bool).
fn encode_explode(out: u8[>..]&, x: f64, y: f64, z: f64, radius: f32) {
    var body: u8[>..] = [];
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    binary::write_f32be(body, radius);
    binary::write_i32be(body, 0); // blockCount (ByteBufCodecs.INT: 4-byte big-endian int)
    body.push(0); // optional playerKnockback = false
    codec::write_i32(body, 29); // explosion_emitter particle ID (Java 26.3)
    codec::write_i32(body, 0); // direct SoundEvent
    codec::write_string(body, "minecraft:entity.generic.explode");
    body.push(0); // fixedRange = false
    codec::write_i32(body, 0); // blockParticles count = 0
    body.push(1); // playSound = true (ByteBufCodecs.BOOL, Java 26.3)
    codec::frame_java_packet(out, CB_PLAY_EXPLODE, body);
}

// Clientbound SetPassengers (Java 26.3 Protocol 777 ID 109): passenger_id > 0 mounts, <= 0 dismounts.
fn encode_set_passengers(out: u8[>..]&, vehicle_id: i32, passenger_id: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, vehicle_id);
    if passenger_id > 0 {
        codec::write_i32(body, 1);
        codec::write_i32(body, passenger_id);
    } else {
        codec::write_i32(body, 0);
    }
    codec::frame_java_packet(out, CB_PLAY_SET_PASSENGERS, body);
}

// Exact Java 26.3 (Protocol 777) minecraft:entity_type IDs for all boats and rafts.
fn java_boat_entity_type(item_name: const u8[:]) -> i32 {
    if item_name == "minecraft:acacia_boat" { return 0; }
    if item_name == "minecraft:acacia_chest_boat" { return 1; }
    if item_name == "minecraft:bamboo_chest_raft" { return 8; }
    if item_name == "minecraft:bamboo_raft" { return 9; }
    if item_name == "minecraft:birch_boat" { return 12; }
    if item_name == "minecraft:birch_chest_boat" { return 13; }
    if item_name == "minecraft:cherry_boat" { return 23; }
    if item_name == "minecraft:cherry_chest_boat" { return 24; }
    if item_name == "minecraft:dark_oak_boat" { return 34; }
    if item_name == "minecraft:dark_oak_chest_boat" { return 35; }
    if item_name == "minecraft:jungle_boat" { return 75; }
    if item_name == "minecraft:jungle_chest_boat" { return 76; }
    if item_name == "minecraft:mangrove_boat" { return 82; }
    if item_name == "minecraft:mangrove_chest_boat" { return 83; }
    if item_name == "minecraft:oak_boat" { return 90; }
    if item_name == "minecraft:oak_chest_boat" { return 91; }
    if item_name == "minecraft:pale_oak_boat" { return 95; }
    if item_name == "minecraft:pale_oak_chest_boat" { return 96; }
    if item_name == "minecraft:poplar_boat" { return 106; }
    if item_name == "minecraft:poplar_chest_boat" { return 107; }
    if item_name == "minecraft:spruce_boat" { return 128; }
    if item_name == "minecraft:spruce_chest_boat" { return 129; }
    return 90;
}

fn encode_spawn_java_boat(
    out:         u8[>..]&,
    entity_id:   i32,
    entity_type: i32,
    x:           f64,
    y:           f64,
    z:           f64,
    yaw:         f32,
) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    for i in 16 {
        let b = ((entity_id + i as i32 * 29) & 0xFF) as u8;
        body.push(if i == 6 { (b & 0x0F) | 0x40 } else if i == 8 { (b & 0x3F) | 0x80 } else { b });
    }
    codec::write_i32(body, entity_type);
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    body.push(0); // lpVec3 zero velocity byte in 26.3
    body.push(0); // pitch
    body.push(deg_to_angle(yaw));
    body.push(deg_to_angle(yaw));
    codec::write_i32(body, 0);
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, body);
}

// Exact Java 26.3 (Protocol 777) minecraft:entity_type IDs for all minecart variants.
fn java_minecart_entity_type(kind: minecart::MinecartKind) -> i32 {
    return match kind {
        Regular => 86,
        Chest => 25,
        Furnace => 57,
        Tnt => 137,
        Hopper => 66,
    };
}

// Spawn a minecart entity (Java 26.3 AddEntity wire layout).
fn encode_spawn_minecart(out: u8[>..]&, m: minecart::Minecart&) {
    var body: u8[>..] = [];
    codec::write_i32(body, m.id);
    for i in 16 {
        let b = ((m.id + i as i32 * 37) & 0xFF) as u8;
        body.push(if i == 6 { (b & 0x0F) | 0x40 } else if i == 8 { (b & 0x3F) | 0x80 } else { b });
    }
    codec::write_i32(body, java_minecart_entity_type(m.kind));
    binary::write_f64be(body, m.x);
    binary::write_f64be(body, m.y);
    binary::write_f64be(body, m.z);
    body.push(0); // lpVec3 zero velocity byte in 26.3
    body.push(deg_to_angle(m.pitch));
    body.push(deg_to_angle(m.yaw));
    body.push(deg_to_angle(m.yaw)); // head yaw
    codec::write_i32(body, 0); // data
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, body);
}
