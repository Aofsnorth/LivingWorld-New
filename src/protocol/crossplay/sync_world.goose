// Cross-edition world/environment broadcasts (batched blocks, time, tick state, weather, sounds, explosions)
// and shared zero-allocation sync scratch buffers.
namespace crossplay;

import entity.player;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.crossplay.common;
import protocol.crossplay.entities;
import world.weather;
import world.world;

const SYNC_SOUND_CAT_MASTER:     i32 = 0;
const SYNC_SOUND_CAT_BLOCKS:     i32 = 4;
const BEDROCK_LEVEL_SOUND_CLICK: i32 = 1000;

var g_sync_jpkt:  u8[>..] = [];
var g_sync_bpkt:  u8[>..] = [];
var g_sync_iname: u8[>..] = [];

// Batched Overworld block-change broadcast: encodes all Java block updates into a single
// wire buffer (one TCP flush per player) and skips editions with zero active viewers.
fn broadcast_block_changes(
    jsrv:    java_proto::Server&,
    bsrv:    bedrock_proto::Server&,
    changes: const world::BlockChange[:],
) {
    if changes.len == 0 { return; }
    let j_active = has_active_java(jsrv);
    let b_active = has_active_bedrock(bsrv);
    if !j_active && !b_active { return; }

    if j_active {
        g_sync_jpkt.clear();
        for bc in changes {
            if bc.dim == world::DIM_OVERWORLD {
                java_packets::encode_block_update(g_sync_jpkt, bc.x, bc.y, bc.z, bc.new_state);
            }
        }
        if g_sync_jpkt.len > 0 {
            java_proto::broadcast_play(jsrv, g_sync_jpkt);
        }
    }
    if b_active {
        for bc in changes {
            if bc.dim == world::DIM_OVERWORLD {
                g_sync_bpkt.clear();
                bedrock_packets::encode_update_block(g_sync_bpkt, bc.x, bc.y, bc.z, bc.new_state);
                bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
            }
        }
    }
}

// Dimension-filtered batched block-change broadcast across Overworld, Nether, and End.
fn broadcast_block_changes_dim(
    jsrv:    java_proto::Server&,
    bsrv:    bedrock_proto::Server&,
    pmgr:    player::Manager&,
    changes: const world::BlockChange[:],
) {
    if changes.len == 0 { return; }
    let j_active = has_active_java(jsrv);
    let b_active = has_active_bedrock(bsrv);
    if !j_active && !b_active { return; }

    let dims: i32[3] = [world::DIM_OVERWORLD, world::DIM_NETHER, world::DIM_END];
    if j_active {
        for d in dims {
            g_sync_jpkt.clear();
            for bc in changes {
                if bc.dim == d {
                    java_packets::encode_block_update(g_sync_jpkt, bc.x, bc.y, bc.z, bc.new_state);
                }
            }
            if g_sync_jpkt.len > 0 {
                java_proto::broadcast_play_dim(jsrv, pmgr, d, g_sync_jpkt);
            }
        }
    }
    if b_active {
        for bc in changes {
            g_sync_bpkt.clear();
            bedrock_packets::encode_update_block(g_sync_bpkt, bc.x, bc.y, bc.z, bc.new_state);
            bedrock_proto::broadcast_game_packet_dim(bsrv, bc.dim, g_sync_bpkt);
        }
    }
}

