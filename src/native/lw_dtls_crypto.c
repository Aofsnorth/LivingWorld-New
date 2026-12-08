/*
 * LivingWorld Native DTLS 1.2 + SCTP Crypto Shim (lw_dtls_crypto.c)
 *
 * Self-contained portable C99 implementations (zero external dependencies) for
 * pure-Goose NetherNet DTLS 1.2 (TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256, 0xC02B)
 * and RFC 4960 SCTP:
 *   - OS CSPRNG random bytes (lw_random_bytes, lw_random_bytes_checked)
 *   - Castagnoli CRC-32C, poly 0x82F63B78 (lw_crc32c, lw_crc32c_sctp_packet)
 *   - RFC 2104 HMAC-SHA256 (lw_hmac_sha256)
 *   - RFC 5246 s5 TLS 1.2 PRF P_SHA256 (lw_tls12_prf_sha256)
 *   - NIST SP 800-38D AES-128-GCM encrypt/decrypt (lw_aes128_gcm_encrypt/decrypt)
 *   - RFC 5288 + RFC 6347 DTLS 1.2 AES-128-GCM record framing (lw_dtls12_record_encrypt/decrypt)
 */

#include "goose.h"
#include "lw_crypto_ct.h"
#include <stdlib.h>

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_csl_u8;

/* ==================== OS CSPRNG ==================== */

bool dtls_csprng_fill(uint8_t *buf, size_t len) {
    return lw_os_csprng_fill(buf, len);
}

#define DTLS_RANDOM_CHUNK_BYTES 4096
#define DTLS_RANDOM_MAX_BYTES   (16 * 1024 * 1024)

bool lw_random_bytes_checked(int64_t n, gs_rref out) {
    if (n == 0) return true;
    if (n < 0 || n > DTLS_RANDOM_MAX_BYTES) return false;
    uint8_t buf[DTLS_RANDOM_CHUNK_BYTES];
    int64_t rem = n;
    while (rem > 0) {
        size_t chunk = rem > DTLS_RANDOM_CHUNK_BYTES ? DTLS_RANDOM_CHUNK_BYTES : (size_t)rem;
        if (!dtls_csprng_fill(buf, chunk)) {
            lw_secure_zero(buf, sizeof(buf));
            return false;
        }
        gs_bld_append(out, buf, chunk);
        rem -= (int64_t)chunk;
    }
    lw_secure_zero(buf, sizeof(buf));
    return true;
}

void lw_random_bytes(int64_t n, gs_rref out) {
    if (n <= 0) return;
    if (!lw_random_bytes_checked(n, out)) {
        abort();
    }
}

/* ==================== Castagnoli CRC-32C (RFC 4960 SCTP, Slicing-by-8) ==================== */

static uint32_t g_crc32c_slice8[8][256];
static lw_once_t g_crc32c_once = LW_ONCE_INIT;

static inline uint32_t dtls_load_le32(const uint8_t *p) {
    return (uint32_t)p[0]
         | ((uint32_t)p[1] << 8)
         | ((uint32_t)p[2] << 16)
         | ((uint32_t)p[3] << 24);
}

static inline void dtls_store_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static void dtls_crc32c_init_table(void) {
    for (uint32_t i = 0; i < 256u; i++) {
        uint32_t c = i;
        for (int b = 0; b < 8; b++) {
            c = (c >> 1) ^ (0x82F63B78u & (0u - (c & 1u)));
        }
        g_crc32c_slice8[0][i] = c;
    }
    for (int k = 1; k < 8; k++) {
        for (uint32_t i = 0; i < 256u; i++) {
            uint32_t prev = g_crc32c_slice8[k - 1][i];
            g_crc32c_slice8[k][i] = (prev >> 8) ^ g_crc32c_slice8[0][prev & 0xFFu];
        }
    }
}

static uint32_t dtls_crc32c_update(uint32_t crc, const uint8_t *p, int64_t n) {
    while (n >= 8) {
        uint32_t lo = dtls_load_le32(p) ^ crc;
        uint32_t hi = dtls_load_le32(p + 4);
        crc = g_crc32c_slice8[7][lo & 0xFFu]
            ^ g_crc32c_slice8[6][(lo >> 8) & 0xFFu]
            ^ g_crc32c_slice8[5][(lo >> 16) & 0xFFu]
            ^ g_crc32c_slice8[4][lo >> 24]
            ^ g_crc32c_slice8[3][hi & 0xFFu]
            ^ g_crc32c_slice8[2][(hi >> 8) & 0xFFu]
            ^ g_crc32c_slice8[1][(hi >> 16) & 0xFFu]
            ^ g_crc32c_slice8[0][hi >> 24];
        p += 8;
        n -= 8;
    }
    while (n > 0) {
        crc = g_crc32c_slice8[0][(crc ^ *p++) & 0xFFu] ^ (crc >> 8);
        n--;
    }
    return crc;
}

