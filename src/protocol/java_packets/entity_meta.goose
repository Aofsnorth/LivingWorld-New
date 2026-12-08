// Java Edition 26.3 (Protocol 777) entity metadata, attributes, equipment, and held-slot encoders.
namespace java_packets;

import binary;
import gameplay.combat;
import gameplay.item;
import entity.player;
import entity.mob;
import protocol.codec;
import protocol.nbt;
import protocol.java_packets.constants;
import protocol.java_packets.containers;

// Module-level reusable scratch buffers for zero-allocation entity metadata/equipment packet encoding.
var g_jp_meta_body:  u8[>..] = [];
var g_jp_equip_body: u8[>..] = [];

fn sanitize_nonneg_f32(v: f32) -> f32 {
    if !is_finite(v) || v < 0.0 { return 0.0; }
    return v;
}

fn jpem_sanitize_nonneg_f32_or(v: f32, fallback: f32) -> f32 {
    if !is_finite(v) { return fallback; }
    if v < 0.0 { return 0.0; }
    return v;
}

fn jpem_sanitize_finite_f64(v: f64, fallback: f64) -> f64 {
    if !is_finite(v) { return fallback; }
    return v;
}

fn jpem_clamp_f64(v: f64, lo: f64, hi: f64, fallback: f64) -> f64 {
    if !is_finite(v) { return fallback; }
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn jpem_utf8_trunc_len(s: const u8[:], max_bytes: i64) -> i64 {
    if s.len <= max_bytes { return s.len; }
    var n = max_bytes;
    while n > 0 && (s[n] & 0xC0) == 0x80 {
        n -= 1;
    }
    return n;
}

fn player_metadata_flags(p: player::Player&) -> u8 {
    var flags: u8 = 0;
    if p.on_fire { flags = flags | ENTITY_FLAG_ON_FIRE; }
    if p.sneaking { flags = flags | ENTITY_FLAG_SNEAKING; }
    if p.sprinting { flags = flags | ENTITY_FLAG_SPRINTING; }
    if p.swimming { flags = flags | ENTITY_FLAG_SWIMMING; }
    if player::has_effect(p, player::EFFECT_INVISIBILITY) { flags = flags | ENTITY_FLAG_INVISIBLE; }
    if player::has_effect(p, player::EFFECT_GLOWING) { flags = flags | ENTITY_FLAG_GLOWING; }
    if p.elytra_flying { flags = flags | ENTITY_FLAG_FALL_FLYING; }
    return flags;
}

// Vanilla Java 26.3 Player.getDesiredPose() priority order.
fn player_metadata_pose(p: player::Player&) -> i32 {
    if !p.alive { return POSE_DYING; }
    if p.sleeping { return POSE_SLEEPING; }
    if p.swimming { return POSE_SWIMMING; }
    if p.elytra_flying { return POSE_FALL_FLYING; }
    if p.sneaking && !p.flying { return POSE_CROUCHING; }
    return POSE_STANDING;
}

// Encode Java 26.3 Player Entity Metadata (flags=0, optional air=1, pose=6, optional frozen=7,
// health=9, main_hand=15, skin_parts=16, optional absorption=17).
fn encode_player_metadata(out: u8[>..]&, p: player::Player&) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, p.entity_id);
    g_jp_meta_body.push(META_INDEX_FLAGS);
    codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
    g_jp_meta_body.push(player_metadata_flags(p));
    if p.air_supply != player::MAX_AIR_SUPPLY {
        var air: i32 = p.air_supply;
        if air < player::MIN_AIR_SUPPLY { air = player::MIN_AIR_SUPPLY; }
        else if air > player::MAX_AIR_SUPPLY { air = player::MAX_AIR_SUPPLY; }
        g_jp_meta_body.push(META_INDEX_AIR_SUPPLY);
        codec::write_i32(g_jp_meta_body, META_TYPE_VARINT);
        codec::write_i32(g_jp_meta_body, air);
    }
    g_jp_meta_body.push(META_INDEX_POSE);
    codec::write_i32(g_jp_meta_body, META_TYPE_POSE);
    codec::write_i32(g_jp_meta_body, player_metadata_pose(p));
    if p.frozen_ticks > 0 {
        var frozen = p.frozen_ticks;
        if frozen > player::MAX_FROZEN_TICKS { frozen = player::MAX_FROZEN_TICKS; }
        g_jp_meta_body.push(META_INDEX_TICKS_FROZEN);
        codec::write_i32(g_jp_meta_body, META_TYPE_VARINT);
        codec::write_i32(g_jp_meta_body, frozen);
    }
    g_jp_meta_body.push(META_INDEX_HEALTH);
    codec::write_i32(g_jp_meta_body, META_TYPE_FLOAT);
    binary::write_f32be(g_jp_meta_body, sanitize_nonneg_f32(p.health));
    g_jp_meta_body.push(META_INDEX_MAIN_HAND);
    codec::write_i32(g_jp_meta_body, META_TYPE_HUMANOID_ARM);
    codec::write_i32(g_jp_meta_body, if p.main_hand == player::MAIN_HAND_LEFT { 0 } else { 1 }); // HumanoidArm (0=LEFT, 1=RIGHT)
    g_jp_meta_body.push(META_INDEX_SKIN_PARTS);
    codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
    g_jp_meta_body.push(p.skin_parts & player::SKIN_PARTS_MASK);
    let absorption = sanitize_nonneg_f32(p.absorption);
    if absorption > 0.0 {
        g_jp_meta_body.push(META_INDEX_ABSORPTION);
        codec::write_i32(g_jp_meta_body, META_TYPE_FLOAT);
        binary::write_f32be(g_jp_meta_body, absorption);
    }
    g_jp_meta_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_meta_body);
}

