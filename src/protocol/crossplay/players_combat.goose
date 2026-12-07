// Cross-edition player posture/metadata helpers, contact damage, and PvP combat feedback relay.
namespace crossplay;

import std;
import core.version;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import entity.player;

const BEDROCK_EYE_HEIGHT:           f64 = 1.62;
const BEDROCK_HEIGHT_STANDING:      f32 = 1.8;
const BEDROCK_HEIGHT_SNEAKING:      f32 = 1.5;
const BEDROCK_HEIGHT_SWIMMING:      f32 = 0.6;
const JAVA_ANIMATE_SWING_MAIN:      u8  = 0;
const JAVA_ANIMATE_CRIT:            u8  = 1; // Protocol 777 java_packets::ANIMATE_ACTION_CRITICAL_HIT
const BEDROCK_ANIMATE_CRIT:         u8  = 4;
const JAVA_ENTITY_EVENT_SHIELD_BLK: u8  = 29;
const JAVA_DEFAULT_PORT:            u16 = 25565;
const POSITION_KEEPALIVE_TICKS:     u64 = 20;
const SKIN_UPLOAD_MAX_RETRIES:      u8  = 3;
const SKIN_UPLOAD_RETRY_TICKS:      u64 = 120;
const SKIN_TEX_MAX_BYTES:           i64 = 1024;
const HOTBAR_SLOTS:                 u8  = 9;
const ARMOR_SLOT_BOOTS:             i64 = 36;
const ARMOR_SLOT_LEGGINGS:          i64 = 37;
const ARMOR_SLOT_CHESTPLATE:        i64 = 38;
const ARMOR_SLOT_HELMET:            i64 = 39;
const JAVA_EQUIP_MAINHAND:          u8  = 0;
const JAVA_EQUIP_OFFHAND:           u8  = 1;
const JAVA_EQUIP_BOOTS:             u8  = 2;
const JAVA_EQUIP_LEGGINGS:          u8  = 3;
const JAVA_EQUIP_CHESTPLATE:        u8  = 4;
const JAVA_EQUIP_HELMET:            u8  = 5;
const BEDROCK_WINDOW_MAINHAND:      u8  = 0;
const BEDROCK_WINDOW_OFFHAND:       u8  = 119;
const XPPC_COORD_CLAMP:             f64 = 30000000.0;

// Reusable non-aliasing scratch buffers for zero-allocation combat packet encoding.
var g_combat_jpkt:       u8[>..] = [];
var g_combat_bpkt:       u8[>..] = [];
var g_combat_bdeath:     u8[>..] = [];
var g_combat_bdeath_pkt: u8[>..] = [];

fn xppc_runtime_id(entity_id: i32) -> u64 {
    return if entity_id > 0 { entity_id as! u64 } else { 0 };
}

fn xppc_clamp_coord_f32(v: f64) -> f32 {
    if !is_finite(v) { return 0.0; }
    if v > XPPC_COORD_CLAMP { return XPPC_COORD_CLAMP as f32; }
    if v < -XPPC_COORD_CLAMP { return -XPPC_COORD_CLAMP as f32; }
    return v as f32;
}

fn xppc_is_death_key(s: const u8[:]) -> bool {
    return s.len >= 6
        && s[0] == 'd' && s[1] == 'e' && s[2] == 'a'
        && s[3] == 't' && s[4] == 'h' && s[5] == '.';
}

fn xppc_death_attack_key(cause: const u8[:], fallback_cause: const u8[:]) -> const u8[:] {
    if cause.len > 0 {
        if xppc_is_death_key(cause) { return cause; }
        return java_proto::death_translate_key_for_cause(cause);
    }
    if fallback_cause.len > 0 {
        if xppc_is_death_key(fallback_cause) { return fallback_cause; }
        return java_proto::death_translate_key_for_cause(fallback_cause);
    }
    return "death.attack.generic";
}

fn xppc_utf8_prefix_len(s: const u8[:], max_len: i64) -> i64 {
    if s.len <= max_len { return s.len; }
    var n = max_len;
    while n > 0 && (s[n] & 0xC0) == 0x80 {
        n--;
    }
    return n;
}

