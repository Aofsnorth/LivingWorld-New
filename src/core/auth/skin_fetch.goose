// In-memory username skin & cape fetch cache and Mojang / Ely.by HTTP fetchers.
namespace auth;

import std;
import json;
import core.net;
import core.auth.crypto;

// ==================== In-Memory Username Skin & Cape Fetch Cache ====================
// Public invariants:
// - FIFO ring eviction capped at SKIN_FETCH_CACHE_MAX (64) entries; case-insensitive ASCII username lookup.
// - Usernames are validated to 1..16 `[A-Za-z0-9_]` characters; `"auto"` tries Mojang then clears outputs for Ely.by.
// - Entries exceeding inline buffer caps (tex 1024 B, skin RGBA 16384 B, cape RGBA 8192 B) are skipped.
// - All external HTTP fetches use SKIN_HTTP_TIMEOUT_MS (5000 ms) so offline/local joins never stall.

const SKIN_FETCH_CACHE_MAX: i64 = 64;
const MAX_SKIN_SOURCE_LEN:  i64 = 16;
const MAX_MC_USERNAME_LEN:  i64 = 16;
const MAX_TEX_PROP_LEN:     i64 = 1024;
const MAX_SKIN_RGBA_LEN:    i64 = 16384;
const MAX_CAPE_RGBA_LEN:    i64 = 8192;
const SKIN_HTTP_TIMEOUT_MS: i32 = 5000;
const MIN_PNG_HEADER_BYTES: i64 = 33;
const MOJANG_UUID_HEX_LEN:  i64 = 32;
const MIN_JSON_OBJ_LEN:     i64 = 8;
const MIN_PROFILE_JSON_LEN: i64 = 16;
const ASCII_CASE_DELTA:     u8  = 32;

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

// Hoisted non-aliasing module-level scratch buffers for transient HTTP/base64/PNG skin fetch work.
// Note: `json::Node[>..]` parse node arrays stay local for Goose §5.1 alias safety.
var g_sf_ely_pl:      u8[>..] = [];
var g_sf_url:         u8[>..] = [];
var g_sf_prof_url:    u8[>..] = [];
var g_sf_resp:        u8[>..] = [];
var g_sf_prof_resp:   u8[>..] = [];
var g_sf_dec:         u8[>..] = [];
var g_sf_tmp_id:      u8[>..] = [];
var g_sf_tmp_name:    u8[>..] = [];
var g_sf_tex_json:    u8[>..] = [];
var g_sf_tdec:        u8[>..] = [];
var g_sf_surl:        u8[>..] = [];
var g_sf_curl:        u8[>..] = [];
var g_sf_png_resp:    u8[>..] = [];
var g_sf_unused_cape: u8[>..] = [];
var g_sf_async_url:   u8[>..] = [];
var g_sf_async_purl:  u8[>..] = [];
var g_sf_async_resp:  u8[>..] = [];
var g_sf_async_dec:   u8[>..] = [];
var g_sf_async_tv:    u8[>..] = [];
var g_sf_async_ts:    u8[>..] = [];
var g_sf_async_tjson: u8[>..] = [];
var g_sf_async_tdc:   u8[>..] = [];
var g_sf_async_su:    u8[>..] = [];
var g_sf_async_cu:    u8[>..] = [];
var g_sf_async_rgba:  u8[>..] = [];

