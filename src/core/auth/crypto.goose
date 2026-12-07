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
const AES128_KEY_LEN:         i64 = 16;
const AES128_IV_LEN:          i64 = 16;
const MC_SERVER_HASH_MAX_HEX: i64 = 40;
const MC_SERVER_HASH_MAX_LEN: i64 = 41;
const BEDROCK_AES256_KEY_LEN: i64 = 32;
const BEDROCK_IV_PREFIX_LEN:  i64 = 12;
const BEDROCK_IV_COUNTER_LO:  u8  = 2;
const P384_PRIV_KEY_LEN:      i64 = 48;
const P384_PUB_KEY_LEN:       i64 = 96;
const AUCR_P384_SPKI_DER_LEN: i64 = 120;
const P384_SIG_LEN:           i64 = 96;

// Reusable scratch buffers (single-threaded core auth primitives; never returned/escaped).
// Invariant: every buffer is empty (`len == 0`) on entry and cleared on every exit path AFTER
// all `const u8[:]` input parameters finish their last use (satisfies Goose §5.1 interprocedurally).
var g_crypto_hash_in:   u8[>..] = [];
var g_crypto_md5_out:   u8[>..] = [];
var g_crypto_uuid_raw:  u8[>..] = [];
var g_crypto_json_buf:  u8[>..] = [];
var g_crypto_json_dec:  u8[>..] = [];
var g_crypto_http_url:  u8[>..] = [];
var g_crypto_http_resp: u8[>..] = [];
var g_crypto_jwt_spki:  u8[>..] = [];
var g_crypto_jwt_x5u:   u8[>..] = [];
var g_crypto_jwt_salt:  u8[>..] = [];
var g_crypto_jwt_hdr:   u8[>..] = [];
var g_crypto_jwt_pay:   u8[>..] = [];
var g_crypto_jwt_sign:  u8[>..] = [];
var g_crypto_jwt_sig:   u8[>..] = [];

fn crypto_wipe_and_clear(buf: u8[>..]&) {
    for i in buf.len { buf[i] = 0; }
    buf.clear();
}

fn crypto_is_all_zero(buf: const u8[:]) -> bool {
    var acc: u8 = 0;
    for i in buf.len { acc = acc | buf[i]; }
    return acc == 0;
}

fn is_ascii_hex(b: u8) -> bool {
    return (b >= '0' && b <= '9')
        || (b >= 'a' && b <= 'f')
        || (b >= 'A' && b <= 'F');
}

fn is_valid_mc_server_hash(server_hash: const u8[:]) -> bool {
    if server_hash.len == 0 { return false; }
    let has_sign = server_hash[0] == '-';
    var start: i64 = 0;
    if has_sign {
        // Negative Minecraft two's-complement SHA-1 hex: '-' + 1..40 hex digits, never "-0" or "-0...".
        if server_hash.len < 2 || server_hash.len > MC_SERVER_HASH_MAX_LEN || server_hash[1] == '0' {
            return false;
        }
        start = 1;
    } else if server_hash.len > MC_SERVER_HASH_MAX_HEX {
        return false;
    }
    var i = start;
    while i < server_hash.len {
        if !is_ascii_hex(server_hash[i]) {
            return false;
        }
        i += 1;
    }
    return true;
}

fn aucr_is_json_arr(n: json::Node?) -> bool {
    guard n else { return false; }
    return match n.val {
        Arr => true,
        _ => false,
    };
}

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
    format(g_crypto_hash_in, "OfflinePlayer:", username);
    md5(g_crypto_hash_in, g_crypto_md5_out);
    g_crypto_hash_in.clear();
    if g_crypto_md5_out.len == UUID_BYTE_LEN {
        g_crypto_md5_out[6] = (g_crypto_md5_out[6] & UUID_V3_VERSION_MASK) | UUID_V3_VERSION_BITS;
        g_crypto_md5_out[8] = (g_crypto_md5_out[8] & UUID_RFC4122_VAR_MASK) | UUID_RFC4122_VAR_BITS;
        out.append(g_crypto_md5_out);
    }
    g_crypto_md5_out.clear();
}

