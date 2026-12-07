// Bedrock Edition 26.66 (Protocol 2225) Player State, UI, Camera, Fog & Transfer Packet Codecs.
// Implements v1.26.66 Cereal wire codecs for Transfer (0x55), ModalFormRequest (0x64),
// CameraShake (0x9F), PlayerFog (0xA0), RequestPermissions (0xB9), UpdateAdventureSettings (0xBC),
// DeathInfo (0xBD), CameraInstruction (300), and SetHud (308).
// Note: StopSound (0x57 / 87) is implemented in `entities_world.goose` (`encode_stop_sound`).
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

// Bounded list caps for DeathInfo (0xBD), PlayerFog (0xA0), and SetHud (308)
const DEATH_INFO_MAX_MESSAGES: i64 = 16;
const PLAYER_FOG_MAX_STACK:    i64 = 64;
const SET_HUD_MAX_ELEMENTS:    i64 = 32;

// Reusable per-packet scratch buffer (cleared before each encode; non-aliasing across encoders).
var g_bpstate_body: u8[>..] = [];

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
    g_bpstate_body.clear();
    codec::write_string(g_bpstate_body, addr);
    binary::write_u16le(g_bpstate_body, port);
    g_bpstate_body.push(if reload_world { 1 } else { 0 });
    g_bpstate_body.push(0); // Gatherings Configuration Optional = absent (hasGatherings = false)
    wrap_game_batch(out, PK_TRANSFER, g_bpstate_body);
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
    g_bpstate_body.clear();
    g_bpstate_body.push(if no_pvm { 1 } else { 0 });
    g_bpstate_body.push(if no_mvp { 1 } else { 0 });
    g_bpstate_body.push(if immutable_world { 1 } else { 0 });
    g_bpstate_body.push(if show_name_tags { 1 } else { 0 });
    g_bpstate_body.push(if auto_jump { 1 } else { 0 });
    wrap_game_batch(out, PK_UPDATE_ADVENTURE_SETTINGS, g_bpstate_body);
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
    g_bpstate_body.clear();
    codec::write_string(g_bpstate_body, attack_name);
    let count = if message_list.len > DEATH_INFO_MAX_MESSAGES {
        DEATH_INFO_MAX_MESSAGES
    } else {
        message_list.len
    };
    codec::write_u32(g_bpstate_body, count as u32);
    for i in count {
        codec::write_string(g_bpstate_body, message_list[i]);
    }
    wrap_game_batch(out, PK_DEATH_INFO, g_bpstate_body);
}

// Convenience wrapper encoding DeathInfo (0xBD) with zero or one message parameter.
fn encode_death_info_single(out: u8[>..]&, attack_name: const u8[:], message: const u8[:]) {
    g_bpstate_body.clear();
    codec::write_string(g_bpstate_body, attack_name);
    if message.len > 0 {
        codec::write_u32(g_bpstate_body, 1);
        codec::write_string(g_bpstate_body, message);
    } else {
        codec::write_u32(g_bpstate_body, 0);
    }
    wrap_game_batch(out, PK_DEATH_INFO, g_bpstate_body);
}

