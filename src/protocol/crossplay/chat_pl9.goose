// PL9 Domain Store -> Java 26.3 (777) & Bedrock 26.66 (2225) Protocol Sync
// (/title, /playsound, /stopsound, /particle, /scoreboard, /bossbar, /worldborder).
namespace crossplay;

import std;
import binary;
import protocol.codec;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.crossplay.chat_ui;
import protocol.crossplay.chat_bossbar;
import entity.player;
import command.handlers.player_meta;
import command.handlers.world_blocks;

const DEFAULT_WORLDBORDER_DIAMETER: f64 = 59999968.0;
const DEFAULT_WORLDBORDER_WARN_D:   i32 = 5;
const DEFAULT_WORLDBORDER_WARN_T:   i32 = 15;
const PL9_BOSS_ACTOR_ID_BASE:       i64 = 900000;

struct Pl9SyncedObjective {
    name:         u8[..128] = "",
    display_name: u8[..128] = "",
}

struct Pl9SyncedScore {
    scoreboard_id: i64      = 0,
    holder:        u8[..64] = "",
    objective:     u8[..64] = "",
    value:         i32      = 0,
}

struct Pl9TrackedBossbar {
    id:       u8[..64] = "",
    uuid:     u8[16]   = [0; 16],
    actor_id: i64      = 0,
}

var g_pl9_last_obj_len:       i64                     = 0;
var g_pl9_last_score_len:     i64                     = 0;
var g_pl9_last_score_rev:     u64                     = 0;
var g_pl9_last_boss_len:      i64                     = 0;
var g_pl9_last_boss_rev:      i64                     = 0;
var g_pl9_last_sidebar:       u8[>..]                 = [];
var g_pl9_last_list:          u8[>..]                 = [];
var g_pl9_last_belowname:     u8[>..]                 = [];
var g_pl9_synced_objs:        Pl9SyncedObjective[>..] = [];
var g_pl9_synced_scores:      Pl9SyncedScore[>..]     = [];
var g_pl9_next_score_id:      i64                     = 1;
var g_pl9_tracked_bossbars:   Pl9TrackedBossbar[>..]  = [];
var g_pl9_next_boss_actor_id: i64                     = PL9_BOSS_ACTOR_ID_BASE;
var g_pl9_last_wb_cx:         f64                     = 0.0;
var g_pl9_last_wb_cz:         f64                     = 0.0;
var g_pl9_last_wb_diam:       f64                     = DEFAULT_WORLDBORDER_DIAMETER;
var g_pl9_last_wb_warn_d:     i32                     = DEFAULT_WORLDBORDER_WARN_D;
var g_pl9_last_wb_warn_t:     i32                     = DEFAULT_WORLDBORDER_WARN_T;
var g_pl9_java_pkt:           u8[>..]                 = [];
var g_pl9_java_body:          u8[>..]                 = [];
var g_pl9_bed_pkt:            u8[>..]                 = [];

fn reset_pl9_protocol_sync() {
    reset_scoreboard_sync_cache();
    reset_bossbar_sync_cache();
    g_pl9_last_obj_len = 0;
    g_pl9_last_score_len = 0;
    g_pl9_last_score_rev = 0;
    g_pl9_last_boss_len = 0;
    g_pl9_last_boss_rev = 0;
    g_pl9_last_sidebar.clear();
    g_pl9_last_list.clear();
    g_pl9_last_belowname.clear();
    g_pl9_synced_objs.clear();
    g_pl9_synced_scores.clear();
    g_pl9_next_score_id = 1;
    g_pl9_tracked_bossbars.clear();
    g_pl9_next_boss_actor_id = PL9_BOSS_ACTOR_ID_BASE;
    g_pl9_last_wb_cx = 0.0;
    g_pl9_last_wb_cz = 0.0;
    g_pl9_last_wb_diam = DEFAULT_WORLDBORDER_DIAMETER;
    g_pl9_last_wb_warn_d = DEFAULT_WORLDBORDER_WARN_D;
    g_pl9_last_wb_warn_t = DEFAULT_WORLDBORDER_WARN_T;
    g_pl9_java_pkt.clear();
    g_pl9_java_body.clear();
    g_pl9_bed_pkt.clear();
}

fn xpp9_clamp_nonneg_i32(v: i32) -> i32 {
    return if v < 0 { 0 } else { v };
}

fn xpp9_finite_f32(v: f64) -> f32 {
    return if is_finite(v) { v as f32 } else { 0.0 };
}

fn xpp9_finite_nonneg_f32(v: f32) -> f32 {
    return if is_finite(v) && v >= 0.0 { v } else { 0.0 };
}

fn xpp9_finite_pos_f32(v: f32, fallback: f32) -> f32 {
    return if is_finite(v) && v > 0.0 { v } else { fallback };
}

fn pl9_bytes_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn pl9_ascii_lower(c: u8) -> u8 {
    return if c >= 'A' && c <= 'Z' { c + 32 } else { c };
}

fn pl9_eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if pl9_ascii_lower(a[i]) != pl9_ascii_lower(b[i]) { return false; }
    }
    return true;
}

fn pl9_copy_dyn(dst: u8[>..]&, src: const u8[:]) {
    dst.clear();
    for i in src.len { dst.push(src[i]); }
}

fn pl9_copy_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    for i in src.len {
        if i < 64 { dst.push(src[i]); }
    }
}

fn pl9_copy_128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    for i in src.len {
        if i < 128 { dst.push(src[i]); }
    }
}

fn pl9_find_store_obj(name: const u8[:]) -> i64 {
    for i in command::g_pl9_store.objectives.len {
        if pl9_bytes_eq(command::g_pl9_store.objectives[i].name, name) { return i; }
    }
    return -1;
}

