// Exact Java 26.3 Worldgen RNG primitives:
// - RandomSupport (Stafford13, 128-bit seed upgrade, RFC 1321 MD5 seedFromHashOf)
// - Xoroshiro128++ / XoroshiroRandomSource + MD5-based XoroshiroPositionalRandomFactory
// - LegacyRandomSource (48-bit Java LCG) + LegacyPositionalRandomFactory
//
// Public invariants:
// - Bit-exact pure-Goose Java 26.3 RNGs (zero external FFI, zero global mutable state); identical seeds and
//   call sequences always yield identical outputs across platforms.
namespace worldgen;

import std;
import math;

const GOLDEN_RATIO_64: u64 = 0x9E3779B97F4A7C15;
const SILVER_RATIO_64: u64 = 0x6A09E667F3BCC909;
const LCG_MULTIPLIER:  u64 = 25214903917;
const LCG_INCREMENT:   u64 = 11;
const LCG_MASK:        u64 = 281474976710655;

const FLOAT_UNIT:  f32 = 5.9604645e-8;
const DOUBLE_UNIT: f64 = 1.1102230246251565e-16;

struct Seed128 {
    lo: u64 = 0,
    hi: u64 = 0,
}

struct XoroshiroRandom {
    lo:            u64  = 0,
    hi:            u64  = 0,
    has_gaussian:  bool = false,
    next_gaussian: f64  = 0.0,
}

struct XoroshiroPositionalFactory {
    seed_lo: u64 = 0,
    seed_hi: u64 = 0,
}

struct LegacyRandom {
    seed:          u64  = 0,
    has_gaussian:  bool = false,
    next_gaussian: f64  = 0.0,
}

struct LegacyPositionalFactory {
    seed: i64 = 0,
}

// --- Pure-Goose RFC 1321 MD5 (for Xoroshiro PositionalRandomFactory.fromHashOf) ---

const MD5_S: u32[64] = [
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
];

const MD5_K: u32[64] = [
    0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee,
    0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
    0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be,
    0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
    0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa,
    0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
    0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed,
    0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
    0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c,
    0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
    0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05,
    0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
    0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039,
    0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
    0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1,
    0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
];

fn rotl32(x: u32, s: u32) -> u32 {
    return (x << s) | (x >> (32 - s));
}

fn rotl64(x: u64, k: u64) -> u64 {
    return (x << k) | (x >> (64 - k));
}

fn md5_128(data: const u8[:]) -> u8[16] {
    var msg: u8[>..] = [];
    for i in data.len { msg.push(data[i]); }
    let orig_bits = (data.len as u64) * 8;
    msg.push(0x80);
    while (msg.len % 64) != 56 { msg.push(0); }
    for i in 8 { msg.push(((orig_bits >> ((i * 8) as u64)) & 0xFF) as u8); }

    var a0: u32 = 0x67452301;
    var b0: u32 = 0xefcdab89;
    var c0: u32 = 0x98badcfe;
    var d0: u32 = 0x10325476;

    var off: i64 = 0;
    while off < msg.len {
        var m: u32[16] = [0; 16];
        for j in 16 {
            let p = off + j * 4;
            m[j] = msg[p] | ((msg[p + 1] as u32) << 8) |
                   ((msg[p + 2] as u32) << 16) | ((msg[p + 3] as u32) << 24);
        }
        var a = a0;
        var b = b0;
        var c = c0;
        var d = d0;
        for i in 64 {
            var f: u32 = 0;
            var g: i64 = 0;
            if i < 16 {
                f = (b & c) | ((~b) & d);
                g = i;
            } else if i < 32 {
                f = (d & b) | ((~d) & c);
                g = (5 * i + 1) % 16;
            } else if i < 48 {
                f = b ^ c ^ d;
                g = (3 * i + 5) % 16;
            } else {
                f = c ^ (b | (~d));
                g = (7 * i) % 16;
            }
            let tmp = d;
            d = c;
            c = b;
            b = b + rotl32(a + f + MD5_K[i] + m[g], MD5_S[i]);
            a = tmp;
        }
        a0 = a0 + a;
        b0 = b0 + b;
        c0 = c0 + c;
        d0 = d0 + d;
        off += 64;
    }

    var out: u8[16] = [0; 16];
    let words: u32[4] = [a0, b0, c0, d0];
    for w in 4 {
        let v = words[w];
        out[w * 4] = (v & 0xFF) as u8;
        out[w * 4 + 1] = ((v >> 8) & 0xFF) as u8;
        out[w * 4 + 2] = ((v >> 16) & 0xFF) as u8;
        out[w * 4 + 3] = ((v >> 24) & 0xFF) as u8;
    }
    return out;
}