fn armor_sig(p: player::Player&) -> u64 {
    let b: u64 = if p.inventory[ARMOR_SLOT_BOOTS].count > 0 { p.inventory[ARMOR_SLOT_BOOTS].item_id } else { 0 };
    let l: u64 = if p.inventory[ARMOR_SLOT_LEGGINGS].count > 0 { p.inventory[ARMOR_SLOT_LEGGINGS].item_id } else { 0 };
    let c: u64 = if p.inventory[ARMOR_SLOT_CHESTPLATE].count > 0 { p.inventory[ARMOR_SLOT_CHESTPLATE].item_id } else { 0 };
    let h: u64 = if p.inventory[ARMOR_SLOT_HELMET].count > 0 { p.inventory[ARMOR_SLOT_HELMET].item_id } else { 0 };
    return b | (l << 16) | (c << 32) | (h << 48);
}

// Translate canonical player posture booleans to Java 26.3 (Protocol 777) EntityPose ID.
fn translate_player_pose_java(sneaking: bool, swimming: bool) -> i32 {
    if swimming { return java_packets::POSE_SWIMMING; }
    if sneaking { return java_packets::POSE_CROUCHING; }
    return java_packets::POSE_STANDING;
}

// Translate canonical player posture booleans to Bedrock 26.66 (Protocol 2225) BoundingBoxHeight.
fn translate_player_height_bedrock(sneaking: bool, swimming: bool) -> f32 {
    if swimming { return BEDROCK_HEIGHT_SWIMMING; }
    if sneaking { return BEDROCK_HEIGHT_SNEAKING; }
    return BEDROCK_HEIGHT_STANDING;
}

// Encode symmetric Java SetEntityData + Bedrock SetActorData (0x27) metadata & pose packets.
fn encode_player_metadata_crossplay(
    jout: u8[>..]&,
    bout: u8[>..]&,
    p:    player::Player&,
    tick: u64,
) {
    java_packets::encode_player_metadata(jout, p);
    bedrock_packets::encode_set_actor_data_player(
        bout,
        xppc_runtime_id(p.entity_id),
        p.air_supply,
        p.breathing,
        p.sneaking,
        p.sprinting,
        p.swimming,
        p.on_fire,
        tick,
    );
}

// Encode symmetric combat feedback (HurtAnimation/ActorEvent=HURT, Death=3, CriticalHit=4) for both editions.
fn encode_combat_feedback_crossplay(
    jout:      u8[>..]&,
    bout:      u8[>..]&,
    entity_id: i32,
    hurt_yaw:  f32,
    is_crit:   bool,
    is_death:  bool,
) {
    let safe_yaw: f32 = if is_finite(hurt_yaw) { hurt_yaw } else { 0.0 };
    let rid = xppc_runtime_id(entity_id);
    java_packets::encode_hurt_animation(jout, entity_id, safe_yaw);
    bedrock_packets::encode_actor_event(bout, rid, bedrock_packets::ACTOR_EVENT_HURT, 0);
    if is_death {
        java_packets::encode_entity_event(jout, entity_id, java_packets::ENTITY_EVENT_DEATH);
        bedrock_packets::encode_actor_event(bout, rid, bedrock_packets::ACTOR_EVENT_DEATH, 0);
    }
    if is_crit {
        java_packets::encode_animate_effect(jout, entity_id, JAVA_ANIMATE_CRIT);
        bedrock_packets::encode_animate(bout, BEDROCK_ANIMATE_CRIT, rid, "");
    }
}

// Broadcast Bedrock ActorEvent HURT (and DEATH + DeathInfo if fatal) to same-dim Bedrock peers.
fn broadcast_bedrock_player_hurt(
    bsrv:     bedrock_proto::Server&,
    p:        player::Player&,
    is_fatal: bool,
    cause:    const u8[:],
) {
    if bsrv.peers.len == 0 || p.entity_id <= 0 { return; }
    let rid = xppc_runtime_id(p.entity_id);
    g_combat_bpkt.clear();
    bedrock_packets::encode_actor_event(g_combat_bpkt, rid, bedrock_packets::ACTOR_EVENT_HURT, 0);
    bedrock_proto::broadcast_game_packet_dim(bsrv, p.dim, g_combat_bpkt);
    if is_fatal {
        g_combat_bdeath.clear();
        bedrock_packets::encode_actor_event(g_combat_bdeath, rid, bedrock_packets::ACTOR_EVENT_DEATH, 0);
        bedrock_proto::broadcast_game_packet_dim(bsrv, p.dim, g_combat_bdeath);
        if p.edition == version::Edition.Bedrock {
            send_bedrock_death_info(bsrv, p, cause);
        }
    }
}

