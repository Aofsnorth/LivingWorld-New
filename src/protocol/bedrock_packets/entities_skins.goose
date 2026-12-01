// Bedrock Edition Protocol 2225 UUID, PlayerList, and PlayerSkin codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.skinbridge;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

const SKIN_DEFAULT_DIM:    u32 = 64;
const SKIN_MAX_RGBA_BYTES: i64 = 262144;
const CAPE_MAX_RGBA_BYTES: i64 = 8192;
const DEVICE_UNKNOWN:      i32 = -1;

// Write a 16-byte UUID in Bedrock wire order (two little-endian int64 halves reversed).
fn write_bedrock_uuid(out: u8[>..]&, uuid: const u8[16]) {
    var i: i64 = 7;
    while i >= 0 {
        out.push(uuid[i]);
        i--;
    }
    var j: i64 = 15;
    while j >= 8 {
        out.push(uuid[j]);
        j--;
    }
}

// Build a valid 36-char UUID SkinID/FullID incorporating entity_id + skin content FNV-1a hash + slim flag
// so Bedrock's client skin cache never collides across different skins or runtime updates.
fn format_skin_id(out: u8[>..]&, entity_id: i64, skin_rgba: const u8[:], skin_slim: bool) {
    var h: u64 = 14695981039346656037 ^ (entity_id as! u64);
    if skin_slim { h = h ^ 0x511A511A; }
    let step: i64 = if skin_rgba.len > 1024 { skin_rgba.len / 256 } else { 1 };
    var i: i64 = 0;
    while i < skin_rgba.len {
        h = (h ^ skin_rgba[i]) * 1099511628211;
        i += step;
    }
    out.append("00000000-0000-4000-8000-");
    let hex = "0123456789abcdef";
    var shift: i32 = 44;
    while shift >= 0 {
        out.push(hex[((h >> (shift as u64)) & 0x0F) as i64]);
        shift -= 4;
    }
}

// Write a Protocol 2225 SerializedSkin payload (shared by PlayerListActionAdd and PlayerSkin).
fn write_serialized_skin(
    body:           u8[>..]&,
    entity_id:      i64,
    skin_rgba:      const u8[:],
    skin_w:         u32,
    skin_h:         u32,
    skin_slim:      bool,
    cape_rgba:      const u8[:],
    cape_w:         u32,
    cape_h:         u32,
    cape_id:        const u8[:],
    allow_fallback: bool,
) {
    var skin_id: u8[>..] = [];
    format_skin_id(skin_id, entity_id, skin_rgba, skin_slim);
    codec::write_string(body, skin_id);
    if skin_slim {
        codec::write_string(body, "{\"geometry\":{\"default\":\"geometry.humanoid.customSlim\"}}");
    } else {
        codec::write_u32(body, blockconv::skin_resource_patch_len() as u32);
        blockconv::append_skin_resource_patch(body);
    }
    let has_custom = skin_w > 0 && skin_h > 0 && skin_rgba.len == ((skin_w as i64) * skin_h * 4);
    if has_custom || !allow_fallback {
        binary::write_u32le(body, skin_w);
        binary::write_u32le(body, skin_h);
        codec::write_u32(body, skin_rgba.len as u32);
        body.append(skin_rgba);
    } else {
        var def_rgba: u8[>..] = [];
        skinbridge::generate_default_skin_rgba(skin_slim, def_rgba);
        binary::write_u32le(body, SKIN_DEFAULT_DIM);
        binary::write_u32le(body, SKIN_DEFAULT_DIM);
        codec::write_u32(body, def_rgba.len as u32);
        body.append(def_rgba);
    }
    codec::write_u32(body, 0); // Animations count
    let has_cape = cape_w > 0 && cape_h > 0 && cape_rgba.len == ((cape_w as i64) * cape_h * 4);
    if has_cape {
        binary::write_u32le(body, cape_w);
        binary::write_u32le(body, cape_h);
        codec::write_u32(body, cape_rgba.len as u32);
        body.append(cape_rgba);
    } else {
        binary::write_u32le(body, 0); // CapeImageWidth
        binary::write_u32le(body, 0); // CapeImageHeight
        codec::write_u32(body, 0);    // CapeData len
    }
    codec::write_u32(body, blockconv::skin_geometry_len() as u32);
    blockconv::append_skin_geometry(body); // Valid JSON defining geometry.humanoid.custom & customSlim
    codec::write_string(body, BEDROCK_WIRE_GAME_VERSION);
    codec::write_u32(body, 0); // AnimationData len
    var eff_cape_id: u8[>..] = [];
    if has_cape {
        if cape_id.len > 0 {
            eff_cape_id.append(cape_id);
        } else {
            format(eff_cape_id, "cape-", entity_id);
        }
    }
    codec::write_string(body, eff_cape_id); // CapeID
    var full_id: u8[>..] = [];
    full_id.append(skin_id);
    if eff_cape_id.len > 0 {
        full_id.push('_');
        full_id.append(eff_cape_id);
    }
    codec::write_string(body, full_id); // FullID
    body.push(if skin_slim { 0 } else { 1 }); // ArmSize: 0=Slim, 1=Wide
    binary::write_i32le(body, 0);             // SkinColor (Color.int32)
    codec::write_u32(body, 0);                // PersonaPieces count
    codec::write_u32(body, 0);                // PieceTintColours count
    body.push(0);                             // PremiumSkin
    body.push(0);                             // PersonaSkin
    body.push(0);                             // PersonaCapeOnClassicSkin
    body.push(1);                             // PrimaryUser = true
    body.push(1);                             // OverrideAppearance = true
    codec::write_string(body, "True");        // Trusted
    codec::write_string(body, "");            // ProfileHash
}

