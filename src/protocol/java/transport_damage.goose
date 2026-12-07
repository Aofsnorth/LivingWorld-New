// Java Edition environmental damage, fall/drowning/fire feedback, and fatal death sequence.
namespace java_proto;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.experience;
import command.command;
import entity.player;
import entity.drops;
import entity.sound;
import protocol.java_packets;
import protocol.java_packets.damage_feedback;
import protocol.java.types;
import protocol.java.transport_io;
import protocol.java.transport_queue;
import protocol.java.transport_vitals;

const RANDOM_MANTISSA_MASK:              u64 = 0xFFFFFF;
const RANDOM_MANTISSA_DIVISOR:           f32 = 16777216.0;
const BIG_FALL_DAMAGE_THRESHOLD:         f64 = 4.0;
const STRONG_ATTACK_COOLDOWN_THRESHOLD:  f64 = 0.9;
const PI_F64:                            f64 = 3.141592653589793;
const I32_MIN_F64:                       f64 = -2147483648.0;
const I32_MAX_F64:                       f64 = 2147483647.0;
const STANDING_PARTICLE_HEIGHT:          f32 = 0.9;
const LAVA_BURN_VOLUME:                  f32 = 0.4;
const BLOCK_FALL_SOUND_VOLUME:           f32 = 0.5;
const BLOCK_FALL_SOUND_PITCH:            f32 = 0.75;
const WATER_SPLASH_VOLUME:               f32 = 0.01568;
const FIRE_EXTINGUISH_VOLUME:            f32 = 0.7;
const EFFECT_RELAY_ENTITY_HURT:          u8  = 6;
const EFFECT_HURT_FLAG_FATAL:            i32 = 1;
const EFFECT_HURT_FLAG_BIG_FALL:         i32 = 2;
const EFFECT_HURT_FLAG_SMALL_FALL:       i32 = 4;
const EFFECT_HURT_FLAG_CRIT:             i32 = 8;
const EFFECT_HURT_FLAG_SYNC_BEDROCK_OWN: i32 = 16;

struct PendingDeathItemDrop {
    dim:   i32             = 0,
    x:     f64             = 0.0,
    y:     f64             = 0.0,
    z:     f64             = 0.0,
    stack: item::ItemStack = item::ItemStack {},
}

struct PendingDeathXpDrop {
    dim:    i32 = 0,
    x:      f64 = 0.0,
    y:      f64 = 0.0,
    z:      f64 = 0.0,
    amount: i32 = 0,
}

var g_contact_near:        u8[>..]                   = [];
var g_contact_burn:        u8[>..]                   = [];
var g_pending_death_items: PendingDeathItemDrop[>..] = [];
var g_pending_death_xp:    PendingDeathXpDrop[>..]   = [];

fn jvtd_pos_finite(x: f64, y: f64, z: f64) -> bool {
    return is_finite(x) && is_finite(y) && is_finite(z);
}

fn jvtd_finite_f64(v: f64) -> f64 {
    return if is_finite(v) { v } else { 0.0 };
}

fn jvtd_finite_f32(v: f32) -> f32 {
    return if is_finite(v) { v } else { 0.0 };
}

fn jvtd_floor_i32(v: f64) -> i32 {
    if !is_finite(v) { return 0; }
    return clamp(floor(v), I32_MIN_F64, I32_MAX_F64) as i32;
}

fn jvtd_death_already_sent(s: Server&, entity_id: i32) -> bool {
    if entity_id <= 0 { return true; }
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play && c.entity_id == entity_id {
            return c.death_sent;
        }
    }
    return false;
}

// Centralized vanishing_curse predicate. ItemStack does not yet carry an EnchantSet field
// (see gameplay/item/registry.goose); once it does, check ENCH_VANISHING_CURSE here.
fn item_has_vanishing_curse(stack: item::ItemStack) -> bool {
    if item::is_empty(stack) { return false; }
    return false;
}

// Vanilla keepInventory death drop & XP handling (ICR-VP-PL06-01).
// Idempotent: clears dropped slots and resets xp_state immediately so calling from both
// emit_fatal_player_death and tick_players_phase cannot double-drop on the same death.
fn apply_player_death_drops(p: player::Player&) {
    if command::g_gamerules.keep_inventory { return; }
    let drop_y = p.y + 0.5;
    let can_drop_pos = jvtd_pos_finite(p.x, drop_y, p.z);
    for i in player::INVENTORY_SIZE {
        let st = p.inventory[i];
        if !item::is_empty(st) {
            if can_drop_pos && !item_has_vanishing_curse(st) {
                g_pending_death_items.push(PendingDeathItemDrop {
                    dim:   p.dim,
                    x:     p.x,
                    y:     drop_y,
                    z:     p.z,
                    stack: st,
                });
            }
            p.inventory[i] = item::empty_stack();
        }
    }
    if can_drop_pos && p.gamemode != 3 {
        let xp_drop = experience::death_xp_drop(p.xp_state.level);
        if xp_drop > 0 {
            g_pending_death_xp.push(PendingDeathXpDrop {
                dim:    p.dim,
                x:      p.x,
                y:      drop_y,
                z:      p.z,
                amount: xp_drop,
            });
        }
    }
    p.xp_state = experience::State {};
}