fn pl9_find_synced_obj(name: const u8[:]) -> i64 {
    for i in g_pl9_synced_objs.len {
        if pl9_bytes_eq(g_pl9_synced_objs[i].name, name) { return i; }
    }
    return -1;
}

fn pl9_find_store_score(holder: const u8[:], objective: const u8[:]) -> i64 {
    for i in command::g_pl9_store.scores.len {
        if pl9_bytes_eq(command::g_pl9_store.scores[i].holder, holder)
            && pl9_bytes_eq(command::g_pl9_store.scores[i].objective, objective) {
            return i;
        }
    }
    return -1;
}

fn pl9_find_synced_score(holder: const u8[:], objective: const u8[:]) -> i64 {
    for i in g_pl9_synced_scores.len {
        if pl9_bytes_eq(g_pl9_synced_scores[i].holder, holder)
            && pl9_bytes_eq(g_pl9_synced_scores[i].objective, objective) {
            return i;
        }
    }
    return -1;
}

fn pl9_find_store_bossbar(id: const u8[:]) -> i64 {
    for i in command::g_pl9_store.bossbars.len {
        if pl9_bytes_eq(command::g_pl9_store.bossbars[i].id, id) { return i; }
    }
    return -1;
}

fn pl9_get_or_alloc_boss_actor_id(id: const u8[:], uuid: u8[16]) -> i64 {
    for i in g_pl9_tracked_bossbars.len {
        if pl9_bytes_eq(g_pl9_tracked_bossbars[i].id, id) {
            return g_pl9_tracked_bossbars[i].actor_id;
        }
    }
    let aid = g_pl9_next_boss_actor_id;
    g_pl9_next_boss_actor_id++;
    var rec = Pl9TrackedBossbar { uuid: uuid, actor_id: aid };
    pl9_copy_64(rec.id, id);
    g_pl9_tracked_bossbars.push(rec);
    return aid;
}

fn pl9_viewer_mask_allows(mask: u64, player_idx: i64) -> bool {
    return player_idx >= 0 && player_idx < 64 && (mask & ((1 as u64) << (player_idx as u64))) != 0;
}

fn pl9_viewer_allows_high_idx(viewers: const u8[:], username: const u8[:]) -> bool {
    return viewers.len == 0 || pl9_bytes_eq(viewers, "@a") || pl9_eq_ci(username, viewers);
}

fn pl9_player_in_particle_range(
    px:    f64,
    py:    f64,
    pz:    f64,
    ex:    f64,
    ey:    f64,
    ez:    f64,
    force: bool,
) -> bool {
    if !is_finite(px) || !is_finite(py) || !is_finite(pz)
        || !is_finite(ex) || !is_finite(ey) || !is_finite(ez) {
        return false;
    }
    let max_dist_sq: f64 = if force { 512.0 * 512.0 } else { 32.0 * 32.0 };
    let ddx = px - ex;
    let ddy = py - ey;
    let ddz = pz - ez;
    return ddx * ddx + ddy * ddy + ddz * ddz <= max_dist_sq;
}

fn pl9_boss_color_id(name: const u8[:]) -> i32 {
    if name == "pink" { return 0; }
    if name == "blue" { return 1; }
    if name == "red" { return 2; }
    if name == "green" { return 3; }
    if name == "yellow" { return 4; }
    if name == "purple" { return 5; }
    return 6; // white
}

fn pl9_boss_style_id(name: const u8[:]) -> i32 {
    if name == "notched_6" { return 1; }
    if name == "notched_10" { return 2; }
    if name == "notched_12" { return 3; }
    if name == "notched_20" { return 4; }
    return 0; // progress
}

fn pl9_sound_source_id(name: const u8[:]) -> i32 {
    if name == "music" { return 1; }
    if name == "record" { return 2; }
    if name == "weather" { return 3; }
    if name == "block" { return 4; }
    if name == "hostile" { return 5; }
    if name == "neutral" { return 6; }
    if name == "player" { return 7; }
    if name == "ambient" { return 8; }
    if name == "voice" { return 9; }
    return 0; // master
}

fn pl9_boss_uuid(id: const u8[:]) -> u8[16] {
    var u: u8[16] = [0; 16];
    for i in id.len {
        let idx = i % 16;
        u[idx] = u[idx] ^ id[i];
    }
    u[6] = (u[6] & 0x0F) | 0x30;
    u[8] = (u[8] & 0x3F) | 0x80;
    return u;
}

fn pl9_map_java_particle_to_bedrock(name: const u8[:]) -> const u8[:] {
    if name == "minecraft:flame" || name == "flame" { return "minecraft:basic_flame_particle"; }
    if name == "minecraft:smoke" || name == "smoke" { return "minecraft:basic_smoke_particle"; }
    if name == "minecraft:heart" || name == "heart" { return "minecraft:heart_particle"; }
    if name == "minecraft:crit" || name == "crit" { return "minecraft:critical_hit_emitter"; }
    if name == "minecraft:portal" || name == "portal" { return "minecraft:basic_portal_particle"; }
    if name == "minecraft:explosion" || name == "explosion" { return "minecraft:huge_explosion_emitter"; }
    if name == "minecraft:lava" || name == "lava" { return "minecraft:lava_particle"; }
    if name == "minecraft:happy_villager" || name == "happy_villager" { return "minecraft:villager_happy"; }
    if name == "minecraft:angry_villager" || name == "angry_villager" { return "minecraft:villager_angry"; }
    if name == "minecraft:note" || name == "note" { return "minecraft:note_particle"; }
    if name == "minecraft:enchant" || name == "enchant" { return "minecraft:enchanting_table_particle"; }
    if name == "minecraft:end_rod" || name == "end_rod" { return "minecraft:endrod"; }
    if name == "minecraft:campfire_cosy_smoke" || name == "campfire_cosy_smoke" { return "minecraft:campfire_smoke_particle"; }
    return name;
}