fn broadcast_time(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    world_age: i64,
    daytime:   i64,
    advance:   bool,
) {
    if has_active_java(jsrv) {
        g_sync_jpkt.clear();
        java_packets::encode_update_time(g_sync_jpkt, world_age, daytime, advance);
        java_proto::broadcast_play(jsrv, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) {
        g_sync_bpkt.clear();
        bedrock_packets::encode_set_time(g_sync_bpkt, daytime as i32);
        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
    }
}

fn broadcast_tick_state(
    jsrv:       java_proto::Server&,
    tick_rate:  f32,
    is_frozen:  bool,
    step_ticks: i32,
) {
    if !has_active_java(jsrv) { return; }
    g_sync_jpkt.clear();
    java_packets::encode_ticking_state(g_sync_jpkt, tick_rate, is_frozen);
    java_packets::encode_ticking_step(g_sync_jpkt, step_ticks);
    java_proto::broadcast_play(jsrv, g_sync_jpkt);
}

fn broadcast_weather(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    ws:   weather::WeatherState&,
) {
    let raining = match ws.phase {
        Clear => false,
        Rain => true,
        Thunder => true,
    };
    let thundering = match ws.phase {
        Clear => false,
        Rain => false,
        Thunder => true,
    };
    if has_active_java(jsrv) {
        java_proto::broadcast_weather(jsrv, raining, ws.rain_level, ws.thunder_level);
    }
    if has_active_bedrock(bsrv) {
        bedrock_proto::broadcast_weather(bsrv, raining, thundering);
    }
}

// Dimension-scoped weather broadcast (Vanilla rain/thunder applies only in Overworld).
fn broadcast_weather_dim(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    dim:  i32,
    ws:   weather::WeatherState&,
) {
    if dim != world::DIM_OVERWORLD { return; }
    let raining = match ws.phase {
        Clear => false,
        Rain => true,
        Thunder => true,
    };
    let thundering = match ws.phase {
        Clear => false,
        Rain => false,
        Thunder => true,
    };
    if has_active_java(jsrv) {
        g_sync_jpkt.clear();
        java_packets::encode_weather(g_sync_jpkt, raining, ws.rain_level, ws.thunder_level);
        java_proto::broadcast_play_dim(jsrv, pmgr, dim, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) {
        let rain_ev = if raining { bedrock_packets::LEVEL_EVENT_START_RAIN } else { bedrock_packets::LEVEL_EVENT_STOP_RAIN };
        let rain_data = if raining { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA } else { 0 };
        g_sync_bpkt.clear();
        bedrock_packets::encode_level_event(g_sync_bpkt, rain_ev, 0.0, 0.0, 0.0, rain_data);
        bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_sync_bpkt);
        let th_ev = if raining && thundering { bedrock_packets::LEVEL_EVENT_START_THUNDER } else { bedrock_packets::LEVEL_EVENT_STOP_THUNDER };
        let th_data = if raining && thundering { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA } else { 0 };
        g_sync_bpkt.clear();
        bedrock_packets::encode_level_event(g_sync_bpkt, th_ev, 0.0, 0.0, 0.0, th_data);
        bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_sync_bpkt);
    }
}

fn broadcast_weather_levels(
    jsrv: java_proto::Server&,
    ws:   weather::WeatherState&,
) {
    if !ws.rain_level_changed && !ws.thunder_level_changed { return; }
    if has_active_java(jsrv) {
        java_proto::broadcast_weather_levels(jsrv, ws.rain_level_changed, ws.rain_level, ws.thunder_level_changed, ws.thunder_level);
    }
}

// Dimension-scoped Java weather level interpolation broadcast (Overworld only).
fn broadcast_weather_levels_dim(
    jsrv: java_proto::Server&,
    pmgr: player::Manager&,
    dim:  i32,
    ws:   weather::WeatherState&,
) {
    if dim != world::DIM_OVERWORLD { return; }
    if !ws.rain_level_changed && !ws.thunder_level_changed { return; }
    if has_active_java(jsrv) {
        g_sync_jpkt.clear();
        java_packets::encode_weather_levels(g_sync_jpkt, ws.rain_level_changed, ws.rain_level, ws.thunder_level_changed, ws.thunder_level);
        java_proto::broadcast_play_dim(jsrv, pmgr, dim, g_sync_jpkt);
    }
}

