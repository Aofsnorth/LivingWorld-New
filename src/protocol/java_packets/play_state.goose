// Java Edition Protocol 777 configuration, login/play state, weather, and command encoders.
namespace java_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.java_packets.constants;
import command.registry;
import command.gamerule;

fn encode_known_packs(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_i32(body, 1);
    codec::write_string(body, "minecraft");
    codec::write_string(body, "core");
    codec::write_string(body, "26.3");
    codec::frame_java_packet(out, CB_CFG_KNOWN_PACKS, body);
}

fn encode_config_keep_alive(out: u8[>..]&, keep_alive_id: i64) {
    var body: u8[>..] = [];
    binary::write_i64be(body, keep_alive_id);
    codec::frame_java_packet(out, CB_CFG_KEEP_ALIVE, body);
}

fn encode_config_ping(out: u8[>..]&, id: i32) {
    var body: u8[>..] = [];
    binary::write_i32be(body, id);
    codec::frame_java_packet(out, CB_CFG_PING, body);
}

fn encode_config_disconnect(out: u8[>..]&, reason: const u8[:]) {
    var body: u8[>..] = [];
    // Network NBT Tag_String (0x08) text component
    body.push(0x08);
    binary::write_u16be(body, reason.len as u16);
    body.append(reason);
    codec::frame_java_packet(out, CB_CFG_DISCONNECT, body);
}

fn encode_config_resource_pack_push(
    out:      u8[>..]&,
    uuid:     u8[16],
    url:      const u8[:],
    hash_hex: const u8[:],
    forced:   bool,
    prompt:   const u8[:],
) {
    var body: u8[>..] = [];
    for i in 16 { body.push(uuid[i]); }
    codec::write_string(body, url);
    codec::write_string(body, hash_hex);
    body.push(if forced { 1 } else { 0 });
    if prompt.len > 0 {
        body.push(1);
        body.push(0x08);
        binary::write_u16be(body, prompt.len as u16);
        body.append(prompt);
    } else {
        body.push(0);
    }
    codec::frame_java_packet(out, CB_CFG_RESOURCE_PACK_PUSH, body);
}

fn encode_finish_configuration(out: u8[>..]&) {
    var empty: u8[>..] = [];
    codec::frame_java_packet(out, CB_CFG_FINISH, empty);
}

// Exact Protocol 777 (26.3) ClientboundGameLogin wire layout.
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
    var body: u8[>..] = [];
    binary::write_i32be(body, entity_id);
    body.push(0); // isHardcore
    codec::write_i32(body, 1); // worldNames count
    codec::write_string(body, "minecraft:overworld");
    codec::write_i32(body, max_players);
    codec::write_i32(body, view_dist);
    codec::write_i32(body, sim_dist);
    body.push(0); // reducedDebugInfo
    body.push(1); // enableRespawnScreen
    body.push(0); // doLimitedCrafting
    // SpawnInfo
    codec::write_i32(body, 0); // dimension type ID in registry
    codec::write_string(body, "minecraft:overworld");
    binary::write_i64be(body, hashed_seed);
    codec::write_i32(body, gamemode); // GameType.STREAM_CODEC = VarInt
    codec::write_i32(body, 0); // previousGamemode (OPTIONAL_VAR_INT: 0 = empty)
    body.push(0); // isDebug
    body.push(0); // isFlat
    body.push(0); // hasLastDeathLocation
    codec::write_i32(body, 0); // portalCooldown
    codec::write_i32(body, 63); // seaLevel
    body.push(if online_mode { 1 } else { 0 }); // onlineMode (26.3)
    body.push(0); // enforcesSecureChat
    codec::frame_java_packet(out, CB_PLAY_LOGIN, body);
}

fn encode_player_abilities(out: u8[>..]&, gamemode: i32) {
    var flags: u8 = 0x00;
    if gamemode == 1 {
        flags = 0x0D; // invulnerable | allowFlying | instabuild
    } else if gamemode == 3 {
        flags = 0x07; // invulnerable | flying | allowFlying
    }
    var body: u8[>..] = [];
    body.push(flags);
    binary::write_f32be(body, 0.05); // flyingSpeed
    binary::write_f32be(body, 0.1);  // walkingSpeed / FOV modifier
    codec::frame_java_packet(out, CB_PLAY_PLAYER_ABILITIES, body);
}

fn encode_set_chunk_cache_radius(out: u8[>..]&, radius: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, radius);
    codec::frame_java_packet(out, CB_PLAY_SET_CHUNK_RADIUS, body);
}

fn encode_set_simulation_distance(out: u8[>..]&, dist: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, dist);
    codec::frame_java_packet(out, CB_PLAY_SET_SIM_DIST, body);
}

fn encode_set_chunk_cache_center(out: u8[>..]&, cx: i32, cz: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, cx);
    codec::write_i32(body, cz);
    codec::frame_java_packet(out, CB_PLAY_SET_CHUNK_CENTER, body);
}

