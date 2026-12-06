// Bit-exact Vanilla Java 26.3 LegacyRandomSource / java.util.Random 48-bit LCG.
//
// Public invariants:
// - `state = (state * 0x5DEECE66D + 0xB) & 0xFFFFFFFFFFFF` (exact 48-bit Java LCG).
// - `next_int(r, bound)` returns `0` for `bound <= 0` and uses exact Java rejection sampling for non-powers of 2.
// - Core-layer module: zero internal imports so `world`, `entity`, `protocol`, and `server` can share `World.java_rng`.
namespace java_rng;

import std;

const JAVA_LCG_MULT: u64 = 0x5DEECE66D;
const JAVA_LCG_ADD:  u64 = 0xB;
const JAVA_LCG_MASK: u64 = 0xFFFFFFFFFFFF;

// Deterministic 48-bit Java LCG (bit-exact with java.util.Random / LegacyRandomSource).
struct JavaRng {
    state: u64 = 0,
}

fn from_seed(seed: i64) -> JavaRng {
    let raw = (seed as! u64) ^ JAVA_LCG_MULT;
    return JavaRng { state: raw & JAVA_LCG_MASK };
}

fn next(r: JavaRng&, bits: i32) -> i32 {
    r.state = (r.state * JAVA_LCG_MULT + JAVA_LCG_ADD) & JAVA_LCG_MASK;
    let shift = (48 - bits) as u64;
    return (r.state >> shift) as! i32;
}

fn next_int(r: JavaRng&, bound: i32) -> i32 {
    if bound <= 0 { return 0; }
    let b64: i64 = bound;
    if (bound & (bound - 1)) == 0 {
        let n: i64 = next(r, 31);
        return ((b64 * n) >> 31) as! i32;
    }
    while true {
        let bits: i64 = next(r, 31);
        let val:  i64 = bits % b64;
        if bits - val + (b64 - 1) <= 2147483647 {
            return val as! i32;
        }
    }
    return 0;
}

fn next_float(r: JavaRng&) -> f32 {
    let n: f32 = next(r, 24);
    return n / 16777216.0;
}

fn next_bool(r: JavaRng&) -> bool {
    return next(r, 1) != 0;
}