fn pl9_map_java_sound_to_bedrock(sound: const u8[:]) -> const u8[:] {
    if sound == "minecraft:entity.experience_orb.pickup" || sound == "entity.experience_orb.pickup" { return "random.orb"; }
    if sound == "minecraft:entity.player.levelup" || sound == "entity.player.levelup" { return "random.levelup"; }
    if sound == "minecraft:entity.generic.explode" || sound == "entity.generic.explode" { return "random.explode"; }
    if sound == "minecraft:block.anvil.land" || sound == "block.anvil.land" { return "random.anvil_land"; }
    if sound == "minecraft:ui.button.click" || sound == "ui.button.click" { return "random.click"; }
    return sound;
}

fn pl9_target_matches(target: const u8[:], username: const u8[:]) -> bool {
    return target.len == 0 || pl9_bytes_eq(target, "@a") || pl9_eq_ci(username, target);
}

fn pl9_send_java_targeted(jsrv: java_proto::Server&, pmgr: player::Manager&, target: const u8[:], pkt: const u8[:]) {
    if target.len == 0 || pl9_bytes_eq(target, "@a") {
        java_proto::broadcast_play(jsrv, pkt);
        return;
    }
    for ci in jsrv.conns.len {
        let c .= jsrv.conns[ci];
        if c.fd >= 0 && c.state == java_proto::ConnState.Play
            && c.player_idx >= 0 && c.player_idx < pmgr.players.len
            && pl9_target_matches(target, pmgr.players[c.player_idx].username) {
            java_proto::send_conn(c, pkt);
        }
    }
}

fn pl9_send_bedrock_targeted(bsrv: bedrock_proto::Server&, pmgr: player::Manager&, target: const u8[:], pkt: const u8[:]) {
    if target.len == 0 || pl9_bytes_eq(target, "@a") {
        bedrock_proto::broadcast_game_packet(bsrv, pkt);
        return;
    }
    for pi in bsrv.peers.len {
        if bsrv.peers[pi].active && bsrv.peers[pi].spawned && bsrv.peers[pi].port > 0 {
            let pidx = bsrv.peers[pi].player_idx;
            if pidx >= 0 && pidx < pmgr.players.len && pl9_target_matches(target, pmgr.players[pidx].username) {
                bedrock_proto::send_reliable(bsrv, pi, pkt);
            }
        }
    }
}

fn pl9_sync_titles_targeted(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&, has_pmgr: bool, pmgr: player::Manager&) -> i32 {
    var emitted: i32 = 0;

    // 1. /title & /actionbar events (preserves prior /title times; filters by ev.target when pmgr available)
    if command::g_pl9_store.title_events.len > 0 {
        for ev in command::g_pl9_store.title_events {
            let is_targeted = has_pmgr && ev.target.len > 0 && !pl9_bytes_eq(ev.target, "@a");
            let fade_in = xpp9_clamp_nonneg_i32(ev.fade_in);
            let stay = xpp9_clamp_nonneg_i32(ev.stay);
            let fade_out = xpp9_clamp_nonneg_i32(ev.fade_out);
            if ev.kind == "actionbar" {
                if is_targeted {
                    g_pl9_java_pkt.clear();
                    g_pl9_java_body.clear();
                    write_java_nbt_string_component(g_pl9_java_body, ev.text);
                    codec::frame_java_packet(g_pl9_java_pkt, JAVA_CB_PLAY_SET_ACTION_BAR, g_pl9_java_body);
                    pl9_send_java_targeted(jsrv, pmgr, ev.target, g_pl9_java_pkt);
                    g_pl9_bed_pkt.clear();
                    bedrock_packets::encode_set_title(g_pl9_bed_pkt, bedrock_packets::TITLE_ACTIONBAR, ev.text, 0, ACTIONBAR_STAY_TICKS, 0);
                    pl9_send_bedrock_targeted(bsrv, pmgr, ev.target, g_pl9_bed_pkt);
                } else {
                    broadcast_actionbar(jsrv, bsrv, ev.text);
                }
                emitted++;
            } else if ev.kind == "title" {
                g_pl9_java_pkt.clear();
                g_pl9_java_body.clear();
                write_java_nbt_string_component(g_pl9_java_body, ev.text);
                codec::frame_java_packet(g_pl9_java_pkt, JAVA_CB_PLAY_SET_TITLE_TEXT, g_pl9_java_body);
                g_pl9_bed_pkt.clear();
                bedrock_packets::encode_set_title(g_pl9_bed_pkt, bedrock_packets::TITLE_SET_TITLE, ev.text, fade_in, stay, fade_out);
                if is_targeted {
                    pl9_send_java_targeted(jsrv, pmgr, ev.target, g_pl9_java_pkt);
                    pl9_send_bedrock_targeted(bsrv, pmgr, ev.target, g_pl9_bed_pkt);
                } else {
                    java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
                    bedrock_proto::broadcast_game_packet(bsrv, g_pl9_bed_pkt);
                }
                emitted++;
            } else if ev.kind == "subtitle" {
                g_pl9_java_pkt.clear();
                g_pl9_java_body.clear();
                write_java_nbt_string_component(g_pl9_java_body, ev.text);
                codec::frame_java_packet(g_pl9_java_pkt, JAVA_CB_PLAY_SET_SUBTITLE_TEXT, g_pl9_java_body);
                g_pl9_bed_pkt.clear();
                bedrock_packets::encode_set_title(g_pl9_bed_pkt, bedrock_packets::TITLE_SET_SUBTITLE, ev.text, fade_in, stay, fade_out);
                if is_targeted {
                    pl9_send_java_targeted(jsrv, pmgr, ev.target, g_pl9_java_pkt);
                    pl9_send_bedrock_targeted(bsrv, pmgr, ev.target, g_pl9_bed_pkt);
                } else {
                    java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
                    bedrock_proto::broadcast_game_packet(bsrv, g_pl9_bed_pkt);
                }
                emitted++;
            } else if ev.kind == "times" {
                if is_targeted {
                    g_pl9_java_pkt.clear();
                    g_pl9_java_body.clear();
                    binary::write_i32be(g_pl9_java_body, fade_in);
                    binary::write_i32be(g_pl9_java_body, stay);
                    binary::write_i32be(g_pl9_java_body, fade_out);
                    codec::frame_java_packet(g_pl9_java_pkt, JAVA_CB_PLAY_SET_TITLES_ANIMATION, g_pl9_java_body);
                    pl9_send_java_targeted(jsrv, pmgr, ev.target, g_pl9_java_pkt);
                    g_pl9_bed_pkt.clear();
                    bedrock_packets::encode_set_title(g_pl9_bed_pkt, bedrock_packets::TITLE_SET_DURATIONS, "", fade_in, stay, fade_out);
                    pl9_send_bedrock_targeted(bsrv, pmgr, ev.target, g_pl9_bed_pkt);
                } else {
                    broadcast_title(jsrv, bsrv, "", "", fade_in, stay, fade_out);
                }
                emitted++;
            } else if ev.kind == "clear" || ev.kind == "reset" {
                let is_reset = ev.kind == "reset";
                g_pl9_java_pkt.clear();
                java_packets::encode_clear_titles(g_pl9_java_pkt, is_reset);
                g_pl9_bed_pkt.clear();
                let b_act = if is_reset { bedrock_packets::TITLE_RESET } else { bedrock_packets::TITLE_CLEAR };
                bedrock_packets::encode_set_title(g_pl9_bed_pkt, b_act, "", 0, 0, 0);
                if is_targeted {
                    pl9_send_java_targeted(jsrv, pmgr, ev.target, g_pl9_java_pkt);
                    pl9_send_bedrock_targeted(bsrv, pmgr, ev.target, g_pl9_bed_pkt);
                } else {
                    java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
                    bedrock_proto::broadcast_game_packet(bsrv, g_pl9_bed_pkt);
                }
                emitted++;
            }
        }
        command::g_pl9_store.title_events.clear();
    }
    return emitted;
}