fn drop_conn_transient_items(c: JavaConn&, p: player::Player&) {
    if command::g_gamerules.keep_inventory { return; }
    let drop_y = p.y + 0.5;
    let can_drop_pos = jvtd_pos_finite(p.x, drop_y, p.z);
    if !item::is_empty(c.cursor) {
        if can_drop_pos && !item_has_vanishing_curse(c.cursor) {
            g_pending_death_items.push(PendingDeathItemDrop {
                dim:   p.dim,
                x:     p.x,
                y:     drop_y,
                z:     p.z,
                stack: c.cursor,
            });
        }
        c.cursor = item::empty_stack();
    }
    for i in c.craft_grid.len {
        let st = c.craft_grid[i];
        if !item::is_empty(st) {
            if can_drop_pos && !item_has_vanishing_curse(st) {
                g_pending_death_items.push(PendingDeathItemDrop {
                    dim:   p.dim,
                    x:     p.x,
                    y:     drop_y,
                    z:     p.z,
                    stack: st,
                });
            }
            c.craft_grid[i] = item::empty_stack();
        }
    }
    for i in c.enchant_slots.len {
        let st = c.enchant_slots[i];
        if !item::is_empty(st) {
            if can_drop_pos && !item_has_vanishing_curse(st) {
                g_pending_death_items.push(PendingDeathItemDrop {
                    dim:   p.dim,
                    x:     p.x,
                    y:     drop_y,
                    z:     p.z,
                    stack: st,
                });
            }
            c.enchant_slots[i] = item::empty_stack();
        }
    }
}

fn has_pending_death_drops() -> bool {
    return g_pending_death_items.len > 0 || g_pending_death_xp.len > 0;
}

fn flush_pending_death_drops(drop_store: drops::Store&) {
    if g_pending_death_items.len > 0 {
        for &d in g_pending_death_items {
            let _ = drops::spawn_dim(drop_store, d.dim, d.x, d.y, d.z, d.stack);
        }
        g_pending_death_items.clear();
    }
    if g_pending_death_xp.len > 0 {
        for &xpd in g_pending_death_xp {
            let _ = drops::spawn_xp_split_dim(drop_store, xpd.dim, xpd.amount, xpd.x, xpd.y, xpd.z);
        }
        g_pending_death_xp.clear();
    }
}

// Queue a cross-edition hurt/death visual relay for Bedrock observers without altering Java wire output.
fn queue_java_hurt_relay(s: Server&, p: player::Player&, extra_flags: i32) {
    if s.pending_effects.len >= MAX_PENDING_RELAYS { return; }
    if p.entity_id <= 0 { return; }
    var flags = extra_flags;
    if !p.alive || !is_finite(p.health) || p.health <= 0.0 {
        flags = flags | EFFECT_HURT_FLAG_FATAL;
    }
    s.pending_effects.push(JavaEffectRelay {
        kind:      EFFECT_RELAY_ENTITY_HURT,
        entity_id: p.entity_id,
        x:         jvtd_floor_i32(p.x),
        y:         jvtd_floor_i32(p.y),
        z:         jvtd_floor_i32(p.z),
        data:      flags,
        dim:       p.dim,
    });
}

fn random_unit_f32() -> f32 {
    return (random_seed() & RANDOM_MANTISSA_MASK) / RANDOM_MANTISSA_DIVISOR;
}

