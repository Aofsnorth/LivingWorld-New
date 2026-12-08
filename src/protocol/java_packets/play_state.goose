// Java Edition 26.3 (Protocol 777) configuration, login/play state, time, border, chat, and weather encoders.
namespace java_packets;

import binary;
import protocol.codec;
import protocol.nbt;
import protocol.blockconv;
import protocol.java_packets.constants;
import protocol.java_packets.commands;

// Hoisted module-level scratch buffers to eliminate per-packet heap allocations.
var g_play_state_body:  u8[>..] = [];
var g_play_state_empty: u8[>..] = [];

fn encode_known_packs(out: u8[>..]&) {
    g_play_state_body.clear();
    codec::write_i32(g_play_state_body, 1);
    codec::write_string(g_play_state_body, "minecraft");
    codec::write_string(g_play_state_body, "core");
    codec::write_string(g_play_state_body, "26.3");
    codec::frame_java_packet(out, CB_CFG_KNOWN_PACKS, g_play_state_body);
}

fn encode_config_keep_alive(out: u8[>..]&, keep_alive_id: i64) {
    g_play_state_body.clear();
    binary::write_i64be(g_play_state_body, keep_alive_id);
    codec::frame_java_packet(out, CB_CFG_KEEP_ALIVE, g_play_state_body);
}

fn encode_config_ping(out: u8[>..]&, id: i32) {
    g_play_state_body.clear();
    binary::write_i32be(g_play_state_body, id);
    codec::frame_java_packet(out, CB_CFG_PING, g_play_state_body);
}

fn encode_config_disconnect(out: u8[>..]&, reason: const u8[:]) {
    g_play_state_body.clear();
    let rlen = if reason.len > 65535 { 65535 } else { reason.len };
    g_play_state_body.push(nbt::TAG_STRING);
    binary::write_u16be(g_play_state_body, rlen as u16);
    g_play_state_body.append(reason[0..rlen]);
    codec::frame_java_packet(out, CB_CFG_DISCONNECT, g_play_state_body);
}

fn encode_config_resource_pack_push(
    out:      u8[>..]&,
    uuid:     u8[16],
    url:      const u8[:],
    hash_hex: const u8[:],
    forced:   bool,
    prompt:   const u8[:],
) {
    g_play_state_body.clear();
    for i in 16 { g_play_state_body.push(uuid[i]); }
    codec::write_string(g_play_state_body, url);
    codec::write_string(g_play_state_body, hash_hex);
    g_play_state_body.push(if forced { 1 } else { 0 });
    if prompt.len > 0 {
        let plen = if prompt.len > 65535 { 65535 } else { prompt.len };
        g_play_state_body.push(1);
        g_play_state_body.push(nbt::TAG_STRING);
        binary::write_u16be(g_play_state_body, plen as u16);
        g_play_state_body.append(prompt[0..plen]);
    } else {
        g_play_state_body.push(0);
    }
    codec::frame_java_packet(out, CB_CFG_RESOURCE_PACK_PUSH, g_play_state_body);
}

fn encode_finish_configuration(out: u8[>..]&) {
    codec::frame_java_packet(out, CB_CFG_FINISH, g_play_state_empty);
}

// Maps internal dimension ID (world::DIM_OVERWORLD=0, DIM_NETHER=-1, DIM_END=1)
// to the Protocol 777 (26.3) synchronized `minecraft:dimension_type` registry index
// in `k_lw_java26_registries_wire` (slot 18, packet ID 7, sorted alphabetically):
//   [0] minecraft:overworld
//   [1] minecraft:overworld_caves
//   [2] minecraft:the_end
//   [3] minecraft:the_nether
fn java_dimension_type_id(dim: i32) -> i32 {
    if dim == -1 { return 3; }
    if dim == 1 { return 2; }
    return 0;
}

// Maps internal dimension ID (0, -1, 1) to its Vanilla Java dimension resource name.
fn java_dimension_name(dim: i32) -> const u8[:] {
    if dim == -1 { return "minecraft:the_nether"; }
    if dim == 1 { return "minecraft:the_end"; }
    return "minecraft:overworld";
}

