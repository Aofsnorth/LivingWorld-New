// Cross-edition Bossbar translation & broadcast (Java 777 ID 9 <-> Bedrock 2225 ID 74).
namespace crossplay;

import binary;
import protocol.codec;
import protocol.java;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.crossplay.chat_ui;

const JAVA_BOSS_ACT_ADD:           i32 = 0;
const JAVA_BOSS_ACT_REMOVE:        i32 = 1;
const JAVA_BOSS_ACT_UPDATE_HEALTH: i32 = 2;
const JAVA_BOSS_ACT_UPDATE_TITLE:  i32 = 3;
const JAVA_BOSS_ACT_UPDATE_STYLE:  i32 = 4;

const JAVA_BOSS_COLOR_PURPLE:     i32 = 5;
const JAVA_BOSS_COLOR_WHITE:      i32 = 6;
const BEDROCK_BOSS_COLOR_REBECCA: i32 = 6;
const BEDROCK_BOSS_COLOR_WHITE:   i32 = 7;

// Java BossBar Color: 0=Pink, 1=Blue, 2=Red, 3=Green, 4=Yellow, 5=Purple, 6=White.
// Bedrock BossBarColor: 0=PINK, 1=BLUE, 2=RED, 3=GREEN, 4=YELLOW, 5=PURPLE, 6=REBECCA_PURPLE, 7=WHITE.
fn java_boss_color_to_bedrock(java_color: i32) -> i32 {
    if java_color == JAVA_BOSS_COLOR_WHITE { return BEDROCK_BOSS_COLOR_WHITE; }
    if java_color < 0 || java_color > JAVA_BOSS_COLOR_WHITE { return JAVA_BOSS_COLOR_PURPLE; }
    return java_color;
}

fn bedrock_boss_color_to_java(bedrock_color: i32) -> i32 {
    if bedrock_color == BEDROCK_BOSS_COLOR_WHITE { return JAVA_BOSS_COLOR_WHITE; }
    if bedrock_color == BEDROCK_BOSS_COLOR_REBECCA { return JAVA_BOSS_COLOR_PURPLE; }
    if bedrock_color < 0 || bedrock_color > BEDROCK_BOSS_COLOR_WHITE { return JAVA_BOSS_COLOR_PURPLE; }
    return bedrock_color;
}

fn clamp_boss_health(h: f32) -> f32 {
    if h < 0.0 { return 0.0; }
    if h > 1.0 { return 1.0; }
    return h;
}

fn encode_java_boss_add(
    out:        u8[>..]&,
    boss_uuid:  u8[16],
    title:      const u8[:],
    health:     f32,
    java_color: i32,
    overlay:    i32,
    flags:      u8,
) {
    var body: u8[>..] = [];
    for i in 16 { body.push(boss_uuid[i]); }
    codec::write_i32(body, JAVA_BOSS_ACT_ADD);
    write_java_nbt_string_component(body, title);
    binary::write_f32be(body, clamp_boss_health(health));
    codec::write_i32(body, java_color);
    codec::write_i32(body, overlay);
    body.push(flags);
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, body);
}

fn encode_java_boss_remove(out: u8[>..]&, boss_uuid: u8[16]) {
    var body: u8[>..] = [];
    for i in 16 { body.push(boss_uuid[i]); }
    codec::write_i32(body, JAVA_BOSS_ACT_REMOVE);
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, body);
}

fn encode_java_boss_update_health(out: u8[>..]&, boss_uuid: u8[16], health: f32) {
    var body: u8[>..] = [];
    for i in 16 { body.push(boss_uuid[i]); }
    codec::write_i32(body, JAVA_BOSS_ACT_UPDATE_HEALTH);
    binary::write_f32be(body, clamp_boss_health(health));
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, body);
}

fn encode_java_boss_update_title(out: u8[>..]&, boss_uuid: u8[16], title: const u8[:]) {
    var body: u8[>..] = [];
    for i in 16 { body.push(boss_uuid[i]); }
    codec::write_i32(body, JAVA_BOSS_ACT_UPDATE_TITLE);
    write_java_nbt_string_component(body, title);
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, body);
}

fn encode_java_boss_update_style(out: u8[>..]&, boss_uuid: u8[16], java_color: i32, overlay: i32) {
    var body: u8[>..] = [];
    for i in 16 { body.push(boss_uuid[i]); }
    codec::write_i32(body, JAVA_BOSS_ACT_UPDATE_STYLE);
    codec::write_i32(body, java_color);
    codec::write_i32(body, overlay);
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, body);
}

// Protocol 2225 BossEventPacket (0x4A / 74) exact 7-field Cereal ordinal layout:
// TargetActorID(ZigZag64), EventType(VarUInt32), Name, FilteredName, HealthPercent(f32le), Color(VarUInt32), Overlay(VarUInt32).
fn encode_bedrock_boss_event(
    out:           u8[>..]&,
    actor_id:      i64,
    event_type:    i32,
    name:          const u8[:],
    health:        f32,
    bedrock_color: i32,
    overlay:       i32,
) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, actor_id);
    codec::write_u32(body, event_type as! u32);
    codec::write_string(body, name);
    codec::write_string(body, name);
    binary::write_f32le(body, clamp_boss_health(health));
    codec::write_u32(body, bedrock_color as! u32);
    codec::write_u32(body, overlay as! u32);
    bedrock_packets::wrap_game_batch(out, bedrock_packets::PK_BOSS_EVENT, body);
}

fn broadcast_bossbar_add(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
    title:         const u8[:],
    health:        f32,
    java_color:    i32,
    overlay:       i32,
    flags:         u8,
) {
    var jpkt: u8[>..] = [];
    encode_java_boss_add(jpkt, boss_uuid, title, health, java_color, overlay, flags);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    encode_bedrock_boss_event(
        bpkt,
        boss_actor_id,
        bedrock_packets::BOSS_EVENT_ADD,
        title,
        health,
        java_boss_color_to_bedrock(java_color),
        overlay,
    );
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_bossbar_update_health(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
    title:         const u8[:],
    health:        f32,
    java_color:    i32,
    overlay:       i32,
) {
    var jpkt: u8[>..] = [];
    encode_java_boss_update_health(jpkt, boss_uuid, health);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    encode_bedrock_boss_event(
        bpkt,
        boss_actor_id,
        bedrock_packets::BOSS_EVENT_UPDATE_PERCENT,
        title,
        health,
        java_boss_color_to_bedrock(java_color),
        overlay,
    );
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_bossbar_remove(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
) {
    var jpkt: u8[>..] = [];
    encode_java_boss_remove(jpkt, boss_uuid);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    encode_bedrock_boss_event(bpkt, boss_actor_id, bedrock_packets::BOSS_EVENT_REMOVE, "", 0.0, 0, 0);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}
