// Cross-edition Bossbar translation & broadcast (Java 777 ID 9 <-> Bedrock 2225 ID 74).
namespace crossplay;

import std;
import binary;
import protocol.codec;
import protocol.java;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.crossplay.chat_ui;
import entity.player;

const JAVA_BOSS_ACT_ADD:               i32 = 0;
const JAVA_BOSS_ACT_REMOVE:            i32 = 1;
const JAVA_BOSS_ACT_UPDATE_HEALTH:     i32 = 2;
const JAVA_BOSS_ACT_UPDATE_TITLE:      i32 = 3;
const JAVA_BOSS_ACT_UPDATE_STYLE:      i32 = 4;
const JAVA_BOSS_ACT_UPDATE_PROPERTIES: i32 = 5;

const BOSS_SYNC_TITLE_CAP:   i64 = 128;
const BOSS_SYNC_MAX_ENTRIES: i64 = 64;
// Bedrock Protocol 2225 BossEventUpdateType.json: UpdateStyle = 7.
const BOSS_EVENT_UPDATE_STYLE: i32 = 7;

struct BossBarSyncEntry {
    active:       bool      = false,
    uuid:         u8[16]    = [0; 16],
    health_ratio: f32       = -1.0,
    title:        u8[..128] = "",
    java_color:   i32       = -1,
    overlay:      i32       = -1,
    flags:        u8        = 0,
    has_dim:      bool      = false,
    dim:          i32       = 0,
}

var g_bossbar_sync_cache: BossBarSyncEntry[>..] = [];

// Module-level reusable non-aliasing scratch buffers for bossbar packet encoding and broadcast.
var _cboss_jbody_buf: u8[>..] = [];
var _cboss_bbody_buf: u8[>..] = [];
var _cboss_jpkt_buf:  u8[>..] = [];
var _cboss_bpkt_buf:  u8[>..] = [];

fn reset_bossbar_sync_cache() {
    g_bossbar_sync_cache.clear();
}