fn ascii_eq_ignore_case(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        var ca = a[i];
        var cb = b[i];
        if ca >= 'A' && ca <= 'Z' { ca += ASCII_CASE_DELTA; }
        if cb >= 'A' && cb <= 'Z' { cb += ASCII_CASE_DELTA; }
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
    c:         SkinFetchCache&, source: const u8[:], username: const u8[:],
    tex_val:   const u8[:], tex_sig: const u8[:],
    skin_rgba: const u8[:], skin_width: u32, skin_height: u32, is_slim: bool,
    cape_rgba: const u8[:], cape_width: u32, cape_height: u32,
) {
    if source.len > MAX_SKIN_SOURCE_LEN || username.len == 0 || username.len > MAX_MC_USERNAME_LEN { return; }
    if tex_val.len > MAX_TEX_PROP_LEN || tex_sig.len > MAX_TEX_PROP_LEN || skin_rgba.len > MAX_SKIN_RGBA_LEN || cape_rgba.len > MAX_CAPE_RGBA_LEN { return; }
    var idx = skin_fetch_cache_lookup(c, source, username);
    if idx < 0 {
        if c.entries.len < SKIN_FETCH_CACHE_MAX { c.entries.push(SkinFetchEntry {}); idx = c.entries.len - 1; }
        else { idx = c.next_evict; c.next_evict = (c.next_evict + 1) % SKIN_FETCH_CACHE_MAX; }
    }
    let e .= c.entries[idx];
    e.source.clear(); for i in source.len { e.source.push(source[i]); }
    e.username.clear(); for i in username.len { e.username.push(username[i]); }
    e.tex_val.clear(); for i in tex_val.len { e.tex_val.push(tex_val[i]); }
    e.tex_sig.clear(); for i in tex_sig.len { e.tex_sig.push(tex_sig[i]); }
    e.skin_rgba.clear(); for i in skin_rgba.len { e.skin_rgba.push(skin_rgba[i]); }
    e.skin_width = skin_width; e.skin_height = skin_height; e.is_slim = is_slim;
    e.cape_rgba.clear(); for i in cape_rgba.len { e.cape_rgba.push(cape_rgba[i]); }
    e.cape_width = cape_width; e.cape_height = cape_height;
}

fn is_valid_mc_username(username: const u8[:]) -> bool {
    if username.len == 0 || username.len > MAX_MC_USERNAME_LEN { return false; }
    for i in username.len {
        let c = username[i];
        let ok_ch = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_';
        if !ok_ch { return false; }
    }
    return true;
}

fn decode_png_dims(png: const u8[:], out_rgba: u8[>..]&) -> u32, u32 {
    if png.len <= MIN_PNG_HEADER_BYTES { return 0, 0; }
    let dims = net::png_decode_rgba(png, out_rgba);
    if dims <= 0 { return 0, 0; }
    return ((dims >> 32) & 0xFFFFFFFF) as u32, (dims & 0xFFFFFFFF) as u32;
}

fn is_valid_mojang_uuid_hex(s: const u8[:]) -> bool {
    if s.len != MOJANG_UUID_HEX_LEN { return false; }
    for i in s.len {
        let c = s[i];
        let ok_hex = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
        if !ok_hex { return false; }
    }
    return true;
}

fn starts_with_bytes(s: const u8[:], prefix: const u8[:]) -> bool {
    if s.len < prefix.len { return false; }
    return s[..prefix.len] == prefix;
}

fn is_allowed_skin_url(url: const u8[:]) -> bool {
    if url.len == 0 || url.len > 256 { return false; }
    let ok_host = starts_with_bytes(url, "https://textures.minecraft.net/")
        || starts_with_bytes(url, "https://skinsystem.ely.by/")
        || starts_with_bytes(url, "https://ely.by/");
    if !ok_host { return false; }
    for i in url.len {
        let c = url[i];
        if c <= 0x20 || c >= 0x7F || c == '"' || c == '\\' || c == '@' || c == '#' {
            return false;
        }
        if c == '.' && i + 1 < url.len && url[i + 1] == '.' {
            return false;
        }
    }
    return true;
}

// Validates skin/cape texture URLs and upgrades Mojang/Ely.by http:// texture
// links (Mojang sessionserver returns http://textures.minecraft.net/...) to https://.
fn normalize_allowed_skin_url(url: const u8[:], out: u8[>..]&) -> bool {
    if url.len == 0 || url.len > 256 { return false; }
    let start_len = out.len;
    if starts_with_bytes(url, "http://textures.minecraft.net/")
        || starts_with_bytes(url, "http://skinsystem.ely.by/")
        || starts_with_bytes(url, "http://ely.by/") {
        if url.len + 1 > 256 { return false; }
        out.append("https://");
        out.append(url[7..]);
    } else {
        out.append(url);
    }
    if !is_allowed_skin_url(out[start_len..]) {
        out.resize(start_len);
        return false;
    }
    return true;
}