// Consume a contact damage hit once (nonlethal or lethal). The shared simulation supplies
// the accepted damage; each adapter publishes its own hurt/death feedback.
fn sync_player_contact_damage(
    jsrv:  java_proto::Server&,
    bsrv:  bedrock_proto::Server&,
    pmgr:  player::Manager&,
    idx:   i64,
    tick:  u64,
    cause: const u8[:],
) {
    if idx < 0 || idx >= pmgr.players.len { return; }
    if !pmgr.players[idx].online { return; }
    java_proto::sync_player_contact_damage(jsrv, pmgr, idx, cause);
    let p .= pmgr.players[idx];
    broadcast_bedrock_player_hurt(bsrv, p, !p.alive || p.health <= 0.0, cause);
    if p.edition == version::Edition.Bedrock {
        bedrock_proto::sync_player_vitals(bsrv, p, tick, false, true);
    }
    p.pending_hurt = false;
    p.pending_hurt_yaw = 0.0;
}

// Emit Bedrock DeathInfo (0xBD) to the dying Bedrock peer with canonical attack name and message list.
fn send_bedrock_death_info(bsrv: bedrock_proto::Server&, p: player::Player&, cause: const u8[:]) {
    if bsrv.peers.len == 0 || p.entity_id <= 0 { return; }
    let attack_name = xppc_death_attack_key(cause, p.last_damage_cause);
    var msg_list: u8[..64][..2] = [];
    if p.username.len > 0 {
        var name_buf: u8[..64] = "";
        let nlen = xppc_utf8_prefix_len(p.username, 64);
        for i in nlen { name_buf.push(p.username[i]); }
        msg_list.push(name_buf);
    }
    if p.pending_death_msg.len > 0 {
        var msg_buf: u8[..64] = "";
        let mlen = xppc_utf8_prefix_len(p.pending_death_msg, 64);
        for i in mlen { msg_buf.push(p.pending_death_msg[i]); }
        msg_list.push(msg_buf);
    }
    g_combat_bdeath_pkt.clear();
    bedrock_packets::encode_death_info(g_combat_bdeath_pkt, attack_name, msg_list);
    for bi in bsrv.peers.len {
        if !bsrv.peers[bi].active || !bsrv.peers[bi].spawned { continue; }
        if bsrv.peers[bi].entity_id == p.entity_id {
            bedrock_proto::send_reliable(bsrv, bi, g_combat_bdeath_pkt);
            return;
        }
    }
}