// A newly tracked player starts with the client defaults for flags, pose, air, frozen, and absorption.
fn encode_respawn_player_metadata(out: u8[>..]&, p: player::Player&) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, p.entity_id);
    let flags = player_metadata_flags(p);
    if flags != 0 {
        g_jp_meta_body.push(META_INDEX_FLAGS);
        codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
        g_jp_meta_body.push(flags);
    }
    let pose = player_metadata_pose(p);
    if pose != POSE_STANDING {
        g_jp_meta_body.push(META_INDEX_POSE);
        codec::write_i32(g_jp_meta_body, META_TYPE_POSE);
        codec::write_i32(g_jp_meta_body, pose);
    }
    g_jp_meta_body.push(META_INDEX_HEALTH);
    codec::write_i32(g_jp_meta_body, META_TYPE_FLOAT);
    binary::write_f32be(g_jp_meta_body, sanitize_nonneg_f32(p.health));
    if p.main_hand == player::MAIN_HAND_LEFT {
        g_jp_meta_body.push(META_INDEX_MAIN_HAND);
        codec::write_i32(g_jp_meta_body, META_TYPE_HUMANOID_ARM);
        codec::write_i32(g_jp_meta_body, 0);
    }
    g_jp_meta_body.push(META_INDEX_SKIN_PARTS);
    codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
    g_jp_meta_body.push(p.skin_parts & player::SKIN_PARTS_MASK);
    let absorption = sanitize_nonneg_f32(p.absorption);
    if absorption > 0.0 {
        g_jp_meta_body.push(META_INDEX_ABSORPTION);
        codec::write_i32(g_jp_meta_body, META_TYPE_FLOAT);
        binary::write_f32be(g_jp_meta_body, absorption);
    }
    g_jp_meta_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_meta_body);
}

fn write_player_attribute(out: u8[>..]&, kind: i32, base: f64, modifier: const u8[:] = "", amount: f64 = 0.0) {
    codec::write_i32(out, kind);
    binary::write_f64be(out, jpem_sanitize_finite_f64(base, 0.0));
    codec::write_i32(out, if modifier.len > 0 { 1 } else { 0 });
    if modifier.len > 0 {
        codec::write_string(out, modifier);
        binary::write_f64be(out, jpem_sanitize_finite_f64(amount, 0.0));
        out.push(ATTRIBUTE_MOD_OP_ADD_VALUE);
    }
}

