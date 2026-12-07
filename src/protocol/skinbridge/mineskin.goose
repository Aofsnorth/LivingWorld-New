// SkinBridge HTTP PNG response builder and MineSkin v1/v2 multipart upload integration.
namespace skinbridge;

import std;
import json;
import core.net;
import protocol.skinbridge.cache;
import protocol.skinbridge.rgba;

// Module-level reusable non-aliasing scratch buffers for MineSkin JSON parsing,
// skin PNG encoding, multipart framing, and HTTP requests/responses.
var g_ms_json_buf:     u8[>..] = [];
var g_ms_json_decoded: u8[>..] = [];
var g_ms_norm64:       u8[>..] = [];
var g_ms_png:          u8[>..] = [];
var g_ms_key_in:       u8[>..] = [];
var g_ms_sha:          u8[>..] = [];
var g_ms_mp_body:      u8[>..] = [];
var g_ms_req_body:     u8[>..] = [];
var g_ms_hdrs:         u8[>..] = [];
var g_ms_resp:         u8[>..] = [];

const MINESKIN_URL_MAX:       i64 = 2048;
const MINESKIN_ASCII_CTL_END: u8  = 32;
const MINESKIN_ASCII_DEL:     u8  = 127;

// Builds an HTTP/1.1 200 OK response serving a PNG skin texture from the local texture server.
fn build_http_png_response(png_bytes: const u8[:], out: u8[>..]&) {
    out.clear();
    format(out,
        "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: ",
        png_bytes.len,
        "\r\nCache-Control: public, max-age=86400\r\nConnection: close\r\n\r\n",
    );
    out.append(png_bytes);
}

// Parse MineSkin JSON response: v1 (`data.texture.{value,signature}`) or v2 (`skin.texture.data.{value,signature}`).
fn parse_mineskin_texture_json(raw_json: const u8[:], out_val: u8[>..]&, out_sig: u8[>..]&) -> bool {
    out_val.clear();
    out_sig.clear();
    if raw_json.len == 0 { return false; }
    g_ms_json_buf.clear();
    g_ms_json_buf.append(raw_json);
    var doc: json::Node[>..] = [];
    g_ms_json_decoded.clear();
    let root, _ = json::parse(g_ms_json_buf, doc, g_ms_json_decoded);
    if !root { return false; }

    var tex_obj = json::member(json::member(root, "data"), "texture");
    if !tex_obj {
        tex_obj .= json::member(json::member(json::member(root, "skin"), "texture"), "data");
    }
    if !tex_obj { return false; }

    let val_s, ok_v = json::as_string(json::member(tex_obj, "value"));
    if !ok_v || val_s.len == 0 { return false; }
    out_val.append(val_s);

    let sig_s, ok_s = json::as_string(json::member(tex_obj, "signature"));
    if !ok_s || sig_s.len == 0 {
        out_val.clear();
        return false;
    }
    out_sig.append(sig_s);
    return true;
}

// Build RFC 7578 multipart/form-data body for POST https://api.mineskin.org/generate/upload
// (file=skin.png, variant=slim|classic, visibility=0).
fn build_mineskin_multipart(png_bytes: const u8[:], slim: bool, out_body: u8[>..]&) {
    out_body.clear();
    let variant: const u8[:] = if slim { "slim" } else { "classic" };
    format(out_body,
        "--", MINESKIN_BOUNDARY, "\r\n",
        "Content-Disposition: form-data; name=\"file\"; filename=\"skin.png\"\r\n",
        "Content-Type: image/png\r\n\r\n",
    );
    out_body.append(png_bytes);
    format(out_body,
        "\r\n--", MINESKIN_BOUNDARY, "\r\n",
        "Content-Disposition: form-data; name=\"variant\"\r\n\r\n",
        variant, "\r\n",
        "--", MINESKIN_BOUNDARY, "\r\n",
        "Content-Disposition: form-data; name=\"visibility\"\r\n\r\n",
        "0\r\n",
        "--", MINESKIN_BOUNDARY, "--\r\n",
    );
}