fn boss_uuid_eq(a: u8[16], b: u8[16]) -> bool {
    for i in 16 {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn boss_title_eq(a: const u8[:], b: const u8[:]) -> bool {
    let alen = if a.len < BOSS_SYNC_TITLE_CAP { a.len } else { BOSS_SYNC_TITLE_CAP };
    let blen = if b.len < BOSS_SYNC_TITLE_CAP { b.len } else { BOSS_SYNC_TITLE_CAP };
    if alen != blen { return false; }
    for i in alen {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn boss_title_copy(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    for i in src.len {
        if i < BOSS_SYNC_TITLE_CAP { dst.push(src[i]); }
    }
}

fn boss_health_changed(a: f32, b: f32) -> bool {
    if !is_finite(a) || !is_finite(b) { return true; }
    var d = a - b;
    if d < 0.0 { d = -d; }
    return d > 0.0001;
}

fn find_bossbar_sync_idx(boss_uuid: u8[16]) -> i64 {
    for i in g_bossbar_sync_cache.len {
        if boss_uuid_eq(g_bossbar_sync_cache[i].uuid, boss_uuid) {
            return i;
        }
    }
    return -1;
}

fn find_inactive_bossbar_sync_idx() -> i64 {
    for i in g_bossbar_sync_cache.len {
        if !g_bossbar_sync_cache[i].active {
            return i;
        }
    }
    return -1;
}

fn upsert_bossbar_sync_dim(
    boss_uuid:  u8[16],
    title:      const u8[:],
    health:     f32,
    java_color: i32,
    overlay:    i32,
    flags:      u8,
    has_dim:    bool,
    dim:        i32,
) {
    let clamped = clamp_boss_health(health);
    let idx = find_bossbar_sync_idx(boss_uuid);
    if idx >= 0 {
        g_bossbar_sync_cache[idx].active = true;
        g_bossbar_sync_cache[idx].health_ratio = clamped;
        boss_title_copy(g_bossbar_sync_cache[idx].title, title);
        g_bossbar_sync_cache[idx].java_color = java_color;
        g_bossbar_sync_cache[idx].overlay = overlay;
        g_bossbar_sync_cache[idx].flags = flags;
        g_bossbar_sync_cache[idx].has_dim = has_dim;
        g_bossbar_sync_cache[idx].dim = dim;
        return;
    }
    let free_idx = find_inactive_bossbar_sync_idx();
    if free_idx >= 0 {
        g_bossbar_sync_cache[free_idx].active = true;
        g_bossbar_sync_cache[free_idx].uuid = boss_uuid;
        g_bossbar_sync_cache[free_idx].health_ratio = clamped;
        boss_title_copy(g_bossbar_sync_cache[free_idx].title, title);
        g_bossbar_sync_cache[free_idx].java_color = java_color;
        g_bossbar_sync_cache[free_idx].overlay = overlay;
        g_bossbar_sync_cache[free_idx].flags = flags;
        g_bossbar_sync_cache[free_idx].has_dim = has_dim;
        g_bossbar_sync_cache[free_idx].dim = dim;
        return;
    }
    if g_bossbar_sync_cache.len >= BOSS_SYNC_MAX_ENTRIES {
        return;
    }
    var entry = BossBarSyncEntry {
        active:       true,
        uuid:         boss_uuid,
        health_ratio: clamped,
        java_color:   java_color,
        overlay:      overlay,
        flags:        flags,
        has_dim:      has_dim,
        dim:          dim,
    };
    boss_title_copy(entry.title, title);
    g_bossbar_sync_cache.push(entry);
}

fn upsert_bossbar_sync(
    boss_uuid:  u8[16],
    title:      const u8[:],
    health:     f32,
    java_color: i32,
    overlay:    i32,
    flags:      u8,
) {
    upsert_bossbar_sync_dim(boss_uuid, title, health, java_color, overlay, flags, false, 0);
}

fn mark_bossbar_sync_removed(boss_uuid: u8[16]) {
    let idx = find_bossbar_sync_idx(boss_uuid);
    if idx >= 0 {
        g_bossbar_sync_cache[idx].active = false;
        g_bossbar_sync_cache[idx].health_ratio = -1.0;
        g_bossbar_sync_cache[idx].title.clear();
        g_bossbar_sync_cache[idx].java_color = -1;
        g_bossbar_sync_cache[idx].overlay = -1;
        g_bossbar_sync_cache[idx].flags = 0;
        g_bossbar_sync_cache[idx].has_dim = false;
        g_bossbar_sync_cache[idx].dim = 0;
    }
}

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
    if !is_finite(h) || h < 0.0 { return 0.0; }
    if h > 1.0 { return 1.0; }
    return h;
}

fn xpbb_clamp_java_color(java_color: i32) -> i32 {
    if java_color < 0 || java_color > JAVA_BOSS_COLOR_WHITE { return JAVA_BOSS_COLOR_PURPLE; }
    return java_color;
}

fn xpbb_clamp_overlay(overlay: i32) -> i32 {
    if overlay < 0 || overlay > 4 { return 0; }
    return overlay;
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
    _cboss_jbody_buf.clear();
    for i in 16 { _cboss_jbody_buf.push(boss_uuid[i]); }
    codec::write_i32(_cboss_jbody_buf, JAVA_BOSS_ACT_ADD);
    write_java_nbt_string_component(_cboss_jbody_buf, title);
    binary::write_f32be(_cboss_jbody_buf, clamp_boss_health(health));
    codec::write_i32(_cboss_jbody_buf, xpbb_clamp_java_color(java_color));
    codec::write_i32(_cboss_jbody_buf, xpbb_clamp_overlay(overlay));
    _cboss_jbody_buf.push(flags);
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, _cboss_jbody_buf);
}

fn encode_java_boss_remove(out: u8[>..]&, boss_uuid: u8[16]) {
    _cboss_jbody_buf.clear();
    for i in 16 { _cboss_jbody_buf.push(boss_uuid[i]); }
    codec::write_i32(_cboss_jbody_buf, JAVA_BOSS_ACT_REMOVE);
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, _cboss_jbody_buf);
}

fn encode_java_boss_update_health(out: u8[>..]&, boss_uuid: u8[16], health: f32) {
    _cboss_jbody_buf.clear();
    for i in 16 { _cboss_jbody_buf.push(boss_uuid[i]); }
    codec::write_i32(_cboss_jbody_buf, JAVA_BOSS_ACT_UPDATE_HEALTH);
    binary::write_f32be(_cboss_jbody_buf, clamp_boss_health(health));
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, _cboss_jbody_buf);
}

fn encode_java_boss_update_title(out: u8[>..]&, boss_uuid: u8[16], title: const u8[:]) {
    _cboss_jbody_buf.clear();
    for i in 16 { _cboss_jbody_buf.push(boss_uuid[i]); }
    codec::write_i32(_cboss_jbody_buf, JAVA_BOSS_ACT_UPDATE_TITLE);
    write_java_nbt_string_component(_cboss_jbody_buf, title);
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, _cboss_jbody_buf);
}

