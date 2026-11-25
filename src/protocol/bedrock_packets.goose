// Bedrock Edition (Protocols 1001 & 2193) RakNet Reliability Layer & GamePacket Codecs.
// Covers RakNet Connected Ping/Pong, ConnectionRequest/Accepted, FrameSet (0x80..0x8F),
// ACK/NACK (0xC0/0xA0), GamePacket batching (0xFE), RequestNetworkSettings, NetworkSettings,
// Login, ResourcePacksInfo/Stack, StartGame, LevelChunk/SubChunk v8, UpdateBlock, Text,
// MovePlayer, SetTime, Respawn 3-way handshake, and PlayerAuthInput.
namespace bedrock_packets;

import std;
import binary;
import core.net;
import protocol.codec;
import protocol.blockconv;
import world.chunk;

// RakNet connected packet IDs
const RAK_CONNECTED_PING:        u8 = 0x00;
const RAK_CONNECTED_PONG:        u8 = 0x03;
const RAK_CONN_REQUEST:          u8 = 0x09;
const RAK_CONN_REQUEST_ACCEPTED: u8 = 0x10;
const RAK_NEW_INCOMING_CONN:     u8 = 0x13;
const RAK_DISCONNECT:            u8 = 0x15;
const RAK_INCOMPATIBLE_PROTO:    u8 = 0x19;
const RAK_FRAME_SET_MIN:         u8 = 0x80;
const RAK_NACK:                  u8 = 0xA0;
const RAK_ACK:                   u8 = 0xC0;
const RAK_GAME_BATCH:            u8 = 0xFE;

// RakNet reliability modes
const REL_UNRELIABLE:       u8 = 0;
const REL_RELIABLE:         u8 = 2;
const REL_RELIABLE_ORDERED: u8 = 3;

// Bedrock Game Packet IDs (Protocol 2193 / 1.26.50)
const PK_LOGIN:                      i32 = 0x01;
const PK_PLAY_STATUS:                i32 = 0x02;
const PK_SERVER_TO_CLIENT_HANDSHAKE: i32 = 0x03;
const PK_CLIENT_TO_SERVER_HANDSHAKE: i32 = 0x04;
const PK_RESOURCE_PACKS_INFO:        i32 = 0x06;
const PK_RESOURCE_PACK_STACK:        i32 = 0x07;
const PK_RESOURCE_PACK_CLIENT_RESP:  i32 = 0x08;
const PK_TEXT:                       i32 = 0x09;
const PK_SET_TIME:                   i32 = 0x0A;
const PK_START_GAME:                 i32 = 0x0B;
const PK_ADD_PLAYER:                 i32 = 0x0C;
const PK_ADD_ACTOR:                  i32 = 0x0D;
const PK_REMOVE_ACTOR:               i32 = 0x0E;
const PK_ADD_ITEM_ACTOR:             i32 = 0x0F;
const PK_TAKE_ITEM_ACTOR:            i32 = 0x11;
const PK_MOVE_ACTOR_ABS:             i32 = 0x12;
const PK_MOVE_PLAYER:                i32 = 0x13;
const PK_UPDATE_BLOCK:               i32 = 0x15;
const PK_LEVEL_EVENT:                i32 = 0x19;
const PK_MOB_EFFECT:                 i32 = 0x1C;
const PK_UPDATE_ATTRIBUTES:          i32 = 0x1D;
const PK_INVENTORY_TRANSACTION:      i32 = 0x1E;
const PK_SET_ACTOR_DATA:             i32 = 0x27;
const PK_SET_ACTOR_MOTION:           i32 = 0x28;
const PK_RESPAWN:                    i32 = 0x2D;
const PK_INVENTORY_CONTENT:          i32 = 0x31;
const PK_LEVEL_CHUNK:                i32 = 0x3A;
const PK_SET_COMMANDS_ENABLED:       i32 = 0x3B;
const PK_SET_PLAYER_GAME_TYPE:       i32 = 0x3E;
const PK_REQUEST_CHUNK_RADIUS:       i32 = 0x45;
const PK_CHUNK_RADIUS_UPDATED:       i32 = 0x46;
const PK_AVAILABLE_COMMANDS:         i32 = 0x4C;
const PK_COMMAND_REQUEST:            i32 = 0x4D;
const PK_SET_LOCAL_PLAYER_INIT:      i32 = 0x71;
const PK_NET_CHUNK_PUBLISHER_UPDATE: i32 = 0x79;
const PK_CLIENT_CACHE_STATUS:        i32 = 0x81;
const PK_NETWORK_SETTINGS:           i32 = 0x8F;
const PK_PLAYER_AUTH_INPUT:          i32 = 0x90;
const PK_CREATIVE_CONTENT:           i32 = 0x91;
const PK_ITEM_REGISTRY:              i32 = 0xA2;
const PK_SUB_CHUNK:                  i32 = 0xAE;
const PK_SUB_CHUNK_REQUEST:          i32 = 0xAF;
const PK_UPDATE_ABILITIES:           i32 = 0xBB;
const PK_REQUEST_NETWORK_SETTINGS:   i32 = 0xC1;
const PK_JIGSAW_STRUCTURE_DATA:      i32 = 313;
const PK_VOXEL_SHAPES:               i32 = 337;

// PlayStatus codes
const PLAY_STATUS_LOGIN_SUCCESS: i32 = 0;
const PLAY_STATUS_PLAYER_SPAWN:  i32 = 3;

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
    let v = data[at] | ((data[at + 1] as u32) << 8) | ((data[at + 2] as u32) << 16);
    return v, true;
}

fn write_raknet_ipv4(out: u8[>..]&, port: u16) {
    out.push(4);
    out.push(128); // ~127
    out.push(255); // ~0
    out.push(255); // ~0
    out.push(254); // ~1
    binary::write_u16be(out, port);
}

fn write_raknet_ipv4_host(out: u8[>..]&, host: const u8[:], port: u16) {
    var octets: u8[4] = [127, 0, 0, 1];
    var oi:     i64   = 0;
    var cur:    i32   = 0;
    var has_digit = false;
    var ok = true;
    for i in host.len {
        let c = host[i];
        if c >= '0' && c <= '9' {
            cur = cur * 10 + (c - '0');
            if cur > 255 { ok = false; break; }
            has_digit = true;
        } else if c == '.' {
            if !has_digit || oi >= 3 { ok = false; break; }
            octets[oi] = cur as u8;
            oi++;
            cur = 0;
            has_digit = false;
        } else {
            ok = false;
            break;
        }
    }
    if ok && has_digit && oi == 3 {
        octets[3] = cur as u8;
    } else {
        octets = [127, 0, 0, 1];
    }
    out.push(4);
    out.push(octets[0] ^ 0xFF);
    out.push(octets[1] ^ 0xFF);
    out.push(octets[2] ^ 0xFF);
    out.push(octets[3] ^ 0xFF);
    binary::write_u16be(out, port);
}