fn sync_post_damage_vitals(s: Server&, pmgr: player::Manager&, idx: i64) {
    if s.conns.len == 0 || idx < 0 || idx >= pmgr.players.len { return; }
    let peid = pmgr.players[idx].entity_id;
    if peid <= 0 { return; }
    if pmgr.players[idx].last_damage_absorbed_only {
        // Fully absorbed hit: send absorption metadata (index 17) only; MUST NOT send SetHealth or health metadata (index 9).
        if jvtd_finite_f32(pmgr.players[idx].absorption) != jvtd_finite_f32(pmgr.players[idx].synced_absorption) {
            send_absorption_metadata_by_idx_dim(s, pmgr, idx);
        }
        return;
    }
    let health = jvtd_finite_f32(pmgr.players[idx].health);
    let absorption = jvtd_finite_f32(pmgr.players[idx].absorption);
    let synced_absorption = jvtd_finite_f32(pmgr.players[idx].synced_absorption);
    let food = pmgr.players[idx].hunger_state.food;
    let saturation = jvtd_finite_f32(pmgr.players[idx].hunger_state.saturation);
    if absorption != synced_absorption {
        // Depleting hit: absorption decreased and normal HP also changed.
        let pdim = pmgr.players[idx].dim;
        g_transport_pkt.clear();
        java_packets::encode_health_and_absorption_metadata(g_transport_pkt, peid, health, true, absorption, true);
        send_observers_then_owner_dim(s, pmgr, pdim, peid, g_transport_pkt);
        pmgr.players[idx].synced_absorption = absorption;
        g_transport_pkt.clear();
        java_packets::encode_set_health(g_transport_pkt, health, food, saturation);
        send_owner(s, peid, g_transport_pkt);
    } else {
        g_transport_pkt.clear();
        java_packets::encode_set_health(g_transport_pkt, health, food, saturation);
        send_owner(s, peid, g_transport_pkt);
        // Vanilla entity tracking publishes dirty health on the next tick.
        let p .= pmgr.players[idx];
        queue_player_health_metadata(s, p);
    }
}

// Map all 51 canonical Java 26.3 damage causes (plus aliases) to vanilla death translation keys.
fn death_translate_key_for_cause(cause: const u8[:]) -> const u8[:] {
    if cause == "arrow" { return "death.attack.arrow"; }
    if cause == "bad_respawn_point" { return "death.attack.badRespawnPoint.message"; }
    if cause == "cactus" { return "death.attack.cactus"; }
    if cause == "campfire" || cause == "in_fire" { return "death.attack.inFire"; }
    if cause == "cramming" { return "death.attack.cramming"; }
    if cause == "dragon_breath" { return "death.attack.dragonBreath"; }
    if cause == "drown" { return "death.attack.drown"; }
    if cause == "dry_out" { return "death.attack.dryout"; }
    if cause == "fall" || cause == "ender_pearl" { return "death.fell.accident.generic"; }
    if cause == "explosion" { return "death.attack.explosion"; }
    if cause == "falling_anvil" { return "death.attack.anvil"; }
    if cause == "falling_block" { return "death.attack.fallingBlock"; }
    if cause == "falling_stalactite" { return "death.attack.fallingStalactite"; }
    if cause == "fireball" { return "death.attack.fireball"; }
    if cause == "fireworks" { return "death.attack.fireworks"; }
    if cause == "fly_into_wall" { return "death.attack.flyIntoWall"; }
    if cause == "freeze" { return "death.attack.freeze"; }
    if cause == "generic_kill" { return "death.attack.genericKill"; }
    if cause == "hotFloor" || cause == "hot_floor" { return "death.attack.hotFloor"; }
    if cause == "in_wall" { return "death.attack.inWall"; }
    if cause == "indirect_magic" { return "death.attack.indirectMagic"; }
    if cause == "lava" { return "death.attack.lava"; }
    if cause == "lightning_bolt" { return "death.attack.lightningBolt"; }
    if cause == "mace_smash" { return "death.attack.mace_smash"; }
    if cause == "magic" { return "death.attack.magic"; }
    if cause == "mob_attack" || cause == "mob_attack_no_aggro" || cause == "mob_projectile"
        || cause == "spit" || cause == "wind_charge"
    {
        return "death.attack.mob";
    }
    if cause == "on_fire" || cause == "fire" || cause == "unattributed_fireball" { return "death.attack.onFire"; }
    if cause == "void" || cause == "out_of_world" { return "death.attack.outOfWorld"; }
    if cause == "outside_border" { return "death.attack.outsideBorder"; }
    if cause == "player_attack" { return "death.attack.player"; }
    if cause == "player_explosion" { return "death.attack.explosion.player"; }
    if cause == "sonic_boom" { return "death.attack.sonic_boom"; }
    if cause == "spear" { return "death.attack.spear"; }
    if cause == "stalagmite" { return "death.attack.stalagmite"; }
    if cause == "starve" { return "death.attack.starve"; }
    if cause == "sting" { return "death.attack.sting"; }
    if cause == "sulfur_cube_hot" { return "death.attack.sulfurCubeHot"; }
    if cause == "sweet_berry_bush" { return "death.attack.sweetBerryBush"; }
    if cause == "thorns" { return "death.attack.thorns"; }
    if cause == "thrown" { return "death.attack.thrown"; }
    if cause == "trident" { return "death.attack.trident"; }
    if cause == "wither" { return "death.attack.wither"; }
    if cause == "wither_skull" { return "death.attack.witherSkull"; }
    return "death.attack.generic";
}