fn write_player_entity_range(out: u8[>..]&, creative: bool) {
    let modifier: const u8[:] = if creative { "minecraft:creative_mode_entity_range" } else { "" };
    write_player_attribute(out, ATTRIBUTE_ENTITY_INTERACTION_RANGE, 3.0, modifier, 2.0);
}

fn encode_player_attack_speed_attribute(out: u8[>..]&, entity_id: i32, attack_speed: f64) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, entity_id);
    codec::write_i32(g_jp_meta_body, 1);
    write_player_attribute(g_jp_meta_body, ATTRIBUTE_ATTACK_SPEED, attack_speed);
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ATTRIBUTES, g_jp_meta_body);
}

fn encode_respawn_player_attributes(out: u8[>..]&, p: player::Player&, pairing: bool) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, p.entity_id);
    let bedrock_logic = combat::is_bedrock_mechanics();
    codec::write_i32(g_jp_meta_body, if bedrock_logic { 4 } else { 3 });
    let creative = p.gamemode == 1;
    let speed: f32 = DEFAULT_WALKING_SPEED;
    if pairing { write_player_entity_range(g_jp_meta_body, creative); }
    write_player_attribute(g_jp_meta_body, ATTRIBUTE_MOVEMENT_SPEED, speed);
    if !pairing { write_player_entity_range(g_jp_meta_body, creative); }
    let modifier: const u8[:] = if creative { "minecraft:creative_mode_block_range" } else { "" };
    write_player_attribute(g_jp_meta_body, ATTRIBUTE_BLOCK_INTERACTION_RANGE, 4.5, modifier, 0.5);
    if bedrock_logic {
        write_player_attribute(g_jp_meta_body, ATTRIBUTE_ATTACK_SPEED, 1024.0);
    }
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
        var sz = m.size;
        if sz > 127 { sz = 127; }
        return sz * 3.0;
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
    let max_health = jpem_clamp_f64(m.max_health, 1.0, 1024.0, 20.0);
    move_speed = jpem_clamp_f64(move_speed, 0.0, 1024.0, 0.0);
    let follow_range = jpem_clamp_f64(if m.species == mob::MOB_VANILLA_GENERIC { 16.0 } else { def.follow_range }, 0.0, 2048.0, 16.0);
    let attack_dmg = jpem_clamp_f64(if m.species == mob::MOB_VANILLA_GENERIC { 0.0 } else { def.attack_dmg }, 0.0, 2048.0, 0.0);
    let natural_armor = mob_natural_armor(m);
    let kb_resist = if m.species != mob::MOB_VANILLA_GENERIC && (def.no_knockback || m.species == mob::MOB_IRON_GOLEM) { 1.0 } else { 0.0 };
    let fly_speed = if m.species == mob::MOB_VANILLA_GENERIC { 0.0 } else { mob_flying_speed(m.species, def.movement_mode) };
    let scale = jpem_clamp_f64(m.scale, 0.0625, 16.0, 1.0);
    let has_scale = is_finite(m.scale) && m.scale > 0.0 && scale != 1.0;

    var count: i32 = 3; // max_health, movement_speed, follow_range
    if attack_dmg > 0.0 { count += 1; }
    if natural_armor > 0.0 { count += 1; }
    if kb_resist > 0.0 { count += 1; }
    if fly_speed > 0.0 { count += 1; }
    if has_scale { count += 1; }

    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, m.entity_id);
    codec::write_i32(g_jp_meta_body, count);
    write_player_attribute(g_jp_meta_body, ATTRIBUTE_MAX_HEALTH, max_health);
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
        write_player_attribute(g_jp_meta_body, ATTRIBUTE_SCALE, scale);
    }
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ATTRIBUTES, g_jp_meta_body);
}

