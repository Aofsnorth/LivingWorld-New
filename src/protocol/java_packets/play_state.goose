// Java Edition Protocol 777 configuration, login/play state, weather, and command encoders.
namespace java_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.java_packets.constants;
import command.registry;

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

struct JavaCmdNode {
    flags:     u8          = 0,
    children:  i32[..64]   = [],
    name:      const u8[:] = "",
    parser_id: i32         = -1,  // -1 = root/literal, 3 = brigadier:integer, 5 = brigadier:string, 6 = minecraft:entity
    str_mode:  i32         = 0,   // parser 5: 0=SINGLE_WORD, 2=GREEDY_PHRASE; parser 6: entity flags (2=players, 3=single player)
}

fn jcmd_add_child(nodes: JavaCmdNode[>..]&, parent: i32, child: i32) {
    if parent >= 0 && parent < nodes.len && nodes[parent].children.len < 64 {
        nodes[parent].children.push(child);
    }
}

fn jcmd_add_lit(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    let idx = nodes.len as i32;
    let fl: u8 = if exec { 0x05 } else { 0x01 };
    nodes.push(JavaCmdNode { flags: fl, name: name, parser_id: -1, str_mode: 0 });
    jcmd_add_child(nodes, parent, idx);
    return idx;
}

fn jcmd_add_word(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    let idx = nodes.len as i32;
    let fl: u8 = if exec { 0x06 } else { 0x02 };
    nodes.push(JavaCmdNode { flags: fl, name: name, parser_id: 5, str_mode: 0 });
    jcmd_add_child(nodes, parent, idx);
    return idx;
}

fn jcmd_add_greedy(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    let idx = nodes.len as i32;
    let fl: u8 = if exec { 0x06 } else { 0x02 };
    nodes.push(JavaCmdNode { flags: fl, name: name, parser_id: 5, str_mode: 2 });
    jcmd_add_child(nodes, parent, idx);
    return idx;
}

fn jcmd_add_int(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    let idx = nodes.len as i32;
    let fl: u8 = if exec { 0x06 } else { 0x02 };
    nodes.push(JavaCmdNode { flags: fl, name: name, parser_id: 3, str_mode: 0 });
    jcmd_add_child(nodes, parent, idx);
    return idx;
}

fn jcmd_add_players(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    let idx = nodes.len as i32;
    let fl: u8 = if exec { 0x06 } else { 0x02 };
    nodes.push(JavaCmdNode { flags: fl, name: name, parser_id: 6, str_mode: 2 });
    jcmd_add_child(nodes, parent, idx);
    return idx;
}

