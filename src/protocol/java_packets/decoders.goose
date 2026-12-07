// Java Edition Protocol 777 serverbound decoders and handshake/login/config helpers.
//
// Invariants:
// - Every `decode_*` function returns a trailing `bool` (`ok`) and checks payload length and
//   VarInt/binary read results before indexing, so truncated or fuzzed packets never panic.
// - On failure (`ok == false`), callers must discard the returned tuple values without mutating state.
namespace java_packets;

import std;
import binary;
import protocol.codec;
import protocol.java_packets.constants;

// Serverbound ContainerClick (win_id, state_id, slot, button, mode 0..6).
// Intentionally ignores trailing Java 26.3 `changedSlots` (HashedStack map) and `carriedItem`;
// authoritative server inventory state drives clicks and resyncs, and unit tests omit the tail.
fn decode_container_click(payload: const u8[:]) -> i32, i32, i16, i8, i32, bool {
    let win_id, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 || win_id < 0 { return 0, 0, 0, 0, 0, false; }
    let state_id, n2, ok2 = codec::read_i32(payload, n1);
    if !ok2 { return 0, 0, 0, 0, 0, false; }
    let off = n1 + n2;
    let slot, ok3 = binary::read_i16be(payload, off);
    if !ok3 || off + 3 > payload.len { return 0, 0, 0, 0, 0, false; }
    let button = payload[off + 2] as! i8;
    let mode, _, ok4 = codec::read_i32(payload, off + 3);
    if !ok4 || mode < 0 || mode > 6 { return 0, 0, 0, 0, 0, false; }
    return win_id, state_id, slot, button, mode, true;
}

const MAX_CREATIVE_SLOT_COUNT: i32 = 99; // Java 26.3 DataComponent max_stack_size ceiling

// Decode Serverbound SetCreativeModeSlot (slot: i16be, count: VarInt, [item_id: VarInt, DataComponent patches]).
// Empty stacks (`count == 0`) require exact length; trailing DataComponent patches when `count > 0` are discarded.
fn decode_set_creative_slot(payload: const u8[:]) -> i16, i32, i32, bool {
    let slot, ok1 = binary::read_i16be(payload, 0);
    if !ok1 { return 0, 0, 0, false; }
    let count, n1, ok2 = codec::read_i32(payload, 2);
    if !ok2 || count < 0 || count > MAX_CREATIVE_SLOT_COUNT { return 0, 0, 0, false; }
    if count == 0 {
        if 2 + n1 != payload.len { return 0, 0, 0, false; }
        return slot, 0, 0, true;
    }
    let item_id, _, ok3 = codec::read_i32(payload, 2 + n1);
    if !ok3 || item_id <= 0 { return 0, 0, 0, false; }
    return slot, item_id, count, true;
}

// --- Serverbound Play Decoders ---

fn decode_move_pos(payload: const u8[:]) -> f64, f64, f64, bool, bool {
    if payload.len != 25 { return 0.0, 0.0, 0.0, false, false; }
    let x, ok1 = binary::read_f64be(payload, 0);
    let y, ok2 = binary::read_f64be(payload, 8);
    let z, ok3 = binary::read_f64be(payload, 16);
    if !ok1 || !ok2 || !ok3 || !is_finite(x) || !is_finite(y) || !is_finite(z) {
        return 0.0, 0.0, 0.0, false, false;
    }
    let flags = payload[24];
    return x, y, z, (flags & 0x01) != 0, true;
}

fn decode_move_pos_rot(payload: const u8[:]) -> f64, f64, f64, f32, f32, bool, bool {
    if payload.len != 33 { return 0.0, 0.0, 0.0, 0.0, 0.0, false, false; }
    let x, ok1 = binary::read_f64be(payload, 0);
    let y, ok2 = binary::read_f64be(payload, 8);
    let z, ok3 = binary::read_f64be(payload, 16);
    let yaw, ok4 = binary::read_f32be(payload, 24);
    let pitch, ok5 = binary::read_f32be(payload, 28);
    if !ok1 || !ok2 || !ok3 || !ok4 || !ok5
        || !is_finite(x) || !is_finite(y) || !is_finite(z)
        || !is_finite(yaw) || !is_finite(pitch) {
        return 0.0, 0.0, 0.0, 0.0, 0.0, false, false;
    }
    let flags = payload[32];
    return x, y, z, yaw, pitch, (flags & 0x01) != 0, true;
}