// Clientbound SetHeldSlot (Java 26.3 Protocol 777 ID 107): slot (VarInt 0..8).
fn encode_set_held_slot(out: u8[>..]&, slot: i32) {
    var clamped = slot;
    if clamped < 0 { clamped = 0; }
    else if clamped > 8 { clamped = 8; }
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, clamped);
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
    binary::write_f32be(g_jp_meta_body, sanitize_nonneg_f32(health));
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
        binary::write_f32be(g_jp_meta_body, sanitize_nonneg_f32(m.health));
    }
    if m.baby && is_baby_metadata_species(m.species) {
        let baby_idx: u8 = if m.species == mob::MOB_PIGLIN { META_INDEX_PIGLIN_BABY } else { META_INDEX_AGEABLE_BABY };
        g_jp_meta_body.push(baby_idx);
        codec::write_i32(g_jp_meta_body, META_TYPE_BOOL);
        g_jp_meta_body.push(1);
    }
    if m.species == mob::MOB_SLIME || m.species == mob::MOB_MAGMA_CUBE {
        var sz = m.size;
        if sz < 1 { sz = 1; } else if sz > 127 { sz = 127; }
        g_jp_meta_body.push(META_INDEX_SLIME_SIZE);
        codec::write_i32(g_jp_meta_body, META_TYPE_VARINT);
        codec::write_i32(g_jp_meta_body, sz);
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

// Encode Java 26.3 AbstractHorse Entity Metadata (DATA_ID_FLAGS index 18: 0x02=TAME)
// plus EquipmentSlot.SADDLE (slot 7) when saddled so the client renders and steers the horse.
fn encode_horse_metadata(out: u8[>..]&, m: mob::MobEntity&) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, m.entity_id);
    var flags: u8 = 0;
    if m.tamed { flags = flags | HORSE_FLAG_TAMED; }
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
    if equip_slot > EQUIP_SLOT_SADDLE { return; }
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

// Verified Java 26.3 (Protocol 777) `EntityDataSerializers` IDs (44 total serializers).
const META_TYPE_COMPONENT:   i32 = 5;  // EntityDataSerializers.COMPONENT (Network NBT)
const META_TYPE_BLOCK_STATE: i32 = 14; // EntityDataSerializers.BLOCK_STATE (VarInt state ID)
const META_TYPE_VECTOR3:     i32 = 39; // EntityDataSerializers.VECTOR3 (3x f32be: x, y, z)
const META_TYPE_QUATERNION:  i32 = 40; // EntityDataSerializers.QUATERNION (4x f32be: x, y, z, w)

// Verified Java 26.3 (Protocol 777) `Display` SynchedEntityData indices (extends Entity 0..7).
const META_INDEX_DISPLAY_INTERP_DELAY:    u8 = 8;  // DATA_TRANSFORMATION_INTERPOLATION_START_DELTA_TICKS_ID (INT)
const META_INDEX_DISPLAY_INTERP_DURATION: u8 = 9;  // DATA_TRANSFORMATION_INTERPOLATION_DURATION_ID (INT)
const META_INDEX_DISPLAY_TELEPORT_DUR:    u8 = 10; // DATA_POS_ROT_INTERPOLATION_DURATION_ID (INT)
const META_INDEX_DISPLAY_TRANSLATION:     u8 = 11; // DATA_TRANSLATION_ID (VECTOR3)
const META_INDEX_DISPLAY_SCALE:           u8 = 12; // DATA_SCALE_ID (VECTOR3)
const META_INDEX_DISPLAY_LEFT_ROT:        u8 = 13; // DATA_LEFT_ROTATION_ID (QUATERNION)
const META_INDEX_DISPLAY_RIGHT_ROT:       u8 = 14; // DATA_RIGHT_ROTATION_ID (QUATERNION)
const META_INDEX_DISPLAY_BILLBOARD:       u8 = 15; // DATA_BILLBOARD_RENDER_CONSTRAINTS_ID (BYTE)
const META_INDEX_DISPLAY_BRIGHTNESS:      u8 = 16; // DATA_BRIGHTNESS_OVERRIDE_ID (INT)
const META_INDEX_DISPLAY_VIEW_RANGE:      u8 = 17; // DATA_VIEW_RANGE_ID (FLOAT)
const META_INDEX_DISPLAY_SHADOW_RADIUS:   u8 = 18; // DATA_SHADOW_RADIUS_ID (FLOAT)
const META_INDEX_DISPLAY_SHADOW_STRENGTH: u8 = 19; // DATA_SHADOW_STRENGTH_ID (FLOAT)
const META_INDEX_DISPLAY_WIDTH:           u8 = 20; // DATA_WIDTH_ID (FLOAT)
const META_INDEX_DISPLAY_HEIGHT:          u8 = 21; // DATA_HEIGHT_ID (FLOAT)
const META_INDEX_DISPLAY_GLOW_COLOR:      u8 = 22; // DATA_GLOW_COLOR_OVERRIDE_ID (INT)