fn pl9_sync_titles(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&) -> i32 {
    var dummy = player::Manager {};
    return pl9_sync_titles_targeted(jsrv, bsrv, false, dummy);
}

fn pl9_encode_sound_packets(
    stop:   bool,
    sound:  const u8[:],
    source: const u8[:],
    x:      f64,
    y:      f64,
    z:      f64,
    volume: f32,
    pitch:  f32,
) {
    if stop {
        g_pl9_java_pkt.clear();
        let src_id = if source.len > 0 && source != "*" { pl9_sound_source_id(source) } else { -1 };
        java_packets::encode_stop_sound(g_pl9_java_pkt, src_id, sound);
        g_pl9_bed_pkt.clear();
        let bed_sound = pl9_map_java_sound_to_bedrock(sound);
        bedrock_packets::encode_stop_sound(g_pl9_bed_pkt, bed_sound, sound.len == 0);
    } else {
        let vol = xpp9_finite_nonneg_f32(volume);
        let pit = xpp9_finite_pos_f32(pitch, 1.0);
        g_pl9_java_pkt.clear();
        java_packets::encode_sound(
            g_pl9_java_pkt,
            sound,
            pl9_sound_source_id(source),
            x,
            y,
            z,
            vol,
            pit,
            0,
        );
        g_pl9_bed_pkt.clear();
        let bed_sound = pl9_map_java_sound_to_bedrock(sound);
        bedrock_packets::encode_play_sound(
            g_pl9_bed_pkt,
            bed_sound,
            x as f32,
            y as f32,
            z as f32,
            vol,
            pit,
        );
    }
}

fn pl9_encode_java_particle(
    particle_id: i32,
    force:       bool,
    x:           f64,
    y:           f64,
    z:           f64,
    dx:          f64,
    dy:          f64,
    dz:          f64,
    speed:       f64,
    count:       i32,
) {
    let pid = if particle_id >= 0 { particle_id } else { java_packets::PARTICLE_TYPE_DAMAGE_INDICATOR };
    g_pl9_java_pkt.clear();
    let sp = xpp9_finite_f32(speed);
    java_packets::encode_level_particles_with_override(
        g_pl9_java_pkt,
        pid,
        force,
        force,
        x,
        y,
        z,
        xpp9_finite_f32(dx),
        xpp9_finite_f32(dy),
        xpp9_finite_f32(dz),
        sp,
        sp,
        sp,
        xpp9_clamp_nonneg_i32(count),
    );
}

fn pl9_encode_bedrock_particle(
    world_dim: i32,
    x:         f64,
    y:         f64,
    z:         f64,
    name:      const u8[:],
) {
    let bdim_i32, _ = bedrock_proto::world_dim_to_bedrock_dim(world_dim);
    let bed_name = pl9_map_java_particle_to_bedrock(name);
    g_pl9_bed_pkt.clear();
    bedrock_packets::encode_spawn_particle_effect(
        g_pl9_bed_pkt,
        bdim_i32 as u8,
        -1,
        x as f32,
        y as f32,
        z as f32,
        bed_name,
    );
}

