// Java Edition 26.3 (Protocol 777) player info, bundle, and entity/vehicle spawn encoders.
namespace java_packets;

import binary;
import gameplay.item;
import entity.player;
import entity.mob;
import entity.vehicle.minecart;
import protocol.codec;
import protocol.java_packets.constants;
import protocol.java_packets.entity_meta;

// Reusable non-aliasing per-packet scratch buffers (cleared before reuse).
var g_jspawn_body: u8[>..] = [];
var g_jspawn_meta: u8[>..] = [];

fn pseudo_uuid_mix64(x: u64) -> u64 {
    var z: u64 = x + 0x9E3779B97F4A7C15;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

// Deterministic v4-variant pseudo-UUID from full 32-bit entity_id and per-kind stride.
fn write_pseudo_uuid(body: u8[>..]&, entity_id: i32, stride: i32) {
    let eid: u64 = (entity_id as! u64) & 0xFFFFFFFF;
    let tag: u64 = (stride as! u64) & 0xFFFFFFFF;
    let h1:  u64 = pseudo_uuid_mix64((tag << 32) | eid);
    let h2:  u64 = pseudo_uuid_mix64(h1);
    let hi:  u64 = (h1 & 0xFFFFFFFFFFFF0FFF) | 0x0000000000004000;
    let lo:  u64 = (h2 & 0x3FFFFFFFFFFFFFFF) | 0x8000000000000000;
    binary::write_u64be(body, hi);
    binary::write_u64be(body, lo);
}

// Java 26.3 (Protocol 777) ClientboundPlayerInfoUpdatePacket (ID 71 / 0x47).
// Matches Vanilla 26.3 full join action bitmask 0xFF:
// 0x01 AddPlayer | 0x02 InitChat | 0x04 UpdateGameMode | 0x08 UpdateListed |
// 0x10 UpdateLatency | 0x20 UpdateDisplayName | 0x40 UpdateListOrder | 0x80 UpdateHat.
fn encode_player_info_add_with_skin(
    out:     u8[>..]&,
    p:       player::Player&,
    tex_val: const u8[:],
    tex_sig: const u8[:],
) {
    g_jspawn_body.clear();
    g_jspawn_body.push(PLAYER_INFO_ACTION_ALL);
    codec::write_i32(g_jspawn_body, 1); // 1 player entry
    for i in 16 { g_jspawn_body.push(p.uuid[i]); }
    let name_len = if p.username.len > 16 { 16 } else { p.username.len };
    codec::write_string(g_jspawn_body, p.username[0..name_len]);
    if tex_val.len > 0 {
        codec::write_i32(g_jspawn_body, 1); // 1 property ("textures")
        codec::write_string(g_jspawn_body, "textures");
        codec::write_string(g_jspawn_body, tex_val);
        if tex_sig.len > 0 {
            g_jspawn_body.push(1); // isSigned = true
            codec::write_string(g_jspawn_body, tex_sig);
        } else {
            g_jspawn_body.push(0); // isSigned = false
        }
    } else {
        codec::write_i32(g_jspawn_body, 0); // properties count
    }
    g_jspawn_body.push(0);               // 0x02 InitChat: has_signature = false
    codec::write_i32(g_jspawn_body, p.gamemode); // 0x04 UpdateGameMode
    g_jspawn_body.push(1);               // 0x08 UpdateListed: listed = true
    codec::write_i32(g_jspawn_body, 20); // 0x10 UpdateLatency: latency ms
    g_jspawn_body.push(0);               // 0x20 UpdateDisplayName: has_display_name = false
    codec::write_i32(g_jspawn_body, 0);  // 0x40 UpdateListOrder: list_order = 0
    g_jspawn_body.push(1);               // 0x80 UpdateHat: show_hat = true
    codec::frame_java_packet(out, CB_PLAY_PLAYER_INFO_ADD, g_jspawn_body);
}

fn encode_player_info_add_pooled(out: u8[>..]&, pmgr: player::Manager&, pidx: i64) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    if player::has_skin_slot(pmgr, pidx) {
        let sslot = pmgr.players[pidx].skin_slot;
        encode_player_info_add_with_skin(
            out,
            pmgr.players[pidx],
            pmgr.skins[sslot].skin_tex_val,
            pmgr.skins[sslot].skin_tex_sig,
        );
    } else {
        encode_player_info_add_with_skin(out, pmgr.players[pidx], "", "");
    }
}

fn encode_player_info_add(out: u8[>..]&, p: player::Player&) {
    encode_player_info_add_with_skin(out, p, "", "");
}