// Compute exact Minecraft offline-mode dashed UUID string matching Go GenerateOfflineUUID(username).String().
fn generate_offline_uuid(username: const u8[:], out: u8[>..]&) {
    generate_offline_uuid_bytes(username, g_crypto_uuid_raw);
    let _ = format_uuid_dashed(g_crypto_uuid_raw, out);
    g_crypto_uuid_raw.clear();
}

// Compute Bedrock 1.26.x OIDC identity UUID derived from XUID: MD5("pocket-auth-1-xuid:" + xuid) v3.
fn bedrock_identity_from_xuid(xuid: const u8[:], out: u8[>..]&) {
    format(g_crypto_hash_in, "pocket-auth-1-xuid:", xuid);
    md5(g_crypto_hash_in, g_crypto_md5_out);
    g_crypto_hash_in.clear();
    if g_crypto_md5_out.len == UUID_BYTE_LEN {
        g_crypto_md5_out[6] = (g_crypto_md5_out[6] & UUID_V3_VERSION_MASK) | UUID_V3_VERSION_BITS;
        g_crypto_md5_out[8] = (g_crypto_md5_out[8] & UUID_RFC4122_VAR_MASK) | UUID_RFC4122_VAR_BITS;
        let _ = format_uuid_dashed(g_crypto_md5_out, out);
    }
    g_crypto_md5_out.clear();
}

// ==================== Java Mojang Online-Mode Helpers ====================

// Compute Mojang sessionserver serverId hash from (server_id + shared_secret + pub_key_der).
fn mc_server_hash(server_id: const u8[:], shared_secret: const u8[:], pub_key_der: const u8[:], out: u8[>..]&) {
    if shared_secret.len == 0
        || pub_key_der.len == 0
        || crypto_is_all_zero(shared_secret)
        || crypto_is_all_zero(pub_key_der)
    {
        return;
    }
    g_crypto_hash_in.append(server_id);
    g_crypto_hash_in.append(shared_secret);
    g_crypto_hash_in.append(pub_key_der);
    mc_sha1_hex(g_crypto_hash_in, out);
    crypto_wipe_and_clear(g_crypto_hash_in);
}

fn is_url_unreserved(b: u8) -> bool {
    return (b >= 'A' && b <= 'Z')
        || (b >= 'a' && b <= 'z')
        || (b >= '0' && b <= '9')
        || b == '-' || b == '_' || b == '.' || b == '~';
}

fn append_url_query_escaped(src: const u8[:], out: u8[>..]&) {
    let hex = "0123456789ABCDEF";
    for i in src.len {
        let b = src[i];
        if is_url_unreserved(b) {
            out.push(b);
        } else {
            out.push('%');
            out.push(hex[(b >> 4) & 0x0F]);
            out.push(hex[b & 0x0F]);
        }
    }
}

fn mojang_has_joined_url(username: const u8[:], server_hash: const u8[:], out: u8[>..]&) {
    out.append("https://sessionserver.mojang.com/session/minecraft/hasJoined?username=");
    append_url_query_escaped(username, out);
    out.append("&serverId=");
    append_url_query_escaped(server_hash, out);
}

fn aes128_cfb8_encrypt(key: const u8[:], iv: const u8[:], plain: const u8[:], out: u8[>..]&) -> bool {
    if key.len != AES128_KEY_LEN || iv.len != AES128_IV_LEN { return false; }
    return aes128_cfb8_crypt(key, iv, plain, true, out);
}

