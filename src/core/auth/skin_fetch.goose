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

fn extract_skin_cape_urls(root: json::Node?, out_skin: u8[>..]&, out_cape: u8[>..]&) -> bool {
    var slim = false;
    let so = json::member(root, "SKIN");
    if so {
        let su, osu = json::as_string(json::member(so, "url"));
        if osu && su.len > 0 { out_skin.append(su); }
        let mo = json::member(so, "metadata");
        if mo { let ms, om = json::as_string(json::member(mo, "model")); if om && ms == "slim" { slim = true; } }
    }
    let co = json::member(root, "CAPE");
    if co { let cu, ocu = json::as_string(json::member(co, "url")); if ocu && cu.len > 0 { out_cape.append(cu); } }
    return slim;
}

fn encode_ely_tex_val(skin_url: const u8[:], cape_url: const u8[:], slim: bool, out_tex_val: u8[>..]&) {
    var pl: u8[>..] = [];
    if slim { format(pl, "{\"textures\":{\"SKIN\":{\"url\":\"", skin_url, "\",\"metadata\":{\"model\":\"slim\"}}"); }
    else { format(pl, "{\"textures\":{\"SKIN\":{\"url\":\"", skin_url, "\"}}"); }
    if cape_url.len > 0 { format(pl, ",\"CAPE\":{\"url\":\"", cape_url, "\"}"); }
    pl.append("}}");
    base64_std_encode(pl, true, out_tex_val);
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
    if net::http_get(id_url, "", SKIN_HTTP_TIMEOUT_MS, id_resp) != HTTP_STATUS_OK || id_resp.len < MIN_JSON_OBJ_LEN {
        return 0, 0, false, 0, 0, false;
    }
    var id_doc: json::Node[>..] = [];
    var id_dec: u8[>..]         = [];
    let id_root, _ = json::parse(id_resp, id_doc, id_dec);
    guard id_root else { return 0, 0, false, 0, 0, false; }
    let mojang_id, ok_mid = json::as_string(json::member(id_root, "id"));
    if !ok_mid || mojang_id.len < MOJANG_UUID_HEX_LEN { return 0, 0, false, 0, 0, false; }

    // 2. Fetch signed profile properties from sessionserver
    var prof_url: u8[>..] = [];
    format(prof_url, "https://sessionserver.mojang.com/session/minecraft/profile/", mojang_id, "?unsigned=false");
    var prof_resp: u8[>..] = [];
    if net::http_get(prof_url, "", SKIN_HTTP_TIMEOUT_MS, prof_resp) != HTTP_STATUS_OK || prof_resp.len < MIN_PROFILE_JSON_LEN {
        return 0, 0, false, 0, 0, false;
    }
    var tmp_id:   u8[>..] = [];
    var tmp_name: u8[>..] = [];
    if !parse_mojang_has_joined_json(prof_resp, tmp_id, tmp_name, out_tex_val, out_tex_sig) || out_tex_val.len == 0 {
        return 0, 0, false, 0, 0, false;
    }

    // 3. Base64-decode textures JSON to extract skin + cape PNG URLs and slim/wide model
    var tex_json: u8[>..] = [];
    if !base64url_decode(out_tex_val, tex_json) || tex_json.len < MIN_JSON_OBJ_LEN {
        return 0, 0, false, 0, 0, true;
    }
    var tdoc: json::Node[>..] = [];
    var tdec: u8[>..]         = [];
    let troot, _ = json::parse(tex_json, tdoc, tdec);
    guard troot else { return 0, 0, false, 0, 0, true; }
    let textures_obj = json::member(troot, "textures");
    guard textures_obj else { return 0, 0, false, 0, 0, true; }

    var surl: u8[>..] = []; var curl: u8[>..] = [];
    let is_slim = extract_skin_cape_urls(textures_obj, surl, curl);
    var sw: u32 = 0; var sh: u32 = 0; var cw: u32 = 0; var ch: u32 = 0;
    if surl.len > 0 {
        var png_resp: u8[>..] = [];
        if net::http_get(surl, "", SKIN_HTTP_TIMEOUT_MS, png_resp) == HTTP_STATUS_OK { sw, sh = decode_png_dims(png_resp, out_skin_rgba); }
    }
    if curl.len > 0 {
        var cape_png: u8[>..] = [];
        if net::http_get(curl, "", SKIN_HTTP_TIMEOUT_MS, cape_png) == HTTP_STATUS_OK { cw, ch = decode_png_dims(cape_png, out_cape_rgba); }
    }
    return sw, sh, is_slim, cw, ch, true;
}