fn broadcast_sound(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    sound_name: const u8[:],
    x:          f64,
    y:          f64,
    z:          f64,
    volume:     f32,
    pitch:      f32,
) {
    if has_active_java(jsrv) {
        g_sync_jpkt.clear();
        java_packets::encode_sound(g_sync_jpkt, sound_name, SYNC_SOUND_CAT_MASTER, x, y, z, volume, pitch, 0);
        java_proto::broadcast_play(jsrv, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) {
        g_sync_bpkt.clear();
        bedrock_packets::encode_level_event(g_sync_bpkt, BEDROCK_LEVEL_SOUND_CLICK, x as f32, y as f32, z as f32, 0);
        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
    }
}

fn broadcast_sound_dim(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    pmgr:       player::Manager&,
    dim:        i32,
    sound_name: const u8[:],
    x:          f64,
    y:          f64,
    z:          f64,
    volume:     f32,
    pitch:      f32,
) {
    if has_active_java(jsrv) {
        g_sync_jpkt.clear();
        java_packets::encode_sound(g_sync_jpkt, sound_name, SYNC_SOUND_CAT_MASTER, x, y, z, volume, pitch, 0);
        java_proto::broadcast_play_dim(jsrv, pmgr, dim, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) {
        g_sync_bpkt.clear();
        bedrock_packets::encode_level_event(g_sync_bpkt, BEDROCK_LEVEL_SOUND_CLICK, x as f32, y as f32, z as f32, 0);
        bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_sync_bpkt);
    }
}

fn broadcast_named_sound(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    java_sound:    const u8[:],
    bedrock_sound: const u8[:],
    x:             f64,
    y:             f64,
    z:             f64,
    volume:        f32,
    pitch:         f32,
) {
    if has_active_java(jsrv) && java_sound.len > 0 {
        g_sync_jpkt.clear();
        java_packets::encode_sound(g_sync_jpkt, java_sound, SYNC_SOUND_CAT_BLOCKS, x, y, z, volume, pitch, 0);
        java_proto::broadcast_play(jsrv, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) && bedrock_sound.len > 0 {
        g_sync_bpkt.clear();
        bedrock_packets::encode_play_sound(g_sync_bpkt, bedrock_sound, x as f32, y as f32, z as f32, volume, pitch);
        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
    }
}

fn broadcast_named_sound_dim(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    pmgr:          player::Manager&,
    dim:           i32,
    java_sound:    const u8[:],
    bedrock_sound: const u8[:],
    x:             f64,
    y:             f64,
    z:             f64,
    volume:        f32,
    pitch:         f32,
) {
    if has_active_java(jsrv) && java_sound.len > 0 {
        g_sync_jpkt.clear();
        java_packets::encode_sound(g_sync_jpkt, java_sound, SYNC_SOUND_CAT_BLOCKS, x, y, z, volume, pitch, 0);
        java_proto::broadcast_play_dim(jsrv, pmgr, dim, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) && bedrock_sound.len > 0 {
        g_sync_bpkt.clear();
        bedrock_packets::encode_play_sound(g_sync_bpkt, bedrock_sound, x as f32, y as f32, z as f32, volume, pitch);
        bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_sync_bpkt);
    }
}

fn broadcast_anvil_impact_sound(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    x:         i32,
    y:         i32,
    z:         i32,
    destroyed: bool,
) {
    if has_active_java(jsrv) {
        let jev = if destroyed {
            java_packets::LEVEL_EVENT_SOUND_ANVIL_BROKEN
        } else {
            java_packets::LEVEL_EVENT_SOUND_ANVIL_LAND
        };
        g_sync_jpkt.clear();
        java_packets::encode_level_event(g_sync_jpkt, jev, x, y, z, 0, false);
        java_proto::broadcast_play(jsrv, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) {
        let bev = if destroyed {
            bedrock_packets::LEVEL_EVENT_SOUND_ANVIL_BROKEN
        } else {
            bedrock_packets::LEVEL_EVENT_SOUND_ANVIL_LAND
        };
        g_sync_bpkt.clear();
        bedrock_packets::encode_level_event(g_sync_bpkt, bev, x, y, z, 0);
        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
    }
}

fn broadcast_anvil_impact_sound_dim(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    pmgr:      player::Manager&,
    dim:       i32,
    x:         i32,
    y:         i32,
    z:         i32,
    destroyed: bool,
) {
    if has_active_java(jsrv) {
        let jev = if destroyed {
            java_packets::LEVEL_EVENT_SOUND_ANVIL_BROKEN
        } else {
            java_packets::LEVEL_EVENT_SOUND_ANVIL_LAND
        };
        g_sync_jpkt.clear();
        java_packets::encode_level_event(g_sync_jpkt, jev, x, y, z, 0, false);
        java_proto::broadcast_play_dim(jsrv, pmgr, dim, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) {
        let bev = if destroyed {
            bedrock_packets::LEVEL_EVENT_SOUND_ANVIL_BROKEN
        } else {
            bedrock_packets::LEVEL_EVENT_SOUND_ANVIL_LAND
        };
        g_sync_bpkt.clear();
        bedrock_packets::encode_level_event(g_sync_bpkt, bev, x, y, z, 0);
        bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_sync_bpkt);
    }
}

fn broadcast_explosion(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    x:      f64,
    y:      f64,
    z:      f64,
    radius: f32,
) {
    broadcast_tnt_explosion(jsrv, bsrv, x, y, z, radius);
}

fn broadcast_explosion_dim(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    pmgr:   player::Manager&,
    dim:    i32,
    x:      f64,
    y:      f64,
    z:      f64,
    radius: f32,
) {
    broadcast_tnt_explosion_dim(jsrv, bsrv, pmgr, dim, x, y, z, radius);
}
