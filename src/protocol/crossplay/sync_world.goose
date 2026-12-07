// Cross-edition world/environment broadcasts (batched blocks, time, tick state, weather, sounds, explosions)
// and shared zero-allocation sync scratch buffers.
namespace crossplay;

import std;
import entity.player;
import entity.sound;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.crossplay.common;
import protocol.crossplay.entities;
import world.weather;
import world.world;

const SYNC_SOUND_CAT_MASTER: i32 = 0;
const SYNC_SOUND_CAT_BLOCKS: i32 = 4;
const DAYTIME_CYCLE_TICKS:   i64 = 24000;
const DEFAULT_TICK_RATE:     f32 = 20.0;
const SYNC_F32_MAX_F64:      f64 = 3.4028234e38;

var g_sync_jpkt:    u8[>..] = [];
var g_sync_bpkt:    u8[>..] = [];
var g_sync_l1_bpkt: u8[>..] = [];
var g_sync_iname:   u8[>..] = [];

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
                g_sync_l1_bpkt.clear();
                bedrock_packets::encode_update_block_layer1(g_sync_l1_bpkt, bc.x, bc.y, bc.z, bc.new_state);
                bedrock_proto::broadcast_game_packet(bsrv, g_sync_l1_bpkt);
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
            g_sync_l1_bpkt.clear();
            bedrock_packets::encode_update_block_layer1(g_sync_l1_bpkt, bc.x, bc.y, bc.z, bc.new_state);
            bedrock_proto::broadcast_game_packet_dim(bsrv, bc.dim, g_sync_l1_bpkt);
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
        bedrock_packets::encode_set_time(g_sync_bpkt, daytime_to_bedrock_i32(daytime));
        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
    }
}

// Wrap i64 daytime safely into [0, 23999] before narrowing to i32 for Bedrock SetTime.
fn daytime_to_bedrock_i32(daytime: i64) -> i32 {
    var wrapped = daytime % DAYTIME_CYCLE_TICKS;
    if wrapped < 0 { wrapped += DAYTIME_CYCLE_TICKS; }
    return wrapped as i32;
}

fn sanitize_tick_rate(tick_rate: f32) -> f32 {
    if !is_finite(tick_rate) || tick_rate <= 0.0 {
        return DEFAULT_TICK_RATE;
    }
    return tick_rate;
}

