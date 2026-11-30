// Bedrock Edition Protocol 2225 login handshake, disconnect, network settings, and resource pack codecs.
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

// Protocol 2225 Disconnect (0x05): Reason(VarInt) + HideDisconnectionScreen(bool) + Message(string) + FilteredMessage(string)
fn encode_disconnect(out: u8[>..]&, message: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, 0);
    body.push(0); // HideDisconnectionScreen = false
    codec::write_string(body, message);
    codec::write_string(body, message);
    wrap_game_batch(out, PK_DISCONNECT, body);
}

// Pre-compression Disconnect (0x05) sent before NetworkSettings negotiates compression.
fn encode_disconnect_raw(out: u8[>..]&, message: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, 0);
    body.push(0); // HideDisconnectionScreen = false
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
    var any_mandatory = false;
    for pi in resourcepack::g_packs.packs.len {
        if resourcepack::g_packs.packs[pi].mandatory { any_mandatory = true; }
    }
    body.push(if any_mandatory { 1 } else { 0 }); // TexturePackRequired
    body.push(0); // HasAddons
    body.push(0); // HasScripts
    body.push(0); // ForceDisableVibrantVisuals
    for _ in 16 { body.push(0); } // WorldTemplateUUID (16 bytes)
    codec::write_string(body, ""); // WorldTemplateVersion
    codec::write_u32(body, resourcepack::g_packs.packs.len as u32); // TexturePacks slice
    for pi in resourcepack::g_packs.packs.len {
        let pk = resourcepack::g_packs.packs[pi];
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
        codec::write_string(body, ""); // SubpackName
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
    var any_mandatory = false;
    for pi in resourcepack::g_packs.packs.len {
        if resourcepack::g_packs.packs[pi].mandatory { any_mandatory = true; }
    }
    body.push(if any_mandatory { 1 } else { 0 }); // TexturePackRequired
    // Custom packs from g_packs + 5 vanilla exempted resource packs
    codec::write_u32(body, (resourcepack::g_packs.packs.len + 1) as u32);
    for pi in resourcepack::g_packs.packs.len {
        let pk = resourcepack::g_packs.packs[pi];
        codec::write_string(body, pk.uuid);
        codec::write_string(body, pk.version);
        codec::write_string(body, "");
    }
    codec::write_string(body, "d34cfa4b-2ad1-453d-a0db-668b429a3ea0");
    codec::write_string(body, "1.26.66");
    codec::write_string(body, "");
    codec::write_string(body, "1.26.66"); // BaseGameVersion (3-part wire SemVersion for Protocol 2225 / 26.66)
    binary::write_u32le(body, 1); // Experiments count = 1 ("cameras": true)
    codec::write_string(body, "cameras");
    body.push(1);
    body.push(1); // ExperimentsPreviouslyToggled = true
    body.push(0); // IncludeEditorPacks = false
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
    wrap_game_batch(out, PK_RESOURCE_PACK_CHUNK_DATA, body);
}

// Decode Protocol 2225 ResourcePackChunkRequest (0x54): ResourceName(string) + Chunk(i32le).
fn decode_resource_pack_chunk_request(body: const u8[:], pack_id_out: u8[>..]&) -> u32, bool {
    let name, n1, ok1 = codec::read_string(body, 0, 128);
    if !ok1 || name.len == 0 || n1 + 4 > body.len { return 0, false; }
    let chunk_i, ok2 = binary::read_i32le(body, n1);
    if !ok2 || chunk_i < 0 { return 0, false; }
    pack_id_out.append(name);
    return chunk_i as u32, true;
}

// Decode Downloading pack IDs from Protocol 2225 ResourcePackClientResponse (status == 1 / "downloading"):
// Cereal format: VarUInt32(1) + String("downloading") + VarUInt32(count) + strings.
// Falls back to legacy u16le count only if Cereal VarUInt32 parse does not match.
fn decode_resource_pack_downloading_ids(body: const u8[:], ids_out: u8[..64][>..]&) -> bool {
    let resp, n1, ok1 = codec::read_i32(body, 0);
    if !ok1 || resp != 1 { return false; }
    let name, n2, ok2 = codec::read_string(body, n1, 64);
    if !ok2 || name != "downloading" { return false; }
    let list_off: i64 = n1 + n2;
    if list_off >= body.len { return false; }

    // 1) Protocol 2225 Cereal array: VarUInt32 count + length-prefixed pack ID strings
    let vcnt, n_cnt, ok_vc = codec::read_i32(body, list_off);
    if ok_vc && vcnt > 0 && vcnt <= 32 {
        var off = list_off + n_cnt;
        var tmp: u8[..64][>..] = [];
        var all_ok = true;
        for _ in vcnt {
            let pid_s, np, okp = codec::read_string(body, off, 64);
            if !okp || pid_s.len == 0 {
                all_ok = false;
                break;
            }
            off += np;
            var entry: u8[..64] = "";
            for k in pid_s.len { entry.push(pid_s[k]); }
            tmp.push(entry);
        }
        if all_ok && off == body.len && tmp.len > 0 {
            for ti in tmp.len { ids_out.push(tmp[ti]); }
            return true;
        }
    }

    // 2) Legacy pre-Cereal fallback: u16le count + strings
    if list_off + 2 > body.len { return false; }
    let cnt, ok_c = binary::read_u16le(body, list_off);
    if !ok_c || cnt == 0 || cnt > 32 { return false; }
    var off = list_off + 2;
    for _ in cnt {
        let pid_s, np, okp = codec::read_string(body, off, 64);
        if !okp || pid_s.len == 0 { break; }
        off += np;
        var entry: u8[..64] = "";
        for k in pid_s.len { entry.push(pid_s[k]); }
        ids_out.push(entry);
    }
    return ids_out.len > 0;
}

// Decode Protocol 2225 ResourcePackClientResponse (0x08):
// Varuint32(response) + String(name). Returns 0..3 (0=cancel, 1=downloading, 2=downloadingfinished, 3=resourcepackstackfinished).
fn decode_resource_pack_client_response(body: const u8[:]) -> i32, bool {
    if body.len == 0 { return 0, false; }
    let resp, n1, ok1 = codec::read_i32(body, 0);
    if ok1 && resp >= 0 && resp <= 3 {
        let name, _, ok2 = codec::read_string(body, n1, 64);
        if ok2 && (name == "cancel" || name == "downloading" || name == "downloadingfinished" || name == "resourcepackstackfinished") {
            return resp, true;
        }
    }
    return 0, false;
}
