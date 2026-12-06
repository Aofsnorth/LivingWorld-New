// Java Edition 26.3 (Protocol 777) entity metadata, attributes, equipment, and held-slot encoders.
namespace java_packets;

import binary;
import gameplay.item;
import entity.player;
import entity.mob;
import protocol.codec;
import protocol.java_packets.constants;
import protocol.java_packets.containers;

// Module-level reusable scratch buffers for zero-allocation entity metadata/equipment packet encoding.
var g_jp_meta_body:  u8[>..] = [];
var g_jp_equip_body: u8[>..] = [];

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
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, p.entity_id);
    var pose: i32 = POSE_STANDING;
    if p.swimming { pose = POSE_SWIMMING; } else if p.sneaking { pose = POSE_CROUCHING; }
    g_jp_meta_body.push(META_INDEX_FLAGS);
    codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
    g_jp_meta_body.push(player_metadata_flags(p));
    g_jp_meta_body.push(META_INDEX_POSE);
    codec::write_i32(g_jp_meta_body, META_TYPE_POSE);
    codec::write_i32(g_jp_meta_body, pose);
    g_jp_meta_body.push(META_INDEX_HEALTH);
    codec::write_i32(g_jp_meta_body, META_TYPE_FLOAT);
    binary::write_f32be(g_jp_meta_body, p.health);
    g_jp_meta_body.push(META_INDEX_MAIN_HAND);
    codec::write_i32(g_jp_meta_body, META_TYPE_HUMANOID_ARM);
    codec::write_i32(g_jp_meta_body, if p.main_hand == 0 { 0 } else { 1 }); // HumanoidArm (0=LEFT, 1=RIGHT)
    g_jp_meta_body.push(META_INDEX_SKIN_PARTS);
    codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
    g_jp_meta_body.push(p.skin_parts);
    g_jp_meta_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_meta_body);
}

// A newly tracked player starts with the client defaults for flags and pose.
fn encode_respawn_player_metadata(out: u8[>..]&, p: player::Player&) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, p.entity_id);
    let flags = player_metadata_flags(p);
    if flags != 0 {
        g_jp_meta_body.push(META_INDEX_FLAGS);
        codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
        g_jp_meta_body.push(flags);
    }
    if p.swimming || p.sneaking {
        g_jp_meta_body.push(META_INDEX_POSE);
        codec::write_i32(g_jp_meta_body, META_TYPE_POSE);
        codec::write_i32(g_jp_meta_body, if p.swimming { POSE_SWIMMING } else { POSE_CROUCHING });
    }
    g_jp_meta_body.push(META_INDEX_HEALTH);
    codec::write_i32(g_jp_meta_body, META_TYPE_FLOAT);
    binary::write_f32be(g_jp_meta_body, p.health);
    if p.main_hand == 0 {
        g_jp_meta_body.push(META_INDEX_MAIN_HAND);
        codec::write_i32(g_jp_meta_body, META_TYPE_HUMANOID_ARM);
        codec::write_i32(g_jp_meta_body, 0);
    }
    g_jp_meta_body.push(META_INDEX_SKIN_PARTS);
    codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
    g_jp_meta_body.push(p.skin_parts);
    g_jp_meta_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_meta_body);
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
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, p.entity_id);
    codec::write_i32(g_jp_meta_body, 3);
    let creative = p.gamemode == 1;
    let speed: f32 = DEFAULT_WALKING_SPEED;
    if pairing { write_player_entity_range(g_jp_meta_body, creative); }
    write_player_attribute(g_jp_meta_body, ATTRIBUTE_MOVEMENT_SPEED, speed);
    if !pairing { write_player_entity_range(g_jp_meta_body, creative); }
    let modifier: const u8[:] = if creative { "minecraft:creative_mode_block_range" } else { "" };
    write_player_attribute(g_jp_meta_body, ATTRIBUTE_BLOCK_INTERACTION_RANGE, 4.5, modifier, 0.5);
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ATTRIBUTES, g_jp_meta_body);
}

fn mob_natural_armor(m: mob::MobEntity&) -> f64 {
    if m.species == mob::MOB_ZOMBIE
        || m.species == mob::MOB_HUSK
        || m.species == mob::MOB_ZOMBIE_VILLAGER
        || m.species == mob::MOB_DROWNED
        || m.species == mob::MOB_ZOMBIFIED_PIGLIN {
        return 2.0;
    }
    if m.species == mob::MOB_MAGMA_CUBE {
        return m.size * 3.0;
    }
    return 0.0;
}