fn append_json_escaped(src: const u8[:], out: u8[>..]&) {
    let hex = "0123456789abcdef";
    for i in src.len {
        let c = src[i];
        if c == '"' { out.append("\\\""); }
        else if c == '\\' { out.append("\\\\"); }
        else if c == '\n' { out.append("\\n"); }
        else if c == '\r' { out.append("\\r"); }
        else if c == '\t' { out.append("\\t"); }
        else if c < 0x20 {
            out.append("\\u00");
            out.push(hex[(c >> 4) & 0x0F]);
            out.push(hex[c & 0x0F]);
        } else {
            out.push(c);
        }
    }
}

fn extract_skin_cape_urls(root: json::Node?, out_skin: u8[>..]&, out_cape: u8[>..]&) -> bool {
    var slim = false;
    let so = json::member(root, "SKIN");
    if so {
        let su, osu = json::as_string(json::member(so, "url"));
        if osu { let _ = normalize_allowed_skin_url(su, out_skin); }
        let mo = json::member(so, "metadata");
        if mo { let ms, om = json::as_string(json::member(mo, "model")); if om && ms == "slim" { slim = true; } }
    }
    let co = json::member(root, "CAPE");
    if co {
        let cu, ocu = json::as_string(json::member(co, "url"));
        if ocu { let _ = normalize_allowed_skin_url(cu, out_cape); }
    }
    return slim;
}

fn encode_ely_tex_val(skin_url: const u8[:], cape_url: const u8[:], slim: bool, out_tex_val: u8[>..]&) {
    g_sf_ely_pl.clear();
    g_sf_ely_pl.append("{\"textures\":{\"SKIN\":{\"url\":\"");
    append_json_escaped(skin_url, g_sf_ely_pl);
    if slim {
        g_sf_ely_pl.append("\",\"metadata\":{\"model\":\"slim\"}}");
    } else {
        g_sf_ely_pl.append("\"}}");
    }
    if cape_url.len > 0 {
        g_sf_ely_pl.append(",\"CAPE\":{\"url\":\"");
        append_json_escaped(cape_url, g_sf_ely_pl);
        g_sf_ely_pl.append("\"}");
    }
    g_sf_ely_pl.append("}}");
    base64_std_encode(g_sf_ely_pl, true, out_tex_val);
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
    g_sf_url.clear();
    format(g_sf_url, "https://api.mojang.com/users/profiles/minecraft/", username);
    g_sf_resp.clear();
    if net::http_get(g_sf_url, "", SKIN_HTTP_TIMEOUT_MS, g_sf_resp) != HTTP_STATUS_OK || g_sf_resp.len < MIN_JSON_OBJ_LEN {
        return 0, 0, false, 0, 0, false;
    }
    var id_doc: json::Node[>..] = [];
    g_sf_dec.clear();
    g_sf_prof_url.clear();
    let id_root, _ = json::parse(g_sf_resp, id_doc, g_sf_dec);
    guard id_root else { return 0, 0, false, 0, 0, false; }
    let mojang_id, ok_mid = json::as_string(json::member(id_root, "id"));
    if !ok_mid || !is_valid_mojang_uuid_hex(mojang_id) { return 0, 0, false, 0, 0, false; }

    // 2. Fetch signed profile properties from sessionserver
    format(g_sf_prof_url, "https://sessionserver.mojang.com/session/minecraft/profile/", mojang_id, "?unsigned=false");
    g_sf_prof_resp.clear();
    if net::http_get(g_sf_prof_url, "", SKIN_HTTP_TIMEOUT_MS, g_sf_prof_resp) != HTTP_STATUS_OK || g_sf_prof_resp.len < MIN_PROFILE_JSON_LEN {
        return 0, 0, false, 0, 0, false;
    }
    g_sf_tmp_id.clear();
    g_sf_tmp_name.clear();
    if !parse_mojang_has_joined_json(g_sf_prof_resp, g_sf_tmp_id, g_sf_tmp_name, out_tex_val, out_tex_sig) || out_tex_val.len == 0 {
        return 0, 0, false, 0, 0, false;
    }

    // 3. Base64-decode textures JSON to extract skin + cape PNG URLs and slim/wide model
    g_sf_tex_json.clear();
    if !base64url_decode(out_tex_val, g_sf_tex_json) || g_sf_tex_json.len < MIN_JSON_OBJ_LEN {
        return 0, 0, false, 0, 0, true;
    }
    var tdoc: json::Node[>..] = [];
    g_sf_tdec.clear();
    let troot, _ = json::parse(g_sf_tex_json, tdoc, g_sf_tdec);
    guard troot else { return 0, 0, false, 0, 0, true; }
    let textures_obj = json::member(troot, "textures");
    guard textures_obj else { return 0, 0, false, 0, 0, true; }

    g_sf_surl.clear(); g_sf_curl.clear();
    let is_slim = extract_skin_cape_urls(textures_obj, g_sf_surl, g_sf_curl);
    var sw: u32 = 0; var sh: u32 = 0; var cw: u32 = 0; var ch: u32 = 0;
    if g_sf_surl.len > 0 {
        g_sf_png_resp.clear();
        if net::http_get(g_sf_surl, "", SKIN_HTTP_TIMEOUT_MS, g_sf_png_resp) == HTTP_STATUS_OK { sw, sh = decode_png_dims(g_sf_png_resp, out_skin_rgba); }
    }
    if g_sf_curl.len > 0 {
        g_sf_png_resp.clear();
        if net::http_get(g_sf_curl, "", SKIN_HTTP_TIMEOUT_MS, g_sf_png_resp) == HTTP_STATUS_OK { cw, ch = decode_png_dims(g_sf_png_resp, out_cape_rgba); }
    }
    return sw, sh, is_slim, cw, ch, true;
}

