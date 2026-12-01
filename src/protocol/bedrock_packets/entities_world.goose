// Bedrock Edition Protocol 2225 text, commands, time, sounds, level events, containers, and InventoryTransaction codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import protocol.bedrock_packets.entities_items;

fn encode_text(out: u8[>..]&, text_type: u8, source: const u8[:], message: const u8[:]) {
    // Preserve the historical system-message caller contract.
    encode_text_wire(out, if text_type == 5 { 6 } else { text_type }, source, message);
}

// The actual tip variant must not be normalized to a system/chat message.
fn encode_text_tip(out: u8[>..]&, message: const u8[:]) {
    encode_text_wire(out, TEXT_TIP, "", message);
}

fn encode_text_wire(out: u8[>..]&, tt: u8, source: const u8[:], message: const u8[:]) {
    var body: u8[>..] = [];
    body.push(0); // NeedsTranslation = false
    let cat: u8 = if tt == 1 || tt == 7 || tt == 8 { 1 } else { TEXT_MESSAGE_ONLY };
    body.push(cat);
    body.push(tt);
    if cat == 1 {
        codec::write_string(body, source);
    }
    codec::write_string(body, if message.len > 0 { message } else { " " });
    codec::write_string(body, ""); // XUID
    codec::write_string(body, ""); // PlatformChatID
    body.push(0); // FilteredMessage Optional = absent
    wrap_game_batch(out, PK_TEXT, body);
}

// Decode Protocol 2225 incoming Text (0x09) message.
fn decode_text(payload: const u8[:]) -> const u8[:], bool {
    if payload.len < 4 { return "", false; }
    // Protocol 2225: [NeedsTranslation(1)][CategoryType(1)][TextType(1)][Source?][Message]
    let cat = payload[1];
    var off: i64 = 3;
    if cat == 1 {
        let _, n1, ok1 = codec::read_string(payload, off, 256);
        if !ok1 { return "", false; }
        off += n1;
    }
    let msg, _, ok2 = codec::read_string(payload, off, 512);
    if ok2 && msg.len > 0 { return msg, true; }
    return "", false;
}

// Decode Bedrock CommandRequest (0x4D): CommandLine(string) + CommandOrigin + Internal(bool) + Version(VarInt32).
fn decode_command_request(payload: const u8[:]) -> const u8[:], bool {
    let cmd_line, _, ok = codec::read_string(payload, 0, 256);
    if !ok { return "", false; }
    return cmd_line, true;
}

fn encode_set_time(out: u8[>..]&, daytime: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, daytime);
    wrap_game_batch(out, PK_SET_TIME, body);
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
    var body: u8[>..] = [];
    codec::write_zigzag32(body, action_type);
    codec::write_string(body, text);
    codec::write_zigzag32(body, fade_in);
    codec::write_zigzag32(body, stay);
    codec::write_zigzag32(body, fade_out);
    codec::write_string(body, ""); // XUID
    codec::write_string(body, ""); // PlatformOnlineID
    codec::write_string(body, ""); // FilteredMessage
    wrap_game_batch(out, PK_SET_TITLE, body);
}

// Protocol 2225 ToastRequest (0xBA, gophertunnel v1.62.0): Title(string) + Content(string).
fn encode_toast_request(out: u8[>..]&, title: const u8[:], content: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_string(body, title);
    codec::write_string(body, content);
    wrap_game_batch(out, PK_TOAST_REQUEST, body);
}

// Encode Bedrock LevelEvent (0x19) — used for weather (3001=start rain, 3002=start thunder, 3003=stop rain, 3004=stop thunder).
fn encode_level_event(out: u8[>..]&, event_id: i32, x: f32, y: f32, z: f32, data: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, event_id);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    codec::write_zigzag32(body, data);
    wrap_game_batch(out, PK_LEVEL_EVENT, body);
}

// Encode Bedrock BlockEvent (0x1A) — used for bell ring animation, chest open/close, note blocks.
fn encode_block_event(out: u8[>..]&, x: i32, y: i32, z: i32, event_type: i32, event_data: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, x);
    codec::write_zigzag32(body, y);
    codec::write_zigzag32(body, z);
    codec::write_zigzag32(body, event_type);
    codec::write_zigzag32(body, event_data);
    wrap_game_batch(out, PK_BLOCK_EVENT, body);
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
    var body: u8[>..] = [];
    codec::write_string(body, sound_type);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    codec::write_zigzag32(body, extra_data);
    codec::write_string(body, entity_type);
    body.push(0); // BabyMob = false
    body.push(0); // DisableRelativeVolume = false
    binary::write_i64le(body, entity_uid);
    body.push(0); // Optional[FireAtPosition] = absent
    wrap_game_batch(out, PK_LEVEL_SOUND_EVENT, body);
}