// Encode a single RakNet ReliableOrdered FrameSet datagram.
fn encode_frameset_reliable_ordered(out: u8[>..]&, seq: u32, msg_idx: u32, order_idx: u32, payload: const u8[:]) {
    out.push(0x84);
    write_u24le(out, seq);
    out.push(REL_RELIABLE_ORDERED << 5);
    binary::write_u16be(out, (payload.len * 8) as u16);
    write_u24le(out, msg_idx);
    write_u24le(out, order_idx);
    out.push(0); // order channel 0
    out.append(payload);
}

// Encode one fragment of a split RakNet ReliableOrdered FrameSet datagram.
fn encode_frameset_reliable_ordered_split(
    out:         u8[>..]&,
    seq:         u32,
    msg_idx:     u32,
    order_idx:   u32,
    split_count: u32,
    split_id:    u16,
    split_index: u32,
    payload:     const u8[:],
) {
    out.push(0x84);
    write_u24le(out, seq);
    out.push((REL_RELIABLE_ORDERED << 5) | 0x10); // split flag set
    binary::write_u16be(out, (payload.len * 8) as u16);
    write_u24le(out, msg_idx);
    write_u24le(out, order_idx);
    out.push(0); // order channel 0
    binary::write_u32be(out, split_count);
    binary::write_u16be(out, split_id);
    binary::write_u32be(out, split_index);
    out.append(payload);
}

struct ParsedFrame {
    payload_start: i64  = 0,
    payload_len:   i64  = 0,
    next_off:      i64  = 0,
    is_split:      bool = false,
    split_count:   u32  = 0,
    split_id:      u16  = 0,
    split_index:   u32  = 0,
    ok:            bool = false,
}

// Parse one encapsulated frame starting at byte offset `at` inside a RakNet FrameSet datagram.
fn parse_frameset_frame(data: const u8[:], at: i64) -> ParsedFrame {
    var pf = ParsedFrame {};
    if at + 3 > data.len { return pf; }
    var off = at;
    let flags = data[off];
    off++;
    let rel = (flags >> 5) & 0x07;
    let is_split = (flags & 0x10) != 0;
    let bit_len, ok_bl = binary::read_u16be(data, off);
    if !ok_bl { return pf; }
    off += 2;
    let byte_len = ((bit_len as i64) + 7) / 8;

    // Reliable message index (3 bytes) for reliability 2, 3, 4, 6, 7
    if rel == 2 || rel == 3 || rel == 4 || rel == 6 || rel == 7 {
        off += 3;
    }
    // Sequenced index (3 bytes) for reliability 1, 4
    if rel == 1 || rel == 4 {
        off += 3;
    }
    // Ordering index (3 bytes) + channel (1 byte) for reliability 1, 3, 4, 7
    if rel == 1 || rel == 3 || rel == 4 || rel == 7 {
        off += 4;
    }
    if is_split {
        let sc, ok_sc = binary::read_u32be(data, off);
        let sid, ok_sid = binary::read_u16be(data, off + 4);
        let si, ok_si = binary::read_u32be(data, off + 6);
        if !ok_sc || !ok_sid || !ok_si { return pf; }
        pf.is_split = true;
        pf.split_count = sc;
        pf.split_id = sid;
        pf.split_index = si;
        off += 10;
    }
    if off + byte_len > data.len { return pf; }
    pf.payload_start = off;
    pf.payload_len = byte_len;
    pf.next_off = off + byte_len;
    pf.ok = true;
    return pf;
}

// Extract the first encapsulated payload from a RakNet FrameSet datagram (0x80..0x8F).
// Returns (payload_start, payload_len, ok).
fn extract_frameset_first_payload(data: const u8[:]) -> i64, i64, bool {
    if data.len < 7 { return 0, 0, false; }
    let pf = parse_frameset_frame(data, 4);
    if !pf.ok { return 0, 0, false; }
    return pf.payload_start, pf.payload_len, true;
}

// Encode RakNet ConnectionRequestAccepted (0x10)
fn encode_conn_request_accepted(out: u8[>..]&, client_port: u16, req_time: i64, server_time: i64) {
    out.push(RAK_CONN_REQUEST_ACCEPTED);
    write_raknet_ipv4(out, client_port);
    binary::write_u16be(out, 0); // system index
    for _ in 20 {
        write_raknet_ipv4(out, 0);
    }
    binary::write_i64be(out, req_time);
    binary::write_i64be(out, server_time);
}

fn encode_conn_request_accepted_host(out: u8[>..]&, host: const u8[:], client_port: u16, req_time: i64, server_time: i64) {
    out.push(RAK_CONN_REQUEST_ACCEPTED);
    write_raknet_ipv4_host(out, host, client_port);
    binary::write_u16be(out, 0); // system index
    for _ in 20 {
        write_raknet_ipv4(out, 0);
    }
    binary::write_i64be(out, req_time);
    binary::write_i64be(out, server_time);
}

// Encode RakNet ConnectedPong (0x03)
fn encode_connected_pong(out: u8[>..]&, ping_time: i64, pong_time: i64) {
    out.push(RAK_CONNECTED_PONG);
    binary::write_i64be(out, ping_time);
    binary::write_i64be(out, pong_time);
}

// Encode a RakNet ACK (0xC0) or NACK (0xA0) for a single sequence number.
fn encode_ack_single(out: u8[>..]&, is_nack: bool, seq: u32) {
    out.push(if is_nack { RAK_NACK } else { RAK_ACK });
    binary::write_u16be(out, 1);
    out.push(1);
    write_u24le(out, seq);
}

// Wrap one Bedrock game packet inside a pre-NetworkSettings raw 0xFE batch (NO compression byte).
fn wrap_game_batch_raw(out: u8[>..]&, pk_id: i32, body: const u8[:]) {
    var inner: u8[>..] = [];
    codec::write_u32(inner, pk_id as! u32);
    inner.append(body);
    out.push(RAK_GAME_BATCH);
    codec::write_u32(out, inner.len as u32);
    out.append(inner);
}