fn pl9_sync_global_state(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&) -> i32 {
    var emitted: i32 = 0;

    // 4. /scoreboard objectives, display slots & scores (Vanilla emits set_objective only for displayed objectives)
    let cur_obj_len = command::g_pl9_store.objectives.len;
    let cur_score_len = command::g_pl9_store.scores.len;
    let cur_score_rev = command::g_pl9_store.score_rev;
    let sidebar_changed = !pl9_bytes_eq(command::g_pl9_store.display_sidebar, g_pl9_last_sidebar);
    let list_changed = !pl9_bytes_eq(command::g_pl9_store.display_list, g_pl9_last_list);
    let below_changed = !pl9_bytes_eq(command::g_pl9_store.display_belowname, g_pl9_last_belowname);
    if cur_score_rev != g_pl9_last_score_rev
        || cur_obj_len != g_pl9_last_obj_len
        || cur_score_len != g_pl9_last_score_len
        || sidebar_changed
        || list_changed
        || below_changed
    {
        var removed_sidebar = false;
        var removed_list = false;
        var removed_below = false;
        var oi: i64 = 0;
        while oi < g_pl9_synced_objs.len {
            if pl9_find_store_obj(g_pl9_synced_objs[oi].name) < 0 {
                if g_pl9_last_sidebar.len > 0 && pl9_bytes_eq(g_pl9_synced_objs[oi].name, g_pl9_last_sidebar) {
                    removed_sidebar = true;
                }
                if g_pl9_last_list.len > 0 && pl9_bytes_eq(g_pl9_synced_objs[oi].name, g_pl9_last_list) {
                    removed_list = true;
                }
                if g_pl9_last_belowname.len > 0 && pl9_bytes_eq(g_pl9_synced_objs[oi].name, g_pl9_last_belowname) {
                    removed_below = true;
                }
                broadcast_scoreboard_remove(jsrv, bsrv, g_pl9_synced_objs[oi].name);
                emitted++;
                let last = g_pl9_synced_objs.len - 1;
                if oi != last { g_pl9_synced_objs[oi] = g_pl9_synced_objs[last]; }
                let _ = g_pl9_synced_objs.pop();
                continue;
            }
            oi++;
        }

        if sidebar_changed && command::g_pl9_store.display_sidebar.len == 0 && !removed_sidebar {
            broadcast_scoreboard_display_slot(jsrv, bsrv, "", "", JAVA_SCORE_SLOT_SIDEBAR, 1);
            emitted++;
        }
        if list_changed && command::g_pl9_store.display_list.len == 0 && !removed_list {
            broadcast_scoreboard_display_slot(jsrv, bsrv, "", "", JAVA_SCORE_SLOT_LIST, 1);
            emitted++;
        }
        if below_changed && command::g_pl9_store.display_belowname.len == 0 && !removed_below {
            broadcast_scoreboard_display_slot(jsrv, bsrv, "", "", JAVA_SCORE_SLOT_BELOWNAME, 1);
            emitted++;
        }

        for obj in command::g_pl9_store.objectives {
            let in_sidebar = pl9_bytes_eq(command::g_pl9_store.display_sidebar, obj.name);
            let in_list = pl9_bytes_eq(command::g_pl9_store.display_list, obj.name);
            let in_below = pl9_bytes_eq(command::g_pl9_store.display_belowname, obj.name);
            if !in_sidebar && !in_list && !in_below { continue; }

            let sidx = pl9_find_synced_obj(obj.name);
            let is_new = sidx < 0;
            let title_changed = !is_new && !pl9_bytes_eq(g_pl9_synced_objs[sidx].display_name, obj.display_name);
            var sent_obj = false;

            if in_sidebar {
                if (is_new || title_changed) && !sent_obj {
                    broadcast_scoreboard_objective(jsrv, bsrv, obj.name, obj.display_name, JAVA_SCORE_SLOT_SIDEBAR, 1);
                    sent_obj = true;
                    emitted++;
                } else if is_new || title_changed || sidebar_changed {
                    broadcast_scoreboard_display_slot(jsrv, bsrv, obj.name, obj.display_name, JAVA_SCORE_SLOT_SIDEBAR, 1);
                    emitted++;
                }
            }
            if in_list {
                if (is_new || title_changed) && !sent_obj {
                    broadcast_scoreboard_objective(jsrv, bsrv, obj.name, obj.display_name, JAVA_SCORE_SLOT_LIST, 1);
                    sent_obj = true;
                    emitted++;
                } else if is_new || title_changed || list_changed {
                    broadcast_scoreboard_display_slot(jsrv, bsrv, obj.name, obj.display_name, JAVA_SCORE_SLOT_LIST, 1);
                    emitted++;
                }
            }
            if in_below {
                if (is_new || title_changed) && !sent_obj {
                    broadcast_scoreboard_objective(jsrv, bsrv, obj.name, obj.display_name, JAVA_SCORE_SLOT_BELOWNAME, 1);
                    sent_obj = true;
                    emitted++;
                } else if is_new || title_changed || below_changed {
                    broadcast_scoreboard_display_slot(jsrv, bsrv, obj.name, obj.display_name, JAVA_SCORE_SLOT_BELOWNAME, 1);
                    emitted++;
                }
            }

            if is_new {
                var rec = Pl9SyncedObjective {};
                pl9_copy_128(rec.name, obj.name);
                pl9_copy_128(rec.display_name, obj.display_name);
                g_pl9_synced_objs.push(rec);
            } else if title_changed {
                pl9_copy_128(g_pl9_synced_objs[sidx].display_name, obj.display_name);
            }
        }
        g_pl9_last_obj_len = cur_obj_len;
        if sidebar_changed { pl9_copy_dyn(g_pl9_last_sidebar, command::g_pl9_store.display_sidebar); }
        if list_changed { pl9_copy_dyn(g_pl9_last_list, command::g_pl9_store.display_list); }
        if below_changed { pl9_copy_dyn(g_pl9_last_belowname, command::g_pl9_store.display_belowname); }

        var ri: i64 = 0;
        while ri < g_pl9_synced_scores.len {
            let obj_synced = pl9_find_synced_obj(g_pl9_synced_scores[ri].objective) >= 0;
            if !obj_synced
                || pl9_find_store_score(g_pl9_synced_scores[ri].holder, g_pl9_synced_scores[ri].objective) < 0 {
                if obj_synced {
                    broadcast_scoreboard_reset_score(
                        jsrv,
                        bsrv,
                        g_pl9_synced_scores[ri].scoreboard_id,
                        g_pl9_synced_scores[ri].objective,
                        g_pl9_synced_scores[ri].holder,
                    );
                    emitted++;
                }
                let last = g_pl9_synced_scores.len - 1;
                if ri != last { g_pl9_synced_scores[ri] = g_pl9_synced_scores[last]; }
                let _ = g_pl9_synced_scores.pop();
                continue;
            }
            ri++;
        }
        for si in command::g_pl9_store.scores.len {
            let sc = command::g_pl9_store.scores[si];
            if pl9_find_synced_obj(sc.objective) < 0 { continue; }
            let idx = pl9_find_synced_score(sc.holder, sc.objective);
            if idx < 0 {
                let sid = g_pl9_next_score_id;
                g_pl9_next_score_id++;
                broadcast_scoreboard_score(jsrv, bsrv, sid, sc.objective, sc.holder, sc.value);
                var rec = Pl9SyncedScore { scoreboard_id: sid, value: sc.value };
                pl9_copy_64(rec.holder, sc.holder);
                pl9_copy_64(rec.objective, sc.objective);
                g_pl9_synced_scores.push(rec);
                emitted++;
            } else if g_pl9_synced_scores[idx].value != sc.value {
                broadcast_scoreboard_score(
                    jsrv,
                    bsrv,
                    g_pl9_synced_scores[idx].scoreboard_id,
                    sc.objective,
                    sc.holder,
                    sc.value,
                );
                g_pl9_synced_scores[idx].value = sc.value;
                emitted++;
            }
        }
        g_pl9_last_score_len = cur_score_len;
        g_pl9_last_score_rev = cur_score_rev;
    }

    // 5. /bossbar records (Vanilla emits boss_event only when visible AND players are subscribed)
    let cur_boss_len = command::g_pl9_store.bossbars.len;
    let cur_boss_rev = command::g_pl9_store.boss_rev;
    if cur_boss_len != g_pl9_last_boss_len || cur_boss_rev != g_pl9_last_boss_rev {
        var ti: i64 = 0;
        while ti < g_pl9_tracked_bossbars.len {
            if pl9_find_store_bossbar(g_pl9_tracked_bossbars[ti].id) < 0 {
                let old_uuid = g_pl9_tracked_bossbars[ti].uuid;
                let old_uid = g_pl9_tracked_bossbars[ti].actor_id;
                let bidx = find_bossbar_sync_idx(old_uuid);
                if bidx >= 0 && g_bossbar_sync_cache[bidx].active {
                    broadcast_bossbar_remove(jsrv, bsrv, old_uuid, old_uid);
                    emitted++;
                }
                let last = g_pl9_tracked_bossbars.len - 1;
                if ti != last { g_pl9_tracked_bossbars[ti] = g_pl9_tracked_bossbars[last]; }
                let _ = g_pl9_tracked_bossbars.pop();
                continue;
            }
            ti++;
        }
        for bi in command::g_pl9_store.bossbars.len {
            let bb = command::g_pl9_store.bossbars[bi];
            let buuid = pl9_boss_uuid(bb.id);
            let b_uid = pl9_get_or_alloc_boss_actor_id(bb.id, buuid);
            let pct: f32 = if bb.max_val > 0 { (bb.value as f32) / bb.max_val } else { 0.0 };
            if bb.visible && bb.has_players {
                emitted += broadcast_bossbar_sync(
                    jsrv,
                    bsrv,
                    buuid,
                    b_uid,
                    bb.name,
                    pct,
                    pl9_boss_color_id(bb.color),
                    pl9_boss_style_id(bb.style),
                    0,
                );
            } else {
                let bidx = find_bossbar_sync_idx(buuid);
                if bidx >= 0 && g_bossbar_sync_cache[bidx].active {
                    broadcast_bossbar_remove(jsrv, bsrv, buuid, b_uid);
                    emitted++;
                }
            }
        }
        g_pl9_last_boss_len = cur_boss_len;
        g_pl9_last_boss_rev = cur_boss_rev;
    }

    // 6. /worldborder state (Java SetBorderSize for size changes, InitializeBorder for other changes)
    let wb = command::g_worldborder;
    if is_finite(wb.center_x) && is_finite(wb.center_z) && is_finite(wb.diameter) && wb.diameter > 0.0 {
        let warn_d = xpp9_clamp_nonneg_i32(wb.warning_dist);
        let warn_t = xpp9_clamp_nonneg_i32(wb.warning_time);
        let wb_other_changed = wb.center_x != g_pl9_last_wb_cx
            || wb.center_z != g_pl9_last_wb_cz
            || warn_d != g_pl9_last_wb_warn_d
            || warn_t != g_pl9_last_wb_warn_t;
        let wb_size_changed = wb.diameter != g_pl9_last_wb_diam;
        if wb_other_changed || wb_size_changed {
            g_pl9_java_pkt.clear();
            if wb_size_changed && !wb_other_changed {
                java_packets::encode_set_border_size(g_pl9_java_pkt, wb.diameter);
            } else {
                java_packets::encode_initialize_border(
                    g_pl9_java_pkt,
                    wb.center_x,
                    wb.center_z,
                    wb.diameter,
                    warn_d,
                    warn_t,
                );
                if wb_size_changed {
                    java_packets::encode_set_border_size(g_pl9_java_pkt, wb.diameter);
                }
            }
            java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
            g_pl9_last_wb_cx = wb.center_x;
            g_pl9_last_wb_cz = wb.center_z;
            g_pl9_last_wb_diam = wb.diameter;
            g_pl9_last_wb_warn_d = warn_d;
            g_pl9_last_wb_warn_t = warn_t;
            emitted++;
        }
    }

    return emitted;
}