// Maps internal dimension ID (0, -1, 1) to its Vanilla sea level (matches world/dimension.goose).
fn java_dimension_sea_level(dim: i32) -> i32 {
    if dim == -1 { return 31; }
    if dim == 1 { return 0; }
    return 63;
}

// Exact Protocol 777 (26.3) ClientboundGameLogin wire layout with explicit `enable_respawn_screen`.
fn encode_login_play_dim_opts(
    out:                   u8[>..]&,
    entity_id:             i32,
    max_players:           i32,
    view_dist:             i32,
    sim_dist:              i32,
    gamemode:              u8,
    hashed_seed:           i64,
    online_mode:           bool,
    dim:                   i32,
    enable_respawn_screen: bool,
) {
    let dim_type_id = java_dimension_type_id(dim);
    let dim_name = java_dimension_name(dim);
    g_play_state_body.clear();
    binary::write_i32be(g_play_state_body, entity_id);
    g_play_state_body.push(0); // isHardcore
    codec::write_i32(g_play_state_body, 3); // worldNames count
    codec::write_string(g_play_state_body, "minecraft:overworld");
    codec::write_string(g_play_state_body, "minecraft:the_nether");
    codec::write_string(g_play_state_body, "minecraft:the_end");
    codec::write_i32(g_play_state_body, max_players);
    codec::write_i32(g_play_state_body, view_dist);
    codec::write_i32(g_play_state_body, sim_dist);
    g_play_state_body.push(0); // reducedDebugInfo
    g_play_state_body.push(if enable_respawn_screen { 1 } else { 0 }); // enableRespawnScreen
    g_play_state_body.push(0); // doLimitedCrafting
    // SpawnInfo
    codec::write_i32(g_play_state_body, dim_type_id); // dimension type ID in registry
    codec::write_string(g_play_state_body, dim_name);
    binary::write_i64be(g_play_state_body, hashed_seed);
    codec::write_i32(g_play_state_body, gamemode); // GameType.STREAM_CODEC = VarInt
    codec::write_i32(g_play_state_body, 0); // previousGamemode (OPTIONAL_VAR_INT: 0 = empty)
    g_play_state_body.push(0); // isDebug
    g_play_state_body.push(0); // isFlat
    g_play_state_body.push(0); // hasLastDeathLocation
    codec::write_i32(g_play_state_body, 0); // portalCooldown
    codec::write_i32(g_play_state_body, java_dimension_sea_level(dim)); // seaLevel
    g_play_state_body.push(if online_mode { 1 } else { 0 }); // onlineMode (26.3)
    g_play_state_body.push(0); // enforcesSecureChat
    codec::frame_java_packet(out, CB_PLAY_LOGIN, g_play_state_body);
}

// Exact Protocol 777 (26.3) ClientboundGameLogin wire layout for the target dimension.
fn encode_login_play_dim(
    out:         u8[>..]&,
    entity_id:   i32,
    max_players: i32,
    view_dist:   i32,
    sim_dist:    i32,
    gamemode:    u8,
    hashed_seed: i64,
    online_mode: bool,
    dim:         i32,
) {
    encode_login_play_dim_opts(out, entity_id, max_players, view_dist, sim_dist, gamemode, hashed_seed, online_mode, dim, true);
}

// Convert worldborder warning time from seconds to Java 26.3 wire ticks (`* 20`), clamped safely.
fn border_warning_seconds_to_ticks(warning_secs: i32) -> i32 {
    if warning_secs <= 0 { return 0; }
    if warning_secs >= 107374182 { return 2147483647; }
    return warning_secs * 20;
}

// Emit Java 26.3 GAME_EVENT_IMMEDIATE_RESPAWN (event 11: 1.0 = immediate, 0.0 = show respawn screen).
fn encode_immediate_respawn_event(out: u8[>..]&, immediate_respawn: bool) {
    encode_game_event(out, GAME_EVENT_IMMEDIATE_RESPAWN, if immediate_respawn { 1.0 } else { 0.0 });
}