fn fetch_mojang_skin_by_username(username: const u8[:], out_tex_val: u8[>..]&, out_tex_sig: u8[>..]&, out_skin_rgba: u8[>..]&) -> u32, u32, bool, bool {
    g_sf_unused_cape.clear();
    let sw, sh, slim, _, _, ok = fetch_mojang_skin_and_cape_by_username(username, out_tex_val, out_tex_sig, out_skin_rgba, g_sf_unused_cape);
    return sw, sh, slim, ok;
}

// Fetch a player's skin and optional cape from Ely.by (https://skinsystem.ely.by/textures/<username>).
fn fetch_elyby_skin_and_cape_by_username(
    username: const u8[:], out_tex_val: u8[>..]&, out_tex_sig: u8[>..]&, out_skin_rgba: u8[>..]&, out_cape_rgba: u8[>..]&,
) -> u32, u32, bool, u32, u32, bool {
    let _ = out_tex_sig;
    if !is_valid_mc_username(username) { return 0, 0, false, 0, 0, false; }
    g_sf_url.clear(); format(g_sf_url, "https://skinsystem.ely.by/textures/", username);
    g_sf_resp.clear();
    if net::http_get(g_sf_url, "", SKIN_HTTP_TIMEOUT_MS, g_sf_resp) != HTTP_STATUS_OK || g_sf_resp.len < MIN_JSON_OBJ_LEN { return 0, 0, false, 0, 0, false; }
    var doc: json::Node[>..] = [];
    g_sf_dec.clear();
    let root, _ = json::parse(g_sf_resp, doc, g_sf_dec);
    guard root else { return 0, 0, false, 0, 0, false; }
    g_sf_surl.clear(); g_sf_curl.clear();
    let is_slim = extract_skin_cape_urls(root, g_sf_surl, g_sf_curl);
    if g_sf_surl.len == 0 { return 0, 0, false, 0, 0, false; }
    encode_ely_tex_val(g_sf_surl, g_sf_curl, is_slim, out_tex_val);
    var sw: u32 = 0; var sh: u32 = 0; var cw: u32 = 0; var ch: u32 = 0;
    g_sf_png_resp.clear();
    if net::http_get(g_sf_surl, "", SKIN_HTTP_TIMEOUT_MS, g_sf_png_resp) == HTTP_STATUS_OK { sw, sh = decode_png_dims(g_sf_png_resp, out_skin_rgba); }
    if g_sf_curl.len > 0 {
        g_sf_png_resp.clear();
        if net::http_get(g_sf_curl, "", SKIN_HTTP_TIMEOUT_MS, g_sf_png_resp) == HTTP_STATUS_OK { cw, ch = decode_png_dims(g_sf_png_resp, out_cape_rgba); }
    }
    return sw, sh, is_slim, cw, ch, true;
}