fn pl9_send_bedrock_particle_filtered_dim(
    bsrv:        bedrock_proto::Server&,
    pmgr:        player::Manager&,
    dim:         i32,
    x:           f64,
    y:           f64,
    z:           f64,
    name:        const u8[:],
    force:       bool,
    viewers:     const u8[:],
    viewer_mask: u64,
) -> bool {
    if bsrv.udp_fd < 0 { return false; }
    var encoded = false;
    var sent_any = false;
    for pi in bsrv.peers.len {
        if !bsrv.peers[pi].active || !bsrv.peers[pi].spawned
            || bsrv.peers[pi].port <= 0 || bsrv.peers[pi].current_dim != dim {
            continue;
        }
        let pidx = bsrv.peers[pi].player_idx;
        var allow = false;
        if pidx >= 0 && pidx < 64 {
            allow = pl9_viewer_mask_allows(viewer_mask, pidx);
        } else if pidx >= 64 && pidx < pmgr.players.len {
            if pmgr.players[pidx].dim == dim
                && pl9_viewer_allows_high_idx(viewers, pmgr.players[pidx].username) {
                allow = pl9_player_in_particle_range(
                    pmgr.players[pidx].x,
                    pmgr.players[pidx].y,
                    pmgr.players[pidx].z,
                    x,
                    y,
                    z,
                    force,
                );
            }
        }
        if allow {
            if !encoded {
                pl9_encode_bedrock_particle(dim, x, y, z, name);
                encoded = true;
            }
            bedrock_proto::send_reliable(bsrv, pi, g_pl9_bed_pkt);
            sent_any = true;
        }
    }
    return sent_any;
}