// Verified Java 26.3 `Display$BlockDisplay`, `Display$ItemDisplay`, `Display$TextDisplay` indices.
const META_INDEX_BLOCK_DISPLAY_STATE:      u8 = 23; // DATA_BLOCK_STATE_ID (BLOCK_STATE)
const META_INDEX_ITEM_DISPLAY_STACK:       u8 = 23; // DATA_ITEM_STACK_ID (ITEM_STACK)
const META_INDEX_ITEM_DISPLAY_TRANSFORM:   u8 = 24; // DATA_ITEM_DISPLAY_ID (BYTE)
const META_INDEX_TEXT_DISPLAY_TEXT:        u8 = 23; // DATA_TEXT_ID (COMPONENT)
const META_INDEX_TEXT_DISPLAY_LINE_WIDTH:  u8 = 24; // DATA_LINE_WIDTH_ID (INT)
const META_INDEX_TEXT_DISPLAY_BACKGROUND:  u8 = 25; // DATA_BACKGROUND_COLOR_ID (INT)
const META_INDEX_TEXT_DISPLAY_OPACITY:     u8 = 26; // DATA_TEXT_OPACITY_ID (BYTE)
const META_INDEX_TEXT_DISPLAY_STYLE_FLAGS: u8 = 27; // DATA_STYLE_FLAGS_ID (BYTE)

// Verified Java 26.3 `Interaction` SynchedEntityData indices (extends Entity 0..7).
const META_INDEX_INTERACTION_WIDTH:    u8 = 8;  // DATA_WIDTH_ID (FLOAT)
const META_INDEX_INTERACTION_HEIGHT:   u8 = 9;  // DATA_HEIGHT_ID (FLOAT)
const META_INDEX_INTERACTION_RESPONSE: u8 = 10; // DATA_RESPONSE_ID (BOOLEAN)

// `Display$BillboardConstraints` enum byte IDs (Java 26.3).
const DISPLAY_BILLBOARD_FIXED:      u8 = 0;
const DISPLAY_BILLBOARD_VERTICAL:   u8 = 1;
const DISPLAY_BILLBOARD_HORIZONTAL: u8 = 2;
const DISPLAY_BILLBOARD_CENTER:     u8 = 3;

// `ItemDisplayContext` enum byte IDs (Java 26.3, including ON_SHELF = 9).
const ITEM_DISPLAY_NONE:               u8 = 0;
const ITEM_DISPLAY_THIRD_PERSON_LEFT:  u8 = 1;
const ITEM_DISPLAY_THIRD_PERSON_RIGHT: u8 = 2;
const ITEM_DISPLAY_FIRST_PERSON_LEFT:  u8 = 3;
const ITEM_DISPLAY_FIRST_PERSON_RIGHT: u8 = 4;
const ITEM_DISPLAY_HEAD:               u8 = 5;
const ITEM_DISPLAY_GUI:                u8 = 6;
const ITEM_DISPLAY_GROUND:             u8 = 7;
const ITEM_DISPLAY_FIXED:              u8 = 8;
const ITEM_DISPLAY_ON_SHELF:           u8 = 9;