fn mineskin_is_valid_api_key(api_key: const u8[:]) -> bool {
    for i in api_key.len {
        let c = api_key[i];
        if c == '\r' || c == '\n' || c < MINESKIN_ASCII_CTL_END || c == MINESKIN_ASCII_DEL {
            return false;
        }
    }
    return true;
}

fn mineskin_ascii_lower(b: u8) -> u8 {
    if b >= 'A' && b <= 'Z' { return b + 32; }
    return b;
}

fn mineskin_eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if mineskin_ascii_lower(a[i]) != mineskin_ascii_lower(b[i]) { return false; }
    }
    return true;
}

fn mineskin_ends_with_ci(text: const u8[:], suffix: const u8[:]) -> bool {
    if text.len < suffix.len { return false; }
    return mineskin_eq_ci(text[text.len - suffix.len..], suffix);
}

fn mineskin_is_hex(c: u8) -> bool {
    return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

fn mineskin_is_valid_port(port: const u8[:]) -> bool {
    if port.len == 0 || port.len > 5 { return false; }
    var v: i32 = 0;
    for i in port.len {
        let c = port[i];
        if c < '0' || c > '9' { return false; }
        v = v * 10 + ((c as i32) - '0');
    }
    return v >= 1 && v <= 65535;
}

// Returns 1 for a canonical public IPv4 literal, -1 for private/loopback/link-local/reserved IPv4,
// or 0 if `host` is not a canonical 4-octet decimal IPv4 literal.
fn mineskin_check_ipv4(host: const u8[:]) -> i32 {
    var o0:     i32 = 0;
    var o1:     i32 = 0;
    var o2:     i32 = 0;
    var part:   i32 = 0;
    var val:    i32 = 0;
    var digits: i32 = 0;
    var first_zero = false;
    for i in host.len {
        let c = host[i];
        if c == '.' {
            if digits == 0 || part >= 3 { return 0; }
            if part == 0 { o0 = val; } else if part == 1 { o1 = val; } else { o2 = val; }
            part++;
            val = 0;
            digits = 0;
            first_zero = false;
        } else if c >= '0' && c <= '9' {
            if digits == 0 && c == '0' { first_zero = true; }
            if digits > 0 && first_zero { return 0; }
            if digits >= 3 { return 0; }
            val = val * 10 + ((c as i32) - '0');
            if val > 255 { return 0; }
            digits++;
        } else {
            return 0;
        }
    }
    if part != 3 || digits == 0 { return 0; }
    if o0 == 0 || o0 == 10 || o0 == 127 || o0 >= 224 { return -1; }
    if o0 == 100 && o1 >= 64 && o1 <= 127 { return -1; }
    if o0 == 169 && o1 == 254 { return -1; }
    if o0 == 172 && o1 >= 16 && o1 <= 31 { return -1; }
    if o0 == 192 && o1 == 168 { return -1; }
    if o0 == 192 && o1 == 0 && o2 == 0 { return -1; }
    if o0 == 198 && (o1 == 18 || o1 == 19) { return -1; }
    return 1;
}

fn mineskin_is_numeric_label(label: const u8[:]) -> bool {
    if label.len == 0 { return false; }
    if label.len >= 3 && label[0] == '0' && (label[1] == 'x' || label[1] == 'X') {
        for i in 2..label.len {
            if !mineskin_is_hex(label[i]) { return false; }
        }
        return true;
    }
    for i in label.len {
        if label[i] < '0' || label[i] > '9' { return false; }
    }
    return true;
}

fn mineskin_is_public_ipv6(inner: const u8[:]) -> bool {
    if inner.len < 2 { return false; }
    var colons: i32 = 0;
    var run:    i32 = 0;
    for i in inner.len {
        let c = inner[i];
        if c == ':' {
            colons++;
            run++;
            if run >= 3 { return false; }
        } else if mineskin_is_hex(c) {
            run = 0;
        } else {
            return false;
        }
    }
    if colons < 2 { return false; }
    if inner[0] == ':' || inner[0] == '0' { return false; }
    var first_end: i64 = 0;
    while first_end < inner.len && inner[first_end] != ':' { first_end++; }
    if first_end == 0 || first_end > 4 { return false; }
    let g0 = inner[..first_end];
    if mineskin_eq_ci(g0, "100") || mineskin_eq_ci(g0, "2002") { return false; }
    if inner.len >= 8 && mineskin_eq_ci(inner[..8], "64:ff9b:") { return false; }
    if first_end == 4 {
        let c0 = mineskin_ascii_lower(g0[0]);
        let c1 = mineskin_ascii_lower(g0[1]);
        let c2 = mineskin_ascii_lower(g0[2]);
        if c0 == 'f' && (c1 == 'c' || c1 == 'd' || c1 == 'f') { return false; }
        if c0 == 'f' && c1 == 'e' && ((c2 >= '8' && c2 <= '9') || (c2 >= 'a' && c2 <= 'f')) { return false; }
    }
    return true;
}

// Validates `skin_url` is an HTTPS URL pointing to a public (non-private/loopback/metadata) host.
fn mineskin_is_valid_skin_url(url: const u8[:]) -> bool {
    if url.len <= 8 || url.len > MINESKIN_URL_MAX { return false; }
    if url[..8] != "https://" { return false; }
    for i in url.len {
        let c = url[i];
        if c <= ' ' || c >= MINESKIN_ASCII_DEL { return false; }
    }
    var auth_end: i64 = url.len;
    for i in 8..url.len {
        let c = url[i];
        if c == '/' || c == '?' || c == '#' {
            auth_end = i;
            break;
        }
        if c == '@' || c == '\\' { return false; }
    }
    let auth = url[8..auth_end];
    if auth.len == 0 { return false; }

    if auth[0] == '[' {
        var close: i64 = -1;
        for i in 1..auth.len {
            if auth[i] == ']' { close = i; break; }
        }
        if close < 0 { return false; }
        if close + 1 < auth.len {
            if auth[close + 1] != ':' || close + 2 >= auth.len || !mineskin_is_valid_port(auth[close + 2..]) {
                return false;
            }
        }
        return mineskin_is_public_ipv6(auth[1..close]);
    }

    var host_end: i64 = auth.len;
    for i in auth.len {
        if auth[i] == ':' {
            host_end = i;
            break;
        }
    }
    if host_end < auth.len {
        if host_end + 1 >= auth.len || !mineskin_is_valid_port(auth[host_end + 1..]) { return false; }
    }
    var trim_end = host_end;
    if trim_end > 0 && auth[trim_end - 1] == '.' {
        trim_end = trim_end - 1;
    }
    let host = auth[..trim_end];
    if host.len == 0 || host[0] == '.' || host[host.len - 1] == '.' { return false; }

    let ipv4 = mineskin_check_ipv4(host);
    if ipv4 < 0 { return false; }
    if ipv4 > 0 { return true; }

    var last_dot: i64 = -1;
    for i in host.len {
        if host[i] == '.' {
            if i > 0 && host[i - 1] == '.' { return false; }
            last_dot = i;
        }
    }
    if last_dot < 0 { return false; }
    if mineskin_is_numeric_label(host[last_dot + 1..]) { return false; }
    if mineskin_ends_with_ci(host, ".localhost")
        || mineskin_ends_with_ci(host, ".local")
        || mineskin_ends_with_ci(host, ".internal")
        || mineskin_ends_with_ci(host, ".localdomain")
    {
        return false;
    }
    return true;
}

// Normalize a Bedrock RGBA skin to 64x64 PNG, upload to MineSkin to obtain Mojang-signed
// (value, signature) textures for Java clients, and cache results by SHA-256(png|variant).
fn upload_mineskin_png(
    cache:   SkinCache&,
    rgba:    const u8[:],
    width:   i32,
    height:  i32,
    slim:    bool,
    api_key: const u8[:],
    out_val: u8[>..]&,
    out_sig: u8[>..]&,
) -> bool {
    if !mineskin_is_valid_api_key(api_key) { return false; }
    g_ms_norm64.clear();
    if !compress_bedrock_skin_rgba(rgba, width, height, g_ms_norm64) || g_ms_norm64.len != JAVA_SKIN_BYTES {
        return false;
    }
    g_ms_png.clear();
    if !encode_skin_png(g_ms_norm64, g_ms_png) || g_ms_png.len == 0 {
        return false;
    }
    g_ms_key_in.clear();
    g_ms_key_in.append(g_ms_png);
    g_ms_key_in.append(if slim { "|slim" } else { "|classic" });
    g_ms_sha.clear();
    net::sha256_hex(g_ms_key_in, g_ms_sha);

    let existing = cache_lookup(cache, g_ms_sha);
    if existing >= 0 && cache.entries[existing].value.len > 0 && cache.entries[existing].signature.len > 0 {
        out_val.clear();
        out_val.append(cache.entries[existing].value);
        out_sig.clear();
        out_sig.append(cache.entries[existing].signature);
        return true;
    }

    g_ms_mp_body.clear();
    build_mineskin_multipart(g_ms_png, slim, g_ms_mp_body);
    g_ms_hdrs.clear();
    format(g_ms_hdrs,
        "Content-Type: multipart/form-data; boundary=", MINESKIN_BOUNDARY, "\r\n",
        "User-Agent: LivingWorld-SkinBridge/1.0\r\n",
        "Accept: application/json\r\n",
    );
    if api_key.len > 0 {
        format(g_ms_hdrs, "Authorization: Bearer ", api_key, "\r\n");
    }
    g_ms_resp.clear();
    let status = net::http_post("https://api.mineskin.org/generate/upload", g_ms_hdrs, g_ms_mp_body, MINESKIN_TIMEOUT_MS, g_ms_resp);
    if (status == HTTP_STATUS_OK || status == HTTP_STATUS_CREATED) && parse_mineskin_texture_json(g_ms_resp, out_val, out_sig) {
        cache_store(cache, g_ms_sha, out_val, out_sig);
        return true;
    }
    return false;
}

const MINESKIN_ASYNC_PENDING: i32 = 0;
const MINESKIN_ASYNC_OK:      i32 = 1;
const MINESKIN_ASYNC_ERR:     i32 = -1;

// Starts a non-blocking MineSkin PNG upload on a background thread.
// Returns (cache_hit, job_id): when cache_hit is true, out_val/out_sig are populated immediately
// with zero network I/O; otherwise job_id > 0 can be polled via poll_mineskin_png_async().
fn start_mineskin_png_async(
    cache:   SkinCache&,
    rgba:    const u8[:],
    width:   i32,
    height:  i32,
    slim:    bool,
    api_key: const u8[:],
    out_sha: u8[>..]&,
    out_val: u8[>..]&,
    out_sig: u8[>..]&,
) -> bool, i64 {
    out_sha.clear();
    if !mineskin_is_valid_api_key(api_key) { return false, -1; }
    g_ms_norm64.clear();
    if !compress_bedrock_skin_rgba(rgba, width, height, g_ms_norm64) || g_ms_norm64.len != JAVA_SKIN_BYTES {
        return false, -1;
    }
    g_ms_png.clear();
    if !encode_skin_png(g_ms_norm64, g_ms_png) || g_ms_png.len == 0 {
        return false, -1;
    }
    g_ms_key_in.clear();
    g_ms_key_in.append(g_ms_png);
    g_ms_key_in.append(if slim { "|slim" } else { "|classic" });
    net::sha256_hex(g_ms_key_in, out_sha);

    let existing = cache_lookup(cache, out_sha);
    if existing >= 0 && cache.entries[existing].value.len > 0 && cache.entries[existing].signature.len > 0 {
        out_val.clear();
        out_val.append(cache.entries[existing].value);
        out_sig.clear();
        out_sig.append(cache.entries[existing].signature);
        return true, 0;
    }

    g_ms_mp_body.clear();
    build_mineskin_multipart(g_ms_png, slim, g_ms_mp_body);
    g_ms_hdrs.clear();
    format(g_ms_hdrs,
        "Content-Type: multipart/form-data; boundary=", MINESKIN_BOUNDARY, "\r\n",
        "User-Agent: LivingWorld-SkinBridge/1.0\r\n",
        "Accept: application/json\r\n",
    );
    if api_key.len > 0 {
        format(g_ms_hdrs, "Authorization: Bearer ", api_key, "\r\n");
    }
    let job_id = net::http_async_post("https://api.mineskin.org/generate/upload", g_ms_hdrs, g_ms_mp_body, MINESKIN_TIMEOUT_MS);
    return false, job_id;
}

// Polls an in-flight async MineSkin upload without blocking the tick loop.
// Returns MINESKIN_ASYNC_PENDING (0), MINESKIN_ASYNC_OK (1), or MINESKIN_ASYNC_ERR (-1).
fn poll_mineskin_png_async(
    cache:   SkinCache&,
    job_id:  i64,
    sha:     const u8[:],
    out_val: u8[>..]&,
    out_sig: u8[>..]&,
) -> i32 {
    if job_id <= 0 { return MINESKIN_ASYNC_ERR; }
    g_ms_resp.clear();
    let status = net::http_async_poll(job_id, g_ms_resp);
    if status == net::HTTP_ASYNC_PENDING {
        return MINESKIN_ASYNC_PENDING;
    }
    if (status == HTTP_STATUS_OK || status == HTTP_STATUS_CREATED) && parse_mineskin_texture_json(g_ms_resp, out_val, out_sig) {
        if sha.len > 0 {
            cache_store(cache, sha, out_val, out_sig);
        }
        return MINESKIN_ASYNC_OK;
    }
    return MINESKIN_ASYNC_ERR;
}

// Uploads a 64x64 skin URL to MineSkin v2 API (when `api_key` is non-empty) and caches the result.
fn upload_mineskin_url(
    cache:    SkinCache&,
    sha256:   const u8[:],
    skin_url: const u8[:],
    api_key:  const u8[:],
    out_body: u8[>..]&,
) -> i32 {
    if !mineskin_is_valid_skin_url(skin_url) || !mineskin_is_valid_api_key(api_key) {
        return -1;
    }
    let existing = cache_lookup(cache, sha256);
    if existing >= 0 {
        out_body.clear();
        out_body.append(cache.entries[existing].value);
        return HTTP_STATUS_OK;
    }
    g_ms_req_body.clear();
    g_ms_req_body.append("{\"url\":");
    json::format_string(g_ms_req_body, skin_url);
    g_ms_req_body.append(",\"visibility\":1}");
    g_ms_hdrs.clear();
    if api_key.len > 0 {
        format(g_ms_hdrs, "Content-Type: application/json\r\nAuthorization: Bearer ", api_key, "\r\n");
    } else {
        g_ms_hdrs.append("Content-Type: application/json\r\n");
    }
    let status = net::http_post("https://api.mineskin.org/generate/url", g_ms_hdrs, g_ms_req_body, MINESKIN_TIMEOUT_MS, out_body);
    if status == HTTP_STATUS_OK && out_body.len > 0 {
        cache_store(cache, sha256, out_body, "");
    }
    return status;
}