// Legacy Overworld wrapper for Protocol 777 (26.3) ClientboundGameLogin.
fn encode_login_play(
    out:         u8[>..]&,
    entity_id:   i32,
    max_players: i32,
    view_dist:   i32,
    sim_dist:    i32,
    gamemode:    u8,
    hashed_seed: i64,
    online_mode: bool,
) {
    encode_login_play_dim(out, entity_id, max_players, view_dist, sim_dist, gamemode, hashed_seed, online_mode, 0);
}

fn encode_player_abilities(out: u8[>..]&, gamemode: i32) {
    var flags: u8 = 0x00;
    if gamemode == 1 {
        flags = ABILITY_FLAGS_CREATIVE;
    } else if gamemode == 3 {
        flags = ABILITY_FLAGS_SPECTATOR;
    }
    g_play_state_body.clear();
    g_play_state_body.push(flags);
    binary::write_f32be(g_play_state_body, DEFAULT_FLYING_SPEED);
    binary::write_f32be(g_play_state_body, DEFAULT_WALKING_SPEED);
    codec::frame_java_packet(out, CB_PLAY_PLAYER_ABILITIES, g_play_state_body);
}

fn encode_set_chunk_cache_radius(out: u8[>..]&, radius: i32) {
    g_play_state_body.clear();
    codec::write_i32(g_play_state_body, radius);
    codec::frame_java_packet(out, CB_PLAY_SET_CHUNK_RADIUS, g_play_state_body);
}

fn encode_set_simulation_distance(out: u8[>..]&, dist: i32) {
    g_play_state_body.clear();
    codec::write_i32(g_play_state_body, dist);
    codec::frame_java_packet(out, CB_PLAY_SET_SIM_DIST, g_play_state_body);
}

fn encode_set_chunk_cache_center(out: u8[>..]&, cx: i32, cz: i32) {
    g_play_state_body.clear();
    codec::write_i32(g_play_state_body, cx);
    codec::write_i32(g_play_state_body, cz);
    codec::frame_java_packet(out, CB_PLAY_SET_CHUNK_CENTER, g_play_state_body);
}

// Java 26.3 SetDefaultSpawnPosition: RespawnData = GlobalPos{Identifier, Position} + yaw + pitch
fn encode_set_default_spawn_dim(out: u8[>..]&, x: i32, y: i32, z: i32, angle: f32, dim: i32) {
    g_play_state_body.clear();
    codec::write_string(g_play_state_body, java_dimension_name(dim));
    binary::write_u64be(g_play_state_body, codec::pack_pos(x, y, z));
    binary::write_f32be(g_play_state_body, angle);
    binary::write_f32be(g_play_state_body, 0.0);
    codec::frame_java_packet(out, CB_PLAY_SET_DEFAULT_SPAWN, g_play_state_body);
}

// Legacy Overworld wrapper for Java 26.3 SetDefaultSpawnPosition.
fn encode_set_default_spawn(out: u8[>..]&, x: i32, y: i32, z: i32, angle: f32) {
    encode_set_default_spawn_dim(out, x, y, z, angle, 0);
}

fn encode_block_changed_ack(out: u8[>..]&, sequence: i32) {
    g_play_state_body.clear();
    codec::write_i32(g_play_state_body, sequence);
    codec::frame_java_packet(out, CB_PLAY_BLOCK_CHANGED_ACK, g_play_state_body);
}

fn encode_sync_player_pos(out: u8[>..]&, x: f64, y: f64, z: f64, yaw: f32, pitch: f32, teleport_id: i32) {
    g_play_state_body.clear();
    codec::write_i32(g_play_state_body, teleport_id);
    binary::write_f64be(g_play_state_body, x);
    binary::write_f64be(g_play_state_body, y);
    binary::write_f64be(g_play_state_body, z);
    binary::write_f64be(g_play_state_body, 0.0);
    binary::write_f64be(g_play_state_body, 0.0);
    binary::write_f64be(g_play_state_body, 0.0);
    binary::write_f32be(g_play_state_body, yaw);
    binary::write_f32be(g_play_state_body, pitch);
    binary::write_i32be(g_play_state_body, 0);
    codec::frame_java_packet(out, CB_PLAY_SYNC_POS, g_play_state_body);
}

