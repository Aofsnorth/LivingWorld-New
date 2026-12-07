// Cross-edition mob effects, entity motion, vehicle passenger link, and namespace prefix helpers.
namespace crossplay;

import std;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import entity.player;

const JAVA_EFFECT_FLAG_PARTICLES: u8  = 0x02;
const BEDROCK_MOB_EFFECT_ADD:     u8  = 1;
const BEDROCK_MOB_EFFECT_REMOVE:  u8  = 3;
const BEDROCK_ACTOR_LINK_REMOVE:  u8  = 0;
const BEDROCK_ACTOR_LINK_RIDER:   u8  = 1;
const MC_PREFIX_LEN:              i64 = 10;

fn ensure_mc_prefix(name: const u8[:], out: u8[>..]&) {
    if name.len >= MC_PREFIX_LEN && name[0..MC_PREFIX_LEN] == "minecraft:" {
        out.append(name);
    } else {
        format(out, "minecraft:", name);
    }
}

// Map Java 26.3 0-based mob_effect registry ID (0..39) to Bedrock 26.66 1-based MobEffect ID, or 0 if unsupported.
fn java_effect_to_bedrock(java_id: i32) -> i32 {
    if java_id < 0 { return 0; }
    if java_id <= 22 { return java_id + 1; } // speed(0)->1 .. saturation(22)->23
    if java_id == 24 { return 24; }          // levitation
    if java_id == 27 { return 27; }          // slow_falling
    if java_id == 28 { return 26; }          // conduit_power
    if java_id == 30 { return 28; }          // bad_omen
    if java_id == 31 { return 29; }          // hero_of_the_village
    if java_id == 32 { return 30; }          // darkness
    if java_id == 33 { return 31; }          // trial_omen
    if java_id == 34 { return 36; }          // raid_omen
    if java_id == 35 { return 32; }          // wind_charged
    if java_id == 36 { return 33; }          // weaving
    if java_id == 37 { return 34; }          // oozing
    if java_id == 38 { return 35; }          // infested
    if java_id == 39 { return 37; }          // breath_of_the_nautilus
    return 0;                                // glowing(23), luck(25), unluck(26), dolphins_grace(29), etc.
}

// Encode symmetric Java UpdateMobEffect + Bedrock MobEffect(Add=1) packets.
fn encode_mob_effect_crossplay(
    jout:           u8[>..]&,
    bout:           u8[>..]&,
    entity_id:      i32,
    java_effect_id: i32,
    amplifier:      i32,
    duration_ticks: i32,
    flags:          u8,
    tick:           u64,
) {
    java_packets::encode_update_mob_effect(jout, entity_id, java_effect_id, amplifier, duration_ticks, flags);
    let beff = java_effect_to_bedrock(java_effect_id);
    if beff > 0 {
        let particles = (flags & JAVA_EFFECT_FLAG_PARTICLES) != 0;
        bedrock_packets::encode_mob_effect(
            bout,
            entity_id as! u64,
            BEDROCK_MOB_EFFECT_ADD,
            beff,
            amplifier,
            particles,
            duration_ticks,
            tick,
        );
    }
}

// Encode symmetric Java RemoveMobEffect + Bedrock MobEffect(Remove=3) packets.
fn encode_remove_mob_effect_crossplay(
    jout:           u8[>..]&,
    bout:           u8[>..]&,
    entity_id:      i32,
    java_effect_id: i32,
    tick:           u64,
) {
    java_packets::encode_remove_mob_effect(jout, entity_id, java_effect_id);
    let beff = java_effect_to_bedrock(java_effect_id);
    if beff > 0 {
        bedrock_packets::encode_mob_effect(bout, entity_id as! u64, BEDROCK_MOB_EFFECT_REMOVE, beff, 0, false, 0, tick);
    }
}

// Encode symmetric Java SetEntityMotion + Bedrock SetActorMotion (0x28) packets.
fn encode_entity_motion_crossplay(
    jout:      u8[>..]&,
    bout:      u8[>..]&,
    entity_id: i32,
    vx:        f64,
    vy:        f64,
    vz:        f64,
    tick:      u64,
) {
    let sx = if is_finite(vx) { vx } else { 0.0 };
    let sy = if is_finite(vy) { vy } else { 0.0 };
    let sz = if is_finite(vz) { vz } else { 0.0 };
    java_packets::encode_set_entity_motion(jout, entity_id, sx, sy, sz);
    bedrock_packets::encode_set_actor_motion(bout, entity_id as! u64, sx as f32, sy as f32, sz as f32, tick);
}