fn encode_java_boss_update_style(out: u8[>..]&, boss_uuid: u8[16], java_color: i32, overlay: i32) {
    _cboss_jbody_buf.clear();
    for i in 16 { _cboss_jbody_buf.push(boss_uuid[i]); }
    codec::write_i32(_cboss_jbody_buf, JAVA_BOSS_ACT_UPDATE_STYLE);
    codec::write_i32(_cboss_jbody_buf, xpbb_clamp_java_color(java_color));
    codec::write_i32(_cboss_jbody_buf, xpbb_clamp_overlay(overlay));
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, _cboss_jbody_buf);
}

fn encode_java_boss_update_properties(out: u8[>..]&, boss_uuid: u8[16], flags: u8) {
    _cboss_jbody_buf.clear();
    for i in 16 { _cboss_jbody_buf.push(boss_uuid[i]); }
    codec::write_i32(_cboss_jbody_buf, JAVA_BOSS_ACT_UPDATE_PROPERTIES);
    _cboss_jbody_buf.push(flags);
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, _cboss_jbody_buf);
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
    _cboss_bbody_buf.clear();
    codec::write_zigzag64(_cboss_bbody_buf, actor_id);
    codec::write_u32(_cboss_bbody_buf, event_type as! u32);
    codec::write_string(_cboss_bbody_buf, name);
    codec::write_string(_cboss_bbody_buf, name);
    binary::write_f32le(_cboss_bbody_buf, clamp_boss_health(health));
    codec::write_u32(_cboss_bbody_buf, bedrock_color as! u32);
    codec::write_u32(_cboss_bbody_buf, xpbb_clamp_overlay(overlay) as! u32);
    bedrock_packets::wrap_game_batch(out, bedrock_packets::PK_BOSS_EVENT, _cboss_bbody_buf);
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
    let clamped = clamp_boss_health(health);
    _cboss_jpkt_buf.clear();
    encode_java_boss_add(_cboss_jpkt_buf, boss_uuid, title, clamped, java_color, overlay, flags);
    java_proto::broadcast_play(jsrv, _cboss_jpkt_buf);

    _cboss_bpkt_buf.clear();
    encode_bedrock_boss_event(
        _cboss_bpkt_buf,
        boss_actor_id,
        bedrock_packets::BOSS_EVENT_ADD,
        title,
        clamped,
        java_boss_color_to_bedrock(java_color),
        overlay,
    );
    bedrock_proto::broadcast_game_packet(bsrv, _cboss_bpkt_buf);
    upsert_bossbar_sync(boss_uuid, title, clamped, java_color, overlay, flags);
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
    let clamped = clamp_boss_health(health);
    let idx = find_bossbar_sync_idx(boss_uuid);
    if idx >= 0 && g_bossbar_sync_cache[idx].active && !boss_health_changed(clamped, g_bossbar_sync_cache[idx].health_ratio) {
        return;
    }

    _cboss_jpkt_buf.clear();
    encode_java_boss_update_health(_cboss_jpkt_buf, boss_uuid, clamped);
    java_proto::broadcast_play(jsrv, _cboss_jpkt_buf);

    _cboss_bpkt_buf.clear();
    encode_bedrock_boss_event(
        _cboss_bpkt_buf,
        boss_actor_id,
        bedrock_packets::BOSS_EVENT_UPDATE_PERCENT,
        title,
        clamped,
        java_boss_color_to_bedrock(java_color),
        overlay,
    );
    bedrock_proto::broadcast_game_packet(bsrv, _cboss_bpkt_buf);
    if idx >= 0 {
        g_bossbar_sync_cache[idx].health_ratio = clamped;
    }
}

fn broadcast_bossbar_update_title(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
    title:         const u8[:],
) {
    let idx = find_bossbar_sync_idx(boss_uuid);
    if idx >= 0 && g_bossbar_sync_cache[idx].active && boss_title_eq(g_bossbar_sync_cache[idx].title, title) {
        return;
    }

    _cboss_jpkt_buf.clear();
    encode_java_boss_update_title(_cboss_jpkt_buf, boss_uuid, title);
    java_proto::broadcast_play(jsrv, _cboss_jpkt_buf);

    _cboss_bpkt_buf.clear();
    bedrock_packets::encode_boss_event_update_name(_cboss_bpkt_buf, boss_actor_id, title);
    bedrock_proto::broadcast_game_packet(bsrv, _cboss_bpkt_buf);
    if idx >= 0 {
        boss_title_copy(g_bossbar_sync_cache[idx].title, title);
    }
}