fn read_be_u64(b: const u8[:], off: i64) -> u64 {
    return ((b[off] as u64) << 56) | ((b[off + 1] as u64) << 48) |
           ((b[off + 2] as u64) << 40) | ((b[off + 3] as u64) << 32) |
           ((b[off + 4] as u64) << 24) | ((b[off + 5] as u64) << 16) |
           ((b[off + 6] as u64) << 8) | b[off + 7];
}

// --- RandomSupport ---

fn mix_stafford13(z: u64) -> u64 {
    var x = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    x = (x ^ (x >> 27)) * 0x94D049BB133111EB;
    return x ^ (x >> 31);
}

fn upgrade_seed_to_128bit_unmixed(seed: i64) -> Seed128 {
    let lo = (seed as! u64) ^ SILVER_RATIO_64;
    let hi = lo + GOLDEN_RATIO_64;
    return Seed128 { lo: lo, hi: hi };
}

fn upgrade_seed_to_128bit(seed: i64) -> Seed128 {
    let u = upgrade_seed_to_128bit_unmixed(seed);
    return Seed128 { lo: mix_stafford13(u.lo), hi: mix_stafford13(u.hi) };
}

fn seed_from_hash_of(name: const u8[:]) -> Seed128 {
    let d = md5_128(name);
    return Seed128 { lo: read_be_u64(d, 0), hi: read_be_u64(d, 8) };
}

// Exact Mth.getSeed(int x, int y, int z): (long)(x * 3129871) uses 32-bit wrapping int mul!
fn get_seed_xyz(x: i32, y: i32, z: i32) -> i64 {
    let x32 = ((x as! u32) * 3129871) as! i32;
    let ux = x32 as! u64;
    let uy = y as! u64;
    let uz = z as! u64;
    var l = ux ^ (uz * 116129781) ^ uy;
    l = l * l * 42317861 + l * 11;
    return (l as! i64) >> 16;
}

// --- Xoroshiro128++ / XoroshiroRandomSource ---

fn xoroshiro_from_128(lo: u64, hi: u64) -> XoroshiroRandom {
    if (lo | hi) == 0 {
        return XoroshiroRandom { lo: GOLDEN_RATIO_64, hi: SILVER_RATIO_64 };
    }
    return XoroshiroRandom { lo: lo, hi: hi };
}

fn xoroshiro_from_seed(seed: i64) -> XoroshiroRandom {
    let s = upgrade_seed_to_128bit(seed);
    return xoroshiro_from_128(s.lo, s.hi);
}

fn xoroshiro_next_u64(r: XoroshiroRandom&) -> u64 {
    let s0 = r.lo;
    var s1 = r.hi;
    let res = rotl64(s0 + s1, 17) + s0;
    s1 = s1 ^ s0;
    r.lo = rotl64(s0, 49) ^ s1 ^ (s1 << 21);
    r.hi = rotl64(s1, 28);
    return res;
}

fn xoroshiro_next_long(r: XoroshiroRandom&) -> i64 {
    return xoroshiro_next_u64(r) as! i64;
}