fn mob_flying_speed(species: u8, movement_mode: u8) -> f64 {
    if species == mob::MOB_BEE { return 0.6; }
    if movement_mode == mob::MOVE_FLY || movement_mode == mob::MOVE_HOVER
        || species == mob::MOB_GHAST || species == mob::MOB_PHANTOM || species == mob::MOB_BLAZE {
        return 0.4;
    }
    return 0.0;
}

// Encode Java 26.3 UpdateAttributes (134) on mob spawn with canonical max_health, movement_speed,
// follow_range, and species-applicable attack_damage, armor, knockback_resistance, flying_speed, scale.
fn encode_mob_attributes(out: u8[>..]&, m: mob::MobEntity&) {
    let def = mob::def_by_id(m.species);
    var move_speed = def.move_speed;
    if m.species == mob::MOB_VANILLA_GENERIC && m.vanilla_entity_id >= 0 {
        move_speed = mob::vanilla_entity_move_speed(m.vanilla_entity_id);
    }
    let follow_range = if m.species == mob::MOB_VANILLA_GENERIC { 16.0 } else { def.follow_range };
    let attack_dmg = if m.species == mob::MOB_VANILLA_GENERIC { 0.0 } else { def.attack_dmg };
    let natural_armor = mob_natural_armor(m);
    let kb_resist = if m.species != mob::MOB_VANILLA_GENERIC && (def.no_knockback || m.species == mob::MOB_IRON_GOLEM) { 1.0 } else { 0.0 };
    let fly_speed = if m.species == mob::MOB_VANILLA_GENERIC { 0.0 } else { mob_flying_speed(m.species, def.movement_mode) };
    let has_scale = m.scale > 0.0 && m.scale != 1.0;

    var count: i32 = 3; // max_health, movement_speed, follow_range
    if attack_dmg > 0.0 { count += 1; }
    if natural_armor > 0.0 { count += 1; }
    if kb_resist > 0.0 { count += 1; }
    if fly_speed > 0.0 { count += 1; }
    if has_scale { count += 1; }

    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, m.entity_id);
    codec::write_i32(g_jp_meta_body, count);
    write_player_attribute(g_jp_meta_body, ATTRIBUTE_MAX_HEALTH, m.max_health);
    write_player_attribute(g_jp_meta_body, ATTRIBUTE_MOVEMENT_SPEED, move_speed);
    write_player_attribute(g_jp_meta_body, ATTRIBUTE_FOLLOW_RANGE, follow_range);
    if attack_dmg > 0.0 {
        write_player_attribute(g_jp_meta_body, ATTRIBUTE_ATTACK_DAMAGE, attack_dmg);
    }
    if natural_armor > 0.0 {
        write_player_attribute(g_jp_meta_body, ATTRIBUTE_ARMOR, natural_armor);
    }
    if kb_resist > 0.0 {
        write_player_attribute(g_jp_meta_body, ATTRIBUTE_KNOCKBACK_RESISTANCE, kb_resist);
    }
    if fly_speed > 0.0 {
        write_player_attribute(g_jp_meta_body, ATTRIBUTE_FLYING_SPEED, fly_speed);
    }
    if has_scale {
        write_player_attribute(g_jp_meta_body, ATTRIBUTE_SCALE, m.scale);
    }
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ATTRIBUTES, g_jp_meta_body);
}

// Clientbound SetHeldSlot (Java 26.3 Protocol 777 ID 107): slot (VarInt 0..8).
fn encode_set_held_slot(out: u8[>..]&, slot: i32) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, slot);
    codec::frame_java_packet(out, CB_PLAY_SET_HELD_SLOT, g_jp_meta_body);
}

// Encode Java 26.3 Wolf DATA_ANGER_END_TIME (index 22, VarLong: > gameTime = angry/red eyes, -1 = calm).
fn encode_wolf_anger_metadata(out: u8[>..]&, entity_id: i32, angry: bool) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, entity_id);
    g_jp_meta_body.push(META_INDEX_WOLF_ANGER_END_TIME);
    codec::write_i32(g_jp_meta_body, META_TYPE_VARLONG);
    let end_time: i64 = if angry { 0x3FFFFFFFFFFFFFFF } else { -1 };
    codec::write_i64(g_jp_meta_body, end_time);
    g_jp_meta_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_meta_body);
}