fn broadcast_tick_state(
    jsrv:       java_proto::Server&,
    tick_rate:  f32,
    is_frozen:  bool,
    step_ticks: i32,
) {
    if !has_active_java(jsrv) { return; }
    let safe_rate = sanitize_tick_rate(tick_rate);
    let safe_steps: i32 = if step_ticks > 0 { step_ticks } else { 0 };
    g_sync_jpkt.clear();
    java_packets::encode_ticking_state(g_sync_jpkt, safe_rate, is_frozen);
    java_packets::encode_ticking_step(g_sync_jpkt, safe_steps);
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
        bedrock_proto::broadcast_weather_dim(bsrv, dim, raining, thundering);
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

// Dimension-scoped wake-up animation broadcast (Java 26.3 Leave Bed action=0, Bedrock Animate action=3).
fn broadcast_wake_up_dim(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    pmgr:      player::Manager&,
    dim:       i32,
    entity_id: i32,
) {
    if has_active_java(jsrv) {
        g_sync_jpkt.clear();
        java_packets::encode_animate_effect(g_sync_jpkt, entity_id, java_packets::ANIMATE_ACTION_WAKE_UP);
        java_proto::broadcast_play_dim(jsrv, pmgr, dim, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) {
        g_sync_bpkt.clear();
        bedrock_packets::encode_animate(g_sync_bpkt, sound::BEDROCK_ANIM_WAKE_UP, entity_id as! u64, "");
        bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_sync_bpkt);
    }
}

// Maps a Java sound identifier (e.g. "minecraft:block.stone.break") to a Bedrock PlaySound identifier.
fn java_sound_to_bedrock_id(sound_name: const u8[:]) -> const u8[:] {
    let prefix = "minecraft:";
    if sound_name.len > prefix.len && sound_name[..prefix.len] == prefix {
        return sound_name[prefix.len..];
    }
    return sound_name;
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
    if sound_name.len == 0 { return; }
    if !is_finite(x) || !is_finite(y) || !is_finite(z) { return; }
    let safe_vol:   f32 = if is_finite(volume) && volume >= 0.0 { volume } else { 1.0 };
    let safe_pitch: f32 = if is_finite(pitch) && pitch > 0.0 { pitch } else { 1.0 };
    if has_active_java(jsrv) {
        g_sync_jpkt.clear();
        java_packets::encode_sound(g_sync_jpkt, sound_name, SYNC_SOUND_CAT_MASTER, x, y, z, safe_vol, safe_pitch, 0);
        java_proto::broadcast_play(jsrv, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) {
        let bedrock_sound = java_sound_to_bedrock_id(sound_name);
        if bedrock_sound.len > 0
            && x >= -SYNC_F32_MAX_F64 && x <= SYNC_F32_MAX_F64
            && y >= -SYNC_F32_MAX_F64 && y <= SYNC_F32_MAX_F64
            && z >= -SYNC_F32_MAX_F64 && z <= SYNC_F32_MAX_F64 {
            g_sync_bpkt.clear();
            bedrock_packets::encode_play_sound(g_sync_bpkt, bedrock_sound, x as f32, y as f32, z as f32, safe_vol, safe_pitch);
            bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
        }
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
    if sound_name.len == 0 { return; }
    if !is_finite(x) || !is_finite(y) || !is_finite(z) { return; }
    let safe_vol:   f32 = if is_finite(volume) && volume >= 0.0 { volume } else { 1.0 };
    let safe_pitch: f32 = if is_finite(pitch) && pitch > 0.0 { pitch } else { 1.0 };
    if has_active_java(jsrv) {
        g_sync_jpkt.clear();
        java_packets::encode_sound(g_sync_jpkt, sound_name, SYNC_SOUND_CAT_MASTER, x, y, z, safe_vol, safe_pitch, 0);
        java_proto::broadcast_play_dim(jsrv, pmgr, dim, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) {
        let bedrock_sound = java_sound_to_bedrock_id(sound_name);
        if bedrock_sound.len > 0
            && x >= -SYNC_F32_MAX_F64 && x <= SYNC_F32_MAX_F64
            && y >= -SYNC_F32_MAX_F64 && y <= SYNC_F32_MAX_F64
            && z >= -SYNC_F32_MAX_F64 && z <= SYNC_F32_MAX_F64 {
            g_sync_bpkt.clear();
            bedrock_packets::encode_play_sound(g_sync_bpkt, bedrock_sound, x as f32, y as f32, z as f32, safe_vol, safe_pitch);
            bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_sync_bpkt);
        }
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
    if !is_finite(x) || !is_finite(y) || !is_finite(z) { return; }
    let safe_vol:   f32 = if is_finite(volume) && volume >= 0.0 { volume } else { 1.0 };
    let safe_pitch: f32 = if is_finite(pitch) && pitch > 0.0 { pitch } else { 1.0 };
    if has_active_java(jsrv) && java_sound.len > 0 {
        g_sync_jpkt.clear();
        java_packets::encode_sound(g_sync_jpkt, java_sound, SYNC_SOUND_CAT_BLOCKS, x, y, z, safe_vol, safe_pitch, 0);
        java_proto::broadcast_play(jsrv, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) && bedrock_sound.len > 0
        && x >= -SYNC_F32_MAX_F64 && x <= SYNC_F32_MAX_F64
        && y >= -SYNC_F32_MAX_F64 && y <= SYNC_F32_MAX_F64
        && z >= -SYNC_F32_MAX_F64 && z <= SYNC_F32_MAX_F64 {
        g_sync_bpkt.clear();
        bedrock_packets::encode_play_sound(g_sync_bpkt, bedrock_sound, x as f32, y as f32, z as f32, safe_vol, safe_pitch);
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
    if !is_finite(x) || !is_finite(y) || !is_finite(z) { return; }
    let safe_vol:   f32 = if is_finite(volume) && volume >= 0.0 { volume } else { 1.0 };
    let safe_pitch: f32 = if is_finite(pitch) && pitch > 0.0 { pitch } else { 1.0 };
    if has_active_java(jsrv) && java_sound.len > 0 {
        g_sync_jpkt.clear();
        java_packets::encode_sound(g_sync_jpkt, java_sound, SYNC_SOUND_CAT_BLOCKS, x, y, z, safe_vol, safe_pitch, 0);
        java_proto::broadcast_play_dim(jsrv, pmgr, dim, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) && bedrock_sound.len > 0
        && x >= -SYNC_F32_MAX_F64 && x <= SYNC_F32_MAX_F64
        && y >= -SYNC_F32_MAX_F64 && y <= SYNC_F32_MAX_F64
        && z >= -SYNC_F32_MAX_F64 && z <= SYNC_F32_MAX_F64 {
        g_sync_bpkt.clear();
        bedrock_packets::encode_play_sound(g_sync_bpkt, bedrock_sound, x as f32, y as f32, z as f32, safe_vol, safe_pitch);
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
