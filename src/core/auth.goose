// Online-mode authentication & crypto primitives for Java (Mojang) & Bedrock (Xbox Live / OIDC JWT).
namespace auth;

import std;
import json;
import core.net;

extern fn md5(data: const u8[:], out: u8[>..]&) = "lw_md5";
extern fn mc_sha1_hex(data: const u8[:], out: u8[>..]&) = "lw_mc_sha1_hex";
extern fn sha256_raw(data: const u8[:], out: u8[>..]&) = "lw_sha256_raw";
extern fn sha384_raw(data: const u8[:], out: u8[>..]&) = "lw_sha384_raw";

extern fn aes128_cfb8_crypt(key: const u8[:], iv: const u8[:], data: const u8[:], encrypt: bool, out: u8[>..]&) -> bool = "lw_aes128_cfb8_crypt";
extern fn aes256_ctr_xor(key: const u8[:], iv: const u8[:], data: const u8[:], out: u8[>..]&) -> bool = "lw_aes256_ctr_xor";
extern fn aes256_ctr_xor_at(key: const u8[:], iv: const u8[:], byte_offset: u64, data: const u8[:], out: u8[>..]&) -> bool = "lw_aes256_ctr_xor_at";
extern fn bedrock_mac(counter: u64, plain: const u8[:], key: const u8[:], out: u8[>..]&) -> bool = "lw_bedrock_mac";

extern fn base64url_decode(src: const u8[:], out: u8[>..]&) -> bool = "lw_base64url_decode";
extern fn base64url_encode(src: const u8[:], out: u8[>..]&) = "lw_base64url_encode";
extern fn base64_std_encode(src: const u8[:], use_padding: bool, out: u8[>..]&) = "lw_base64_std_encode";

extern fn p384_keygen(priv_out: u8[>..]&, pub_out: u8[>..]&) -> bool = "lw_p384_keygen";
extern fn p384_pub_to_spki(pub96: const u8[:], der_out: u8[>..]&) -> bool = "lw_p384_pub_to_spki";
extern fn p384_spki_to_pub(der120: const u8[:], pub_out: u8[>..]&) -> bool = "lw_p384_spki_to_pub";
extern fn p384_shared_secret(priv48: const u8[:], peer_pub: const u8[:], secret_out: u8[>..]&) -> bool = "lw_p384_shared_secret";
extern fn p384_sign_es384(priv48: const u8[:], msg: const u8[:], sig_out: u8[>..]&) -> bool = "lw_p384_sign_es384";
extern fn p384_verify_es384(pub: const u8[:], msg: const u8[:], sig96: const u8[:]) -> bool = "lw_p384_verify_es384";

extern fn rsa1024_keygen(priv_out: u8[>..]&, pub_der_out: u8[>..]&) -> bool = "lw_rsa1024_keygen";
extern fn rsa1024_pkcs1_encrypt(pub: const u8[:], plain: const u8[:], cipher_out: u8[>..]&) -> bool = "lw_rsa1024_pkcs1_encrypt";
extern fn rsa1024_pkcs1_decrypt(priv448: const u8[:], cipher128: const u8[:], plain_out: u8[>..]&) -> bool = "lw_rsa1024_pkcs1_decrypt";

// ==================== UUID Generation (RFC 4122 v3 MD5) ====================

fn push_hex_byte(out: u8[>..]&, b: u8) {
    let hex = "0123456789abcdef";
    out.push(hex[(b >> 4) & 0x0F]);
    out.push(hex[b & 0x0F]);
}

fn format_uuid_dashed(bytes16: const u8[:], out: u8[>..]&) -> bool {
    if bytes16.len != 16 { return false; }
    for i in 16 {
        if i == 4 || i == 6 || i == 8 || i == 10 { out.push('-'); }
        push_hex_byte(out, bytes16[i]);
    }
    return true;
}

