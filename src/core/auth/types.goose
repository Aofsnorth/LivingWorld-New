// Bedrock Identity & Client Data structs and fixed-buffer copy helpers.
//
// Public invariants:
// - All string fields use fixed-capacity inline arrays (`u8[..16]`..`u8[..192]`) with zero heap/data-stack growth.
// - `copy_s*` helpers always clear `dst` before copying and truncate silently at capacity without panicking.
namespace auth;

import std;

struct BedrockIdentityData {
    display_name:     u8[..32]  = "",
    identity_uuid:    u8[..40]  = "",
    xuid:             u8[..32]  = "",
    title_id:         u8[..24]  = "",
    playfab_id:       u8[..32]  = "",
    playfab_title_id: u8[..16]  = "",
    client_pub_b64:   u8[..192] = "",
    auth_type:        i32       = 0,
    is_oidc:          bool      = false,
}

struct BedrockClientData {
    skin_id:            u8[..128] = "",
    skin_width:         i32       = 0,
    skin_height:        i32       = 0,
    skin_color:         u8[..16]  = "",
    arm_size:           u8[..16]  = "",
    cape_id:            u8[..64]  = "",
    cape_width:         i32       = 0,
    cape_height:        i32       = 0,
    device_os:          i32       = 0,
    device_id:          u8[..64]  = "",
    device_model:       u8[..64]  = "",
    game_version:       u8[..32]  = "",
    language_code:      u8[..16]  = "",
    server_address:     u8[..96]  = "",
    third_party_name:   u8[..32]  = "",
    self_signed_id:     u8[..40]  = "",
    playfab_id:         u8[..32]  = "",
    client_random_id:   i64       = 0,
    current_input_mode: i32       = 0,
    default_input_mode: i32       = 0,
    gui_scale:          i32       = 0,
    persona_skin:       bool      = false,
    premium_skin:       bool      = false,
    trusted_skin:       bool      = false,
}

fn copy_s16(dst: u8[..16]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 16 { src.len } else { 16 };
    for i in n { dst.push(src[i]); }
}
fn copy_s24(dst: u8[..24]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 24 { src.len } else { 24 };
    for i in n { dst.push(src[i]); }
}
fn copy_s32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}
fn copy_s40(dst: u8[..40]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 40 { src.len } else { 40 };
    for i in n { dst.push(src[i]); }
}
fn copy_s64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}
fn copy_s96(dst: u8[..96]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 96 { src.len } else { 96 };
    for i in n { dst.push(src[i]); }
}
fn copy_s128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 128 { src.len } else { 128 };
    for i in n { dst.push(src[i]); }
}
fn copy_s192(dst: u8[..192]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 192 { src.len } else { 192 };
    for i in n { dst.push(src[i]); }
}
