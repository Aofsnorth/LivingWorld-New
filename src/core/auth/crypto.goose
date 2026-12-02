// Online-mode authentication & crypto primitives for Java (Mojang) & Bedrock (Xbox Live / OIDC JWT).
namespace auth;

import std;
import json;
import core.net;

extern fn md5(data: const u8[:], out: u8[>..]&) = "lw_md5";
extern fn mc_sha1_hex(data: const u8[:], out: u8[>..]&) = "lw_mc_sha1_hex";
extern fn sha1_hex(data: const u8[:], out: u8[>..]&) = "lw_sha1_hex";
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

// ==================== Crypto & Protocol Constants ====================
// Public invariants:
// - Core-layer primitives (no `src/protocol/*` imports); output slices (`out*`) are appended to, not cleared.
// - UUID v3 bytes are always 16 bytes with RFC 4122 version=3 (0x30) and variant=10xx (0x80).
// - Bedrock AES-256-CTR uses a 32-byte SHA-256 key and 16-byte IV: key[:12] || 0x00,0x00,0x00,0x02.
// - P-384 handshake JWTs require 48-byte private keys, 96-byte uncompressed public keys, and non-empty salt.

const UUID_BYTE_LEN:          i64 = 16;
const UUID_V3_VERSION_MASK:   u8  = 0x0F;
const UUID_V3_VERSION_BITS:   u8  = 0x30;
const UUID_RFC4122_VAR_MASK:  u8  = 0x3F;
const UUID_RFC4122_VAR_BITS:  u8  = 0x80;
const MOJANG_HTTP_TIMEOUT_MS: i32 = 10000;
const HTTP_STATUS_OK:         i32 = 200;
const BEDROCK_AES256_KEY_LEN: i64 = 32;
const BEDROCK_IV_PREFIX_LEN:  i64 = 12;
const BEDROCK_IV_COUNTER_LO:  u8  = 2;
const P384_PRIV_KEY_LEN:      i64 = 48;
const P384_PUB_KEY_LEN:       i64 = 96;

// ==================== UUID Generation (RFC 4122 v3 MD5) ====================

fn push_hex_byte(out: u8[>..]&, b: u8) {
    let hex = "0123456789abcdef";
    out.push(hex[(b >> 4) & 0x0F]);
    out.push(hex[b & 0x0F]);
}

fn format_uuid_dashed(bytes16: const u8[:], out: u8[>..]&) -> bool {
    if bytes16.len != UUID_BYTE_LEN { return false; }
    for i in UUID_BYTE_LEN {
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
    if hash.len == UUID_BYTE_LEN {
        hash[6] = (hash[6] & UUID_V3_VERSION_MASK) | UUID_V3_VERSION_BITS;
        hash[8] = (hash[8] & UUID_RFC4122_VAR_MASK) | UUID_RFC4122_VAR_BITS;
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
    if hash.len == UUID_BYTE_LEN {
        hash[6] = (hash[6] & UUID_V3_VERSION_MASK) | UUID_V3_VERSION_BITS;
        hash[8] = (hash[8] & UUID_RFC4122_VAR_MASK) | UUID_RFC4122_VAR_BITS;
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
    let status = net::http_get(url, "", MOJANG_HTTP_TIMEOUT_MS, resp);
    if status != HTTP_STATUS_OK { return false; }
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
    if key32.len != BEDROCK_AES256_KEY_LEN { return false; }
    out_iv16.append(key32[..BEDROCK_IV_PREFIX_LEN]);
    out_iv16.push(0);
    out_iv16.push(0);
    out_iv16.push(0);
    out_iv16.push(BEDROCK_IV_COUNTER_LO);
    return true;
}

// Build Bedrock ServerToClientHandshake (0x03) ES384 JWT matching gophertunnel conn.go:1555-1560.
fn build_bedrock_handshake_jwt(
    server_priv48: const u8[:],
    server_pub96:  const u8[:],
    salt16:        const u8[:],
    out_jwt:       u8[>..]&,
) -> bool {
    if server_priv48.len != P384_PRIV_KEY_LEN || server_pub96.len != P384_PUB_KEY_LEN || salt16.len == 0 { return false; }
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
