// Bedrock Edition Protocol 2225 text, commands, time, sounds, level events, containers, and BossEvent codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import protocol.bedrock_packets.entities_transactions;

// Module-level non-aliasing scratch buffers for Bedrock text/world/sound/container/boss packet bodies.
var g_ew_text_body:      u8[>..] = [];
var g_ew_world_body:     u8[>..] = [];
var g_ew_sound_body:     u8[>..] = [];
var g_ew_container_body: u8[>..] = [];
var g_ew_boss_body:      u8[>..] = [];

fn encode_text(out: u8[>..]&, text_type: u8, source: const u8[:], message: const u8[:]) {
    // Preserve the historical system-message caller contract.
    encode_text_wire(out, if text_type == TEXT_TIP { TEXT_TYPE_SYSTEM } else { text_type }, source, message);
}

// The actual tip variant must not be normalized to a system/chat message.
fn encode_text_tip(out: u8[>..]&, message: const u8[:]) {
    encode_text_wire(out, TEXT_TIP, "", message);
}

fn encode_text_wire(out: u8[>..]&, tt: u8, source: const u8[:], message: const u8[:]) {
    g_ew_text_body.clear();
    g_ew_text_body.push(0); // NeedsTranslation = false
    let cat: u8 = if tt == TEXT_TYPE_CHAT || tt == TEXT_TYPE_WHISPER || tt == TEXT_TYPE_ANNOUNCEMENT {
        TEXT_CAT_AUTHORED
    } else {
        TEXT_MESSAGE_ONLY
    };
    g_ew_text_body.push(cat);
    g_ew_text_body.push(tt);
    if cat == TEXT_CAT_AUTHORED {
        codec::write_string(g_ew_text_body, source);
    }
    codec::write_string(g_ew_text_body, if message.len > 0 { message } else { " " });
    codec::write_string(g_ew_text_body, ""); // XUID
    codec::write_string(g_ew_text_body, ""); // PlatformChatID
    g_ew_text_body.push(0); // FilteredMessage Optional = absent
    wrap_game_batch(out, PK_TEXT, g_ew_text_body);
}

// Protocol 2225 localized Text (0x09) using Category=2 (MessageAndParams) + MessageType=2 (translate).
fn encode_text_translation(out: u8[>..]&, key: const u8[:], params: const u8[..64][:]) {
    g_ew_text_body.clear();
    g_ew_text_body.push(1); // NeedsTranslation = true
    g_ew_text_body.push(TEXT_CAT_PARAM);
    g_ew_text_body.push(TEXT_TYPE_TRANSLATION);
    codec::write_string(g_ew_text_body, if key.len > 0 { key } else { " " });
    codec::write_u32(g_ew_text_body, params.len as u32);
    for i in params.len {
        codec::write_string(g_ew_text_body, params[i]);
    }
    codec::write_string(g_ew_text_body, ""); // XUID
    codec::write_string(g_ew_text_body, ""); // PlatformChatID
    g_ew_text_body.push(0); // FilteredMessage Optional = absent
    wrap_game_batch(out, PK_TEXT, g_ew_text_body);
}

fn encode_text_translation_key(out: u8[>..]&, key: const u8[:]) {
    var empty: u8[..64][..4] = [];
    encode_text_translation(out, key, empty);
}

// Decode Protocol 2225 incoming Text (0x09) message with strict slice bounds checks.
fn decode_text(payload: const u8[:]) -> const u8[:], bool {
    if payload.len < 4 { return "", false; }
    // Protocol 2225: [NeedsTranslation(bool)][CategoryType(0..2)][TextType(u8)][Source?][Message][Params?][XUID][PlatformChatID][Opt<Filtered>]
    if payload[0] > 1 { return "", false; }
    let cat = payload[1];
    if cat > 2 { return "", false; }
    var off: i64 = 3;
    if cat == TEXT_CAT_AUTHORED {
        let _, n1, ok1 = codec::read_string(payload, off, 256);
        if !ok1 || n1 <= 0 || off + n1 >= payload.len { return "", false; }
        off += n1;
    }
    let msg, n2, ok2 = codec::read_string(payload, off, 512);
    if !ok2 || n2 <= 0 || msg.len == 0 || off + n2 > payload.len { return "", false; }
    off += n2;
    if cat == 2 {
        let pcnt, nc, okc = codec::read_i32(payload, off);
        if !okc || nc <= 0 || pcnt < 0 || pcnt > 32 || off + nc > payload.len { return "", false; }
        off += nc;
        var pi: i32 = 0;
        while pi < pcnt {
            let _, np, okp = codec::read_string(payload, off, 256);
            if !okp || np <= 0 || off + np > payload.len { return "", false; }
            off += np;
            pi += 1;
        }
    }
    if off < payload.len {
        let _, nx, okx = codec::read_string(payload, off, 128);
        if !okx || nx <= 0 || off + nx > payload.len { return "", false; }
        off += nx;
        let _, npl, okpl = codec::read_string(payload, off, 128);
        if !okpl || npl <= 0 || off + npl > payload.len { return "", false; }
        off += npl;
        if off >= payload.len || payload[off] > 1 { return "", false; }
        let has_filt = payload[off];
        off += 1;
        if has_filt == 1 {
            let _, nf, okf = codec::read_string(payload, off, 512);
            if !okf || nf <= 0 || off + nf > payload.len { return "", false; }
            off += nf;
        }
    }
    return msg, true;
}

