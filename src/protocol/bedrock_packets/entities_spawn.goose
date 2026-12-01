// Bedrock Edition Protocol 2225 player list, skins, player/item spawning, despawn, and respawn codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.skinbridge;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import protocol.bedrock_packets.entities_items;

fn encode_remove_actor(out: u8[>..]&, unique_id: i64) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, unique_id);
    wrap_game_batch(out, PK_REMOVE_ACTOR, body);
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

// Write a 16-byte UUID in Bedrock wire order (two little-endian int64 halves reversed,
// matching gophertunnel Writer.UUID).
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

// Encode Bedrock AddItemActor (0x0F) so dropped items render with their real item model & throw velocity.
fn encode_add_item_actor(
    out:          u8[>..]&,
    entity_id:    i64,
    java_item_id: u16,
    count:        u8,
    x:            f32,
    y:            f32,
    z:            f32,
    vx:           f32,
    vy:           f32,
    vz:           f32,
) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, entity_id);
    codec::write_i64(body, entity_id);
    write_item_instance(body, java_item_id, count);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, vx);
    binary::write_f32le(body, vy);
    binary::write_f32le(body, vz);
    // Explicitly omit HasGravity so Bedrock does not fight server-authoritative 20Hz MoveActorAbsolute updates.
    codec::write_u32(body, 3);
    // Key 0: Flags (type 7 = Int64)
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one: i64 = 1;
    codec::write_zigzag64(body, one << ENTITY_FLAG_HAS_COLLISION);
    // Key 53: Width (type 3 = Float32) = 0.25
    codec::write_u32(body, 53);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.25);
    // Key 54: Height (type 3 = Float32) = 0.25
    codec::write_u32(body, 54);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.25);
    body.push(0); // FromFishing = false
    wrap_game_batch(out, PK_ADD_ITEM_ACTOR, body);
}