uint32_t lw_crc32c(lw_csl_u8 data) {
    if (data.len <= 0 || !data.data) return 0u;
    lw_call_once(&g_crc32c_once, dtls_crc32c_init_table);
    return ~dtls_crc32c_update(0xFFFFFFFFu, data.data, data.len);
}

uint32_t lw_crc32c_sctp_packet(lw_csl_u8 pkt) {
    if (pkt.len <= 0 || !pkt.data) return 0u;
    lw_call_once(&g_crc32c_once, dtls_crc32c_init_table);
    if (pkt.len < 12) {
        return ~dtls_crc32c_update(0xFFFFFFFFu, pkt.data, pkt.len);
    }
    static const uint8_t zero4[4] = { 0, 0, 0, 0 };
    uint32_t crc = dtls_crc32c_update(0xFFFFFFFFu, pkt.data, 8);
    crc = dtls_crc32c_update(crc, zero4, 4);
    crc = dtls_crc32c_update(crc, pkt.data + 12, pkt.len - 12);
    return ~crc;
}

/* ==================== RFC 2104 HMAC-SHA256 (delegated to lw_crypto.c SHA-256) ==================== */

typedef struct {
    lw_sha256_ctx inner;
    uint8_t opad[64];
} dtls_hmac_sha256_ctx;

static void dtls_hmac_sha256_init(dtls_hmac_sha256_ctx *hctx, const uint8_t *key, size_t key_len) {
    uint8_t k0[64];
    memset(k0, 0, sizeof(k0));
    if (key_len > 64) {
        lw_sha256_ctx kctx;
        lw_sha256_init(&kctx);
        lw_sha256_update(&kctx, key, key_len);
        lw_sha256_final(&kctx, k0);
    } else if (key_len > 0) {
        memcpy(k0, key, key_len);
    }

    uint8_t ipad[64];
    for (int i = 0; i < 64; i++) {
        ipad[i] = (uint8_t)(k0[i] ^ 0x36u);
        hctx->opad[i] = (uint8_t)(k0[i] ^ 0x5cu);
    }
    lw_sha256_init(&hctx->inner);
    lw_sha256_update(&hctx->inner, ipad, 64);
    lw_secure_zero(k0, sizeof(k0));
    lw_secure_zero(ipad, sizeof(ipad));
}

static void dtls_hmac_sha256_update(dtls_hmac_sha256_ctx *hctx, const uint8_t *data, size_t len) {
    lw_sha256_update(&hctx->inner, data, len);
}

static void dtls_hmac_sha256_final(dtls_hmac_sha256_ctx *hctx, uint8_t out[32]) {
    uint8_t inner_digest[32];
    lw_sha256_final(&hctx->inner, inner_digest);
    lw_sha256_ctx outer;
    lw_sha256_init(&outer);
    lw_sha256_update(&outer, hctx->opad, 64);
    lw_sha256_update(&outer, inner_digest, 32);
    lw_sha256_final(&outer, out);
    lw_secure_zero(inner_digest, sizeof(inner_digest));
    lw_secure_zero(hctx, sizeof(*hctx));
}

/* Upper bound preventing uint64_t bit-length overflow in SHA-256 (64 + 32 + label + seed) * 8 < 2^64. */
#define DTLS_SHA256_MAX_BYTES ((int64_t)(1ULL << 58))
#define DTLS_PRF_MAX_OUT_BYTES 256

void lw_hmac_sha256(lw_csl_u8 key, lw_csl_u8 data, gs_rref out) {
    if (key.len < 0 || key.len > DTLS_SHA256_MAX_BYTES ||
        data.len < 0 || data.len > DTLS_SHA256_MAX_BYTES) {
        return;
    }
    if ((key.len > 0 && !key.data) || (data.len > 0 && !data.data)) return;
    dtls_hmac_sha256_ctx hctx;
    dtls_hmac_sha256_init(&hctx, key.data, (size_t)key.len);
    if (data.len > 0) dtls_hmac_sha256_update(&hctx, data.data, (size_t)data.len);
    uint8_t mac[32];
    dtls_hmac_sha256_final(&hctx, mac);
    gs_bld_append(out, mac, 32);
    lw_secure_zero(mac, sizeof(mac));
}