fn decode_move_rot(payload: const u8[:]) -> f32, f32, bool, bool {
    if payload.len != 9 { return 0.0, 0.0, false, false; }
    let yaw, ok1 = binary::read_f32be(payload, 0);
    let pitch, ok2 = binary::read_f32be(payload, 4);
    if !ok1 || !ok2 || !is_finite(yaw) || !is_finite(pitch) {
        return 0.0, 0.0, false, false;
    }
    let flags = payload[8];
    return yaw, pitch, (flags & 0x01) != 0, true;
}

// Serverbound PlayerAction (status: VarInt 0..8, pos: u64, face: u8 0..5, sequence: VarInt >= 0)
fn decode_player_action(payload: const u8[:]) -> i32, i32, i32, i32, u8, i32, bool {
    let status, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 || status < 0 || status > 8 { return 0, 0, 0, 0, 0, 0, false; }
    let packed, ok2 = binary::read_u64be(payload, n1);
    if !ok2 || n1 + 9 > payload.len { return 0, 0, 0, 0, 0, 0, false; }
    let face = payload[n1 + 8];
    if face > 5 { return 0, 0, 0, 0, 0, 0, false; }
    let seq, n3, ok3 = codec::read_i32(payload, n1 + 9);
    if !ok3 || seq < 0 || n1 + 9 + n3 != payload.len { return 0, 0, 0, 0, 0, 0, false; }
    let x, y, z = codec::unpack_pos(packed);
    return status, x, y, z, face, seq, true;
}

// Serverbound UseItemOn (hand: VarInt 0..1, pos: u64, face: VarInt 0..5, cx/cy/cz: f32*3, inside: u8, worldBorderHit: u8, sequence: VarInt >= 0)
fn decode_use_item_on_full(payload: const u8[:]) -> i32, i32, i32, i32, i32, f32, i32, bool {
    let hand, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 || hand < 0 || hand > 1 { return 0, 0, 0, 0, 0, 0.5, 0, false; }
    let packed, ok2 = binary::read_u64be(payload, n1);
    if !ok2 { return 0, 0, 0, 0, 0, 0.5, 0, false; }
    let face, n2, ok3 = codec::read_i32(payload, n1 + 8);
    if !ok3 || face < 0 || face > 5 { return 0, 0, 0, 0, 0, 0.5, 0, false; }
    let foff = n1 + 8 + n2;
    if foff + 14 >= payload.len { return 0, 0, 0, 0, 0, 0.5, 0, false; }
    let cx, cx_ok = binary::read_f32be(payload, foff);
    let cy, cy_ok = binary::read_f32be(payload, foff + 4);
    let cz, cz_ok = binary::read_f32be(payload, foff + 8);
    if !cx_ok || !cy_ok || !cz_ok || !is_finite(cx) || !is_finite(cy) || !is_finite(cz) {
        return 0, 0, 0, 0, 0, 0.5, 0, false;
    }
    let seq, n3, ok4 = codec::read_i32(payload, foff + 14);
    if !ok4 || seq < 0 || foff + 14 + n3 != payload.len { return 0, 0, 0, 0, 0, 0.5, 0, false; }
    let x, y, z = codec::unpack_pos(packed);
    return hand, x, y, z, face, cy, seq, true;
}

fn decode_player_command(payload: const u8[:]) -> i32, i32, i32, bool {
    let eid, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 { return 0, 0, 0, false; }
    let action, n2, ok2 = codec::read_i32(payload, n1);
    if !ok2 || action < 0 || action > 6 { return 0, 0, 0, false; }
    let boost, n3, ok3 = codec::read_i32(payload, n1 + n2);
    if !ok3 || n1 + n2 + n3 != payload.len { return 0, 0, 0, false; }
    return eid, action, boost, true;
}

fn decode_player_input(payload: const u8[:]) -> u8, bool {
    if payload.len != 1 { return 0, false; }
    return payload[0], true;
}

fn decode_move_status(payload: const u8[:]) -> bool, bool {
    if payload.len != 1 { return false, false; }
    return (payload[0] & 0x01) != 0, true;
}