// MC 26.1+ SetDefaultSpawnPosition: RespawnData = GlobalPos{Identifier, Position} + yaw + pitch
fn encode_set_default_spawn(out: u8[>..]&, x: i32, y: i32, z: i32, angle: f32) {
    var body: u8[>..] = [];
    codec::write_string(body, "minecraft:overworld");
    binary::write_u64be(body, codec::pack_pos(x, y, z));
    binary::write_f32be(body, angle);
    binary::write_f32be(body, 0.0);
    codec::frame_java_packet(out, CB_PLAY_SET_DEFAULT_SPAWN, body);
}

fn encode_block_changed_ack(out: u8[>..]&, sequence: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, sequence);
    codec::frame_java_packet(out, CB_PLAY_BLOCK_CHANGED_ACK, body);
}

fn encode_sync_player_pos(out: u8[>..]&, x: f64, y: f64, z: f64, yaw: f32, pitch: f32, teleport_id: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, teleport_id);
    binary::write_f64be(body, x);
    binary::write_f64be(body, y);
    binary::write_f64be(body, z);
    binary::write_f64be(body, 0.0);
    binary::write_f64be(body, 0.0);
    binary::write_f64be(body, 0.0);
    binary::write_f32be(body, yaw);
    binary::write_f32be(body, pitch);
    binary::write_i32be(body, 0);
    codec::frame_java_packet(out, CB_PLAY_SYNC_POS, body);
}

fn encode_keep_alive(out: u8[>..]&, keep_alive_id: i64) {
    var body: u8[>..] = [];
    binary::write_i64be(body, keep_alive_id);
    codec::frame_java_packet(out, CB_PLAY_KEEP_ALIVE, body);
}

fn encode_set_health(out: u8[>..]&, health: f32, food: i32, saturation: f32) {
    var body: u8[>..] = [];
    binary::write_f32be(body, health);
    codec::write_i32(body, food);
    binary::write_f32be(body, saturation);
    codec::frame_java_packet(out, CB_PLAY_SET_HEALTH, body);
}

fn encode_set_experience(out: u8[>..]&, progress: f32, level: i32, total_xp: i32) {
    var body: u8[>..] = [];
    binary::write_f32be(body, progress);
    codec::write_i32(body, level);
    codec::write_i32(body, total_xp);
    codec::frame_java_packet(out, CB_PLAY_SET_EXPERIENCE, body);
}

// MC 26.3 SetTime (WorldClock map format, CB 115 / 0x73):
// Long gameTime + VarInt(clockCount) + [VarInt(clockId) + VarLong(totalTicks) + Float(partialTick) + Float(rate)]*
// Java 26.3 defines 2 vanilla world clocks: 0 = minecraft:overworld, 1 = minecraft:the_end.
const WORLD_CLOCK_OVERWORLD: i32 = 0;
const WORLD_CLOCK_THE_END:   i32 = 1;

fn encode_update_time_clocks(
    out:       u8[>..]&,
    world_age: i64,
    ow_ticks:  i64,
    ow_rate:   f32,
    end_ticks: i64,
    end_rate:  f32,
) {
    var body: u8[>..] = [];
    binary::write_i64be(body, world_age);
    codec::write_i32(body, 2);
    codec::write_i32(body, WORLD_CLOCK_OVERWORLD);
    codec::write_i64(body, ow_ticks);
    binary::write_f32be(body, 0.0);
    binary::write_f32be(body, ow_rate);
    codec::write_i32(body, WORLD_CLOCK_THE_END);
    codec::write_i64(body, end_ticks);
    binary::write_f32be(body, 0.0);
    binary::write_f32be(body, end_rate);
    codec::frame_java_packet(out, CB_PLAY_UPDATE_TIME, body);
}

fn encode_respawn_world_clocks(out: u8[>..]&, world_age: i64, daytime: i64, advance: bool) {
    var body: u8[>..] = [];
    binary::write_i64be(body, world_age);
    codec::write_i32(body, 2);
    for id in 2 {
        codec::write_i32(body, id as i32);
        codec::write_i64(body, daytime);
        binary::write_f32be(body, 0.0);
        binary::write_f32be(body, if advance { 1.0 } else { 0.0 });
    }
    codec::frame_java_packet(out, CB_PLAY_UPDATE_TIME, body);
}

// The current Overworld has a static default border.
fn encode_default_border(out: u8[>..]&) {
    const BORDER_MAX_COORD: i32 = 29999984;
    const WARNING_BLOCKS:   i32 = 5;
    const WARNING_TICKS:    i32 = 300;
    encode_initialize_border(out, 0.0, 0.0, 2.0 * BORDER_MAX_COORD, WARNING_BLOCKS, WARNING_TICKS);
}