/* ==================== RFC 5246 s5 TLS 1.2 PRF (P_SHA256) ==================== */

void lw_tls12_prf_sha256(lw_csl_u8 secret, lw_csl_u8 label, lw_csl_u8 seed, int64_t out_len, gs_rref out) {
    if (out_len <= 0 || out_len > DTLS_PRF_MAX_OUT_BYTES) return;
    if (secret.len < 0 || secret.len > DTLS_SHA256_MAX_BYTES ||
        label.len < 0 || label.len > DTLS_SHA256_MAX_BYTES ||
        seed.len < 0 || seed.len > DTLS_SHA256_MAX_BYTES) {
        return;
    }
    if ((secret.len > 0 && !secret.data) ||
        (label.len > 0 && !label.data) ||
        (seed.len > 0 && !seed.data)) {
        return;
    }

    uint8_t a_cur[32];
    dtls_hmac_sha256_ctx hctx;

    /* A(1) = HMAC_SHA256(secret, label || seed) */
    dtls_hmac_sha256_init(&hctx, secret.data, (size_t)secret.len);
    if (label.len > 0) dtls_hmac_sha256_update(&hctx, label.data, (size_t)label.len);
    if (seed.len > 0) dtls_hmac_sha256_update(&hctx, seed.data, (size_t)seed.len);
    dtls_hmac_sha256_final(&hctx, a_cur);

    uint8_t result[256];
    int64_t produced = 0;
    while (produced < out_len) {
        uint8_t block[32];
        /* P_hash block = HMAC_SHA256(secret, A(i) || label || seed) */
        dtls_hmac_sha256_init(&hctx, secret.data, (size_t)secret.len);
        dtls_hmac_sha256_update(&hctx, a_cur, 32);
        if (label.len > 0) dtls_hmac_sha256_update(&hctx, label.data, (size_t)label.len);
        if (seed.len > 0) dtls_hmac_sha256_update(&hctx, seed.data, (size_t)seed.len);
        dtls_hmac_sha256_final(&hctx, block);

        int64_t take = out_len - produced;
        if (take > 32) take = 32;
        memcpy(result + produced, block, (size_t)take);
        lw_secure_zero(block, sizeof(block));
        produced += take;

        if (produced < out_len) {
            /* A(i+1) = HMAC_SHA256(secret, A(i)) */
            dtls_hmac_sha256_init(&hctx, secret.data, (size_t)secret.len);
            dtls_hmac_sha256_update(&hctx, a_cur, 32);
            dtls_hmac_sha256_final(&hctx, a_cur);
        }
    }
    gs_bld_append(out, result, (size_t)out_len);
    lw_secure_zero(result, sizeof(result));
    lw_secure_zero(a_cur, sizeof(a_cur));
    lw_secure_zero(&hctx, sizeof(hctx));
}

/* ==================== NIST SP 800-38D AES-128-GCM (delegated to lw_crypto.c CT AES-128) ==================== */

static inline uint64_t dtls_load_be64(const uint8_t p[8]) {
    return ((uint64_t)p[0] << 56) | ((uint64_t)p[1] << 48) |
           ((uint64_t)p[2] << 40) | ((uint64_t)p[3] << 32) |
           ((uint64_t)p[4] << 24) | ((uint64_t)p[5] << 16) |
           ((uint64_t)p[6] << 8)  | (uint64_t)p[7];
}

static inline void dtls_store_be64(uint8_t p[8], uint64_t v) {
    p[0] = (uint8_t)(v >> 56); p[1] = (uint8_t)(v >> 48);
    p[2] = (uint8_t)(v >> 40); p[3] = (uint8_t)(v >> 32);
    p[4] = (uint8_t)(v >> 24); p[5] = (uint8_t)(v >> 16);
    p[6] = (uint8_t)(v >> 8);  p[7] = (uint8_t)v;
}

/* Branchless, tableless constant-time GF(2^128) GHASH per NIST SP 800-38D s6.3.
 * Uses 128-step bit-serial multiplication with unsigned bitmasks (0ULL - bit):
 * zero secret-dependent memory indexing and zero secret-dependent branches. */
