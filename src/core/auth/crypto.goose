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

// ==================== In-Memory Username Skin & Cape Fetch Cache ====================

const SKIN_FETCH_CACHE_MAX: i64 = 64;

struct SkinFetchEntry {
    source:      u8[..16]    = "",
    username:    u8[..16]    = "",
    tex_val:     u8[..1024]  = "",
    tex_sig:     u8[..1024]  = "",
    skin_rgba:   u8[..16384] = [],
    skin_width:  u32         = 0,
    skin_height: u32         = 0,
    is_slim:     bool        = false,
    cape_rgba:   u8[..8192]  = [],
    cape_width:  u32         = 0,
    cape_height: u32         = 0,
}

root struct SkinFetchCache {
    entries:    SkinFetchEntry[>..] = [],
    next_evict: i64                 = 0,
}

var g_skin_fetch_cache: SkinFetchCache = SkinFetchCache {};

fn ascii_eq_ignore_case(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        var ca = a[i];
        var cb = b[i];
        if ca >= 'A' && ca <= 'Z' { ca += 32; }
        if cb >= 'A' && cb <= 'Z' { cb += 32; }
        if ca != cb { return false; }
    }
    return true;
}

fn skin_fetch_cache_lookup(c: SkinFetchCache&, source: const u8[:], username: const u8[:]) -> i64 {
    for i in c.entries.len {
        if c.entries[i].source == source && ascii_eq_ignore_case(c.entries[i].username, username) {
            return i;
        }
    }
    return -1;
}

fn skin_fetch_cache_store(
    c:           SkinFetchCache&,
    source:      const u8[:],
    username:    const u8[:],
    tex_val:     const u8[:],
    tex_sig:     const u8[:],
    skin_rgba:   const u8[:],
    skin_width:  u32,
    skin_height: u32,
    is_slim:     bool,
    cape_rgba:   const u8[:],
    cape_width:  u32,
    cape_height: u32,
) {
    if source.len > 16 || username.len == 0 || username.len > 16 { return; }
    if tex_val.len > 1024 || tex_sig.len > 1024 || skin_rgba.len > 16384 || cape_rgba.len > 8192 {
        return;
    }
    var idx = skin_fetch_cache_lookup(c, source, username);
    if idx < 0 {
        if c.entries.len < SKIN_FETCH_CACHE_MAX {
            c.entries.push(SkinFetchEntry {});
            idx = c.entries.len - 1;
        } else {
            idx = c.next_evict;
            c.next_evict = (c.next_evict + 1) % SKIN_FETCH_CACHE_MAX;
        }
    }
    c.entries[idx].source.clear();
    for i in source.len { c.entries[idx].source.push(source[i]); }
    c.entries[idx].username.clear();
    for i in username.len { c.entries[idx].username.push(username[i]); }
    c.entries[idx].tex_val.clear();
    for i in tex_val.len { c.entries[idx].tex_val.push(tex_val[i]); }
    c.entries[idx].tex_sig.clear();
    for i in tex_sig.len { c.entries[idx].tex_sig.push(tex_sig[i]); }
    c.entries[idx].skin_rgba.clear();
    for i in skin_rgba.len { c.entries[idx].skin_rgba.push(skin_rgba[i]); }
    c.entries[idx].skin_width = skin_width;
    c.entries[idx].skin_height = skin_height;
    c.entries[idx].is_slim = is_slim;
    c.entries[idx].cape_rgba.clear();
    for i in cape_rgba.len { c.entries[idx].cape_rgba.push(cape_rgba[i]); }
    c.entries[idx].cape_width = cape_width;
    c.entries[idx].cape_height = cape_height;
}

fn is_valid_mc_username(username: const u8[:]) -> bool {
    if username.len == 0 || username.len > 16 { return false; }
    for i in username.len {
        let c = username[i];
        let ok_ch = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_';
        if !ok_ch { return false; }
    }
    return true;
}