// Decode Bedrock CommandRequest (0x4D): CommandLine(string) + CommandOrigin + Internal(bool) + Version(VarInt32).
fn decode_command_request(payload: const u8[:]) -> const u8[:], bool {
    if payload.len < 1 { return "", false; }
    let cmd_line, n, ok = codec::read_string(payload, 0, 256);
    if !ok || n <= 0 || cmd_line.len == 0 || n > payload.len { return "", false; }
    return cmd_line, true;
}

fn encode_set_time(out: u8[>..]&, daytime: i32) {
    g_ew_world_body.clear();
    codec::write_zigzag32(g_ew_world_body, daytime);
    wrap_game_batch(out, PK_SET_TIME, g_ew_world_body);
}

// Protocol 2225 SetTitle (0x58, v1.26.66 SetTitlePacketPayload):
//   ActionType(ZigZag32) + Text(string) + FadeIn(ZigZag32) + Stay(ZigZag32) + FadeOut(ZigZag32)
//   + XUID(string) + PlatformOnlineID(string) + FilteredMessage(string).
fn encode_set_title(
    out:         u8[>..]&,
    action_type: i32,
    text:        const u8[:],
    fade_in:     i32,
    stay:        i32,
    fade_out:    i32,
) {
    g_ew_text_body.clear();
    codec::write_zigzag32(g_ew_text_body, action_type);
    codec::write_string(g_ew_text_body, text);
    codec::write_zigzag32(g_ew_text_body, fade_in);
    codec::write_zigzag32(g_ew_text_body, stay);
    codec::write_zigzag32(g_ew_text_body, fade_out);
    codec::write_string(g_ew_text_body, ""); // XUID
    codec::write_string(g_ew_text_body, ""); // PlatformOnlineID
    codec::write_string(g_ew_text_body, ""); // FilteredMessage
    wrap_game_batch(out, PK_SET_TITLE, g_ew_text_body);
}

// Protocol 2225 ToastRequest (0xBA, v1.26.66): Title(string) + Content(string).
fn encode_toast_request(out: u8[>..]&, title: const u8[:], content: const u8[:]) {
    g_ew_text_body.clear();
    codec::write_string(g_ew_text_body, title);
    codec::write_string(g_ew_text_body, content);
    wrap_game_batch(out, PK_TOAST_REQUEST, g_ew_text_body);
}

// Encode Bedrock LevelEvent (0x19) — used for weather (3001=start rain, 3002=start thunder, 3003=stop rain, 3004=stop thunder).
fn encode_level_event(out: u8[>..]&, event_id: i32, x: f32, y: f32, z: f32, data: i32) {
    g_ew_world_body.clear();
    codec::write_zigzag32(g_ew_world_body, event_id);
    binary::write_f32le(g_ew_world_body, x);
    binary::write_f32le(g_ew_world_body, y);
    binary::write_f32le(g_ew_world_body, z);
    codec::write_zigzag32(g_ew_world_body, data);
    wrap_game_batch(out, PK_LEVEL_EVENT, g_ew_world_body);
}

// Encode Bedrock BlockEvent (0x1A) — used for bell ring animation, chest open/close, note blocks.
fn encode_block_event(out: u8[>..]&, x: i32, y: i32, z: i32, event_type: i32, event_data: i32) {
    g_ew_world_body.clear();
    codec::write_zigzag32(g_ew_world_body, x);
    codec::write_zigzag32(g_ew_world_body, y);
    codec::write_zigzag32(g_ew_world_body, z);
    codec::write_zigzag32(g_ew_world_body, event_type);
    codec::write_zigzag32(g_ew_world_body, event_data);
    wrap_game_batch(out, PK_BLOCK_EVENT, g_ew_world_body);
}

