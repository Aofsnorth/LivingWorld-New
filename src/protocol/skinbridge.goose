// Cross-edition skin bridge: perceptual box-filter downscaler (128x128 / 256x256 -> 64x64),
// full head+body+limbs base-layer UV alpha sanitization, SHA-256 cache, local HTTP PNG
// response builder, and MineSkin upload integration.
namespace skinbridge;

import std;
import core.net;

const JAVA_SKIN_DIM:   i32 = 64;
const JAVA_SKIN_BYTES: i64 = 16384; // 64 * 64 * 4

struct CachedSkin {
    sha256:    u8[..64]  = "",
    value:     u8[..256] = "", // base64 textures JSON or URL
    signature: u8[..256] = "",
}

root struct SkinCache {
    entries: CachedSkin[>..] = [],
}

fn cache_lookup(c: SkinCache&, sha256: const u8[:]) -> i64 {
    for i in c.entries.len {
        if c.entries[i].sha256 == sha256 { return i; }
    }
    return -1;
}

fn cache_store(c: SkinCache&, sha256: const u8[:], value: const u8[:], sig: const u8[:]) {
    let idx = cache_lookup(c, sha256);
    var e = CachedSkin {};
    let ns = if sha256.len < 64 { sha256.len } else { 64 };
    for i in ns { e.sha256.push(sha256[i]); }
    let nv = if value.len < 256 { value.len } else { 256 };
    for i in nv { e.value.push(value[i]); }
    let ng = if sig.len < 256 { sig.len } else { 256 };
    for i in ng { e.signature.push(sig[i]); }
    if idx >= 0 {
        c.entries[idx] = e;
    } else {
        c.entries.push(e);
    }
}

// Returns true if pixel (x, y) in a 64x64 Java skin lies in an opaque base-layer UV region
// (head, body, right/left legs, right/left arms — excluding overlay/hat/jacket/sleeve layers).
fn is_base_layer_uv(x: i32, y: i32) -> bool {
    // Head base: (8..24, 0..8) top/bottom, (0..32, 8..16) sides
    if (y >= 0 && y < 8 && x >= 8 && x < 24) || (y >= 8 && y < 16 && x >= 0 && x < 32) {
        return true;
    }
    // Right leg (0..16, 16..32), Torso (16..40, 16..32), Right arm (40..56, 16..32)
    if y >= 20 && y < 32 && x >= 0 && x < 56 { return true; }
    if y >= 16 && y < 20 && ((x >= 4 && x < 12) || (x >= 20 && x < 36) || (x >= 44 && x < 52)) {
        return true;
    }
    // Left leg (16..32, 48..64) & Left arm (32..48, 48..64)
    if y >= 52 && y < 64 && x >= 16 && x < 48 { return true; }
    if y >= 48 && y < 52 && ((x >= 20 && x < 28) || (x >= 36 && x < 44)) { return true; }
    return false;
}

// Perceptual box-filter downscaler normalizing 64x32, 64x64, 128x128, or 256x256 RGBA skins
// into a 64x64 RGBA buffer with full base-layer UV alpha sanitization.
fn compress_bedrock_skin_rgba(src: const u8[:], width: i32, height: i32, out: u8[>..]&) -> bool {
    if width <= 0 || height <= 0 { return false; }
    let expected = (width as i64) * height * 4;
    if src.len != expected { return false; }

    let scale_x = if width >= JAVA_SKIN_DIM { width / JAVA_SKIN_DIM } else { 1 };
    let scale_y = if height >= JAVA_SKIN_DIM { height / JAVA_SKIN_DIM } else { 1 };

    for y in JAVA_SKIN_DIM {
        for x in JAVA_SKIN_DIM {
            var r_sum: i32 = 0;
            var g_sum: i32 = 0;
            var b_sum: i32 = 0;
            var a_sum: i32 = 0;
            var w_sum: i32 = 0;
            var cnt:   i32 = 0;

            let base_sy = if height == 32 && y >= 32 { y - 32 } else { (y * height) / JAVA_SKIN_DIM };
            let base_sx = (x * width) / JAVA_SKIN_DIM;

            for dy in scale_y {
                let sy = base_sy + dy;
                if sy >= height { continue; }
                for dx in scale_x {
                    let sx = base_sx + dx;
                    if sx >= width { continue; }
                    let idx = ((sy as i64) * width + sx) * 4;
                    let a = src[idx + 3] as i32;
                    let wt = if a > 0 { a } else { 1 };
                    r_sum += src[idx] * wt;
                    g_sum += src[idx + 1] * wt;
                    b_sum += src[idx + 2] * wt;
                    a_sum += a;
                    w_sum += wt;
                    cnt++;
                }
            }

            let r = (if w_sum > 0 { r_sum / w_sum } else { 0 }) as u8;
            let g = (if w_sum > 0 { g_sum / w_sum } else { 0 }) as u8;
            let b = (if w_sum > 0 { b_sum / w_sum } else { 0 }) as u8;
            var a = (if cnt > 0 { a_sum / cnt } else { 255 }) as u8;

            if is_base_layer_uv(x, y) {
                a = 255;
            }
            out.push(r);
            out.push(g);
            out.push(b);
            out.push(a);
        }
    }
    return true;
}

fn cache_key(rgba: const u8[:], out_hex: u8[>..]&) {
    net::sha256_hex(rgba, out_hex);
}

fn encode_skin_png(rgba64: const u8[:], out_png: u8[>..]&) -> bool {
    return net::png_encode_rgba(rgba64, JAVA_SKIN_DIM, JAVA_SKIN_DIM, out_png);
}

// Builds an HTTP/1.1 200 OK response serving a PNG skin texture from the local texture server.
fn build_http_png_response(png_bytes: const u8[:], out: u8[>..]&) {
    format(out,
        "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: ",
        png_bytes.len,
        "\r\nCache-Control: public, max-age=86400\r\nConnection: close\r\n\r\n",
    );
    out.append(png_bytes);
}

// Uploads a 64x64 skin URL to MineSkin v2 API (when `api_key` is non-empty) and caches the result.
fn upload_mineskin_url(cache: SkinCache&, sha256: const u8[:], skin_url: const u8[:], api_key: const u8[:], out_body: u8[>..]&) -> i32 {
    let existing = cache_lookup(cache, sha256);
    if existing >= 0 {
        out_body.append(cache.entries[existing].value);
        return 200;
    }
    var req_body: u8[>..] = [];
    format(req_body, "{\"url\":\"", skin_url, "\",\"visibility\":1}");
    var hdrs: u8[>..] = [];
    if api_key.len > 0 {
        format(hdrs, "Content-Type: application/json\r\nAuthorization: Bearer ", api_key, "\r\n");
    } else {
        hdrs.append("Content-Type: application/json\r\n");
    }
    let status = net::http_post("https://api.mineskin.org/generate/url", hdrs, req_body, 15000, out_body);
    if status == 200 && out_body.len > 0 {
        cache_store(cache, sha256, out_body, "");
    }
    return status;
}