fn encode_initialize_border(
    out:            u8[>..]&,
    center_x:       f64,
    center_z:       f64,
    diameter:       f64,
    warning_blocks: i32,
    warning_time:   i32,
) {
    const BORDER_MAX_COORD: i32 = 29999984;
    var body: u8[>..] = [];
    binary::write_f64be(body, center_x);
    binary::write_f64be(body, center_z);
    binary::write_f64be(body, diameter);
    binary::write_f64be(body, diameter);
    codec::write_i64(body, 0); // no active resize
    codec::write_i32(body, BORDER_MAX_COORD);
    codec::write_i32(body, warning_blocks);
    codec::write_i32(body, warning_time);
    codec::frame_java_packet(out, CB_PLAY_INITIALIZE_BORDER, body);
}

fn encode_clear_titles(out: u8[>..]&, reset: bool) {
    let body: u8[1] = [if reset { 1 } else { 0 }];
    codec::frame_java_packet(out, CB_PLAY_CLEAR_TITLES, body);
}

fn encode_stop_sound(out: u8[>..]&, source_id: i32, sound_name: const u8[:]) {
    var body:  u8[>..] = [];
    var flags: u8      = 0;
    if source_id >= 0 { flags = flags | 0x01; }
    if sound_name.len > 0 { flags = flags | 0x02; }
    body.push(flags);
    if source_id >= 0 {
        codec::write_i32(body, source_id);
    }
    if sound_name.len > 0 {
        codec::write_string(body, sound_name);
    }
    codec::frame_java_packet(out, CB_PLAY_STOP_SOUND, body);
}

fn encode_empty_post_effects(out: u8[>..]&) {
    let body: u8[1] = [0];
    codec::frame_java_packet(out, CB_PLAY_POST_EFFECTS, body);
}

fn encode_update_time_game_only(out: u8[>..]&, world_age: i64) {
    var body: u8[>..] = [];
    binary::write_i64be(body, world_age);
    codec::write_i32(body, 0);
    codec::frame_java_packet(out, CB_PLAY_UPDATE_TIME, body);
}

fn encode_update_time(out: u8[>..]&, world_age: i64, daytime: i64, advance: bool) {
    let rate: f32 = if advance { 1.0 } else { 0.0 };
    encode_update_time_clocks(out, world_age, daytime, rate, world_age, rate);
}

// MC 26.3 ClientboundTickingStatePacket (ID 130 / 0x82): Float tickRate + Boolean isFrozen
fn encode_ticking_state(out: u8[>..]&, tick_rate: f32, is_frozen: bool) {
    var body: u8[>..] = [];
    binary::write_f32be(body, tick_rate);
    body.push(if is_frozen { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_TICKING_STATE, body);
}

// MC 26.3 ClientboundTickingStepPacket (ID 131 / 0x83): VarInt tickSteps
fn encode_ticking_step(out: u8[>..]&, step_ticks: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, step_ticks);
    codec::frame_java_packet(out, CB_PLAY_TICKING_STEP, body);
}

fn encode_game_event(out: u8[>..]&, event: u8, value: f32) {
    var body: u8[>..] = [];
    body.push(event);
    binary::write_f32be(body, value);
    codec::frame_java_packet(out, CB_PLAY_GAME_EVENT, body);
}

fn encode_block_update(out: u8[>..]&, x: i32, y: i32, z: i32, canonical_state: u16) {
    var body: u8[>..] = [];
    binary::write_u64be(body, codec::pack_pos(x, y, z));
    codec::write_i32(body, blockconv::canonical_to_java(canonical_state));
    codec::frame_java_packet(out, CB_PLAY_BLOCK_UPDATE, body);
}

fn encode_system_chat_colored(out: u8[>..]&, message: const u8[:], color: const u8[:], overlay: bool) {
    var body: u8[>..] = [];
    nbt::begin_network_compound(body);
    nbt::write_string(body, "text", message);
    if color.len > 0 {
        nbt::write_string(body, "color", color);
    }
    nbt::end_compound(body);
    body.push(if overlay { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_SYSTEM_CHAT, body);
}

fn encode_system_chat(out: u8[>..]&, message: const u8[:], overlay: bool) {
    encode_system_chat_colored(out, message, "", overlay);
}

fn encode_system_chat_translate(out: u8[>..]&, key: const u8[:], arg_text: const u8[:], overlay: bool) {
    var body: u8[>..] = [];
    nbt::write_translate_component(body, key, arg_text);
    body.push(if overlay { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_SYSTEM_CHAT, body);
}

// Player Info Update (AddPlayer + UpdateListed + UpdateGameMode + UpdateLatency)

fn encode_login_compression(out: u8[>..]&, threshold: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, threshold);
    codec::frame_java_packet(out, 0x03, body);
}

fn encode_chunk_batch_start(out: u8[>..]&) {
    var empty: u8[>..] = [];
    codec::frame_java_packet(out, CB_PLAY_CHUNK_BATCH_START, empty);
}

fn encode_chunk_batch_finished(out: u8[>..]&, batch_size: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, batch_size);
    codec::frame_java_packet(out, CB_PLAY_CHUNK_BATCH_FIN, body);
}