// Map all 51 canonical vanilla Java 26.3 damage types (0..50) plus internal cause aliases.
fn damage_type_for_cause(cause: const u8[:]) -> i32 {
    if cause == "arrow" { return 0; }
    if cause == "bad_respawn_point" { return 1; }
    if cause == "cactus" { return java_packets::DAMAGE_TYPE_CACTUS; }
    if cause == "campfire" { return 3; }
    if cause == "cramming" { return 4; }
    if cause == "dragon_breath" { return 5; }
    if cause == "drown" { return java_packets::DAMAGE_TYPE_DROWN; }
    if cause == "dry_out" { return 7; }
    if cause == "ender_pearl" { return 8; }
    if cause == "explosion" { return 9; }
    if cause == "fall" { return java_packets::DAMAGE_TYPE_FALL; }
    if cause == "falling_anvil" { return 11; }
    if cause == "falling_block" { return 12; }
    if cause == "falling_stalactite" { return 13; }
    if cause == "fireball" { return 14; }
    if cause == "fireworks" { return 15; }
    if cause == "fly_into_wall" { return 16; }
    if cause == "freeze" { return 17; }
    if cause == "generic" { return java_packets::DAMAGE_TYPE_GENERIC; }
    if cause == "generic_kill" { return 19; }
    if cause == "hotFloor" || cause == "hot_floor" { return java_packets::DAMAGE_TYPE_HOT_FLOOR; }
    if cause == "in_fire" { return java_packets::DAMAGE_TYPE_IN_FIRE; }
    if cause == "in_wall" { return 22; }
    if cause == "indirect_magic" { return 23; }
    if cause == "lava" { return java_packets::DAMAGE_TYPE_LAVA; }
    if cause == "lightning_bolt" { return 25; }
    if cause == "mace_smash" { return 26; }
    if cause == "magic" { return 27; }
    if cause == "mob_attack" { return 28; }
    if cause == "mob_attack_no_aggro" { return 29; }
    if cause == "mob_projectile" { return 30; }
    if cause == "on_fire" || cause == "fire" { return java_packets::DAMAGE_TYPE_ON_FIRE; }
    if cause == "void" || cause == "out_of_world" { return java_packets::DAMAGE_TYPE_OUT_OF_WORLD; }
    if cause == "outside_border" { return 33; }
    if cause == "player_attack" { return java_packets::DAMAGE_TYPE_PLAYER_ATTACK; }
    if cause == "player_explosion" { return 35; }
    if cause == "sonic_boom" { return 36; }
    if cause == "spear" { return 37; }
    if cause == "spit" { return 38; }
    if cause == "stalagmite" { return 39; }
    if cause == "starve" { return java_packets::DAMAGE_TYPE_STARVE; }
    if cause == "sting" { return 41; }
    if cause == "sulfur_cube_hot" { return 42; }
    if cause == "sweet_berry_bush" { return 43; }
    if cause == "thorns" { return 44; }
    if cause == "thrown" { return 45; }
    if cause == "trident" { return 46; }
    if cause == "unattributed_fireball" { return 47; }
    if cause == "wind_charge" { return 48; }
    if cause == "wither" { return 49; }
    if cause == "wither_skull" { return 50; }
    return java_packets::DAMAGE_TYPE_GENERIC;
}

// Command-driven /damage feedback (Java 26.3 ClientboundDamageEvent + observer sound + vitals/death).
fn sync_player_command_damage(
    s:           Server&,
    pmgr:        player::Manager&,
    target_name: const u8[:],
    dtype:       const u8[:],
    cause_eid:   i32,
    direct_eid:  i32,
) {
    if s.conns.len == 0 { return; }
    let idx = player::find_by_name(pmgr, target_name);
    if idx < 0 || idx >= pmgr.players.len { return; }
    let p .= pmgr.players[idx];
    let pdim = p.dim;
    let peid = p.entity_id;
    if peid <= 0 { return; }
    if !p.alive && jvtd_death_already_sent(s, peid) { return; }
    let damage_id = damage_type_for_cause(dtype);
    g_transport_pkt.clear();
    java_packets::encode_damage_event(g_transport_pkt, peid, damage_id, cause_eid, direct_eid);
    send_observers_then_owner_dim(s, pmgr, pdim, peid, g_transport_pkt);

    if jvtd_pos_finite(p.x, p.y, p.z) {
        let sound_id = if !p.alive {
            java_packets::SOUND_EVENT_PLAYER_DEATH
        } else if dtype == "in_fire"
            || dtype == "on_fire"
            || dtype == "fire"
            || dtype == "lava"
            || dtype == "hot_floor"
            || dtype == "hotFloor"
            || dtype == "campfire"
            || dtype == "sulfur_cube_hot" {
            java_packets::SOUND_EVENT_HURT_ON_FIRE
        } else if dtype == "drown" {
            java_packets::SOUND_EVENT_PLAYER_DROWN
        } else {
            java_packets::SOUND_EVENT_PLAYER_HURT
        };
        g_contact_near.clear();
        java_packets::encode_registered_player_sound(
            g_contact_near, sound_id, p.x, p.y, p.z, 1.0, 1.0, random_seed() as! i64);
        broadcast_play_nearby_dim(s, pmgr, pdim, peid, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_near);
    }
    queue_java_hurt_relay(s, p, EFFECT_HURT_FLAG_SYNC_BEDROCK_OWN);

    if !p.alive {
        emit_fatal_player_death(s, pmgr, idx, dtype);
        return;
    }
    sync_post_damage_vitals(s, pmgr, idx);
    queue_player_motion(
        s,
        peid,
        jvtd_finite_f64(p.motion_x),
        jvtd_finite_f64(p.motion_y),
        jvtd_finite_f64(p.motion_z),
        true,
    );
}