// Compute exact Minecraft offline-mode v3 UUID bytes: MD5("OfflinePlayer:" + username) with v3 + RFC 4122 bits.
fn generate_offline_uuid_bytes(username: const u8[:], out: u8[>..]&) {
    var data: u8[>..] = [];
    format(data, "OfflinePlayer:", username);
    var hash: u8[>..] = [];
    md5(data, hash);
    if hash.len == 16 {
        hash[6] = (hash[6] & 0x0F) | 0x30;
        hash[8] = (hash[8] & 0x3F) | 0x80;
        out.append(hash);
    }
}

// Compute exact Minecraft offline-mode dashed UUID string matching Go GenerateOfflineUUID(username).String().
fn generate_offline_uuid(username: const u8[:], out: u8[>..]&) {
    var raw: u8[>..] = [];
    generate_offline_uuid_bytes(username, raw);
    let _ = format_uuid_dashed(raw, out);
}

// Compute Bedrock 1.26.x OIDC identity UUID derived from XUID: MD5("pocket-auth-1-xuid:" + xuid) v3.
fn bedrock_identity_from_xuid(xuid: const u8[:], out: u8[>..]&) {
    var data: u8[>..] = [];
    format(data, "pocket-auth-1-xuid:", xuid);
    var hash: u8[>..] = [];
    md5(data, hash);
    if hash.len == 16 {
        hash[6] = (hash[6] & 0x0F) | 0x30;
        hash[8] = (hash[8] & 0x3F) | 0x80;
        let _ = format_uuid_dashed(hash, out);
    }
}

// ==================== Java Mojang Online-Mode Helpers ====================

// Compute Mojang sessionserver serverId hash from (server_id + shared_secret + pub_key_der).
fn mc_server_hash(server_id: const u8[:], shared_secret: const u8[:], pub_key_der: const u8[:], out: u8[>..]&) {
    var combined: u8[>..] = [];
    combined.append(server_id);
    combined.append(shared_secret);
    combined.append(pub_key_der);
    mc_sha1_hex(combined, out);
}

fn mojang_has_joined_url(username: const u8[:], server_hash: const u8[:], out: u8[>..]&) {
    format(out, "https://sessionserver.mojang.com/session/minecraft/hasJoined?username=", username, "&serverId=", server_hash);
}

fn aes128_cfb8_encrypt(key: const u8[:], iv: const u8[:], plain: const u8[:], out: u8[>..]&) -> bool {
    return aes128_cfb8_crypt(key, iv, plain, true, out);
}

fn aes128_cfb8_decrypt(key: const u8[:], iv: const u8[:], cipher: const u8[:], out: u8[>..]&) -> bool {
    return aes128_cfb8_crypt(key, iv, cipher, false, out);
}

// Parse Mojang sessionserver /hasJoined JSON response (id, name, and optional textures property).
fn parse_mojang_has_joined_json(
    body:        const u8[:],
    out_id:      u8[>..]&,
    out_name:    u8[>..]&,
    out_tex_val: u8[>..]&,
    out_tex_sig: u8[>..]&,
) -> bool {
    var buf: u8[>..] = [];
    buf.append(body);
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, _ = json::parse(buf, doc, decoded);
    guard root else { return false; }

    let id_s, ok_id = json::as_string(json::member(root, "id"));
    let name_s, ok_name = json::as_string(json::member(root, "name"));
    if !ok_id || !ok_name || id_s.len == 0 || name_s.len == 0 { return false; }
    out_id.append(id_s);
    out_name.append(name_s);

    let props = json::member(root, "properties");
    if props {
        var cur = props.first;
        while cur {
            let pname, ok_p = json::as_string(json::member(cur, "name"));
            if ok_p && pname == "textures" {
                let pval, ok_v = json::as_string(json::member(cur, "value"));
                if ok_v { out_tex_val.append(pval); }
                let psig, ok_s = json::as_string(json::member(cur, "signature"));
                if ok_s { out_tex_sig.append(psig); }
                break;
            }
            cur .= cur.next;
        }
    }
    return true;
}

