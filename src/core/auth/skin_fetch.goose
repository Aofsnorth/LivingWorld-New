// In-memory username skin & cape fetch cache and Mojang / Ely.by HTTP fetchers.
namespace auth;

import std;
import json;
import core.net;
import core.auth.crypto;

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