// Protocol 2225 PlaySound (0x56, v1.26.66 PlaySoundPacketPayload):
//   SoundName(string), SoundPos(3x ZigZag32 scaled by 8), Volume(f32le), Pitch(f32le),
//   LoopCount(ZigZag32), BypassListenerRangeCheck(bool), Handle(Optional[u64]),
//   PlaybackPositionSeconds(Optional[f32]).
fn encode_play_sound(out: u8[>..]&, sound_name: const u8[:], x: f32, y: f32, z: f32, volume: f32, pitch: f32) {
    var body: u8[>..] = [];
    codec::write_string(body, sound_name);
    codec::write_zigzag32(body, (x * 8.0) as i32);
    codec::write_zigzag32(body, (y * 8.0) as i32);
    codec::write_zigzag32(body, (z * 8.0) as i32);
    binary::write_f32le(body, volume);
    binary::write_f32le(body, pitch);
    codec::write_zigzag32(body, 0); // LoopCount = 0 (play once; -1 loops infinitely on Bedrock)
    body.push(0); // BypassListenerRangeCheck = false
    body.push(0); // Optional[Handle] = absent
    body.push(0); // Optional[PlaybackPositionSeconds] = absent
    wrap_game_batch(out, PK_PLAY_SOUND, body);
}

// Protocol 2225 StopSound (0x57, v1.26.66 StopSoundPacketPayload):
//   SoundName(string), StopAllSounds(bool), StopMusicLegacy(bool).
fn encode_stop_sound(out: u8[>..]&, sound_name: const u8[:], stop_all: bool) {
    var body: u8[>..] = [];
    codec::write_string(body, sound_name);
    body.push(if stop_all { 1 } else { 0 });
    body.push(0); // Stop Music (Legacy) = false
    wrap_game_batch(out, PK_STOP_SOUND, body);
}

// Protocol 2225 SpawnParticleEffect (0x76, v1.26.66 SpawnParticleEffectPacketPayload):
//   Dimension(u8), EntityUniqueID(ZigZag64), Position(3x f32le),
//   ParticleName(string), MoLangVariables(Optional[string]).
const PK_SPAWN_PARTICLE_EFFECT: i32 = 0x76;

fn encode_spawn_particle_effect(
    out:           u8[>..]&,
    dimension:     u8,
    entity_uid:    i64,
    x:             f32,
    y:             f32,
    z:             f32,
    particle_name: const u8[:],
) {
    var body: u8[>..] = [];
    body.push(dimension);
    codec::write_zigzag64(body, entity_uid);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    codec::write_string(body, particle_name);
    body.push(0); // Optional[MoLangVariables] = absent
    wrap_game_batch(out, PK_SPAWN_PARTICLE_EFFECT, body);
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
    var body: u8[>..] = [];
    body.push(window_id);
    body.push(container_type);
    codec::write_zigzag32(body, x);
    codec::write_zigzag32(body, y);
    codec::write_zigzag32(body, z);
    codec::write_zigzag64(body, entity_uid);
    wrap_game_batch(out, PK_CONTAINER_OPEN, body);
}

// Protocol 2225 ContainerClose (0x2F, v1.26.66 ContainerClosePacketPayload):
//   WindowID(u8), ContainerType(u8), ServerSide(bool).
fn encode_container_close(out: u8[>..]&, window_id: u8, container_type: u8, server_side: bool) {
    var body: u8[>..] = [];
    body.push(window_id);
    body.push(container_type);
    body.push(if server_side { 1 } else { 0 });
    wrap_game_batch(out, PK_CONTAINER_CLOSE, body);
}

// Protocol 2225 ContainerSetData (0x33, v1.26.66 ContainerSetDataPacketPayload):
//   WindowID(u8), Key(ZigZag32), Value(ZigZag32).
fn encode_container_set_data(out: u8[>..]&, window_id: u8, key: i32, value: i32) {
    var body: u8[>..] = [];
    body.push(window_id);
    codec::write_zigzag32(body, key);
    codec::write_zigzag32(body, value);
    wrap_game_batch(out, PK_CONTAINER_SET_DATA, body);
}

// Decode Bedrock ContainerClose (0x2F): returns (window_id, container_type, ok).
fn decode_container_close(payload: const u8[:]) -> u8, u8, bool {
    if payload.len < 2 { return 0, 0, false; }
    return payload[0], payload[1], true;
}

