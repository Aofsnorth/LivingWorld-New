// Bedrock Edition Protocol 2225 mob spawning, metadata, and SyncActorProperty codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import protocol.bedrock_packets.entities_attributes;

var g_bents_body: u8[>..] = [];

// Write Protocol 2225 mob EntityMetadata (HasCollision without HasGravity, Baby, OnFire,
// Creeper Ignited, Angry, EntityDataKeyScale, plus EntityDataKeyVariant for Slime/MagmaCube size & Drowned trident).
fn write_mob_entity_metadata(
    body:        u8[>..]&,
    actor_type:  const u8[:],
    baby:        bool,
    size:        u8,
    on_fire:     bool,
    ignited:     bool,
    angry:       bool = false,
    has_trident: bool = false,
) {
    let is_slime = actor_type == "minecraft:slime" || actor_type == "minecraft:magma_cube";
    let is_drowned = actor_type == "minecraft:drowned";
    let has_variant = is_slime || is_drowned;
    codec::write_u32(body, if has_variant { 3 } else { 2 });

    // Key 0: Flags (type 7 = Int64)
    // Intentionally omit HasGravity (bit 49) on server-authoritative mobs to prevent local dip/snap.
    codec::write_u32(body, ENTITY_DATA_FLAGS);
    codec::write_u32(body, ENTITY_DATA_TYPE_INT64);
    body.push(ENTITY_DATA_TYPE_INT64 as u8);
    let one: i64 = 1;
    var flags: i64 = one << ENTITY_FLAG_HAS_COLLISION;
    if on_fire { flags = flags | (one << ENTITY_FLAG_ON_FIRE); }
    if ignited { flags = flags | (one << ENTITY_FLAG_IGNITED); }
    if baby { flags = flags | (one << ENTITY_FLAG_BABY); }
    if angry { flags = flags | (one << ENTITY_FLAG_ANGRY); }
    codec::write_zigzag64(body, flags);

    // Key 2: EntityDataKeyVariant (type 2 = Int32)
    if has_variant {
        var variant: i32 = if has_trident { 1 } else { 0 }; // Drowned trident mode (1 only when holding trident)
        if is_slime {
            variant = if size >= 4 { 3 } else if size >= 1 { (size as i32) - 1 } else { 0 };
        }
        codec::write_u32(body, ENTITY_DATA_VARIANT);
        codec::write_u32(body, ENTITY_DATA_TYPE_INT32);
        body.push(ENTITY_DATA_TYPE_INT32 as u8);
        codec::write_zigzag32(body, variant);
    }

    // Key 38: Scale (type 3 = Float32)
    codec::write_u32(body, ENTITY_DATA_SCALE);
    codec::write_u32(body, ENTITY_DATA_TYPE_FLOAT);
    body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(body, if baby { 0.5 } else { 1.0 });
}

fn write_nbt_enum_property_def(body: u8[>..]&, name: const u8[:], values: const u8[:][:]) {
    // TAG_List "enum" of TAG_String
    body.push(NBT_TAG_LIST);
    codec::write_string(body, "enum");
    body.push(NBT_TAG_STRING);
    codec::write_zigzag32(body, values.len as i32);
    for v in values {
        codec::write_string(body, v);
    }
    // TAG_String "name"
    body.push(NBT_TAG_STRING);
    codec::write_string(body, "name");
    codec::write_string(body, name);
    // TAG_Int "type" = 3 (Enum)
    body.push(NBT_TAG_INT);
    codec::write_string(body, "type");
    codec::write_zigzag32(body, 3);
    // TAG_End for property compound
    body.push(NBT_TAG_END);
}

// Encode Bedrock SyncActorPropertyPacket (ID 165 / 0xA5) registering climate_variant + sound_variant
// enum property schemas for an actor type in NetworkLittleEndian NBT.
fn encode_sync_actor_property_climate_sound(
    out:          u8[>..]&,
    actor_type:   const u8[:],
    sound_values: const u8[:][:],
) {
    g_bents_body.clear();
    g_bents_body.push(NBT_TAG_COMPOUND);
    g_bents_body.push(0); // empty root name (VarUInt32 = 0)
    // TAG_List "properties" of TAG_Compound (2 entries)
    g_bents_body.push(NBT_TAG_LIST);
    codec::write_string(g_bents_body, "properties");
    g_bents_body.push(NBT_TAG_COMPOUND);
    codec::write_zigzag32(g_bents_body, 2);
    let climate_values: const u8[:][3] = ["temperate", "warm", "cold"];
    write_nbt_enum_property_def(g_bents_body, "minecraft:climate_variant", climate_values);
    write_nbt_enum_property_def(g_bents_body, "minecraft:sound_variant", sound_values);
    // TAG_String "type"
    g_bents_body.push(NBT_TAG_STRING);
    codec::write_string(g_bents_body, "type");
    codec::write_string(g_bents_body, actor_type);
    g_bents_body.push(NBT_TAG_END);
    wrap_game_batch(out, PK_SYNC_ACTOR_PROPERTY, g_bents_body);
}