// Fetch a player's signed Mojang textures property (for Java) and decoded RGBA skin + cape (for Bedrock) by username.
// Returns (skin_w, skin_h, is_slim, cape_w, cape_h, ok). Best-effort with short timeouts so offline/local joins never stall.
fn fetch_mojang_skin_and_cape_by_username(
    username:      const u8[:],
    out_tex_val:   u8[>..]&,
    out_tex_sig:   u8[>..]&,
    out_skin_rgba: u8[>..]&,
    out_cape_rgba: u8[>..]&,
) -> u32, u32, bool, u32, u32, bool {
    if !is_valid_mc_username(username) { return 0, 0, false, 0, 0, false; }

    // 1. Resolve username -> Mojang UUID
    var id_url: u8[>..] = [];
    format(id_url, "https://api.mojang.com/users/profiles/minecraft/", username);
    var id_resp: u8[>..] = [];
    if net::http_get(id_url, "", 5000, id_resp) != 200 || id_resp.len < 8 {
        return 0, 0, false, 0, 0, false;
    }
    var id_doc: json::Node[>..] = [];
    var id_dec: u8[>..]         = [];
    let id_root, _ = json::parse(id_resp, id_doc, id_dec);
    guard id_root else { return 0, 0, false, 0, 0, false; }
    let mojang_id, ok_mid = json::as_string(json::member(id_root, "id"));
    if !ok_mid || mojang_id.len < 32 { return 0, 0, false, 0, 0, false; }

    // 2. Fetch signed profile properties from sessionserver
    var prof_url: u8[>..] = [];
    format(prof_url, "https://sessionserver.mojang.com/session/minecraft/profile/", mojang_id, "?unsigned=false");
    var prof_resp: u8[>..] = [];
    if net::http_get(prof_url, "", 5000, prof_resp) != 200 || prof_resp.len < 16 {
        return 0, 0, false, 0, 0, false;
    }
    var tmp_id:   u8[>..] = [];
    var tmp_name: u8[>..] = [];
    if !parse_mojang_has_joined_json(prof_resp, tmp_id, tmp_name, out_tex_val, out_tex_sig) || out_tex_val.len == 0 {
        return 0, 0, false, 0, 0, false;
    }

    // 3. Base64-decode textures JSON to extract skin + cape PNG URLs and slim/wide model
    var tex_json: u8[>..] = [];
    if !base64url_decode(out_tex_val, tex_json) || tex_json.len < 8 {
        return 0, 0, false, 0, 0, true;
    }
    var tdoc: json::Node[>..] = [];
    var tdec: u8[>..]         = [];
    let troot, _ = json::parse(tex_json, tdoc, tdec);
    guard troot else { return 0, 0, false, 0, 0, true; }
    let textures_obj = json::member(troot, "textures");
    guard textures_obj else { return 0, 0, false, 0, 0, true; }

    var sw:      u32  = 0;
    var sh:      u32  = 0;
    var is_slim: bool = false;
    let skin_obj = json::member(textures_obj, "SKIN");
    if skin_obj {
        let skin_url, ok_surl = json::as_string(json::member(skin_obj, "url"));
        let meta_obj = json::member(skin_obj, "metadata");
        if meta_obj {
            let model_s, ok_m = json::as_string(json::member(meta_obj, "model"));
            if ok_m && model_s == "slim" { is_slim = true; }
        }
        if ok_surl && skin_url.len > 0 {
            var png_resp: u8[>..] = [];
            if net::http_get(skin_url, "", 5000, png_resp) == 200 && png_resp.len > 33 {
                let dims = net::png_decode_rgba(png_resp, out_skin_rgba);
                if dims > 0 {
                    sw = ((dims >> 32) & 0xFFFFFFFF) as u32;
                    sh = (dims & 0xFFFFFFFF) as u32;
                }
            }
        }
    }

    // 4. Download optional CAPE PNG and decode into RGBA
    var cw: u32 = 0;
    var ch: u32 = 0;
    let cape_obj = json::member(textures_obj, "CAPE");
    if cape_obj {
        let cape_url, ok_curl = json::as_string(json::member(cape_obj, "url"));
        if ok_curl && cape_url.len > 0 {
            var cape_png: u8[>..] = [];
            if net::http_get(cape_url, "", 5000, cape_png) == 200 && cape_png.len > 33 {
                let cdims = net::png_decode_rgba(cape_png, out_cape_rgba);
                if cdims > 0 {
                    cw = ((cdims >> 32) & 0xFFFFFFFF) as u32;
                    ch = (cdims & 0xFFFFFFFF) as u32;
                }
            }
        }
    }
    return sw, sh, is_slim, cw, ch, true;
}