// Update a mob's LivingEntity health metadata (index 9, Float) — e.g. 0.0 to trigger client death animation.
fn encode_mob_health_metadata(out: u8[>..]&, entity_id: i32, health: f32) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, entity_id);
    g_jp_meta_body.push(META_INDEX_HEALTH);
    codec::write_i32(g_jp_meta_body, META_TYPE_FLOAT);
    binary::write_f32be(g_jp_meta_body, health);
    g_jp_meta_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_meta_body);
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

// Java 26.3 Piglin extends AbstractPiglin (index 16 = DATA_IMMUNE_TO_ZOMBIFICATION),
// so Piglin.DATA_BABY_ID is index 17 (unlike AgeableMob/Zombie index 16).
const META_INDEX_PIGLIN_BABY: u8 = 17;

// Java 26.3 mob metadata update for entity flags (index 0), LivingEntity health (index 9),
// and species-specific metadata (Ageable/Zombie/Piglin baby, Slime/MagmaCube size, Creeper swell/ignited,
// Sheep sheared, Wolf tamed/sitting).
fn encode_mob_metadata(out: u8[>..]&, m: mob::MobEntity&) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, m.entity_id);
    var flags: u8 = 0;
    if m.fire_ticks > 0 { flags = flags | ENTITY_FLAG_ON_FIRE; }
    g_jp_meta_body.push(META_INDEX_FLAGS);
    codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
    g_jp_meta_body.push(flags);
    if m.is_living {
        g_jp_meta_body.push(META_INDEX_HEALTH);
        codec::write_i32(g_jp_meta_body, META_TYPE_FLOAT);
        binary::write_f32be(g_jp_meta_body, m.health);
    }
    if m.baby && is_baby_metadata_species(m.species) {
        let baby_idx: u8 = if m.species == mob::MOB_PIGLIN { META_INDEX_PIGLIN_BABY } else { META_INDEX_AGEABLE_BABY };
        g_jp_meta_body.push(baby_idx);
        codec::write_i32(g_jp_meta_body, META_TYPE_BOOL);
        g_jp_meta_body.push(1);
    }
    if m.species == mob::MOB_SLIME || m.species == mob::MOB_MAGMA_CUBE {
        g_jp_meta_body.push(META_INDEX_SLIME_SIZE);
        codec::write_i32(g_jp_meta_body, META_TYPE_VARINT);
        codec::write_i32(g_jp_meta_body, m.size);
    }
    if m.species == mob::MOB_CREEPER {
        g_jp_meta_body.push(META_INDEX_CREEPER_SWELL_DIR);
        codec::write_i32(g_jp_meta_body, META_TYPE_VARINT);
        codec::write_i32(g_jp_meta_body, if m.fuse_progress > 0 { 1 } else { -1 });
        g_jp_meta_body.push(META_INDEX_CREEPER_IGNITED);
        codec::write_i32(g_jp_meta_body, META_TYPE_BOOL);
        g_jp_meta_body.push(if m.fuse_progress > 0 { 1 } else { 0 });
    }
    if m.species == mob::MOB_SHEEP && m.sheared {
        g_jp_meta_body.push(META_INDEX_SHEEP_WOOL);
        codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
        g_jp_meta_body.push(SHEEP_FLAG_SHEARED);
    }
    if m.species == mob::MOB_WOLF {
        var wolf_flags: u8 = 0;
        if m.sitting { wolf_flags = wolf_flags | TAMEABLE_FLAG_SITTING; }
        if m.tamed { wolf_flags = wolf_flags | TAMEABLE_FLAG_TAMED; }
        if wolf_flags != 0 {
            g_jp_meta_body.push(META_INDEX_TAMEABLE_FLAGS);
            codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
            g_jp_meta_body.push(wolf_flags);
        }
    }
    g_jp_meta_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_meta_body);
}

