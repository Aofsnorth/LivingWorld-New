// Cross-edition skin bridge: perceptual box-filter downscaler (128x128 / 256x256 -> 64x64),
// full head+body+limbs base-layer UV alpha sanitization, SHA-256 cache, local HTTP PNG
// response builder, and MineSkin multipart upload integration for Bedrock -> Java skins.
namespace skinbridge;

import std;
import json;
import core.net;

const JAVA_SKIN_DIM:     i32         = 64;
const JAVA_SKIN_BYTES:   i64         = 16384; // 64 * 64 * 4
const MAX_SKIN_DIM:      i32         = 1024;
const MAX_CACHE_ENTRIES: i64         = 256;
const MINESKIN_BOUNDARY: const u8[:] = "----LivingWorldSkinBridge7f9a2b";

struct CachedSkin {
    sha256:    u8[..64]   = "",
    value:     u8[..1024] = "",
    signature: u8[..1024] = "",
}

root struct SkinCache {
    entries: CachedSkin[>..] = [],
}

var g_cache: SkinCache = SkinCache {};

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
    let nv = if value.len < 1024 { value.len } else { 1024 };
    for i in nv { e.value.push(value[i]); }
    let ng = if sig.len < 1024 { sig.len } else { 1024 };
    for i in ng { e.signature.push(sig[i]); }
    if idx >= 0 {
        c.entries[idx] = e;
    } else {
        if c.entries.len >= MAX_CACHE_ENTRIES {
            // Bounded FIFO eviction to prevent unbounded data-stack growth.
            for i in c.entries.len - 1 {
                c.entries[i] = c.entries[i + 1];
            }
            c.entries[c.entries.len - 1] = e;
        } else {
            c.entries.push(e);
        }
    }
}