fn encode_sync_actor_property_pig(out: u8[>..]&) {
    let sound_values: const u8[:][3] = ["default", "big", "mini"];
    encode_sync_actor_property_climate_sound(out, "minecraft:pig", sound_values);
}

fn encode_sync_actor_property_chicken(out: u8[>..]&) {
    let sound_values: const u8[:][2] = ["default", "picky"];
    encode_sync_actor_property_climate_sound(out, "minecraft:chicken", sound_values);
}

fn encode_sync_actor_property_cow(out: u8[>..]&) {
    let sound_values: const u8[:][2] = ["default", "moody"];
    encode_sync_actor_property_climate_sound(out, "minecraft:cow", sound_values);
}

// Write Protocol 2225 mob EntityProperties (pig/chicken/cow climate+sound variants)
// matching Bedrock 1.26.66 entity definitions.
fn write_mob_entity_properties(body: u8[>..]&, actor_type: const u8[:], baby: bool) {
    let _ = baby;
    if actor_type == "minecraft:pig" || actor_type == "minecraft:chicken" || actor_type == "minecraft:cow" {
        codec::write_u32(body, 2);      // 2 int properties
        codec::write_u32(body, 0);      // minecraft:climate_variant
        codec::write_zigzag32(body, 0); // temperate
        codec::write_u32(body, 1);      // minecraft:sound_variant
        codec::write_zigzag32(body, 0); // default
        codec::write_u32(body, 0);      // 0 float properties
    } else {
        codec::write_u32(body, 0); // int properties
        codec::write_u32(body, 0); // float properties
    }
}

// Encode Bedrock AddActor (0x0D) with full mob rotation, metadata (baby/size/fire/ignited/angry), and properties.
fn encode_add_actor_mob(
    out:         u8[>..]&,
    entity_id:   i64,
    actor_type:  const u8[:],
    x:           f32,
    y:           f32,
    z:           f32,
    pitch:       f32,
    yaw:         f32,
    head_yaw:    f32,
    baby:        bool,
    size:        u8,
    on_fire:     bool,
    ignited:     bool,
    angry:       bool = false,
    has_trident: bool = false,
) {
    g_bents_body.clear();
    codec::write_zigzag64(g_bents_body, entity_id); // unique ID (Varint64)
    codec::write_i64(g_bents_body, entity_id);      // runtime ID (Varuint64)
    codec::write_string(g_bents_body, actor_type);  // e.g. "minecraft:zombie"
    binary::write_f32le(g_bents_body, x);
    binary::write_f32le(g_bents_body, y);
    binary::write_f32le(g_bents_body, z);
    binary::write_f32le(g_bents_body, 0.0);      // vx
    binary::write_f32le(g_bents_body, 0.0);      // vy
    binary::write_f32le(g_bents_body, 0.0);      // vz
    binary::write_f32le(g_bents_body, pitch);    // pitch
    binary::write_f32le(g_bents_body, yaw);      // yaw
    binary::write_f32le(g_bents_body, head_yaw); // head yaw
    binary::write_f32le(g_bents_body, yaw);      // body yaw
    codec::write_u32(g_bents_body, 0);           // attributes count
    write_mob_entity_metadata(g_bents_body, actor_type, baby, size, on_fire, ignited, angry, has_trident);
    write_mob_entity_properties(g_bents_body, actor_type, baby);
    codec::write_u32(g_bents_body, 0);           // links count
    g_bents_body.push(0);                        // PassengerBlockData (Optional = absent, Protocol 2225)
    wrap_game_batch(out, PK_ADD_ACTOR, g_bents_body);
}