fn broadcast_bossbar_update_style(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
    title:         const u8[:],
    health:        f32,
    java_color:    i32,
    overlay:       i32,
) {
    let idx = find_bossbar_sync_idx(boss_uuid);
    if idx >= 0 && g_bossbar_sync_cache[idx].active
        && g_bossbar_sync_cache[idx].java_color == java_color
        && g_bossbar_sync_cache[idx].overlay == overlay {
        return;
    }

    _cboss_jpkt_buf.clear();
    encode_java_boss_update_style(_cboss_jpkt_buf, boss_uuid, java_color, overlay);
    java_proto::broadcast_play(jsrv, _cboss_jpkt_buf);

    _cboss_bpkt_buf.clear();
    encode_bedrock_boss_event(
        _cboss_bpkt_buf,
        boss_actor_id,
        BOSS_EVENT_UPDATE_STYLE,
        title,
        clamp_boss_health(health),
        java_boss_color_to_bedrock(java_color),
        overlay,
    );
    bedrock_proto::broadcast_game_packet(bsrv, _cboss_bpkt_buf);
    if idx >= 0 {
        g_bossbar_sync_cache[idx].java_color = java_color;
        g_bossbar_sync_cache[idx].overlay = overlay;
    }
}

fn broadcast_bossbar_update_properties(
    jsrv:      java_proto::Server&,
    boss_uuid: u8[16],
    flags:     u8,
) {
    let idx = find_bossbar_sync_idx(boss_uuid);
    if idx >= 0 && g_bossbar_sync_cache[idx].active && g_bossbar_sync_cache[idx].flags == flags {
        return;
    }

    _cboss_jpkt_buf.clear();
    encode_java_boss_update_properties(_cboss_jpkt_buf, boss_uuid, flags);
    java_proto::broadcast_play(jsrv, _cboss_jpkt_buf);
    if idx >= 0 {
        g_bossbar_sync_cache[idx].flags = flags;
    }
}

fn broadcast_bossbar_sync(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
    title:         const u8[:],
    health:        f32,
    java_color:    i32,
    overlay:       i32,
    flags:         u8,
) -> i32 {
    let clamped = clamp_boss_health(health);
    let idx = find_bossbar_sync_idx(boss_uuid);
    if idx < 0 || !g_bossbar_sync_cache[idx].active {
        broadcast_bossbar_add(jsrv, bsrv, boss_uuid, boss_actor_id, title, clamped, java_color, overlay, flags);
        return 1;
    }
    var emitted: i32 = 0;
    if boss_health_changed(clamped, g_bossbar_sync_cache[idx].health_ratio) {
        broadcast_bossbar_update_health(jsrv, bsrv, boss_uuid, boss_actor_id, title, clamped, java_color, overlay);
        emitted++;
    }
    if !boss_title_eq(g_bossbar_sync_cache[idx].title, title) {
        broadcast_bossbar_update_title(jsrv, bsrv, boss_uuid, boss_actor_id, title);
        emitted++;
    }
    if g_bossbar_sync_cache[idx].java_color != java_color || g_bossbar_sync_cache[idx].overlay != overlay {
        broadcast_bossbar_update_style(jsrv, bsrv, boss_uuid, boss_actor_id, title, clamped, java_color, overlay);
        emitted++;
    }
    if g_bossbar_sync_cache[idx].flags != flags {
        broadcast_bossbar_update_properties(jsrv, boss_uuid, flags);
        emitted++;
    }
    return emitted;
}

fn broadcast_bossbar_remove(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
) {
    _cboss_jpkt_buf.clear();
    encode_java_boss_remove(_cboss_jpkt_buf, boss_uuid);
    java_proto::broadcast_play(jsrv, _cboss_jpkt_buf);

    _cboss_bpkt_buf.clear();
    encode_bedrock_boss_event(_cboss_bpkt_buf, boss_actor_id, bedrock_packets::BOSS_EVENT_REMOVE, "", 0.0, 0, 0);
    bedrock_proto::broadcast_game_packet(bsrv, _cboss_bpkt_buf);
    mark_bossbar_sync_removed(boss_uuid);
}