typedef struct {
    uint64_t hh;
    uint64_t hl;
} dtls_ghash_ctx;

static void dtls_ghash_init(dtls_ghash_ctx *g, const uint8_t h[16]) {
    g->hh = dtls_load_be64(h);
    g->hl = dtls_load_be64(h + 8);
}

static void dtls_ghash_mul(const dtls_ghash_ctx *g, uint64_t *yh, uint64_t *yl) {
    uint64_t yhi = *yh;
    uint64_t ylo = *yl;
    uint64_t zh = 0ULL;
    uint64_t zl = 0ULL;
    uint64_t vh = g->hh;
    uint64_t vl = g->hl;

    for (int i = 0; i < 64; i++) {
        uint64_t bit = (yhi >> (63 - i)) & 1ULL;
        uint64_t mask = 0ULL - bit;
        zh ^= vh & mask;
        zl ^= vl & mask;
        uint64_t lsb = vl & 1ULL;
        vl = (vl >> 1) | (vh << 63);
        vh = (vh >> 1) ^ ((0ULL - lsb) & 0xE100000000000000ULL);
    }
    for (int i = 0; i < 64; i++) {
        uint64_t bit = (ylo >> (63 - i)) & 1ULL;
        uint64_t mask = 0ULL - bit;
        zh ^= vh & mask;
        zl ^= vl & mask;
        uint64_t lsb = vl & 1ULL;
        vl = (vl >> 1) | (vh << 63);
        vh = (vh >> 1) ^ ((0ULL - lsb) & 0xE100000000000000ULL);
    }
    *yh = zh;
    *yl = zl;
}

static void dtls_ghash_update(const dtls_ghash_ctx *g, uint64_t *yh, uint64_t *yl,
                              const uint8_t *data, int64_t len) {
    int64_t pos = 0;
    while (pos + 16 <= len) {
        *yh ^= dtls_load_be64(data + pos);
        *yl ^= dtls_load_be64(data + pos + 8);
        dtls_ghash_mul(g, yh, yl);
        pos += 16;
    }
    if (pos < len) {
        uint8_t tail[16];
        memset(tail, 0, sizeof(tail));
        memcpy(tail, data + pos, (size_t)(len - pos));
        *yh ^= dtls_load_be64(tail);
        *yl ^= dtls_load_be64(tail + 8);
        dtls_ghash_mul(g, yh, yl);
        lw_secure_zero(tail, sizeof(tail));
    }
}

#define DTLS_GCM_OUT_CHUNK 1536
/* NIST SP 800-38D s5.2.1.1: max plaintext/ciphertext = (2^32 - 2) * 16 bytes; max AAD = (2^61 - 1) bytes. */
#define DTLS_GCM_MAX_BYTES     68719476704LL
#define DTLS_GCM_MAX_AAD_BYTES 2305843009213693951LL