// ForgetLevelChunk (ID 38): single packed ChunkPos.toLong() = (z << 32) | (x & 0xFFFFFFFF)
fn encode_forget_chunk(out: u8[>..]&, cx: i32, cz: i32) {
    var body: u8[>..] = [];
    let packed: i64 = ((cz as i64) << 32) | ((cx as i64) & 0xFFFFFFFF);
    binary::write_i64be(body, packed);
    codec::frame_java_packet(out, CB_PLAY_FORGET_CHUNK, body);
}

fn encode_change_difficulty(out: u8[>..]&, difficulty: u8, locked: bool) {
    var body: u8[>..] = [];
    body.push(difficulty);
    body.push(if locked { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_CHANGE_DIFFICULTY, body);
}

// Vanilla GameEvents: 1 = BeginRain, 2 = EndRain, 7 = RainLevel, 8 = ThunderLevel
fn encode_weather(out: u8[>..]&, raining: bool, rain_level: f32, thunder_level: f32) {
    encode_game_event(out, if raining { 1 } else { 2 }, 0.0);
    encode_game_event(out, 7, rain_level);
    encode_game_event(out, 8, thunder_level);
}

fn encode_weather_levels(out: u8[>..]&, rain_changed: bool, rain_level: f32, thunder_changed: bool, thunder_level: f32) {
    if rain_changed {
        encode_game_event(out, 7, rain_level);
    }
    if thunder_changed {
        encode_game_event(out, 8, thunder_level);
    }
}

// Exact Java 26.3 (Protocol 777) minecraft:command_argument_type registry IDs.
const JCMD_PARSER_BOOL:                i32 = 0;  // brigadier:bool
const JCMD_PARSER_FLOAT:               i32 = 1;  // brigadier:float
const JCMD_PARSER_INT:                 i32 = 3;  // brigadier:integer
const JCMD_PARSER_STRING:              i32 = 5;  // brigadier:string
const JCMD_PARSER_ENTITY:              i32 = 6;  // minecraft:entity
const JCMD_PARSER_GAME_PROFILE:        i32 = 7;  // minecraft:game_profile
const JCMD_PARSER_BLOCK_POS:           i32 = 8;  // minecraft:block_pos
const JCMD_PARSER_VEC3:                i32 = 10; // minecraft:vec3
const JCMD_PARSER_BLOCK_STATE:         i32 = 12; // minecraft:block_state
const JCMD_PARSER_ITEM_STACK:          i32 = 14; // minecraft:item_stack
const JCMD_PARSER_ITEM_PREDICATE:      i32 = 15; // minecraft:item_predicate
const JCMD_PARSER_MESSAGE:             i32 = 20; // minecraft:message
const JCMD_PARSER_PARTICLE:            i32 = 27; // minecraft:particle
const JCMD_PARSER_RESOURCE_LOCATION:   i32 = 36; // minecraft:resource_location
const JCMD_PARSER_GAMEMODE:            i32 = 42; // minecraft:gamemode
const JCMD_PARSER_RESOURCE_OR_TAG_KEY: i32 = 45; // minecraft:resource_or_tag_key
const JCMD_PARSER_RESOURCE:            i32 = 46; // minecraft:resource

struct JavaCmdNode {
    flags:     u8          = 0,
    children:  i32[..96]   = [],
    name:      const u8[:] = "",
    parser_id: i32         = -1,
    prop_i32:  i32         = 0,
    prop_str:  const u8[:] = "",
}

fn jcmd_add_child(nodes: JavaCmdNode[>..]&, parent: i32, child: i32) {
    if parent >= 0 && parent < nodes.len && nodes[parent].children.len < 96 {
        nodes[parent].children.push(child);
    }
}

fn jcmd_add_lit(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    let idx = nodes.len as i32;
    let fl: u8 = if exec { 0x05 } else { 0x01 };
    nodes.push(JavaCmdNode { flags: fl, name: name, parser_id: -1, prop_i32: 0, prop_str: "" });
    jcmd_add_child(nodes, parent, idx);
    return idx;
}

fn jcmd_add_arg(
    nodes:     JavaCmdNode[>..]&,
    parent:    i32,
    name:      const u8[:],
    parser_id: i32,
    prop_i32:  i32,
    prop_str:  const u8[:],
    exec:      bool,
) -> i32 {
    let idx = nodes.len as i32;
    let fl: u8 = if exec { 0x06 } else { 0x02 };
    nodes.push(JavaCmdNode {
        flags:     fl,
        name:      name,
        parser_id: parser_id,
        prop_i32:  prop_i32,
        prop_str:  prop_str,
    });
    jcmd_add_child(nodes, parent, idx);
    return idx;
}

fn jcmd_add_bool(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_BOOL, 0, "", exec);
}

fn jcmd_add_float(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_FLOAT, 0, "", exec);
}

fn jcmd_add_int(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_INT, 0, "", exec);
}

fn jcmd_add_word(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_STRING, 0, "", exec);
}

fn jcmd_add_greedy(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_STRING, 2, "", exec);
}