fn xoroshiro_next_bits(r: XoroshiroRandom&, bits: i32) -> u64 {
    return xoroshiro_next_u64(r) >> ((64 - bits) as u64);
}

fn xoroshiro_next_int(r: XoroshiroRandom&) -> i32 {
    return (xoroshiro_next_u64(r) & 0xFFFFFFFF) as! i32;
}

fn xoroshiro_next_int_bound(r: XoroshiroRandom&, bound: i32) -> i32 {
    assert(bound > 0);
    let ub = bound as u64;
    let ub32 = bound as u32;
    var l = (xoroshiro_next_int(r) as! u32) as u64;
    var m = l * ub;
    var lo = m & 0xFFFFFFFF;
    if lo < ub {
        let thresh = ((0 - ub32) % ub32) as u64;
        while lo < thresh {
            l = xoroshiro_next_int(r) as! u32;
            m = l * ub;
            lo = m & 0xFFFFFFFF;
        }
    }
    return (m >> 32) as i32;
}

fn xoroshiro_next_boolean(r: XoroshiroRandom&) -> bool {
    return (xoroshiro_next_u64(r) & 1) != 0;
}

fn xoroshiro_next_float(r: XoroshiroRandom&) -> f32 {
    return xoroshiro_next_bits(r, 24) * FLOAT_UNIT;
}

fn xoroshiro_next_double(r: XoroshiroRandom&) -> f64 {
    return xoroshiro_next_bits(r, 53) * DOUBLE_UNIT;
}

fn xoroshiro_next_gaussian(r: XoroshiroRandom&) -> f64 {
    if r.has_gaussian {
        r.has_gaussian = false;
        return r.next_gaussian;
    }
    while true {
        let v1 = 2.0 * xoroshiro_next_double(r) - 1.0;
        let v2 = 2.0 * xoroshiro_next_double(r) - 1.0;
        let s = v1 * v1 + v2 * v2;
        if s < 1.0 && s != 0.0 {
            let mult = sqrt(-2.0 * log(s) / s);
            r.next_gaussian = v2 * mult;
            r.has_gaussian = true;
            return v1 * mult;
        }
    }
    return 0.0;
}

fn xoroshiro_consume(r: XoroshiroRandom&, count: i32) {
    var i: i32 = 0;
    while i < count {
        let _ = xoroshiro_next_u64(r);
        i++;
    }
}

fn xoroshiro_fork(r: XoroshiroRandom&) -> XoroshiroRandom {
    let lo = xoroshiro_next_u64(r);
    let hi = xoroshiro_next_u64(r);
    return xoroshiro_from_128(lo, hi);
}

fn xoroshiro_fork_positional(r: XoroshiroRandom&) -> XoroshiroPositionalFactory {
    let lo = xoroshiro_next_u64(r);
    let hi = xoroshiro_next_u64(r);
    return XoroshiroPositionalFactory { seed_lo: lo, seed_hi: hi };
}

fn xoroshiro_pos_at(f: XoroshiroPositionalFactory, x: i32, y: i32, z: i32) -> XoroshiroRandom {
    let l = get_seed_xyz(x, y, z) as! u64;
    return xoroshiro_from_128(l ^ f.seed_lo, f.seed_hi);
}

fn xoroshiro_pos_from_hash(f: XoroshiroPositionalFactory, name: const u8[:]) -> XoroshiroRandom {
    let h = seed_from_hash_of(name);
    return xoroshiro_from_128(h.lo ^ f.seed_lo, h.hi ^ f.seed_hi);
}

fn xoroshiro_pos_from_seed(f: XoroshiroPositionalFactory, seed: i64) -> XoroshiroRandom {
    let us = seed as! u64;
    return xoroshiro_from_128(us ^ f.seed_lo, us ^ f.seed_hi);
}

// --- LegacyRandomSource (48-bit Java LCG) ---