// Perform live HTTPS verification against Mojang sessionserver /hasJoined.
fn verify_mojang_has_joined(
    username:    const u8[:],
    server_hash: const u8[:],
    out_id:      u8[>..]&,
    out_name:    u8[>..]&,
    out_tex_val: u8[>..]&,
    out_tex_sig: u8[>..]&,
) -> bool {
    var url: u8[>..] = [];
    mojang_has_joined_url(username, server_hash, url);
    var resp: u8[>..] = [];
    let status = net::http_get(url, "", 10000, resp);
    if status != 200 { return false; }
    return parse_mojang_has_joined_json(resp, out_id, out_name, out_tex_val, out_tex_sig);
}

// ==================== Bedrock Encryption & Handshake JWT ====================

// Derive 32-byte Bedrock AES-256-CTR key: SHA256(salt || shared_secret).
fn bedrock_derive_key(salt: const u8[:], shared_secret: const u8[:], out_key32: u8[>..]&) -> bool {
    if salt.len == 0 || shared_secret.len == 0 { return false; }
    var combined: u8[>..] = [];
    combined.append(salt);
    combined.append(shared_secret);
    sha256_raw(combined, out_key32);
    return true;
}

// Derive 16-byte Bedrock AES-256-CTR initial IV: key[:12] || 0x00, 0x00, 0x00, 0x02.
fn bedrock_make_iv(key32: const u8[:], out_iv16: u8[>..]&) -> bool {
    if key32.len != 32 { return false; }
    out_iv16.append(key32[..12]);
    out_iv16.push(0);
    out_iv16.push(0);
    out_iv16.push(0);
    out_iv16.push(2);
    return true;
}

// Build Bedrock ServerToClientHandshake (0x03) ES384 JWT matching gophertunnel conn.go:1555-1560.
fn build_bedrock_handshake_jwt(
    server_priv48: const u8[:],
    server_pub96:  const u8[:],
    salt16:        const u8[:],
    out_jwt:       u8[>..]&,
) -> bool {
    if server_priv48.len != 48 || server_pub96.len != 96 || salt16.len == 0 { return false; }
    var spki: u8[>..] = [];
    if !p384_pub_to_spki(server_pub96, spki) { return false; }
    var x5u: u8[>..] = [];
    base64_std_encode(spki, true, x5u);

    var salt_b64: u8[>..] = [];
    base64_std_encode(salt16, false, salt_b64); // gophertunnel uses base64.RawStdEncoding

    var hdr_json: u8[>..] = [];
    format(hdr_json, "{\"alg\":\"ES384\",\"x5u\":\"", x5u, "\"}");
    var pay_json: u8[>..] = [];
    format(pay_json, "{\"salt\":\"", salt_b64, "\"}");

    var signing_input: u8[>..] = [];
    base64url_encode(hdr_json, signing_input);
    signing_input.push('.');
    base64url_encode(pay_json, signing_input);

    var sig96: u8[>..] = [];
    if !p384_sign_es384(server_priv48, signing_input, sig96) { return false; }

    out_jwt.append(signing_input);
    out_jwt.push('.');
    base64url_encode(sig96, out_jwt);
    return true;
}

// ==================== Bedrock Login (0x01) Payload & JWT Parsers ====================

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

fn read_le32(buf: const u8[:], off: i64) -> i32, bool {
    if off < 0 || off + 4 > buf.len { return 0, false; }
    let b0: u32 = buf[off];
    let v:  u32 = b0
        | ((buf[off + 1] as u32) << 8)
        | ((buf[off + 2] as u32) << 16)
        | ((buf[off + 3] as u32) << 24);
    return v as! i32, true;
}

fn split_jwt_parts(jwt: const u8[:]) -> i64, i64, bool {
    var dot1: i64 = -1;
    var dot2: i64 = -1;
    for i in jwt.len {
        if jwt[i] == '.' {
            if dot1 < 0 { dot1 = i; }
            else { dot2 = i; break; }
        }
    }
    if dot1 <= 0 || dot2 <= dot1 + 1 { return -1, -1, false; }
    return dot1, dot2, true;
}

