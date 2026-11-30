// Bedrock Edition Protocol 2225 mob spawning, metadata, attributes, effects, and animation codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

fn encode_update_attributes(
    out:        u8[>..]&,
    runtime_id: u64,
    health:     f32,
    max_health: f32,
    food:       i32,
    saturation: f32,
    tick:       u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    codec::write_u32(body, 4); // 4 attributes: health, movement, hunger, saturation

    // 1. minecraft:health
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, max_health);
    binary::write_f32le(body, health);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, max_health);
    binary::write_f32le(body, max_health);
    codec::write_string(body, "minecraft:health");
    codec::write_u32(body, 0);

    // 2. minecraft:movement (0.1 default walking speed)
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 3.4028235e38);
    binary::write_f32le(body, 0.1);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 3.4028235e38);
    binary::write_f32le(body, 0.1);
    codec::write_string(body, "minecraft:movement");
    codec::write_u32(body, 0);

    // 3. minecraft:player.hunger
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 20.0);
    binary::write_f32le(body, food);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 20.0);
    binary::write_f32le(body, 20.0);
    codec::write_string(body, "minecraft:player.hunger");
    codec::write_u32(body, 0);

    // 4. minecraft:player.saturation
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 20.0);
    binary::write_f32le(body, saturation);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 20.0);
    binary::write_f32le(body, 5.0);
    codec::write_string(body, "minecraft:player.saturation");
    codec::write_u32(body, 0);

    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_UPDATE_ATTRIBUTES, body);
}

// Encode Bedrock UpdateAttributes (0x1D) for player XP level and experience bar progress.
fn encode_update_xp_attributes(
    out:        u8[>..]&,
    runtime_id: u64,
    level:      i32,
    progress:   f32,
    tick:       u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    codec::write_u32(body, 2); // 2 attributes: player.level, player.experience

    let lvl_f: f32 = if level > 0 { level } else { 0.0 };
    var prog_f = progress;
    if prog_f < 0.0 { prog_f = 0.0; }
    else if prog_f > 1.0 { prog_f = 1.0; }

    // 1. minecraft:player.level
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 24791.0);
    binary::write_f32le(body, lvl_f);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 24791.0);
    binary::write_f32le(body, 0.0);
    codec::write_string(body, "minecraft:player.level");
    codec::write_u32(body, 0);

    // 2. minecraft:player.experience
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 1.0);
    binary::write_f32le(body, prog_f);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 1.0);
    binary::write_f32le(body, 0.0);
    codec::write_string(body, "minecraft:player.experience");
    codec::write_u32(body, 0);

    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_UPDATE_ATTRIBUTES, body);
}

// Write Protocol 2225 mob EntityMetadata (HasCollision without HasGravity, Baby, OnFire,
// Creeper Ignited, plus EntityDataKeyVariant for Slime/MagmaCube size & Drowned trident).
fn write_mob_entity_metadata(
    body:       u8[>..]&,
    actor_type: const u8[:],
    baby:       bool,
    size:       u8,
    on_fire:    bool,
    ignited:    bool,
) {
    let is_slime = actor_type == "minecraft:slime" || actor_type == "minecraft:magma_cube";
    let is_drowned = actor_type == "minecraft:drowned";
    let has_variant = is_slime || is_drowned;
    codec::write_u32(body, if has_variant { 2 } else { 1 });

    // Key 0: Flags (type 7 = Int64)
    // Intentionally omit HasGravity (bit 49) on server-authoritative mobs to prevent local dip/snap.
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one: i64 = 1;
    var flags: i64 = one << ENTITY_FLAG_HAS_COLLISION;
    if on_fire { flags = flags | (one << ENTITY_FLAG_ON_FIRE); }
    if ignited { flags = flags | (one << ENTITY_FLAG_IGNITED); }
    if baby { flags = flags | (one << ENTITY_FLAG_BABY); }
    codec::write_zigzag64(body, flags);

    // Key 2: EntityDataKeyVariant (type 2 = Int32)
    if has_variant {
        var variant: i32 = 1; // Drowned trident mode
        if is_slime {
            variant = if size >= 4 { 3 } else if size >= 1 { (size as i32) - 1 } else { 0 };
        }
        codec::write_u32(body, 2);
        codec::write_u32(body, 2);
        body.push(2);
        codec::write_zigzag32(body, variant);
    }
}