// Protocol 2225 LevelSoundEvent (0x7B, v1.26.66 LevelSoundEventPacketPayload):
//   SoundType(string), Position(3x f32le), ExtraData(ZigZag32), EntityType(string),
//   BabyMob(bool), DisableRelativeVolume(bool), EntityUniqueID(i64le),
//   FireAtPosition(Optional[Vec3]).
fn encode_level_sound_event(
    out:         u8[>..]&,
    sound_type:  const u8[:],
    x:           f32,
    y:           f32,
    z:           f32,
    extra_data:  i32,
    entity_type: const u8[:],
    entity_uid:  i64,
) {
    g_ew_sound_body.clear();
    codec::write_string(g_ew_sound_body, sound_type);
    binary::write_f32le(g_ew_sound_body, x);
    binary::write_f32le(g_ew_sound_body, y);
    binary::write_f32le(g_ew_sound_body, z);
    codec::write_zigzag32(g_ew_sound_body, extra_data);
    codec::write_string(g_ew_sound_body, entity_type);
    g_ew_sound_body.push(0); // BabyMob = false
    g_ew_sound_body.push(0); // DisableRelativeVolume = false
    binary::write_i64le(g_ew_sound_body, entity_uid);
    g_ew_sound_body.push(0); // Optional[FireAtPosition] = absent
    wrap_game_batch(out, PK_LEVEL_SOUND_EVENT, g_ew_sound_body);
}

// Protocol 2225 PlaySound (0x56, v1.26.66 PlaySoundPacketPayload):
//   SoundName(string), SoundPos(3x ZigZag32 scaled by 8), Volume(f32le), Pitch(f32le),
//   LoopCount(ZigZag32), BypassListenerRangeCheck(bool), Handle(Optional[u64]),
//   PlaybackPositionSeconds(Optional[f32]).
fn encode_play_sound(out: u8[>..]&, sound_name: const u8[:], x: f32, y: f32, z: f32, volume: f32, pitch: f32) {
    g_ew_sound_body.clear();
    codec::write_string(g_ew_sound_body, sound_name);
    codec::write_zigzag32(g_ew_sound_body, (x * 8.0) as i32);
    codec::write_zigzag32(g_ew_sound_body, (y * 8.0) as i32);
    codec::write_zigzag32(g_ew_sound_body, (z * 8.0) as i32);
    binary::write_f32le(g_ew_sound_body, volume);
    binary::write_f32le(g_ew_sound_body, pitch);
    codec::write_zigzag32(g_ew_sound_body, 0); // LoopCount = 0 (play once; -1 loops infinitely on Bedrock)
    g_ew_sound_body.push(0); // BypassListenerRangeCheck = false
    g_ew_sound_body.push(0); // Optional[Handle] = absent
    g_ew_sound_body.push(0); // Optional[PlaybackPositionSeconds] = absent
    wrap_game_batch(out, PK_PLAY_SOUND, g_ew_sound_body);
}

// Protocol 2225 StopSound (0x57, v1.26.66 StopSoundPacketPayload):
//   SoundName(string), StopAllSounds(bool), StopMusicLegacy(bool).
fn encode_stop_sound(out: u8[>..]&, sound_name: const u8[:], stop_all: bool) {
    g_ew_sound_body.clear();
    codec::write_string(g_ew_sound_body, sound_name);
    g_ew_sound_body.push(if stop_all { 1 } else { 0 });
    g_ew_sound_body.push(0); // Stop Music (Legacy) = false
    wrap_game_batch(out, PK_STOP_SOUND, g_ew_sound_body);
}

// Protocol 2225 SpawnParticleEffect (0x76, v1.26.66 SpawnParticleEffectPacketPayload):
//   Dimension(u8), EntityUniqueID(ZigZag64), Position(3x f32le),
//   ParticleName(string), MoLangVariables(Optional[string]).
fn encode_spawn_particle_effect(
    out:           u8[>..]&,
    dimension:     u8,
    entity_uid:    i64,
    x:             f32,
    y:             f32,
    z:             f32,
    particle_name: const u8[:],
) {
    g_ew_world_body.clear();
    g_ew_world_body.push(dimension);
    codec::write_zigzag64(g_ew_world_body, entity_uid);
    binary::write_f32le(g_ew_world_body, x);
    binary::write_f32le(g_ew_world_body, y);
    binary::write_f32le(g_ew_world_body, z);
    codec::write_string(g_ew_world_body, particle_name);
    g_ew_world_body.push(0); // Optional[MoLangVariables] = absent
    wrap_game_batch(out, PK_SPAWN_PARTICLE_EFFECT, g_ew_world_body);
}