fn fetch_elyby_skin_by_username(username: const u8[:], out_tex_val: u8[>..]&, out_tex_sig: u8[>..]&, out_skin_rgba: u8[>..]&) -> u32, u32, bool, bool {
    g_sf_unused_cape.clear();
    let sw, sh, slim, _, _, ok = fetch_elyby_skin_and_cape_by_username(username, out_tex_val, out_tex_sig, out_skin_rgba, g_sf_unused_cape);
    return sw, sh, slim, ok;
}

// Non-blocking cache lookup for skin & cape without performing any network I/O.
fn lookup_cached_skin_and_cape(
    source:      const u8[:], username: const u8[:],
    out_tex_val: u8[>..]&, out_tex_sig: u8[>..]&, out_skin_rgba: u8[>..]&, out_cape_rgba: u8[>..]&,
) -> u32, u32, bool, u32, u32, bool {
    if source == "none" || source == "off" { return 0, 0, false, 0, 0, false; }
    let idx = skin_fetch_cache_lookup(g_skin_fetch_cache, source, username);
    if idx < 0 { return 0, 0, false, 0, 0, false; }
    let e .= g_skin_fetch_cache.entries[idx];
    out_tex_val.append(e.tex_val); out_tex_sig.append(e.tex_sig);
    out_skin_rgba.append(e.skin_rgba); out_cape_rgba.append(e.cape_rgba);
    return e.skin_width, e.skin_height, e.is_slim, e.cape_width, e.cape_height, true;
}

// Fetch skin & cape according to cfg.java.skin_source ("auto" | "mojang" | "ely" | "none"/"off").
fn fetch_skin_and_cape_by_source(
    source:      const u8[:], username: const u8[:],
    out_tex_val: u8[>..]&, out_tex_sig: u8[>..]&, out_skin_rgba: u8[>..]&, out_cape_rgba: u8[>..]&,
) -> u32, u32, bool, u32, u32, bool {
    if source == "none" || source == "off" { return 0, 0, false, 0, 0, false; }
    let csw, csh, cslim, ccw, cch, cok = lookup_cached_skin_and_cape(source, username, out_tex_val, out_tex_sig, out_skin_rgba, out_cape_rgba);
    if cok { return csw, csh, cslim, ccw, cch, true; }
    var sw: u32 = 0; var sh: u32 = 0; var slim: bool = false; var cw: u32 = 0; var ch: u32 = 0; var ok: bool = false;
    if source == "ely" || source == "elyby" || source == "ely.by" {
        sw, sh, slim, cw, ch, ok = fetch_elyby_skin_and_cape_by_username(username, out_tex_val, out_tex_sig, out_skin_rgba, out_cape_rgba);
    } else if source == "mojang" {
        sw, sh, slim, cw, ch, ok = fetch_mojang_skin_and_cape_by_username(username, out_tex_val, out_tex_sig, out_skin_rgba, out_cape_rgba);
    } else {
        sw, sh, slim, cw, ch, ok = fetch_mojang_skin_and_cape_by_username(username, out_tex_val, out_tex_sig, out_skin_rgba, out_cape_rgba);
        if !ok {
            out_tex_val.clear(); out_tex_sig.clear(); out_skin_rgba.clear(); out_cape_rgba.clear();
            sw, sh, slim, cw, ch, ok = fetch_elyby_skin_and_cape_by_username(username, out_tex_val, out_tex_sig, out_skin_rgba, out_cape_rgba);
        }
    }
    if ok { skin_fetch_cache_store(g_skin_fetch_cache, source, username, out_tex_val, out_tex_sig, out_skin_rgba, sw, sh, slim, out_cape_rgba, cw, ch); }
    return sw, sh, slim, cw, ch, ok;
}