// Verified Java 26.3 fatal death tail sequence:
// [when immediate_respawn=true: owner GameEvent(11, 1.0) so client suppresses DeathScreen before kill] ->
// owner player_combat_kill (translate NBT) -> observer+owner system_chat (translate NBT) ->
// observer+owner entity_event(3) -> mark death_sent & pending_death_health (single T+1 SetHealth(0.0)) ->
// queue T+1 health metadata (0.0) and T+1 set_entity_motion.
fn emit_fatal_player_death(s: Server&, pmgr: player::Manager&, idx: i64, cause: const u8[:]) {
    if idx < 0 || idx >= pmgr.players.len { return; }
    let peid = pmgr.players[idx].entity_id;
    if peid <= 0 || jvtd_death_already_sent(s, peid) { return; }
    let key = death_translate_key_for_cause(cause);
    let pdim = pmgr.players[idx].dim;
    apply_player_death_drops(pmgr.players[idx]);
    if command::g_gamerules.immediate_respawn {
        g_transport_pkt.clear();
        java_packets::encode_immediate_respawn_event(g_transport_pkt, true);
        send_owner(s, peid, g_transport_pkt);
    }
    g_transport_pkt.clear();
    java_packets::encode_player_combat_kill_translate(
        g_transport_pkt, peid, key, pmgr.players[idx].username);
    send_owner(s, peid, g_transport_pkt);

    // Intentionally server-wide (non-spatial): Vanilla ServerPlayer.die() broadcasts death
    // system_chat to all dimensions via PlayerList.broadcastSystemMessage, preserving observer-then-owner order.
    g_transport_pkt.clear();
    java_packets::encode_system_chat_translate(
        g_transport_pkt, key, pmgr.players[idx].username, false);
    send_observers_then_owner(s, peid, g_transport_pkt);
    pmgr.players[idx].pending_death_msg.clear();

    g_transport_pkt.clear();
    java_packets::encode_entity_event(g_transport_pkt, peid, java_packets::ENTITY_EVENT_DEATH);
    send_observers_then_owner_dim(s, pmgr, pdim, peid, g_transport_pkt);

    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play && c.entity_id == peid {
            c.death_sent = true;
            c.pending_death_health = true;
            if !command::g_gamerules.keep_inventory {
                drop_conn_transient_items(c, pmgr.players[idx]);
            }
            break;
        }
    }
    let p .= pmgr.players[idx];
    queue_player_health_metadata(s, p);
    queue_player_motion(
        s,
        peid,
        jvtd_finite_f64(p.motion_x),
        jvtd_finite_f64(p.motion_y),
        jvtd_finite_f64(p.motion_z),
        true,
    );
}