fn jcmd_add_entities(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ENTITY, 0, "", exec);
}

fn jcmd_add_entity(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ENTITY, 1, "", exec);
}

fn jcmd_add_players(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ENTITY, 2, "", exec);
}

fn jcmd_add_player(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ENTITY, 3, "", exec);
}

fn jcmd_add_profile(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_GAME_PROFILE, 0, "", exec);
}

fn jcmd_add_block_pos(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_BLOCK_POS, 0, "", exec);
}

fn jcmd_add_vec3(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_VEC3, 0, "", exec);
}

fn jcmd_add_block_state(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_BLOCK_STATE, 0, "", exec);
}

fn jcmd_add_item_stack(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ITEM_STACK, 0, "", exec);
}

fn jcmd_add_item_pred(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_ITEM_PREDICATE, 0, "", exec);
}

fn jcmd_add_message(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_MESSAGE, 0, "", exec);
}

fn jcmd_add_particle(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_PARTICLE, 0, "", exec);
}

fn jcmd_add_res_loc(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_RESOURCE_LOCATION, 0, "", exec);
}

fn jcmd_add_gamemode(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_GAMEMODE, 0, "", exec);
}

fn jcmd_add_resource(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], registry: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_RESOURCE, 0, registry, exec);
}

fn jcmd_add_res_or_tag_key(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], registry: const u8[:], exec: bool) -> i32 {
    return jcmd_add_arg(nodes, parent, name, JCMD_PARSER_RESOURCE_OR_TAG_KEY, 0, registry, exec);
}

