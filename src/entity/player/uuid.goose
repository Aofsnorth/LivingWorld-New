// RFC 1321 MD5 and Minecraft offline UUID v3 generation/formatting.
namespace player;

import std;
import binary;

// --- RFC 1321 MD5 (self-contained pure Goose, zero external dependencies) ---

const MD5_S: i32[64] = [
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
];

const MD5_K: u32[64] = [
    0xD76AA478, 0xE8C7B756, 0x242070DB, 0xC1BDCEEE,
    0xF57C0FAF, 0x4787C62A, 0xA8304613, 0xFD469501,
    0x698098D8, 0x8B44F7AF, 0xFFFF5BB1, 0x895CD7BE,
    0x6B901122, 0xFD987193, 0xA679438E, 0x49B40821,
    0xF61E2562, 0xC040B340, 0x265E5A51, 0xE9B6C7AA,
    0xD62F105D, 0x02441453, 0xD8A1E681, 0xE7D3FBC8,
    0x21E1CDE6, 0xC33707D6, 0xF4D50D87, 0x455A14ED,
    0xA9E3E905, 0xFCEFA3F8, 0x676F02D9, 0x8D2A4C8A,
    0xFFFA3942, 0x8771F681, 0x6D9D6122, 0xFDE5380C,
    0xA4BEEA44, 0x4BDECFA9, 0xF6BB4B60, 0xBEBFBC70,
    0x289B7EC6, 0xEAA127FA, 0xD4EF3085, 0x04881D05,
    0xD9D4D039, 0xE6DB99E5, 0x1FA27CF8, 0xC4AC5665,
    0xF4292244, 0x432AFF97, 0xAB9423A7, 0xFC93A039,
    0x655B59C3, 0x8F0CCC92, 0xFFEFF47D, 0x85845DD1,
    0x6FA87E4F, 0xFE2CE6E0, 0xA3014314, 0x4E0811A1,
    0xF7537E82, 0xBD3AF235, 0x2AD7D2BB, 0xEB86D391,
];

fn md5_add32(x: u32, y: u32) -> u32 {
    return (((x as u64) + y) & 0xFFFFFFFF) as u32;
}

fn md5(data: const u8[:]) -> u8[16] {
    var msg: u8[>..] = [];
    msg.append(data);
    msg.push(0x80);
    while (msg.len % 64) != 56 {
        msg.push(0x00);
    }
    let bit_len: u64 = (data.len as u64) * 8;
    for i in 8 {
        msg.push(((bit_len >> (i * 8)) & 0xFF) as u8);
    }

    var a0: u32 = 0x67452301;
    var b0: u32 = 0xEFCDAB89;
    var c0: u32 = 0x98BADCFE;
    var d0: u32 = 0x10325476;

    var off: i64 = 0;
    while off + 64 <= msg.len {
        var m: u32[16] = [0; 16];
        for j in 16 {
            let p0 = off + j * 4;
            let p1 = p0 + 1;
            let p2 = p0 + 2;
            let p3 = p0 + 3;
            if p0 >= 0 && p1 >= 0 && p2 >= 0 && p3 >= 0 && p0 < msg.len && p1 < msg.len && p2 < msg.len && p3 < msg.len {
                m[j] = msg[p0]
                     | ((msg[p1] as u32) << 8)
                     | ((msg[p2] as u32) << 16)
                     | ((msg[p3] as u32) << 24);
            }
        }

        var a = a0;
        var b = b0;
        var c = c0;
        var d = d0;

        for i in 64 {
            var f: u32 = 0;
            var g: i64 = 0;
            if i < 16 {
                f = (b & c) | ((b ^ 0xFFFFFFFF) & d);
                g = i;
            } else if i < 32 {
                f = (d & b) | ((d ^ 0xFFFFFFFF) & c);
                g = (5 * i + 1) % 16;
            } else if i < 48 {
                f = b ^ c ^ d;
                g = (3 * i + 5) % 16;
            } else {
                f = c ^ (b | (d ^ 0xFFFFFFFF));
                g = (7 * i) % 16;
            }
            let sum = md5_add32(md5_add32(a, f), md5_add32(MD5_K[i], m[g]));
            let tmp = d;
            d = c;
            c = b;
            b = md5_add32(b, rotl(sum, MD5_S[i]));
            a = tmp;
        }

        a0 = md5_add32(a0, a);
        b0 = md5_add32(b0, b);
        c0 = md5_add32(c0, c);
        d0 = md5_add32(d0, d);
        off += 64;
    }

    var out: u8[16] = [0; 16];
    let words: u32[4] = [a0, b0, c0, d0];
    for w in 4 {
        out[w * 4] = (words[w] & 0xFF) as u8;
        out[w * 4 + 1] = ((words[w] >> 8) & 0xFF) as u8;
        out[w * 4 + 2] = ((words[w] >> 16) & 0xFF) as u8;
        out[w * 4 + 3] = ((words[w] >> 24) & 0xFF) as u8;
    }
    return out;
}

// Genuine vanilla Minecraft offline UUID v3: MD5("OfflinePlayer:" + username) with RFC 4122 v3/variant bits.
fn offline_uuid(username: const u8[:]) -> u8[16] {
    var seed: u8[>..] = [];
    seed.append("OfflinePlayer:");
    seed.append(username);
    var d = md5(seed);
    d[6] = (d[6] & 0x0F) | 0x30;
    d[8] = (d[8] & 0x3F) | 0x80;
    return d;
}

fn format_uuid(u: const u8[16], out: u8[>..]&) {
    let hex: u8[16] = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c', 'd', 'e', 'f'];
    for i in 16 {
        if i == 4 || i == 6 || i == 8 || i == 10 {
            out.push('-');
        }
        out.push(hex[((u[i] >> 4) & 0x0F) as i64]);
        out.push(hex[(u[i] & 0x0F) as i64]);
    }
}
