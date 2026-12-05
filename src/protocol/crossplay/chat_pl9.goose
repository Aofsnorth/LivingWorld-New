// PL9 Domain Store -> Java 26.3 (777) & Bedrock 26.66 (2225) Protocol Sync
// (/title, /playsound, /stopsound, /particle, /scoreboard, /bossbar, /worldborder).
namespace crossplay;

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
const PL9_SIDEBAR_MAX_LEN:          i64 = 32;
const PL9_BOSS_ACTOR_ID_BASE:       i64 = 900000;

var g_pl9_last_obj_len:   i64      = 0;
var g_pl9_last_score_len: i64      = 0;
var g_pl9_last_boss_len:  i64      = 0;
var g_pl9_last_boss_rev:  i64      = 0;
var g_pl9_last_sidebar:   u8[..32] = "";
var g_pl9_last_list:      u8[..32] = "";
var g_pl9_last_belowname: u8[..32] = "";
var g_pl9_last_wb_cx:     f64      = 0.0;
var g_pl9_last_wb_cz:     f64      = 0.0;
var g_pl9_last_wb_diam:   f64      = DEFAULT_WORLDBORDER_DIAMETER;
var g_pl9_last_wb_warn_d: i32      = DEFAULT_WORLDBORDER_WARN_D;
var g_pl9_last_wb_warn_t: i32      = DEFAULT_WORLDBORDER_WARN_T;
var g_pl9_java_pkt:       u8[>..]  = [];
var g_pl9_bed_pkt:        u8[>..]  = [];

fn reset_pl9_protocol_sync() {
    g_pl9_last_obj_len = 0;
    g_pl9_last_score_len = 0;
    g_pl9_last_boss_len = 0;
    g_pl9_last_boss_rev = 0;
    g_pl9_last_sidebar.clear();
    g_pl9_last_list.clear();
    g_pl9_last_belowname.clear();
    g_pl9_last_wb_cx = 0.0;
    g_pl9_last_wb_cz = 0.0;
    g_pl9_last_wb_diam = DEFAULT_WORLDBORDER_DIAMETER;
    g_pl9_last_wb_warn_d = DEFAULT_WORLDBORDER_WARN_D;
    g_pl9_last_wb_warn_t = DEFAULT_WORLDBORDER_WARN_T;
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

fn pl9_sync_titles(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&) -> i32 {
    var emitted: i32 = 0;

    // 1. /title & /actionbar events (global HUD; TitleEvent carries no dimension)
    if command::g_pl9_store.title_events.len > 0 {
        for ev in command::g_pl9_store.title_events {
            if ev.kind == "actionbar" {
                broadcast_actionbar(jsrv, bsrv, ev.text);
                emitted++;
            } else if ev.kind == "title" {
                broadcast_title(jsrv, bsrv, ev.text, "", ev.fade_in, ev.stay, ev.fade_out);
                emitted++;
            } else if ev.kind == "subtitle" {
                broadcast_title(jsrv, bsrv, "", ev.text, ev.fade_in, ev.stay, ev.fade_out);
                emitted++;
            } else if ev.kind == "times" {
                broadcast_title(jsrv, bsrv, "", "", ev.fade_in, ev.stay, ev.fade_out);
                emitted++;
            } else if ev.kind == "clear" || ev.kind == "reset" {
                let is_reset = ev.kind == "reset";
                g_pl9_java_pkt.clear();
                java_packets::encode_clear_titles(g_pl9_java_pkt, is_reset);
                java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
                g_pl9_bed_pkt.clear();
                let b_act = if is_reset { bedrock_packets::TITLE_RESET } else { bedrock_packets::TITLE_CLEAR };
                bedrock_packets::encode_set_title(g_pl9_bed_pkt, b_act, "", 0, 0, 0);
                bedrock_proto::broadcast_game_packet(bsrv, g_pl9_bed_pkt);
                emitted++;
            }
        }
        command::g_pl9_store.title_events.clear();
    }
    return emitted;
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
        bedrock_packets::encode_stop_sound(g_pl9_bed_pkt, sound, sound.len == 0);
    } else {
        g_pl9_java_pkt.clear();
        java_packets::encode_sound(
            g_pl9_java_pkt,
            sound,
            pl9_sound_source_id(source),
            x,
            y,
            z,
            volume,
            pitch,
            0,
        );
        g_pl9_bed_pkt.clear();
        bedrock_packets::encode_play_sound(
            g_pl9_bed_pkt,
            sound,
            x as f32,
            y as f32,
            z as f32,
            volume,
            pitch,
        );
    }
}