// `Display$TextDisplay` style flags and vanilla defaults (Java 26.3).
const TEXT_DISPLAY_FLAG_SHADOW:             u8  = 0x01;
const TEXT_DISPLAY_FLAG_SEE_THROUGH:        u8  = 0x02;
const TEXT_DISPLAY_FLAG_DEFAULT_BACKGROUND: u8  = 0x04;
const TEXT_DISPLAY_FLAG_ALIGN_LEFT:         u8  = 0x08;
const TEXT_DISPLAY_FLAG_ALIGN_RIGHT:        u8  = 0x10;
const TEXT_DISPLAY_STYLE_FLAGS_MASK:        u8  = 0x1F;
const TEXT_DISPLAY_DEFAULT_LINE_WIDTH:      i32 = 200;
const TEXT_DISPLAY_DEFAULT_BACKGROUND:      i32 = 0x40000000;
const TEXT_DISPLAY_DEFAULT_OPACITY:         u8  = 0xFF;

// Shared transform and interpolation fields for Java 26.3 Display entities (vanilla defaults).
struct DisplayTransform {
    interp_delay:        i32 = 0,
    interp_duration:     i32 = 0,
    teleport_duration:   i32 = 0,
    tx:                  f32 = 0.0,
    ty:                  f32 = 0.0,
    tz:                  f32 = 0.0,
    sx:                  f32 = 1.0,
    sy:                  f32 = 1.0,
    sz:                  f32 = 1.0,
    lx:                  f32 = 0.0,
    ly:                  f32 = 0.0,
    lz:                  f32 = 0.0,
    lw:                  f32 = 1.0,
    rx:                  f32 = 0.0,
    ry:                  f32 = 0.0,
    rz:                  f32 = 0.0,
    rw:                  f32 = 1.0,
    billboard:           u8  = DISPLAY_BILLBOARD_FIXED,
    brightness_override: i32 = -1,
    view_range:          f32 = 1.0,
    shadow_radius:       f32 = 0.0,
    shadow_strength:     f32 = 1.0,
    width:               f32 = 0.0,
    height:              f32 = 0.0,
    glow_color_override: i32 = -1,
}

fn sanitize_finite_f32(v: f32, fallback: f32) -> f32 {
    if !is_finite(v) { return fallback; }
    return v;
}

