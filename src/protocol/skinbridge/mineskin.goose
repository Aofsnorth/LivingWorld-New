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

// Builds an HTTP/1.1 200 OK response serving a PNG skin texture from the local texture server.
fn build_http_png_response(png_bytes: const u8[:], out: u8[>..]&) {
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
    let existing = cache_lookup(cache, sha256);
    if existing >= 0 {
        out_body.append(cache.entries[existing].value);
        return HTTP_STATUS_OK;
    }
    g_ms_req_body.clear();
    format(g_ms_req_body, "{\"url\":\"", skin_url, "\",\"visibility\":1}");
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