fn encode_keep_alive(out: u8[>..]&, keep_alive_id: i64) {
    g_play_state_body.clear();
    binary::write_i64be(g_play_state_body, keep_alive_id);
    codec::frame_java_packet(out, CB_PLAY_KEEP_ALIVE, g_play_state_body);
}

fn encode_set_health(out: u8[>..]&, health: f32, food: i32, saturation: f32) {
    g_play_state_body.clear();
    binary::write_f32be(g_play_state_body, health);
    codec::write_i32(g_play_state_body, food);
    binary::write_f32be(g_play_state_body, saturation);
    codec::frame_java_packet(out, CB_PLAY_SET_HEALTH, g_play_state_body);
}

fn encode_set_experience(out: u8[>..]&, progress: f32, level: i32, total_xp: i32) {
    g_play_state_body.clear();
    binary::write_f32be(g_play_state_body, progress);
    codec::write_i32(g_play_state_body, level);
    codec::write_i32(g_play_state_body, total_xp);
    codec::frame_java_packet(out, CB_PLAY_SET_EXPERIENCE, g_play_state_body);
}

// Java 26.3 SetTime (WorldClock map format, CB 115 / 0x73):
// Long gameTime + VarInt(clockCount) + [VarInt(clockId) + VarLong(totalTicks) + Float(partialTick) + Float(rate)]*
fn encode_update_time_clocks(
    out:       u8[>..]&,
    world_age: i64,
    ow_ticks:  i64,
    ow_rate:   f32,
    end_ticks: i64,
    end_rate:  f32,
) {
    g_play_state_body.clear();
    binary::write_i64be(g_play_state_body, world_age);
    codec::write_i32(g_play_state_body, 2);
    codec::write_i32(g_play_state_body, WORLD_CLOCK_OVERWORLD);
    codec::write_i64(g_play_state_body, ow_ticks);
    binary::write_f32be(g_play_state_body, 0.0);
    binary::write_f32be(g_play_state_body, ow_rate);
    codec::write_i32(g_play_state_body, WORLD_CLOCK_THE_END);
    codec::write_i64(g_play_state_body, end_ticks);
    binary::write_f32be(g_play_state_body, 0.0);
    binary::write_f32be(g_play_state_body, end_rate);
    codec::frame_java_packet(out, CB_PLAY_UPDATE_TIME, g_play_state_body);
}

fn encode_respawn_world_clocks(out: u8[>..]&, world_age: i64, daytime: i64, advance: bool) {
    g_play_state_body.clear();
    binary::write_i64be(g_play_state_body, world_age);
    codec::write_i32(g_play_state_body, 2);
    for id in 2 {
        codec::write_i32(g_play_state_body, id as i32);
        codec::write_i64(g_play_state_body, daytime);
        binary::write_f32be(g_play_state_body, 0.0);
        binary::write_f32be(g_play_state_body, if advance { 1.0 } else { 0.0 });
    }
    codec::frame_java_packet(out, CB_PLAY_UPDATE_TIME, g_play_state_body);
}

// The current Overworld has a static default border.
fn encode_default_border(out: u8[>..]&) {
    encode_initialize_border(
        out,
        0.0,
        0.0,
        2.0 * BORDER_MAX_COORD,
        BORDER_DEFAULT_WARNING_BLOCKS,
        BORDER_DEFAULT_WARNING_TICKS,
    );
}

fn encode_initialize_border(
    out:            u8[>..]&,
    center_x:       f64,
    center_z:       f64,
    diameter:       f64,
    warning_blocks: i32,
    warning_time:   i32,
) {
    g_play_state_body.clear();
    binary::write_f64be(g_play_state_body, center_x);
    binary::write_f64be(g_play_state_body, center_z);
    binary::write_f64be(g_play_state_body, diameter);
    binary::write_f64be(g_play_state_body, diameter);
    codec::write_i64(g_play_state_body, 0); // no active resize
    codec::write_i32(g_play_state_body, BORDER_MAX_COORD);
    codec::write_i32(g_play_state_body, warning_blocks);
    codec::write_i32(g_play_state_body, warning_time);
    codec::frame_java_packet(out, CB_PLAY_INITIALIZE_BORDER, g_play_state_body);
}