// Physical drowning feedback (both nonlethal and fatal). The victim derives its
// hurt/death sound from DamageEvent; nearby observers need the positional sound.
fn sync_player_drowning(s: Server&, pmgr: player::Manager&, idx: i64) {
    if s.conns.len == 0 || idx < 0 || idx >= pmgr.players.len { return; }
    let p .= pmgr.players[idx];
    let pdim = p.dim;
    let peid = p.entity_id;
    if peid <= 0 { return; }
    if !p.alive && jvtd_death_already_sent(s, peid) { return; }
    g_transport_pkt.clear();
    java_packets::encode_entity_event(g_transport_pkt, peid, java_packets::ENTITY_EVENT_DROWNING_BUBBLES);
    send_observers_then_owner_dim(s, pmgr, pdim, peid, g_transport_pkt);
    g_transport_pkt.clear();
    java_packets::encode_contact_damage_event(g_transport_pkt, peid, java_packets::DAMAGE_TYPE_DROWN);
    send_observers_then_owner_dim(s, pmgr, pdim, peid, g_transport_pkt);
    if jvtd_pos_finite(p.x, p.y, p.z) {
        let sound_id = if !p.alive {
            java_packets::SOUND_EVENT_PLAYER_DEATH
        } else {
            java_packets::SOUND_EVENT_PLAYER_DROWN
        };
        g_transport_pkt.clear();
        java_packets::encode_registered_player_sound(g_transport_pkt, sound_id, p.x, p.y, p.z, 1.0, 1.0, random_seed() as! i64);
        broadcast_play_nearby_dim(s, pmgr, pdim, peid, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_transport_pkt);
    }
    if !p.alive {
        emit_fatal_player_death(s, pmgr, idx, "drown");
        return;
    }
    sync_post_damage_vitals(s, pmgr, idx);
    queue_player_motion(
        s,
        peid,
        jvtd_finite_f64(p.motion_x),
        jvtd_finite_f64(p.motion_y),
        jvtd_finite_f64(p.motion_z),
        true,
    );
}

// Contact damage feedback (both nonlethal and fatal): the victim plays its sound
// from DamageEvent. Nearby observers receive the positional sound as well.
fn sync_player_contact_damage(s: Server&, pmgr: player::Manager&, idx: i64, cause: const u8[:]) {
    if s.conns.len == 0 || idx < 0 || idx >= pmgr.players.len { return; }
    let p .= pmgr.players[idx];
    let pdim = p.dim;
    let peid = p.entity_id;
    if peid <= 0 { return; }
    if !p.alive && jvtd_death_already_sent(s, peid) { return; }
    let lava = cause == "lava";
    let damage_id = damage_type_for_cause(cause);
    let sound_id = if !p.alive {
        java_packets::SOUND_EVENT_PLAYER_DEATH
    } else if cause == "in_fire" || cause == "on_fire" || cause == "fire" || lava || cause == "hotFloor"
        || cause == "hot_floor" || cause == "campfire" || cause == "sulfur_cube_hot"
    {
        java_packets::SOUND_EVENT_HURT_ON_FIRE
    } else {
        java_packets::SOUND_EVENT_PLAYER_HURT
    };
    // Actual oracle cross-recipient enqueue order: observer damage, owner
    // damage, observer hurt/death sound (plus lava burn sound), then death/health.
    g_transport_pkt.clear();
    java_packets::encode_contact_damage_event(g_transport_pkt, peid, damage_id);
    send_observers_then_owner_dim(s, pmgr, pdim, peid, g_transport_pkt);

    if jvtd_pos_finite(p.x, p.y, p.z) {
        g_contact_near.clear();
        // Sound variation is independent of the authoritative simulation RNG.
        java_packets::encode_registered_player_sound(g_contact_near, sound_id, p.x, p.y, p.z, 1.0, 1.0, random_seed() as! i64);
        broadcast_play_nearby_dim(s, pmgr, pdim, peid, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_near);
        if lava {
            // Entity.lavaHurt emits generic burn after accepted damage, to nearby viewers and owner.
            g_contact_burn.clear();
            let pitch: f32 = 2.0 + random_unit_f32() * 0.4;
            java_packets::encode_registered_player_sound(
                g_contact_burn, java_packets::SOUND_EVENT_GENERIC_BURN, p.x, p.y, p.z, LAVA_BURN_VOLUME, pitch, random_seed() as! i64);
            broadcast_play_nearby_dim(s, pmgr, pdim, peid, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_burn);
            send_owner(s, peid, g_contact_burn);
        }
    }
    if !p.alive {
        emit_fatal_player_death(s, pmgr, idx, cause);
        return;
    }
    sync_post_damage_vitals(s, pmgr, idx);
    queue_player_motion(
        s,
        peid,
        jvtd_finite_f64(p.motion_x),
        jvtd_finite_f64(p.motion_y),
        jvtd_finite_f64(p.motion_z),
        true,
    );
}