// Encode Bedrock PlayerList (0x3F) ActionAdd (variant=1, legacy=0) with real XUID, PlayFabID,
// RGBA skin (or vanilla Steve/Alex fallback via SkinBridge), and optional RGBA cape.
fn encode_player_list_add_full(
    out:        u8[>..]&,
    uuid:       const u8[16],
    entity_id:  i64,
    username:   const u8[:],
    xuid:       const u8[:],
    playfab_id: const u8[:],
    skin_rgba:  const u8[:],
    skin_w:     u32,
    skin_h:     u32,
    skin_slim:  bool,
    cape_rgba:  const u8[:],
    cape_w:     u32,
    cape_h:     u32,
    cape_id:    const u8[:],
) {
    var body: u8[>..] = [];
    codec::write_u32(body, 1); // Entries count = 1
    codec::write_u32(body, 1); // ActionType variant = 1 (PlayerListActionAdd)
    body.push(0);              // legacyAction = 0 (PlayerListActionAdd)
    write_bedrock_uuid(body, uuid);
    codec::write_zigzag64(body, entity_id);
    codec::write_string(body, username);
    codec::write_string(body, xuid);       // XUID
    codec::write_string(body, playfab_id); // PlayFabID (moved from SerializedSkin in Protocol 2225)
    codec::write_string(body, "");         // PlatformChatID
    binary::write_i32le(body, DEVICE_UNKNOWN);

    write_serialized_skin(body, entity_id, skin_rgba, skin_w, skin_h, skin_slim, cape_rgba, cape_w, cape_h, cape_id, true);

    body.push(0);                  // Teacher
    body.push(0);                  // Host
    body.push(0);                  // SubClient
    binary::write_i32le(body, -1); // PlayerColor (0xFFFFFFFF)
    wrap_game_batch(out, PK_PLAYER_LIST, body);
}

// Encode Bedrock PlayerList (0x3F) ActionAdd (variant=1, legacy=0) with real RGBA skin or default Steve/Alex fallback.
fn encode_player_list_add_skin(
    out:       u8[>..]&,
    uuid:      const u8[16],
    entity_id: i64,
    username:  const u8[:],
    skin_rgba: const u8[:],
    skin_w:    u32,
    skin_h:    u32,
    skin_slim: bool,
) {
    var empty_cape: u8[>..] = [];
    encode_player_list_add_full(out, uuid, entity_id, username, "", "", skin_rgba, skin_w, skin_h, skin_slim, empty_cape, 0, 0, "");
}

// Encode Bedrock PlayerList (0x3F) ActionAdd with default Steve skin.
fn encode_player_list_add(out: u8[>..]&, uuid: const u8[16], entity_id: i64, username: const u8[:]) {
    var empty: u8[>..] = [];
    encode_player_list_add_skin(out, uuid, entity_id, username, empty, 0, 0, false);
}

// Encode Bedrock PlayerList (0x3F) ActionRemove (variant=0, legacy=1).
fn encode_player_list_remove(out: u8[>..]&, uuid: const u8[16]) {
    var body: u8[>..] = [];
    codec::write_u32(body, 1); // Entries count = 1
    codec::write_u32(body, 0); // ActionType variant = 0 (PlayerListActionRemove)
    body.push(1);              // legacyAction = 1 (PlayerListActionRemove)
    write_bedrock_uuid(body, uuid);
    wrap_game_batch(out, PK_PLAYER_LIST, body);
}

// Encode Bedrock PlayerSkin (0x5D) for runtime skin & cape updates.
fn encode_player_skin_full(
    out:       u8[>..]&,
    uuid:      const u8[16],
    entity_id: i64,
    skin_rgba: const u8[:],
    skin_w:    u32,
    skin_h:    u32,
    skin_slim: bool,
    cape_rgba: const u8[:],
    cape_w:    u32,
    cape_h:    u32,
    cape_id:   const u8[:],
) {
    let expected = (skin_w as i64) * skin_h * 4;
    if skin_w == 0 || skin_h == 0 || skin_rgba.len != expected { return; }
    var body: u8[>..] = [];
    write_bedrock_uuid(body, uuid);
    write_serialized_skin(body, entity_id, skin_rgba, skin_w, skin_h, skin_slim, cape_rgba, cape_w, cape_h, cape_id, false);
    codec::write_string(body, ""); // NewSkinName
    codec::write_string(body, ""); // OldSkinName
    wrap_game_batch(out, PK_PLAYER_SKIN, body);
}

