// Bedrock Edition Protocol 2225 login handshake, disconnect, network settings, and resource pack codecs.
//
// Invariants:
// - `encode_network_settings` and `encode_disconnect_raw` use `wrap_game_batch_raw` (no compression
//   algorithm byte) because they are sent prior to `NetworkSettings` compression negotiation.
// - `encode_resource_pack_stack` always emits wildcard `"*"` for `BaseGameVersion`, sets
//   `Experiments = 0`, and never injects synthetic/unregistered built-in pack IDs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.resourcepack;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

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

// Protocol 2225 Disconnect (0x05, v1.26.66 DisconnectPacketPayload):
//   Reason(ZigZag32) + Messages oneOf(VarUInt32 0=present: Message + FilteredMessage).
fn encode_disconnect(out: u8[>..]&, message: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, 0);
    body.push(0); // Messages oneOf selector = 0 (DisconnectPacketMessages present)
    codec::write_string(body, message);
    codec::write_string(body, message);
    wrap_game_batch(out, PK_DISCONNECT, body);
}

// Pre-compression Disconnect (0x05) sent before NetworkSettings negotiates compression.
fn encode_disconnect_raw(out: u8[>..]&, message: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, 0);
    body.push(0); // Messages oneOf selector = 0 (DisconnectPacketMessages present)
    codec::write_string(body, message);
    codec::write_string(body, message);
    wrap_game_batch_raw(out, PK_DISCONNECT, body);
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

// Protocol 2225 (Bedrock 26.66 / Mojang bedrock-protocol-docs v1.26.66) ResourcePacksInfo wire format.
fn encode_resource_packs_info(out: u8[>..]&) {
    var body: u8[>..] = [];
    let pack_count, any_mandatory = resourcepack::bedrock_stack_info(resourcepack::g_packs);
    body.push(if any_mandatory { 1 } else { 0 }); // TexturePackRequired
    body.push(0); // HasAddons
    body.push(0); // HasScripts
    body.push(0); // ForceDisableVibrantVisuals
    for _ in 16 { body.push(0); } // WorldTemplateUUID (16 bytes)
    codec::write_string(body, ""); // WorldTemplateVersion
    codec::write_u32(body, pack_count as u32); // TexturePacks slice
    for pi in resourcepack::g_packs.packs.len {
        let pk = resourcepack::g_packs.packs[pi];
        if pk.java_only { continue; }
        // Protocol 2225 mce::UUID is two little-endian uint64 halves (MSB u64le, then LSB u64le).
        var ui: i64 = 7;
        while ui >= 0 {
            body.push(pk.uuid_bytes[ui]);
            ui--;
        }
        var uj: i64 = 15;
        while uj >= 8 {
            body.push(pk.uuid_bytes[uj]);
            uj--;
        }
        codec::write_string(body, pk.version); // PackVersion
        binary::write_u64le(body, pk.size as u64); // PackSize
        codec::write_string(body, ""); // ContentKey
        codec::write_string(body, pk.subpack); // SubpackName
        codec::write_string(body, ""); // ContentIdentity
        body.push(0); // HasScripts
        body.push(0); // IsAddonPack
        body.push(0); // IsRayTracingCapable
        codec::write_string(body, pk.url); // CDNURL
    }
    wrap_game_batch(out, PK_RESOURCE_PACKS_INFO, body);
}

// Protocol 2225 (Bedrock 26.66 / Mojang bedrock-protocol-docs v1.26.66) ResourcePackStack wire format.
fn encode_resource_pack_stack(out: u8[>..]&) {
    var body: u8[>..] = [];
    let pack_count, any_mandatory = resourcepack::bedrock_stack_info(resourcepack::g_packs);
    body.push(if any_mandatory { 1 } else { 0 }); // TexturePackRequired
    // Send only active Bedrock packs registered in g_packs (no synthetic/mismatched built-in pack IDs).
    codec::write_u32(body, pack_count as u32);
    for pi in resourcepack::g_packs.packs.len {
        let pk = resourcepack::g_packs.packs[pi];
        if pk.java_only { continue; }
        codec::write_string(body, pk.uuid);
        codec::write_string(body, pk.version);
        codec::write_string(body, pk.subpack);
    }
    codec::write_string(body, "*"); // BaseGameVersion wildcard (matches BDS 1.26.66 / Protocol 2225)
    binary::write_u32le(body, 0);   // Experiments count = 0 (matches StartGame)
    body.push(0);                   // ExperimentsEverToggled = false
    body.push(0);                   // IncludeEditorPacks = false
    wrap_game_batch(out, PK_RESOURCE_PACK_STACK, body);
}