// Encode RequestPermissions (0xB9 / 185, v1.26.66 RequestPermissionsPacketPayload):
//   #0 TargetPlayerRawId (i64le), #1 PlayerPermissionLevel (ZigZag32, 0..3), #2 CustomFlags (u16le)
fn encode_request_permissions(out: u8[>..]&, req: RequestPermissions) {
    g_bpstate_body.clear();
    binary::write_i64le(g_bpstate_body, req.target_player_raw_id);
    codec::write_zigzag32(g_bpstate_body, req.perm_level);
    binary::write_u16le(g_bpstate_body, req.custom_flags);
    wrap_game_batch(out, PK_REQUEST_PERMISSIONS, g_bpstate_body);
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

fn sanitize_bpstate_nonneg_f32(v: f32) -> f32 {
    if !is_finite(v) || v < 0.0 { return 0.0; }
    return v;
}

fn color_u8_to_norm_f32(c: u8) -> f32 {
    let ci: i32 = c;
    let cf: f32 = ci;
    return cf / 255.0;
}

// Encode ModalFormRequest (0x64 / 100, v1.26.66 ModalFormRequestPacketPayload):
//   #0 Form ID (VarUInt32 — uint32 + Compression)
//   #1 Form UI JSON (string)
fn encode_modal_form_request(out: u8[>..]&, form_id: u32, form_json: const u8[:]) {
    g_bpstate_body.clear();
    codec::write_u32(g_bpstate_body, form_id);
    codec::write_string(g_bpstate_body, form_json);
    wrap_game_batch(out, PK_MODAL_FORM_REQUEST, g_bpstate_body);
}

// Encode PlayerFog (0xA0 / 160, v1.26.66 PlayerFogPacketPayload):
//   #0 Fog Stack (VarUInt32 len + string[])
fn encode_player_fog(out: u8[>..]&, fog_ids: const u8[:][:]) {
    g_bpstate_body.clear();
    let count = if fog_ids.len > PLAYER_FOG_MAX_STACK {
        PLAYER_FOG_MAX_STACK
    } else {
        fog_ids.len
    };
    codec::write_u32(g_bpstate_body, count as u32);
    for i in count {
        codec::write_string(g_bpstate_body, fog_ids[i]);
    }
    wrap_game_batch(out, PK_PLAYER_FOG, g_bpstate_body);
}

// Convenience wrapper encoding PlayerFog (0xA0 / 160) with zero (empty string = clear) or one fog ID.
fn encode_player_fog_single(out: u8[>..]&, fog_id: const u8[:]) {
    g_bpstate_body.clear();
    if fog_id.len > 0 {
        codec::write_u32(g_bpstate_body, 1);
        codec::write_string(g_bpstate_body, fog_id);
    } else {
        codec::write_u32(g_bpstate_body, 0);
    }
    wrap_game_batch(out, PK_PLAYER_FOG, g_bpstate_body);
}

// Encode CameraShake (0x9F / 159, v1.26.66 CameraShakePacketPayload):
//   #0 Intensity (f32le)
//   #1 Seconds (f32le)
//   #2 Shake Type (u8 enum: 0=Positional, 1=Rotational)
//   #3 Shake Action (u8 enum: 0=Add, 1=Stop)
fn encode_camera_shake(out: u8[>..]&, intensity: f32, duration: f32, shake_type: u8, action: u8) {
    g_bpstate_body.clear();
    binary::write_f32le(g_bpstate_body, sanitize_bpstate_nonneg_f32(intensity));
    binary::write_f32le(g_bpstate_body, sanitize_bpstate_nonneg_f32(duration));
    let st = if shake_type == CAMERA_SHAKE_TYPE_ROTATIONAL {
        CAMERA_SHAKE_TYPE_ROTATIONAL
    } else {
        CAMERA_SHAKE_TYPE_POSITIONAL
    };
    let act = if action == CAMERA_SHAKE_ACTION_STOP {
        CAMERA_SHAKE_ACTION_STOP
    } else {
        CAMERA_SHAKE_ACTION_ADD
    };
    g_bpstate_body.push(st);
    g_bpstate_body.push(act);
    wrap_game_batch(out, PK_CAMERA_SHAKE, g_bpstate_body);
}

// Encode CameraInstruction fade (300 / 0x12C, v1.26.66 CameraInstructionPacketPayload):
//   CameraInstruction has 9 optional fields in ordinal order:
//   #0 Set(opt), #1 Clear(opt), #2 Fade(opt), #3 Target(opt), #4 RemoveTarget(opt),
//   #5 FieldOfView(opt), #6 Spline(opt), #7 AttachToEntity(opt), #8 DetachFromEntity(opt).
//   FadeInstruction: #0 Time(opt: fadeIn, hold, fadeOut f32le),
//                    #1 Color(opt: red, green, blue normalized 0.0..1.0 f32le).
fn encode_camera_fade(
    out:      u8[>..]&,
    fade_in:  f32,
    stay:     f32,
    fade_out: f32,
    r:        u8,
    g:        u8,
    b:        u8,
) {
    g_bpstate_body.clear();
    g_bpstate_body.push(0); // #0 Set = absent
    g_bpstate_body.push(0); // #1 Clear = absent
    g_bpstate_body.push(1); // #2 Fade = present
    g_bpstate_body.push(1); // Fade.#0 Time = present
    binary::write_f32le(g_bpstate_body, sanitize_bpstate_nonneg_f32(fade_in));
    binary::write_f32le(g_bpstate_body, sanitize_bpstate_nonneg_f32(stay));
    binary::write_f32le(g_bpstate_body, sanitize_bpstate_nonneg_f32(fade_out));
    g_bpstate_body.push(1); // Fade.#1 Color = present
    binary::write_f32le(g_bpstate_body, color_u8_to_norm_f32(r));
    binary::write_f32le(g_bpstate_body, color_u8_to_norm_f32(g));
    binary::write_f32le(g_bpstate_body, color_u8_to_norm_f32(b));
    g_bpstate_body.push(0); // #3 Target = absent
    g_bpstate_body.push(0); // #4 RemoveTarget = absent
    g_bpstate_body.push(0); // #5 FieldOfView = absent
    g_bpstate_body.push(0); // #6 Spline = absent
    g_bpstate_body.push(0); // #7 AttachToEntity = absent
    g_bpstate_body.push(0); // #8 DetachFromEntity = absent
    wrap_game_batch(out, PK_CAMERA_INSTRUCTION, g_bpstate_body);
}

// Encode CameraInstruction clear (300 / 0x12C, v1.26.66 CameraInstruction.#1 Clear = present).
fn encode_camera_clear(out: u8[>..]&, clear: bool) {
    g_bpstate_body.clear();
    g_bpstate_body.push(0); // #0 Set = absent
    g_bpstate_body.push(1); // #1 Clear = present
    g_bpstate_body.push(if clear { 1 } else { 0 });
    g_bpstate_body.push(0); // #2 Fade = absent
    g_bpstate_body.push(0); // #3 Target = absent
    g_bpstate_body.push(0); // #4 RemoveTarget = absent
    g_bpstate_body.push(0); // #5 FieldOfView = absent
    g_bpstate_body.push(0); // #6 Spline = absent
    g_bpstate_body.push(0); // #7 AttachToEntity = absent
    g_bpstate_body.push(0); // #8 DetachFromEntity = absent
    wrap_game_batch(out, PK_CAMERA_INSTRUCTION, g_bpstate_body);
}

// Encode SetHud (308 / 0x134, v1.26.66 SetHudPacketPayload):
//   #0 Hud Element (VarUInt32 len + ZigZag32[] HudElement 0..12, Compression + Enum-as-Value)
//   #1 Hud Visible (ZigZag32 HudVisibility: 0=Hide, 1=Reset, Compression + Enum-as-Value)
// Skips out-of-range element IDs outside 0..12 and bounds array length to SET_HUD_MAX_ELEMENTS.
fn encode_set_hud(out: u8[>..]&, elements: const i32[:], visible: bool) {
    g_bpstate_body.clear();
    var valid_count: i64 = 0;
    for i in elements.len {
        let e = elements[i];
        if e >= HUD_ELEM_PAPER_DOLL && e <= HUD_ELEM_ITEM_TEXT {
            valid_count += 1;
            if valid_count >= SET_HUD_MAX_ELEMENTS { break; }
        }
    }
    codec::write_u32(g_bpstate_body, valid_count as u32);
    var written: i64 = 0;
    for i in elements.len {
        if written >= valid_count { break; }
        let e = elements[i];
        if e >= HUD_ELEM_PAPER_DOLL && e <= HUD_ELEM_ITEM_TEXT {
            codec::write_zigzag32(g_bpstate_body, e);
            written += 1;
        }
    }
    codec::write_zigzag32(g_bpstate_body, if visible { HUD_VISIBILITY_RESET } else { HUD_VISIBILITY_HIDE });
    wrap_game_batch(out, PK_SET_HUD, g_bpstate_body);
}