// Unified Java 26.3 fatal environmental death feedback (void, starve, or fallback causes).
fn sync_player_env_fatal_damage(s: Server&, pmgr: player::Manager&, idx: i64, cause: const u8[:]) {
    if s.conns.len == 0 || idx < 0 || idx >= pmgr.players.len { return; }
    let p .= pmgr.players[idx];
    let pdim = p.dim;
    let peid = p.entity_id;
    if peid <= 0 || jvtd_death_already_sent(s, peid) { return; }
    let damage_id = damage_type_for_cause(cause);
    g_transport_pkt.clear();
    java_packets::encode_contact_damage_event(g_transport_pkt, peid, damage_id);
    send_observers_then_owner_dim(s, pmgr, pdim, peid, g_transport_pkt);

    if jvtd_pos_finite(p.x, p.y, p.z) {
        g_contact_near.clear();
        java_packets::encode_registered_player_sound(
            g_contact_near, java_packets::SOUND_EVENT_PLAYER_DEATH, p.x, p.y, p.z, 1.0, 1.0, random_seed() as! i64);
        broadcast_play_nearby_dim(s, pmgr, pdim, peid, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_near);
        if cause == "lava" {
            g_contact_burn.clear();
            let pitch: f32 = 2.0 + random_unit_f32() * 0.4;
            java_packets::encode_registered_player_sound(
                g_contact_burn, java_packets::SOUND_EVENT_GENERIC_BURN, p.x, p.y, p.z, LAVA_BURN_VOLUME, pitch, random_seed() as! i64);
            broadcast_play_nearby_dim(s, pmgr, pdim, peid, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_burn);
            send_owner(s, peid, g_contact_burn);
        }
    }
    emit_fatal_player_death(s, pmgr, idx, cause);
}

fn registered_block_fall_sound(block_state: u16) -> i32 {
    if block_state == blocks::AIR {
        return java_packets::SOUND_EVENT_BLOCK_STONE_FALL;
    }
    g_transport_str.clear();
    blocks::append_name(block_state, g_transport_str);
    if g_transport_str == "minecraft:dirt"
        || g_transport_str == "minecraft:coarse_dirt"
        || g_transport_str == "minecraft:rooted_dirt"
        || g_transport_str == "minecraft:podzol"
        || g_transport_str == "minecraft:mycelium"
        || g_transport_str == "minecraft:dirt_path"
        || g_transport_str == "minecraft:farmland" {
        return java_packets::SOUND_EVENT_BLOCK_GRASS_FALL;
    }
    return match sound::block_sound_group(g_transport_str) {
        Grass => java_packets::SOUND_EVENT_BLOCK_GRASS_FALL,
        Straw => java_packets::SOUND_EVENT_BLOCK_GRASS_FALL,
        Wood => java_packets::SOUND_EVENT_BLOCK_WOOD_FALL,
        Sand => java_packets::SOUND_EVENT_BLOCK_SAND_FALL,
        Gravel => java_packets::SOUND_EVENT_BLOCK_GRAVEL_FALL,
        _ => java_packets::SOUND_EVENT_BLOCK_STONE_FALL,
    };
}

// Observed Java 26.3 physical fall damage feedback order:
// observer small_fall/big_fall sound -> observer block fall sound ->
// observer+owner damage_event (minecraft:fall) -> observer player.hurt sound ->
// owner SetHealth -> T+1 health metadata and entity motion (observer then owner).
// Owner receives zero fall/hurt sound packets and zero hurt_animation packets.
fn sync_player_fall_damage(s: Server&, pmgr: player::Manager&, idx: i64, fdmg: f64, block_state: u16) {
    if s.conns.len == 0 || idx < 0 || idx >= pmgr.players.len { return; }
    let p .= pmgr.players[idx];
    let pdim = p.dim;
    let peid = p.entity_id;
    if peid <= 0 { return; }
    if !p.alive && jvtd_death_already_sent(s, peid) { return; }
    let is_big_fall = is_finite(fdmg) && fdmg > BIG_FALL_DAMAGE_THRESHOLD;
    let pos_ok = jvtd_pos_finite(p.x, p.y, p.z);
    if pos_ok {
        let fall_snd = if is_big_fall {
            java_packets::SOUND_EVENT_PLAYER_BIG_FALL
        } else {
            java_packets::SOUND_EVENT_PLAYER_SMALL_FALL
        };
        let block_fall_snd = registered_block_fall_sound(block_state);
        g_contact_near.clear();
        java_packets::encode_registered_player_sound(g_contact_near, fall_snd, p.x, p.y, p.z, 1.0, 1.0, random_seed() as! i64);
        java_packets::encode_registered_player_sound(
            g_contact_near, block_fall_snd, p.x, p.y, p.z, BLOCK_FALL_SOUND_VOLUME, BLOCK_FALL_SOUND_PITCH, random_seed() as! i64);
        broadcast_play_nearby_dim(s, pmgr, pdim, peid, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_near);
    }

    g_transport_pkt.clear();
    java_packets::encode_contact_damage_event(g_transport_pkt, peid, java_packets::DAMAGE_TYPE_FALL);
    send_observers_then_owner_dim(s, pmgr, pdim, peid, g_transport_pkt);

    if pos_ok {
        let hurt_snd = if !p.alive {
            java_packets::SOUND_EVENT_PLAYER_DEATH
        } else {
            java_packets::SOUND_EVENT_PLAYER_HURT
        };
        g_contact_near.clear();
        java_packets::encode_registered_player_sound(
            g_contact_near, hurt_snd, p.x, p.y, p.z, 1.0, 1.0, random_seed() as! i64);
        broadcast_play_nearby_dim(s, pmgr, pdim, peid, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_contact_near);
    }
    let fall_flag = if is_big_fall {
        EFFECT_HURT_FLAG_BIG_FALL
    } else {
        EFFECT_HURT_FLAG_SMALL_FALL
    };
    queue_java_hurt_relay(s, p, fall_flag);

    if !p.alive {
        // Observed Java 26.3 fatal fall death tick order:
        // owner player_combat_kill -> observer+owner system_chat (death.fell.accident.generic) ->
        // observer+owner entity_event(3) -> T+1 health metadata + motion -> T+1 owner SetHealth(0.0).
        emit_fatal_player_death(s, pmgr, idx, "fall");
        return;
    }

    sync_post_damage_vitals(s, pmgr, idx);
    queue_player_motion(
        s,
        peid,
        jvtd_finite_f64(p.motion_x),
        jvtd_finite_f64(p.motion_y),
        jvtd_finite_f64(p.motion_z),
        true,
    );
}

