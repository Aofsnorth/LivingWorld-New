// Bedrock Edition (Protocols 1001 & 2193) RakNet Reliability Layer & GamePacket Codecs.
// Covers FrameSet (0x80..0x8F), ACK/NACK (0xC0/0xA0), GamePacket batching (0xFE),
// StartGame, SubChunk v8 palette, UpdateBlock, SetTime, Respawn 3-way handshake, and PlayerAuthInput.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import world.chunk;

// RakNet connected packet IDs
const RAK_FRAME_SET_MIN: u8 = 0x80;
const RAK_NACK:          u8 = 0xA0;
const RAK_ACK:           u8 = 0xC0;
const RAK_GAME_BATCH:    u8 = 0xFE;

// RakNet reliability modes
const REL_UNRELIABLE:       u8 = 0;
const REL_RELIABLE:         u8 = 2;
const REL_RELIABLE_ORDERED: u8 = 3;

// Bedrock Game Packet IDs
const PK_PLAY_STATUS:       i32 = 0x02;
const PK_TEXT:              i32 = 0x09;
const PK_SET_TIME:          i32 = 0x0A;
const PK_START_GAME:        i32 = 0x0B;
const PK_MOVE_PLAYER:       i32 = 0x13;
const PK_UPDATE_BLOCK:      i32 = 0x15;
const PK_LEVEL_EVENT:       i32 = 0x19;
const PK_RESPAWN:           i32 = 0x2D;
const PK_LEVEL_CHUNK:       i32 = 0x3A;
const PK_NETWORK_SETTINGS:  i32 = 0x8F;
const PK_PLAYER_AUTH_INPUT: i32 = 0x90;

// Respawn 3-way handshake states
const RESPAWN_SEARCHING:    u8 = 0;
const RESPAWN_READY:        u8 = 1;
const RESPAWN_CLIENT_READY: u8 = 2;

fn write_u24le(out: u8[>..]&, v: u32) {
    out.push((v & 0xFF) as u8);
    out.push(((v >> 8) & 0xFF) as u8);
    out.push(((v >> 16) & 0xFF) as u8);
}

fn read_u24le(data: const u8[:], at: i64) -> u32, bool {
    if at + 3 > data.len { return 0, false; }
    let v = (data[at] as u32) | ((data[at + 1] as u32) << 8) | ((data[at + 2] as u32) << 16);
    return v, true;
}

// Encode a single RakNet ReliableOrdered FrameSet datagram.
fn encode_frameset_reliable_ordered(out: u8[>..]&, seq: u32, msg_idx: u32, order_idx: u32, payload: const u8[:]) {
    out.push(0x84); // FrameSet packet header
    write_u24le(out, seq);
    out.push(REL_RELIABLE_ORDERED << 5);
    binary::write_u16be(out, (payload.len * 8) as u16); // bit length
    write_u24le(out, msg_idx);
    write_u24le(out, order_idx);
    out.push(0); // order channel 0
    out.append(payload);
}

// Encode a RakNet ACK (0xC0) or NACK (0xA0) for a single sequence number.
fn encode_ack_single(out: u8[>..]&, is_nack: bool, seq: u32) {
    out.push(if is_nack { RAK_NACK } else { RAK_ACK });
    binary::write_u16be(out, 1); // record count = 1
    out.push(1); // single sequence number flag
    write_u24le(out, seq);
}

// Wrap one Bedrock game packet inside a 0xFE batch frame (uncompressed algorithm 0xFF).
fn wrap_game_batch(out: u8[>..]&, pk_id: i32, body: const u8[:]) {
    var inner: u8[>..] = [];
    codec::write_u32(inner, pk_id as! u32);
    inner.append(body);

    out.push(RAK_GAME_BATCH);
    out.push(0xFF); // compression = none
    codec::write_u32(out, inner.len as u32);
    out.append(inner);
}

fn encode_play_status(out: u8[>..]&, status: i32) {
    var body: u8[>..] = [];
    binary::write_i32be(body, status);
    wrap_game_batch(out, PK_PLAY_STATUS, body);
}

fn encode_network_settings(out: u8[>..]&, threshold: u16, algorithm: u16) {
    var body: u8[>..] = [];
    binary::write_u16le(body, threshold);
    binary::write_u16le(body, algorithm);
    body.push(0); // client_throttle = false
    body.push(0);
    binary::write_f32le(body, 0.0);
    wrap_game_batch(out, PK_NETWORK_SETTINGS, body);
}