// Dimension-scoped bossbar siblings for entity/raid bars (Ender Dragon in DIM_END,
// Wither in entity dim, raids in village dim). Legacy un-dimmed helpers above stay
// intact for global Vanilla `/bossbar` command bars.
fn broadcast_bossbar_add_dim(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    pmgr:          player::Manager&,
    dim:           i32,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
    title:         const u8[:],
    health:        f32,
    java_color:    i32,
    overlay:       i32,
    flags:         u8,
) {
    let clamped = clamp_boss_health(health);
    _cboss_jpkt_buf.clear();
    encode_java_boss_add(_cboss_jpkt_buf, boss_uuid, title, clamped, java_color, overlay, flags);
    java_proto::broadcast_play_dim(jsrv, pmgr, dim, _cboss_jpkt_buf);

    _cboss_bpkt_buf.clear();
    encode_bedrock_boss_event(
        _cboss_bpkt_buf,
        boss_actor_id,
        bedrock_packets::BOSS_EVENT_ADD,
        title,
        clamped,
        java_boss_color_to_bedrock(java_color),
        overlay,
    );
    bedrock_proto::broadcast_game_packet_dim(bsrv, dim, _cboss_bpkt_buf);
    upsert_bossbar_sync_dim(boss_uuid, title, clamped, java_color, overlay, flags, true, dim);
}

fn broadcast_bossbar_update_health_dim(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    pmgr:          player::Manager&,
    dim:           i32,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
    title:         const u8[:],
    health:        f32,
    java_color:    i32,
    overlay:       i32,
) {
    let clamped = clamp_boss_health(health);
    let idx = find_bossbar_sync_idx(boss_uuid);
    if idx >= 0 && g_bossbar_sync_cache[idx].active && !boss_health_changed(clamped, g_bossbar_sync_cache[idx].health_ratio) {
        return;
    }

    _cboss_jpkt_buf.clear();
    encode_java_boss_update_health(_cboss_jpkt_buf, boss_uuid, clamped);
    java_proto::broadcast_play_dim(jsrv, pmgr, dim, _cboss_jpkt_buf);

    _cboss_bpkt_buf.clear();
    encode_bedrock_boss_event(
        _cboss_bpkt_buf,
        boss_actor_id,
        bedrock_packets::BOSS_EVENT_UPDATE_PERCENT,
        title,
        clamped,
        java_boss_color_to_bedrock(java_color),
        overlay,
    );
    bedrock_proto::broadcast_game_packet_dim(bsrv, dim, _cboss_bpkt_buf);
    if idx >= 0 {
        g_bossbar_sync_cache[idx].health_ratio = clamped;
    }
}

fn broadcast_bossbar_update_title_dim(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    pmgr:          player::Manager&,
    dim:           i32,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
    title:         const u8[:],
) {
    let idx = find_bossbar_sync_idx(boss_uuid);
    if idx >= 0 && g_bossbar_sync_cache[idx].active && boss_title_eq(g_bossbar_sync_cache[idx].title, title) {
        return;
    }

    _cboss_jpkt_buf.clear();
    encode_java_boss_update_title(_cboss_jpkt_buf, boss_uuid, title);
    java_proto::broadcast_play_dim(jsrv, pmgr, dim, _cboss_jpkt_buf);

    _cboss_bpkt_buf.clear();
    bedrock_packets::encode_boss_event_update_name(_cboss_bpkt_buf, boss_actor_id, title);
    bedrock_proto::broadcast_game_packet_dim(bsrv, dim, _cboss_bpkt_buf);
    if idx >= 0 {
        boss_title_copy(g_bossbar_sync_cache[idx].title, title);
    }
}

fn broadcast_bossbar_update_style_dim(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    pmgr:          player::Manager&,
    dim:           i32,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
    title:         const u8[:],
    health:        f32,
    java_color:    i32,
    overlay:       i32,
) {
    let idx = find_bossbar_sync_idx(boss_uuid);
    if idx >= 0 && g_bossbar_sync_cache[idx].active
        && g_bossbar_sync_cache[idx].java_color == java_color
        && g_bossbar_sync_cache[idx].overlay == overlay {
        return;
    }

    _cboss_jpkt_buf.clear();
    encode_java_boss_update_style(_cboss_jpkt_buf, boss_uuid, java_color, overlay);
    java_proto::broadcast_play_dim(jsrv, pmgr, dim, _cboss_jpkt_buf);

    _cboss_bpkt_buf.clear();
    encode_bedrock_boss_event(
        _cboss_bpkt_buf,
        boss_actor_id,
        BOSS_EVENT_UPDATE_STYLE,
        title,
        clamp_boss_health(health),
        java_boss_color_to_bedrock(java_color),
        overlay,
    );
    bedrock_proto::broadcast_game_packet_dim(bsrv, dim, _cboss_bpkt_buf);
    if idx >= 0 {
        g_bossbar_sync_cache[idx].java_color = java_color;
        g_bossbar_sync_cache[idx].overlay = overlay;
    }
}