fn encode_player_info_gamemode(out: u8[>..]&, uuid: const u8[16], gamemode: i32) {
    g_jspawn_body.clear();
    g_jspawn_body.push(PLAYER_INFO_ACTION_GAMEMODE);
    codec::write_i32(g_jspawn_body, 1);
    for i in 16 { g_jspawn_body.push(uuid[i]); }
    codec::write_i32(g_jspawn_body, gamemode);
    codec::frame_java_packet(out, CB_PLAY_PLAYER_INFO_ADD, g_jspawn_body);
}

fn encode_player_info_listed(out: u8[>..]&, uuid: const u8[16], listed: bool) {
    g_jspawn_body.clear();
    g_jspawn_body.push(PLAYER_INFO_ACTION_LISTED);
    codec::write_i32(g_jspawn_body, 1);
    for i in 16 { g_jspawn_body.push(uuid[i]); }
    g_jspawn_body.push(if listed { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_PLAYER_INFO_ADD, g_jspawn_body);
}

fn encode_player_info_latency(out: u8[>..]&, uuid: const u8[16], latency_ms: i32) {
    g_jspawn_body.clear();
    g_jspawn_body.push(PLAYER_INFO_ACTION_LATENCY);
    codec::write_i32(g_jspawn_body, 1);
    for i in 16 { g_jspawn_body.push(uuid[i]); }
    codec::write_i32(g_jspawn_body, latency_ms);
    codec::frame_java_packet(out, CB_PLAY_PLAYER_INFO_ADD, g_jspawn_body);
}

fn encode_player_info_remove(out: u8[>..]&, uuid: const u8[16]) {
    g_jspawn_body.clear();
    codec::write_i32(g_jspawn_body, 1);
    for i in 16 { g_jspawn_body.push(uuid[i]); }
    codec::frame_java_packet(out, CB_PLAY_PLAYER_INFO_REM, g_jspawn_body);
}

fn encode_bundle_delimiter(out: u8[>..]&) {
    codec::frame_java_packet(out, CB_PLAY_BUNDLE_DELIMITER, "");
}

// Spawn a remote player entity (type ID 159 = minecraft:player in Java 26.3 / Protocol 777)
fn encode_spawn_player_entity(out: u8[>..]&, p: player::Player&) {
    g_jspawn_body.clear();
    codec::write_i32(g_jspawn_body, p.entity_id);
    for i in 16 { g_jspawn_body.push(p.uuid[i]); }
    codec::write_i32(g_jspawn_body, ENTITY_TYPE_PLAYER);
    binary::write_f64be(g_jspawn_body, p.x);
    binary::write_f64be(g_jspawn_body, p.y);
    binary::write_f64be(g_jspawn_body, p.z);
    g_jspawn_body.push(0); // lpVec3 zero velocity byte in 26.3
    g_jspawn_body.push(deg_to_angle(p.pitch));
    g_jspawn_body.push(deg_to_angle(p.yaw));
    g_jspawn_body.push(deg_to_angle(p.yaw)); // head yaw
    codec::write_i32(g_jspawn_body, 0); // data
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, g_jspawn_body);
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

// Spawn a non-player mob/entity (exact Java 26.3 AddEntity wire layout).
fn encode_spawn_mob(out: u8[>..]&, m: mob::MobEntity&) {
    g_jspawn_body.clear();
    codec::write_i32(g_jspawn_body, m.entity_id);
    write_pseudo_uuid(g_jspawn_body, m.entity_id, 31);
    let jtype = if m.vanilla_entity_id >= 0 {
        m.vanilla_entity_id
    } else {
        mob::species_to_vanilla_entity_id(m.species)
    };
    codec::write_i32(g_jspawn_body, jtype);
    binary::write_f64be(g_jspawn_body, m.x);
    binary::write_f64be(g_jspawn_body, m.y);
    binary::write_f64be(g_jspawn_body, m.z);
    g_jspawn_body.push(0); // lpVec3 zero velocity byte in 26.3
    g_jspawn_body.push(deg_to_angle(m.head_pitch)); // pitch
    g_jspawn_body.push(deg_to_angle(m.yaw));
    g_jspawn_body.push(deg_to_angle(m.head_yaw)); // head yaw
    codec::write_i32(g_jspawn_body, 0); // data
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, g_jspawn_body);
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
    encode_set_equipment(out, p.entity_id, EQUIP_SLOT_MAIN_HAND, main_hand);
    encode_bundle_delimiter(out);
}

