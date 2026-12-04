// SkinBridge HTTP PNG response builder and MineSkin v1/v2 multipart upload integration.
namespace skinbridge;

import std;
import json;
import core.net;
import protocol.skinbridge.cache;
import protocol.skinbridge.rgba;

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
    var buf: u8[>..] = [];
    buf.append(raw_json);
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, _ = json::parse(buf, doc, decoded);
    if !root { return false; }

    var k_data: u8[>..] = [];
    k_data.append("data");
    var k_tex: u8[>..] = [];
    k_tex.append("texture");
    var k_skin: u8[>..] = [];
    k_skin.append("skin");
    var k_val: u8[>..] = [];
    k_val.append("value");
    var k_sig: u8[>..] = [];
    k_sig.append("signature");

    var tex_obj = json::member(json::member(root, k_data), k_tex);
    if !tex_obj {
        tex_obj .= json::member(json::member(json::member(root, k_skin), k_tex), k_data);
    }
    if !tex_obj { return false; }

    let val_s, ok_v = json::as_string(json::member(tex_obj, k_val));
    if !ok_v || val_s.len == 0 { return false; }
    out_val.append(val_s);

    let sig_s, ok_s = json::as_string(json::member(tex_obj, k_sig));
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
    var norm64: u8[>..] = [];
    if !compress_bedrock_skin_rgba(rgba, width, height, norm64) || norm64.len != JAVA_SKIN_BYTES {
        return false;
    }
    var png: u8[>..] = [];
    if !encode_skin_png(norm64, png) || png.len == 0 {
        return false;
    }
    var key_in: u8[>..] = [];
    key_in.append(png);
    key_in.append(if slim { "|slim" } else { "|classic" });
    var sha: u8[>..] = [];
    net::sha256_hex(key_in, sha);

    let existing = cache_lookup(cache, sha);
    if existing >= 0 && cache.entries[existing].value.len > 0 && cache.entries[existing].signature.len > 0 {
        out_val.clear();
        out_val.append(cache.entries[existing].value);
        out_sig.clear();
        out_sig.append(cache.entries[existing].signature);
        return true;
    }

    var mp_body: u8[>..] = [];
    build_mineskin_multipart(png, slim, mp_body);
    var hdrs: u8[>..] = [];
    format(hdrs,
        "Content-Type: multipart/form-data; boundary=", MINESKIN_BOUNDARY, "\r\n",
        "User-Agent: LivingWorld-SkinBridge/1.0\r\n",
        "Accept: application/json\r\n",
    );
    if api_key.len > 0 {
        format(hdrs, "Authorization: Bearer ", api_key, "\r\n");
    }
    var resp: u8[>..] = [];
    let status = net::http_post("https://api.mineskin.org/generate/upload", hdrs, mp_body, MINESKIN_TIMEOUT_MS, resp);
    if (status == HTTP_STATUS_OK || status == HTTP_STATUS_CREATED) && parse_mineskin_texture_json(resp, out_val, out_sig) {
        cache_store(cache, sha, out_val, out_sig);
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
    var norm64: u8[>..] = [];
    if !compress_bedrock_skin_rgba(rgba, width, height, norm64) || norm64.len != JAVA_SKIN_BYTES {
        return false, -1;
    }
    var png: u8[>..] = [];
    if !encode_skin_png(norm64, png) || png.len == 0 {
        return false, -1;
    }
    var key_in: u8[>..] = [];
    key_in.append(png);
    key_in.append(if slim { "|slim" } else { "|classic" });
    net::sha256_hex(key_in, out_sha);

    let existing = cache_lookup(cache, out_sha);
    if existing >= 0 && cache.entries[existing].value.len > 0 && cache.entries[existing].signature.len > 0 {
        out_val.clear();
        out_val.append(cache.entries[existing].value);
        out_sig.clear();
        out_sig.append(cache.entries[existing].signature);
        return true, 0;
    }

    var mp_body: u8[>..] = [];
    build_mineskin_multipart(png, slim, mp_body);
    var hdrs: u8[>..] = [];
    format(hdrs,
        "Content-Type: multipart/form-data; boundary=", MINESKIN_BOUNDARY, "\r\n",
        "User-Agent: LivingWorld-SkinBridge/1.0\r\n",
        "Accept: application/json\r\n",
    );
    if api_key.len > 0 {
        format(hdrs, "Authorization: Bearer ", api_key, "\r\n");
    }
    let job_id = net::http_async_post("https://api.mineskin.org/generate/upload", hdrs, mp_body, MINESKIN_TIMEOUT_MS);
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
    var resp: u8[>..] = [];
    let status = net::http_async_poll(job_id, resp);
    if status == net::HTTP_ASYNC_PENDING {
        return MINESKIN_ASYNC_PENDING;
    }
    if (status == HTTP_STATUS_OK || status == HTTP_STATUS_CREATED) && parse_mineskin_texture_json(resp, out_val, out_sig) {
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
    var req_body: u8[>..] = [];
    format(req_body, "{\"url\":\"", skin_url, "\",\"visibility\":1}");
    var hdrs: u8[>..] = [];
    if api_key.len > 0 {
        format(hdrs, "Content-Type: application/json\r\nAuthorization: Bearer ", api_key, "\r\n");
    } else {
        hdrs.append("Content-Type: application/json\r\n");
    }
    let status = net::http_post("https://api.mineskin.org/generate/url", hdrs, req_body, MINESKIN_TIMEOUT_MS, out_body);
    if status == HTTP_STATUS_OK && out_body.len > 0 {
        cache_store(cache, sha256, out_body, "");
    }
    return status;
}