fn encode_set_border_size(out: u8[>..]&, diameter: f64) {
    g_play_state_body.clear();
    binary::write_f64be(g_play_state_body, diameter);
    codec::frame_java_packet(out, CB_PLAY_SET_BORDER_SIZE, g_play_state_body);
}

fn encode_clear_titles(out: u8[>..]&, reset: bool) {
    let body: u8[1] = [if reset { 1 } else { 0 }];
    codec::frame_java_packet(out, CB_PLAY_CLEAR_TITLES, body);
}

fn encode_stop_sound(out: u8[>..]&, source_id: i32, sound_name: const u8[:]) {
    g_play_state_body.clear();
    var flags: u8 = 0;
    if source_id >= 0 { flags = flags | 0x01; }
    if sound_name.len > 0 { flags = flags | 0x02; }
    g_play_state_body.push(flags);
    if source_id >= 0 {
        codec::write_i32(g_play_state_body, source_id);
    }
    if sound_name.len > 0 {
        codec::write_string(g_play_state_body, sound_name);
    }
    codec::frame_java_packet(out, CB_PLAY_STOP_SOUND, g_play_state_body);
}

fn encode_empty_post_effects(out: u8[>..]&) {
    let body: u8[1] = [0];
    codec::frame_java_packet(out, CB_PLAY_POST_EFFECTS, body);
}

fn encode_update_time_game_only(out: u8[>..]&, world_age: i64) {
    g_play_state_body.clear();
    binary::write_i64be(g_play_state_body, world_age);
    codec::write_i32(g_play_state_body, 0);
    codec::frame_java_packet(out, CB_PLAY_UPDATE_TIME, g_play_state_body);
}

fn encode_update_time(out: u8[>..]&, world_age: i64, daytime: i64, advance: bool) {
    let rate: f32 = if advance { 1.0 } else { 0.0 };
    encode_update_time_clocks(out, world_age, daytime, rate, world_age, rate);
}