// Decode Bedrock Interact (0x21): ActionType(u8), TargetEntityRuntimeID(VarUInt64), Optional[Vec3].
fn decode_interact_action(payload: const u8[:]) -> u8, bool {
    if payload.len < 1 { return 0, false; }
    return payload[0], true;
}

const INV_ACT_SRC_CONTAINER: i32 = 0;
const INV_ACT_SRC_WORLD:     i32 = 2;
const INV_ACT_SRC_CREATIVE:  i32 = 3;

struct InvAction {
    source_type: i32  = 0,
    has_window:  bool = false,
    window_id:   i32  = 0,
    slot:        i32  = 0,
    old_net_id:  i32  = 0,
    old_count:   u16  = 0,
    new_net_id:  i32  = 0,
    new_count:   u16  = 0,
}

struct InvTx {
    legacy_id:             i32             = 0,
    tx_type:               i32             = 0, // 0=Normal, 1=Mismatch, 2=UseItem, 3=UseItemOnEntity, 4=ReleaseItem
    action_type:           i32             = 0, // UseItem: 0=Place, 1=Use, 2=Destroy, 3=UseAsAttack; UseItemOnEntity: 0=Interact, 1=Attack, 2=ItemInteract
    bx:                    i32             = 0,
    by:                    i32             = 0,
    bz:                    i32             = 0,
    face:                  i32             = 0,
    hotbar_slot:           i32             = 0,
    hand:                  u8              = 0, // Protocol 2225 HandSlot (0=Mainhand, 1=Offhand)
    target_block_id:       u32             = 0,
    client_prediction:     u8              = 0,
    client_cooldown_state: u8              = 0,
    target_runtime:        u64             = 0,
    actions:               InvAction[..16] = [],
}

