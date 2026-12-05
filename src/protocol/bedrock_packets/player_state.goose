// Bedrock Edition 26.66 (Protocol 2225) Player State & Server Transfer Packet Codecs.
// Implements v1.26.66 Cereal wire codecs for Transfer (0x55), RequestPermissions (0xB9),
// UpdateAdventureSettings (0xBC), and DeathInfo (0xBD).
namespace bedrock_packets;

import binary;
import protocol.codec;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

// RequestPermissions (0xB9) valid PlayerPermissionLevel bounds (v1.26.66)
const PERM_LEVEL_VISITOR:  i32 = 0;
const PERM_LEVEL_MEMBER:   i32 = 1;
const PERM_LEVEL_OPERATOR: i32 = 2;
const PERM_LEVEL_CUSTOM:   i32 = 3;

// Bounded message list cap for DeathInfo (0xBD)
const DEATH_INFO_MAX_MESSAGES: i64 = 16;

struct AdventureSettings {
    no_pvm:          bool = false,
    no_mvp:          bool = false,
    immutable_world: bool = false,
    show_name_tags:  bool = true,
    auto_jump:       bool = true,
}

struct RequestPermissions {
    target_player_raw_id: i64 = 0,
    perm_level:           i32 = PERM_LEVEL_VISITOR,
    custom_flags:         u16 = 0,
}

// Encode Transfer (0x55 / 85, v1.26.66 TransferPacketPayload):
//   #0 Server Address (string)
//   #1 Server Port (u16le)
//   #2 Reload World (bool)
//   #3 Gatherings Configuration (Optional = absent / false)
fn encode_transfer(out: u8[>..]&, addr: const u8[:], port: u16, reload_world: bool) {
    var body: u8[>..] = [];
    codec::write_string(body, addr);
    binary::write_u16le(body, port);
    body.push(if reload_world { 1 } else { 0 });
    body.push(0); // Gatherings Configuration Optional = absent (hasGatherings = false)
    wrap_game_batch(out, PK_TRANSFER, body);
}

// Encode UpdateAdventureSettings (0xBC / 188, v1.26.66 UpdateAdventureSettingsPacketPayload):
//   AdventureSettings: #0 noPvM(bool), #1 noMvP(bool), #2 immutableWorld(bool),
//                      #3 showNameTags(bool), #4 autoJump(bool)
fn encode_update_adventure_settings(
    out:             u8[>..]&,
    no_pvm:          bool,
    no_mvp:          bool,
    immutable_world: bool,
    show_name_tags:  bool,
    auto_jump:       bool,
) {
    var body: u8[>..] = [];
    body.push(if no_pvm { 1 } else { 0 });
    body.push(if no_mvp { 1 } else { 0 });
    body.push(if immutable_world { 1 } else { 0 });
    body.push(if show_name_tags { 1 } else { 0 });
    body.push(if auto_jump { 1 } else { 0 });
    wrap_game_batch(out, PK_UPDATE_ADVENTURE_SETTINGS, body);
}

// Convenience wrapper encoding UpdateAdventureSettings (0xBC) from an AdventureSettings struct.
fn encode_update_adventure_settings_struct(out: u8[>..]&, cfg: AdventureSettings) {
    encode_update_adventure_settings(
        out,
        cfg.no_pvm,
        cfg.no_mvp,
        cfg.immutable_world,
        cfg.show_name_tags,
        cfg.auto_jump,
    );
}

// Encode DeathInfo (0xBD / 189, v1.26.66 DeathInfoPacketPayload / DeathCauseMessageType):
//   #0 Death Cause Attack Name (string)
//   #1 Death Cause Message List (VarUInt32 len + string[])
fn encode_death_info(out: u8[>..]&, attack_name: const u8[:], message_list: const u8[..64][:]) {
    var body: u8[>..] = [];
    codec::write_string(body, attack_name);
    let count = if message_list.len > DEATH_INFO_MAX_MESSAGES {
        DEATH_INFO_MAX_MESSAGES
    } else {
        message_list.len
    };
    codec::write_u32(body, count as u32);
    for i in count {
        codec::write_string(body, message_list[i]);
    }
    wrap_game_batch(out, PK_DEATH_INFO, body);
}

// Convenience wrapper encoding DeathInfo (0xBD) with zero or one message parameter.
fn encode_death_info_single(out: u8[>..]&, attack_name: const u8[:], message: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_string(body, attack_name);
    if message.len > 0 {
        codec::write_u32(body, 1);
        codec::write_string(body, message);
    } else {
        codec::write_u32(body, 0);
    }
    wrap_game_batch(out, PK_DEATH_INFO, body);
}

// Encode RequestPermissions (0xB9 / 185, v1.26.66 RequestPermissionsPacketPayload):
//   #0 TargetPlayerRawId (i64le), #1 PlayerPermissionLevel (ZigZag32, 0..3), #2 CustomFlags (u16le)
fn encode_request_permissions(out: u8[>..]&, req: RequestPermissions) {
    var body: u8[>..] = [];
    binary::write_i64le(body, req.target_player_raw_id);
    codec::write_zigzag32(body, req.perm_level);
    binary::write_u16le(body, req.custom_flags);
    wrap_game_batch(out, PK_REQUEST_PERMISSIONS, body);
}

// Decode RequestPermissions (0xB9 / 185, v1.26.66 RequestPermissionsPacketPayload):
//   #0 TargetPlayerRawId (i64le)
//   #1 PlayerPermissionLevel (ZigZag32, strictly bounded 0..3)
//   #2 CustomPermissionFlags (u16le)
// Enforces exact EOF (rejects truncated or trailing bytes) and 0..3 permission bounds.
fn decode_request_permissions(payload: const u8[:]) -> RequestPermissions, bool {
    var res = RequestPermissions {};
    if payload.len < 11 { return res, false; }
    let target_id, ok_id = binary::read_i64le(payload, 0);
    if !ok_id { return res, false; }
    let perm, n_perm, ok_perm = codec::read_zigzag32(payload, 8);
    if !ok_perm { return res, false; }
    if perm < PERM_LEVEL_VISITOR || perm > PERM_LEVEL_CUSTOM { return res, false; }
    let flags_off = 8 + n_perm;
    if flags_off + 2 != payload.len { return res, false; }
    let flags, ok_flags = binary::read_u16le(payload, flags_off);
    if !ok_flags { return res, false; }
    res.target_player_raw_id = target_id;
    res.perm_level = perm;
    res.custom_flags = flags;
    return res, true;
}