fn fetch_mojang_skin_by_username(
    username:      const u8[:],
    out_tex_val:   u8[>..]&,
    out_tex_sig:   u8[>..]&,
    out_skin_rgba: u8[>..]&,
) -> u32, u32, bool, bool {
    var unused_cape: u8[>..] = [];
    let sw, sh, slim, _, _, ok = fetch_mojang_skin_and_cape_by_username(
        username, out_tex_val, out_tex_sig, out_skin_rgba, unused_cape,
    );
    return sw, sh, slim, ok;
}

// Fetch a player's skin and optional cape from Ely.by (http://skinsystem.ely.by/textures/<username>).
fn fetch_elyby_skin_and_cape_by_username(
    username:      const u8[:],
    out_tex_val:   u8[>..]&,
    out_tex_sig:   u8[>..]&,
    out_skin_rgba: u8[>..]&,
    out_cape_rgba: u8[>..]&,
) -> u32, u32, bool, u32, u32, bool {
    let _ = out_tex_sig;
    if !is_valid_mc_username(username) { return 0, 0, false, 0, 0, false; }
    var url: u8[>..] = [];
    format(url, "http://skinsystem.ely.by/textures/", username);
    var resp: u8[>..] = [];
    if net::http_get(url, "", 5000, resp) != 200 || resp.len < 8 {
        return 0, 0, false, 0, 0, false;
    }
    var doc: json::Node[>..] = [];
    var dec: u8[>..]         = [];
    let root, _ = json::parse(resp, doc, dec);
    guard root else { return 0, 0, false, 0, 0, false; }
    let skin_obj = json::member(root, "SKIN");
    guard skin_obj else { return 0, 0, false, 0, 0, false; }
    let skin_url, ok_surl = json::as_string(json::member(skin_obj, "url"));
    if !ok_surl || skin_url.len == 0 { return 0, 0, false, 0, 0, false; }
    var is_slim = false;
    let meta_obj = json::member(skin_obj, "metadata");
    if meta_obj {
        let model_s, ok_m = json::as_string(json::member(meta_obj, "model"));
        if ok_m && model_s == "slim" { is_slim = true; }
    }

    var cape_url_buf: u8[>..] = [];
    let cape_obj = json::member(root, "CAPE");
    if cape_obj {
        let curl, ok_curl = json::as_string(json::member(cape_obj, "url"));
        if ok_curl && curl.len > 0 { cape_url_buf.append(curl); }
    }

    // Build unsigned textures JSON matching Mojang/authlib-injector schema and base64-encode it.
    var payload: u8[>..] = [];
    if is_slim {
        format(payload, "{\"textures\":{\"SKIN\":{\"url\":\"", skin_url, "\",\"metadata\":{\"model\":\"slim\"}}");
    } else {
        format(payload, "{\"textures\":{\"SKIN\":{\"url\":\"", skin_url, "\"}}");
    }
    if cape_url_buf.len > 0 {
        format(payload, ",\"CAPE\":{\"url\":\"", cape_url_buf, "\"}");
    }
    payload.append("}}");
    base64_std_encode(payload, true, out_tex_val);

    var sw:       u32     = 0;
    var sh:       u32     = 0;
    var png_resp: u8[>..] = [];
    if net::http_get(skin_url, "", 5000, png_resp) == 200 && png_resp.len > 33 {
        let dims = net::png_decode_rgba(png_resp, out_skin_rgba);
        if dims > 0 {
            sw = ((dims >> 32) & 0xFFFFFFFF) as u32;
            sh = (dims & 0xFFFFFFFF) as u32;
        }
    }

    var cw: u32 = 0;
    var ch: u32 = 0;
    if cape_url_buf.len > 0 {
        var cape_png: u8[>..] = [];
        if net::http_get(cape_url_buf, "", 5000, cape_png) == 200 && cape_png.len > 33 {
            let cdims = net::png_decode_rgba(cape_png, out_cape_rgba);
            if cdims > 0 {
                cw = ((cdims >> 32) & 0xFFFFFFFF) as u32;
                ch = (cdims & 0xFFFFFFFF) as u32;
            }
        }
    }
    return sw, sh, is_slim, cw, ch, true;
}