fn jcmd_add_player(nodes: JavaCmdNode[>..]&, parent: i32, name: const u8[:], exec: bool) -> i32 {
    let idx = nodes.len as i32;
    let fl: u8 = if exec { 0x06 } else { 0x02 };
    nodes.push(JavaCmdNode { flags: fl, name: name, parser_id: 6, str_mode: 3 });
    jcmd_add_child(nodes, parent, idx);
    return idx;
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
        let p = jcmd_add_player(nodes, c, "player", false);
        let _ = jcmd_add_greedy(nodes, p, "message", true);
        return;
    }
    if nm == "me" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_greedy(nodes, c, "action", true);
        return;
    }
    if nm == "say" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_greedy(nodes, c, "message", true);
        return;
    }
    if nm == "gamemode" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let m0 = jcmd_add_lit(nodes, c, "survival", true);
        let m1 = jcmd_add_lit(nodes, c, "creative", true);
        let m2 = jcmd_add_lit(nodes, c, "adventure", true);
        let m3 = jcmd_add_lit(nodes, c, "spectator", true);
        let t = jcmd_add_players(nodes, m0, "targets", true);
        jcmd_add_child(nodes, m1, t);
        jcmd_add_child(nodes, m2, t);
        jcmd_add_child(nodes, m3, t);
        return;
    }
    if nm == "tp" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_word(nodes, c, "target", true);
        let _ = jcmd_add_greedy(nodes, t, "destination", true);
        return;
    }
    if nm == "give" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_players(nodes, c, "targets", false);
        let it = jcmd_add_word(nodes, t, "item", true);
        let _ = jcmd_add_int(nodes, it, "count", true);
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
        let e = jcmd_add_word(nodes, c, "entity", true);
        let _ = jcmd_add_greedy(nodes, e, "pos", true);
        return;
    }
    if nm == "setblock" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let x = jcmd_add_word(nodes, c, "x", false);
        let y = jcmd_add_word(nodes, x, "y", false);
        let z = jcmd_add_word(nodes, y, "z", false);
        let b = jcmd_add_word(nodes, z, "block", true);
        let _ = jcmd_add_lit(nodes, b, "replace", true);
        let _ = jcmd_add_lit(nodes, b, "keep", true);
        let _ = jcmd_add_lit(nodes, b, "destroy", true);
        return;
    }
    if nm == "fill" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let x1 = jcmd_add_word(nodes, c, "x1", false);
        let y1 = jcmd_add_word(nodes, x1, "y1", false);
        let z1 = jcmd_add_word(nodes, y1, "z1", false);
        let x2 = jcmd_add_word(nodes, z1, "x2", false);
        let y2 = jcmd_add_word(nodes, x2, "y2", false);
        let z2 = jcmd_add_word(nodes, y2, "z2", false);
        let b = jcmd_add_word(nodes, z2, "block", true);
        let _ = jcmd_add_lit(nodes, b, "replace", true);
        let _ = jcmd_add_lit(nodes, b, "keep", true);
        let _ = jcmd_add_lit(nodes, b, "destroy", true);
        let _ = jcmd_add_lit(nodes, b, "hollow", true);
        let _ = jcmd_add_lit(nodes, b, "outline", true);
        return;
    }
    if nm == "xp" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let s = jcmd_add_lit(nodes, c, "set", false);
        let q = jcmd_add_lit(nodes, c, "query", false);
        let t_as = jcmd_add_players(nodes, a, "targets", false);
        jcmd_add_child(nodes, s, t_as);
        let _ = jcmd_add_word(nodes, t_as, "amount", true);
        let t_q = jcmd_add_player(nodes, q, "targets", true);
        let _ = jcmd_add_lit(nodes, t_q, "points", true);
        let _ = jcmd_add_lit(nodes, t_q, "levels", true);
        return;
    }
    if nm == "effect" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let g = jcmd_add_lit(nodes, c, "give", false);
        let tg = jcmd_add_players(nodes, g, "targets", false);
        let eg = jcmd_add_word(nodes, tg, "effect", true);
        let sec = jcmd_add_int(nodes, eg, "seconds", true);
        let _ = jcmd_add_int(nodes, sec, "amplifier", true);
        let cl = jcmd_add_lit(nodes, c, "clear", false);
        let tc = jcmd_add_players(nodes, cl, "targets", true);
        let _ = jcmd_add_word(nodes, tc, "effect", true);
        return;
    }
    if nm == "op" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let p = jcmd_add_player(nodes, c, "player", true);
        let _ = jcmd_add_int(nodes, p, "level", true);
        return;
    }
    if nm == "deop" || nm == "pardon" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_player(nodes, c, "player", true);
        return;
    }
    if nm == "whitelist" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_lit(nodes, c, "on", true);
        let _ = jcmd_add_lit(nodes, c, "off", true);
        let _ = jcmd_add_lit(nodes, c, "list", true);
        let a = jcmd_add_lit(nodes, c, "add", false);
        let r = jcmd_add_lit(nodes, c, "remove", false);
        let p = jcmd_add_player(nodes, a, "player", true);
        jcmd_add_child(nodes, r, p);
        return;
    }
    if nm == "kick" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let t = jcmd_add_players(nodes, c, "targets", true);
        let _ = jcmd_add_greedy(nodes, t, "reason", true);
        return;
    }
    if nm == "ban" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let p = jcmd_add_player(nodes, c, "player", true);
        let _ = jcmd_add_greedy(nodes, p, "reason", true);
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
        let r = jcmd_add_word(nodes, c, "rule", true);
        let _ = jcmd_add_word(nodes, r, "value", true);
        return;
    }
    if nm == "kill" {
        let c = jcmd_add_lit(nodes, root_idx, nm, true);
        let _ = jcmd_add_players(nodes, c, "targets", true);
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
        let a = jcmd_add_word(nodes, m0, "advancement", true);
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
        let _ = jcmd_add_word(nodes, t, "recipe", true);
        return;
    }
    if nm == "tick" {
        let c = jcmd_add_lit(nodes, root_idx, nm, false);
        let _ = jcmd_add_lit(nodes, c, "query", true);
        let _ = jcmd_add_lit(nodes, c, "freeze", true);
        let _ = jcmd_add_lit(nodes, c, "unfreeze", true);
        let s0 = jcmd_add_lit(nodes, c, "step", true);
        let s1 = jcmd_add_lit(nodes, c, "rate", false);
        let s2 = jcmd_add_lit(nodes, c, "sprint", true);
        let v = jcmd_add_word(nodes, s0, "value", true);
        jcmd_add_child(nodes, s1, v);
        jcmd_add_child(nodes, s2, v);
        return;
    }
    let c = jcmd_add_lit(nodes, root_idx, nm, sp.optional_args);
    let _ = jcmd_add_greedy(nodes, c, "args", true);
}

fn encode_commands_for_level(out: u8[>..]&, op_level: u8) {
    var nodes: JavaCmdNode[>..] = [];
    // Node 0: root
    nodes.push(JavaCmdNode { flags: 0x00, name: "", parser_id: -1, str_mode: 0 });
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
            if n.parser_id == 3 {
                body.push(0x00); // brigadier:integer flags (no min/max)
            } else if n.parser_id == 5 {
                codec::write_i32(body, n.str_mode); // 0 = SINGLE_WORD, 2 = GREEDY_PHRASE
            } else if n.parser_id == 6 {
                body.push(n.str_mode as u8); // minecraft:entity flags (0x01=single, 0x02=playersOnly)
            }
        }
    }
    codec::write_i32(body, 0); // root index = 0
    codec::frame_java_packet(out, CB_PLAY_COMMANDS, body);
}

fn encode_commands_basic(out: u8[>..]&) {
    encode_commands_for_level(out, 4);
}