fn pl9_encode_java_particle(
    particle_id: i32,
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
    java_packets::encode_level_particles_simple(
        g_pl9_java_pkt,
        pid,
        x,
        y,
        z,
        dx as f32,
        dy as f32,
        dz as f32,
        speed as f32,
        0.0,
        0.0,
        count,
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
    g_pl9_bed_pkt.clear();
    bedrock_packets::encode_spawn_particle_effect(
        g_pl9_bed_pkt,
        bdim_i32 as u8,
        -1,
        x as f32,
        y as f32,
        z as f32,
        name,
    );
}

fn pl9_sync_global_state(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&) -> i32 {
    var emitted: i32 = 0;

    // 4. /scoreboard objectives, display slots & scores (Vanilla emits set_objective only for displayed objectives)
    let cur_obj_len = command::g_pl9_store.objectives.len;
    let cur_score_len = command::g_pl9_store.scores.len;
    let display_changed = command::g_pl9_store.display_sidebar != g_pl9_last_sidebar
        || command::g_pl9_store.display_list != g_pl9_last_list
        || command::g_pl9_store.display_belowname != g_pl9_last_belowname;
    if cur_obj_len != g_pl9_last_obj_len || display_changed {
        for obj in command::g_pl9_store.objectives {
            let slot: i32 = if command::g_pl9_store.display_sidebar == obj.name {
                JAVA_SCORE_SLOT_SIDEBAR
            } else if command::g_pl9_store.display_list == obj.name {
                JAVA_SCORE_SLOT_LIST
            } else if command::g_pl9_store.display_belowname == obj.name {
                JAVA_SCORE_SLOT_BELOWNAME
            } else {
                -1
            };
            if slot < 0 { continue; }
            broadcast_scoreboard_objective(jsrv, bsrv, obj.name, obj.display_name, slot, 1);
            emitted++;
        }
        g_pl9_last_obj_len = cur_obj_len;
        g_pl9_last_sidebar.clear();
        for i in command::g_pl9_store.display_sidebar.len {
            if i < PL9_SIDEBAR_MAX_LEN { g_pl9_last_sidebar.push(command::g_pl9_store.display_sidebar[i]); }
        }
        g_pl9_last_list.clear();
        for i in command::g_pl9_store.display_list.len {
            if i < PL9_SIDEBAR_MAX_LEN { g_pl9_last_list.push(command::g_pl9_store.display_list[i]); }
        }
        g_pl9_last_belowname.clear();
        for i in command::g_pl9_store.display_belowname.len {
            if i < PL9_SIDEBAR_MAX_LEN { g_pl9_last_belowname.push(command::g_pl9_store.display_belowname[i]); }
        }
    }
    if cur_score_len != g_pl9_last_score_len {
        for si in command::g_pl9_store.scores.len {
            let sc = command::g_pl9_store.scores[si];
            broadcast_scoreboard_score(jsrv, bsrv, si + 1, sc.objective, sc.holder, sc.value);
            emitted++;
        }
        g_pl9_last_score_len = cur_score_len;
    }

    // 5. /bossbar records (Vanilla emits boss_event only when visible AND players are subscribed)
    let cur_boss_len = command::g_pl9_store.bossbars.len;
    let cur_boss_rev = command::g_pl9_store.boss_rev;
    if cur_boss_len != g_pl9_last_boss_len || cur_boss_rev != g_pl9_last_boss_rev {
        for bi in command::g_pl9_store.bossbars.len {
            let bb = command::g_pl9_store.bossbars[bi];
            let buuid = pl9_boss_uuid(bb.id);
            let b_uid: i64 = PL9_BOSS_ACTOR_ID_BASE + bi;
            let pct:   f32 = if bb.max_val > 0 { (bb.value as f32) / bb.max_val } else { 0.0 };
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
    let wb_other_changed = wb.center_x != g_pl9_last_wb_cx
        || wb.center_z != g_pl9_last_wb_cz
        || wb.warning_dist != g_pl9_last_wb_warn_d
        || wb.warning_time != g_pl9_last_wb_warn_t;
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
                wb.warning_dist,
                wb.warning_time,
            );
            if wb_size_changed {
                java_packets::encode_set_border_size(g_pl9_java_pkt, wb.diameter);
            }
        }
        java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
        g_pl9_last_wb_cx = wb.center_x;
        g_pl9_last_wb_cz = wb.center_z;
        g_pl9_last_wb_diam = wb.diameter;
        g_pl9_last_wb_warn_d = wb.warning_dist;
        g_pl9_last_wb_warn_t = wb.warning_time;
        emitted++;
    }

    return emitted;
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
    var emitted: i32 = pl9_sync_titles(jsrv, bsrv);

    // 2. /playsound & /stopsound events (filtered by ev.dim on both Java and Bedrock)
    if command::g_pl9_store.sound_events.len > 0 {
        for ev in command::g_pl9_store.sound_events {
            pl9_encode_sound_packets(ev.stop, ev.sound, ev.source, ev.x, ev.y, ev.z, ev.volume, ev.pitch);
            java_proto::broadcast_play_dim(jsrv, pmgr, ev.dim, g_pl9_java_pkt);
            bedrock_proto::broadcast_game_packet_dim(bsrv, ev.dim, g_pl9_bed_pkt);
            emitted++;
        }
        command::g_pl9_store.sound_events.clear();
    }

    // 3. /particle events (filtered by ev.dim; respects Vanilla 32.0 normal / 512.0 force culling)
    if command::g_pl9_store.particle_events.len > 0 {
        for ev in command::g_pl9_store.particle_events {
            pl9_encode_java_particle(ev.particle_id, ev.x, ev.y, ev.z, ev.dx, ev.dy, ev.dz, ev.speed, ev.count);
            if ev.range_filtered {
                var sent_any = false;
                for ci in jsrv.conns.len {
                    let c .= jsrv.conns[ci];
                    if c.fd >= 0 && c.state == java_proto::ConnState.Play
                        && c.player_idx >= 0 && c.player_idx < 64
                        && c.player_idx < pmgr.players.len
                        && pmgr.players[c.player_idx].dim == ev.dim {
                        if (ev.viewer_mask & ((1 as u64) << (c.player_idx as u64))) != 0 {
                            java_proto::send_conn(c, g_pl9_java_pkt);
                            sent_any = true;
                        }
                    }
                }
                if sent_any || ev.viewer_mask != 0 {
                    pl9_encode_bedrock_particle(ev.dim, ev.x, ev.y, ev.z, ev.name);
                    bedrock_proto::broadcast_game_packet_dim(bsrv, ev.dim, g_pl9_bed_pkt);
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
            pl9_encode_java_particle(ev.particle_id, ev.x, ev.y, ev.z, ev.dx, ev.dy, ev.dz, ev.speed, ev.count);
            if ev.range_filtered {
                var sent_any = false;
                for ci in jsrv.conns.len {
                    let c .= jsrv.conns[ci];
                    if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.player_idx >= 0 && c.player_idx < 64 {
                        if (ev.viewer_mask & ((1 as u64) << (c.player_idx as u64))) != 0 {
                            java_proto::send_conn(c, g_pl9_java_pkt);
                            sent_any = true;
                        }
                    }
                }
                if sent_any || ev.viewer_mask != 0 {
                    pl9_encode_bedrock_particle(ev.dim, ev.x, ev.y, ev.z, ev.name);
                    bedrock_proto::broadcast_game_packet_dim(bsrv, ev.dim, g_pl9_bed_pkt);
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