fn bedrock_skin_arm_size(slim: bool) -> const u8[:] {
    return if slim { "slim" } else { "wide" };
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
    if width <= 0 || height <= 0 || width > MAX_SKIN_DIM || height > MAX_SKIN_DIM { return false; }
    let expected = (width as i64) * height * 4;
    if src.len != expected { return false; }

    // Legacy 64x32 -> 64x64 official UV upgrade: top half 1:1, Right Leg -> Left Leg,
    // Right Arm -> Left Arm, and bottom-half overlay pixels stay transparent.
    if width == JAVA_SKIN_DIM && height == 32 {
        for y in JAVA_SKIN_DIM {
            for x in JAVA_SKIN_DIM {
                var r: u8 = 0;
                var g: u8 = 0;
                var b: u8 = 0;
                var a: u8 = 0;
                if y < 32 {
                    let idx = ((y as i64) * width + x) * 4;
                    r = src[idx];
                    g = src[idx + 1];
                    b = src[idx + 2];
                    a = src[idx + 3];
                } else if y >= 48 && y < 64 && x >= 16 && x < 32 {
                    let idx = (((y - 32) as i64) * width + (x - 16)) * 4;
                    r = src[idx];
                    g = src[idx + 1];
                    b = src[idx + 2];
                    a = src[idx + 3];
                } else if y >= 48 && y < 64 && x >= 32 && x < 48 {
                    let idx = (((y - 32) as i64) * width + (x + 8)) * 4;
                    r = src[idx];
                    g = src[idx + 1];
                    b = src[idx + 2];
                    a = src[idx + 3];
                }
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

            let base_sy = (y * height) / JAVA_SKIN_DIM;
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

// Copy a rectangular UV region from a 64x64 RGBA buffer with optional horizontal flip (vanilla LegacySkinConverter).
fn copy_uv_area(
    buf:    u8[>..]&,
    src_x:  i32,
    src_y:  i32,
    dst_x:  i32,
    dst_y:  i32,
    w:      i32,
    h:      i32,
    flip_x: bool,
) {
    for dy in h {
        let sy = src_y + dy;
        let ty = dst_y + dy;
        if sy < 0 || sy >= JAVA_SKIN_DIM || ty < 0 || ty >= JAVA_SKIN_DIM { continue; }
        for dx in w {
            let sx = src_x + dx;
            let tx = if flip_x { dst_x + (w - 1 - dx) } else { dst_x + dx };
            if sx < 0 || sx >= JAVA_SKIN_DIM || tx < 0 || tx >= JAVA_SKIN_DIM { continue; }
            let si = ((sy as i64) * JAVA_SKIN_DIM + sx) * 4;
            let di = ((ty as i64) * JAVA_SKIN_DIM + tx) * 4;
            buf[di] = buf[si];
            buf[di + 1] = buf[si + 1];
            buf[di + 2] = buf[si + 2];
            buf[di + 3] = buf[si + 3];
        }
    }
}

// Upgrade a 64x32 legacy Java skin into a 64x64 RGBA skin with vanilla UV mirroring for left leg and left arm.
fn upgrade_legacy_64x32_rgba(src64x32: const u8[:], out: u8[>..]&) -> bool {
    if src64x32.len != 64 * 32 * 4 { return false; }
    out.clear();
    for _ in JAVA_SKIN_BYTES { out.push(0); }

    // Copy top 64x32 directly.
    for i in src64x32.len { out[i] = src64x32[i]; }

    // Mirror Right Leg (0..16, 16..32) -> Left Leg (16..32, 48..64) per vanilla SkinTextureDownloader.
    copy_uv_area(out, 4, 16, 20, 48, 4, 4, true);   // top
    copy_uv_area(out, 8, 16, 24, 48, 4, 4, true);   // bottom
    copy_uv_area(out, 0, 20, 24, 52, 4, 12, true);  // right -> left outer
    copy_uv_area(out, 4, 20, 20, 52, 4, 12, true);  // front
    copy_uv_area(out, 8, 20, 16, 52, 4, 12, true);  // left -> right inner
    copy_uv_area(out, 12, 20, 28, 52, 4, 12, true); // back

    // Mirror Right Arm (40..56, 16..32) -> Left Arm (32..48, 48..64) per vanilla SkinTextureDownloader.
    copy_uv_area(out, 44, 16, 36, 48, 4, 4, true);  // top
    copy_uv_area(out, 48, 16, 40, 48, 4, 4, true);  // bottom
    copy_uv_area(out, 40, 20, 40, 52, 4, 12, true); // right -> left outer
    copy_uv_area(out, 44, 20, 36, 52, 4, 12, true); // front
    copy_uv_area(out, 48, 20, 32, 52, 4, 12, true); // left -> right inner
    copy_uv_area(out, 52, 20, 44, 52, 4, 12, true); // back

    // Force opaque alpha on all base-layer UV regions.
    for y in JAVA_SKIN_DIM {
        for x in JAVA_SKIN_DIM {
            if is_base_layer_uv(x, y) {
                let idx = ((y as i64) * JAVA_SKIN_DIM + x) * 4;
                out[idx + 3] = 255;
            }
        }
    }
    return true;
}

// Normalize any Java skin RGBA buffer (64x64, legacy 64x32 with vanilla UV mirroring, or HD 128x128/256x256/128x64)
// into a canonical 64x64 RGBA buffer with opaque base-layer alpha sanitization.
fn normalize_java_skin_rgba(src: const u8[:], width: i32, height: i32, out: u8[>..]&) -> bool {
    if width <= 0 || height <= 0 { return false; }
    let expected = (width as i64) * height * 4;
    if src.len != expected { return false; }

    if width == JAVA_SKIN_DIM && height == JAVA_SKIN_DIM {
        out.clear();
        out.append(src);
        for y in JAVA_SKIN_DIM {
            for x in JAVA_SKIN_DIM {
                if is_base_layer_uv(x, y) {
                    let idx = ((y as i64) * JAVA_SKIN_DIM + x) * 4;
                    out[idx + 3] = 255;
                }
            }
        }
        return true;
    }

    if width == JAVA_SKIN_DIM && height == 32 {
        return upgrade_legacy_64x32_rgba(src, out);
    }

    // HD 2:1 legacy aspect ratio (e.g. 128x64): box-downsample to 64x32 first, then apply vanilla UV mirroring.
    if width == height * 2 && height > 32 {
        var tmp64x32: u8[>..] = [];
        let sx_scale = width / JAVA_SKIN_DIM;
        let sy_scale = height / 32;
        for y in 32 {
            for x in JAVA_SKIN_DIM {
                var r_sum: i32 = 0;
                var g_sum: i32 = 0;
                var b_sum: i32 = 0;
                var a_sum: i32 = 0;
                var w_sum: i32 = 0;
                var cnt:   i32 = 0;
                let base_sy = y * sy_scale;
                let base_sx = x * sx_scale;
                for dy in sy_scale {
                    let sy = base_sy + dy;
                    if sy >= height { continue; }
                    for dx in sx_scale {
                        let sx = base_sx + dx;
                        if sx >= width { continue; }
                        let idx = (sy * width + sx) * 4;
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
                tmp64x32.push((if w_sum > 0 { r_sum / w_sum } else { 0 }) as u8);
                tmp64x32.push((if w_sum > 0 { g_sum / w_sum } else { 0 }) as u8);
                tmp64x32.push((if w_sum > 0 { b_sum / w_sum } else { 0 }) as u8);
                tmp64x32.push((if cnt > 0 { a_sum / cnt } else { 255 }) as u8);
            }
        }
        return upgrade_legacy_64x32_rgba(tmp64x32, out);
    }

    // Square HD skins (128x128, 256x256, etc.) and other non-standard sizes.
    out.clear();
    return compress_bedrock_skin_rgba(src, width, height, out);
}

fn fill_skin_rect(buf: u8[>..]&, x0: i32, y0: i32, w: i32, h: i32, r: u8, g: u8, b: u8, a: u8) {
    for dy in h {
        let y = y0 + dy;
        if y < 0 || y >= JAVA_SKIN_DIM { continue; }
        for dx in w {
            let x = x0 + dx;
            if x < 0 || x >= JAVA_SKIN_DIM { continue; }
            let idx = ((y as i64) * JAVA_SKIN_DIM + x) * 4;
            buf[idx] = r;
            buf[idx + 1] = g;
            buf[idx + 2] = b;
            buf[idx + 3] = a;
        }
    }
}

// Generate a clean vanilla-accurate 64x64 Steve (slim=false) or Alex (slim=true) RGBA texture.
fn generate_default_skin_rgba(slim: bool, out: u8[>..]&) {
    out.clear();
    for _ in JAVA_SKIN_BYTES { out.push(0); }

    let hair_r:  u8 = if slim { 204 } else { 45 };
    let hair_g:  u8 = if slim { 120 } else { 31 };
    let hair_b:  u8 = if slim { 48 } else { 18 };
    let skin_r:  u8 = if slim { 240 } else { 198 };
    let skin_g:  u8 = if slim { 198 } else { 150 };
    let skin_b:  u8 = if slim { 166 } else { 114 };
    let eye_r:   u8 = if slim { 72 } else { 73 };
    let eye_g:   u8 = if slim { 128 } else { 56 };
    let eye_b:   u8 = if slim { 52 } else { 134 };
    let mouth_r: u8 = if slim { 192 } else { 110 };
    let mouth_g: u8 = if slim { 130 } else { 68 };
    let mouth_b: u8 = if slim { 108 } else { 45 };
    let shirt_r: u8 = if slim { 118 } else { 0 };
    let shirt_g: u8 = if slim { 158 } else { 174 };
    let shirt_b: u8 = if slim { 72 } else { 174 };
    let pants_r: u8 = if slim { 82 } else { 62 };
    let pants_g: u8 = if slim { 66 } else { 54 };
    let pants_b: u8 = if slim { 52 } else { 140 };
    let shoe_r:  u8 = if slim { 92 } else { 108 };
    let shoe_g:  u8 = if slim { 92 } else { 108 };
    let shoe_b:  u8 = if slim { 92 } else { 108 };

    // Head base: top (hair), bottom (skin), sides (skin + hair cap + face).
    fill_skin_rect(out, 8, 0, 8, 8, hair_r, hair_g, hair_b, 255);
    fill_skin_rect(out, 16, 0, 8, 8, skin_r, skin_g, skin_b, 255);
    fill_skin_rect(out, 0, 8, 32, 8, skin_r, skin_g, skin_b, 255);
    fill_skin_rect(out, 0, 8, 8, 3, hair_r, hair_g, hair_b, 255);   // right side hair
    fill_skin_rect(out, 8, 8, 8, 2, hair_r, hair_g, hair_b, 255);   // forehead hair
    fill_skin_rect(out, 16, 8, 8, 3, hair_r, hair_g, hair_b, 255);  // left side hair
    fill_skin_rect(out, 24, 8, 8, 7, hair_r, hair_g, hair_b, 255);  // back hair

    // Face features on front (8..16, 8..16): eyes & mouth.
    fill_skin_rect(out, 9, 11, 1, 1, 255, 255, 255, 255);
    fill_skin_rect(out, 10, 11, 1, 1, eye_r, eye_g, eye_b, 255);
    fill_skin_rect(out, 13, 11, 1, 1, eye_r, eye_g, eye_b, 255);
    fill_skin_rect(out, 14, 11, 1, 1, 255, 255, 255, 255);
    fill_skin_rect(out, 10, 13, 4, 2, mouth_r, mouth_g, mouth_b, 255);

    // Torso (16..40, 16..32): shirt + collar/belt detail.
    fill_skin_rect(out, 20, 16, 16, 4, shirt_r, shirt_g, shirt_b, 255);
    fill_skin_rect(out, 16, 20, 24, 12, shirt_r, shirt_g, shirt_b, 255);
    fill_skin_rect(out, 22, 20, 4, 1, skin_r, skin_g, skin_b, 255);
    if slim {
        fill_skin_rect(out, 16, 30, 24, 2, 96, 68, 42, 255); // Alex belt
    }

    // Right Arm (40..56, 16..32) & Left Arm (32..48, 48..64): upper sleeve + lower skin.
    fill_skin_rect(out, 44, 16, 4, 4, shirt_r, shirt_g, shirt_b, 255);
    fill_skin_rect(out, 48, 16, 4, 4, skin_r, skin_g, skin_b, 255);
    fill_skin_rect(out, 40, 20, 16, 4, shirt_r, shirt_g, shirt_b, 255);
    fill_skin_rect(out, 40, 24, 16, 8, skin_r, skin_g, skin_b, 255);

    fill_skin_rect(out, 36, 48, 4, 4, shirt_r, shirt_g, shirt_b, 255);
    fill_skin_rect(out, 40, 48, 4, 4, skin_r, skin_g, skin_b, 255);
    fill_skin_rect(out, 32, 52, 16, 4, shirt_r, shirt_g, shirt_b, 255);
    fill_skin_rect(out, 32, 56, 16, 8, skin_r, skin_g, skin_b, 255);

    // Right Leg (0..16, 16..32) & Left Leg (16..32, 48..64): pants + shoes.
    fill_skin_rect(out, 4, 16, 4, 4, pants_r, pants_g, pants_b, 255);
    fill_skin_rect(out, 8, 16, 4, 4, shoe_r, shoe_g, shoe_b, 255);
    fill_skin_rect(out, 0, 20, 16, 10, pants_r, pants_g, pants_b, 255);
    fill_skin_rect(out, 0, 30, 16, 2, shoe_r, shoe_g, shoe_b, 255);

    fill_skin_rect(out, 20, 48, 4, 4, pants_r, pants_g, pants_b, 255);
    fill_skin_rect(out, 24, 48, 4, 4, shoe_r, shoe_g, shoe_b, 255);
    fill_skin_rect(out, 16, 52, 16, 10, pants_r, pants_g, pants_b, 255);
    fill_skin_rect(out, 16, 62, 16, 2, shoe_r, shoe_g, shoe_b, 255);
}

fn normalize_java_skin_for_bedrock(src_rgba: const u8[:], width: i32, height: i32, out: u8[>..]&) -> bool {
    return compress_bedrock_skin_rgba(src_rgba, width, height, out);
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
// matching Go internal/skinbridge/mineskin.go (file=skin.png, variant=slim|classic, visibility=0).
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
    let status = net::http_post("https://api.mineskin.org/generate/upload", hdrs, mp_body, 15000, resp);
    if (status == 200 || status == 201) && parse_mineskin_texture_json(resp, out_val, out_sig) {
        cache_store(cache, sha, out_val, out_sig);
        return true;
    }
    return false;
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
