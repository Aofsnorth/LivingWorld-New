// Cross-edition player posture/metadata helpers, contact damage, and PvP combat feedback relay.
namespace crossplay;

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
const JAVA_ANIMATE_CRIT:            u8  = 4;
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

// Reusable non-aliasing scratch buffers for zero-allocation combat packet encoding.
var g_combat_jpkt:       u8[>..] = [];
var g_combat_bpkt:       u8[>..] = [];
var g_combat_bdeath:     u8[>..] = [];
var g_combat_bdeath_pkt: u8[>..] = [];

fn armor_sig(p: player::Player&) -> u64 {
    let b: u64 = p.inventory[ARMOR_SLOT_BOOTS].item_id;
    let l: u64 = p.inventory[ARMOR_SLOT_LEGGINGS].item_id;
    let c: u64 = p.inventory[ARMOR_SLOT_CHESTPLATE].item_id;
    let h: u64 = p.inventory[ARMOR_SLOT_HELMET].item_id;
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
        p.entity_id as! u64,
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
    java_packets::encode_hurt_animation(jout, entity_id, hurt_yaw);
    bedrock_packets::encode_actor_event(bout, entity_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
    if is_death {
        java_packets::encode_entity_event(jout, entity_id, java_packets::ENTITY_EVENT_DEATH);
        bedrock_packets::encode_actor_event(bout, entity_id as! u64, bedrock_packets::ACTOR_EVENT_DEATH, 0);
    }
    if is_crit {
        java_packets::encode_animate_effect(jout, entity_id, JAVA_ANIMATE_CRIT);
        bedrock_packets::encode_animate(bout, BEDROCK_ANIMATE_CRIT, entity_id as! u64, "");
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
    java_proto::sync_player_contact_damage(jsrv, pmgr, idx, cause);
    let p .= pmgr.players[idx];
    g_combat_bpkt.clear();
    bedrock_packets::encode_actor_event(g_combat_bpkt, p.entity_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
    bedrock_proto::broadcast_game_packet_dim(bsrv, p.dim, g_combat_bpkt);
    if !p.alive || p.health <= 0.0 {
        g_combat_bdeath.clear();
        bedrock_packets::encode_actor_event(g_combat_bdeath, p.entity_id as! u64, bedrock_packets::ACTOR_EVENT_DEATH, 0);
        bedrock_proto::broadcast_game_packet_dim(bsrv, p.dim, g_combat_bdeath);
        if p.edition == version::Edition.Bedrock {
            send_bedrock_death_info(bsrv, p, cause);
        }
    }
    if p.edition == version::Edition.Bedrock {
        bedrock_proto::sync_player_vitals(bsrv, p, tick, false, true);
    }
    p.pending_hurt = false;
}

// Emit Bedrock DeathInfo (0xBD) to the dying Bedrock peer with canonical attack name and message list.
fn send_bedrock_death_info(bsrv: bedrock_proto::Server&, p: player::Player&, cause: const u8[:]) {
    let attack_name: const u8[:] = if cause.len > 0 {
        cause
    } else if p.last_damage_cause.len > 0 {
        p.last_damage_cause
    } else {
        "death.attack.generic"
    };
    var msg_list: u8[..64][..2] = [];
    if p.username.len > 0 {
        var name_buf: u8[..64] = "";
        let nlen = if p.username.len > 64 { 64 } else { p.username.len };
        for i in nlen { name_buf.push(p.username[i]); }
        msg_list.push(name_buf);
    }
    if p.pending_death_msg.len > 0 {
        var msg_buf: u8[..64] = "";
        let mlen = if p.pending_death_msg.len > 64 { 64 } else { p.pending_death_msg.len };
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
    for &p in pmgr.players {
        if !p.online { continue; }
        if !p.pending_kb && !p.pending_hurt && !p.pending_crit && !p.pending_shield_block { continue; }
        if p.pending_hurt {
            g_combat_jpkt.clear();
            java_packets::encode_hurt_animation(g_combat_jpkt, p.entity_id, p.pending_hurt_yaw);
            java_proto::broadcast_play_dim(jsrv, pmgr, p.dim, g_combat_jpkt);
            g_combat_bpkt.clear();
            bedrock_packets::encode_actor_event(g_combat_bpkt, p.entity_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
            bedrock_proto::broadcast_game_packet_dim(bsrv, p.dim, g_combat_bpkt);
            if !p.alive || p.health <= 0.0 {
                g_combat_jpkt.clear();
                java_packets::encode_entity_event(g_combat_jpkt, p.entity_id, java_packets::ENTITY_EVENT_DEATH);
                java_proto::broadcast_play_dim(jsrv, pmgr, p.dim, g_combat_jpkt);
                g_combat_bdeath.clear();
                bedrock_packets::encode_actor_event(g_combat_bdeath, p.entity_id as! u64, bedrock_packets::ACTOR_EVENT_DEATH, 0);
                bedrock_proto::broadcast_game_packet_dim(bsrv, p.dim, g_combat_bdeath);
                if p.edition == version::Edition.Bedrock {
                    send_bedrock_death_info(bsrv, p, p.last_damage_cause);
                }
            }
        }
        if p.pending_crit {
            g_combat_jpkt.clear();
            java_packets::encode_animate_effect(g_combat_jpkt, p.entity_id, JAVA_ANIMATE_CRIT);
            java_proto::broadcast_play_dim(jsrv, pmgr, p.dim, g_combat_jpkt);
            g_combat_bpkt.clear();
            bedrock_packets::encode_animate(g_combat_bpkt, BEDROCK_ANIMATE_CRIT, p.entity_id as! u64, "");
            bedrock_proto::broadcast_game_packet_dim(bsrv, p.dim, g_combat_bpkt);
        }
        if p.pending_shield_block {
            g_combat_jpkt.clear();
            java_packets::encode_entity_event(g_combat_jpkt, p.entity_id, JAVA_ENTITY_EVENT_SHIELD_BLK);
            java_proto::broadcast_play_dim(jsrv, pmgr, p.dim, g_combat_jpkt);
            g_combat_bpkt.clear();
            bedrock_packets::encode_play_sound(g_combat_bpkt, "item.shield.block", p.x as f32, p.y as f32, p.z as f32, 1.0, 1.0);
            bedrock_proto::broadcast_game_packet_dim(bsrv, p.dim, g_combat_bpkt);
        }
        if p.pending_kb {
            if p.kb_grace_ticks < 10 { p.kb_grace_ticks = 10; }
            g_combat_jpkt.clear();
            java_packets::encode_set_entity_motion(g_combat_jpkt, p.entity_id, p.pending_kb_x, p.pending_kb_y, p.pending_kb_z);
            java_proto::broadcast_play_dim(jsrv, pmgr, p.dim, g_combat_jpkt);
            g_combat_bpkt.clear();
            bedrock_packets::encode_set_actor_motion(
                g_combat_bpkt,
                p.entity_id as! u64,
                p.pending_kb_x as f32,
                p.pending_kb_y as f32,
                p.pending_kb_z as f32,
                tick,
            );
            bedrock_proto::broadcast_game_packet_dim(bsrv, p.dim, g_combat_bpkt);
        }
        if p.pending_hurt {
            match p.edition {
                Java => {
                    java_proto::sync_player_health(jsrv, p.entity_id, p);
                },
                Bedrock => {
                    bedrock_proto::sync_player_vitals(bsrv, p, tick, false, true);
                },
            }
        }
        p.pending_kb = false;
        p.pending_hurt = false;
        p.pending_crit = false;
        p.pending_shield_block = false;
    }
}