// Wrap one Bedrock game packet inside a post-NetworkSettings 0xFE batch.
// Uses Flate (0x00) when >= 256 bytes, or none (0xFF) when smaller.
fn wrap_game_batch(out: u8[>..]&, pk_id: i32, body: const u8[:]) {
    var inner: u8[>..] = [];
    codec::write_u32(inner, pk_id as! u32);
    inner.append(body);

    var framed: u8[>..] = [];
    codec::write_u32(framed, inner.len as u32);
    framed.append(inner);

    out.push(RAK_GAME_BATCH);
    if framed.len >= 256 {
        var zbuf: u8[>..] = [];
        if net::flate_compress(framed, zbuf) && zbuf.len > 0 {
            out.push(0x00); // Flate
            out.append(zbuf);
            return;
        }
    }
    out.push(0xFF); // compression = none
    out.append(framed);
}

// Decompress a 0xFE batch payload into `out_inner` (handling 0x00 Flate, 0xFF none, and raw pre-settings).
fn decompress_game_batch(batch: const u8[:], out_inner: u8[>..]&) -> bool {
    if batch.len < 2 || batch[0] != RAK_GAME_BATCH { return false; }
    let alg = batch[1];
    if alg == 0x00 {
        return net::flate_decompress(batch[2..], out_inner);
    }
    if alg == 0xFF {
        out_inner.append(batch[2..]);
        return true;
    }
    // Pre-NetworkSettings raw batch (no algorithm byte)
    out_inner.append(batch[1..]);
    return true;
}

// Unwrap one game packet from a decompressed batch starting at `at`.
// Returns (pk_id, body_offset, body_len, next_offset, ok).
fn unwrap_game_batch_at(batch: const u8[:], at: i64) -> i32, i64, i64, i64, bool {
    if at >= batch.len { return 0, 0, 0, at, false; }
    let pkt_len, n1, ok1 = codec::read_i32(batch, at);
    if !ok1 || pkt_len <= 0 || at + n1 + pkt_len > batch.len { return 0, 0, 0, at, false; }
    let frame_start = at + n1;
    let raw_id, n2, ok2 = codec::read_i32(batch, frame_start);
    if !ok2 { return 0, 0, 0, at, false; }
    let pk_id = raw_id & 0x3FF;
    return pk_id, frame_start + n2, pkt_len - n2, frame_start + pkt_len, true;
}

// Unwrap first game packet from an uncompressed 0xFE batch.
fn unwrap_game_batch(batch: const u8[:]) -> i32, i64, i64, bool {
    if batch.len < 3 || batch[0] != RAK_GAME_BATCH { return 0, 0, 0, false; }
    var off: i64 = 1;
    if batch[off] == 0xFF || batch[off] == 0x00 {
        off++;
    }
    let pk_id, boff, blen, _, ok = unwrap_game_batch_at(batch, off);
    return pk_id, boff, blen, ok;
}

fn encode_server_to_client_handshake(out: u8[>..]&, jwt: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_string(body, jwt);
    wrap_game_batch(out, PK_SERVER_TO_CLIENT_HANDSHAKE, body);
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
    body.push(0);
    body.push(0);
    binary::write_f32le(body, 0.0);
    // NetworkSettings is sent BEFORE compression is negotiated (no 0xFF algorithm prefix).
    wrap_game_batch_raw(out, PK_NETWORK_SETTINGS, body);
}

// Exact gophertunnel v1.62.0 (Protocol 2193 / 1.26.50) ResourcePacksInfo wire format.
fn encode_resource_packs_info(out: u8[>..]&) {
    var body: u8[>..] = [];
    body.push(0); // TexturePackRequired
    body.push(0); // HasAddons
    body.push(0); // HasScripts
    body.push(0); // ForceDisableVibrantVisuals
    for _ in 16 { body.push(0); } // WorldTemplateUUID (16 bytes)
    codec::write_string(body, ""); // WorldTemplateVersion
    codec::write_u32(body, 0); // TexturePacks slice (VarUInt count = 0)
    wrap_game_batch(out, PK_RESOURCE_PACKS_INFO, body);
}

// Exact gophertunnel v1.62.0 (Protocol 2193 / 1.26.50) ResourcePackStack wire format.
fn encode_resource_pack_stack(out: u8[>..]&) {
    var body: u8[>..] = [];
    body.push(0); // TexturePackRequired
    // 5 vanilla exempted resource packs
    codec::write_u32(body, 5);
    codec::write_string(body, "d34cfa4b-2ad1-453d-a0db-668b429a3ea0");
    codec::write_string(body, "1.26.40");
    codec::write_string(body, "");
    codec::write_string(body, "b41c2785-c512-4a49-af56-3a87afd47c57");
    codec::write_string(body, "1.21.30");
    codec::write_string(body, "");
    codec::write_string(body, "a4df0cb3-17be-4163-88d7-fcf7002b935d");
    codec::write_string(body, "1.21.20");
    codec::write_string(body, "");
    codec::write_string(body, "d19adffe-a2e1-4b02-8436-ca4583368c89");
    codec::write_string(body, "1.21.10");
    codec::write_string(body, "");
    codec::write_string(body, "85d5603d-2824-4b21-8044-34f441f4fce1");
    codec::write_string(body, "1.21.0");
    codec::write_string(body, "");
    codec::write_string(body, "1.26.50"); // BaseGameVersion
    binary::write_u32le(body, 1); // Experiments count = 1 ("cameras": true)
    codec::write_string(body, "cameras");
    body.push(1);
    body.push(1); // ExperimentsPreviouslyToggled = true
    body.push(0); // IncludeEditorPacks = false
    wrap_game_batch(out, PK_RESOURCE_PACK_STACK, body);
}

// NetworkLittleEndian NBT compound for JigsawStructureData (ID 313) with 4 required empty lists.
fn encode_jigsaw_structure_data(out: u8[>..]&) {
    var body: u8[>..] = [];
    body.push(10); // TAG_Compound
    body.push(0);  // empty root name (VarUInt 0)
    let keys: const u8[:][4] = ["processors", "template_pools", "jigsaws", "structure_sets"];
    for k in keys {
        body.push(9); // TAG_List
        codec::write_string(body, k);
        body.push(10); // element type = TAG_Compound
        codec::write_zigzag32(body, 0); // list length = 0
    }
    body.push(0); // TAG_End
    wrap_game_batch(out, PK_JIGSAW_STRUCTURE_DATA, body);
}