static void dtls_aes128_gcm_encrypt_core(const uint8_t key16[16], const uint8_t nonce12[12],
                                         const uint8_t *aad, int64_t aad_len,
                                         const uint8_t *plain, int64_t plain_len,
                                         const uint8_t *prefix, size_t prefix_len,
                                         gs_rref out) {
    uint8_t rk[176];
    lw_aes128_expand(key16, rk);

    uint8_t zero[16];
    memset(zero, 0, sizeof(zero));
    uint8_t h[16];
    lw_aes128_encrypt_block(rk, zero, h);

    dtls_ghash_ctx gctx;
    dtls_ghash_init(&gctx, h);

    uint8_t ctr[16];
    memcpy(ctr, nonce12, 12);
    ctr[12] = 0; ctr[13] = 0; ctr[14] = 0; ctr[15] = 1;

    uint8_t ej0[16];
    lw_aes128_encrypt_block(rk, ctr, ej0);

    uint64_t yh = 0ULL, yl = 0ULL;
    if (aad_len > 0) dtls_ghash_update(&gctx, &yh, &yl, aad, aad_len);

    uint8_t out_buf[DTLS_GCM_OUT_CHUNK];
    uint8_t ks[16];
    memset(ks, 0, sizeof(ks));
    size_t out_used = 0;
    if (prefix_len > 0) {
        memcpy(out_buf, prefix, prefix_len);
        out_used = prefix_len;
    }

    uint32_t ctr32 = 1u;
    int64_t pos = 0;
    while (pos + 16 <= plain_len) {
        if (out_used + 16 > DTLS_GCM_OUT_CHUNK) {
            gs_bld_append(out, out_buf, out_used);
            out_used = 0;
        }
        ctr32 += 1u;
        dtls_store_be32(ctr + 12, ctr32);
        lw_aes128_encrypt_block(rk, ctr, ks);
        uint64_t c0 = dtls_load_be64(plain + pos)     ^ dtls_load_be64(ks);
        uint64_t c1 = dtls_load_be64(plain + pos + 8) ^ dtls_load_be64(ks + 8);
        dtls_store_be64(out_buf + out_used,     c0);
        dtls_store_be64(out_buf + out_used + 8, c1);
        out_used += 16;
        yh ^= c0;
        yl ^= c1;
        dtls_ghash_mul(&gctx, &yh, &yl);
        pos += 16;
    }
    if (pos < plain_len) {
        size_t take = (size_t)(plain_len - pos);
        if (out_used + take > DTLS_GCM_OUT_CHUNK) {
            gs_bld_append(out, out_buf, out_used);
            out_used = 0;
        }
        ctr32 += 1u;
        dtls_store_be32(ctr + 12, ctr32);
        uint8_t tail[16];
        lw_aes128_encrypt_block(rk, ctr, ks);
        memset(tail, 0, sizeof(tail));
        for (size_t i = 0; i < take; i++) {
            uint8_t c = (uint8_t)(plain[pos + (int64_t)i] ^ ks[i]);
            tail[i] = c;
            out_buf[out_used + i] = c;
        }
        out_used += take;
        yh ^= dtls_load_be64(tail);
        yl ^= dtls_load_be64(tail + 8);
        dtls_ghash_mul(&gctx, &yh, &yl);
        lw_secure_zero(tail, sizeof(tail));
    }

    yh ^= (uint64_t)aad_len * 8ULL;
    yl ^= (uint64_t)plain_len * 8ULL;
    dtls_ghash_mul(&gctx, &yh, &yl);

    if (out_used + 16 > DTLS_GCM_OUT_CHUNK) {
        gs_bld_append(out, out_buf, out_used);
        out_used = 0;
    }
    dtls_store_be64(out_buf + out_used,     yh ^ dtls_load_be64(ej0));
    dtls_store_be64(out_buf + out_used + 8, yl ^ dtls_load_be64(ej0 + 8));
    out_used += 16;
    gs_bld_append(out, out_buf, out_used);

    lw_secure_zero(rk, sizeof(rk));
    lw_secure_zero(h, sizeof(h));
    lw_secure_zero(&gctx, sizeof(gctx));
    lw_secure_zero(ctr, sizeof(ctr));
    lw_secure_zero(ej0, sizeof(ej0));
    lw_secure_zero(ks, sizeof(ks));
    lw_secure_zero(out_buf, sizeof(out_buf));
}