fn fetch_mojang_skin_by_username(username: const u8[:], out_tex_val: u8[>..]&, out_tex_sig: u8[>..]&, out_skin_rgba: u8[>..]&) -> u32, u32, bool, bool {
    var uc: u8[>..] = [];
    let sw, sh, slim, _, _, ok = fetch_mojang_skin_and_cape_by_username(username, out_tex_val, out_tex_sig, out_skin_rgba, uc);
    return sw, sh, slim, ok;
}

// Fetch a player's skin and optional cape from Ely.by (http://skinsystem.ely.by/textures/<username>).
fn fetch_elyby_skin_and_cape_by_username(
    username: const u8[:], out_tex_val: u8[>..]&, out_tex_sig: u8[>..]&, out_skin_rgba: u8[>..]&, out_cape_rgba: u8[>..]&,
) -> u32, u32, bool, u32, u32, bool {
    let _ = out_tex_sig;
    if !is_valid_mc_username(username) { return 0, 0, false, 0, 0, false; }
    var url:  u8[>..] = []; format(url, "http://skinsystem.ely.by/textures/", username);
    var resp: u8[>..] = [];
    if net::http_get(url, "", SKIN_HTTP_TIMEOUT_MS, resp) != HTTP_STATUS_OK || resp.len < MIN_JSON_OBJ_LEN { return 0, 0, false, 0, 0, false; }
    var doc: json::Node[>..] = []; var dec: u8[>..] = [];
    let root, _ = json::parse(resp, doc, dec);
    guard root else { return 0, 0, false, 0, 0, false; }
    var surl: u8[>..] = []; var curl: u8[>..] = [];
    let is_slim = extract_skin_cape_urls(root, surl, curl);
    if surl.len == 0 { return 0, 0, false, 0, 0, false; }
    encode_ely_tex_val(surl, curl, is_slim, out_tex_val);
    var sw:       u32     = 0; var sh: u32 = 0; var cw: u32 = 0; var ch: u32 = 0;
    var png_resp: u8[>..] = [];
    if net::http_get(surl, "", SKIN_HTTP_TIMEOUT_MS, png_resp) == HTTP_STATUS_OK { sw, sh = decode_png_dims(png_resp, out_skin_rgba); }
    if curl.len > 0 {
        var cape_png: u8[>..] = [];
        if net::http_get(curl, "", SKIN_HTTP_TIMEOUT_MS, cape_png) == HTTP_STATUS_OK { cw, ch = decode_png_dims(cape_png, out_cape_rgba); }
    }
    return sw, sh, is_slim, cw, ch, true;
}