// Observed Java 26.3 LivingEntity.tickDeath() at tick 20:
// entity_event(60) death smoke particles to observers+owner, then remove_entities to observers only.
// Legacy non-_dim wrapper (0 callers; no pmgr / JavaConn lacks cached dim) — prefer sync_player_death_poof_dim.
fn sync_player_death_poof(s: Server&, entity_id: i32) {
    if s.conns.len == 0 || entity_id <= 0 { return; }
    g_transport_pkt.clear();
    java_packets::encode_entity_event(g_transport_pkt, entity_id, java_packets::ENTITY_EVENT_DEATH_POOF);
    send_observers_then_owner(s, entity_id, g_transport_pkt);
    g_transport_pkt.clear();
    java_packets::encode_remove_entity(g_transport_pkt, entity_id);
    send_observers_only(s, entity_id, g_transport_pkt);
}

fn sync_player_death_poof_dim(s: Server&, pmgr: player::Manager&, dim: i32, entity_id: i32) {
    if s.conns.len == 0 || entity_id <= 0 { return; }
    g_transport_pkt.clear();
    java_packets::encode_entity_event(g_transport_pkt, entity_id, java_packets::ENTITY_EVENT_DEATH_POOF);
    send_observers_then_owner_dim(s, pmgr, dim, entity_id, g_transport_pkt);
    g_transport_pkt.clear();
    java_packets::encode_remove_entity(g_transport_pkt, entity_id);
    send_observers_only_dim(s, pmgr, dim, entity_id, g_transport_pkt);
}

// Water extinguish sends a generic extinguish sound to the owner and nearby
// players. The owner creates its own splash; only observers get player.splash.
fn sync_player_fire_extinguished(s: Server&, pmgr: player::Manager&, idx: i64) {
    if s.conns.len == 0 || idx < 0 || idx >= pmgr.players.len { return; }
    let p .= pmgr.players[idx];
    if p.entity_id <= 0 || !jvtd_pos_finite(p.x, p.y, p.z) { return; }
    // Oracle enqueue order for observers is player splash, then generic
    // extinguish. The owner generates its own splash locally.
    let splash_pitch: f32 = 0.6 + random_unit_f32() * 0.4;
    g_transport_pkt.clear();
    java_packets::encode_registered_player_sound(g_transport_pkt, java_packets::SOUND_EVENT_PLAYER_SPLASH,
        p.x, p.y, p.z, WATER_SPLASH_VOLUME, splash_pitch, random_seed() as! i64);
    let pdim = p.dim;
    broadcast_play_nearby_dim(s, pmgr, pdim, p.entity_id, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_transport_pkt);

    let extinguish_pitch: f32 = 1.5 + random_unit_f32() * 0.5;
    g_transport_pkt.clear();
    java_packets::encode_registered_player_sound(g_transport_pkt, java_packets::SOUND_EVENT_GENERIC_EXTINGUISH_FIRE,
        p.x, p.y, p.z, FIRE_EXTINGUISH_VOLUME, extinguish_pitch, random_seed() as! i64);
    broadcast_play_nearby_dim(s, pmgr, pdim, p.entity_id, p.x, p.y, p.z, SOUND_RADIUS_SQ, g_transport_pkt);
    send_owner(s, p.entity_id, g_transport_pkt);
}