// Java 26.3 ClientboundTickingStatePacket (ID 130 / 0x82): Float tickRate + Boolean isFrozen
fn encode_ticking_state(out: u8[>..]&, tick_rate: f32, is_frozen: bool) {
    g_play_state_body.clear();
    binary::write_f32be(g_play_state_body, tick_rate);
    g_play_state_body.push(if is_frozen { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_TICKING_STATE, g_play_state_body);
}

// Java 26.3 ClientboundTickingStepPacket (ID 131 / 0x83): VarInt tickSteps
fn encode_ticking_step(out: u8[>..]&, step_ticks: i32) {
    g_play_state_body.clear();
    codec::write_i32(g_play_state_body, step_ticks);
    codec::frame_java_packet(out, CB_PLAY_TICKING_STEP, g_play_state_body);
}

fn encode_game_event(out: u8[>..]&, event: u8, value: f32) {
    g_play_state_body.clear();
    g_play_state_body.push(event);
    binary::write_f32be(g_play_state_body, value);
    codec::frame_java_packet(out, CB_PLAY_GAME_EVENT, g_play_state_body);
}

fn encode_block_update(out: u8[>..]&, x: i32, y: i32, z: i32, canonical_state: u16) {
    g_play_state_body.clear();
    binary::write_u64be(g_play_state_body, codec::pack_pos(x, y, z));
    codec::write_i32(g_play_state_body, blockconv::canonical_to_java(canonical_state));
    codec::frame_java_packet(out, CB_PLAY_BLOCK_UPDATE, g_play_state_body);
}

fn encode_system_chat_colored(out: u8[>..]&, message: const u8[:], color: const u8[:], overlay: bool) {
    g_play_state_body.clear();
    nbt::begin_network_compound(g_play_state_body);
    nbt::write_string(g_play_state_body, "text", message);
    if color.len > 0 {
        nbt::write_string(g_play_state_body, "color", color);
    }
    nbt::end_compound(g_play_state_body);
    g_play_state_body.push(if overlay { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_SYSTEM_CHAT, g_play_state_body);
}

fn encode_system_chat(out: u8[>..]&, message: const u8[:], overlay: bool) {
    encode_system_chat_colored(out, message, "", overlay);
}

fn encode_system_chat_translate(out: u8[>..]&, key: const u8[:], arg_text: const u8[:], overlay: bool) {
    g_play_state_body.clear();
    nbt::write_translate_component(g_play_state_body, key, arg_text);
    g_play_state_body.push(if overlay { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_SYSTEM_CHAT, g_play_state_body);
}

fn encode_system_chat_translate_params(
    out:     u8[>..]&,
    key:     const u8[:],
    params:  const u8[..64][:],
    overlay: bool,
) {
    g_play_state_body.clear();
    nbt::write_translate_component_params(g_play_state_body, key, params);
    g_play_state_body.push(if overlay { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_SYSTEM_CHAT, g_play_state_body);
}

fn encode_system_chat_translate_ints(
    out:     u8[>..]&,
    key:     const u8[:],
    params:  const i32[:],
    overlay: bool,
) {
    g_play_state_body.clear();
    nbt::write_translate_component_ints(g_play_state_body, key, params);
    g_play_state_body.push(if overlay { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_SYSTEM_CHAT, g_play_state_body);
}

fn encode_login_compression(out: u8[>..]&, threshold: i32) {
    g_play_state_body.clear();
    codec::write_i32(g_play_state_body, threshold);
    codec::frame_java_packet(out, CB_LOGIN_COMPRESSION, g_play_state_body);
}

fn encode_chunk_batch_start(out: u8[>..]&) {
    codec::frame_java_packet(out, CB_PLAY_CHUNK_BATCH_START, g_play_state_empty);
}

fn encode_chunk_batch_finished(out: u8[>..]&, batch_size: i32) {
    g_play_state_body.clear();
    codec::write_i32(g_play_state_body, batch_size);
    codec::frame_java_packet(out, CB_PLAY_CHUNK_BATCH_FIN, g_play_state_body);
}

// ForgetLevelChunk (ID 38): single packed ChunkPos.toLong() = (z << 32) | (x & 0xFFFFFFFF)
fn encode_forget_chunk(out: u8[>..]&, cx: i32, cz: i32) {
    g_play_state_body.clear();
    let packed: i64 = ((cz as i64) << 32) | ((cx as i64) & 0xFFFFFFFF);
    binary::write_i64be(g_play_state_body, packed);
    codec::frame_java_packet(out, CB_PLAY_FORGET_CHUNK, g_play_state_body);
}

fn encode_change_difficulty(out: u8[>..]&, difficulty: u8, locked: bool) {
    g_play_state_body.clear();
    g_play_state_body.push(difficulty);
    g_play_state_body.push(if locked { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_CHANGE_DIFFICULTY, g_play_state_body);
}

fn encode_weather(out: u8[>..]&, raining: bool, rain_level: f32, thunder_level: f32) {
    encode_game_event(out, if raining { GAME_EVENT_BEGIN_RAIN } else { GAME_EVENT_END_RAIN }, 0.0);
    encode_game_event(out, GAME_EVENT_RAIN_LEVEL, rain_level);
    encode_game_event(out, GAME_EVENT_THUNDER_LEVEL, thunder_level);
}

fn encode_weather_levels(out: u8[>..]&, rain_changed: bool, rain_level: f32, thunder_changed: bool, thunder_level: f32) {
    if rain_changed {
        encode_game_event(out, GAME_EVENT_RAIN_LEVEL, rain_level);
    }
    if thunder_changed {
        encode_game_event(out, GAME_EVENT_THUNDER_LEVEL, thunder_level);
    }
}