// Encode Bedrock SetActorData (0x27) for mob metadata transitions (on-fire, creeper swell/ignited, angry).
fn encode_set_actor_data_mob(
    out:         u8[>..]&,
    runtime_id:  u64,
    actor_type:  const u8[:],
    baby:        bool,
    size:        u8,
    on_fire:     bool,
    ignited:     bool,
    tick:        u64,
    angry:       bool = false,
    has_trident: bool = false,
) {
    g_bents_body.clear();
    codec::write_i64(g_bents_body, runtime_id as! i64);
    write_mob_entity_metadata(g_bents_body, actor_type, baby, size, on_fire, ignited, angry, has_trident);
    codec::write_u32(g_bents_body, 0); // int properties
    codec::write_u32(g_bents_body, 0); // float properties
    codec::write_i64(g_bents_body, tick as! i64);
    wrap_game_batch(out, PK_SET_ACTOR_DATA, g_bents_body);
}

// Encode Bedrock AddActor (0x0D) for non-player mobs (64-bit unique + runtime IDs).
fn encode_add_actor(
    out:        u8[>..]&,
    entity_id:  i64,
    actor_type: const u8[:],
    x:          f32,
    y:          f32,
    z:          f32,
    yaw:        f32,
) {
    encode_add_actor_mob(out, entity_id, actor_type, x, y, z, 0.0, yaw, yaw, false, 1, false, false);
}

// Encode Bedrock AddActor (0x0D) for a Boat or Chest Boat entity.
fn encode_add_actor_boat(
    out:           u8[>..]&,
    entity_id:     i64,
    is_chest_boat: bool,
    wood_variant:  i32,
    x:             f32,
    y:             f32,
    z:             f32,
    yaw:           f32,
) {
    g_bents_body.clear();
    codec::write_zigzag64(g_bents_body, entity_id);
    codec::write_i64(g_bents_body, entity_id);
    let actor_type: const u8[:] = if is_chest_boat { "minecraft:chest_boat" } else { "minecraft:boat" };
    codec::write_string(g_bents_body, actor_type);
    binary::write_f32le(g_bents_body, x);
    binary::write_f32le(g_bents_body, y);
    binary::write_f32le(g_bents_body, z);
    binary::write_f32le(g_bents_body, 0.0);
    binary::write_f32le(g_bents_body, 0.0);
    binary::write_f32le(g_bents_body, 0.0);
    binary::write_f32le(g_bents_body, 0.0);
    binary::write_f32le(g_bents_body, yaw);
    binary::write_f32le(g_bents_body, yaw);
    binary::write_f32le(g_bents_body, yaw);
    codec::write_u32(g_bents_body, 0); // attributes count
    // 2 metadata entries: Key 0 Flags (HasCollision) + Key 2 Variant (wood type)
    codec::write_u32(g_bents_body, 2);
    codec::write_u32(g_bents_body, ENTITY_DATA_FLAGS);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_INT64);
    g_bents_body.push(ENTITY_DATA_TYPE_INT64 as u8);
    let one: i64 = 1;
    codec::write_zigzag64(g_bents_body, one << ENTITY_FLAG_HAS_COLLISION);
    codec::write_u32(g_bents_body, ENTITY_DATA_VARIANT);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_INT32);
    g_bents_body.push(ENTITY_DATA_TYPE_INT32 as u8);
    codec::write_zigzag32(g_bents_body, wood_variant);
    codec::write_u32(g_bents_body, 0); // int properties
    codec::write_u32(g_bents_body, 0); // float properties
    codec::write_u32(g_bents_body, 0); // links count
    g_bents_body.push(0);              // PassengerBlockData absent (Protocol 2225)
    wrap_game_batch(out, PK_ADD_ACTOR, g_bents_body);
}