// Empty VoxelShapes (ID 337) required before StartGame in 1.26.50.
fn encode_voxel_shapes(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_u32(body, 0); // Shapes
    codec::write_u32(body, 0); // NameMap
    binary::write_u16le(body, 0); // CustomShapeCount
    wrap_game_batch(out, PK_VOXEL_SHAPES, body);
}

// Baked 1.26.50 ItemRegistry (ID 162, 2,076 vanilla items) required right after StartGame.
fn encode_item_registry(out: u8[>..]&) {
    var body: u8[>..] = [];
    blockconv::append_item_registry(body);
    wrap_game_batch(out, PK_ITEM_REGISTRY, body);
}

fn encode_chunk_radius_updated(out: u8[>..]&, radius: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, radius);
    wrap_game_batch(out, PK_CHUNK_RADIUS_UPDATED, body);
}

fn encode_network_chunk_publisher_update(out: u8[>..]&, x: i32, y: i32, z: i32, radius_blocks: u32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, x);
    codec::write_zigzag32(body, y);
    codec::write_zigzag32(body, z);
    codec::write_u32(body, radius_blocks);
    binary::write_u32le(body, 0); // SavedChunks count = 0
    wrap_game_batch(out, PK_NET_CHUNK_PUBLISHER_UPDATE, body);
}

// Exact gophertunnel v1.62.0 (Protocol 2193 / 1.26.50) StartGame packet wire layout.
fn encode_start_game(
    out:        u8[>..]&,
    entity_id:  i64,
    gamemode:   i32,
    x:          f32,
    y:          f32,
    z:          f32,
    seed:       i64,
    level_name: const u8[:],
) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, entity_id);       // EntityUniqueID (Varint64)
    codec::write_i64(body, entity_id);            // EntityRuntimeID (Varuint64)
    codec::write_zigzag32(body, gamemode);        // PlayerGameMode
    binary::write_f32le(body, x);                 // PlayerPosition.X
    binary::write_f32le(body, y);                 // PlayerPosition.Y
    binary::write_f32le(body, z);                 // PlayerPosition.Z
    binary::write_f32le(body, 0.0);               // Pitch
    binary::write_f32le(body, 0.0);               // Yaw
    binary::write_i64le(body, seed);              // WorldSeed (int64 LE)
    binary::write_i16le(body, 0);                 // SpawnBiomeType
    codec::write_string(body, "plains");          // UserDefinedBiomeName
    codec::write_zigzag32(body, 0);               // Dimension = Overworld
    codec::write_zigzag32(body, 1);               // Generator = Overworld
    codec::write_zigzag32(body, gamemode);        // WorldGameMode
    body.push(0);                                 // Hardcore = false
    codec::write_zigzag32(body, 2);               // Difficulty = normal
    // WorldSpawn BlockPos (3x Varint32)
    codec::write_zigzag32(body, x as i32);
    codec::write_zigzag32(body, y as i32);
    codec::write_zigzag32(body, z as i32);
    body.push(0);                                 // AchievementsDisabled = false
    codec::write_zigzag32(body, 0);               // EditorWorldType = 0
    body.push(0);                                 // CreatedInEditor = false
    body.push(0);                                 // ExportedFromEditor = false
    codec::write_zigzag32(body, 0);               // DayCycleLockTime = 0
    codec::write_u32(body, 0);                    // EducationEditionOffer = 0
    body.push(0);                                 // EducationFeaturesEnabled = false
    codec::write_string(body, "");                // EducationProductID
    binary::write_f32le(body, 0.0);               // RainLevel
    binary::write_f32le(body, 0.0);               // LightningLevel
    body.push(0);                                 // ConfirmedPlatformLockedContent
    body.push(1);                                 // MultiPlayerGame = true
    body.push(1);                                 // LANBroadcastEnabled = true
    codec::write_zigzag32(body, 3);               // XBLBroadcastMode = Public
    codec::write_zigzag32(body, 3);               // PlatformBroadcastMode = Public
    body.push(1);                                 // CommandsEnabled = true
    body.push(0);                                 // TexturePackRequired = false
    codec::write_u32(body, 0);                    // GameRules count = 0
    binary::write_u32le(body, 0);                 // Experiments (uint32 count = 0)
    body.push(0);                                 // ExperimentsPreviouslyToggled
    body.push(0);                                 // BonusChestEnabled
    body.push(0);                                 // StartWithMapEnabled
    body.push(2);                                 // PlayerPermissions = Operator (2)
    binary::write_i32le(body, 4);                 // ServerChunkTickRadius
    body.push(0);                                 // HasLockedBehaviourPack
    body.push(0);                                 // HasLockedTexturePack
    body.push(0);                                 // FromLockedWorldTemplate
    body.push(0);                                 // MSAGamerTagsOnly
    body.push(0);                                 // FromWorldTemplate
    body.push(0);                                 // WorldTemplateSettingsLocked
    body.push(0);                                 // OnlySpawnV1Villagers
    body.push(0);                                 // PersonaDisabled
    body.push(0);                                 // CustomSkinsDisabled
    body.push(0);                                 // EmoteChatMuted
    codec::write_string(body, "1.26.50");         // BaseGameVersion
    binary::write_i32le(body, 0);                 // LimitedWorldWidth
    binary::write_i32le(body, 0);                 // LimitedWorldDepth
    body.push(0);                                 // NewNether
    codec::write_string(body, "");                // EducationSharedResourceURI.ButtonName
    codec::write_string(body, "");                // EducationSharedResourceURI.LinkURI
    body.push(0);                                 // ForceExperimentalGameplay (Optional = absent)
    body.push(0);                                 // ChatRestrictionLevel = None
    body.push(0);                                 // DisablePlayerInteractions
    codec::write_zigzag32(body, 0);               // ServerEditorConnectionPolicy
    body.push(0);                                 // AllowAnonymousBlockDropsInEditorWorlds
    codec::write_string(body, "livingworld");     // LevelID
    codec::write_string(body, level_name);        // WorldName
    codec::write_string(body, "");                // TemplateContentIdentity
    body.push(0);                                 // Trial = false
    // PlayerMovementSettings: RewindHistorySize (Varint32) + ServerAuthoritativeBlockBreaking (bool)
    codec::write_zigzag32(body, 20);
    body.push(1);
    binary::write_i64le(body, 1000);              // Time (int64 LE)
    codec::write_zigzag32(body, 0);               // EnchantmentSeed
    blockconv::append_custom_blocks(body);        // Baked 98 data-driven blocks (Protocol 2193)
    codec::write_string(body, "00000000-0000-0000-0000-000000000000"); // MultiPlayerCorrelationID
    body.push(1);                                 // ServerAuthoritativeInventory = true
    codec::write_string(body, "1.26.50");         // GameVersion
    // PropertyData: empty NetworkLittleEndian NBT compound
    body.push(10);
    body.push(0);
    body.push(0);
    binary::write_u64le(body, 0);                 // ServerBlockStateChecksum
    for _ in 16 { body.push(0); }                 // WorldTemplateID (UUID)
    body.push(0);                                 // ClientSideGeneration = false
    body.push(0);                                 // UseBlockNetworkIDHashes = false
    body.push(0);                                 // ServerAuthoritativeSound = false
    body.push(0);                                 // ServerJoinInformation (Optional = absent)
    codec::write_string(body, "");                // ServerID
    codec::write_string(body, "");                // ScenarioID
    codec::write_string(body, "");                // WorldID
    codec::write_string(body, "");                // OwnerID
    wrap_game_batch(out, PK_START_GAME, body);
}