// Write Protocol 2225 mob EntityProperties (pig climate/sound variants, cow climate variant)
// matching LivingWorld Go internal/bedrock/server/mobs.go mobEntityProperties.
fn write_mob_entity_properties(body: u8[>..]&, actor_type: const u8[:], baby: bool) {
    if actor_type == "minecraft:pig" {
        codec::write_u32(body, 2); // 2 int properties
        codec::write_u32(body, 0); // climate_variant
        codec::write_zigzag32(body, 0); // temperate
        codec::write_u32(body, 1); // sound_variant
        codec::write_zigzag32(body, if baby { 0 } else { 1 });
        codec::write_u32(body, 0); // 0 float properties
    } else if actor_type == "minecraft:cow" {
        codec::write_u32(body, 1); // 1 int property
        codec::write_u32(body, 0); // climate_variant
        codec::write_zigzag32(body, 0); // temperate
        codec::write_u32(body, 0); // 0 float properties
    } else {
        codec::write_u32(body, 0); // int properties
        codec::write_u32(body, 0); // float properties
    }
}

// Encode Bedrock AddActor (0x0D) with full mob rotation, metadata (baby/size/fire/ignited), and properties.
fn encode_add_actor_mob(
    out:        u8[>..]&,
    entity_id:  i64,
    actor_type: const u8[:],
    x:          f32,
    y:          f32,
    z:          f32,
    pitch:      f32,
    yaw:        f32,
    head_yaw:   f32,
    baby:       bool,
    size:       u8,
    on_fire:    bool,
    ignited:    bool,
) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, entity_id); // unique ID (Varint64)
    codec::write_i64(body, entity_id);      // runtime ID (Varuint64)
    codec::write_string(body, actor_type);  // e.g. "minecraft:zombie"
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, 0.0);      // vx
    binary::write_f32le(body, 0.0);      // vy
    binary::write_f32le(body, 0.0);      // vz
    binary::write_f32le(body, pitch);    // pitch
    binary::write_f32le(body, yaw);      // yaw
    binary::write_f32le(body, head_yaw); // head yaw
    binary::write_f32le(body, yaw);      // body yaw
    codec::write_u32(body, 0);           // attributes count
    write_mob_entity_metadata(body, actor_type, baby, size, on_fire, ignited);
    write_mob_entity_properties(body, actor_type, baby);
    codec::write_u32(body, 0);           // links count
    body.push(0);                        // PassengerBlockData (Optional = absent, Protocol 2225)
    wrap_game_batch(out, PK_ADD_ACTOR, body);
}