// Encode symmetric Java SetPassengers + Bedrock SetActorLink (0x29) mount/dismount packets.
fn encode_vehicle_link_crossplay(
    jout:       u8[>..]&,
    bout:       u8[>..]&,
    vehicle_id: i32,
    rider_id:   i32,
    mounted:    bool,
) {
    if mounted {
        java_packets::encode_set_passengers(jout, vehicle_id, rider_id);
        bedrock_packets::encode_set_actor_link(bout, vehicle_id, rider_id, BEDROCK_ACTOR_LINK_RIDER);
    } else {
        java_packets::encode_set_passengers(jout, vehicle_id, 0);
        if rider_id > 0 {
            bedrock_packets::encode_set_actor_link(bout, vehicle_id, rider_id, BEDROCK_ACTOR_LINK_REMOVE);
        }
    }
}

fn broadcast_mob_effect(
    jsrv:      java_proto::Server&,
    entity_id: i32,
    effect_id: i32,
    amplifier: i32,
    duration:  i32,
    flags:     u8,
) {
    var jpkt: u8[>..] = [];
    java_packets::encode_update_mob_effect(jpkt, entity_id, effect_id, amplifier, duration, flags);
    java_proto::broadcast_play(jsrv, jpkt);
}

fn broadcast_mob_effect_dim(
    jsrv:      java_proto::Server&,
    pmgr:      player::Manager&,
    dim:       i32,
    entity_id: i32,
    effect_id: i32,
    amplifier: i32,
    duration:  i32,
    flags:     u8,
) {
    var jpkt: u8[>..] = [];
    java_packets::encode_update_mob_effect(jpkt, entity_id, effect_id, amplifier, duration, flags);
    java_proto::broadcast_play_dim(jsrv, pmgr, dim, jpkt);
}

fn broadcast_mob_effect_crossplay(
    jsrv:           java_proto::Server&,
    bsrv:           bedrock_proto::Server&,
    entity_id:      i32,
    java_effect_id: i32,
    amplifier:      i32,
    duration_ticks: i32,
    flags:          u8,
    tick:           u64,
) {
    var jpkt: u8[>..] = [];
    var bpkt: u8[>..] = [];
    encode_mob_effect_crossplay(jpkt, bpkt, entity_id, java_effect_id, amplifier, duration_ticks, flags, tick);
    if jpkt.len > 0 { java_proto::broadcast_play(jsrv, jpkt); }
    if bpkt.len > 0 { bedrock_proto::broadcast_game_packet(bsrv, bpkt); }
}

fn broadcast_mob_effect_crossplay_dim(
    jsrv:           java_proto::Server&,
    bsrv:           bedrock_proto::Server&,
    pmgr:           player::Manager&,
    dim:            i32,
    entity_id:      i32,
    java_effect_id: i32,
    amplifier:      i32,
    duration_ticks: i32,
    flags:          u8,
    tick:           u64,
) {
    var jpkt: u8[>..] = [];
    var bpkt: u8[>..] = [];
    encode_mob_effect_crossplay(jpkt, bpkt, entity_id, java_effect_id, amplifier, duration_ticks, flags, tick);
    if jpkt.len > 0 { java_proto::broadcast_play_dim(jsrv, pmgr, dim, jpkt); }
    if bpkt.len > 0 { bedrock_proto::broadcast_game_packet_dim(bsrv, dim, bpkt); }
}

fn broadcast_remove_mob_effect_crossplay(
    jsrv:           java_proto::Server&,
    bsrv:           bedrock_proto::Server&,
    entity_id:      i32,
    java_effect_id: i32,
    tick:           u64,
) {
    var jpkt: u8[>..] = [];
    var bpkt: u8[>..] = [];
    encode_remove_mob_effect_crossplay(jpkt, bpkt, entity_id, java_effect_id, tick);
    if jpkt.len > 0 { java_proto::broadcast_play(jsrv, jpkt); }
    if bpkt.len > 0 { bedrock_proto::broadcast_game_packet(bsrv, bpkt); }
}

fn broadcast_remove_mob_effect_crossplay_dim(
    jsrv:           java_proto::Server&,
    bsrv:           bedrock_proto::Server&,
    pmgr:           player::Manager&,
    dim:            i32,
    entity_id:      i32,
    java_effect_id: i32,
    tick:           u64,
) {
    var jpkt: u8[>..] = [];
    var bpkt: u8[>..] = [];
    encode_remove_mob_effect_crossplay(jpkt, bpkt, entity_id, java_effect_id, tick);
    if jpkt.len > 0 { java_proto::broadcast_play_dim(jsrv, pmgr, dim, jpkt); }
    if bpkt.len > 0 { bedrock_proto::broadcast_game_packet_dim(bsrv, dim, bpkt); }
}