fn decode_jwt_part(part: const u8[:], out: u8[>..]&) -> bool {
    if part.len == 0 { return false; }
    return base64url_decode(part, out);
}

fn extract_json_string(raw_json: const u8[:], key: const u8[:], out: u8[>..]&) -> bool {
    var buf: u8[>..] = [];
    buf.append(raw_json);
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, _ = json::parse(buf, doc, decoded);
    if root {
        var kbuf: u8[>..] = [];
        kbuf.append(key);
        let s, ok = json::as_string(json::member(root, kbuf));
        if ok && s.len > 0 {
            out.append(s);
            return true;
        }
    }
    // Fallback substring scan for partial/nested JSON snippets (backwards compat).
    var needle: u8[>..] = [];
    format(needle, "\"", key, "\":\"");
    if raw_json.len < needle.len { return false; }
    var pos: i64 = -1;
    var i:   i64 = 0;
    while i + needle.len <= raw_json.len {
        if raw_json[i..i + needle.len] == needle {
            pos = i + needle.len;
            break;
        }
        i++;
    }
    if pos < 0 { return false; }
    var end = pos;
    while end < raw_json.len && raw_json[end] != '"' { end++; }
    if end <= pos { return false; }
    out.append(raw_json[pos..end]);
    return true;
}

// Parse Bedrock Xbox Live JWT (header.payload.signature) to extract displayName/xname and XUID/xid claims.
fn parse_bedrock_jwt_identity(jwt: const u8[:], out_display_name: u8[>..]&, out_xuid: u8[>..]&) -> bool {
    let dot1, dot2, ok = split_jwt_parts(jwt);
    if !ok { return false; }
    var payload_json: u8[>..] = [];
    if !decode_jwt_part(jwt[dot1 + 1..dot2], payload_json) { return false; }

    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, _ = json::parse(payload_json, doc, decoded);
    if root {
        // Modern 1.26.x OIDC claims (xname, xid)
        let xname, has_xname = json::as_string(json::member(root, "xname"));
        if has_xname && xname.len > 0 {
            out_display_name.append(xname);
            let xid, has_xid = json::as_string(json::member(root, "xid"));
            if has_xid { out_xuid.append(xid); }
            return true;
        }
        // Legacy extraData nested object
        let extra = json::member(root, "extraData");
        if extra {
            let dn, has_dn = json::as_string(json::member(extra, "displayName"));
            if has_dn && dn.len > 0 {
                out_display_name.append(dn);
                let x, has_x = json::as_string(json::member(extra, "XUID"));
                if has_x { out_xuid.append(x); }
                return true;
            }
        }
        // Flat top-level displayName / XUID
        let flat_dn, has_flat = json::as_string(json::member(root, "displayName"));
        if has_flat && flat_dn.len > 0 {
            out_display_name.append(flat_dn);
            let x, has_x = json::as_string(json::member(root, "XUID"));
            if has_x { out_xuid.append(x); }
            return true;
        }
    }
    let ok1 = extract_json_string(payload_json, "displayName", out_display_name);
    let _ = extract_json_string(payload_json, "XUID", out_xuid);
    return ok1;
}