// Encode Java 26.3 AbstractHorse Entity Metadata (DATA_ID_FLAGS index 17: 0x02=TAME, 0x04=SADDLE)
// plus EquipmentSlot.SADDLE (slot 7) when saddled so the client renders and steers the horse.
fn encode_horse_metadata(out: u8[>..]&, m: mob::MobEntity&) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, m.entity_id);
    var flags: u8 = 0;
    if m.tamed { flags = flags | HORSE_FLAG_TAMED; }
    if m.saddled { flags = flags | HORSE_FLAG_SADDLED; }
    g_jp_meta_body.push(META_INDEX_HORSE_FLAGS);
    codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
    g_jp_meta_body.push(flags);
    g_jp_meta_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_meta_body);
    if m.saddled {
        let saddle_id = item::id_by_name("minecraft:saddle");
        if saddle_id != 0 {
            encode_set_equipment(out, m.entity_id, EQUIP_SLOT_SADDLE, item::ItemStack { item_id: saddle_id, count: 1 });
        }
    }
}

fn encode_set_equipment(out: u8[>..]&, entity_id: i32, equip_slot: u8, stack: item::ItemStack) {
    g_jp_equip_body.clear();
    codec::write_i32(g_jp_equip_body, entity_id);
    g_jp_equip_body.push(equip_slot & 0x7F); // single entry (bit 7 = 0)
    write_slot_stack(g_jp_equip_body, stack);
    codec::frame_java_packet(out, CB_PLAY_SET_EQUIPMENT, g_jp_equip_body);
}

fn default_mob_main_hand_item(species: u8) -> u16 {
    if species == mob::MOB_SKELETON || species == mob::MOB_STRAY || species == mob::MOB_BOGGED {
        return item::id_by_name("minecraft:bow");
    }
    if species == mob::MOB_WITHER_SKELETON {
        return item::id_by_name("minecraft:stone_sword");
    }
    if species == mob::MOB_PIGLIN || species == mob::MOB_ZOMBIFIED_PIGLIN {
        return item::id_by_name("minecraft:golden_sword");
    }
    return 0;
}

// Encode Java 26.3 CB_PLAY_SET_EQUIPMENT (104) for all non-empty mob equipment slots (0..5),
// applying canonical species default weapons/helmet when explicit slot IDs are unset.
// Returns true if a packet was emitted, false if the mob has no equipment.
fn encode_mob_equipment(out: u8[>..]&, m: mob::MobEntity&) -> bool {
    var main_id = m.equip_main_hand;
    if main_id == 0 { main_id = default_mob_main_hand_item(m.species); }
    var head_id = m.equip_head;
    if head_id == 0 && m.has_helmet { head_id = item::id_by_name("minecraft:iron_helmet"); }

    var slots: u8[6]  = [0, 0, 0, 0, 0, 0];
    var items: u16[6] = [0, 0, 0, 0, 0, 0];
    var n:     i32    = 0;

    if main_id != 0 {
        slots[n] = EQUIP_SLOT_MAIN_HAND;
        items[n] = main_id;
        n += 1;
    }
    if m.equip_off_hand != 0 {
        slots[n] = EQUIP_SLOT_OFF_HAND;
        items[n] = m.equip_off_hand;
        n += 1;
    }
    if m.equip_feet != 0 {
        slots[n] = EQUIP_SLOT_FEET;
        items[n] = m.equip_feet;
        n += 1;
    }
    if m.equip_legs != 0 {
        slots[n] = EQUIP_SLOT_LEGS;
        items[n] = m.equip_legs;
        n += 1;
    }
    if m.equip_chest != 0 {
        slots[n] = EQUIP_SLOT_CHEST;
        items[n] = m.equip_chest;
        n += 1;
    }
    if head_id != 0 {
        slots[n] = EQUIP_SLOT_HEAD;
        items[n] = head_id;
        n += 1;
    }
    if n == 0 { return false; }

    g_jp_equip_body.clear();
    codec::write_i32(g_jp_equip_body, m.entity_id);
    for i in n {
        let cont: u8 = if i + 1 < n { 0x80 } else { 0x00 };
        g_jp_equip_body.push((slots[i] & 0x7F) | cont);
        write_slot_stack(g_jp_equip_body, item::ItemStack { item_id: items[i], count: 1 });
    }
    codec::frame_java_packet(out, CB_PLAY_SET_EQUIPMENT, g_jp_equip_body);
    return true;
}