// Encode Bedrock TakeItemActor (0x11) to play the fly-to-player pickup animation and remove the drop.
fn encode_take_item_actor(out: u8[>..]&, item_runtime_id: u64, taker_runtime_id: u64) {
    var body: u8[>..] = [];
    codec::write_i64(body, item_runtime_id as! i64);
    codec::write_i64(body, taker_runtime_id as! i64);
    wrap_game_batch(out, PK_TAKE_ITEM_ACTOR, body);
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
    binary::write_i32le(body, -1);         // BuildPlatform = DeviceUnknown (-1)

    // Skin (Protocol 2225 SerializedSkin: PlayFabID removed)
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
    if has_custom {
        binary::write_u32le(body, skin_w);
        binary::write_u32le(body, skin_h);
        codec::write_u32(body, skin_rgba.len as u32);
        body.append(skin_rgba);
    } else {
        var def_rgba: u8[>..] = [];
        skinbridge::generate_default_skin_rgba(skin_slim, def_rgba);
        binary::write_u32le(body, 64); // SkinImageWidth
        binary::write_u32le(body, 64); // SkinImageHeight
        codec::write_u32(body, def_rgba.len as u32); // SkinData len = 16384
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
    codec::write_string(body, "1.26.66"); // GeometryDataEngineVersion (wire SemVersion for Protocol 2225 / 26.66)
    codec::write_u32(body, 0);            // AnimationData len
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
    binary::write_i32le(body, 0);         // SkinColor (Color.int32)
    codec::write_u32(body, 0);            // PersonaPieces count
    codec::write_u32(body, 0);            // PieceTintColours count
    body.push(0);                         // PremiumSkin
    body.push(0);                         // PersonaSkin
    body.push(0);                         // PersonaCapeOnClassicSkin
    body.push(1);                         // PrimaryUser = true
    body.push(1);                         // OverrideAppearance = true
    codec::write_string(body, "True");    // Trusted
    codec::write_string(body, "");        // ProfileHash

    body.push(0);                        // Teacher
    body.push(0);                        // Host
    body.push(0);                        // SubClient
    binary::write_i32le(body, -1);       // PlayerColor (0xFFFFFFFF)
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
    var skin_id: u8[>..] = [];
    format_skin_id(skin_id, entity_id, skin_rgba, skin_slim);
    codec::write_string(body, skin_id);
    if skin_slim {
        codec::write_string(body, "{\"geometry\":{\"default\":\"geometry.humanoid.customSlim\"}}");
    } else {
        codec::write_u32(body, blockconv::skin_resource_patch_len() as u32);
        blockconv::append_skin_resource_patch(body);
    }
    binary::write_u32le(body, skin_w);
    binary::write_u32le(body, skin_h);
    codec::write_u32(body, skin_rgba.len as u32);
    body.append(skin_rgba);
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
    blockconv::append_skin_geometry(body);
    codec::write_string(body, "1.26.66");
    codec::write_u32(body, 0);
    var eff_cape_id: u8[>..] = [];
    if has_cape {
        if cape_id.len > 0 {
            eff_cape_id.append(cape_id);
        } else {
            format(eff_cape_id, "cape-", entity_id);
        }
    }
    codec::write_string(body, eff_cape_id);
    var full_id: u8[>..] = [];
    full_id.append(skin_id);
    if eff_cape_id.len > 0 {
        full_id.push('_');
        full_id.append(eff_cape_id);
    }
    codec::write_string(body, full_id);
    body.push(if skin_slim { 0 } else { 1 });
    binary::write_i32le(body, 0);
    codec::write_u32(body, 0);
    codec::write_u32(body, 0);
    body.push(0);
    body.push(0);
    body.push(0);
    body.push(1); // PrimaryUser = true
    body.push(1); // OverrideAppearance = true
    codec::write_string(body, "True");
    codec::write_string(body, "");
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
    if w == 0 || h == 0 || dlen != expected || dlen > 262144 || off + dlen > payload.len {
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
                    if clen == cexp && clen <= 8192 && off + clen <= payload.len {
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

// Encode Bedrock AddPlayer (0x0C) so Bedrock clients see Java (and other Bedrock) players.
fn encode_add_player(
    out:       u8[>..]&,
    uuid:      const u8[16],
    username:  const u8[:],
    entity_id: i64,
    x:         f32,
    feet_y:    f32,
    z:         f32,
    pitch:     f32,
    yaw:       f32,
    gamemode:  i32,
) {
    var body: u8[>..] = [];
    write_bedrock_uuid(body, uuid);
    codec::write_string(body, username);
    codec::write_i64(body, entity_id); // EntityRuntimeID
    codec::write_string(body, "");     // PlatformChatID
    binary::write_f32le(body, x);
    binary::write_f32le(body, feet_y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, 0.0); // vx
    binary::write_f32le(body, 0.0); // vy
    binary::write_f32le(body, 0.0); // vz
    binary::write_f32le(body, pitch);
    binary::write_f32le(body, yaw);
    binary::write_f32le(body, yaw); // HeadYaw
    write_item_instance(body, 0, 0); // HeldItem = empty
    codec::write_zigzag32(body, gamemode);
    codec::write_u32(body, 6); // EntityMetadata: Flags, Name, Scale, Width, Height, AlwaysShowNameTag
    // Key 0: Flags (type 7 = Int64)
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one:   i64 = 1;
    let flags: i64 = (one << ENTITY_FLAG_BREATHING) | (one << ENTITY_FLAG_HAS_COLLISION) | (one << ENTITY_FLAG_HAS_GRAVITY);
    codec::write_zigzag64(body, flags);
    // Key 4: Name (type 4 = String)
    codec::write_u32(body, 4);
    codec::write_u32(body, 4);
    body.push(4);
    codec::write_string(body, username);
    // Key 38: Scale (type 3 = Float32) = 1.0
    codec::write_u32(body, 38);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 1.0);
    // Key 53: Width (type 3 = Float32) = 0.6
    codec::write_u32(body, 53);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.6);
    // Key 54: Height (type 3 = Float32) = 1.8
    codec::write_u32(body, 54);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 1.8);
    // Key 81: AlwaysShowNameTag (type 0 = Byte) = 1
    codec::write_u32(body, 81);
    codec::write_u32(body, 0);
    body.push(0);
    body.push(1);
    codec::write_u32(body, 0); // EntityProperties IntProperties count = 0
    codec::write_u32(body, 0); // EntityProperties FloatProperties count = 0
    // AbilityData: EntityUniqueID (i64le), PlayerPermissions (u8), CommandPermissions (u8), Layers (1)
    binary::write_i64le(body, entity_id);
    body.push(1); // Member
    body.push(0); // Normal
    codec::write_u32(body, 1); // 1 base layer
    binary::write_u16le(body, 1); // AbilityLayerTypeBase
    binary::write_u32le(body, 0xFFFFF);
    binary::write_u32le(body, 0x3F);
    binary::write_f32le(body, 0.05);
    binary::write_f32le(body, 1.0);
    binary::write_f32le(body, 0.1);
    codec::write_u32(body, 0);     // EntityLinks count = 0
    body.push(0);                  // PassengerBlockData (Optional = absent, Protocol 2225)
    codec::write_string(body, ""); // DeviceID
    binary::write_i32le(body, -1); // BuildPlatform = DeviceUnknown (-1)
    wrap_game_batch(out, PK_ADD_PLAYER, body);
}

// Encode Bedrock SetActorLink (0x29): link_type 1 = Rider (mount), 0 = Remove (dismount).
fn encode_set_actor_link(out: u8[>..]&, ridden_id: i64, rider_id: i64, link_type: u8) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, ridden_id);
    codec::write_zigzag64(body, rider_id);
    body.push(link_type);
    body.push(1); // immediate = true
    body.push(1); // rider_initiated = true
    binary::write_f32le(body, 0.0); // vehicle_angular_velocity
    wrap_game_batch(out, PK_SET_ACTOR_LINK, body);
}