fn parse_legacy_chain_array(chain_node: json::Node?, out_id: BedrockIdentityData&, merge_title_only: bool) -> bool {
    guard chain_node else { return false; }
    var found = false;
    var cur = chain_node.first;
    while cur {
        let jwt_s, ok_s = json::as_string(cur);
        if ok_s && jwt_s.len > 0 {
            let dot1, dot2, ok_jwt = split_jwt_parts(jwt_s);
            if ok_jwt {
                if !merge_title_only && out_id.client_pub_b64.len == 0 {
                    var hdr_buf: u8[>..] = [];
                    if decode_jwt_part(jwt_s[..dot1], hdr_buf) {
                        var hdoc: json::Node[>..] = [];
                        var hdec: u8[>..]         = [];
                        let hroot, _ = json::parse(hdr_buf, hdoc, hdec);
                        let x5u, ok_x = json::as_string(json::member(hroot, "x5u"));
                        if ok_x && x5u.len > 0 { copy_s192(out_id.client_pub_b64, x5u); }
                    }
                }
                var pay_buf: u8[>..] = [];
                if decode_jwt_part(jwt_s[dot1 + 1..dot2], pay_buf) {
                    var pdoc: json::Node[>..] = [];
                    var pdec: u8[>..]         = [];
                    let proot, _ = json::parse(pay_buf, pdoc, pdec);
                    if proot {
                        if !merge_title_only {
                            let ipk, ok_ipk = json::as_string(json::member(proot, "identityPublicKey"));
                            if ok_ipk && ipk.len > 0 { copy_s192(out_id.client_pub_b64, ipk); }
                        }
                        let extra = json::member(proot, "extraData");
                        if extra {
                            let tid, ok_tid = json::as_string(json::member(extra, "titleId"));
                            let xuid, ok_x = json::as_string(json::member(extra, "XUID"));
                            if merge_title_only {
                                if ok_tid && tid.len > 0 && (!ok_x || xuid == out_id.xuid) {
                                    copy_s24(out_id.title_id, tid);
                                }
                            } else {
                                let dn, ok_dn = json::as_string(json::member(extra, "displayName"));
                                let idu, ok_idu = json::as_string(json::member(extra, "identity"));
                                if ok_dn && dn.len > 0 {
                                    copy_s32(out_id.display_name, dn);
                                    found = true;
                                }
                                if ok_idu && idu.len > 0 { copy_s40(out_id.identity_uuid, idu); }
                                if ok_x && xuid.len > 0 { copy_s32(out_id.xuid, xuid); }
                                if ok_tid && tid.len > 0 { copy_s24(out_id.title_id, tid); }
                            }
                        }
                    }
                }
            }
        }
        cur .= cur.next;
    }
    return found;
}