fn fetch_skin_by_source(source: const u8[:], username: const u8[:], out_tex_val: u8[>..]&, out_tex_sig: u8[>..]&, out_skin_rgba: u8[>..]&) -> u32, u32, bool, bool {
    g_sf_unused_cape.clear();
    let sw, sh, slim, _, _, ok = fetch_skin_and_cape_by_source(source, username, out_tex_val, out_tex_sig, out_skin_rgba, g_sf_unused_cape);
    return sw, sh, slim, ok;
}

// ==================== Non-Blocking Async Skin Prefetch Pool ====================
const SKIN_ASYNC_MAX_JOBS: i64 = 8;
const SKIN_JOB_IDLE:       i32 = 0;
const SKIN_JOB_MOJANG_ID:  i32 = 1;
const SKIN_JOB_MOJANG_PR:  i32 = 2;
const SKIN_JOB_ELY_JSON:   i32 = 3;
const SKIN_JOB_SKIN_PNG:   i32 = 4;
const SKIN_JOB_CAPE_PNG:   i32 = 5;

struct SkinAsyncJob {
    stage:       i32         = 0,
    http_id:     i64         = 0,
    try_ely:     bool        = false,
    source:      u8[..16]    = "",
    username:    u8[..16]    = "",
    tex_val:     u8[..1024]  = "",
    tex_sig:     u8[..1024]  = "",
    skin_url:    u8[..256]   = "",
    cape_url:    u8[..256]   = "",
    skin_rgba:   u8[..16384] = [],
    skin_width:  u32         = 0,
    skin_height: u32         = 0,
    is_slim:     bool        = false,
    cape_rgba:   u8[..8192]  = [],
    cape_width:  u32         = 0,
    cape_height: u32         = 0,
}

root struct SkinAsyncPool { jobs: SkinAsyncJob[>..] = [] }
var g_skin_async_pool: SkinAsyncPool = SkinAsyncPool {};

fn clear_async_job_buffers(j: SkinAsyncJob&) {
    j.tex_val.clear();
    j.tex_sig.clear();
    j.skin_url.clear();
    j.cape_url.clear();
    j.skin_rgba.clear();
    j.cape_rgba.clear();
    j.skin_width = 0;
    j.skin_height = 0;
    j.is_slim = false;
    j.cape_width = 0;
    j.cape_height = 0;
}

fn async_start_ely(j: SkinAsyncJob&) -> bool {
    clear_async_job_buffers(j);
    g_sf_async_url.clear();
    format(g_sf_async_url, "https://skinsystem.ely.by/textures/", j.username);
    j.http_id = net::http_async_start("GET", g_sf_async_url, "", "", SKIN_HTTP_TIMEOUT_MS);
    j.try_ely = false;
    j.stage = if j.http_id > 0 { SKIN_JOB_ELY_JSON } else { SKIN_JOB_IDLE };
    return j.stage != SKIN_JOB_IDLE;
}

fn async_finish_job(j: SkinAsyncJob&) {
    skin_fetch_cache_store(
        g_skin_fetch_cache, j.source, j.username, j.tex_val, j.tex_sig,
        j.skin_rgba, j.skin_width, j.skin_height, j.is_slim, j.cape_rgba, j.cape_width, j.cape_height,
    );
    j.stage = SKIN_JOB_IDLE;
    j.http_id = 0;
}