// Encode Bedrock AddActor (0x0D) for a FallingBlock entity (sand, gravel, concrete powder, anvil).
// EntityDataKeyVariant (key 2) carries the exact Bedrock 26.66 block runtime ID.
fn encode_add_actor_falling_block(
    out:             u8[>..]&,
    entity_id:       i64,
    canonical_state: u16,
    x:               f32,
    center_y:        f32,
    z:               f32,
) {
    g_bents_body.clear();
    codec::write_zigzag64(g_bents_body, entity_id);
    codec::write_i64(g_bents_body, entity_id);
    codec::write_string(g_bents_body, "minecraft:falling_block");
    binary::write_f32le(g_bents_body, x);
    binary::write_f32le(g_bents_body, center_y);
    binary::write_f32le(g_bents_body, z);
    binary::write_f32le(g_bents_body, 0.0); // vx
    binary::write_f32le(g_bents_body, 0.0); // vy
    binary::write_f32le(g_bents_body, 0.0); // vz
    binary::write_f32le(g_bents_body, 0.0); // pitch
    binary::write_f32le(g_bents_body, 0.0); // yaw
    binary::write_f32le(g_bents_body, 0.0); // head yaw
    binary::write_f32le(g_bents_body, 0.0); // body yaw
    codec::write_u32(g_bents_body, 0);      // attributes count
    // EntityMetadata: Flags (key 0, omitting HasGravity for clean 20Hz MoveActorDelta interpolation),
    // Variant (key 2 = Bedrock block runtime ID), Width (key 53 = 0.98), Height (key 54 = 0.98).
    codec::write_u32(g_bents_body, 4);
    codec::write_u32(g_bents_body, ENTITY_DATA_FLAGS);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_INT64);
    g_bents_body.push(ENTITY_DATA_TYPE_INT64 as u8);
    let one: i64 = 1;
    codec::write_zigzag64(g_bents_body, one << ENTITY_FLAG_HAS_COLLISION);
    codec::write_u32(g_bents_body, ENTITY_DATA_VARIANT);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_INT32);
    g_bents_body.push(ENTITY_DATA_TYPE_INT32 as u8);
    codec::write_zigzag32(g_bents_body, blockconv::canonical_to_bedrock(canonical_state) as! i32);
    codec::write_u32(g_bents_body, ENTITY_DATA_BB_WIDTH);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_FLOAT);
    g_bents_body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(g_bents_body, 0.98);
    codec::write_u32(g_bents_body, ENTITY_DATA_BB_HEIGHT);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_FLOAT);
    g_bents_body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(g_bents_body, 0.98);
    codec::write_u32(g_bents_body, 0); // int properties
    codec::write_u32(g_bents_body, 0); // float properties
    codec::write_u32(g_bents_body, 0); // links count
    g_bents_body.push(0);              // PassengerBlockData (Optional = absent, Protocol 2225)
    wrap_game_batch(out, PK_ADD_ACTOR, g_bents_body);
}

// Encode Bedrock AddActor (0x0D) for a Primed TNT entity ("minecraft:tnt").
// Sets ENTITY_FLAG_IGNITED (bit 10) + EntityDataKeyFuseTime (key 55) for vanilla white-flash fuse animation.
fn encode_add_actor_tnt(
    out:        u8[>..]&,
    entity_id:  i64,
    x:          f32,
    center_y:   f32,
    z:          f32,
    fuse_ticks: i32,
) {
    g_bents_body.clear();
    codec::write_zigzag64(g_bents_body, entity_id);
    codec::write_i64(g_bents_body, entity_id);
    codec::write_string(g_bents_body, "minecraft:tnt");
    binary::write_f32le(g_bents_body, x);
    binary::write_f32le(g_bents_body, center_y);
    binary::write_f32le(g_bents_body, z);
    binary::write_f32le(g_bents_body, 0.0); // vx (server-driven via 20Hz MoveActorDelta)
    binary::write_f32le(g_bents_body, 0.0); // vy
    binary::write_f32le(g_bents_body, 0.0); // vz
    binary::write_f32le(g_bents_body, 0.0); // pitch
    binary::write_f32le(g_bents_body, 0.0); // yaw
    binary::write_f32le(g_bents_body, 0.0); // head yaw
    binary::write_f32le(g_bents_body, 0.0); // body yaw
    codec::write_u32(g_bents_body, 0);      // attributes count
    // EntityMetadata: Flags (key 0 = HasCollision | Ignited), Width (53 = 0.98),
    // Height (54 = 0.98), FuseTime (55 = fuse_ticks).
    codec::write_u32(g_bents_body, 4);
    codec::write_u32(g_bents_body, ENTITY_DATA_FLAGS);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_INT64);
    g_bents_body.push(ENTITY_DATA_TYPE_INT64 as u8);
    let one: i64 = 1;
    codec::write_zigzag64(g_bents_body, (one << ENTITY_FLAG_HAS_COLLISION) | (one << ENTITY_FLAG_IGNITED));
    codec::write_u32(g_bents_body, ENTITY_DATA_BB_WIDTH);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_FLOAT);
    g_bents_body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(g_bents_body, 0.98);
    codec::write_u32(g_bents_body, ENTITY_DATA_BB_HEIGHT);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_FLOAT);
    g_bents_body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(g_bents_body, 0.98);
    codec::write_u32(g_bents_body, ENTITY_DATA_FUSE_TIME);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_INT32);
    g_bents_body.push(ENTITY_DATA_TYPE_INT32 as u8);
    codec::write_zigzag32(g_bents_body, fuse_ticks);
    codec::write_u32(g_bents_body, 0); // int properties
    codec::write_u32(g_bents_body, 0); // float properties
    codec::write_u32(g_bents_body, 0); // links count
    g_bents_body.push(0);              // PassengerBlockData (Optional = absent, Protocol 2225)
    wrap_game_batch(out, PK_ADD_ACTOR, g_bents_body);
}