fn parse_bedrock_client_data_jwt(raw_token: const u8[:], out_cd: BedrockClientData&, out_skin_rgba: u8[>..]&) -> bool {
    let dot1, dot2, ok = split_jwt_parts(raw_token);
    if !ok { return false; }
    var pay: u8[>..] = [];
    if !decode_jwt_part(raw_token[dot1 + 1..dot2], pay) { return false; }

    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, _ = json::parse(pay, doc, decoded);
    guard root else { return false; }

    let sid, ok_sid = json::as_string(json::member(root, "SkinId"));
    if ok_sid { copy_s128(out_cd.skin_id, sid); }
    let sw, ok_sw = json::as_i64(json::member(root, "SkinImageWidth"));
    if ok_sw { out_cd.skin_width = sw as i32; }
    let sh, ok_sh = json::as_i64(json::member(root, "SkinImageHeight"));
    if ok_sh { out_cd.skin_height = sh as i32; }
    let scol, ok_scol = json::as_string(json::member(root, "SkinColor"));
    if ok_scol { copy_s16(out_cd.skin_color, scol); }
    let arm, ok_arm = json::as_string(json::member(root, "ArmSize"));
    if ok_arm { copy_s16(out_cd.arm_size, arm); }

    let sdata, ok_sdata = json::as_string(json::member(root, "SkinData"));
    if ok_sdata && sdata.len > 0 && sdata.len <= 262144 {
        let _ = base64url_decode(sdata, out_skin_rgba);
    }

    let cid, ok_cid = json::as_string(json::member(root, "CapeId"));
    if ok_cid { copy_s64(out_cd.cape_id, cid); }
    let cw, ok_cw = json::as_i64(json::member(root, "CapeImageWidth"));
    if ok_cw { out_cd.cape_width = cw as i32; }
    let ch, ok_ch = json::as_i64(json::member(root, "CapeImageHeight"));
    if ok_ch { out_cd.cape_height = ch as i32; }

    let dos, ok_dos = json::as_i64(json::member(root, "DeviceOS"));
    if ok_dos { out_cd.device_os = dos as i32; }
    let did, ok_did = json::as_string(json::member(root, "DeviceId"));
    if ok_did { copy_s64(out_cd.device_id, did); }
    let dmod, ok_dmod = json::as_string(json::member(root, "DeviceModel"));
    if ok_dmod { copy_s64(out_cd.device_model, dmod); }
    let gv, ok_gv = json::as_string(json::member(root, "GameVersion"));
    if ok_gv { copy_s32(out_cd.game_version, gv); }
    let lang, ok_lang = json::as_string(json::member(root, "LanguageCode"));
    if ok_lang { copy_s16(out_cd.language_code, lang); }
    let srv, ok_srv = json::as_string(json::member(root, "ServerAddress"));
    if ok_srv { copy_s96(out_cd.server_address, srv); }
    let tpn, ok_tpn = json::as_string(json::member(root, "ThirdPartyName"));
    if ok_tpn { copy_s32(out_cd.third_party_name, tpn); }
    let ssid, ok_ssid = json::as_string(json::member(root, "SelfSignedId"));
    if ok_ssid { copy_s40(out_cd.self_signed_id, ssid); }
    let pfid, ok_pfid = json::as_string(json::member(root, "PlayFabId"));
    if ok_pfid { copy_s32(out_cd.playfab_id, pfid); }

    let crid, ok_crid = json::as_i64(json::member(root, "ClientRandomId"));
    if ok_crid { out_cd.client_random_id = crid; }
    let cim, ok_cim = json::as_i64(json::member(root, "CurrentInputMode"));
    if ok_cim { out_cd.current_input_mode = cim as i32; }
    let dim, ok_dim = json::as_i64(json::member(root, "DefaultInputMode"));
    if ok_dim { out_cd.default_input_mode = dim as i32; }
    let gs, ok_gs = json::as_i64(json::member(root, "GuiScale"));
    if ok_gs { out_cd.gui_scale = gs as i32; }

    let ps, ok_ps = json::as_bool(json::member(root, "PersonaSkin"));
    if ok_ps { out_cd.persona_skin = ps; }
    let pr, ok_pr = json::as_bool(json::member(root, "PremiumSkin"));
    if ok_pr { out_cd.premium_skin = pr; }
    let tr, ok_tr = json::as_bool(json::member(root, "TrustedSkin"));
    if ok_tr { out_cd.trusted_skin = tr; }
    return true;
}