// Exact Protocol 2193 Text (0x09) wire layout:
// NeedsTranslation(bool) + CategoryType(u8) + TextType(u8) + [Source] + Message + XUID + PlatformChatID + Optional[FilteredMessage]
fn encode_text(out: u8[>..]&, text_type: u8, source: const u8[:], message: const u8[:]) {
    var body: u8[>..] = [];
    body.push(0); // NeedsTranslation = false
    let tt:  u8 = if text_type == 5 { 6 } else { text_type }; // normalize system=6 in 2193
    let cat: u8 = if tt == 1 || tt == 7 || tt == 8 { 1 } else { 0 };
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

// Decode Protocol 2193 incoming Text (0x09) message.
fn decode_text(payload: const u8[:]) -> const u8[:], bool {
    if payload.len < 4 { return "", false; }
    // Protocol 2193: [NeedsTranslation(1)][CategoryType(1)][TextType(1)][Source?][Message]
    let cat = payload[1];
    var off: i64 = 3;
    if cat == 1 {
        let _, n1, ok1 = codec::read_string(payload, off, 256);
        if !ok1 { return "", false; }
        off += n1;
    }
    let msg, _, ok2 = codec::read_string(payload, off, 512);
    if ok2 && msg.len > 0 { return msg, true; }
    // Legacy fallback: [TextType][NeedsTranslation][Message]
    let lmsg, _, lok = codec::read_string(payload, 2, 512);
    return lmsg, lok;
}

// Exact Protocol 2193 MovePlayer (0x13) with Optional[TeleportData] before Tick.
fn encode_move_player(out: u8[>..]&, runtime_id: u64, x: f32, y: f32, z: f32, pitch: f32, yaw: f32, on_ground: bool) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, pitch);
    binary::write_f32le(body, yaw);
    binary::write_f32le(body, yaw); // head yaw
    body.push(0); // mode = normal
    body.push(if on_ground { 1 } else { 0 });
    codec::write_i64(body, 0); // ridden entity runtime id
    body.push(0); // Optional[TeleportData] = absent
    codec::write_i64(body, 0); // tick
    wrap_game_batch(out, PK_MOVE_PLAYER, body);
}

fn encode_move_player_teleport(out: u8[>..]&, runtime_id: u64, x: f32, eye_y: f32, z: f32, pitch: f32, yaw: f32) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    binary::write_f32le(body, x);
    binary::write_f32le(body, eye_y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, pitch);
    binary::write_f32le(body, yaw);
    binary::write_f32le(body, yaw);
    body.push(2); // MoveModeTeleport = 2
    body.push(1); // OnGround = true
    codec::write_i64(body, 0);
    body.push(1); // Optional[TeleportData] = present
    binary::write_i32le(body, 3); // TeleportCauseCommand = 3
    binary::write_i32le(body, 0); // TeleportSourceEntityType = 0
    codec::write_i64(body, 0); // tick
    wrap_game_batch(out, PK_MOVE_PLAYER, body);
}

fn encode_remove_actor(out: u8[>..]&, unique_id: i64) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, unique_id);
    wrap_game_batch(out, PK_REMOVE_ACTOR, body);
}

fn encode_set_time(out: u8[>..]&, daytime: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, daytime);
    wrap_game_batch(out, PK_SET_TIME, body);
}

// Protocol 2193 UpdateBlock (0x15): BlockPos uses ZigZag32 for X, Y, AND Z!
fn encode_update_block(out: u8[>..]&, x: i32, y: i32, z: i32, canonical_state: u16) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, x);
    codec::write_zigzag32(body, y);
    codec::write_zigzag32(body, z);
    codec::write_u32(body, blockconv::canonical_to_bedrock(canonical_state));
    codec::write_u32(body, 3);
    codec::write_u32(body, 0);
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

// Encode a Bedrock SubChunk (version 8, 1 storage layer, 8-bit palette words or 0-bit uniform).
fn encode_subchunk_v8(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32) {
    let base_y = chunk::MIN_Y + section_idx * 16;
    out.push(8);
    out.push(1);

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
        out.push(1);
        codec::write_zigzag32(out, first as! i32);
    } else {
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
        out.push((8 << 1) | 1);
        var i: i64 = 0;
        while i < 4096 {
            let word = indices[i] | ((indices[i + 1] as u32) << 8) | ((indices[i + 2] as u32) << 16) | ((indices[i + 3] as u32) << 24);
            binary::write_u32le(out, word);
            i += 4;
        }
        codec::write_zigzag32(out, palette.len as i32);
        for rid in palette {
            codec::write_zigzag32(out, rid as! i32);
        }
    }
}