// Protocol 2225 ResourcePackDataInfo (0x52): ResourceName + ChunkSize(u32le) + ChunkCount(u32le)
// + FileSize(u64le) + FileHash(bytes) + IsPremium(bool) + PackType(u8=6 Resources).
fn encode_resource_pack_data_info(
    out:         u8[>..]&,
    pack_id:     const u8[:],
    chunk_size:  u32,
    chunk_count: u32,
    file_size:   u64,
    sha256_raw:  u8[32],
) {
    var body: u8[>..] = [];
    codec::write_string(body, pack_id);
    binary::write_u32le(body, chunk_size);
    binary::write_u32le(body, chunk_count);
    binary::write_u64le(body, file_size);
    codec::write_u32(body, 32);
    for i in 32 { body.push(sha256_raw[i]); }
    body.push(0); // IsPremiumPack = false
    body.push(6); // PackType = Resources (6)
    wrap_game_batch(out, PK_RESOURCE_PACK_DATA_INFO, body);
}

// Protocol 2225 ResourcePackChunkData (0x53): ResourceName + ChunkID(u32le) + ByteOffset(u64le) + ChunkData(bytes).
// Uses 0xFF (compression=none) per-batch header because .mcpack chunks are already ZIP-compressed.
fn encode_resource_pack_chunk_data(
    out:        u8[>..]&,
    pack_id:    const u8[:],
    chunk_id:   u32,
    byte_off:   u64,
    chunk_data: const u8[:],
) {
    var body: u8[>..] = [];
    codec::write_string(body, pack_id);
    binary::write_u32le(body, chunk_id);
    binary::write_u64le(body, byte_off);
    codec::write_u32(body, chunk_data.len as u32);
    body.append(chunk_data);
    wrap_game_batch_uncompressed(out, PK_RESOURCE_PACK_CHUNK_DATA, body);
}

// Decode Protocol 2225 ResourcePackChunkRequest (0x54): ResourceName(string) + Chunk(i32le).
fn decode_resource_pack_chunk_request(body: const u8[:], pack_id_out: u8[>..]&) -> u32, bool {
    let name, n1, ok1 = codec::read_string(body, 0, 128);
    if !ok1 || name.len == 0 || n1 + 4 != body.len { return 0, false; }
    let chunk_i, ok2 = binary::read_i32le(body, n1);
    if !ok2 || chunk_i < 0 { return 0, false; }
    pack_id_out.append(name);
    return chunk_i as u32, true;
}

// Protocol 2225 Cereal-only response: VarUInt32 selector + String(name),
// with VarUInt32 count + strings only for Downloading.
// Mojang v1.26.66 ResourcePackClientResponsePacketPayload and gophertunnel
// v1.63.0 (8c30047d86617a56e1f1871e3a1d47ec4f670d99), resource_pack_client_response.go.
// Existing local limits: 0..32 nonempty pack IDs (0 allowed when all missing packs are
// fetched via HTTP CDN URLs per Mojang v1.26.66 schema), each at most 64 bytes.
// All permitted selectors/counts/string lengths have a one-byte canonical
// VarUInt32 representation; reject overlong/overflowing values at this boundary.
fn decode_resource_pack_response(body: const u8[:], ids_out: u8[..64][>..]&, store_ids: bool) -> i32, bool {
    if body.len < 2 { return 0, false; }
    let resp = body[0] as i32;
    let name_len = body[1] as i64;
    if resp > 3 || name_len > 64 || 2 + name_len > body.len { return 0, false; }
    let name = body[2..2 + name_len];
    if !((resp == 0 && name == "cancel")
        || (resp == 1 && name == "downloading")
        || (resp == 2 && name == "downloadingfinished")
        || (resp == 3 && name == "resourcepackstackfinished")) { return 0, false; }
    var off: i64 = 2 + name_len;
    if resp != 1 { return resp, off == body.len; }
    if off >= body.len { return 0, false; }
    let cnt = body[off] as i64;
    off++;
    if cnt > 32 { return 0, false; }
    var tmp: u8[..64][>..] = [];
    for _ in cnt {
        if off >= body.len { return 0, false; }
        let pid_len = body[off] as i64;
        off++;
        if pid_len == 0 || pid_len > 64 || off + pid_len > body.len { return 0, false; }
        if store_ids {
            var entry: u8[..64] = "";
            for k in pid_len { entry.push(body[off + k]); }
            tmp.push(entry);
        }
        off += pid_len;
    }
    if off != body.len { return 0, false; }
    // Commit only after validating the entire packet, never a partial list.
    for ti in tmp.len { ids_out.push(tmp[ti]); }
    return resp, true;
}

fn decode_resource_pack_downloading_ids(body: const u8[:], ids_out: u8[..64][>..]&) -> bool {
    let resp, ok = decode_resource_pack_response(body, ids_out, true);
    return ok && resp == 1;
}

// Returns 0..3 (cancel, downloading, downloadingfinished, resourcepackstackfinished).
fn decode_resource_pack_client_response(body: const u8[:]) -> i32, bool {
    var unused: u8[..64][>..] = [];
    return decode_resource_pack_response(body, unused, false);
}