fn prefetch_skin_async_start(source: const u8[:], username: const u8[:]) -> bool {
    if source == "none" || source == "off" || source.len > MAX_SKIN_SOURCE_LEN || !is_valid_mc_username(username) { return false; }
    if skin_fetch_cache_lookup(g_skin_fetch_cache, source, username) >= 0 { return false; }
    var slot: i64 = -1;
    for i in g_skin_async_pool.jobs.len {
        let cur .= g_skin_async_pool.jobs[i];
        if cur.stage != SKIN_JOB_IDLE && cur.source == source && ascii_eq_ignore_case(cur.username, username) { return true; }
        if cur.stage == SKIN_JOB_IDLE && slot < 0 { slot = i; }
    }
    if slot < 0 {
        if g_skin_async_pool.jobs.len >= SKIN_ASYNC_MAX_JOBS { return false; }
        g_skin_async_pool.jobs.push(SkinAsyncJob {});
        slot = g_skin_async_pool.jobs.len - 1;
    } else {
        g_skin_async_pool.jobs[slot] = SkinAsyncJob {};
    }
    let j .= g_skin_async_pool.jobs[slot];
    for i in source.len { j.source.push(source[i]); }
    for i in username.len { j.username.push(username[i]); }
    if source == "ely" || source == "elyby" || source == "ely.by" { return async_start_ely(j); }
    j.try_ely = source != "mojang";
    g_sf_async_url.clear();
    format(g_sf_async_url, "https://api.mojang.com/users/profiles/minecraft/", username);
    j.http_id = net::http_async_start("GET", g_sf_async_url, "", "", SKIN_HTTP_TIMEOUT_MS);
    j.stage = if j.http_id > 0 { SKIN_JOB_MOJANG_ID } else { SKIN_JOB_IDLE };
    return j.stage != SKIN_JOB_IDLE;
}