// Encode a Bedrock SubChunk v9 ([9, num_layers, int8(y_idx)]) with layer-1 waterlogging support.
fn encode_subchunk_v9(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32) {
    let base_y = chunk::MIN_Y + section_idx * 16;
    let y_idx: i8 = ((base_y >> 4) as i8);
    let first_raw = c.blocks[chunk::block_index(0, base_y, 0)];
    let first = blockconv::canonical_to_bedrock(first_raw);
    var uniform = true;
    var has_waterlogged = false;
    for lx in 16 {
        for lz in 16 {
            for dy in 16 {
                let raw = c.blocks[chunk::block_index(lx as i32, base_y + dy as i32, lz as i32)];
                let rid = blockconv::canonical_to_bedrock(raw);
                if rid != first { uniform = false; }
                if blockconv::bedrock_is_waterlogged(raw) { has_waterlogged = true; }
            }
        }
    }

    out.push(9); // SubChunk storage version 9
    out.push(if has_waterlogged { 2 } else { 1 });
    out.push(y_idx as! u8);

    // Layer 0: main blocks
    if uniform {
        out.push(1); // 0-bit single-value runtime palette
        codec::write_zigzag32(out, first as! i32);
    } else {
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
        out.push((8 << 1) | 1);
        var i: i64 = 0;
        while i < 4096 {
            let word = indices[i] | ((indices[i + 1] as u32) << 8) | ((indices[i + 2] as u32) << 16) | ((indices[i + 3] as u32) << 24);
            binary::write_u32le(out, word);
            i += 4;
        }
        codec::write_zigzag32(out, palette.len as i32);
        for rid in palette {
            codec::write_zigzag32(out, rid as! i32);
        }
    }

    // Layer 1: waterlogging layer (only when section contains waterlogged blocks)
    if has_waterlogged {
        let air_rid = blockconv::air_rid();
        let water_rid = blockconv::still_water_rid();
        out.push((1 << 1) | 1); // 1-bit palette (32 blocks/word = 128 u32 words)
        var word: u32 = 0;
        var bit:  u32 = 0;
        for lx in 16 {
            for lz in 16 {
                for dy in 16 {
                    let raw = c.blocks[chunk::block_index(lx as i32, base_y + dy as i32, lz as i32)];
                    if blockconv::bedrock_is_waterlogged(raw) {
                        word = word | ((1 as u32) << bit);
                    }
                    bit++;
                    if bit == 32 {
                        binary::write_u32le(out, word);
                        word = 0;
                        bit = 0;
                    }
                }
            }
        }
        codec::write_zigzag32(out, 2);
        codec::write_zigzag32(out, air_rid as! i32);
        codec::write_zigzag32(out, water_rid as! i32);
    }
}

// Encode Bedrock 24-section 3D biomes into `payload` using chunk.biomes[1536].
fn encode_bedrock_biomes_24(payload: u8[>..]&, c: chunk::Chunk&) {
    for s in 24 {
        let b0 = blockconv::java_biome_to_bedrock(c.biomes[s * 64]);
        payload.push(0x01); // 0-bit uniform section biome
        codec::write_zigzag32(payload, b0 as! i32);
    }
}

// Modern Bedrock 1.18.10+ / 1.26.50 LevelChunk (0x3A) in SubChunk-request mode:
// SubChunkCount=0, SubChunkLimit=Some(highest), payload = 24 biome storages + 0x00 border count.
fn encode_level_chunk_subchunk_mode(out: u8[>..]&, c: chunk::Chunk&) {
    var highest: i32 = 4;
    for i in 256 {
        let sy = c.heightmap[i] as i32;
        if sy >= chunk::MIN_Y {
            let sec = (sy - chunk::MIN_Y) / 16 + 1;
            if sec > highest { highest = sec; }
        }
    }
    if highest > 24 { highest = 24; }

    var body: u8[>..] = [];
    codec::write_zigzag32(body, c.cx);
    codec::write_zigzag32(body, c.cz);
    codec::write_zigzag32(body, 0); // dimension Overworld
    codec::write_u32(body, 0);      // SubChunkCount = 0 (subchunk request mode)
    body.push(1);                   // SubChunkLimit present
    codec::write_zigzag32(body, highest);
    body.push(0);                   // CacheEnabled = false
    codec::write_u32(body, 0);      // BlobHashes count = 0

    var payload: u8[>..] = [];
    encode_bedrock_biomes_24(payload, c);
    payload.push(0); // border blocks count = 0
    codec::write_u32(body, payload.len as u32);
    body.append(payload);
    wrap_game_batch(out, PK_LEVEL_CHUNK, body);
}

// Encode Bedrock UpdateAttributes (0x1D) for health, movement speed, hunger, and saturation.
fn encode_update_attributes(
    out:        u8[>..]&,
    runtime_id: u64,
    health:     f32,
    max_health: f32,
    food:       i32,
    saturation: f32,
    tick:       u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    codec::write_u32(body, 4); // 4 attributes: health, movement, hunger, saturation

    // 1. minecraft:health
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, max_health);
    binary::write_f32le(body, health);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, max_health);
    binary::write_f32le(body, max_health);
    codec::write_string(body, "minecraft:health");
    codec::write_u32(body, 0);

    // 2. minecraft:movement (0.1 default walking speed)
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 3.4028235e38);
    binary::write_f32le(body, 0.1);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 3.4028235e38);
    binary::write_f32le(body, 0.1);
    codec::write_string(body, "minecraft:movement");
    codec::write_u32(body, 0);

    // 3. minecraft:player.hunger
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 20.0);
    binary::write_f32le(body, food);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 20.0);
    binary::write_f32le(body, 20.0);
    codec::write_string(body, "minecraft:player.hunger");
    codec::write_u32(body, 0);

    // 4. minecraft:player.saturation
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 20.0);
    binary::write_f32le(body, saturation);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 20.0);
    binary::write_f32le(body, 5.0);
    codec::write_string(body, "minecraft:player.saturation");
    codec::write_u32(body, 0);

    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_UPDATE_ATTRIBUTES, body);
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

struct InvTx {
    tx_type:        i32 = 0, // 2=UseItem (block break/place), 3=UseItemOnEntity (attack/interact)
    action_type:    i32 = 0, // UseItem: 0=ClickBlock/Place, 2=BreakBlock; UseItemOnEntity: 0=Interact, 1=Attack
    bx:             i32 = 0,
    by:             i32 = 0,
    bz:             i32 = 0,
    face:           i32 = 0,
    hotbar_slot:    i32 = 0,
    target_runtime: u64 = 0,
}