fn encode_set_time(out: u8[>..]&, daytime: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, daytime);
    wrap_game_batch(out, PK_SET_TIME, body);
}

fn encode_update_block(out: u8[>..]&, x: i32, y: i32, z: i32, canonical_state: u16) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, x);
    codec::write_u32(body, y as! u32);
    codec::write_zigzag32(body, z);
    codec::write_u32(body, blockconv::canonical_to_bedrock(canonical_state));
    codec::write_u32(body, 3); // flags: neighbors | network
    codec::write_u32(body, 0); // layer 0
    wrap_game_batch(out, PK_UPDATE_BLOCK, body);
}

fn encode_respawn(out: u8[>..]&, x: f32, y: f32, z: f32, state: u8, runtime_id: u64) {
    var body: u8[>..] = [];
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    body.push(state);
    codec::write_i64(body, runtime_id as! i64);
    wrap_game_batch(out, PK_RESPAWN, body);
}

// Encode a Bedrock SubChunk (version 8, 1 storage layer, 16-bit palette words or 0-bit uniform).
fn encode_subchunk_v8(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32) {
    let base_y = chunk::MIN_Y + section_idx * 16;
    out.push(8); // subchunk format version 8
    out.push(1); // 1 block storage layer

    let first = blockconv::canonical_to_bedrock(c.blocks[chunk::block_index(0, base_y, 0)]);
    var uniform = true;
    for lx in 16 {
        for lz in 16 {
            for dy in 16 {
                let rid = blockconv::canonical_to_bedrock(c.blocks[chunk::block_index(lx as i32, base_y + dy as i32, lz as i32)]);
                if rid != first { uniform = false; }
            }
        }
    }

    if uniform {
        // 0 bits per block, network runtime flag = 1 -> header byte = (0 << 1) | 1 = 1
        out.push(1);
        codec::write_zigzag32(out, first as! i32);
    } else {
        // Build compact local palette (up to 64 unique runtime IDs, 8-bit storage -> 1024 u32 words)
        var palette: u32[>..] = [];
        var indices: u8[4096] = [0; 4096];
        var wi:      i64      = 0;
        for lx in 16 {
            for lz in 16 {
                for dy in 16 {
                    let rid = blockconv::canonical_to_bedrock(c.blocks[chunk::block_index(lx as i32, base_y + dy as i32, lz as i32)]);
                    var pidx: i64 = -1;
                    for pi in palette.len {
                        if palette[pi] == rid {
                            pidx = pi;
                            break;
                        }
                    }
                    if pidx < 0 {
                        pidx = palette.len;
                        palette.push(rid);
                    }
                    indices[wi] = pidx as u8;
                    wi++;
                }
            }
        }
        out.push((8 << 1) | 1); // 8 bits per block, runtime palette
        var i: i64 = 0;
        while i < 4096 {
            let word = (indices[i] as u32) | ((indices[i + 1] as u32) << 8) | ((indices[i + 2] as u32) << 16) | ((indices[i + 3] as u32) << 24);
            binary::write_u32le(out, word);
            i += 4;
        }
        codec::write_zigzag32(out, palette.len as i32);
        for rid in palette {
            codec::write_zigzag32(out, rid as! i32);
        }
    }
}

struct AuthInput {
    pitch: f32 = 0.0,
    yaw:   f32 = 0.0,
    x:     f32 = 0.0,
    y:     f32 = 0.0,
    z:     f32 = 0.0,
    flags: u64 = 0,
    tick:  u64 = 0,
}

fn decode_player_auth_input(payload: const u8[:]) -> AuthInput, bool {
    var a = AuthInput {};
    let pitch, ok1 = binary::read_f32le(payload, 0);
    let yaw, ok2 = binary::read_f32le(payload, 4);
    let x, ok3 = binary::read_f32le(payload, 8);
    let y, ok4 = binary::read_f32le(payload, 12);
    let z, ok5 = binary::read_f32le(payload, 16);
    if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 { return a, false; }
    let flags, n1, ok6 = codec::read_i64(payload, 20);
    if !ok6 { return a, false; }
    let tick, _, ok7 = codec::read_i64(payload, 20 + n1);
    if !ok7 { return a, false; }
    a.pitch = pitch;
    a.yaw = yaw;
    a.x = x;
    a.y = y;
    a.z = z;
    a.flags = flags as! u64;
    a.tick = tick as! u64;
    return a, true;
}