fn jcmd_attach_spec_tree(nodes: JavaCmdNode[>..]&, root_idx: i32, sp: command::CommandSpec) {
    let nm = sp.name;
    if nm == "list" || nm == "lwversion" || nm == "ops" || nm == "seed" || nm == "stop" {
        let _ = jcmd_add_lit(nodes, root_idx, nm, true);
        return;
    }
    if nm == "help" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let _ = jcmd_add_word(nodes, c, "command", true);
        return;
    }
    if nm == "msg" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let p = jcmd_add_players(nodes, c, "targets", false);
        let _ = jcmd_add_message(nodes, p, "message", true);
        return;
    }
    if nm == "me" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_message(nodes, c, "action", true);
        return;
    }
    if nm == "say" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_message(nodes, c, "message", true);
        return;
    }
    if nm == "gamemode" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let m = jcmd_add_gamemode(nodes, c, "gamemode", true);
        let _ = jcmd_add_players(nodes, m, "target", true);
        return;
    }
    if nm == "tp" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_vec3(nodes, c, "location", true);
        let t = jcmd_add_entities(nodes, c, "targets", true);
        let _ = jcmd_add_entity(nodes, t, "destination", true);
        let _ = jcmd_add_vec3(nodes, t, "location", true);
        return;
    }
    if nm == "give" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_players(nodes, c, "targets", false);
        let it = jcmd_add_item_stack(nodes, t, "item", true);
        let _ = jcmd_add_int(nodes, it, "count", true);
        return;
    }
    if nm == "clear" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let t = jcmd_add_players(nodes, c, "targets", true);
        let it = jcmd_add_item_pred(nodes, t, "item", true);
        let _ = jcmd_add_int(nodes, it, "maxCount", true);
        return;
    }
    if nm == "enchant" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_entities(nodes, c, "targets", false);
        let e = jcmd_add_resource(nodes, t, "enchantment", "minecraft:enchantment", true);
        let _ = jcmd_add_int(nodes, e, "level", true);
        return;
    }
    if nm == "time" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let q = jcmd_add_lit(nodes, c, "query", true);
        let _ = jcmd_add_lit(nodes, q, "daytime", true);
        let _ = jcmd_add_lit(nodes, q, "gametime", true);
        let _ = jcmd_add_lit(nodes, q, "day", true);
        let s = jcmd_add_lit(nodes, c, "set", false);
        let _ = jcmd_add_lit(nodes, s, "day", true);
        let _ = jcmd_add_lit(nodes, s, "noon", true);
        let _ = jcmd_add_lit(nodes, s, "night", true);
        let _ = jcmd_add_lit(nodes, s, "midnight", true);
        let _ = jcmd_add_int(nodes, s, "time", true);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let _ = jcmd_add_int(nodes, a, "time", true);
        return;
    }
    if nm == "weather" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let w0 = jcmd_add_lit(nodes, c, "clear", true);
        let w1 = jcmd_add_lit(nodes, c, "rain", true);
        let w2 = jcmd_add_lit(nodes, c, "thunder", true);
        let d = jcmd_add_int(nodes, w0, "duration", true);
        jcmd_add_child(nodes, w1, d);
        jcmd_add_child(nodes, w2, d);
        return;
    }
    if nm == "summon" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let e = jcmd_add_resource(nodes, c, "entity", "minecraft:entity_type", true);
        let _ = jcmd_add_vec3(nodes, e, "pos", true);
        return;
    }
    if nm == "setblock" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let pos = jcmd_add_block_pos(nodes, c, "pos", false);
        let b = jcmd_add_block_state(nodes, pos, "block", true);
        let _ = jcmd_add_lit(nodes, b, "replace", true);
        let _ = jcmd_add_lit(nodes, b, "keep", true);
        let _ = jcmd_add_lit(nodes, b, "destroy", true);
        return;
    }
    if nm == "fill" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let from = jcmd_add_block_pos(nodes, c, "from", false);
        let to = jcmd_add_block_pos(nodes, from, "to", false);
        let b = jcmd_add_block_state(nodes, to, "block", true);
        let _ = jcmd_add_lit(nodes, b, "replace", true);
        let _ = jcmd_add_lit(nodes, b, "keep", true);
        let _ = jcmd_add_lit(nodes, b, "destroy", true);
        let _ = jcmd_add_lit(nodes, b, "hollow", true);
        let _ = jcmd_add_lit(nodes, b, "outline", true);
        return;
    }
    if nm == "clone" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let b1 = jcmd_add_block_pos(nodes, c, "begin", false);
        let b2 = jcmd_add_block_pos(nodes, b1, "end", false);
        let dst = jcmd_add_block_pos(nodes, b2, "destination", true);
        let m0 = jcmd_add_lit(nodes, dst, "replace", true);
        let m1 = jcmd_add_lit(nodes, dst, "masked", true);
        let m2 = jcmd_add_lit(nodes, dst, "filtered", true);
        let cm0 = jcmd_add_lit(nodes, m0, "normal", true);
        let cm1 = jcmd_add_lit(nodes, m0, "force", true);
        let cm2 = jcmd_add_lit(nodes, m0, "move", true);
        jcmd_add_child(nodes, m1, cm0);
        jcmd_add_child(nodes, m1, cm1);
        jcmd_add_child(nodes, m1, cm2);
        jcmd_add_child(nodes, m2, cm0);
        jcmd_add_child(nodes, m2, cm1);
        jcmd_add_child(nodes, m2, cm2);
        return;
    }
    if nm == "xp" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let s = jcmd_add_lit(nodes, c, "set", false);
        let q = jcmd_add_lit(nodes, c, "query", false);
        let t_as = jcmd_add_players(nodes, a, "targets", false);
        jcmd_add_child(nodes, s, t_as);
        let amt = jcmd_add_int(nodes, t_as, "amount", true);
        let _ = jcmd_add_lit(nodes, amt, "points", true);
        let _ = jcmd_add_lit(nodes, amt, "levels", true);
        let t_q = jcmd_add_player(nodes, q, "targets", true);
        let _ = jcmd_add_lit(nodes, t_q, "points", true);
        let _ = jcmd_add_lit(nodes, t_q, "levels", true);
        return;
    }
    if nm == "effect" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let g = jcmd_add_lit(nodes, c, "give", false);
        let tg = jcmd_add_entities(nodes, g, "targets", false);
        let eg = jcmd_add_resource(nodes, tg, "effect", "minecraft:mob_effect", true);
        let sec = jcmd_add_int(nodes, eg, "seconds", true);
        let amp = jcmd_add_int(nodes, sec, "amplifier", true);
        let _ = jcmd_add_bool(nodes, amp, "hideParticles", true);
        let cl = jcmd_add_lit(nodes, c, "clear", true);
        let tc = jcmd_add_entities(nodes, cl, "targets", true);
        let _ = jcmd_add_resource(nodes, tc, "effect", "minecraft:mob_effect", true);
        return;
    }
    if nm == "title" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_players(nodes, c, "targets", false);
        let _ = jcmd_add_lit(nodes, t, "clear", true);
        let _ = jcmd_add_lit(nodes, t, "reset", true);
        let s0 = jcmd_add_lit(nodes, t, "title", false);
        let s1 = jcmd_add_lit(nodes, t, "subtitle", false);
        let s2 = jcmd_add_lit(nodes, t, "actionbar", false);
        let txt = jcmd_add_greedy(nodes, s0, "title", true);
        jcmd_add_child(nodes, s1, txt);
        jcmd_add_child(nodes, s2, txt);
        let tm = jcmd_add_lit(nodes, t, "times", false);
        let fi = jcmd_add_int(nodes, tm, "fadeIn", false);
        let st = jcmd_add_int(nodes, fi, "stay", false);
        let _ = jcmd_add_int(nodes, st, "fadeOut", true);
        return;
    }
    if nm == "playsound" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let snd = jcmd_add_res_loc(nodes, c, "sound", false);
        let s0 = jcmd_add_lit(nodes, snd, "master", false);
        let s1 = jcmd_add_lit(nodes, snd, "music", false);
        let s2 = jcmd_add_lit(nodes, snd, "record", false);
        let s3 = jcmd_add_lit(nodes, snd, "weather", false);
        let s4 = jcmd_add_lit(nodes, snd, "block", false);
        let s5 = jcmd_add_lit(nodes, snd, "hostile", false);
        let s6 = jcmd_add_lit(nodes, snd, "neutral", false);
        let s7 = jcmd_add_lit(nodes, snd, "player", false);
        let s8 = jcmd_add_lit(nodes, snd, "ambient", false);
        let s9 = jcmd_add_lit(nodes, snd, "voice", false);
        let t = jcmd_add_players(nodes, s0, "targets", true);
        jcmd_add_child(nodes, s1, t);
        jcmd_add_child(nodes, s2, t);
        jcmd_add_child(nodes, s3, t);
        jcmd_add_child(nodes, s4, t);
        jcmd_add_child(nodes, s5, t);
        jcmd_add_child(nodes, s6, t);
        jcmd_add_child(nodes, s7, t);
        jcmd_add_child(nodes, s8, t);
        jcmd_add_child(nodes, s9, t);
        let pos = jcmd_add_vec3(nodes, t, "pos", true);
        let vol = jcmd_add_float(nodes, pos, "volume", true);
        let pit = jcmd_add_float(nodes, vol, "pitch", true);
        let _ = jcmd_add_float(nodes, pit, "minVolume", true);
        return;
    }
    if nm == "particle" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let pt = jcmd_add_particle(nodes, c, "name", true);
        let pos = jcmd_add_vec3(nodes, pt, "pos", true);
        let dlt = jcmd_add_vec3(nodes, pos, "delta", false);
        let spd = jcmd_add_float(nodes, dlt, "speed", false);
        let cnt = jcmd_add_int(nodes, spd, "count", true);
        let m0 = jcmd_add_lit(nodes, cnt, "force", true);
        let m1 = jcmd_add_lit(nodes, cnt, "normal", true);
        let v = jcmd_add_players(nodes, m0, "viewers", true);
        jcmd_add_child(nodes, m1, v);
        return;
    }
    if nm == "locate" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let st = jcmd_add_lit(nodes, c, "structure", false);
        let _ = jcmd_add_res_or_tag_key(nodes, st, "structure", "minecraft:worldgen/structure", true);
        let bm = jcmd_add_lit(nodes, c, "biome", false);
        let _ = jcmd_add_res_or_tag_key(nodes, bm, "biome", "minecraft:worldgen/biome", true);
        let po = jcmd_add_lit(nodes, c, "poi", false);
        let _ = jcmd_add_res_or_tag_key(nodes, po, "poi", "minecraft:point_of_interest_type", true);
        return;
    }
    if nm == "spawnpoint" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let t = jcmd_add_players(nodes, c, "targets", true);
        let pos = jcmd_add_block_pos(nodes, t, "pos", true);
        let _ = jcmd_add_float(nodes, pos, "angle", true);
        return;
    }
    if nm == "setworldspawn" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let pos = jcmd_add_block_pos(nodes, c, "pos", true);
        let _ = jcmd_add_float(nodes, pos, "angle", true);
        return;
    }
    if nm == "op" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let p = jcmd_add_profile(nodes, c, "targets", true);
        let _ = jcmd_add_int(nodes, p, "level", true);
        return;
    }
    if nm == "deop" || nm == "pardon" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_profile(nodes, c, "targets", true);
        return;
    }
    if nm == "whitelist" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_lit(nodes, c, "on", true);
        let _ = jcmd_add_lit(nodes, c, "off", true);
        let _ = jcmd_add_lit(nodes, c, "list", true);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let r = jcmd_add_lit(nodes, c, "remove", false);
        let p = jcmd_add_profile(nodes, a, "targets", true);
        jcmd_add_child(nodes, r, p);
        return;
    }
    if nm == "kick" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_players(nodes, c, "targets", true);
        let _ = jcmd_add_message(nodes, t, "reason", true);
        return;
    }
    if nm == "ban" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let p = jcmd_add_profile(nodes, c, "targets", true);
        let _ = jcmd_add_message(nodes, p, "reason", true);
        return;
    }
    if nm == "perm" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let s0 = jcmd_add_lit(nodes, c, "check", false);
        let s1 = jcmd_add_lit(nodes, c, "group", false);
        let s2 = jcmd_add_lit(nodes, c, "set", false);
        let s3 = jcmd_add_lit(nodes, c, "grant", false);
        let s4 = jcmd_add_lit(nodes, c, "revoke", false);
        let s5 = jcmd_add_lit(nodes, c, "unset", false);
        let s6 = jcmd_add_lit(nodes, c, "oplevel", false);
        let p = jcmd_add_player(nodes, s0, "player", false);
        jcmd_add_child(nodes, s1, p);
        jcmd_add_child(nodes, s2, p);
        jcmd_add_child(nodes, s3, p);
        jcmd_add_child(nodes, s4, p);
        jcmd_add_child(nodes, s5, p);
        jcmd_add_child(nodes, s6, p);
        let _ = jcmd_add_greedy(nodes, p, "value", true);
        return;
    }
    if nm == "gamerule" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        for gi in command::GAMERULE_COUNT {
            let r = jcmd_add_lit(nodes, c, command::gamerule_name_at(gi), true);
            if command::gamerule_is_int(gi) {
                let _ = jcmd_add_int(nodes, r, "value", true);
            } else {
                let _ = jcmd_add_bool(nodes, r, "value", true);
            }
        }
        return;
    }
    if nm == "kill" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let _ = jcmd_add_entities(nodes, c, "targets", true);
        return;
    }
    if nm == "difficulty" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let _ = jcmd_add_lit(nodes, c, "peaceful", true);
        let _ = jcmd_add_lit(nodes, c, "easy", true);
        let _ = jcmd_add_lit(nodes, c, "normal", true);
        let _ = jcmd_add_lit(nodes, c, "hard", true);
        return;
    }
    if nm == "advancement" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let g = jcmd_add_lit(nodes, c, "grant", false);
        let r = jcmd_add_lit(nodes, c, "revoke", false);
        let t = jcmd_add_players(nodes, g, "targets", false);
        jcmd_add_child(nodes, r, t);
        let _ = jcmd_add_lit(nodes, t, "everything", true);
        let m0 = jcmd_add_lit(nodes, t, "only", false);
        let m1 = jcmd_add_lit(nodes, t, "from", false);
        let m2 = jcmd_add_lit(nodes, t, "through", false);
        let m3 = jcmd_add_lit(nodes, t, "until", false);
        let a = jcmd_add_res_loc(nodes, m0, "advancement", true);
        jcmd_add_child(nodes, m1, a);
        jcmd_add_child(nodes, m2, a);
        jcmd_add_child(nodes, m3, a);
        return;
    }
    if nm == "recipe" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let g = jcmd_add_lit(nodes, c, "give", false);
        let tk = jcmd_add_lit(nodes, c, "take", false);
        let t = jcmd_add_players(nodes, g, "targets", false);
        jcmd_add_child(nodes, tk, t);
        let _ = jcmd_add_lit(nodes, t, "*", true);
        let _ = jcmd_add_res_loc(nodes, t, "recipe", true);
        return;
    }
    if nm == "tick" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_lit(nodes, c, "query", true);
        let _ = jcmd_add_lit(nodes, c, "freeze", true);
        let _ = jcmd_add_lit(nodes, c, "unfreeze", true);
        let s0 = jcmd_add_lit(nodes, c, "step", true);
        let _ = jcmd_add_word(nodes, s0, "time", true);
        let s1 = jcmd_add_lit(nodes, c, "rate", false);
        let _ = jcmd_add_float(nodes, s1, "rate", true);
        let s2 = jcmd_add_lit(nodes, c, "sprint", true);
        let _ = jcmd_add_word(nodes, s2, "time", true);
        return;
    }
    let c = jcmd_add_lit(nodes, root_idx, nm, sp.optional_args);
    let _ = jcmd_add_greedy(nodes, c, "args", true);
}