fn poll_skin_async_jobs() -> i32 {
    var done: i32 = 0;
    for i in g_skin_async_pool.jobs.len {
        let j .= g_skin_async_pool.jobs[i];
        if j.stage == SKIN_JOB_IDLE { continue; }
        g_sf_async_resp.clear();
        let st = net::http_async_poll(j.http_id, g_sf_async_resp);
        if st == net::HTTP_ASYNC_PENDING { continue; }
        if j.stage == SKIN_JOB_MOJANG_ID {
            var ok_id = false;
            if st == HTTP_STATUS_OK && g_sf_async_resp.len >= MIN_JSON_OBJ_LEN {
                var doc: json::Node[>..] = [];
                g_sf_async_dec.clear();
                g_sf_async_purl.clear();
                let root, _ = json::parse(g_sf_async_resp, doc, g_sf_async_dec);
                if root {
                    let mid, okm = json::as_string(json::member(root, "id"));
                    if okm && is_valid_mojang_uuid_hex(mid) {
                        format(g_sf_async_purl, "https://sessionserver.mojang.com/session/minecraft/profile/", mid, "?unsigned=false");
                        j.http_id = net::http_async_start("GET", g_sf_async_purl, "", "", SKIN_HTTP_TIMEOUT_MS);
                        if j.http_id > 0 { j.stage = SKIN_JOB_MOJANG_PR; ok_id = true; }
                    }
                }
            }
            if !ok_id { if !j.try_ely || !async_start_ely(j) { j.stage = SKIN_JOB_IDLE; } }
        } else if j.stage == SKIN_JOB_MOJANG_PR {
            var ok_pr = false;
            if st == HTTP_STATUS_OK && g_sf_async_resp.len >= MIN_PROFILE_JSON_LEN {
                g_sf_tmp_id.clear(); g_sf_tmp_name.clear(); g_sf_async_tv.clear(); g_sf_async_ts.clear();
                if parse_mojang_has_joined_json(g_sf_async_resp, g_sf_tmp_id, g_sf_tmp_name, g_sf_async_tv, g_sf_async_ts)
                    && g_sf_async_tv.len > 0 && g_sf_async_tv.len <= MAX_TEX_PROP_LEN && g_sf_async_ts.len <= MAX_TEX_PROP_LEN {
                    ok_pr = true;
                    clear_async_job_buffers(j);
                    for k in g_sf_async_tv.len { j.tex_val.push(g_sf_async_tv[k]); }
                    for k in g_sf_async_ts.len { j.tex_sig.push(g_sf_async_ts[k]); }
                    g_sf_async_tjson.clear();
                    if base64url_decode(g_sf_async_tv, g_sf_async_tjson) && g_sf_async_tjson.len >= MIN_JSON_OBJ_LEN {
                        var td: json::Node[>..] = [];
                        g_sf_async_tdc.clear();
                        let tr, _ = json::parse(g_sf_async_tjson, td, g_sf_async_tdc);
                        if tr {
                            let to = json::member(tr, "textures");
                            if to {
                                g_sf_async_su.clear(); g_sf_async_cu.clear();
                                j.is_slim = extract_skin_cape_urls(to, g_sf_async_su, g_sf_async_cu);
                                j.skin_url.clear();
                                j.cape_url.clear();
                                if g_sf_async_su.len <= 256 { for k in g_sf_async_su.len { j.skin_url.push(g_sf_async_su[k]); } }
                                if g_sf_async_cu.len <= 256 { for k in g_sf_async_cu.len { j.cape_url.push(g_sf_async_cu[k]); } }
                            }
                        }
                    }
                    if j.skin_url.len > 0 {
                        j.http_id = net::http_async_start("GET", j.skin_url, "", "", SKIN_HTTP_TIMEOUT_MS);
                        if j.http_id > 0 { j.stage = SKIN_JOB_SKIN_PNG; } else { async_finish_job(j); done++; }
                    } else { async_finish_job(j); done++; }
                }
            }
            if !ok_pr { if !j.try_ely || !async_start_ely(j) { j.stage = SKIN_JOB_IDLE; } }
        } else if j.stage == SKIN_JOB_ELY_JSON {
            var ok_ely = false;
            if st == HTTP_STATUS_OK && g_sf_async_resp.len >= MIN_JSON_OBJ_LEN {
                var ed: json::Node[>..] = [];
                g_sf_async_dec.clear();
                let er, _ = json::parse(g_sf_async_resp, ed, g_sf_async_dec);
                if er {
                    clear_async_job_buffers(j);
                    g_sf_async_su.clear(); g_sf_async_cu.clear();
                    j.is_slim = extract_skin_cape_urls(er, g_sf_async_su, g_sf_async_cu);
                    if g_sf_async_su.len > 0 && g_sf_async_su.len <= 256 {
                        for k in g_sf_async_su.len { j.skin_url.push(g_sf_async_su[k]); }
                        if g_sf_async_cu.len <= 256 { for k in g_sf_async_cu.len { j.cape_url.push(g_sf_async_cu[k]); } }
                        g_sf_async_tv.clear(); encode_ely_tex_val(j.skin_url, j.cape_url, j.is_slim, g_sf_async_tv);
                        if g_sf_async_tv.len <= MAX_TEX_PROP_LEN { for k in g_sf_async_tv.len { j.tex_val.push(g_sf_async_tv[k]); } }
                        j.http_id = net::http_async_start("GET", j.skin_url, "", "", SKIN_HTTP_TIMEOUT_MS);
                        if j.http_id > 0 { j.stage = SKIN_JOB_SKIN_PNG; ok_ely = true; }
                    }
                }
            }
            if !ok_ely { j.stage = SKIN_JOB_IDLE; }
        } else if j.stage == SKIN_JOB_SKIN_PNG {
            if st == HTTP_STATUS_OK {
                g_sf_async_rgba.clear();
                let sw, sh = decode_png_dims(g_sf_async_resp, g_sf_async_rgba);
                if sw > 0 && sh > 0 && g_sf_async_rgba.len <= MAX_SKIN_RGBA_LEN {
                    j.skin_rgba.clear();
                    for k in g_sf_async_rgba.len { j.skin_rgba.push(g_sf_async_rgba[k]); }
                    j.skin_width = sw; j.skin_height = sh;
                }
            }
            if j.cape_url.len > 0 {
                j.http_id = net::http_async_start("GET", j.cape_url, "", "", SKIN_HTTP_TIMEOUT_MS);
                if j.http_id > 0 { j.stage = SKIN_JOB_CAPE_PNG; continue; }
            }
            async_finish_job(j); done++;
        } else if j.stage == SKIN_JOB_CAPE_PNG {
            if st == HTTP_STATUS_OK {
                g_sf_async_rgba.clear();
                let cw, ch = decode_png_dims(g_sf_async_resp, g_sf_async_rgba);
                if cw > 0 && ch > 0 && g_sf_async_rgba.len <= MAX_CAPE_RGBA_LEN {
                    j.cape_rgba.clear();
                    for k in g_sf_async_rgba.len { j.cape_rgba.push(g_sf_async_rgba[k]); }
                    j.cape_width = cw; j.cape_height = ch;
                }
            }
            async_finish_job(j); done++;
        }
    }
    return done;
}