fn broadcast_bossbar_update_properties_dim(
    jsrv:      java_proto::Server&,
    pmgr:      player::Manager&,
    dim:       i32,
    boss_uuid: u8[16],
    flags:     u8,
) {
    let idx = find_bossbar_sync_idx(boss_uuid);
    if idx >= 0 && g_bossbar_sync_cache[idx].active && g_bossbar_sync_cache[idx].flags == flags {
        return;
    }

    _cboss_jpkt_buf.clear();
    encode_java_boss_update_properties(_cboss_jpkt_buf, boss_uuid, flags);
    java_proto::broadcast_play_dim(jsrv, pmgr, dim, _cboss_jpkt_buf);
    if idx >= 0 {
        g_bossbar_sync_cache[idx].flags = flags;
    }
}

fn broadcast_bossbar_sync_dim(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    pmgr:          player::Manager&,
    dim:           i32,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
    title:         const u8[:],
    health:        f32,
    java_color:    i32,
    overlay:       i32,
    flags:         u8,
) -> i32 {
    let clamped = clamp_boss_health(health);
    let idx = find_bossbar_sync_idx(boss_uuid);
    if idx < 0 || !g_bossbar_sync_cache[idx].active {
        broadcast_bossbar_add_dim(jsrv, bsrv, pmgr, dim, boss_uuid, boss_actor_id, title, clamped, java_color, overlay, flags);
        return 1;
    }
    if g_bossbar_sync_cache[idx].has_dim && g_bossbar_sync_cache[idx].dim != dim {
        let old_dim = g_bossbar_sync_cache[idx].dim;
        broadcast_bossbar_remove_dim(jsrv, bsrv, pmgr, old_dim, boss_uuid, boss_actor_id);
        broadcast_bossbar_add_dim(jsrv, bsrv, pmgr, dim, boss_uuid, boss_actor_id, title, clamped, java_color, overlay, flags);
        return 2;
    }
    if !g_bossbar_sync_cache[idx].has_dim {
        broadcast_bossbar_remove(jsrv, bsrv, boss_uuid, boss_actor_id);
        broadcast_bossbar_add_dim(jsrv, bsrv, pmgr, dim, boss_uuid, boss_actor_id, title, clamped, java_color, overlay, flags);
        return 2;
    }
    var emitted: i32 = 0;
    if boss_health_changed(clamped, g_bossbar_sync_cache[idx].health_ratio) {
        broadcast_bossbar_update_health_dim(jsrv, bsrv, pmgr, dim, boss_uuid, boss_actor_id, title, clamped, java_color, overlay);
        emitted++;
    }
    if !boss_title_eq(g_bossbar_sync_cache[idx].title, title) {
        broadcast_bossbar_update_title_dim(jsrv, bsrv, pmgr, dim, boss_uuid, boss_actor_id, title);
        emitted++;
    }
    if g_bossbar_sync_cache[idx].java_color != java_color || g_bossbar_sync_cache[idx].overlay != overlay {
        broadcast_bossbar_update_style_dim(jsrv, bsrv, pmgr, dim, boss_uuid, boss_actor_id, title, clamped, java_color, overlay);
        emitted++;
    }
    if g_bossbar_sync_cache[idx].flags != flags {
        broadcast_bossbar_update_properties_dim(jsrv, pmgr, dim, boss_uuid, flags);
        emitted++;
    }
    return emitted;
}

fn broadcast_bossbar_remove_dim(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    pmgr:          player::Manager&,
    dim:           i32,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
) {
    _cboss_jpkt_buf.clear();
    encode_java_boss_remove(_cboss_jpkt_buf, boss_uuid);
    java_proto::broadcast_play_dim(jsrv, pmgr, dim, _cboss_jpkt_buf);

    _cboss_bpkt_buf.clear();
    encode_bedrock_boss_event(_cboss_bpkt_buf, boss_actor_id, bedrock_packets::BOSS_EVENT_REMOVE, "", 0.0, 0, 0);
    bedrock_proto::broadcast_game_packet_dim(bsrv, dim, _cboss_bpkt_buf);
    mark_bossbar_sync_removed(boss_uuid);
}
