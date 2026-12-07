// SkinBridge shared constants, bounded FIFO texture cache, and SHA-256 key helpers.
//
// Invariants:
// - `SkinCache` is strictly bounded to `MAX_CACHE_ENTRIES` (256) via FIFO eviction, with inline
//   caps `CACHE_SHA_MAX` (64 B) and `CACHE_TEX_MAX` (1024 B) so cache memory never grows unboundedly.
// - `cache_lookup` returns -1 when absent; `cache_store` updates existing SHA-256 entries in place
//   and skips caching oversized entries (> CACHE_SHA_MAX / CACHE_TEX_MAX) instead of truncating.
namespace skinbridge;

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
    if sha256.len == 0 || sha256.len > CACHE_SHA_MAX || value.len > CACHE_TEX_MAX || sig.len > CACHE_TEX_MAX {
        return;
    }
    let idx = cache_lookup(c, sha256);
    var e = CachedSkin {};
    for i in sha256.len { e.sha256.push(sha256[i]); }
    for i in value.len { e.value.push(value[i]); }
    for i in sig.len { e.signature.push(sig[i]); }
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

fn cache_key(rgba: const u8[:], out_hex: u8[>..]&) {
    net::sha256_hex(rgba, out_hex);
}