// Encode Bedrock SetActorData (0x27) for mob metadata transitions (on-fire, creeper swell/ignited).
fn encode_set_actor_data_mob(
    out:        u8[>..]&,
    runtime_id: u64,
    actor_type: const u8[:],
    baby:       bool,
    size:       u8,
    on_fire:    bool,
    ignited:    bool,
    tick:       u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    write_mob_entity_metadata(body, actor_type, baby, size, on_fire, ignited);
    codec::write_u32(body, 0); // int properties
    codec::write_u32(body, 0); // float properties
    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_SET_ACTOR_DATA, body);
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
    var body: u8[>..] = [];
    codec::write_zigzag64(body, entity_id);
    codec::write_i64(body, entity_id);
    let actor_type: const u8[:] = if is_chest_boat { "minecraft:chest_boat" } else { "minecraft:boat" };
    codec::write_string(body, actor_type);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, yaw);
    binary::write_f32le(body, yaw);
    binary::write_f32le(body, yaw);
    codec::write_u32(body, 0); // attributes count
    // 2 metadata entries: Key 0 Flags (HasCollision) + Key 2 Variant (wood type)
    codec::write_u32(body, 2);
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one: i64 = 1;
    codec::write_zigzag64(body, one << ENTITY_FLAG_HAS_COLLISION);
    codec::write_u32(body, 2);
    codec::write_u32(body, 2);
    body.push(2);
    codec::write_zigzag32(body, wood_variant);
    codec::write_u32(body, 0); // int properties
    codec::write_u32(body, 0); // float properties
    codec::write_u32(body, 0); // links count
    body.push(0);              // PassengerBlockData absent (Protocol 2225)
    wrap_game_batch(out, PK_ADD_ACTOR, body);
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
    var body: u8[>..] = [];
    codec::write_zigzag64(body, entity_id);
    codec::write_i64(body, entity_id);
    codec::write_string(body, "minecraft:falling_block");
    binary::write_f32le(body, x);
    binary::write_f32le(body, center_y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, 0.0); // vx
    binary::write_f32le(body, 0.0); // vy
    binary::write_f32le(body, 0.0); // vz
    binary::write_f32le(body, 0.0); // pitch
    binary::write_f32le(body, 0.0); // yaw
    binary::write_f32le(body, 0.0); // head yaw
    binary::write_f32le(body, 0.0); // body yaw
    codec::write_u32(body, 0);      // attributes count
    // EntityMetadata: Flags (key 0, omitting HasGravity for clean 20Hz MoveActorDelta interpolation),
    // Variant (key 2 = Bedrock block runtime ID), Width (key 53 = 0.98), Height (key 54 = 0.98).
    codec::write_u32(body, 4);
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one: i64 = 1;
    codec::write_zigzag64(body, one << ENTITY_FLAG_HAS_COLLISION);
    codec::write_u32(body, 2);
    codec::write_u32(body, 2);
    body.push(2);
    codec::write_zigzag32(body, blockconv::canonical_to_bedrock(canonical_state) as! i32);
    codec::write_u32(body, 53);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.98);
    codec::write_u32(body, 54);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.98);
    codec::write_u32(body, 0); // int properties
    codec::write_u32(body, 0); // float properties
    codec::write_u32(body, 0); // links count
    body.push(0);              // PassengerBlockData (Optional = absent, Protocol 2225)
    wrap_game_batch(out, PK_ADD_ACTOR, body);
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
    var body: u8[>..] = [];
    codec::write_zigzag64(body, entity_id);
    codec::write_i64(body, entity_id);
    codec::write_string(body, "minecraft:tnt");
    binary::write_f32le(body, x);
    binary::write_f32le(body, center_y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, 0.0); // vx (server-driven via 20Hz MoveActorDelta)
    binary::write_f32le(body, 0.0); // vy
    binary::write_f32le(body, 0.0); // vz
    binary::write_f32le(body, 0.0); // pitch
    binary::write_f32le(body, 0.0); // yaw
    binary::write_f32le(body, 0.0); // head yaw
    binary::write_f32le(body, 0.0); // body yaw
    codec::write_u32(body, 0);      // attributes count
    // EntityMetadata: Flags (key 0 = HasCollision | Ignited), Width (53 = 0.98),
    // Height (54 = 0.98), FuseTime (55 = fuse_ticks).
    codec::write_u32(body, 4);
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one: i64 = 1;
    codec::write_zigzag64(body, (one << ENTITY_FLAG_HAS_COLLISION) | (one << ENTITY_FLAG_IGNITED));
    codec::write_u32(body, 53);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.98);
    codec::write_u32(body, 54);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.98);
    codec::write_u32(body, 55);
    codec::write_u32(body, 2);
    body.push(2);
    codec::write_zigzag32(body, fuse_ticks);
    codec::write_u32(body, 0); // int properties
    codec::write_u32(body, 0); // float properties
    codec::write_u32(body, 0); // links count
    body.push(0);              // PassengerBlockData (Optional = absent, Protocol 2225)
    wrap_game_batch(out, PK_ADD_ACTOR, body);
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
    var body: u8[>..] = [];
    codec::write_zigzag64(body, entity_id);
    codec::write_i64(body, entity_id);
    codec::write_string(body, actor_type);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, 0.0); // vx
    binary::write_f32le(body, 0.0); // vy
    binary::write_f32le(body, 0.0); // vz
    binary::write_f32le(body, 0.0); // pitch
    binary::write_f32le(body, yaw); // yaw
    binary::write_f32le(body, yaw); // head yaw
    binary::write_f32le(body, yaw); // body yaw
    codec::write_u32(body, 0);      // attributes count
    // 3 metadata entries: Key 0 Flags (HasCollision), Key 53 Width (0.98), Key 54 Height (0.7)
    codec::write_u32(body, 3);
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one: i64 = 1;
    codec::write_zigzag64(body, one << ENTITY_FLAG_HAS_COLLISION);
    codec::write_u32(body, 53);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.98);
    codec::write_u32(body, 54);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.7);
    codec::write_u32(body, 0); // int properties
    codec::write_u32(body, 0); // float properties
    codec::write_u32(body, 0); // links count
    body.push(0);              // PassengerBlockData (Optional = absent, Protocol 2225)
    wrap_game_batch(out, PK_ADD_ACTOR, body);
}

