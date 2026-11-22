// Cross-edition skin bridge: normalizes 64x32/64x64/128x128/256x256 RGBA skins
// to Java-compatible 64x64 RGBA with UV base-layer alpha sanitization and SHA-256 caching.
namespace skinbridge;

import std;
import core.net;

const JAVA_SKIN_DIM:   i32 = 64;
const JAVA_SKIN_BYTES: i64 = 16384; // 64 * 64 * 4

// Normalize arbitrary Bedrock RGBA skin dimensions (64x32, 64x64, 128x128, 256x256)
// into a 64x64 RGBA buffer with opaque base-layer UV alpha sanitization.
fn compress_bedrock_skin_rgba(src: const u8[:], width: i32, height: i32, out: u8[>..]&) -> bool {
    if width <= 0 || height <= 0 { return false; }
    let expected = (width as i64) * height * 4;
    if src.len != expected { return false; }

    for y in JAVA_SKIN_DIM {
        for x in JAVA_SKIN_DIM {
            let sy = if height == 32 && y >= 32 { y - 32 } else { (y * height) / JAVA_SKIN_DIM };
            let sx = (x * width) / JAVA_SKIN_DIM;
            let idx = ((sy as i64) * width + sx) * 4;
            let r = src[idx];
            let g = src[idx + 1];
            let b = src[idx + 2];
            var a = src[idx + 3];
            // Sanitize base head/torso UV regions so Java clients never render black holes
            if y < 16 && x >= 8 && x < 24 {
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

// Encode a normalized 64x64 RGBA skin buffer to a valid standard PNG byte stream.
fn encode_skin_png(rgba64: const u8[:], out_png: u8[>..]&) -> bool {
    return net::png_encode_rgba(rgba64, JAVA_SKIN_DIM, JAVA_SKIN_DIM, out_png);
}