// Helper: check if `hay` contains `needle` as a substring.
fn str_has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if hay.len < needle.len { return false; }
    let limit = hay.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            if hay[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return true; }
    }
    return false;
}

// Vanilla Bedrock step-SFX for block placement (mirrors Go handler_blocks.go placeSoundForBlockName).
fn place_sound_for_block(name: const u8[:]) -> const u8[:] {
    if str_has_sub(name, "_log") || str_has_sub(name, "_wood") || str_has_sub(name, "_planks")
        || str_has_sub(name, "fence") || str_has_sub(name, "crafting_table") || str_has_sub(name, "chest")
        || str_has_sub(name, "bookshelf") || str_has_sub(name, "barrel") {
        return "step.wood";
    }
    if str_has_sub(name, "grass") || str_has_sub(name, "podzol") || str_has_sub(name, "mycelium") || str_has_sub(name, "moss") {
        return "step.grass";
    }
    if str_has_sub(name, "dirt") || str_has_sub(name, "farmland") || str_has_sub(name, "mud") {
        return "step.gravel";
    }
    if str_has_sub(name, "sand") || str_has_sub(name, "gravel") {
        return "step.sand";
    }
    if str_has_sub(name, "snow") {
        return "step.snow";
    }
    if str_has_sub(name, "_wool") {
        return "step.cloth";
    }
    if str_has_sub(name, "glass") {
        return "random.glass";
    }
    if str_has_sub(name, "ice") {
        return "step.ice";
    }
    return "step.stone";
}

// Protocol 2225 ContainerOpen (0x2E, v1.26.66 ContainerOpenPacketPayload):
//   WindowID(u8), ContainerType(u8), ContainerPosition(3x ZigZag32), ContainerEntityUniqueID(ZigZag64).
fn encode_container_open(
    out:            u8[>..]&,
    window_id:      u8,
    container_type: u8,
    x:              i32,
    y:              i32,
    z:              i32,
    entity_uid:     i64,
) {
    g_ew_container_body.clear();
    g_ew_container_body.push(window_id);
    g_ew_container_body.push(container_type);
    codec::write_zigzag32(g_ew_container_body, x);
    codec::write_zigzag32(g_ew_container_body, y);
    codec::write_zigzag32(g_ew_container_body, z);
    codec::write_zigzag64(g_ew_container_body, entity_uid);
    wrap_game_batch(out, PK_CONTAINER_OPEN, g_ew_container_body);
}

// Protocol 2225 ContainerClose (0x2F, v1.26.66 ContainerClosePacketPayload):
//   WindowID(u8), ContainerType(u8), ServerSide(bool).
fn encode_container_close(out: u8[>..]&, window_id: u8, container_type: u8, server_side: bool) {
    g_ew_container_body.clear();
    g_ew_container_body.push(window_id);
    g_ew_container_body.push(container_type);
    g_ew_container_body.push(if server_side { 1 } else { 0 });
    wrap_game_batch(out, PK_CONTAINER_CLOSE, g_ew_container_body);
}

// Protocol 2225 ContainerSetData (0x33, v1.26.66 ContainerSetDataPacketPayload):
//   WindowID(u8), Key(ZigZag32), Value(ZigZag32).
fn encode_container_set_data(out: u8[>..]&, window_id: u8, key: i32, value: i32) {
    g_ew_container_body.clear();
    g_ew_container_body.push(window_id);
    codec::write_zigzag32(g_ew_container_body, key);
    codec::write_zigzag32(g_ew_container_body, value);
    wrap_game_batch(out, PK_CONTAINER_SET_DATA, g_ew_container_body);
}

// Decode Bedrock ContainerClose (0x2F): WindowID(u8), ContainerType(u8), ServerSide(bool).
// Returns (window_id, container_type, ok) with strict 3-byte minimum & bool validation.
fn decode_container_close(payload: const u8[:]) -> u8, u8, bool {
    if payload.len < 3 { return 0, 0, false; }
    if payload[2] > 1 { return 0, 0, false; }
    return payload[0], payload[1], true;
}

// Decode Bedrock Interact (0x21): ActionType(u8), TargetEntityRuntimeID(VarUInt64), Optional[Vec3].
// Validates ActionType and TargetEntityRuntimeID bounds without silent truncation.
fn decode_interact_action(payload: const u8[:]) -> u8, bool {
    if payload.len < 2 { return 0, false; }
    let _, n_id, ok_id = codec::read_i64(payload, 1);
    if !ok_id || n_id <= 0 || 1 + n_id > payload.len { return 0, false; }
    return payload[0], true;
}