fn fetch_elyby_skin_by_username(username: const u8[:], out_tex_val: u8[>..]&, out_tex_sig: u8[>..]&, out_skin_rgba: u8[>..]&) -> u32, u32, bool, bool {
    var uc: u8[>..] = [];
    let sw, sh, slim, _, _, ok = fetch_elyby_skin_and_cape_by_username(username, out_tex_val, out_tex_sig, out_skin_rgba, uc);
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
    var uc: u8[>..] = [];
    let sw, sh, slim, _, _, ok = fetch_skin_and_cape_by_source(source, username, out_tex_val, out_tex_sig, out_skin_rgba, uc);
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

fn async_start_ely(j: SkinAsyncJob&) -> bool {
    var url: u8[>..] = [];
    format(url, "http://skinsystem.ely.by/textures/", j.username);
    j.http_id = net::http_async_start("GET", url, "", "", SKIN_HTTP_TIMEOUT_MS);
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
    var url: u8[>..] = [];
    format(url, "https://api.mojang.com/users/profiles/minecraft/", username);
    j.http_id = net::http_async_start("GET", url, "", "", SKIN_HTTP_TIMEOUT_MS);
    j.stage = if j.http_id > 0 { SKIN_JOB_MOJANG_ID } else { SKIN_JOB_IDLE };
    return j.stage != SKIN_JOB_IDLE;
}

fn poll_skin_async_jobs() -> i32 {
    var done: i32 = 0;
    for i in g_skin_async_pool.jobs.len {
        let j .= g_skin_async_pool.jobs[i];
        if j.stage == SKIN_JOB_IDLE { continue; }
        var resp: u8[>..] = [];
        let st = net::http_async_poll(j.http_id, resp);
        if st == net::HTTP_ASYNC_PENDING { continue; }
        if j.stage == SKIN_JOB_MOJANG_ID {
            var ok_id = false;
            if st == HTTP_STATUS_OK && resp.len >= MIN_JSON_OBJ_LEN {
                var doc: json::Node[>..] = []; var dec: u8[>..] = [];
                let root, _ = json::parse(resp, doc, dec);
                if root {
                    let mid, okm = json::as_string(json::member(root, "id"));
                    if okm && mid.len >= MOJANG_UUID_HEX_LEN {
                        var purl: u8[>..] = [];
                        format(purl, "https://sessionserver.mojang.com/session/minecraft/profile/", mid, "?unsigned=false");
                        j.http_id = net::http_async_start("GET", purl, "", "", SKIN_HTTP_TIMEOUT_MS);
                        if j.http_id > 0 { j.stage = SKIN_JOB_MOJANG_PR; ok_id = true; }
                    }
                }
            }
            if !ok_id { if !j.try_ely || !async_start_ely(j) { j.stage = SKIN_JOB_IDLE; } }
        } else if j.stage == SKIN_JOB_MOJANG_PR {
            var ok_pr = false;
            if st == HTTP_STATUS_OK && resp.len >= MIN_PROFILE_JSON_LEN {
                var tid: u8[>..] = []; var tnm: u8[>..] = []; var tv: u8[>..] = []; var ts: u8[>..] = [];
                if parse_mojang_has_joined_json(resp, tid, tnm, tv, ts) && tv.len > 0 && tv.len <= MAX_TEX_PROP_LEN && ts.len <= MAX_TEX_PROP_LEN {
                    ok_pr = true;
                    for k in tv.len { j.tex_val.push(tv[k]); }
                    for k in ts.len { j.tex_sig.push(ts[k]); }
                    var tjson: u8[>..] = [];
                    if base64url_decode(tv, tjson) && tjson.len >= MIN_JSON_OBJ_LEN {
                        var td: json::Node[>..] = []; var tdc: u8[>..] = [];
                        let tr, _ = json::parse(tjson, td, tdc);
                        if tr {
                            let to = json::member(tr, "textures");
                            if to {
                                var su: u8[>..] = []; var cu: u8[>..] = [];
                                j.is_slim = extract_skin_cape_urls(to, su, cu);
                                if su.len <= 256 { for k in su.len { j.skin_url.push(su[k]); } }
                                if cu.len <= 256 { for k in cu.len { j.cape_url.push(cu[k]); } }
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
            if st == HTTP_STATUS_OK && resp.len >= MIN_JSON_OBJ_LEN {
                var ed: json::Node[>..] = []; var edc: u8[>..] = [];
                let er, _ = json::parse(resp, ed, edc);
                if er {
                    var su: u8[>..] = []; var cu: u8[>..] = [];
                    j.is_slim = extract_skin_cape_urls(er, su, cu);
                    if su.len > 0 && su.len <= 256 {
                        for k in su.len { j.skin_url.push(su[k]); }
                        if cu.len <= 256 { for k in cu.len { j.cape_url.push(cu[k]); } }
                        var tv: u8[>..] = []; encode_ely_tex_val(j.skin_url, j.cape_url, j.is_slim, tv);
                        if tv.len <= MAX_TEX_PROP_LEN { for k in tv.len { j.tex_val.push(tv[k]); } }
                        j.http_id = net::http_async_start("GET", j.skin_url, "", "", SKIN_HTTP_TIMEOUT_MS);
                        if j.http_id > 0 { j.stage = SKIN_JOB_SKIN_PNG; ok_ely = true; }
                    }
                }
            }
            if !ok_ely { j.stage = SKIN_JOB_IDLE; }
        } else if j.stage == SKIN_JOB_SKIN_PNG {
            if st == HTTP_STATUS_OK {
                var rgba: u8[>..] = [];
                let sw, sh = decode_png_dims(resp, rgba);
                if sw > 0 && sh > 0 && rgba.len <= MAX_SKIN_RGBA_LEN {
                    for k in rgba.len { j.skin_rgba.push(rgba[k]); }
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
                var crgba: u8[>..] = [];
                let cw, ch = decode_png_dims(resp, crgba);
                if cw > 0 && ch > 0 && crgba.len <= MAX_CAPE_RGBA_LEN {
                    for k in crgba.len { j.cape_rgba.push(crgba[k]); }
                    j.cape_width = cw; j.cape_height = ch;
                }
            }
            async_finish_job(j); done++;
        }
    }
    return done;
}
