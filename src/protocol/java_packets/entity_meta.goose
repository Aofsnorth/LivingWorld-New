// Java Edition 26.3 (Protocol 777) entity metadata, attributes, equipment, and held-slot encoders.
namespace java_packets;

import binary;
import gameplay.item;
import entity.player;
import entity.mob;
import protocol.codec;
import protocol.java_packets.constants;
import protocol.java_packets.containers;

fn player_metadata_flags(p: player::Player&) -> u8 {
    var flags: u8 = 0;
    if p.on_fire { flags = flags | ENTITY_FLAG_ON_FIRE; }
    if p.sneaking { flags = flags | ENTITY_FLAG_SNEAKING; }
    if p.sprinting { flags = flags | ENTITY_FLAG_SPRINTING; }
    if p.swimming { flags = flags | ENTITY_FLAG_SWIMMING; }
    return flags;
}

// Encode Java 26.3 Player Entity Metadata (flags, pose, health, main_hand=15, skin_parts=16)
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
    body.push(META_TERMINATOR);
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
    body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

fn write_player_attribute(out: u8[>..]&, kind: i32, base: f64, modifier: const u8[:] = "", amount: f64 = 0.0) {
    codec::write_i32(out, kind);
    binary::write_f64be(out, base);
    codec::write_i32(out, if modifier.len > 0 { 1 } else { 0 });
    if modifier.len > 0 {
        codec::write_string(out, modifier);
        binary::write_f64be(out, amount);
        out.push(ATTRIBUTE_MOD_OP_ADD_VALUE);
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
    let speed: f32 = DEFAULT_WALKING_SPEED;
    if pairing { write_player_entity_range(body, creative); }
    write_player_attribute(body, ATTRIBUTE_MOVEMENT_SPEED, speed);
    if !pairing { write_player_entity_range(body, creative); }
    let modifier: const u8[:] = if creative { "minecraft:creative_mode_block_range" } else { "" };
    write_player_attribute(body, ATTRIBUTE_BLOCK_INTERACTION_RANGE, 4.5, modifier, 0.5);
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ATTRIBUTES, body);
}

// Encode Java 26.3 UpdateAttributes (134) on mob spawn with canonical max_health and movement_speed.
fn encode_mob_attributes(out: u8[>..]&, m: mob::MobEntity&) {
    var move_speed = mob::def_by_id(m.species).move_speed;
    if m.species == mob::MOB_VANILLA_GENERIC && m.vanilla_entity_id >= 0 {
        move_speed = mob::vanilla_entity_move_speed(m.vanilla_entity_id);
    }
    var body: u8[>..] = [];
    codec::write_i32(body, m.entity_id);
    codec::write_i32(body, 2);
    write_player_attribute(body, ATTRIBUTE_MAX_HEALTH, m.max_health);
    write_player_attribute(body, ATTRIBUTE_MOVEMENT_SPEED, move_speed);
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ATTRIBUTES, body);
}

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
    body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

// Update a mob's LivingEntity health metadata (index 9, Float) — e.g. 0.0 to trigger client death animation.
fn encode_mob_health_metadata(out: u8[>..]&, entity_id: i32, health: f32) {
    var body: u8[>..] = [];
    codec::write_i32(body, entity_id);
    body.push(META_INDEX_HEALTH);
    codec::write_i32(body, META_TYPE_FLOAT);
    binary::write_f32be(body, health);
    body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

fn is_baby_metadata_species(species: u8) -> bool {
    return species == mob::MOB_COW
        || species == mob::MOB_PIG
        || species == mob::MOB_SHEEP
        || species == mob::MOB_CHICKEN
        || species == mob::MOB_WOLF
        || species == mob::MOB_VILLAGER
        || species == mob::MOB_HORSE
        || species == mob::MOB_BEE
        || species == mob::MOB_ZOMBIE
        || species == mob::MOB_HUSK
        || species == mob::MOB_ZOMBIE_VILLAGER
        || species == mob::MOB_DROWNED
        || species == mob::MOB_PIGLIN
        || species == mob::MOB_ZOMBIFIED_PIGLIN;
}

// Java 26.3 mob metadata update for entity flags (index 0), LivingEntity health (index 9),
// and species-specific metadata (Ageable/Zombie baby, Slime/MagmaCube size, Creeper swell/ignited,
// Sheep sheared, Wolf tamed/sitting).
fn encode_mob_metadata(out: u8[>..]&, m: mob::MobEntity&) {
    var body: u8[>..] = [];
    codec::write_i32(body, m.entity_id);
    var flags: u8 = 0;
    if m.fire_ticks > 0 { flags = flags | ENTITY_FLAG_ON_FIRE; }
    body.push(META_INDEX_FLAGS);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(flags);
    if m.is_living {
        body.push(META_INDEX_HEALTH);
        codec::write_i32(body, META_TYPE_FLOAT);
        binary::write_f32be(body, m.health);
    }
    if m.baby && is_baby_metadata_species(m.species) {
        body.push(META_INDEX_AGEABLE_BABY);
        codec::write_i32(body, META_TYPE_BOOL);
        body.push(1);
    }
    if m.species == mob::MOB_SLIME || m.species == mob::MOB_MAGMA_CUBE {
        body.push(META_INDEX_SLIME_SIZE);
        codec::write_i32(body, META_TYPE_VARINT);
        codec::write_i32(body, m.size);
    }
    if m.species == mob::MOB_CREEPER {
        body.push(META_INDEX_CREEPER_SWELL_DIR);
        codec::write_i32(body, META_TYPE_VARINT);
        codec::write_i32(body, if m.fuse_progress > 0 { 1 } else { -1 });
        body.push(META_INDEX_CREEPER_IGNITED);
        codec::write_i32(body, META_TYPE_BOOL);
        body.push(if m.fuse_progress > 0 { 1 } else { 0 });
    }
    if m.species == mob::MOB_SHEEP && m.sheared {
        body.push(META_INDEX_SHEEP_WOOL);
        codec::write_i32(body, META_TYPE_BYTE);
        body.push(SHEEP_FLAG_SHEARED);
    }
    if m.species == mob::MOB_WOLF {
        var wolf_flags: u8 = 0;
        if m.sitting { wolf_flags = wolf_flags | TAMEABLE_FLAG_SITTING; }
        if m.tamed { wolf_flags = wolf_flags | TAMEABLE_FLAG_TAMED; }
        if wolf_flags != 0 {
            body.push(META_INDEX_TAMEABLE_FLAGS);
            codec::write_i32(body, META_TYPE_BYTE);
            body.push(wolf_flags);
        }
    }
    body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
}

// Encode Java 26.3 AbstractHorse Entity Metadata (DATA_ID_FLAGS index 17: 0x02=TAME, 0x04=SADDLE)
// plus EquipmentSlot.SADDLE (slot 7) when saddled so the client renders and steers the horse.
fn encode_horse_metadata(out: u8[>..]&, m: mob::MobEntity&) {
    var body: u8[>..] = [];
    codec::write_i32(body, m.entity_id);
    var flags: u8 = 0;
    if m.tamed { flags = flags | HORSE_FLAG_TAMED; }
    if m.saddled { flags = flags | HORSE_FLAG_SADDLED; }
    body.push(META_INDEX_HORSE_FLAGS);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(flags);
    body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, body);
    if m.saddled {
        let saddle_id = item::id_by_name("minecraft:saddle");
        if saddle_id != 0 {
            encode_set_equipment(out, m.entity_id, EQUIP_SLOT_SADDLE, item::ItemStack { item_id: saddle_id, count: 1 });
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