static bool dtls_aes128_gcm_decrypt_core(const uint8_t key16[16], const uint8_t nonce12[12],
                                         const uint8_t *aad, int64_t aad_len,
                                         const uint8_t *cipher, int64_t cipher_len,
                                         const uint8_t tag_in[16], gs_rref out) {
    bool ok = false;
    uint8_t rk[176];
    lw_aes128_expand(key16, rk);

    uint8_t zero[16];
    memset(zero, 0, sizeof(zero));
    uint8_t h[16];
    lw_aes128_encrypt_block(rk, zero, h);

    dtls_ghash_ctx gctx;
    dtls_ghash_init(&gctx, h);

    uint8_t ctr[16];
    memcpy(ctr, nonce12, 12);
    ctr[12] = 0; ctr[13] = 0; ctr[14] = 0; ctr[15] = 1;

    uint8_t ej0[16];
    lw_aes128_encrypt_block(rk, ctr, ej0);

    uint64_t yh = 0ULL, yl = 0ULL;
    if (aad_len > 0) dtls_ghash_update(&gctx, &yh, &yl, aad, aad_len);
    if (cipher_len > 0) dtls_ghash_update(&gctx, &yh, &yl, cipher, cipher_len);

    yh ^= (uint64_t)aad_len * 8ULL;
    yl ^= (uint64_t)cipher_len * 8ULL;
    dtls_ghash_mul(&gctx, &yh, &yl);

    uint8_t exp_tag[16];
    dtls_store_be64(exp_tag,     yh ^ dtls_load_be64(ej0));
    dtls_store_be64(exp_tag + 8, yl ^ dtls_load_be64(ej0 + 8));

    uint8_t out_buf[DTLS_GCM_OUT_CHUNK];
    uint8_t ks[16];
    memset(ks, 0, sizeof(ks));

    if (!lw_ct_memeq(exp_tag, tag_in, 16)) {
        goto cleanup;
    }

    size_t out_used = 0;
    uint32_t ctr32 = 1u;
    int64_t pos = 0;
    while (pos + 16 <= cipher_len) {
        if (out_used + 16 > DTLS_GCM_OUT_CHUNK) {
            gs_bld_append(out, out_buf, out_used);
            out_used = 0;
        }
        ctr32 += 1u;
        dtls_store_be32(ctr + 12, ctr32);
        lw_aes128_encrypt_block(rk, ctr, ks);
        dtls_store_be64(out_buf + out_used,     dtls_load_be64(cipher + pos)     ^ dtls_load_be64(ks));
        dtls_store_be64(out_buf + out_used + 8, dtls_load_be64(cipher + pos + 8) ^ dtls_load_be64(ks + 8));
        out_used += 16;
        pos += 16;
    }
    if (pos < cipher_len) {
        size_t take = (size_t)(cipher_len - pos);
        if (out_used + take > DTLS_GCM_OUT_CHUNK) {
            gs_bld_append(out, out_buf, out_used);
            out_used = 0;
        }
        ctr32 += 1u;
        dtls_store_be32(ctr + 12, ctr32);
        lw_aes128_encrypt_block(rk, ctr, ks);
        for (size_t i = 0; i < take; i++) {
            out_buf[out_used + i] = (uint8_t)(cipher[pos + (int64_t)i] ^ ks[i]);
        }
        out_used += take;
    }
    if (out_used > 0) gs_bld_append(out, out_buf, out_used);
    ok = true;

cleanup:
    lw_secure_zero(rk, sizeof(rk));
    lw_secure_zero(h, sizeof(h));
    lw_secure_zero(&gctx, sizeof(gctx));
    lw_secure_zero(ctr, sizeof(ctr));
    lw_secure_zero(ej0, sizeof(ej0));
    lw_secure_zero(exp_tag, sizeof(exp_tag));
    lw_secure_zero(ks, sizeof(ks));
    lw_secure_zero(out_buf, sizeof(out_buf));
    return ok;
}

bool lw_aes128_gcm_encrypt(lw_csl_u8 key16, lw_csl_u8 nonce12, lw_csl_u8 aad, lw_csl_u8 plain, gs_rref out) {
    if (key16.len != 16 || !key16.data) return false;
    if (nonce12.len != 12 || !nonce12.data) return false;
    if (aad.len < 0 || aad.len > DTLS_GCM_MAX_AAD_BYTES || plain.len < 0 || plain.len > DTLS_GCM_MAX_BYTES) return false;
    if ((aad.len > 0 && !aad.data) || (plain.len > 0 && !plain.data)) return false;
    dtls_aes128_gcm_encrypt_core(key16.data, nonce12.data, aad.data, aad.len,
                                 plain.data, plain.len, NULL, 0, out);
    return true;
}

bool lw_aes128_gcm_decrypt(lw_csl_u8 key16, lw_csl_u8 nonce12, lw_csl_u8 aad, lw_csl_u8 cipher_and_tag, gs_rref out) {
    if (key16.len != 16 || !key16.data) return false;
    if (nonce12.len != 12 || !nonce12.data) return false;
    if (aad.len < 0 || aad.len > DTLS_GCM_MAX_AAD_BYTES || cipher_and_tag.len < 16) return false;
    if ((aad.len > 0 && !aad.data) || !cipher_and_tag.data) return false;

    int64_t cipher_len = cipher_and_tag.len - 16;
    if (cipher_len > DTLS_GCM_MAX_BYTES) return false;
    return dtls_aes128_gcm_decrypt_core(key16.data, nonce12.data, aad.data, aad.len,
                                        cipher_and_tag.data, cipher_len,
                                        cipher_and_tag.data + cipher_len, out);
}