// Spawn a dropped item entity (type 72 = minecraft:item in 26.3) + ItemStack metadata in a bundle.
fn encode_spawn_item_entity(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64, stack: item::ItemStack) {
    encode_bundle_delimiter(out);
    g_jspawn_body.clear();
    codec::write_i32(g_jspawn_body, entity_id);
    write_pseudo_uuid(g_jspawn_body, entity_id, 17);
    codec::write_i32(g_jspawn_body, ENTITY_TYPE_ITEM);
    binary::write_f64be(g_jspawn_body, x);
    binary::write_f64be(g_jspawn_body, y);
    binary::write_f64be(g_jspawn_body, z);
    g_jspawn_body.push(0); // lpVec3 zero velocity
    g_jspawn_body.push(0);
    g_jspawn_body.push(0);
    g_jspawn_body.push(0);
    codec::write_i32(g_jspawn_body, 0);
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, g_jspawn_body);

    // Follow up immediately with Entity Metadata (index 8 = ItemStack, type 7)
    g_jspawn_meta.clear();
    codec::write_i32(g_jspawn_meta, entity_id);
    g_jspawn_meta.push(META_INDEX_ITEM_ENTITY);
    codec::write_i32(g_jspawn_meta, META_TYPE_ITEM_STACK);
    if item::is_empty(stack) {
        codec::write_i32(g_jspawn_meta, 0);
    } else {
        codec::write_i32(g_jspawn_meta, stack.count);
        codec::write_i32(g_jspawn_meta, stack.item_id);
        codec::write_i32(g_jspawn_meta, 0); // components_to_add = 0
        codec::write_i32(g_jspawn_meta, 0); // components_to_remove = 0
    }
    g_jspawn_meta.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jspawn_meta);
    encode_bundle_delimiter(out);
}

// Spawn a falling block entity (type 52 = minecraft:falling_block in Java 26.3, data = Java block state ID).
fn encode_spawn_falling_block(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64, java_block_state: i32) {
    g_jspawn_body.clear();
    codec::write_i32(g_jspawn_body, entity_id);
    write_pseudo_uuid(g_jspawn_body, entity_id, 23);
    codec::write_i32(g_jspawn_body, ENTITY_TYPE_FALLING_BLOCK);
    binary::write_f64be(g_jspawn_body, x);
    binary::write_f64be(g_jspawn_body, y);
    binary::write_f64be(g_jspawn_body, z);
    g_jspawn_body.push(0); // lpVec3 zero velocity
    g_jspawn_body.push(0);
    g_jspawn_body.push(0);
    g_jspawn_body.push(0);
    codec::write_i32(g_jspawn_body, java_block_state);
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, g_jspawn_body);
}

// Update Primed TNT fuse metadata (Java 26.3 PrimedTnt DATA_FUSE_ID = index 8, VarInt).
fn encode_tnt_fuse_meta(out: u8[>..]&, entity_id: i32, fuse_ticks: i32) {
    g_jspawn_meta.clear();
    codec::write_i32(g_jspawn_meta, entity_id);
    g_jspawn_meta.push(META_INDEX_TNT_FUSE);
    codec::write_i32(g_jspawn_meta, META_TYPE_VARINT);
    codec::write_i32(g_jspawn_meta, fuse_ticks);
    g_jspawn_meta.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jspawn_meta);
}

// Spawn a Primed TNT entity (type 136 = minecraft:tnt in Java 26.3) + fuse metadata in a bundle.
fn encode_spawn_tnt(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64, fuse_ticks: i32) {
    encode_bundle_delimiter(out);
    g_jspawn_body.clear();
    codec::write_i32(g_jspawn_body, entity_id);
    write_pseudo_uuid(g_jspawn_body, entity_id, 29);
    codec::write_i32(g_jspawn_body, ENTITY_TYPE_TNT);
    binary::write_f64be(g_jspawn_body, x);
    binary::write_f64be(g_jspawn_body, y);
    binary::write_f64be(g_jspawn_body, z);
    g_jspawn_body.push(0); // lpVec3 zero velocity (followed by SetEntityMotion)
    g_jspawn_body.push(0); // pitch
    g_jspawn_body.push(0); // yaw
    g_jspawn_body.push(0); // head yaw
    codec::write_i32(g_jspawn_body, 0); // data
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, g_jspawn_body);
    encode_tnt_fuse_meta(out, entity_id, fuse_ticks);
    encode_bundle_delimiter(out);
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
    g_jspawn_body.clear();
    codec::write_i32(g_jspawn_body, entity_id);
    write_pseudo_uuid(g_jspawn_body, entity_id, 29);
    codec::write_i32(g_jspawn_body, entity_type);
    binary::write_f64be(g_jspawn_body, x);
    binary::write_f64be(g_jspawn_body, y);
    binary::write_f64be(g_jspawn_body, z);
    g_jspawn_body.push(0); // lpVec3 zero velocity byte in 26.3
    g_jspawn_body.push(0); // pitch
    g_jspawn_body.push(deg_to_angle(yaw));
    g_jspawn_body.push(deg_to_angle(yaw));
    codec::write_i32(g_jspawn_body, 0);
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, g_jspawn_body);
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
    g_jspawn_body.clear();
    codec::write_i32(g_jspawn_body, m.id);
    write_pseudo_uuid(g_jspawn_body, m.id, 37);
    codec::write_i32(g_jspawn_body, java_minecart_entity_type(m.kind));
    binary::write_f64be(g_jspawn_body, m.x);
    binary::write_f64be(g_jspawn_body, m.y);
    binary::write_f64be(g_jspawn_body, m.z);
    g_jspawn_body.push(0); // lpVec3 zero velocity byte in 26.3
    g_jspawn_body.push(deg_to_angle(m.pitch));
    g_jspawn_body.push(deg_to_angle(m.yaw));
    g_jspawn_body.push(deg_to_angle(m.yaw)); // head yaw
    codec::write_i32(g_jspawn_body, 0); // data
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, g_jspawn_body);
}