// Encode Bedrock AddActor (0x0D) for a Minecart entity ("minecraft:minecart", "minecraft:chest_minecart", etc.).
fn encode_add_actor_minecart(
    out:        u8[>..]&,
    entity_id:  i64,
    actor_type: const u8[:],
    x:          f32,
    y:          f32,
    z:          f32,
    yaw:        f32,
) {
    g_bents_body.clear();
    codec::write_zigzag64(g_bents_body, entity_id);
    codec::write_i64(g_bents_body, entity_id);
    codec::write_string(g_bents_body, actor_type);
    binary::write_f32le(g_bents_body, x);
    binary::write_f32le(g_bents_body, y);
    binary::write_f32le(g_bents_body, z);
    binary::write_f32le(g_bents_body, 0.0); // vx
    binary::write_f32le(g_bents_body, 0.0); // vy
    binary::write_f32le(g_bents_body, 0.0); // vz
    binary::write_f32le(g_bents_body, 0.0); // pitch
    binary::write_f32le(g_bents_body, yaw); // yaw
    binary::write_f32le(g_bents_body, yaw); // head yaw
    binary::write_f32le(g_bents_body, yaw); // body yaw
    codec::write_u32(g_bents_body, 0);      // attributes count
    // 3 metadata entries: Key 0 Flags (HasCollision), Key 53 Width (0.98), Key 54 Height (0.7)
    codec::write_u32(g_bents_body, 3);
    codec::write_u32(g_bents_body, ENTITY_DATA_FLAGS);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_INT64);
    g_bents_body.push(ENTITY_DATA_TYPE_INT64 as u8);
    let one: i64 = 1;
    codec::write_zigzag64(g_bents_body, one << ENTITY_FLAG_HAS_COLLISION);
    codec::write_u32(g_bents_body, ENTITY_DATA_BB_WIDTH);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_FLOAT);
    g_bents_body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(g_bents_body, 0.98);
    codec::write_u32(g_bents_body, ENTITY_DATA_BB_HEIGHT);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_FLOAT);
    g_bents_body.push(ENTITY_DATA_TYPE_FLOAT as u8);
    binary::write_f32le(g_bents_body, 0.7);
    codec::write_u32(g_bents_body, 0); // int properties
    codec::write_u32(g_bents_body, 0); // float properties
    codec::write_u32(g_bents_body, 0); // links count
    g_bents_body.push(0);              // PassengerBlockData (Optional = absent, Protocol 2225)
    wrap_game_batch(out, PK_ADD_ACTOR, g_bents_body);
}

// Encode Bedrock SetActorData (0x27) to keep Primed TNT fuse countdown & flash animation in sync.
fn encode_set_actor_data_tnt(
    out:        u8[>..]&,
    runtime_id: u64,
    fuse_ticks: i32,
    tick:       u64,
) {
    g_bents_body.clear();
    codec::write_i64(g_bents_body, runtime_id as! i64);
    codec::write_u32(g_bents_body, 2);
    codec::write_u32(g_bents_body, ENTITY_DATA_FLAGS);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_INT64);
    g_bents_body.push(ENTITY_DATA_TYPE_INT64 as u8);
    let one: i64 = 1;
    codec::write_zigzag64(g_bents_body, (one << ENTITY_FLAG_HAS_COLLISION) | (one << ENTITY_FLAG_IGNITED));
    codec::write_u32(g_bents_body, ENTITY_DATA_FUSE_TIME);
    codec::write_u32(g_bents_body, ENTITY_DATA_TYPE_INT32);
    g_bents_body.push(ENTITY_DATA_TYPE_INT32 as u8);
    codec::write_zigzag32(g_bents_body, fuse_ticks);
    codec::write_u32(g_bents_body, 0); // int properties
    codec::write_u32(g_bents_body, 0); // float properties
    codec::write_i64(g_bents_body, tick as! i64);
    wrap_game_batch(out, PK_SET_ACTOR_DATA, g_bents_body);
}
