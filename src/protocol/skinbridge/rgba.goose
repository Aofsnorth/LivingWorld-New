// SkinBridge RGBA skin processing: base-layer UV alpha sanitization, perceptual box-filter
// downscaler (128x128 / 256x256 -> 64x64), legacy 64x32 UV mirroring, default Steve/Alex
// skin generator, and PNG encoding.
namespace skinbridge;

import core.net;
import protocol.skinbridge.cache;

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

fn force_base_layer_opaque(buf: u8[>..]&) {
    if buf.len < JAVA_SKIN_BYTES { return; }
    for y in JAVA_SKIN_DIM {
        for x in JAVA_SKIN_DIM {
            if is_base_layer_uv(x, y) {
                let idx = ((y as i64) * JAVA_SKIN_DIM + x) * RGBA_CHANNELS;
                buf[idx + 3] = OPAQUE_ALPHA;
            }
        }
    }
}

// Perceptual box-filter downscaler normalizing 64x32, 64x64, 128x128, or 256x256 RGBA skins
// into a 64x64 RGBA buffer with full base-layer UV alpha sanitization.
fn compress_bedrock_skin_rgba(src: const u8[:], width: i32, height: i32, out: u8[>..]&) -> bool {
    if width <= 0 || height <= 0 || width > MAX_SKIN_DIM || height > MAX_SKIN_DIM { return false; }
    let expected = (width as i64) * height * RGBA_CHANNELS;
    if src.len != expected { return false; }
    out.clear();

    // Legacy 64x32 -> 64x64 official UV upgrade: top half 1:1, Right Leg -> Left Leg,
    // Right Arm -> Left Arm, and bottom-half overlay pixels stay transparent.
    if width == JAVA_SKIN_DIM && height == LEGACY_SKIN_HEIGHT {
        for y in JAVA_SKIN_DIM {
            for x in JAVA_SKIN_DIM {
                var r: u8 = 0;
                var g: u8 = 0;
                var b: u8 = 0;
                var a: u8 = 0;
                if y < LEGACY_SKIN_HEIGHT {
                    let idx = ((y as i64) * width + x) * RGBA_CHANNELS;
                    r = src[idx];
                    g = src[idx + 1];
                    b = src[idx + 2];
                    a = src[idx + 3];
                } else if y >= 48 && y < JAVA_SKIN_DIM && x >= 16 && x < 32 {
                    let idx = (((y - LEGACY_SKIN_HEIGHT) as i64) * width + (x - 16)) * RGBA_CHANNELS;
                    r = src[idx];
                    g = src[idx + 1];
                    b = src[idx + 2];
                    a = src[idx + 3];
                } else if y >= 48 && y < JAVA_SKIN_DIM && x >= 32 && x < 48 {
                    let idx = (((y - LEGACY_SKIN_HEIGHT) as i64) * width + (x + 8)) * RGBA_CHANNELS;
                    r = src[idx];
                    g = src[idx + 1];
                    b = src[idx + 2];
                    a = src[idx + 3];
                }
                if is_base_layer_uv(x, y) {
                    a = OPAQUE_ALPHA;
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
                    let idx = ((sy as i64) * width + sx) * RGBA_CHANNELS;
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
            var a = (if cnt > 0 { a_sum / cnt } else { OPAQUE_ALPHA as i32 }) as u8;

            if is_base_layer_uv(x, y) {
                a = OPAQUE_ALPHA;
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
    if buf.len < JAVA_SKIN_BYTES || w <= 0 || h <= 0 || w > MAX_SKIN_DIM || h > MAX_SKIN_DIM { return; }
    for dy in h {
        let sy = src_y + dy;
        let ty = dst_y + dy;
        if sy < 0 || sy >= JAVA_SKIN_DIM || ty < 0 || ty >= JAVA_SKIN_DIM { continue; }
        for dx in w {
            let sx = src_x + dx;
            let tx = if flip_x { dst_x + (w - 1 - dx) } else { dst_x + dx };
            if sx < 0 || sx >= JAVA_SKIN_DIM || tx < 0 || tx >= JAVA_SKIN_DIM { continue; }
            let si = ((sy as i64) * JAVA_SKIN_DIM + sx) * RGBA_CHANNELS;
            let di = ((ty as i64) * JAVA_SKIN_DIM + tx) * RGBA_CHANNELS;
            buf[di] = buf[si];
            buf[di + 1] = buf[si + 1];
            buf[di + 2] = buf[si + 2];
            buf[di + 3] = buf[si + 3];
        }
    }
}

// Upgrade a 64x32 legacy Java skin into a 64x64 RGBA skin with vanilla UV mirroring for left leg and left arm.
fn upgrade_legacy_64x32_rgba(src64x32: const u8[:], out: u8[>..]&) -> bool {
    if src64x32.len != LEGACY_SKIN_BYTES { return false; }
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

    force_base_layer_opaque(out);
    return true;
}

// Normalize any Java skin RGBA buffer (64x64, legacy 64x32 with vanilla UV mirroring, or HD 128x128/256x256/128x64)
// into a canonical 64x64 RGBA buffer with opaque base-layer alpha sanitization.
fn normalize_java_skin_rgba(src: const u8[:], width: i32, height: i32, out: u8[>..]&) -> bool {
    if width <= 0 || height <= 0 || width > MAX_SKIN_DIM || height > MAX_SKIN_DIM { return false; }
    let expected = (width as i64) * height * RGBA_CHANNELS;
    if src.len != expected { return false; }

    if width == JAVA_SKIN_DIM && height == JAVA_SKIN_DIM {
        out.clear();
        out.append(src);
        force_base_layer_opaque(out);
        return true;
    }

    if width == JAVA_SKIN_DIM && height == LEGACY_SKIN_HEIGHT {
        return upgrade_legacy_64x32_rgba(src, out);
    }

    // HD 2:1 legacy aspect ratio (e.g. 128x64): box-downsample to 64x32 first, then apply vanilla UV mirroring.
    if width == (height as i64) * 2 && height > LEGACY_SKIN_HEIGHT {
        var tmp64x32: u8[>..] = [];
        let sx_scale = width / JAVA_SKIN_DIM;
        let sy_scale = height / LEGACY_SKIN_HEIGHT;
        for y in LEGACY_SKIN_HEIGHT {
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
                        let idx = ((sy as i64) * width + sx) * RGBA_CHANNELS;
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
                tmp64x32.push((if cnt > 0 { a_sum / cnt } else { OPAQUE_ALPHA as i32 }) as u8);
            }
        }
        return upgrade_legacy_64x32_rgba(tmp64x32, out);
    }

    // Square HD skins (128x128, 256x256, etc.) and other non-standard sizes.
    out.clear();
    return compress_bedrock_skin_rgba(src, width, height, out);
}

fn fill_skin_rect(buf: u8[>..]&, x0: i32, y0: i32, w: i32, h: i32, r: u8, g: u8, b: u8, a: u8) {
    if buf.len < JAVA_SKIN_BYTES || w <= 0 || h <= 0 || w > MAX_SKIN_DIM || h > MAX_SKIN_DIM { return; }
    for dy in h {
        let y = y0 + dy;
        if y < 0 || y >= JAVA_SKIN_DIM { continue; }
        for dx in w {
            let x = x0 + dx;
            if x < 0 || x >= JAVA_SKIN_DIM { continue; }
            let idx = ((y as i64) * JAVA_SKIN_DIM + x) * RGBA_CHANNELS;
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
    fill_skin_rect(out, 8, 0, 8, 8, hair_r, hair_g, hair_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 16, 0, 8, 8, skin_r, skin_g, skin_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 0, 8, 32, 8, skin_r, skin_g, skin_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 0, 8, 8, 3, hair_r, hair_g, hair_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 8, 8, 8, 2, hair_r, hair_g, hair_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 16, 8, 8, 3, hair_r, hair_g, hair_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 24, 8, 8, 7, hair_r, hair_g, hair_b, OPAQUE_ALPHA);

    // Face features on front (8..16, 8..16): eyes & mouth.
    fill_skin_rect(out, 9, 11, 1, 1, 255, 255, 255, OPAQUE_ALPHA);
    fill_skin_rect(out, 10, 11, 1, 1, eye_r, eye_g, eye_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 13, 11, 1, 1, eye_r, eye_g, eye_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 14, 11, 1, 1, 255, 255, 255, OPAQUE_ALPHA);
    fill_skin_rect(out, 10, 13, 4, 2, mouth_r, mouth_g, mouth_b, OPAQUE_ALPHA);

    // Torso (16..40, 16..32): shirt + collar/belt detail.
    fill_skin_rect(out, 20, 16, 16, 4, shirt_r, shirt_g, shirt_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 16, 20, 24, 12, shirt_r, shirt_g, shirt_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 22, 20, 4, 1, skin_r, skin_g, skin_b, OPAQUE_ALPHA);
    if slim {
        fill_skin_rect(out, 16, 30, 24, 2, 96, 68, 42, OPAQUE_ALPHA); // Alex belt
    }

    // Right Arm (40..56, 16..32) & Left Arm (32..48, 48..64): upper sleeve + lower skin.
    fill_skin_rect(out, 44, 16, 4, 4, shirt_r, shirt_g, shirt_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 48, 16, 4, 4, skin_r, skin_g, skin_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 40, 20, 16, 4, shirt_r, shirt_g, shirt_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 40, 24, 16, 8, skin_r, skin_g, skin_b, OPAQUE_ALPHA);

    fill_skin_rect(out, 36, 48, 4, 4, shirt_r, shirt_g, shirt_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 40, 48, 4, 4, skin_r, skin_g, skin_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 32, 52, 16, 4, shirt_r, shirt_g, shirt_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 32, 56, 16, 8, skin_r, skin_g, skin_b, OPAQUE_ALPHA);

    // Right Leg (0..16, 16..32) & Left Leg (16..32, 48..64): pants + shoes.
    fill_skin_rect(out, 4, 16, 4, 4, pants_r, pants_g, pants_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 8, 16, 4, 4, shoe_r, shoe_g, shoe_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 0, 20, 16, 10, pants_r, pants_g, pants_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 0, 30, 16, 2, shoe_r, shoe_g, shoe_b, OPAQUE_ALPHA);

    fill_skin_rect(out, 20, 48, 4, 4, pants_r, pants_g, pants_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 24, 48, 4, 4, shoe_r, shoe_g, shoe_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 16, 52, 16, 10, pants_r, pants_g, pants_b, OPAQUE_ALPHA);
    fill_skin_rect(out, 16, 62, 16, 2, shoe_r, shoe_g, shoe_b, OPAQUE_ALPHA);
}

fn normalize_java_skin_for_bedrock(src_rgba: const u8[:], width: i32, height: i32, out: u8[>..]&) -> bool {
    return normalize_java_skin_rgba(src_rgba, width, height, out);
}

fn encode_skin_png(rgba64: const u8[:], out_png: u8[>..]&) -> bool {
    if rgba64.len != JAVA_SKIN_BYTES { return false; }
    return net::png_encode_rgba(rgba64, JAVA_SKIN_DIM, JAVA_SKIN_DIM, out_png);
}