fn fetch_elyby_skin_by_username(
    username:      const u8[:],
    out_tex_val:   u8[>..]&,
    out_tex_sig:   u8[>..]&,
    out_skin_rgba: u8[>..]&,
) -> u32, u32, bool, bool {
    var unused_cape: u8[>..] = [];
    let sw, sh, slim, _, _, ok = fetch_elyby_skin_and_cape_by_username(
        username, out_tex_val, out_tex_sig, out_skin_rgba, unused_cape,
    );
    return sw, sh, slim, ok;
}

// Fetch skin & cape according to cfg.java.skin_source ("auto" | "mojang" | "ely" | "none"/"off"),
// backed by the 64-entry in-memory SkinFetchCache to avoid repeated HTTP lookups on reconnect.
fn fetch_skin_and_cape_by_source(
    source:        const u8[:],
    username:      const u8[:],
    out_tex_val:   u8[>..]&,
    out_tex_sig:   u8[>..]&,
    out_skin_rgba: u8[>..]&,
    out_cape_rgba: u8[>..]&,
) -> u32, u32, bool, u32, u32, bool {
    if source == "none" || source == "off" {
        return 0, 0, false, 0, 0, false;
    }

    let cached_idx = skin_fetch_cache_lookup(g_skin_fetch_cache, source, username);
    if cached_idx >= 0 {
        out_tex_val.append(g_skin_fetch_cache.entries[cached_idx].tex_val);
        out_tex_sig.append(g_skin_fetch_cache.entries[cached_idx].tex_sig);
        out_skin_rgba.append(g_skin_fetch_cache.entries[cached_idx].skin_rgba);
        out_cape_rgba.append(g_skin_fetch_cache.entries[cached_idx].cape_rgba);
        return
            g_skin_fetch_cache.entries[cached_idx].skin_width,
            g_skin_fetch_cache.entries[cached_idx].skin_height,
            g_skin_fetch_cache.entries[cached_idx].is_slim,
            g_skin_fetch_cache.entries[cached_idx].cape_width,
            g_skin_fetch_cache.entries[cached_idx].cape_height,
            true;
    }

    var sw:   u32  = 0;
    var sh:   u32  = 0;
    var slim: bool = false;
    var cw:   u32  = 0;
    var ch:   u32  = 0;
    var ok:   bool = false;

    if source == "ely" || source == "elyby" || source == "ely.by" {
        sw, sh, slim, cw, ch, ok = fetch_elyby_skin_and_cape_by_username(
            username, out_tex_val, out_tex_sig, out_skin_rgba, out_cape_rgba,
        );
    } else if source == "mojang" {
        sw, sh, slim, cw, ch, ok = fetch_mojang_skin_and_cape_by_username(
            username, out_tex_val, out_tex_sig, out_skin_rgba, out_cape_rgba,
        );
    } else {
        // "auto" (default): try Mojang first, fall back to Ely.by.
        sw, sh, slim, cw, ch, ok = fetch_mojang_skin_and_cape_by_username(
            username, out_tex_val, out_tex_sig, out_skin_rgba, out_cape_rgba,
        );
        if !ok {
            out_tex_val.clear();
            out_tex_sig.clear();
            out_skin_rgba.clear();
            out_cape_rgba.clear();
            sw, sh, slim, cw, ch, ok = fetch_elyby_skin_and_cape_by_username(
                username, out_tex_val, out_tex_sig, out_skin_rgba, out_cape_rgba,
            );
        }
    }

    if ok {
        skin_fetch_cache_store(
            g_skin_fetch_cache, source, username,
            out_tex_val, out_tex_sig, out_skin_rgba, sw, sh, slim,
            out_cape_rgba, cw, ch,
        );
    }
    return sw, sh, slim, cw, ch, ok;
}

// Fetch skin according to cfg.java.skin_source ("auto" | "mojang" | "ely" | "none"/"off").
fn fetch_skin_by_source(
    source:        const u8[:],
    username:      const u8[:],
    out_tex_val:   u8[>..]&,
    out_tex_sig:   u8[>..]&,
    out_skin_rgba: u8[>..]&,
) -> u32, u32, bool, bool {
    var unused_cape: u8[>..] = [];
    let sw, sh, slim, _, _, ok = fetch_skin_and_cape_by_source(
        source, username, out_tex_val, out_tex_sig, out_skin_rgba, unused_cape,
    );
    return sw, sh, slim, ok;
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