// Verified Java 26.3 (Protocol 777) `minecraft:entity_type` IDs from `registries.json`
// for server-driven Display and Interaction primitives.
const ENTITY_TYPE_BLOCK_DISPLAY: i32 = 15;  // minecraft:block_display
const ENTITY_TYPE_INTERACTION:   i32 = 70;  // minecraft:interaction
const ENTITY_TYPE_ITEM_DISPLAY:  i32 = 73;  // minecraft:item_display
const ENTITY_TYPE_TEXT_DISPLAY:  i32 = 135; // minecraft:text_display

// Spawn a Java 26.3 Display entity (`ENTITY_TYPE_BLOCK_DISPLAY`, `ENTITY_TYPE_ITEM_DISPLAY`,
// or `ENTITY_TYPE_TEXT_DISPLAY`) using exact `ClientboundAddEntityPacket` layout.
// Non-display entity types are rejected without emitting a packet.
fn encode_spawn_display_entity(
    out:         u8[>..]&,
    entity_id:   i32,
    entity_type: i32,
    x:           f64,
    y:           f64,
    z:           f64,
    yaw:         f32,
    pitch:       f32,
) {
    if entity_type != ENTITY_TYPE_BLOCK_DISPLAY
        && entity_type != ENTITY_TYPE_ITEM_DISPLAY
        && entity_type != ENTITY_TYPE_TEXT_DISPLAY {
        return;
    }
    g_jspawn_body.clear();
    codec::write_i32(g_jspawn_body, entity_id);
    write_pseudo_uuid(g_jspawn_body, entity_id, 41);
    codec::write_i32(g_jspawn_body, entity_type);
    binary::write_f64be(g_jspawn_body, x);
    binary::write_f64be(g_jspawn_body, y);
    binary::write_f64be(g_jspawn_body, z);
    g_jspawn_body.push(0); // lpVec3 zero velocity byte in 26.3
    g_jspawn_body.push(deg_to_angle(pitch));
    g_jspawn_body.push(deg_to_angle(yaw));
    g_jspawn_body.push(deg_to_angle(yaw)); // head yaw
    codec::write_i32(g_jspawn_body, 0);    // data
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, g_jspawn_body);
}

// Spawn a Java 26.3 Interaction entity (`ENTITY_TYPE_INTERACTION` = 70, minecraft:interaction).
fn encode_spawn_interaction_entity(out: u8[>..]&, entity_id: i32, x: f64, y: f64, z: f64) {
    g_jspawn_body.clear();
    codec::write_i32(g_jspawn_body, entity_id);
    write_pseudo_uuid(g_jspawn_body, entity_id, 43);
    codec::write_i32(g_jspawn_body, ENTITY_TYPE_INTERACTION);
    binary::write_f64be(g_jspawn_body, x);
    binary::write_f64be(g_jspawn_body, y);
    binary::write_f64be(g_jspawn_body, z);
    g_jspawn_body.push(0); // lpVec3 zero velocity byte in 26.3
    g_jspawn_body.push(0); // pitch
    g_jspawn_body.push(0); // yaw
    g_jspawn_body.push(0); // head yaw
    codec::write_i32(g_jspawn_body, 0); // data
    codec::frame_java_packet(out, CB_PLAY_SPAWN_ENTITY, g_jspawn_body);
}
