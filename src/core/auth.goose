// Online-mode authentication & crypto primitives for Java (Mojang) & Bedrock (Xbox Live JWT).
namespace auth;

import std;

extern fn mc_sha1_hex(data: const u8[:], out: u8[>..]&) = "lw_mc_sha1_hex";
extern fn aes128_cfb8_crypt(key: const u8[:], iv: const u8[:], data: const u8[:], encrypt: bool, out: u8[>..]&) -> bool = "lw_aes128_cfb8_crypt";
extern fn base64url_decode(src: const u8[:], out: u8[>..]&) -> bool = "lw_base64url_decode";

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

fn extract_json_string(json: const u8[:], key: const u8[:], out: u8[>..]&) -> bool {
    var needle: u8[>..] = [];
    format(needle, "\"", key, "\":\"");
    if json.len < needle.len { return false; }
    var pos: i64 = -1;
    var i:   i64 = 0;
    while i + needle.len <= json.len {
        if json[i..i + needle.len] == needle {
            pos = i + needle.len;
            break;
        }
        i++;
    }
    if pos < 0 { return false; }
    var end = pos;
    while end < json.len && json[end] != '"' { end++; }
    if end <= pos { return false; }
    out.append(json[pos..end]);
    return true;
}

// Parse Bedrock Xbox Live JWT (header.payload.signature) to extract displayName and XUID claims.
fn parse_bedrock_jwt_identity(jwt: const u8[:], out_display_name: u8[>..]&, out_xuid: u8[>..]&) -> bool {
    var dot1: i64 = -1;
    var dot2: i64 = -1;
    for i in jwt.len {
        if jwt[i] == '.' {
            if dot1 < 0 { dot1 = i; }
            else { dot2 = i; break; }
        }
    }
    if dot1 < 0 || dot2 <= dot1 + 1 { return false; }
    var payload_json: u8[>..] = [];
    if !base64url_decode(jwt[dot1 + 1..dot2], payload_json) { return false; }
    let ok1 = extract_json_string(payload_json, "displayName", out_display_name);
    let _ = extract_json_string(payload_json, "XUID", out_xuid);
    return ok1;
}
