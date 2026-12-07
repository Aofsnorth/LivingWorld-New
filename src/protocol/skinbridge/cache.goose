// SkinBridge shared constants, bounded FIFO texture cache, and SHA-256 key helpers.
//
// Invariants:
// - `SkinCache` is strictly bounded to `MAX_CACHE_ENTRIES` (256) with TTL expiry
//   (`SBC_CACHE_TTL_NS`, 1 hour) and FIFO eviction fallback, plus inline caps
//   `CACHE_SHA_MAX` (64 B) and `CACHE_TEX_MAX` (1024 B) so cache memory stays bounded.
// - `cache_lookup` returns -1 when absent, invalid, or expired; `cache_store` updates
//   existing SHA-256 entries in place and skips empty-value or oversized entries instead of truncating.
namespace skinbridge;

import std;
import core.net;

const JAVA_SKIN_DIM:       i32         = 64;
const LEGACY_SKIN_HEIGHT:  i32         = 32;
const RGBA_CHANNELS:       i64         = 4;
const JAVA_SKIN_BYTES:     i64         = 16384; // 64 * 64 * 4
const LEGACY_SKIN_BYTES:   i64         = 8192;  // 64 * 32 * 4
const OPAQUE_ALPHA:        u8          = 255;
const MAX_SKIN_DIM:        i32         = 1024;
const MAX_CACHE_ENTRIES:   i64         = 256;
const CACHE_SHA_MAX:       i64         = 64;
const CACHE_TEX_MAX:       i64         = 1024;
const MINESKIN_TIMEOUT_MS: i32         = 15000;
const HTTP_STATUS_OK:      i32         = 200;
const HTTP_STATUS_CREATED: i32         = 201;
const MINESKIN_BOUNDARY:   const u8[:] = "----LivingWorldSkinBridge7f9a2b";
const SBC_CACHE_TTL_NS:    i64         = 3600000000000; // 1 hour

struct CachedSkin {
    sha256:    u8[..64]   = "",
    value:     u8[..1024] = "",
    signature: u8[..1024] = "",
    stored_ns: i64        = 0,
}

root struct SkinCache {
    entries: CachedSkin[>..] = [],
}

var g_cache: SkinCache = SkinCache {};

fn sbc_is_expired(stored_ns: i64, now_ns: i64) -> bool {
    if stored_ns <= 0 { return false; }
    return now_ns < stored_ns || (now_ns - stored_ns) >= SBC_CACHE_TTL_NS;
}

fn sbc_find_slot(c: SkinCache&, sha256: const u8[:]) -> i64 {
    for i in c.entries.len {
        if c.entries[i].sha256 == sha256 { return i; }
    }
    return -1;
}

fn sbc_find_expired_slot(c: SkinCache&, now_ns: i64) -> i64 {
    for i in c.entries.len {
        if sbc_is_expired(c.entries[i].stored_ns, now_ns) { return i; }
    }
    return -1;
}

fn cache_lookup(c: SkinCache&, sha256: const u8[:]) -> i64 {
    if sha256.len == 0 || sha256.len > CACHE_SHA_MAX { return -1; }
    let idx = sbc_find_slot(c, sha256);
    if idx < 0 { return -1; }
    if sbc_is_expired(c.entries[idx].stored_ns, clock_ns()) { return -1; }
    return idx;
}

fn cache_store(c: SkinCache&, sha256: const u8[:], value: const u8[:], sig: const u8[:]) {
    if sha256.len == 0 || sha256.len > CACHE_SHA_MAX || value.len == 0 || value.len > CACHE_TEX_MAX || sig.len > CACHE_TEX_MAX {
        return;
    }
    let now_ns = clock_ns();
    let idx = sbc_find_slot(c, sha256);
    var e = CachedSkin { stored_ns: now_ns };
    for i in sha256.len { e.sha256.push(sha256[i]); }
    for i in value.len { e.value.push(value[i]); }
    for i in sig.len { e.signature.push(sig[i]); }
    if idx >= 0 {
        c.entries[idx] = e;
    } else if c.entries.len >= MAX_CACHE_ENTRIES {
        let exp_idx = sbc_find_expired_slot(c, now_ns);
        if exp_idx >= 0 {
            c.entries[exp_idx] = e;
        } else if c.entries.len > 0 {
            // Bounded FIFO eviction to prevent unbounded data-stack growth.
            for i in c.entries.len - 1 {
                c.entries[i] = c.entries[i + 1];
            }
            c.entries[c.entries.len - 1] = e;
        }
    } else {
        c.entries.push(e);
    }
}

fn bedrock_skin_arm_size(slim: bool) -> const u8[:] {
    return if slim { "slim" } else { "wide" };
}

fn cache_key(rgba: const u8[:], out_hex: u8[>..]&) {
    out_hex.clear();
    net::sha256_hex(rgba, out_hex);
}