// Parse full Bedrock 1.26.50 / Protocol 2193 Login ConnectionRequest bytes:
//   LE32(chain_json_len) + chain_json + LE32(raw_token_len) + raw_token (ClientData JWT).
// Supports both modern OIDC `Token` (xname/xid/cpk/leguuid) and legacy `Certificate`/`chain` extraData.
fn parse_bedrock_login_payload(
    conn_req:      const u8[:],
    out_id:        BedrockIdentityData&,
    out_cd:        BedrockClientData&,
    out_skin_rgba: u8[>..]&,
) -> bool {
    out_id = BedrockIdentityData {};
    out_cd = BedrockClientData {};

    let chain_len_i, ok1 = read_le32(conn_req, 0);
    if !ok1 || chain_len_i <= 0 { return false; }
    let chain_len = chain_len_i as i64;
    if 4 + chain_len > conn_req.len { return false; }
    let chain_bytes = conn_req[4..4 + chain_len];

    var chain_buf: u8[>..] = [];
    chain_buf.append(chain_bytes);
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, _ = json::parse(chain_buf, doc, decoded);
    guard root else { return false; }

    let atype, ok_at = json::as_i64(json::member(root, "AuthenticationType"));
    if ok_at {
        out_id.auth_type = atype as i32;
        if atype == 1 { return false; } // Guest authentication unsupported (gophertunnel request.go:277)
    }

    var got_identity = false;
    let tok_s, ok_tok = json::as_string(json::member(root, "Token"));
    if ok_tok && tok_s.len > 0 {
        let dot1, dot2, ok_jwt = split_jwt_parts(tok_s);
        if ok_jwt {
            var pay: u8[>..] = [];
            if decode_jwt_part(tok_s[dot1 + 1..dot2], pay) {
                var tdoc: json::Node[>..] = [];
                var tdec: u8[>..]         = [];
                let troot, _ = json::parse(pay, tdoc, tdec);
                if troot {
                    let xname, ok_xn = json::as_string(json::member(troot, "xname"));
                    let xid, ok_xi = json::as_string(json::member(troot, "xid"));
                    let cpk, ok_cpk = json::as_string(json::member(troot, "cpk"));
                    let leguuid, ok_lu = json::as_string(json::member(troot, "leguuid"));
                    let mid, ok_mid = json::as_string(json::member(troot, "mid"));
                    let tid, ok_tid = json::as_string(json::member(troot, "tid"));
                    if ok_xn && xname.len > 0 {
                        copy_s32(out_id.display_name, xname);
                        out_id.is_oidc = true;
                        got_identity = true;
                    }
                    if ok_xi && xid.len > 0 { copy_s32(out_id.xuid, xid); }
                    if ok_cpk && cpk.len > 0 { copy_s192(out_id.client_pub_b64, cpk); }
                    if ok_mid && mid.len > 0 { copy_s32(out_id.playfab_id, mid); }
                    if ok_tid && tid.len > 0 { copy_s16(out_id.playfab_title_id, tid); }
                    if ok_lu && leguuid.len > 0 {
                        copy_s40(out_id.identity_uuid, leguuid);
                    } else if ok_xi && xid.len > 0 {
                        var derived: u8[>..] = [];
                        bedrock_identity_from_xuid(xid, derived);
                        copy_s40(out_id.identity_uuid, derived);
                    }
                }
            }
        }
    }

    // Parse Certificate (stringified JSON {"chain":[...]}) or direct {"chain":[...]}.
    let cert_str, ok_cert_str = json::as_string(json::member(root, "Certificate"));
    if ok_cert_str && cert_str.len > 0 {
        var cbuf: u8[>..] = [];
        cbuf.append(cert_str);
        var cdoc: json::Node[>..] = [];
        var cdec: u8[>..]         = [];
        let croot, _ = json::parse(cbuf, cdoc, cdec);
        let chain_arr = json::member(croot, "chain");
        if parse_legacy_chain_array(chain_arr, out_id, got_identity) {
            got_identity = true;
        }
    } else {
        let cert_obj = json::member(root, "Certificate");
        let chain_arr = if cert_obj { json::member(cert_obj, "chain") } else { json::member(root, "chain") };
        if parse_legacy_chain_array(chain_arr, out_id, got_identity) {
            got_identity = true;
        }
    }

    // Fallback offline UUID if identity_uuid is still empty and display_name is known.
    if got_identity && out_id.identity_uuid.len == 0 {
        var off_uuid: u8[>..] = [];
        generate_offline_uuid(out_id.display_name, off_uuid);
        copy_s40(out_id.identity_uuid, off_uuid);
    }

    // Parse optional trailing LE32 RawToken (ClientData JWT).
    let raw_off = 4 + chain_len;
    if raw_off < conn_req.len {
        if raw_off + 4 > conn_req.len { return false; }
        let raw_len_i, ok2 = read_le32(conn_req, raw_off);
        if !ok2 || raw_len_i < 0 { return false; }
        let raw_len = raw_len_i as i64;
        if raw_off + 4 + raw_len > conn_req.len { return false; }
        if raw_len > 0 {
            let _ = parse_bedrock_client_data_jwt(conn_req[raw_off + 4..raw_off + 4 + raw_len], out_cd, out_skin_rgba);
        }
    }
    return got_identity;
}