fn write_display_base_meta(body: u8[>..]&, xform: DisplayTransform) {
    body.push(META_INDEX_DISPLAY_INTERP_DELAY);
    codec::write_i32(body, META_TYPE_VARINT);
    codec::write_i32(body, xform.interp_delay);

    let idur = if xform.interp_duration < 0 { 0 } else { xform.interp_duration };
    body.push(META_INDEX_DISPLAY_INTERP_DURATION);
    codec::write_i32(body, META_TYPE_VARINT);
    codec::write_i32(body, idur);

    var tdur = xform.teleport_duration;
    if tdur < 0 { tdur = 0; }
    else if tdur > 59 { tdur = 59; }
    body.push(META_INDEX_DISPLAY_TELEPORT_DUR);
    codec::write_i32(body, META_TYPE_VARINT);
    codec::write_i32(body, tdur);

    body.push(META_INDEX_DISPLAY_TRANSLATION);
    codec::write_i32(body, META_TYPE_VECTOR3);
    binary::write_f32be(body, sanitize_finite_f32(xform.tx, 0.0));
    binary::write_f32be(body, sanitize_finite_f32(xform.ty, 0.0));
    binary::write_f32be(body, sanitize_finite_f32(xform.tz, 0.0));

    body.push(META_INDEX_DISPLAY_SCALE);
    codec::write_i32(body, META_TYPE_VECTOR3);
    binary::write_f32be(body, sanitize_finite_f32(xform.sx, 1.0));
    binary::write_f32be(body, sanitize_finite_f32(xform.sy, 1.0));
    binary::write_f32be(body, sanitize_finite_f32(xform.sz, 1.0));

    body.push(META_INDEX_DISPLAY_LEFT_ROT);
    codec::write_i32(body, META_TYPE_QUATERNION);
    binary::write_f32be(body, sanitize_finite_f32(xform.lx, 0.0));
    binary::write_f32be(body, sanitize_finite_f32(xform.ly, 0.0));
    binary::write_f32be(body, sanitize_finite_f32(xform.lz, 0.0));
    binary::write_f32be(body, sanitize_finite_f32(xform.lw, 1.0));

    body.push(META_INDEX_DISPLAY_RIGHT_ROT);
    codec::write_i32(body, META_TYPE_QUATERNION);
    binary::write_f32be(body, sanitize_finite_f32(xform.rx, 0.0));
    binary::write_f32be(body, sanitize_finite_f32(xform.ry, 0.0));
    binary::write_f32be(body, sanitize_finite_f32(xform.rz, 0.0));
    binary::write_f32be(body, sanitize_finite_f32(xform.rw, 1.0));

    let bb = if xform.billboard <= DISPLAY_BILLBOARD_CENTER {
        xform.billboard
    } else {
        DISPLAY_BILLBOARD_FIXED
    };
    body.push(META_INDEX_DISPLAY_BILLBOARD);
    codec::write_i32(body, META_TYPE_BYTE);
    body.push(bb);

    if xform.brightness_override != -1 {
        body.push(META_INDEX_DISPLAY_BRIGHTNESS);
        codec::write_i32(body, META_TYPE_VARINT);
        codec::write_i32(body, xform.brightness_override);
    }
    let vr = jpem_sanitize_nonneg_f32_or(xform.view_range, 1.0);
    if vr != 1.0 {
        body.push(META_INDEX_DISPLAY_VIEW_RANGE);
        codec::write_i32(body, META_TYPE_FLOAT);
        binary::write_f32be(body, vr);
    }
    let sr = sanitize_nonneg_f32(xform.shadow_radius);
    if sr > 0.0 {
        body.push(META_INDEX_DISPLAY_SHADOW_RADIUS);
        codec::write_i32(body, META_TYPE_FLOAT);
        binary::write_f32be(body, sr);
    }
    let ss = jpem_sanitize_nonneg_f32_or(xform.shadow_strength, 1.0);
    if ss != 1.0 {
        body.push(META_INDEX_DISPLAY_SHADOW_STRENGTH);
        codec::write_i32(body, META_TYPE_FLOAT);
        binary::write_f32be(body, ss);
    }
    let dw = sanitize_nonneg_f32(xform.width);
    if dw > 0.0 {
        body.push(META_INDEX_DISPLAY_WIDTH);
        codec::write_i32(body, META_TYPE_FLOAT);
        binary::write_f32be(body, dw);
    }
    let dh = sanitize_nonneg_f32(xform.height);
    if dh > 0.0 {
        body.push(META_INDEX_DISPLAY_HEIGHT);
        codec::write_i32(body, META_TYPE_FLOAT);
        binary::write_f32be(body, dh);
    }
    if xform.glow_color_override != -1 {
        body.push(META_INDEX_DISPLAY_GLOW_COLOR);
        codec::write_i32(body, META_TYPE_VARINT);
        codec::write_i32(body, xform.glow_color_override);
    }
}

// Encode Java 26.3 BlockDisplay metadata (base Display 8..22 + index 23 BLOCK_STATE).
fn encode_block_display_meta(
    out:            u8[>..]&,
    entity_id:      i32,
    block_state_id: i32,
    xform:          DisplayTransform,
) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, entity_id);
    write_display_base_meta(g_jp_meta_body, xform);
    g_jp_meta_body.push(META_INDEX_BLOCK_DISPLAY_STATE);
    codec::write_i32(g_jp_meta_body, META_TYPE_BLOCK_STATE);
    codec::write_i32(g_jp_meta_body, if block_state_id < 0 { 0 } else { block_state_id });
    g_jp_meta_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_meta_body);
}