// Relay pending PvP hurt animations, knockback velocity, and updated health across both Java and Bedrock.
fn sync_player_combat(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    tick: u64,
) {
    for pi in pmgr.players.len {
        if !pmgr.players[pi].online { continue; }
        if !pmgr.players[pi].pending_kb && !pmgr.players[pi].pending_hurt && !pmgr.players[pi].pending_crit && !pmgr.players[pi].pending_shield_block { continue; }
        let peid = pmgr.players[pi].entity_id;
        if peid <= 0 {
            pmgr.players[pi].pending_kb = false;
            pmgr.players[pi].pending_kb_x = 0.0;
            pmgr.players[pi].pending_kb_y = 0.0;
            pmgr.players[pi].pending_kb_z = 0.0;
            pmgr.players[pi].pending_hurt = false;
            pmgr.players[pi].pending_hurt_yaw = 0.0;
            pmgr.players[pi].pending_crit = false;
            pmgr.players[pi].pending_shield_block = false;
            continue;
        }
        let prid = xppc_runtime_id(peid);
        let pdim = pmgr.players[pi].dim;
        let pedition = pmgr.players[pi].edition;
        let pending_hurt = pmgr.players[pi].pending_hurt;
        if pending_hurt {
            let hurt_yaw: f32 = if is_finite(pmgr.players[pi].pending_hurt_yaw) { pmgr.players[pi].pending_hurt_yaw } else { 0.0 };
            g_combat_jpkt.clear();
            java_packets::encode_hurt_animation(g_combat_jpkt, peid, hurt_yaw);
            java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_combat_jpkt);
            g_combat_bpkt.clear();
            bedrock_packets::encode_actor_event(g_combat_bpkt, prid, bedrock_packets::ACTOR_EVENT_HURT, 0);
            bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_combat_bpkt);
            if !pmgr.players[pi].alive || pmgr.players[pi].health <= 0.0 {
                g_combat_jpkt.clear();
                java_packets::encode_entity_event(g_combat_jpkt, peid, java_packets::ENTITY_EVENT_DEATH);
                java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_combat_jpkt);
                g_combat_bdeath.clear();
                bedrock_packets::encode_actor_event(g_combat_bdeath, prid, bedrock_packets::ACTOR_EVENT_DEATH, 0);
                bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_combat_bdeath);
                if pedition == version::Edition.Bedrock {
                    let p .= pmgr.players[pi];
                    send_bedrock_death_info(bsrv, p, p.last_damage_cause);
                }
            }
        }
        if pmgr.players[pi].pending_crit {
            g_combat_jpkt.clear();
            java_packets::encode_animate_effect(g_combat_jpkt, peid, JAVA_ANIMATE_CRIT);
            java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_combat_jpkt);
            g_combat_bpkt.clear();
            bedrock_packets::encode_animate(g_combat_bpkt, BEDROCK_ANIMATE_CRIT, prid, "");
            bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_combat_bpkt);
        }
        if pmgr.players[pi].pending_shield_block {
            g_combat_jpkt.clear();
            java_packets::encode_entity_event(g_combat_jpkt, peid, JAVA_ENTITY_EVENT_SHIELD_BLK);
            java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_combat_jpkt);
            let sx = pmgr.players[pi].x;
            let sy = pmgr.players[pi].y;
            let sz = pmgr.players[pi].z;
            if is_finite(sx) && is_finite(sy) && is_finite(sz) {
                g_combat_bpkt.clear();
                bedrock_packets::encode_play_sound(
                    g_combat_bpkt,
                    "item.shield.block",
                    xppc_clamp_coord_f32(sx),
                    xppc_clamp_coord_f32(sy),
                    xppc_clamp_coord_f32(sz),
                    1.0,
                    1.0,
                );
                bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_combat_bpkt);
            }
        }
        if pmgr.players[pi].pending_kb {
            if pmgr.players[pi].kb_grace_ticks < 10 { pmgr.players[pi].kb_grace_ticks = 10; }
            let kbx: f64 = if is_finite(pmgr.players[pi].pending_kb_x) { pmgr.players[pi].pending_kb_x } else { 0.0 };
            let kby: f64 = if is_finite(pmgr.players[pi].pending_kb_y) { pmgr.players[pi].pending_kb_y } else { 0.0 };
            let kbz: f64 = if is_finite(pmgr.players[pi].pending_kb_z) { pmgr.players[pi].pending_kb_z } else { 0.0 };
            g_combat_jpkt.clear();
            java_packets::encode_set_entity_motion(g_combat_jpkt, peid, kbx, kby, kbz);
            java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_combat_jpkt);
            g_combat_bpkt.clear();
            bedrock_packets::encode_set_actor_motion(
                g_combat_bpkt,
                prid,
                kbx as f32,
                kby as f32,
                kbz as f32,
                tick,
            );
            bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_combat_bpkt);
        }
        if pending_hurt {
            match pedition {
                Java => {
                    java_proto::sync_player_health_by_idx_dim(jsrv, pmgr, pi);
                },
                Bedrock => {
                    bedrock_proto::sync_player_vitals(bsrv, pmgr.players[pi], tick, false, true);
                },
            }
        }
        pmgr.players[pi].pending_kb = false;
        pmgr.players[pi].pending_kb_x = 0.0;
        pmgr.players[pi].pending_kb_y = 0.0;
        pmgr.players[pi].pending_kb_z = 0.0;
        pmgr.players[pi].pending_hurt = false;
        pmgr.players[pi].pending_hurt_yaw = 0.0;
        pmgr.players[pi].pending_crit = false;
        pmgr.players[pi].pending_shield_block = false;
    }
}