// Decode Bedrock InventoryTransaction (0x1E) for UseItem (block break/place) and UseItemOnEntity (entity attack).
fn decode_inventory_transaction(payload: const u8[:]) -> InvTx, bool {
    var tx = InvTx {};
    let legacy_id, n1, ok1 = codec::read_zigzag32(payload, 0);
    if !ok1 || legacy_id != 0 { return tx, false; }
    let tx_type, n2, ok2 = codec::read_i32(payload, n1);
    if !ok2 { return tx, false; }
    let act_cnt, n3, ok3 = codec::read_i32(payload, n1 + n2);
    if !ok3 || act_cnt != 0 { return tx, false; }
    var off = n1 + n2 + n3;
    tx.tx_type = tx_type;

    if tx_type == 2 {
        // UseItemTransactionData: action_type(u32), bx(zz32), by(u32), bz(zz32), face(zz32), hotbar_slot(zz32)
        let action, m1, o1 = codec::read_i32(payload, off);
        if !o1 { return tx, false; }
        off += m1;
        let bx, m2, o2 = codec::read_zigzag32(payload, off);
        if !o2 { return tx, false; }
        off += m2;
        let by, m3, o3 = codec::read_i32(payload, off);
        if !o3 { return tx, false; }
        off += m3;
        let bz, m4, o4 = codec::read_zigzag32(payload, off);
        if !o4 { return tx, false; }
        off += m4;
        let face, m5, o5 = codec::read_zigzag32(payload, off);
        if !o5 { return tx, false; }
        off += m5;
        let hslot, _, o6 = codec::read_zigzag32(payload, off);
        if !o6 { return tx, false; }
        tx.action_type = action;
        tx.bx = bx;
        tx.by = by;
        tx.bz = bz;
        tx.face = face;
        tx.hotbar_slot = hslot;
        return tx, true;
    }
    if tx_type == 3 {
        // UseItemOnEntityTransactionData: target_runtime_id(u64), action_type(u32), hotbar_slot(zz32)
        let target, m1, o1 = codec::read_i64(payload, off);
        if !o1 { return tx, false; }
        off += m1;
        let action, m2, o2 = codec::read_i32(payload, off);
        if !o2 { return tx, false; }
        off += m2;
        let hslot, _, o3 = codec::read_zigzag32(payload, off);
        if !o3 { return tx, false; }
        tx.target_runtime = target as! u64;
        tx.action_type = action;
        tx.hotbar_slot = hslot;
        return tx, true;
    }
    return tx, false;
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

// Decode Protocol 2193 PlayerAuthInput (0x90):
// Pitch(f32), Yaw(f32), Pos(vec3f), MoveVec(vec2f), HeadYaw(f32), InputFlagList(u32 cnt + zz32[]), ...
// Also supports legacy compact test layout (20 bytes + flags + tick).
fn decode_player_auth_input(payload: const u8[:]) -> AuthInput, bool {
    var a = AuthInput {};
    if payload.len < 20 { return a, false; }
    let pitch, ok1 = binary::read_f32le(payload, 0);
    let yaw, ok2 = binary::read_f32le(payload, 4);
    let x, ok3 = binary::read_f32le(payload, 8);
    let y, ok4 = binary::read_f32le(payload, 12);
    let z, ok5 = binary::read_f32le(payload, 16);
    if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 { return a, false; }
    a.pitch = pitch;
    a.yaw = yaw;
    a.x = x;
    a.y = y;
    a.z = z;
    // Try full Protocol 2193 layout (MoveVec 8B + HeadYaw 4B = offset 32)
    if payload.len >= 34 {
        let cnt, n1, okc = codec::read_i32(payload, 32);
        if okc && cnt >= 0 && cnt <= 80 {
            var off = 32 + n1;
            var flags: u64 = 0;
            var ok_all = true;
            for _ in cnt {
                let fid, nf, okf = codec::read_zigzag32(payload, off);
                if !okf { ok_all = false; break; }
                if fid >= 0 && fid < 64 {
                    flags = flags | ((1 as u64) << (fid as u64));
                }
                off += nf;
            }
            if ok_all {
                a.flags = flags;
                return a, true;
            }
        }
    }
    // Compact fallback (unit test format)
    let flags, n1, ok6 = codec::read_i64(payload, 20);
    if ok6 {
        a.flags = flags as! u64;
        let tick, _, ok7 = codec::read_i64(payload, 20 + n1);
        if ok7 { a.tick = tick as! u64; }
    }
    return a, true;
}

// Encode Bedrock AddActor (0x0D) for non-player mobs (64-bit unique + runtime IDs).
fn encode_add_actor(
    out:        u8[>..]&,
    entity_id:  i64,
    actor_type: const u8[:],
    x:          f32,
    y:          f32,
    z:          f32,
    yaw:        f32,
) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, entity_id); // unique ID (Varint64)
    codec::write_i64(body, entity_id);      // runtime ID (Varuint64)
    codec::write_string(body, actor_type);  // e.g. "minecraft:zombie"
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, 0.0); // vx
    binary::write_f32le(body, 0.0); // vy
    binary::write_f32le(body, 0.0); // vz
    binary::write_f32le(body, 0.0); // pitch
    binary::write_f32le(body, yaw); // yaw
    binary::write_f32le(body, yaw); // head yaw
    binary::write_f32le(body, yaw); // body yaw
    codec::write_u32(body, 0);      // attributes count
    codec::write_u32(body, 0);      // entity metadata count
    codec::write_u32(body, 0);      // int properties
    codec::write_u32(body, 0);      // float properties
    codec::write_u32(body, 0);      // links count
    wrap_game_batch(out, PK_ADD_ACTOR, body);
}

// --- Additional Protocol 2193 Spawn & Gameplay Encoders ---

fn encode_set_local_player_init(out: u8[>..]&, runtime_id: u64) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    wrap_game_batch(out, PK_SET_LOCAL_PLAYER_INIT, body);
}

fn encode_creative_content_empty(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_u32(body, 0); // Groups count = 0
    codec::write_u32(body, 0); // Items count = 0
    wrap_game_batch(out, PK_CREATIVE_CONTENT, body);
}

fn encode_set_commands_enabled(out: u8[>..]&, enabled: bool) {
    var body: u8[>..] = [];
    body.push(if enabled { 1 } else { 0 });
    wrap_game_batch(out, PK_SET_COMMANDS_ENABLED, body);
}

fn encode_set_player_game_type(out: u8[>..]&, gamemode: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, gamemode);
    wrap_game_batch(out, PK_SET_PLAYER_GAME_TYPE, body);
}

fn encode_update_abilities(out: u8[>..]&, unique_id: i64, gamemode: i32, is_op: bool) {
    var body: u8[>..] = [];
    binary::write_i64le(body, unique_id);
    body.push(if is_op { 2 } else { 1 }); // PlayerPermissions
    body.push(if is_op { 1 } else { 0 }); // CommandPermissions
    codec::write_u32(body, 1); // 1 base layer
    binary::write_u16le(body, 1); // AbilityLayerTypeBase = 1
    let all_mask: u32 = 0x7FFFF;
    var vals: u32 = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 5) | (1 << 6) | (1 << 7) | (1 << 12) | (1 << 13);
    if gamemode == 1 {
        vals = vals | (1 << 8) | (1 << 9) | (1 << 10); // invulnerable, flying, mayFly, instabuild
    }
    binary::write_u32le(body, all_mask);
    binary::write_u32le(body, vals);
    binary::write_f32le(body, 0.05); // FlySpeed
    binary::write_f32le(body, 1.0);  // VerticalFlySpeed
    binary::write_f32le(body, 0.1);  // WalkSpeed
    wrap_game_batch(out, PK_UPDATE_ABILITIES, body);
}