fn aes128_cfb8_decrypt(key: const u8[:], iv: const u8[:], cipher: const u8[:], out: u8[>..]&) -> bool {
    if key.len != AES128_KEY_LEN || iv.len != AES128_IV_LEN { return false; }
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
    if body.len == 0 { return false; }
    g_crypto_json_buf.append(body);
    // Keep doc local: Goose §5.1 forbids clearing global buf/dec if a global Node[] may hold slices into them.
    var doc: json::Node[>..] = [];
    let root, _ = json::parse(g_crypto_json_buf, doc, g_crypto_json_dec);
    var ok = false;
    if root {
        let id_s, ok_id = json::as_string(json::member(root, "id"));
        let name_s, ok_name = json::as_string(json::member(root, "name"));
        if ok_id && ok_name && id_s.len > 0 && name_s.len > 0 {
            out_id.append(id_s);
            out_name.append(name_s);

            let props = json::member(root, "properties");
            if props && aucr_is_json_arr(props) {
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
            ok = true;
        }
    }
    g_crypto_json_buf.clear();
    g_crypto_json_dec.clear();
    return ok;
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
    if username.len == 0 || !is_valid_mc_server_hash(server_hash) { return false; }
    mojang_has_joined_url(username, server_hash, g_crypto_http_url);
    let status = net::http_get(g_crypto_http_url, "", MOJANG_HTTP_TIMEOUT_MS, g_crypto_http_resp);
    crypto_wipe_and_clear(g_crypto_http_url);
    if status != HTTP_STATUS_OK {
        crypto_wipe_and_clear(g_crypto_http_resp);
        return false;
    }
    let ok = parse_mojang_has_joined_json(g_crypto_http_resp, out_id, out_name, out_tex_val, out_tex_sig);
    crypto_wipe_and_clear(g_crypto_http_resp);
    return ok;
}

// ==================== Bedrock Encryption & Handshake JWT ====================

// Derive 32-byte Bedrock AES-256-CTR key: SHA256(salt || shared_secret).
fn bedrock_derive_key(salt: const u8[:], shared_secret: const u8[:], out_key32: u8[>..]&) -> bool {
    if salt.len == 0 || shared_secret.len == 0 || crypto_is_all_zero(shared_secret) { return false; }
    let start_len = out_key32.len;
    g_crypto_hash_in.append(salt);
    g_crypto_hash_in.append(shared_secret);
    sha256_raw(g_crypto_hash_in, out_key32);
    crypto_wipe_and_clear(g_crypto_hash_in);
    return out_key32.len == start_len + BEDROCK_AES256_KEY_LEN;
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
    if server_priv48.len != P384_PRIV_KEY_LEN
        || server_pub96.len != P384_PUB_KEY_LEN
        || salt16.len == 0
        || crypto_is_all_zero(server_priv48)
        || crypto_is_all_zero(server_pub96)
    {
        return false;
    }
    if !p384_pub_to_spki(server_pub96, g_crypto_jwt_spki) || g_crypto_jwt_spki.len != AUCR_P384_SPKI_DER_LEN {
        crypto_wipe_and_clear(g_crypto_jwt_spki);
        return false;
    }
    base64_std_encode(g_crypto_jwt_spki, true, g_crypto_jwt_x5u);
    base64_std_encode(salt16, false, g_crypto_jwt_salt); // gophertunnel uses base64.RawStdEncoding

    format(g_crypto_jwt_hdr, "{\"alg\":\"ES384\",\"x5u\":\"", g_crypto_jwt_x5u, "\"}");
    format(g_crypto_jwt_pay, "{\"salt\":\"", g_crypto_jwt_salt, "\"}");

    base64url_encode(g_crypto_jwt_hdr, g_crypto_jwt_sign);
    g_crypto_jwt_sign.push('.');
    base64url_encode(g_crypto_jwt_pay, g_crypto_jwt_sign);

    let signed = p384_sign_es384(server_priv48, g_crypto_jwt_sign, g_crypto_jwt_sig);
    let ok = signed
        && g_crypto_jwt_sig.len == P384_SIG_LEN
        && p384_verify_es384(server_pub96, g_crypto_jwt_sign, g_crypto_jwt_sig);
    if ok {
        out_jwt.append(g_crypto_jwt_sign);
        out_jwt.push('.');
        base64url_encode(g_crypto_jwt_sig, out_jwt);
    }
    crypto_wipe_and_clear(g_crypto_jwt_spki);
    crypto_wipe_and_clear(g_crypto_jwt_x5u);
    crypto_wipe_and_clear(g_crypto_jwt_salt);
    crypto_wipe_and_clear(g_crypto_jwt_hdr);
    crypto_wipe_and_clear(g_crypto_jwt_pay);
    crypto_wipe_and_clear(g_crypto_jwt_sign);
    crypto_wipe_and_clear(g_crypto_jwt_sig);
    return ok;
}