/* Fused RFC 5288 + RFC 6347 s4.1.2.1 DTLS 1.2 AES-128-GCM record framing (zero intermediate buffers). */
bool lw_dtls12_record_encrypt(lw_csl_u8 key16, lw_csl_u8 iv4, uint8_t ct, uint16_t epoch, uint64_t seq,
                              lw_csl_u8 plain, gs_rref out) {
    if (key16.len != 16 || !key16.data) return false;
    if (iv4.len != 4 || !iv4.data) return false;
    if (seq >= (1ULL << 48)) return false;
    if (plain.len < 0 || plain.len > 16384) return false;
    if (plain.len > 0 && !plain.data) return false;

    uint8_t explicit_nonce[8];
    explicit_nonce[0] = (uint8_t)(epoch >> 8);
    explicit_nonce[1] = (uint8_t)(epoch & 0xFFu);
    explicit_nonce[2] = (uint8_t)((seq >> 40) & 0xFFu);
    explicit_nonce[3] = (uint8_t)((seq >> 32) & 0xFFu);
    explicit_nonce[4] = (uint8_t)((seq >> 24) & 0xFFu);
    explicit_nonce[5] = (uint8_t)((seq >> 16) & 0xFFu);
    explicit_nonce[6] = (uint8_t)((seq >> 8)  & 0xFFu);
    explicit_nonce[7] = (uint8_t)(seq & 0xFFu);

    uint8_t nonce[12];
    memcpy(nonce, iv4.data, 4);
    memcpy(nonce + 4, explicit_nonce, 8);

    uint8_t aad[13];
    memcpy(aad, explicit_nonce, 8);
    aad[8]  = ct;
    aad[9]  = 0xFEu;
    aad[10] = 0xFDu;
    aad[11] = (uint8_t)((plain.len >> 8) & 0xFF);
    aad[12] = (uint8_t)(plain.len & 0xFF);

    uint16_t frag_len = (uint16_t)(8 + plain.len + 16);
    uint8_t prefix[21];
    prefix[0]  = ct;
    prefix[1]  = 0xFEu;
    prefix[2]  = 0xFDu;
    memcpy(prefix + 3, explicit_nonce, 8);
    prefix[11] = (uint8_t)(frag_len >> 8);
    prefix[12] = (uint8_t)(frag_len & 0xFFu);
    memcpy(prefix + 13, explicit_nonce, 8);

    dtls_aes128_gcm_encrypt_core(key16.data, nonce, aad, 13,
                                 plain.data, plain.len, prefix, sizeof(prefix), out);
    lw_secure_zero(nonce, sizeof(nonce));
    lw_secure_zero(aad, sizeof(aad));
    lw_secure_zero(explicit_nonce, sizeof(explicit_nonce));
    lw_secure_zero(prefix, sizeof(prefix));
    return true;
}

bool lw_dtls12_record_decrypt(lw_csl_u8 key16, lw_csl_u8 iv4, uint8_t ct, uint8_t ver_maj, uint8_t ver_min,
                              uint16_t epoch, uint64_t seq, lw_csl_u8 frag, gs_rref plain_out) {
    if (key16.len != 16 || !key16.data) return false;
    if (iv4.len != 4 || !iv4.data) return false;
    if (seq >= (1ULL << 48)) return false;
    if (frag.len < 24 || frag.len > 16384 + 24 || !frag.data) return false;

    int64_t plain_len = frag.len - 24;
    uint8_t nonce[12];
    memcpy(nonce, iv4.data, 4);
    memcpy(nonce + 4, frag.data, 8);

    uint8_t aad[13];
    aad[0]  = (uint8_t)(epoch >> 8);
    aad[1]  = (uint8_t)(epoch & 0xFFu);
    aad[2]  = (uint8_t)((seq >> 40) & 0xFFu);
    aad[3]  = (uint8_t)((seq >> 32) & 0xFFu);
    aad[4]  = (uint8_t)((seq >> 24) & 0xFFu);
    aad[5]  = (uint8_t)((seq >> 16) & 0xFFu);
    aad[6]  = (uint8_t)((seq >> 8)  & 0xFFu);
    aad[7]  = (uint8_t)(seq & 0xFFu);
    aad[8]  = ct;
    aad[9]  = ver_maj;
    aad[10] = ver_min;
    aad[11] = (uint8_t)((plain_len >> 8) & 0xFF);
    aad[12] = (uint8_t)(plain_len & 0xFF);

    bool ok = dtls_aes128_gcm_decrypt_core(key16.data, nonce, aad, 13,
                                           frag.data + 8, plain_len,
                                           frag.data + 8 + plain_len, plain_out);
    lw_secure_zero(nonce, sizeof(nonce));
    lw_secure_zero(aad, sizeof(aad));
    return ok;
}