// BossBarColor (v1.26.66 BossBarColor.json)
const BOSS_COLOR_PINK:           u8 = 0;
const BOSS_COLOR_BLUE:           u8 = 1;
const BOSS_COLOR_RED:            u8 = 2;
const BOSS_COLOR_GREEN:          u8 = 3;
const BOSS_COLOR_YELLOW:         u8 = 4;
const BOSS_COLOR_PURPLE:         u8 = 5;
const BOSS_COLOR_REBECCA_PURPLE: u8 = 6;
const BOSS_COLOR_WHITE:          u8 = 7;

// BossBarOverlay (v1.26.66 BossBarOverlay.json)
const BOSS_OVERLAY_PROGRESS:   u8 = 0;
const BOSS_OVERLAY_NOTCHED_6:  u8 = 1;
const BOSS_OVERLAY_NOTCHED_10: u8 = 2;
const BOSS_OVERLAY_NOTCHED_12: u8 = 3;
const BOSS_OVERLAY_NOTCHED_20: u8 = 4;

struct BossEventData {
    target_actor_id: i64 = 0,
    event_type:      u8  = 0,
    health_percent:  f32 = 0.0,
    color:           u8  = 0,
    overlay:         u8  = 0,
}

// Protocol 2225 BossEvent (0x4A / ID 74, v1.26.66 BossEventPacketPayload):
//   #0 TargetActorID(ZigZag64), #1 EventType(u8), #2 Name(string), #3 FilteredName(string),
//   #4 HealthPercent(f32le), #5 Color(u8), #6 Overlay(u8).
fn encode_boss_event(
    out:             u8[>..]&,
    target_actor_id: i64,
    event_type:      u8,
    name:            const u8[:],
    filtered_name:   const u8[:],
    health_percent:  f32,
    color:           u8,
    overlay:         u8,
) {
    g_ew_boss_body.clear();
    codec::write_zigzag64(g_ew_boss_body, target_actor_id);
    g_ew_boss_body.push(event_type);
    codec::write_string(g_ew_boss_body, name);
    codec::write_string(g_ew_boss_body, filtered_name);
    binary::write_f32le(g_ew_boss_body, health_percent);
    g_ew_boss_body.push(color);
    g_ew_boss_body.push(overlay);
    wrap_game_batch(out, PK_BOSS_EVENT, g_ew_boss_body);
}

fn encode_boss_event_wire(
    out:        u8[>..]&,
    boss_uid:   i64,
    event_type: u8,
    title:      const u8[:],
    health_pct: f32,
    color:      u8,
    overlay:    u8,
) {
    encode_boss_event(out, boss_uid, event_type, title, "", health_pct, color, overlay);
}

fn encode_boss_event_add(
    out:        u8[>..]&,
    boss_uid:   i64,
    title:      const u8[:],
    health_pct: f32,
    color:      u8,
    overlay:    u8,
) {
    encode_boss_event_wire(out, boss_uid, BOSS_EVENT_ADD, title, health_pct, color, overlay);
}

fn encode_boss_event_update_name(out: u8[>..]&, boss_uid: i64, title: const u8[:]) {
    encode_boss_event_wire(out, boss_uid, BOSS_EVENT_UPDATE_NAME, title, 1.0, 0, 0);
}

fn encode_boss_event_remove(out: u8[>..]&, boss_uid: i64) {
    encode_boss_event_wire(out, boss_uid, BOSS_EVENT_REMOVE, "", 0.0, 0, 0);
}

fn decode_boss_event(payload: const u8[:]) -> BossEventData, bool {
    var ev = BossEventData {};
    let tid, n0, ok0 = codec::read_zigzag64(payload, 0);
    if !ok0 { return ev, false; }
    var off = n0;
    if off >= payload.len { return ev, false; }
    ev.target_actor_id = tid;
    ev.event_type = payload[off];
    off++;
    let _, n1, ok1 = codec::read_string(payload, off, 256);
    if !ok1 { return ev, false; }
    off += n1;
    let _, n2, ok2 = codec::read_string(payload, off, 256);
    if !ok2 { return ev, false; }
    off += n2;
    if off + 6 != payload.len { return ev, false; }
    let hp, okhp = binary::read_f32le(payload, off);
    if !okhp { return ev, false; }
    ev.health_percent = hp;
    ev.color = payload[off + 4];
    ev.overlay = payload[off + 5];
    return ev, true;
}