fn pl9_send_bedrock_particle_filtered(
    bsrv:        bedrock_proto::Server&,
    dim:         i32,
    x:           f64,
    y:           f64,
    z:           f64,
    name:        const u8[:],
    viewers:     const u8[:],
    viewer_mask: u64,
) -> bool {
    if bsrv.udp_fd < 0 { return false; }
    var encoded = false;
    var sent_any = false;
    for pi in bsrv.peers.len {
        if !bsrv.peers[pi].active || !bsrv.peers[pi].spawned
            || bsrv.peers[pi].port <= 0 || bsrv.peers[pi].current_dim != dim {
            continue;
        }
        let pidx = bsrv.peers[pi].player_idx;
        let allow = if pidx >= 0 && pidx < 64 {
            pl9_viewer_mask_allows(viewer_mask, pidx)
        } else if pidx >= 64 {
            viewers.len == 0 || pl9_bytes_eq(viewers, "@a")
        } else {
            false
        };
        if allow {
            if !encoded {
                pl9_encode_bedrock_particle(dim, x, y, z, name);
                encoded = true;
            }
            bedrock_proto::send_reliable(bsrv, pi, g_pl9_bed_pkt);
            sent_any = true;
        }
    }
    return sent_any;
}

// Dimension-filtered sibling of `sync_pl9_domain_store`: drains & synchronizes Pl9DomainStore
// (/title, /playsound, /stopsound, /particle, /scoreboard, /bossbar) and WorldBorderState
// (/worldborder) to Java 26.3 (777) and Bedrock 26.66 (2225) clients.
// Spatial sound & particle events are isolated to `ev.dim` (with Bedrock particle wire dimension
// mapped via `world_dim_to_bedrock_dim`); global server domains remain cross-dimension.
fn sync_pl9_domain_store_dim(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
) -> i32 {
    var emitted: i32 = pl9_sync_titles_targeted(jsrv, bsrv, true, pmgr);

    // 2. /playsound & /stopsound events (filtered by ev.dim and ev.target on both Java and Bedrock)
    if command::g_pl9_store.sound_events.len > 0 {
        for ev in command::g_pl9_store.sound_events {
            if !ev.stop && (!is_finite(ev.x) || !is_finite(ev.y) || !is_finite(ev.z)) { continue; }
            pl9_encode_sound_packets(ev.stop, ev.sound, ev.source, ev.x, ev.y, ev.z, ev.volume, ev.pitch);
            if ev.target.len > 0 && !pl9_bytes_eq(ev.target, "@a") {
                for ci in jsrv.conns.len {
                    let c .= jsrv.conns[ci];
                    if c.fd >= 0 && c.state == java_proto::ConnState.Play
                        && c.player_idx >= 0 && c.player_idx < pmgr.players.len
                        && pmgr.players[c.player_idx].dim == ev.dim
                        && pl9_target_matches(ev.target, pmgr.players[c.player_idx].username) {
                        java_proto::send_conn(c, g_pl9_java_pkt);
                    }
                }
                for pi in bsrv.peers.len {
                    if bsrv.peers[pi].active && bsrv.peers[pi].spawned && bsrv.peers[pi].port > 0
                        && bsrv.peers[pi].current_dim == ev.dim {
                        let pidx = bsrv.peers[pi].player_idx;
                        if pidx >= 0 && pidx < pmgr.players.len
                            && pl9_target_matches(ev.target, pmgr.players[pidx].username) {
                            bedrock_proto::send_reliable(bsrv, pi, g_pl9_bed_pkt);
                        }
                    }
                }
            } else {
                java_proto::broadcast_play_dim(jsrv, pmgr, ev.dim, g_pl9_java_pkt);
                bedrock_proto::broadcast_game_packet_dim(bsrv, ev.dim, g_pl9_bed_pkt);
            }
            emitted++;
        }
        command::g_pl9_store.sound_events.clear();
    }

    // 3. /particle events (filtered by ev.dim; respects Vanilla 32.0 normal / 512.0 force culling)
    if command::g_pl9_store.particle_events.len > 0 {
        for ev in command::g_pl9_store.particle_events {
            if !is_finite(ev.x) || !is_finite(ev.y) || !is_finite(ev.z) { continue; }
            pl9_encode_java_particle(ev.particle_id, ev.force, ev.x, ev.y, ev.z, ev.dx, ev.dy, ev.dz, ev.speed, ev.count);
            if ev.range_filtered {
                var sent_any = false;
                for ci in jsrv.conns.len {
                    let c .= jsrv.conns[ci];
                    if c.fd >= 0 && c.state == java_proto::ConnState.Play
                        && c.player_idx >= 0
                        && c.player_idx < pmgr.players.len
                        && pmgr.players[c.player_idx].dim == ev.dim {
                        var allow_java = false;
                        if c.player_idx < 64 {
                            allow_java = pl9_viewer_mask_allows(ev.viewer_mask, c.player_idx);
                        } else if pl9_viewer_allows_high_idx(ev.viewers, pmgr.players[c.player_idx].username) {
                            allow_java = pl9_player_in_particle_range(
                                pmgr.players[c.player_idx].x,
                                pmgr.players[c.player_idx].y,
                                pmgr.players[c.player_idx].z,
                                ev.x,
                                ev.y,
                                ev.z,
                                ev.force,
                            );
                        }
                        if allow_java {
                            java_proto::send_conn(c, g_pl9_java_pkt);
                            sent_any = true;
                        }
                    }
                }
                let sent_bed = pl9_send_bedrock_particle_filtered_dim(
                    bsrv,
                    pmgr,
                    ev.dim,
                    ev.x,
                    ev.y,
                    ev.z,
                    ev.name,
                    ev.force,
                    ev.viewers,
                    ev.viewer_mask,
                );
                if sent_any || sent_bed {
                    emitted++;
                }
            } else {
                java_proto::broadcast_play_dim(jsrv, pmgr, ev.dim, g_pl9_java_pkt);
                pl9_encode_bedrock_particle(ev.dim, ev.x, ev.y, ev.z, ev.name);
                bedrock_proto::broadcast_game_packet_dim(bsrv, ev.dim, g_pl9_bed_pkt);
                emitted++;
            }
        }
        command::g_pl9_store.particle_events.clear();
    }

    emitted += pl9_sync_global_state(jsrv, bsrv);
    return emitted;
}