// Encode Bedrock SetActorData (0x27) to keep Primed TNT fuse countdown & flash animation in sync.
fn encode_set_actor_data_tnt(
    out:        u8[>..]&,
    runtime_id: u64,
    fuse_ticks: i32,
    tick:       u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    codec::write_u32(body, 2);
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one: i64 = 1;
    codec::write_zigzag64(body, (one << ENTITY_FLAG_HAS_COLLISION) | (one << ENTITY_FLAG_IGNITED));
    codec::write_u32(body, 55);
    codec::write_u32(body, 2);
    body.push(2);
    codec::write_zigzag32(body, fuse_ticks);
    codec::write_u32(body, 0); // int properties
    codec::write_u32(body, 0); // float properties
    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_SET_ACTOR_DATA, body);
}

// Encode Bedrock ActorEvent (0x1B) — event_type 2 = HURT (v1.26.66 ActorEventPacketPayload).
fn encode_actor_event(out: u8[>..]&, runtime_id: u64, event_type: u8, event_data: i32) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    body.push(event_type);
    codec::write_zigzag32(body, event_data);
    body.push(0); // Optional[FireAtPosition] = absent
    wrap_game_batch(out, PK_ACTOR_EVENT, body);
}

// Protocol 2225 MobEffect (0x1C):
//   EntityRuntimeID(VarUInt64), Operation(u8: 1=Add, 2=Modify, 3=Remove),
//   EffectType(VarInt32), Amplifier(VarInt32), Particles(bool), Duration(VarInt32),
//   Tick(VarUInt64), Ambient(bool).
fn encode_mob_effect(
    out:          u8[>..]&,
    runtime_id:   u64,
    operation:    u8,
    effect_type:  i32,
    amplifier:    i32,
    particles:    bool,
    duration_sec: i32,
    tick:         u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    body.push(operation);
    codec::write_zigzag32(body, effect_type);
    codec::write_zigzag32(body, amplifier);
    body.push(if particles { 1 } else { 0 });
    codec::write_zigzag32(body, duration_sec);
    codec::write_i64(body, tick as! i64);
    body.push(0); // Ambient = false
    wrap_game_batch(out, PK_MOB_EFFECT, body);
}

// Protocol 2225 Animate (0x2C):
//   ActionType(u8), EntityRuntimeID(VarUInt64), Data(f32le), Optional[SwingSource(string)], Hand(u8).
fn encode_animate(out: u8[>..]&, action_type: u8, runtime_id: u64, swing_source: const u8[:]) {
    var body: u8[>..] = [];
    body.push(action_type);
    codec::write_i64(body, runtime_id as! i64);
    binary::write_f32le(body, 0.0);
    if swing_source.len > 0 {
        body.push(1);
        codec::write_string(body, swing_source);
    } else {
        body.push(0);
    }
    body.push(0); // Hand = 0 (Mainhand, Protocol 2225)
    wrap_game_batch(out, PK_ANIMATE, body);
}

// Decode Bedrock Animate (0x2C): returns (action_type, ok).
fn decode_animate_action(payload: const u8[:]) -> u8, bool {
    if payload.len < 2 { return 0, false; }
    return payload[0], true;
}