fn legacy_from_seed(seed: i64) -> LegacyRandom {
    return LegacyRandom { seed: ((seed as! u64) ^ LCG_MULTIPLIER) & LCG_MASK };
}

fn legacy_next(r: LegacyRandom&, bits: i32) -> i32 {
    r.seed = (r.seed * LCG_MULTIPLIER + LCG_INCREMENT) & LCG_MASK;
    return (r.seed >> ((48 - bits) as u64)) as! i32;
}

fn legacy_next_int(r: LegacyRandom&) -> i32 {
    return legacy_next(r, 32);
}

fn legacy_next_int_bound(r: LegacyRandom&, bound: i32) -> i32 {
    assert(bound > 0);
    if (bound & (bound - 1)) == 0 {
        return (((bound as i64) * legacy_next(r, 31)) >> 31) as i32;
    }
    while true {
        let bits = legacy_next(r, 31);
        let val = bits % bound;
        if (bits as i64) - (val as i64) + ((bound as i64) - 1) <= 2147483647 {
            return val;
        }
    }
    return 0;
}

fn legacy_next_long(r: LegacyRandom&) -> i64 {
    let hi = legacy_next(r, 32) as! u64;
    let lo = legacy_next(r, 32) as! u64;
    return ((hi << 32) + lo) as! i64;
}

fn legacy_next_boolean(r: LegacyRandom&) -> bool {
    return legacy_next(r, 1) != 0;
}

fn legacy_next_float(r: LegacyRandom&) -> f32 {
    return legacy_next(r, 24) * FLOAT_UNIT;
}

fn legacy_next_double(r: LegacyRandom&) -> f64 {
    let hi = legacy_next(r, 26) as i64;
    let lo = legacy_next(r, 27) as i64;
    return ((hi << 27) + lo) * DOUBLE_UNIT;
}

fn legacy_next_gaussian(r: LegacyRandom&) -> f64 {
    if r.has_gaussian {
        r.has_gaussian = false;
        return r.next_gaussian;
    }
    while true {
        let v1 = 2.0 * legacy_next_double(r) - 1.0;
        let v2 = 2.0 * legacy_next_double(r) - 1.0;
        let s = v1 * v1 + v2 * v2;
        if s < 1.0 && s != 0.0 {
            let mult = sqrt(-2.0 * log(s) / s);
            r.next_gaussian = v2 * mult;
            r.has_gaussian = true;
            return v1 * mult;
        }
    }
    return 0.0;
}

fn legacy_consume(r: LegacyRandom&, count: i32) {
    var i: i32 = 0;
    while i < count {
        let _ = legacy_next(r, 32);
        i++;
    }
}

fn legacy_fork(r: LegacyRandom&) -> LegacyRandom {
    return legacy_from_seed(legacy_next_long(r));
}

fn legacy_fork_positional(r: LegacyRandom&) -> LegacyPositionalFactory {
    return LegacyPositionalFactory { seed: legacy_next_long(r) };
}

fn legacy_pos_at(f: LegacyPositionalFactory, x: i32, y: i32, z: i32) -> LegacyRandom {
    let l = get_seed_xyz(x, y, z) as! u64;
    return legacy_from_seed((l ^ (f.seed as! u64)) as! i64);
}

fn java_string_hash_code(s: const u8[:]) -> i32 {
    var h: u32 = 0;
    for i in s.len {
        h = h * 31 + s[i];
    }
    return h as! i32;
}

fn legacy_pos_from_hash(f: LegacyPositionalFactory, name: const u8[:]) -> LegacyRandom {
    let h = java_string_hash_code(name) as! u64;
    return legacy_from_seed((h ^ (f.seed as! u64)) as! i64);
}

fn legacy_pos_from_seed(f: LegacyPositionalFactory, seed: i64) -> LegacyRandom {
    return legacy_from_seed(((seed as! u64) ^ (f.seed as! u64)) as! i64);
}