// Legacy wrapper retained for callers without `player::Manager&` (prefer `sync_pl9_domain_store_dim`).
// Bedrock sound/particle delivery still filters by `ev.dim` and maps Bedrock wire dimension;
// Java fallback broadcasts globally when `pmgr` is unavailable.
fn sync_pl9_domain_store(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&) -> i32 {
    var emitted: i32 = pl9_sync_titles(jsrv, bsrv);

    // 2. /playsound & /stopsound events
    if command::g_pl9_store.sound_events.len > 0 {
        for ev in command::g_pl9_store.sound_events {
            if !ev.stop && (!is_finite(ev.x) || !is_finite(ev.y) || !is_finite(ev.z)) { continue; }
            pl9_encode_sound_packets(ev.stop, ev.sound, ev.source, ev.x, ev.y, ev.z, ev.volume, ev.pitch);
            java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
            bedrock_proto::broadcast_game_packet_dim(bsrv, ev.dim, g_pl9_bed_pkt);
            emitted++;
        }
        command::g_pl9_store.sound_events.clear();
    }

    // 3. /particle events (respects Vanilla 32.0 normal / 512.0 force distance culling)
    if command::g_pl9_store.particle_events.len > 0 {
        for ev in command::g_pl9_store.particle_events {
            if !is_finite(ev.x) || !is_finite(ev.y) || !is_finite(ev.z) { continue; }
            pl9_encode_java_particle(ev.particle_id, ev.force, ev.x, ev.y, ev.z, ev.dx, ev.dy, ev.dz, ev.speed, ev.count);
            if ev.range_filtered {
                var sent_any = false;
                for ci in jsrv.conns.len {
                    let c .= jsrv.conns[ci];
                    if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.player_idx >= 0 {
                        let allow_java = if c.player_idx < 64 {
                            pl9_viewer_mask_allows(ev.viewer_mask, c.player_idx)
                        } else {
                            ev.viewers.len == 0 || pl9_bytes_eq(ev.viewers, "@a")
                        };
                        if allow_java {
                            java_proto::send_conn(c, g_pl9_java_pkt);
                            sent_any = true;
                        }
                    }
                }
                let sent_bed = pl9_send_bedrock_particle_filtered(
                    bsrv,
                    ev.dim,
                    ev.x,
                    ev.y,
                    ev.z,
                    ev.name,
                    ev.viewers,
                    ev.viewer_mask,
                );
                if sent_any || sent_bed {
                    emitted++;
                }
            } else {
                java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
                pl9_encode_bedrock_particle(ev.dim, ev.x, ev.y, ev.z, ev.name);
                bedrock_proto::broadcast_game_packet_dim(bsrv, ev.dim, g_pl9_bed_pkt);
                emitted++;
            }
        }
        command::g_pl9_store.particle_events.clear();
    }

    emitted += pl9_sync_global_state(jsrv, bsrv);
    return emitted;
}