// Encode Java 26.3 ItemDisplay metadata (base Display 8..22 + index 23 ITEM_STACK + index 24 BYTE).
fn encode_item_display_meta(
    out:             u8[>..]&,
    entity_id:       i32,
    stack:           item::ItemStack,
    display_context: u8,
    xform:           DisplayTransform,
) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, entity_id);
    write_display_base_meta(g_jp_meta_body, xform);
    g_jp_meta_body.push(META_INDEX_ITEM_DISPLAY_STACK);
    codec::write_i32(g_jp_meta_body, META_TYPE_ITEM_STACK);
    write_slot_stack(g_jp_meta_body, stack);
    let ctx = if display_context <= ITEM_DISPLAY_ON_SHELF {
        display_context
    } else {
        ITEM_DISPLAY_NONE
    };
    g_jp_meta_body.push(META_INDEX_ITEM_DISPLAY_TRANSFORM);
    codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
    g_jp_meta_body.push(ctx);
    g_jp_meta_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_meta_body);
}

// Encode Java 26.3 TextDisplay metadata (base Display 8..22 + indices 23..27).
// Encodes `text` as a Network NBT TAG_STRING component (0x08 + u16be len + UTF-8 bytes).
fn encode_text_display_meta(
    out:             u8[>..]&,
    entity_id:       i32,
    text:            const u8[:],
    line_width:      i32,
    background_argb: i32,
    text_opacity:    u8,
    style_flags:     u8,
    xform:           DisplayTransform,
) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, entity_id);
    write_display_base_meta(g_jp_meta_body, xform);
    let tlen = jpem_utf8_trunc_len(text, 65535);
    g_jp_meta_body.push(META_INDEX_TEXT_DISPLAY_TEXT);
    codec::write_i32(g_jp_meta_body, META_TYPE_COMPONENT);
    g_jp_meta_body.push(nbt::TAG_STRING);
    binary::write_u16be(g_jp_meta_body, tlen as u16);
    g_jp_meta_body.append(text[0..tlen]);
    g_jp_meta_body.push(META_INDEX_TEXT_DISPLAY_LINE_WIDTH);
    codec::write_i32(g_jp_meta_body, META_TYPE_VARINT);
    codec::write_i32(g_jp_meta_body, if line_width > 0 { line_width } else { TEXT_DISPLAY_DEFAULT_LINE_WIDTH });
    g_jp_meta_body.push(META_INDEX_TEXT_DISPLAY_BACKGROUND);
    codec::write_i32(g_jp_meta_body, META_TYPE_VARINT);
    codec::write_i32(g_jp_meta_body, background_argb);
    g_jp_meta_body.push(META_INDEX_TEXT_DISPLAY_OPACITY);
    codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
    g_jp_meta_body.push(text_opacity);
    g_jp_meta_body.push(META_INDEX_TEXT_DISPLAY_STYLE_FLAGS);
    codec::write_i32(g_jp_meta_body, META_TYPE_BYTE);
    g_jp_meta_body.push(style_flags & TEXT_DISPLAY_STYLE_FLAGS_MASK);
    g_jp_meta_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_meta_body);
}

// Encode Java 26.3 Interaction entity metadata (indices 8=width FLOAT, 9=height FLOAT, 10=response BOOL).
fn encode_interaction_meta(
    out:        u8[>..]&,
    entity_id:  i32,
    width:      f32,
    height:     f32,
    responsive: bool,
) {
    g_jp_meta_body.clear();
    codec::write_i32(g_jp_meta_body, entity_id);
    g_jp_meta_body.push(META_INDEX_INTERACTION_WIDTH);
    codec::write_i32(g_jp_meta_body, META_TYPE_FLOAT);
    binary::write_f32be(g_jp_meta_body, sanitize_nonneg_f32(width));
    g_jp_meta_body.push(META_INDEX_INTERACTION_HEIGHT);
    codec::write_i32(g_jp_meta_body, META_TYPE_FLOAT);
    binary::write_f32be(g_jp_meta_body, sanitize_nonneg_f32(height));
    g_jp_meta_body.push(META_INDEX_INTERACTION_RESPONSE);
    codec::write_i32(g_jp_meta_body, META_TYPE_BOOL);
    g_jp_meta_body.push(if responsive { 1 } else { 0 });
    g_jp_meta_body.push(META_TERMINATOR);
    codec::frame_java_packet(out, CB_PLAY_ENTITY_META, g_jp_meta_body);
}