// Serverbound Configuration SelectKnownPacks (ID 7):
// count: VarInt, followed by `count` tuples of (namespace: String, id: String, version: String).
fn decode_known_packs(payload: const u8[:]) -> i32, bool {
    let count, n0, ok0 = codec::read_i32(payload, 0);
    if !ok0 || count < 0 || count > 64 { return 0, false; }
    var off: i64 = n0;
    for _ in count {
        let _, n1, ok1 = codec::read_string(payload, off, 256);
        if !ok1 { return 0, false; }
        off += n1;
        let _, n2, ok2 = codec::read_string(payload, off, 256);
        if !ok2 { return 0, false; }
        off += n2;
        let _, n3, ok3 = codec::read_string(payload, off, 256);
        if !ok3 { return 0, false; }
        off += n3;
    }
    if off != payload.len { return 0, false; }
    return count, true;
}

// Serverbound Configuration ResourcePackResponse (ID 6): UUID (16 bytes) + Status (VarInt 0..7).
fn decode_config_resource_pack_response(payload: const u8[:]) -> u8[16], i32, bool {
    var uuid: u8[16] = [0; 16];
    if payload.len < 17 { return uuid, 0, false; }
    for i in 16 { uuid[i] = payload[i]; }
    let status, sn, ok = codec::read_i32(payload, 16);
    if !ok || status < 0 || status > 7 || 16 + sn != payload.len { return uuid, 0, false; }
    return uuid, status, true;
}

// Serverbound Handshake Intention (ID 0): protocol_version, server_address(255 UTF-16 chars / <=765 UTF-8 bytes), server_port(u16be), intent(VarInt).
fn decode_handshake_intention(payload: const u8[:]) -> i32, i32, bool {
    let proto, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 { return 0, 0, false; }
    let _, n2, ok2 = codec::read_utf8_string(payload, n1, 255);
    if !ok2 { return 0, 0, false; }
    let _, ok3 = binary::read_u16be(payload, n1 + n2);
    if !ok3 { return 0, 0, false; }
    let next_state, n4, ok4 = codec::read_i32(payload, n1 + n2 + 2);
    let valid_intent = next_state == HS_INTENT_STATUS
        || next_state == HS_INTENT_LOGIN
        || next_state == HS_INTENT_TRANSFER;
    if !ok4 || !valid_intent || n1 + n2 + 2 + n4 != payload.len { return 0, 0, false; }
    return proto, next_state, true;
}

// Validate Java username: 1..=16 printable non-whitespace ASCII bytes (0x21..=0x7E).
fn is_valid_java_username(name: const u8[:]) -> bool {
    if name.len < 1 || name.len > 16 { return false; }
    for i in name.len {
        let ch = name[i];
        if ch <= 0x20 || ch > 0x7E { return false; }
    }
    return true;
}

const MAX_CUSTOM_PAYLOAD_BYTES: i64 = 32767; // Vanilla ServerboundCustomPayloadPacket.MAX_PAYLOAD_SIZE

// Serverbound Configuration CustomPayload (ID 2): channel(256, DoS-capped from Vanilla 32767) + raw payload bytes (<= 32767).
fn decode_config_custom_payload(payload: const u8[:]) -> const u8[:], bool {
    let channel, n1, ok = codec::read_string(payload, 0, 256);
    if !ok || channel.len == 0 || n1 > payload.len || payload.len - n1 > MAX_CUSTOM_PAYLOAD_BYTES {
        return "", false;
    }
    return channel, true;
}

// Clientbound Login Disconnect (ID 0): JSON text component string.
fn encode_login_disconnect(out: u8[>..]&, reason_json: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_string(body, reason_json);
    codec::frame_java_packet(out, CB_LOGIN_DISCONNECT, body);
}

// Clientbound Configuration CustomPayload (ID 1) for minecraft:brand.
fn encode_config_brand(out: u8[>..]&, brand: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_string(body, "minecraft:brand");
    codec::write_string(body, brand);
    codec::frame_java_packet(out, CB_CFG_CUSTOM_PAYLOAD, body);
}

// Clientbound Configuration UpdateEnabledFeatures (ID 13): ["minecraft:vanilla"].
fn encode_config_feature_flags(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_i32(body, 1);
    codec::write_string(body, "minecraft:vanilla");
    codec::frame_java_packet(out, CB_CFG_UPDATE_ENABLED_FEATURES, body);
}