fn encode_commands_for_level(out: u8[>..]&, op_level: u8) {
    var nodes: JavaCmdNode[>..] = [];
    // Node 0: root
    nodes.push(JavaCmdNode { flags: 0x00, name: "", parser_id: -1, prop_i32: 0, prop_str: "" });
    let total = command::total_spec_count();
    for i in total {
        let sp = command::spec_at(i);
        if command::spec_allowed_for_op_level(sp, op_level) {
            jcmd_attach_spec_tree(nodes, 0, sp);
        }
    }
    var body: u8[>..] = [];
    codec::write_i32(body, nodes.len as i32);
    for &n in nodes {
        body.push(n.flags);
        codec::write_i32(body, n.children.len as i32);
        for ci in n.children.len {
            codec::write_i32(body, n.children[ci]);
        }
        let ntype = n.flags & 0x03;
        if ntype == 1 {
            codec::write_string(body, n.name);
        } else if ntype == 2 {
            codec::write_string(body, n.name);
            codec::write_i32(body, n.parser_id);
            if n.parser_id == JCMD_PARSER_FLOAT || n.parser_id == JCMD_PARSER_INT {
                body.push(0x00); // no min/max bounds
            } else if n.parser_id == JCMD_PARSER_STRING {
                codec::write_i32(body, n.prop_i32); // 0 = SINGLE_WORD, 1 = QUOTABLE, 2 = GREEDY_PHRASE
            } else if n.parser_id == JCMD_PARSER_ENTITY {
                body.push(n.prop_i32 as u8); // 0x01 = single, 0x02 = playersOnly
            } else if n.parser_id == JCMD_PARSER_RESOURCE || n.parser_id == JCMD_PARSER_RESOURCE_OR_TAG_KEY {
                codec::write_string(body, n.prop_str);
            }
        }
    }
    codec::write_i32(body, 0); // root index = 0
    codec::frame_java_packet(out, CB_PLAY_COMMANDS, body);
}

fn encode_commands_basic(out: u8[>..]&) {
    encode_commands_for_level(out, 4);
}