// Encode Bedrock PlayerSkin (0x5D) for runtime skin updates.
fn encode_player_skin(
    out:       u8[>..]&,
    uuid:      const u8[16],
    entity_id: i64,
    skin_rgba: const u8[:],
    skin_w:    u32,
    skin_h:    u32,
    skin_slim: bool,
) {
    var empty_cape: u8[>..] = [];
    encode_player_skin_full(out, uuid, entity_id, skin_rgba, skin_w, skin_h, skin_slim, empty_cape, 0, 0, "");
}

fn contains_bytes(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

// Decode Bedrock PlayerSkin (0x5D): extracts SkinImageWidth, SkinImageHeight, slim flag,
// SkinData RGBA bytes, and optional CapeImageWidth, CapeImageHeight, CapeData RGBA bytes.
fn decode_player_skin_with_cape(
    payload:       const u8[:],
    out_rgba:      u8[>..]&,
    out_cape_rgba: u8[>..]&,
) -> u32, u32, bool, u32, u32, bool {
    out_rgba.clear();
    out_cape_rgba.clear();
    if payload.len < 24 { return 0, 0, false, 0, 0, false; }
    var off: i64 = 16; // skip UUID (16 bytes)
    let _, n1, ok1 = codec::read_string(payload, off, 256); // SkinID
    if !ok1 { return 0, 0, false, 0, 0, false; }
    off += n1;
    let patch, n3, ok3 = codec::read_string(payload, off, 4096); // SkinResourcePatch (PlayFabID removed in Protocol 2225)
    if !ok3 { return 0, 0, false, 0, 0, false; }
    off += n3;
    let slim = contains_bytes(patch, "customSlim") || contains_bytes(patch, "slim");
    if off + 8 > payload.len { return 0, 0, false, 0, 0, false; }
    let w, okw = binary::read_u32le(payload, off);
    let h, okh = binary::read_u32le(payload, off + 4);
    if !okw || !okh { return 0, 0, false, 0, 0, false; }
    off += 8;
    let dlen_i, nd, okd = codec::read_i32(payload, off);
    if !okd || dlen_i <= 0 { return 0, 0, false, 0, 0, false; }
    off += nd;
    let dlen = dlen_i as i64;
    let expected = (w as i64) * h * 4;
    if w == 0 || h == 0 || dlen != expected || dlen > SKIN_MAX_RGBA_BYTES || off + dlen > payload.len {
        return 0, 0, false, 0, 0, false;
    }
    for i in dlen { out_rgba.push(payload[off + i]); }
    off += dlen;

    // Parse optional SkinAnimations + CapeData (if present and well-formed).
    var cape_w: u32 = 0;
    var cape_h: u32 = 0;
    let anim_cnt, na, oka = codec::read_i32(payload, off);
    if oka && anim_cnt >= 0 && anim_cnt <= 32 {
        off += na;
        var anim_ok = true;
        for _ in anim_cnt {
            if off + 8 > payload.len { anim_ok = false; break; }
            off += 8; // ImageWidth, ImageHeight
            let alen_i, nal, okal = codec::read_i32(payload, off);
            if !okal || alen_i < 0 || off + nal + alen_i + 12 > payload.len {
                anim_ok = false;
                break;
            }
            off += nal + alen_i + 12; // ImageData + AnimationType(4) + FrameCount(4) + ExpressionType(4)
        }
        if anim_ok && off + 8 <= payload.len {
            let cw, okcw = binary::read_u32le(payload, off);
            let ch, okch = binary::read_u32le(payload, off + 4);
            off += 8;
            if okcw && okch && cw > 0 && ch > 0 {
                let clen_i, nc, okc = codec::read_i32(payload, off);
                if okc && clen_i > 0 {
                    off += nc;
                    let clen = clen_i as i64;
                    let cexp = (cw as i64) * ch * 4;
                    if clen == cexp && clen <= CAPE_MAX_RGBA_BYTES && off + clen <= payload.len {
                        for i in clen { out_cape_rgba.push(payload[off + i]); }
                        cape_w = cw;
                        cape_h = ch;
                    }
                }
            }
        }
    }
    return w, h, slim, cape_w, cape_h, true;
}

// Decode Bedrock PlayerSkin (0x5D): extracts SkinImageWidth, SkinImageHeight, slim flag, and RGBA bytes.
fn decode_player_skin(payload: const u8[:], out_rgba: u8[>..]&) -> u32, u32, bool, bool {
    var dummy_cape: u8[>..] = [];
    let w, h, slim, _, _, ok = decode_player_skin_with_cape(payload, out_rgba, dummy_cape);
    return w, h, slim, ok;
}