// Decode Protocol 2225 Bedrock InventoryTransaction (0x1E, v1.26.66 InventoryTransactionPacketPayload) for
// Normal/Mismatch (drops & container transfers), UseItem, UseItemOnEntity, and ReleaseItem.
fn decode_inventory_transaction(payload: const u8[:]) -> InvTx, bool {
    var tx = InvTx {};
    let legacy_id, n1, ok1 = codec::read_zigzag32(payload, 0);
    if !ok1 { return tx, false; }
    tx.legacy_id = legacy_id;
    var off = n1;
    if off >= payload.len { return tx, false; }
    let has_legacy = payload[off];
    off++;
    if has_legacy != 0 {
        let lcnt, nl, okl = codec::read_i32(payload, off);
        if !okl || lcnt < 0 || lcnt > 64 { return tx, false; }
        off += nl;
        for _ in lcnt {
            if off >= payload.len { return tx, false; }
            off++; // ContainerID (u8)
            let slen, ns, oks = codec::read_i32(payload, off);
            if !oks || slen < 0 || off + ns + slen > payload.len { return tx, false; }
            off += ns + slen;
        }
    }
    let tx_type, n2, ok2 = codec::read_i32(payload, off);
    if !ok2 { return tx, false; }
    off += n2;
    tx.tx_type = tx_type;
    let act_cnt, n3, ok3 = codec::read_i32(payload, off);
    if !ok3 || act_cnt < 0 || act_cnt > 64 { return tx, false; }
    off += n3;
    for _ in act_cnt {
        let src_type, ns1, oks1 = codec::read_i32(payload, off);
        if !oks1 { return tx, false; }
        off += ns1;
        if off >= payload.len { return tx, false; }
        let has_win = payload[off] != 0;
        off++;
        var win_id: i32 = 0;
        if has_win {
            if off >= payload.len { return tx, false; }
            win_id = payload[off] as! i8;
            off++;
        }
        if off >= payload.len { return tx, false; }
        let has_flags = payload[off] != 0;
        off++;
        if has_flags {
            let _, nf, okf = codec::read_i32(payload, off);
            if !okf { return tx, false; }
            off += nf;
        }
        let islot, nsl, oksl = codec::read_i32(payload, off);
        if !oksl { return tx, false; }
        off += nsl;
        let old_id, old_cnt, off_old, ok_old = read_item_instance(payload, off);
        if !ok_old { return tx, false; }
        off = off_old;
        let new_id, new_cnt, off_new, ok_new = read_item_instance(payload, off);
        if !ok_new { return tx, false; }
        off = off_new;
        if tx.actions.len < 16 {
            tx.actions.push(InvAction {
                source_type: src_type,
                has_window:  has_win,
                window_id:   win_id,
                slot:        islot,
                old_net_id:  old_id,
                old_count:   old_cnt,
                new_net_id:  new_id,
                new_count:   new_cnt,
            });
        }
    }

    if tx_type == 0 || tx_type == 1 {
        // NormalTransactionData / MismatchTransactionData: no extra trailing fields
        return tx, true;
    }
    if tx_type == 2 {
        // Protocol 2225 ItemUseInventoryTransaction (v1.26.66):
        // #1 ActionType(zz32), #2 TriggerType(u8), #3 Position(3*zz32), #4 Face(u8), #5 Slot(zz32),
        // #6 Hand(u8), #7 Item(NetworkItemStackDescriptor), #8 FromPos(Vec3), #9 ClickPos(Vec3),
        // #10 TargetBlockId(u32), #11 ClientInteractPrediction(u8), #12 ClientCooldownState(u8).
        let action, m1, o1 = codec::read_zigzag32(payload, off);
        if !o1 { return tx, false; }
        off += m1;
        if off >= payload.len { return tx, false; }
        off++; // TriggerType (u8)
        let bx, m2, o2 = codec::read_zigzag32(payload, off);
        if !o2 { return tx, false; }
        off += m2;
        let by, m3, o3 = codec::read_zigzag32(payload, off);
        if !o3 { return tx, false; }
        off += m3;
        let bz, m4, o4 = codec::read_zigzag32(payload, off);
        if !o4 { return tx, false; }
        off += m4;
        if off >= payload.len { return tx, false; }
        let face = payload[off] as i32;
        off++;
        let hslot, m6, o6 = codec::read_zigzag32(payload, off);
        if !o6 { return tx, false; }
        off += m6;
        tx.action_type = action;
        tx.bx = bx;
        tx.by = by;
        tx.bz = bz;
        tx.face = face;
        tx.hotbar_slot = hslot;
        if off < payload.len {
            tx.hand = payload[off];
            off++;
            let _, _, off_it, ok_it = read_item_instance(payload, off);
            if ok_it && off_it + 24 <= payload.len {
                off = off_it + 24; // FromPosition(12B) + ClickPosition(12B)
                let tbid, ntbid, oktb = codec::read_i32(payload, off);
                if oktb {
                    tx.target_block_id = tbid as! u32;
                    off += ntbid;
                    if off < payload.len {
                        tx.client_prediction = payload[off];
                        off++;
                    }
                    if off < payload.len {
                        tx.client_cooldown_state = payload[off];
                        off++;
                    }
                }
            }
        }
        return tx, true;
    }
    if tx_type == 3 {
        // Protocol 2225 ItemUseOnActorInventoryTransaction:
        // TargetEntityRuntimeID(u64), ActionType(zz32), HotBarSlot(zz32), Hand(u8), ...
        let target, m1, o1 = codec::read_i64(payload, off);
        if !o1 { return tx, false; }
        off += m1;
        let action, m2, o2 = codec::read_zigzag32(payload, off);
        if !o2 { return tx, false; }
        off += m2;
        let hslot, m3, o3 = codec::read_zigzag32(payload, off);
        if !o3 { return tx, false; }
        off += m3;
        if off < payload.len {
            tx.hand = payload[off];
            off++;
        }
        tx.target_runtime = target as! u64;
        tx.action_type = action;
        tx.hotbar_slot = hslot;
        return tx, true;
    }
    if tx_type == 4 {
        // Protocol 2225 ItemReleaseInventoryTransaction:
        // ActionType(zz32), HotBarSlot(zz32), ItemInHand(ItemInstance), HeadPosition(3*f32le), Hand(u8)
        let action, m1, o1 = codec::read_zigzag32(payload, off);
        if !o1 { return tx, false; }
        off += m1;
        let hslot, m2, o2 = codec::read_zigzag32(payload, off);
        if !o2 { return tx, false; }
        off += m2;
        if off < payload.len {
            let _, _, off_item, ok_item = read_item_instance(payload, off);
            if ok_item {
                off = off_item;
                if off + 12 < payload.len {
                    off += 12; // HeadPosition (3x f32le)
                    tx.hand = payload[off];
                    off++;
                }
            }
        }
        tx.action_type = action;
        tx.hotbar_slot = hslot;
        return tx, true;
    }
    return tx, false;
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
    var body: u8[>..] = [];
    codec::write_zigzag64(body, target_actor_id);
    body.push(event_type);
    codec::write_string(body, name);
    codec::write_string(body, filtered_name);
    binary::write_f32le(body, health_percent);
    body.push(color);
    body.push(overlay);
    wrap_game_batch(out, PK_BOSS_EVENT, body);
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