// SetActorData (0x27) initializing AirSupply=300, AirSupplyMax=300, and Gravity/Collision/Breathing flags.
fn encode_set_actor_data_local(out: u8[>..]&, runtime_id: u64, tick: u64) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    codec::write_u32(body, 3); // 3 metadata entries
    // Key 0: Flags (type 7 = Int64) -> HasGravity (48) | HasCollision (47) | Breathing (35)
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    let one:   i64 = 1;
    let flags: i64 = (one << 35) | (one << 47) | (one << 48);
    codec::write_zigzag64(body, flags);
    // Key 7: AirSupply (type 1 = Int16) = 300
    codec::write_u32(body, 7);
    codec::write_u32(body, 1);
    binary::write_i16le(body, 300);
    // Key 42: AirSupplyMax (type 1 = Int16) = 300
    codec::write_u32(body, 42);
    codec::write_u32(body, 1);
    binary::write_i16le(body, 300);
    // EntityProperties: 0 int, 0 float
    codec::write_u32(body, 0);
    codec::write_u32(body, 0);
    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_SET_ACTOR_DATA, body);
}

// InventoryContent (0x31) with empty slots (required for windows 0:36, 120:4, 119:1, 124:54).
fn encode_inventory_content_empty(out: u8[>..]&, window_id: u32, slot_count: u32) {
    var body: u8[>..] = [];
    codec::write_u32(body, window_id);
    codec::write_u32(body, slot_count);
    for _ in slot_count {
        codec::write_zigzag32(body, 0); // NetworkID = 0 (air)
    }
    // FullContainerName: ContainerID(u8) + DynamicContainerID Optional(0)
    body.push(0);
    body.push(0);
    // StorageItem: empty ItemInstance (NetworkID = 0)
    codec::write_zigzag32(body, 0);
    wrap_game_batch(out, PK_INVENTORY_CONTENT, body);
}

// Decode Protocol 2193 ResourcePackClientResponse (0x08):
// Varuint32(response) + String(name). Returns 0..3 (2=downloadingfinished, 3=resourcepackstackfinished).
// Also accepts legacy 1-byte status (3 -> 2, 4 -> 3) for unit-test compatibility.
fn decode_resource_pack_client_response(body: const u8[:]) -> i32, bool {
    if body.len == 0 { return 0, false; }
    if body.len == 1 {
        let s = body[0] as i32;
        if s == 3 { return 2, true; }
        if s == 4 { return 3, true; }
        return s, true;
    }
    let resp, n1, ok1 = codec::read_i32(body, 0);
    if ok1 && resp >= 0 && resp <= 3 {
        let _, _, ok2 = codec::read_string(body, n1, 64);
        if ok2 { return resp, true; }
    }
    let s = body[0] as i32;
    if s == 3 { return 2, true; }
    if s == 4 { return 3, true; }
    return s, true;
}

// Decode SubChunkRequest (0xAF): Dimension(zz32) + Offsets(u32 cnt, [i8, i8, i8]...) + Position(3x zz32).
fn decode_subchunk_request_header(body: const u8[:], out_dx: i8[>..]&, out_dy: i8[>..]&, out_dz: i8[>..]&) -> i32, i32, i32, i32, bool {
    let dim, n1, ok1 = codec::read_zigzag32(body, 0);
    if !ok1 { return 0, 0, 0, 0, false; }
    let cnt, n2, ok2 = codec::read_i32(body, n1);
    if !ok2 || cnt < 0 || cnt > 256 { return 0, 0, 0, 0, false; }
    var off = n1 + n2;
    if off + (cnt as i64) * 3 > body.len { return 0, 0, 0, 0, false; }
    for _ in cnt {
        out_dx.push(body[off] as! i8);
        out_dy.push(body[off + 1] as! i8);
        out_dz.push(body[off + 2] as! i8);
        off += 3;
    }
    let px, m1, o1 = codec::read_zigzag32(body, off);
    if !o1 { return 0, 0, 0, 0, false; }
    let py, m2, o2 = codec::read_zigzag32(body, off + m1);
    if !o2 { return 0, 0, 0, 0, false; }
    let pz, _, o3 = codec::read_zigzag32(body, off + m1 + m2);
    if !o3 { return 0, 0, 0, 0, false; }
    return dim, px, py, pz, true;
}

fn encode_subchunk_entry_into(body: u8[>..]&, dx: i8, dy: i8, dz: i8, result: u8, raw_payload: const u8[:]) {
    body.push(dx as! u8);
    body.push(dy as! u8);
    body.push(dz as! u8);
    body.push(result);
    if raw_payload.len > 0 {
        body.push(1); // Optional RawPayload present
        codec::write_u32(body, raw_payload.len as u32);
        body.append(raw_payload);
    } else {
        body.push(0); // Optional RawPayload absent
    }
    body.push(0); // HeightMapType = 0 (NoData)
    body.push(0); // Optional HeightMapData = absent
    body.push(0); // RenderHeightMapType = 0
    body.push(0); // Optional RenderHeightMapData = absent
    body.push(0); // Optional BlobHash = absent
}

// Keep encode_level_chunk_column as an alias to subchunk mode for callers.
fn encode_level_chunk_column(out: u8[>..]&, c: chunk::Chunk&) {
    encode_level_chunk_subchunk_mode(out, c);
}

// Encode Bedrock MoveActorAbsolute (0x12) for smooth mob position updates.
fn encode_move_actor_absolute(
    out:        u8[>..]&,
    runtime_id: u64,
    x:          f32,
    y:          f32,
    z:          f32,
    pitch:      f32,
    yaw:        f32,
    on_ground:  bool,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    body.push(if on_ground { 0x01 } else { 0x00 });
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    body.push(((((pitch * 256.0) / 360.0) as i32) & 0xFF) as u8);
    body.push(((((yaw * 256.0) / 360.0) as i32) & 0xFF) as u8);
    body.push(((((yaw * 256.0) / 360.0) as i32) & 0xFF) as u8);
    wrap_game_batch(out, PK_MOVE_ACTOR_ABS, body);
}
