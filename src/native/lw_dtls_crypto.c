/*
 * LivingWorld Native DTLS 1.2 + SCTP Crypto Shim (lw_dtls_crypto.c)
 *
 * Self-contained portable C99 implementations (zero external dependencies) for
 * pure-Goose NetherNet DTLS 1.2 (TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256, 0xC02B)
 * and RFC 4960 SCTP:
 *   - OS CSPRNG random bytes (lw_random_bytes)
 *   - Castagnoli CRC-32C, poly 0x82F63B78 (lw_crc32c, lw_crc32c_sctp_packet)
 *   - RFC 2104 HMAC-SHA256 (lw_hmac_sha256)
 *   - RFC 5246 s5 TLS 1.2 PRF P_SHA256 (lw_tls12_prf_sha256)
 *   - NIST SP 800-38D AES-128-GCM encrypt/decrypt (lw_aes128_gcm_encrypt/decrypt)
 *   - ASN.1 DER ECDSA P-384 signature encoding (lw_p384_raw_to_der_sig)
 *   - X.509 v3 self-signed P-384 DER certificate generation (lw_p384_self_signed_cert_der)
 */

#include "goose.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <fcntl.h>
#include <unistd.h>
#endif

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_csl_u8;

/* ==================== OS CSPRNG ==================== */

static bool dtls_csprng_fill(uint8_t *buf, size_t len) {
    if (len == 0) return true;
#ifdef _WIN32
    typedef BOOLEAN (WINAPI *pfn_RtlGenRandom)(PVOID, ULONG);
    static pfn_RtlGenRandom fnRtl = NULL;
    static int inited = 0;
    if (!inited) {
        inited = 1;
        HMODULE adv = LoadLibraryA("advapi32.dll");
        if (adv) fnRtl = (pfn_RtlGenRandom)GetProcAddress(adv, "SystemFunction036");
    }
    if (fnRtl && fnRtl(buf, (ULONG)len)) return true;

    typedef LONG (WINAPI *pfn_BCryptGenRandom)(PVOID, PUCHAR, ULONG, ULONG);
    static pfn_BCryptGenRandom fnBcr = NULL;
    static int bcr_inited = 0;
    if (!bcr_inited) {
        bcr_inited = 1;
        HMODULE bcr = LoadLibraryA("bcrypt.dll");
        if (bcr) fnBcr = (pfn_BCryptGenRandom)GetProcAddress(bcr, "BCryptGenRandom");
    }
    if (fnBcr && fnBcr(NULL, buf, (ULONG)len, 2u /* BCRYPT_USE_SYSTEM_PREFERRED_RNG */) == 0) {
        return true;
    }
    return false;
#else
    int fd = open("/dev/urandom", O_RDONLY);
    if (fd < 0) return false;
    size_t got = 0;
    while (got < len) {
        ssize_t r = read(fd, buf + got, len - got);
        if (r <= 0) {
            close(fd);
            return false;
        }
        got += (size_t)r;
    }
    close(fd);
    return true;
#endif
}

void lw_random_bytes(int64_t n, gs_rref out) {
    if (n <= 0) return;
    if (n > 4096) n = 4096;
    uint8_t buf[4096];
    if (!dtls_csprng_fill(buf, (size_t)n)) return;
    gs_bld_append(out, buf, (size_t)n);
}

/* ==================== Castagnoli CRC-32C (RFC 4960 SCTP, Slicing-by-8) ==================== */

static uint32_t g_crc32c_slice8[8][256];
static int g_crc32c_ready = 0;

static inline uint32_t dtls_load_le32(const uint8_t *p) {
    return (uint32_t)p[0]
         | ((uint32_t)p[1] << 8)
         | ((uint32_t)p[2] << 16)
         | ((uint32_t)p[3] << 24);
}

static inline uint32_t dtls_load_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24)
         | ((uint32_t)p[1] << 16)
         | ((uint32_t)p[2] << 8)
         | (uint32_t)p[3];
}

static inline void dtls_store_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static void dtls_crc32c_init_table(void) {
    if (g_crc32c_ready) return;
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
    g_crc32c_ready = 1;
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
    dtls_crc32c_init_table();
    return ~dtls_crc32c_update(0xFFFFFFFFu, data.data, data.len);
}

uint32_t lw_crc32c_sctp_packet(lw_csl_u8 pkt) {
    if (pkt.len <= 0 || !pkt.data) return 0u;
    dtls_crc32c_init_table();
    if (pkt.len < 12) {
        return ~dtls_crc32c_update(0xFFFFFFFFu, pkt.data, pkt.len);
    }
    static const uint8_t zero4[4] = { 0, 0, 0, 0 };
    uint32_t crc = dtls_crc32c_update(0xFFFFFFFFu, pkt.data, 8);
    crc = dtls_crc32c_update(crc, zero4, 4);
    crc = dtls_crc32c_update(crc, pkt.data + 12, pkt.len - 12);
    return ~crc;
}

/* ==================== FIPS 180-4 SHA-256 (Streaming) ==================== */

static inline uint32_t dtls_rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

static inline uint64_t dtls_rotr64(uint64_t x, uint32_t n) {
    return (x >> n) | (x << (64u - n));
}

static const uint32_t k_dtls_sha256[64] = {
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u, 0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
    0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u, 0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
    0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu, 0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u, 0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
    0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u, 0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
    0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u, 0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u, 0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
    0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u, 0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
};

typedef struct {
    uint32_t state[8];
    uint8_t buf[64];
    uint64_t total;
    size_t used;
} dtls_sha256_ctx;

static void dtls_sha256_block(uint32_t state[8], const uint8_t blk[64]) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) {
        w[i] = ((uint32_t)blk[i * 4] << 24) | ((uint32_t)blk[i * 4 + 1] << 16) |
               ((uint32_t)blk[i * 4 + 2] << 8) | (uint32_t)blk[i * 4 + 3];
    }
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = dtls_rotr32(w[i - 15], 7) ^ dtls_rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3);
        uint32_t s1 = dtls_rotr32(w[i - 2], 17) ^ dtls_rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
    uint32_t e = state[4], f = state[5], g = state[6], h = state[7];
    for (int i = 0; i < 64; i++) {
        uint32_t S1 = dtls_rotr32(e, 6) ^ dtls_rotr32(e, 11) ^ dtls_rotr32(e, 25);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = h + S1 + ch + k_dtls_sha256[i] + w[i];
        uint32_t S0 = dtls_rotr32(a, 2) ^ dtls_rotr32(a, 13) ^ dtls_rotr32(a, 22);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + maj;
        h = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    state[0] += a; state[1] += b; state[2] += c; state[3] += d;
    state[4] += e; state[5] += f; state[6] += g; state[7] += h;
}

static void dtls_sha256_init(dtls_sha256_ctx *ctx) {
    ctx->state[0] = 0x6a09e667u; ctx->state[1] = 0xbb67ae85u;
    ctx->state[2] = 0x3c6ef372u; ctx->state[3] = 0xa54ff53au;
    ctx->state[4] = 0x510e527fu; ctx->state[5] = 0x9b05688cu;
    ctx->state[6] = 0x1f83d9abu; ctx->state[7] = 0x5be0cd19u;
    ctx->total = 0;
    ctx->used = 0;
}

static void dtls_sha256_update(dtls_sha256_ctx *ctx, const uint8_t *data, size_t len) {
    if (len == 0) return;
    ctx->total += (uint64_t)len;
    size_t pos = 0;
    if (ctx->used > 0) {
        size_t take = 64 - ctx->used;
        if (take > len) take = len;
        memcpy(ctx->buf + ctx->used, data, take);
        ctx->used += take;
        pos += take;
        if (ctx->used == 64) {
            dtls_sha256_block(ctx->state, ctx->buf);
            ctx->used = 0;
        }
    }
    while (pos + 64 <= len) {
        dtls_sha256_block(ctx->state, data + pos);
        pos += 64;
    }
    if (pos < len) {
        ctx->used = len - pos;
        memcpy(ctx->buf, data + pos, ctx->used);
    }
}

static void dtls_sha256_final(dtls_sha256_ctx *ctx, uint8_t out[32]) {
    uint64_t bits = ctx->total * 8u;
    ctx->buf[ctx->used++] = 0x80u;
    if (ctx->used > 56) {
        memset(ctx->buf + ctx->used, 0, 64 - ctx->used);
        dtls_sha256_block(ctx->state, ctx->buf);
        ctx->used = 0;
    }
    memset(ctx->buf + ctx->used, 0, 56 - ctx->used);
    for (int i = 0; i < 8; i++) {
        ctx->buf[63 - i] = (uint8_t)((bits >> (i * 8)) & 0xFFu);
    }
    dtls_sha256_block(ctx->state, ctx->buf);
    for (int i = 0; i < 8; i++) {
        out[i * 4]     = (uint8_t)(ctx->state[i] >> 24);
        out[i * 4 + 1] = (uint8_t)(ctx->state[i] >> 16);
        out[i * 4 + 2] = (uint8_t)(ctx->state[i] >> 8);
        out[i * 4 + 3] = (uint8_t)(ctx->state[i]);
    }
}

/* ==================== RFC 2104 HMAC-SHA256 ==================== */

typedef struct {
    dtls_sha256_ctx inner;
    uint8_t opad[64];
} dtls_hmac_sha256_ctx;

static void dtls_hmac_sha256_init(dtls_hmac_sha256_ctx *hctx, const uint8_t *key, size_t key_len) {
    uint8_t k0[64];
    memset(k0, 0, sizeof(k0));
    if (key_len > 64) {
        dtls_sha256_ctx kctx;
        dtls_sha256_init(&kctx);
        dtls_sha256_update(&kctx, key, key_len);
        dtls_sha256_final(&kctx, k0);
    } else if (key_len > 0) {
        memcpy(k0, key, key_len);
    }

    uint8_t ipad[64];
    for (int i = 0; i < 64; i++) {
        ipad[i] = (uint8_t)(k0[i] ^ 0x36u);
        hctx->opad[i] = (uint8_t)(k0[i] ^ 0x5cu);
    }
    dtls_sha256_init(&hctx->inner);
    dtls_sha256_update(&hctx->inner, ipad, 64);
}

static void dtls_hmac_sha256_update(dtls_hmac_sha256_ctx *hctx, const uint8_t *data, size_t len) {
    dtls_sha256_update(&hctx->inner, data, len);
}

static void dtls_hmac_sha256_final(dtls_hmac_sha256_ctx *hctx, uint8_t out[32]) {
    uint8_t inner_digest[32];
    dtls_sha256_final(&hctx->inner, inner_digest);
    dtls_sha256_ctx outer;
    dtls_sha256_init(&outer);
    dtls_sha256_update(&outer, hctx->opad, 64);
    dtls_sha256_update(&outer, inner_digest, 32);
    dtls_sha256_final(&outer, out);
}

void lw_hmac_sha256(lw_csl_u8 key, lw_csl_u8 data, gs_rref out) {
    if (key.len < 0 || data.len < 0) return;
    if ((key.len > 0 && !key.data) || (data.len > 0 && !data.data)) return;
    dtls_hmac_sha256_ctx hctx;
    dtls_hmac_sha256_init(&hctx, key.data, (size_t)key.len);
    if (data.len > 0) dtls_hmac_sha256_update(&hctx, data.data, (size_t)data.len);
    uint8_t mac[32];
    dtls_hmac_sha256_final(&hctx, mac);
    gs_bld_append(out, mac, 32);
}

/* ==================== RFC 5246 s5 TLS 1.2 PRF (P_SHA256) ==================== */

void lw_tls12_prf_sha256(lw_csl_u8 secret, lw_csl_u8 label, lw_csl_u8 seed, int64_t out_len, gs_rref out) {
    if (out_len <= 0) return;
    if (out_len > 256) out_len = 256;
    if (secret.len < 0 || label.len < 0 || seed.len < 0) return;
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
        produced += take;

        if (produced < out_len) {
            /* A(i+1) = HMAC_SHA256(secret, A(i)) */
            dtls_hmac_sha256_init(&hctx, secret.data, (size_t)secret.len);
            dtls_hmac_sha256_update(&hctx, a_cur, 32);
            dtls_hmac_sha256_final(&hctx, a_cur);
        }
    }
    gs_bld_append(out, result, (size_t)out_len);
}

/* ==================== FIPS-197 AES-128 & NIST SP 800-38D AES-128-GCM ==================== */

static const uint8_t k_dtls_aes_sbox[256] = {
    0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76,
    0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0,
    0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15,
    0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75,
    0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84,
    0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf,
    0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8,
    0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2,
    0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73,
    0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb,
    0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79,
    0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08,
    0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a,
    0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e,
    0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf,
    0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16
};

static inline uint8_t dtls_xtime(uint8_t x) {
    return (uint8_t)((x << 1) ^ (((x >> 7) & 1u) * 0x1bu));
}

static uint32_t g_aes_te0[256];
static uint32_t g_aes_te1[256];
static uint32_t g_aes_te2[256];
static uint32_t g_aes_te3[256];
static int g_aes_te_ready = 0;

static void dtls_aes_init_tables(void) {
    if (g_aes_te_ready) return;
    for (int i = 0; i < 256; i++) {
        uint8_t s1 = k_dtls_aes_sbox[i];
        uint8_t s2 = dtls_xtime(s1);
        uint8_t s3 = (uint8_t)(s2 ^ s1);
        uint32_t t0 = ((uint32_t)s2 << 24)
                    | ((uint32_t)s1 << 16)
                    | ((uint32_t)s1 << 8)
                    |  (uint32_t)s3;
        g_aes_te0[i] = t0;
        g_aes_te1[i] = dtls_rotr32(t0, 8u);
        g_aes_te2[i] = dtls_rotr32(t0, 16u);
        g_aes_te3[i] = dtls_rotr32(t0, 24u);
    }
    g_aes_te_ready = 1;
}

static void dtls_aes128_expand(const uint8_t key[16], uint32_t rk[44]) {
    static const uint8_t rcon[10] = { 0x01,0x02,0x04,0x08,0x10,0x20,0x40,0x80,0x1b,0x36 };
    dtls_aes_init_tables();
    rk[0] = dtls_load_be32(key);
    rk[1] = dtls_load_be32(key + 4);
    rk[2] = dtls_load_be32(key + 8);
    rk[3] = dtls_load_be32(key + 12);
    for (int i = 4; i < 44; i++) {
        uint32_t temp = rk[i - 1];
        if ((i & 3) == 0) {
            temp = ((uint32_t)k_dtls_aes_sbox[(temp >> 16) & 0xFFu] << 24)
                 | ((uint32_t)k_dtls_aes_sbox[(temp >> 8)  & 0xFFu] << 16)
                 | ((uint32_t)k_dtls_aes_sbox[ temp        & 0xFFu] << 8)
                 |  (uint32_t)k_dtls_aes_sbox[(temp >> 24)        ];
            temp ^= ((uint32_t)rcon[(i >> 2) - 1] << 24);
        }
        rk[i] = rk[i - 4] ^ temp;
    }
}

static void dtls_aes128_encrypt_block(const uint32_t rk[44], const uint8_t in[16], uint8_t out[16]) {
    uint32_t s0 = dtls_load_be32(in)      ^ rk[0];
    uint32_t s1 = dtls_load_be32(in + 4)  ^ rk[1];
    uint32_t s2 = dtls_load_be32(in + 8)  ^ rk[2];
    uint32_t s3 = dtls_load_be32(in + 12) ^ rk[3];

    for (int r = 1; r < 10; r++) {
        const uint32_t *k = rk + (r * 4);
        uint32_t t0 = g_aes_te0[(s0 >> 24)]
                    ^ g_aes_te1[(s1 >> 16) & 0xFFu]
                    ^ g_aes_te2[(s2 >> 8)  & 0xFFu]
                    ^ g_aes_te3[ s3        & 0xFFu]
                    ^ k[0];
        uint32_t t1 = g_aes_te0[(s1 >> 24)]
                    ^ g_aes_te1[(s2 >> 16) & 0xFFu]
                    ^ g_aes_te2[(s3 >> 8)  & 0xFFu]
                    ^ g_aes_te3[ s0        & 0xFFu]
                    ^ k[1];
        uint32_t t2 = g_aes_te0[(s2 >> 24)]
                    ^ g_aes_te1[(s3 >> 16) & 0xFFu]
                    ^ g_aes_te2[(s0 >> 8)  & 0xFFu]
                    ^ g_aes_te3[ s1        & 0xFFu]
                    ^ k[2];
        uint32_t t3 = g_aes_te0[(s3 >> 24)]
                    ^ g_aes_te1[(s0 >> 16) & 0xFFu]
                    ^ g_aes_te2[(s1 >> 8)  & 0xFFu]
                    ^ g_aes_te3[ s2        & 0xFFu]
                    ^ k[3];
        s0 = t0; s1 = t1; s2 = t2; s3 = t3;
    }

    uint32_t o0 = (((uint32_t)k_dtls_aes_sbox[(s0 >> 24)]        << 24)
                 | ((uint32_t)k_dtls_aes_sbox[(s1 >> 16) & 0xFFu] << 16)
                 | ((uint32_t)k_dtls_aes_sbox[(s2 >> 8)  & 0xFFu] << 8)
                 |  (uint32_t)k_dtls_aes_sbox[ s3        & 0xFFu]) ^ rk[40];
    uint32_t o1 = (((uint32_t)k_dtls_aes_sbox[(s1 >> 24)]        << 24)
                 | ((uint32_t)k_dtls_aes_sbox[(s2 >> 16) & 0xFFu] << 16)
                 | ((uint32_t)k_dtls_aes_sbox[(s3 >> 8)  & 0xFFu] << 8)
                 |  (uint32_t)k_dtls_aes_sbox[ s0        & 0xFFu]) ^ rk[41];
    uint32_t o2 = (((uint32_t)k_dtls_aes_sbox[(s2 >> 24)]        << 24)
                 | ((uint32_t)k_dtls_aes_sbox[(s3 >> 16) & 0xFFu] << 16)
                 | ((uint32_t)k_dtls_aes_sbox[(s0 >> 8)  & 0xFFu] << 8)
                 |  (uint32_t)k_dtls_aes_sbox[ s1        & 0xFFu]) ^ rk[42];
    uint32_t o3 = (((uint32_t)k_dtls_aes_sbox[(s3 >> 24)]        << 24)
                 | ((uint32_t)k_dtls_aes_sbox[(s0 >> 16) & 0xFFu] << 16)
                 | ((uint32_t)k_dtls_aes_sbox[(s1 >> 8)  & 0xFFu] << 8)
                 |  (uint32_t)k_dtls_aes_sbox[ s2        & 0xFFu]) ^ rk[43];

    dtls_store_be32(out,      o0);
    dtls_store_be32(out + 4,  o1);
    dtls_store_be32(out + 8,  o2);
    dtls_store_be32(out + 12, o3);
}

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

/* Shoup 4-bit table GF(2^128) GHASH per NIST SP 800-38D (32 nibble steps/block). */
static const uint16_t k_dtls_ghash_rem[16] = {
    0x0000u, 0x1c20u, 0x3840u, 0x2460u,
    0x7080u, 0x6ca0u, 0x48c0u, 0x54e0u,
    0xe100u, 0xfd20u, 0xd940u, 0xc560u,
    0x9180u, 0x8da0u, 0xa9c0u, 0xb5e0u
};

typedef struct {
    uint64_t hh[16];
    uint64_t hl[16];
} dtls_ghash_ctx;

static void dtls_ghash_init(dtls_ghash_ctx *g, const uint8_t h[16]) {
    g->hh[0] = 0ULL;
    g->hl[0] = 0ULL;
    g->hh[8] = dtls_load_be64(h);
    g->hl[8] = dtls_load_be64(h + 8);
    for (int i = 4; i > 0; i >>= 1) {
        uint64_t lsb = g->hl[i << 1] & 1ULL;
        g->hl[i] = (g->hl[i << 1] >> 1) | (g->hh[i << 1] << 63);
        g->hh[i] = (g->hh[i << 1] >> 1) ^ ((0ULL - lsb) & 0xE100000000000000ULL);
    }
    for (int i = 2; i < 16; i <<= 1) {
        for (int j = 1; j < i; j++) {
            g->hh[i + j] = g->hh[i] ^ g->hh[j];
            g->hl[i + j] = g->hl[i] ^ g->hl[j];
        }
    }
}

static void dtls_ghash_mul(const dtls_ghash_ctx *g, uint64_t *yh, uint64_t *yl) {
    uint64_t ylo = *yl;
    uint64_t yhi = *yh;
    unsigned int nib = (unsigned int)(ylo & 0x0Fu);
    uint64_t zh = g->hh[nib];
    uint64_t zl = g->hl[nib];
    ylo >>= 4;
    for (int i = 1; i < 16; i++) {
        unsigned int rem = (unsigned int)(zl & 0x0Fu);
        zl = (zl >> 4) | (zh << 60);
        zh = (zh >> 4) ^ ((uint64_t)k_dtls_ghash_rem[rem] << 48);
        nib = (unsigned int)(ylo & 0x0Fu);
        zh ^= g->hh[nib];
        zl ^= g->hl[nib];
        ylo >>= 4;
    }
    for (int i = 0; i < 16; i++) {
        unsigned int rem = (unsigned int)(zl & 0x0Fu);
        zl = (zl >> 4) | (zh << 60);
        zh = (zh >> 4) ^ ((uint64_t)k_dtls_ghash_rem[rem] << 48);
        nib = (unsigned int)(yhi & 0x0Fu);
        zh ^= g->hh[nib];
        zl ^= g->hl[nib];
        yhi >>= 4;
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
    }
}

#define DTLS_GCM_OUT_CHUNK 1536

static void dtls_aes128_gcm_encrypt_core(const uint8_t key16[16], const uint8_t nonce12[12],
                                         const uint8_t *aad, int64_t aad_len,
                                         const uint8_t *plain, int64_t plain_len,
                                         const uint8_t *prefix, size_t prefix_len,
                                         gs_rref out) {
    uint32_t rk[44];
    dtls_aes128_expand(key16, rk);

    uint8_t zero[16];
    memset(zero, 0, sizeof(zero));
    uint8_t h[16];
    dtls_aes128_encrypt_block(rk, zero, h);

    dtls_ghash_ctx gctx;
    dtls_ghash_init(&gctx, h);

    uint8_t ctr[16];
    memcpy(ctr, nonce12, 12);
    ctr[12] = 0; ctr[13] = 0; ctr[14] = 0; ctr[15] = 1;

    uint8_t ej0[16];
    dtls_aes128_encrypt_block(rk, ctr, ej0);

    uint64_t yh = 0ULL, yl = 0ULL;
    if (aad_len > 0) dtls_ghash_update(&gctx, &yh, &yl, aad, aad_len);

    uint8_t out_buf[DTLS_GCM_OUT_CHUNK];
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
        uint8_t ks[16];
        dtls_aes128_encrypt_block(rk, ctr, ks);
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
        uint8_t ks[16], tail[16];
        dtls_aes128_encrypt_block(rk, ctr, ks);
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
}

static bool dtls_aes128_gcm_decrypt_core(const uint8_t key16[16], const uint8_t nonce12[12],
                                         const uint8_t *aad, int64_t aad_len,
                                         const uint8_t *cipher, int64_t cipher_len,
                                         const uint8_t tag_in[16], gs_rref out) {
    uint32_t rk[44];
    dtls_aes128_expand(key16, rk);

    uint8_t zero[16];
    memset(zero, 0, sizeof(zero));
    uint8_t h[16];
    dtls_aes128_encrypt_block(rk, zero, h);

    dtls_ghash_ctx gctx;
    dtls_ghash_init(&gctx, h);

    uint8_t ctr[16];
    memcpy(ctr, nonce12, 12);
    ctr[12] = 0; ctr[13] = 0; ctr[14] = 0; ctr[15] = 1;

    uint8_t ej0[16];
    dtls_aes128_encrypt_block(rk, ctr, ej0);

    uint64_t yh = 0ULL, yl = 0ULL;
    if (aad_len > 0) dtls_ghash_update(&gctx, &yh, &yl, aad, aad_len);
    if (cipher_len > 0) dtls_ghash_update(&gctx, &yh, &yl, cipher, cipher_len);

    yh ^= (uint64_t)aad_len * 8ULL;
    yl ^= (uint64_t)cipher_len * 8ULL;
    dtls_ghash_mul(&gctx, &yh, &yl);

    uint64_t exp_h = yh ^ dtls_load_be64(ej0);
    uint64_t exp_l = yl ^ dtls_load_be64(ej0 + 8);
    uint64_t diff = (exp_h ^ dtls_load_be64(tag_in)) | (exp_l ^ dtls_load_be64(tag_in + 8));
    if (diff != 0ULL) return false;

    uint8_t out_buf[DTLS_GCM_OUT_CHUNK];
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
        uint8_t ks[16];
        dtls_aes128_encrypt_block(rk, ctr, ks);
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
        uint8_t ks[16];
        dtls_aes128_encrypt_block(rk, ctr, ks);
        for (size_t i = 0; i < take; i++) {
            out_buf[out_used + i] = (uint8_t)(cipher[pos + (int64_t)i] ^ ks[i]);
        }
        out_used += take;
    }
    if (out_used > 0) gs_bld_append(out, out_buf, out_used);
    return true;
}

bool lw_aes128_gcm_encrypt(lw_csl_u8 key16, lw_csl_u8 nonce12, lw_csl_u8 aad, lw_csl_u8 plain, gs_rref out) {
    if (key16.len != 16 || !key16.data) return false;
    if (nonce12.len != 12 || !nonce12.data) return false;
    if (aad.len < 0 || plain.len < 0) return false;
    if ((aad.len > 0 && !aad.data) || (plain.len > 0 && !plain.data)) return false;
    dtls_aes128_gcm_encrypt_core(key16.data, nonce12.data, aad.data, aad.len,
                                 plain.data, plain.len, NULL, 0, out);
    return true;
}

bool lw_aes128_gcm_decrypt(lw_csl_u8 key16, lw_csl_u8 nonce12, lw_csl_u8 aad, lw_csl_u8 cipher_and_tag, gs_rref out) {
    if (key16.len != 16 || !key16.data) return false;
    if (nonce12.len != 12 || !nonce12.data) return false;
    if (aad.len < 0 || cipher_and_tag.len < 16) return false;
    if ((aad.len > 0 && !aad.data) || !cipher_and_tag.data) return false;

    int64_t cipher_len = cipher_and_tag.len - 16;
    return dtls_aes128_gcm_decrypt_core(key16.data, nonce12.data, aad.data, aad.len,
                                        cipher_and_tag.data, cipher_len,
                                        cipher_and_tag.data + cipher_len, out);
}

/* Fused RFC 5288 + RFC 6347 s4.1.2.1 DTLS 1.2 AES-128-GCM record framing (zero intermediate buffers). */
bool lw_dtls12_record_encrypt(lw_csl_u8 key16, lw_csl_u8 iv4, uint8_t ct, uint16_t epoch, uint64_t seq,
                              lw_csl_u8 plain, gs_rref out) {
    if (key16.len != 16 || !key16.data) return false;
    if (iv4.len != 4 || !iv4.data) return false;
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
    return true;
}

bool lw_dtls12_record_decrypt(lw_csl_u8 key16, lw_csl_u8 iv4, uint8_t ct, uint8_t ver_maj, uint8_t ver_min,
                              uint16_t epoch, uint64_t seq, lw_csl_u8 frag, gs_rref plain_out) {
    if (key16.len != 16 || !key16.data) return false;
    if (iv4.len != 4 || !iv4.data) return false;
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

    return dtls_aes128_gcm_decrypt_core(key16.data, nonce, aad, 13,
                                        frag.data + 8, plain_len,
                                        frag.data + 8 + plain_len, plain_out);
}

/* ==================== ASN.1 DER ECDSA P-384 Signature ==================== */

static size_t dtls_der_encode_uint(const uint8_t *be, size_t len, uint8_t *out) {
    size_t off = 0;
    while (off + 1 < len && be[off] == 0x00u) off++;
    size_t sig_len = len - off;
    bool pad = (be[off] & 0x80u) != 0;
    size_t val_len = sig_len + (pad ? 1u : 0u);
    size_t p = 0;
    out[p++] = 0x02u;
    out[p++] = (uint8_t)val_len;
    if (pad) out[p++] = 0x00u;
    memcpy(out + p, be + off, sig_len);
    return p + sig_len;
}

static size_t dtls_raw96_to_der_buf(const uint8_t raw96[96], uint8_t out[112]) {
    uint8_t r_enc[52], s_enc[52];
    size_t r_len = dtls_der_encode_uint(raw96, 48, r_enc);
    size_t s_len = dtls_der_encode_uint(raw96 + 48, 48, s_enc);
    size_t seq_len = r_len + s_len;
    size_t p = 0;
    out[p++] = 0x30u;
    out[p++] = (uint8_t)seq_len;
    memcpy(out + p, r_enc, r_len);
    p += r_len;
    memcpy(out + p, s_enc, s_len);
    p += s_len;
    return p;
}

bool lw_p384_raw_to_der_sig(lw_csl_u8 raw96, gs_rref out) {
    if (raw96.len != 96 || !raw96.data) return false;
    uint8_t der[112];
    size_t der_len = dtls_raw96_to_der_buf(raw96.data, der);
    gs_bld_append(out, der, der_len);
    return true;
}

/* ==================== Self-Contained SHA-384 & P-384 ECDSA Sign (for X.509) ==================== */

static const uint64_t k_dtls_sha512[80] = {
    0x428a2f98d728ae22ULL,0x7137449123ef65cdULL,0xb5c0fbcfec4d3b2fULL,0xe9b5dba58189dbbcULL,
    0x3956c25bf348b538ULL,0x59f111f1b605d019ULL,0x923f82a4af194f9bULL,0xab1c5ed5da6d8118ULL,
    0xd807aa98a3030242ULL,0x12835b0145706fbeULL,0x243185be4ee4b28cULL,0x550c7dc3d5ffb4e2ULL,
    0x72be5d74f27b896fULL,0x80deb1fe3b1696b1ULL,0x9bdc06a725c71235ULL,0xc19bf174cf692694ULL,
    0xe49b69c19ef14ad2ULL,0xefbe4786384f25e3ULL,0x0fc19dc68b8cd5b5ULL,0x240ca1cc77ac9c65ULL,
    0x2de92c6f592b0275ULL,0x4a7484aa6ea6e483ULL,0x5cb0a9dcbd41fbd4ULL,0x76f988da831153b5ULL,
    0x983e5152ee66dfabULL,0xa831c66d2db43210ULL,0xb00327c898fb213fULL,0xbf597fc7beef0ee4ULL,
    0xc6e00bf33da88fc2ULL,0xd5a79147930aa725ULL,0x06ca6351e003826fULL,0x142929670a0e6e70ULL,
    0x27b70a8546d22ffcULL,0x2e1b21385c26c926ULL,0x4d2c6dfc5ac42aedULL,0x53380d139d95b3dfULL,
    0x650a73548baf63deULL,0x766a0abb3c77b2a8ULL,0x81c2c92e47edaee6ULL,0x92722c851482353bULL,
    0xa2bfe8a14cf10364ULL,0xa81a664bbc423001ULL,0xc24b8b70d0f89791ULL,0xc76c51a30654be30ULL,
    0xd192e819d6ef5218ULL,0xd69906245565a910ULL,0xf40e35855771202aULL,0x106aa07032bbd1b8ULL,
    0x19a4c116b8d2d0c8ULL,0x1e376c085141ab53ULL,0x2748774cdf8eeb99ULL,0x34b0bcb5e19b48a8ULL,
    0x391c0cb3c5c95a63ULL,0x4ed8aa4ae3418acbULL,0x5b9cca4f7763e373ULL,0x682e6ff3d6b2b8a3ULL,
    0x748f82ee5defb2fcULL,0x78a5636f43172f60ULL,0x84c87814a1f0ab72ULL,0x8cc702081a6439ecULL,
    0x90befffa23631e28ULL,0xa4506cebde82bde9ULL,0xbef9a3f7b2c67915ULL,0xc67178f2e372532bULL,
    0xca273eceea26619cULL,0xd186b8c721c0c207ULL,0xeada7dd6cde0eb1eULL,0xf57d4f7fee6ed178ULL,
    0x06f067aa72176fbaULL,0x0a637dc5a2c898a6ULL,0x113f9804bef90daeULL,0x1b710b35131c471bULL,
    0x28db77f523047d84ULL,0x32caab7b40c72493ULL,0x3c9ebe0a15c9bebcULL,0x431d67c49c100d4cULL,
    0x4cc5d4becb3e42b6ULL,0x597f299cfc657e2aULL,0x5fcb6fab3ad6faecULL,0x6c44198c4a475817ULL
};

static void dtls_sha384_block(uint64_t state[8], const uint8_t blk[128]) {
    uint64_t w[80];
    for (int i = 0; i < 16; i++) {
        w[i] = dtls_load_be64(blk + i * 8);
    }
    for (int i = 16; i < 80; i++) {
        uint64_t s0 = dtls_rotr64(w[i - 15], 1) ^ dtls_rotr64(w[i - 15], 8) ^ (w[i - 15] >> 7);
        uint64_t s1 = dtls_rotr64(w[i - 2], 19) ^ dtls_rotr64(w[i - 2], 61) ^ (w[i - 2] >> 6);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint64_t a = state[0], b = state[1], c = state[2], d = state[3];
    uint64_t e = state[4], f = state[5], g = state[6], h = state[7];
    for (int i = 0; i < 80; i++) {
        uint64_t S1 = dtls_rotr64(e, 14) ^ dtls_rotr64(e, 18) ^ dtls_rotr64(e, 41);
        uint64_t ch = (e & f) ^ ((~e) & g);
        uint64_t t1 = h + S1 + ch + k_dtls_sha512[i] + w[i];
        uint64_t S0 = dtls_rotr64(a, 28) ^ dtls_rotr64(a, 34) ^ dtls_rotr64(a, 39);
        uint64_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint64_t t2 = S0 + maj;
        h = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    state[0] += a; state[1] += b; state[2] += c; state[3] += d;
    state[4] += e; state[5] += f; state[6] += g; state[7] += h;
}

static void dtls_sha384_bytes(const uint8_t *data, size_t len, uint8_t out[48]) {
    uint64_t state[8] = {
        0xcbbb9d5dc1059ed8ULL, 0x629a292a367cd507ULL,
        0x9159015a3070dd17ULL, 0x152fecd8f70e5939ULL,
        0x67332667ffc00b31ULL, 0x8eb44a8768581511ULL,
        0xdb0c2e0d64f98fa7ULL, 0x47b5481dbefa4fa4ULL
    };
    size_t pos = 0;
    while (pos + 128 <= len) {
        dtls_sha384_block(state, data + pos);
        pos += 128;
    }
    uint8_t tail[256];
    memset(tail, 0, sizeof(tail));
    size_t rem = len - pos;
    if (rem > 0) memcpy(tail, data + pos, rem);
    tail[rem] = 0x80u;
    size_t total = (rem < 112) ? 128 : 256;
    uint64_t bits_lo = (uint64_t)len * 8ULL;
    uint64_t bits_hi = (uint64_t)len >> 61;
    dtls_store_be64(tail + total - 8, bits_lo);
    dtls_store_be64(tail + total - 16, bits_hi);
    dtls_sha384_block(state, tail);
    if (total == 256) dtls_sha384_block(state, tail + 128);
    for (int i = 0; i < 6; i++) {
        dtls_store_be64(out + i * 8, state[i]);
    }
}

static const uint32_t k_dtls_p384_p[12] = {
    0xffffffffu, 0x00000000u, 0x00000000u, 0xffffffffu,
    0xfffffffeu, 0xffffffffu, 0xffffffffu, 0xffffffffu,
    0xffffffffu, 0xffffffffu, 0xffffffffu, 0xffffffffu
};
static const uint32_t k_dtls_p384_p_minus2[12] = {
    0xfffffffdu, 0x00000000u, 0x00000000u, 0xffffffffu,
    0xfffffffeu, 0xffffffffu, 0xffffffffu, 0xffffffffu,
    0xffffffffu, 0xffffffffu, 0xffffffffu, 0xffffffffu
};
static const uint32_t k_dtls_p384_n[12] = {
    0xccc52973u, 0xecec196au, 0x48b0a77au, 0x581a0db2u,
    0xf4372ddfu, 0xc7634d81u, 0xffffffffu, 0xffffffffu,
    0xffffffffu, 0xffffffffu, 0xffffffffu, 0xffffffffu
};
static const uint32_t k_dtls_p384_n_minus2[12] = {
    0xccc52971u, 0xecec196au, 0x48b0a77au, 0x581a0db2u,
    0xf4372ddfu, 0xc7634d81u, 0xffffffffu, 0xffffffffu,
    0xffffffffu, 0xffffffffu, 0xffffffffu, 0xffffffffu
};
static const uint32_t k_dtls_p384_gx[12] = {
    0x72760ab7u, 0x3a545e38u, 0xbf55296cu, 0x5502f25du,
    0x82542a38u, 0x59f741e0u, 0x8ba79b98u, 0x6e1d3b62u,
    0xf320ad74u, 0x8eb1c71eu, 0xbe8b0537u, 0xaa87ca22u
};
static const uint32_t k_dtls_p384_gy[12] = {
    0x90ea0e5fu, 0x7a431d7cu, 0x1d7e819du, 0x0a60b1ceu,
    0xb5f0b8c0u, 0xe9da3113u, 0x289a147cu, 0xf8f41dbdu,
    0x9292dc29u, 0x5d9e98bfu, 0x96262c6fu, 0x3617de4au
};

static int g_dtls_p384_ready = 0;
static uint32_t g_dtls_pinv = 0;
static uint32_t g_dtls_pr2[12];
static uint32_t g_dtls_pone[12];
static uint32_t g_dtls_ninv = 0;
static uint32_t g_dtls_nr2[12];

static bool dtls_bn_is_zero(const uint32_t a[12]) {
    uint32_t v = 0;
    for (int i = 0; i < 12; i++) v |= a[i];
    return v == 0;
}

static int dtls_bn_cmp(const uint32_t a[12], const uint32_t b[12]) {
    for (int i = 11; i >= 0; i--) {
        if (a[i] < b[i]) return -1;
        if (a[i] > b[i]) return 1;
    }
    return 0;
}

static uint32_t dtls_bn_add(uint32_t r[12], const uint32_t a[12], const uint32_t b[12]) {
    uint64_t carry = 0;
    for (int i = 0; i < 12; i++) {
        uint64_t s = (uint64_t)a[i] + (uint64_t)b[i] + carry;
        r[i] = (uint32_t)s;
        carry = s >> 32;
    }
    return (uint32_t)carry;
}

static uint32_t dtls_bn_sub(uint32_t r[12], const uint32_t a[12], const uint32_t b[12]) {
    uint64_t borrow = 0;
    for (int i = 0; i < 12; i++) {
        uint64_t diff = (uint64_t)a[i] - (uint64_t)b[i] - borrow;
        r[i] = (uint32_t)diff;
        borrow = (diff >> 63) & 1u;
    }
    return (uint32_t)borrow;
}

static void dtls_bn_mod_add(uint32_t r[12], const uint32_t a[12], const uint32_t b[12], const uint32_t m[12]) {
    uint32_t c = dtls_bn_add(r, a, b);
    if (c || dtls_bn_cmp(r, m) >= 0) dtls_bn_sub(r, r, m);
}

static void dtls_bn_mod_sub(uint32_t r[12], const uint32_t a[12], const uint32_t b[12], const uint32_t m[12]) {
    if (dtls_bn_sub(r, a, b)) dtls_bn_add(r, r, m);
}

static void dtls_bn_from_be48(uint32_t dst[12], const uint8_t src[48]) {
    memset(dst, 0, 12 * sizeof(uint32_t));
    for (size_t i = 0; i < 48; i++) {
        size_t rev = 47 - i;
        dst[rev / 4] |= ((uint32_t)src[i]) << ((rev % 4) * 8);
    }
}

static void dtls_bn_to_be48(uint8_t dst[48], const uint32_t src[12]) {
    for (size_t i = 0; i < 48; i++) {
        size_t rev = 47 - i;
        dst[i] = (uint8_t)((src[rev / 4] >> ((rev % 4) * 8)) & 0xFFu);
    }
}

static uint32_t dtls_mont_inv32(uint32_t m0) {
    uint32_t x = 1;
    for (int i = 0; i < 5; i++) x = x * (2u - m0 * x);
    return 0u - x;
}

static void dtls_mont_r2(uint32_t r2[12], const uint32_t m[12]) {
    memset(r2, 0, 12 * sizeof(uint32_t));
    r2[0] = 1;
    for (int i = 0; i < 12 * 64; i++) dtls_bn_mod_add(r2, r2, r2, m);
}

static void dtls_mont_mul(uint32_t r[12], const uint32_t a[12], const uint32_t b[12],
                          const uint32_t m[12], uint32_t m_inv) {
    uint32_t t[14];
    memset(t, 0, sizeof(t));
    for (int i = 0; i < 12; i++) {
        uint64_t carry = 0;
        uint64_t ai = a[i];
        for (int j = 0; j < 12; j++) {
            uint64_t prod = (uint64_t)t[j] + ai * (uint64_t)b[j] + carry;
            t[j] = (uint32_t)prod;
            carry = prod >> 32;
        }
        uint64_t s1 = (uint64_t)t[12] + carry;
        t[12] = (uint32_t)s1;
        t[13] = (uint32_t)(s1 >> 32);

        uint32_t u = t[0] * m_inv;
        uint64_t prod0 = (uint64_t)t[0] + (uint64_t)u * (uint64_t)m[0];
        carry = prod0 >> 32;
        for (int j = 1; j < 12; j++) {
            uint64_t prod = (uint64_t)t[j] + (uint64_t)u * (uint64_t)m[j] + carry;
            t[j - 1] = (uint32_t)prod;
            carry = prod >> 32;
        }
        uint64_t s2 = (uint64_t)t[12] + carry;
        t[11] = (uint32_t)s2;
        t[12] = t[13] + (uint32_t)(s2 >> 32);
        t[13] = 0;
    }
    if (t[12] || dtls_bn_cmp(t, m) >= 0) {
        dtls_bn_sub(r, t, m);
    } else {
        memcpy(r, t, 12 * sizeof(uint32_t));
    }
}

static void dtls_p384_init_mont(void) {
    if (g_dtls_p384_ready) return;
    g_dtls_pinv = dtls_mont_inv32(k_dtls_p384_p[0]);
    dtls_mont_r2(g_dtls_pr2, k_dtls_p384_p);
    uint32_t one[12];
    memset(one, 0, sizeof(one));
    one[0] = 1;
    dtls_mont_mul(g_dtls_pone, one, g_dtls_pr2, k_dtls_p384_p, g_dtls_pinv);
    g_dtls_ninv = dtls_mont_inv32(k_dtls_p384_n[0]);
    dtls_mont_r2(g_dtls_nr2, k_dtls_p384_n);
    g_dtls_p384_ready = 1;
}

static inline void dtls_fe_add(uint32_t r[12], const uint32_t a[12], const uint32_t b[12]) {
    dtls_bn_mod_add(r, a, b, k_dtls_p384_p);
}
static inline void dtls_fe_sub(uint32_t r[12], const uint32_t a[12], const uint32_t b[12]) {
    dtls_bn_mod_sub(r, a, b, k_dtls_p384_p);
}
static inline void dtls_fe_mul(uint32_t r[12], const uint32_t a[12], const uint32_t b[12]) {
    dtls_mont_mul(r, a, b, k_dtls_p384_p, g_dtls_pinv);
}
static inline void dtls_fe_sqr(uint32_t r[12], const uint32_t a[12]) {
    dtls_mont_mul(r, a, a, k_dtls_p384_p, g_dtls_pinv);
}

static void dtls_fe_inv_mont(uint32_t r[12], const uint32_t a_mont[12]) {
    uint32_t acc[12];
    memcpy(acc, g_dtls_pone, sizeof(acc));
    for (int i = 11; i >= 0; i--) {
        for (int b = 31; b >= 0; b--) {
            dtls_fe_sqr(acc, acc);
            if ((k_dtls_p384_p_minus2[i] >> b) & 1u) dtls_fe_mul(acc, acc, a_mont);
        }
    }
    memcpy(r, acc, sizeof(acc));
}

typedef struct {
    uint32_t x[12];
    uint32_t y[12];
    uint32_t z[12];
    bool inf;
} dtls_p384_jac;

static void dtls_p384_jac_dbl(dtls_p384_jac *r, const dtls_p384_jac *p) {
    if (p->inf || dtls_bn_is_zero(p->y)) { r->inf = true; return; }
    uint32_t delta[12], gamma[12], beta[12], alpha[12];
    uint32_t t1[12], t2[12], x3[12], y3[12], z3[12];

    dtls_fe_sqr(delta, p->z);
    dtls_fe_sqr(gamma, p->y);
    dtls_fe_mul(beta, p->x, gamma);

    dtls_fe_sub(t1, p->x, delta);
    dtls_fe_add(t2, p->x, delta);
    dtls_fe_mul(alpha, t1, t2);
    dtls_fe_add(t1, alpha, alpha);
    dtls_fe_add(alpha, t1, alpha);

    dtls_fe_sqr(x3, alpha);
    dtls_fe_add(t1, beta, beta);
    dtls_fe_add(t1, t1, t1);
    dtls_fe_add(t2, t1, t1);
    dtls_fe_sub(x3, x3, t2);

    dtls_fe_add(z3, p->y, p->z);
    dtls_fe_sqr(z3, z3);
    dtls_fe_sub(z3, z3, gamma);
    dtls_fe_sub(z3, z3, delta);

    dtls_fe_sub(t1, t1, x3);
    dtls_fe_mul(y3, alpha, t1);
    dtls_fe_sqr(t2, gamma);
    dtls_fe_add(t2, t2, t2);
    dtls_fe_add(t2, t2, t2);
    dtls_fe_add(t2, t2, t2);
    dtls_fe_sub(y3, y3, t2);

    memcpy(r->x, x3, sizeof(x3));
    memcpy(r->y, y3, sizeof(y3));
    memcpy(r->z, z3, sizeof(z3));
    r->inf = false;
}

static void dtls_p384_jac_add(dtls_p384_jac *r, const dtls_p384_jac *p, const dtls_p384_jac *q) {
    if (p->inf) { *r = *q; return; }
    if (q->inf) { *r = *p; return; }
    uint32_t z1z1[12], z2z2[12], u1[12], u2[12], s1[12], s2[12];
    uint32_t h[12], i[12], j[12], rr[12], v[12], t1[12], t2[12];
    uint32_t x3[12], y3[12], z3[12];

    dtls_fe_sqr(z1z1, p->z);
    dtls_fe_sqr(z2z2, q->z);
    dtls_fe_mul(u1, p->x, z2z2);
    dtls_fe_mul(u2, q->x, z1z1);
    dtls_fe_mul(t1, q->z, z2z2);
    dtls_fe_mul(s1, p->y, t1);
    dtls_fe_mul(t2, p->z, z1z1);
    dtls_fe_mul(s2, q->y, t2);

    dtls_fe_sub(h, u2, u1);
    dtls_fe_sub(t1, s2, s1);
    if (dtls_bn_is_zero(h)) {
        if (dtls_bn_is_zero(t1)) dtls_p384_jac_dbl(r, p);
        else r->inf = true;
        return;
    }

    dtls_fe_add(i, h, h);
    dtls_fe_sqr(i, i);
    dtls_fe_mul(j, h, i);
    dtls_fe_add(rr, t1, t1);
    dtls_fe_mul(v, u1, i);

    dtls_fe_sqr(x3, rr);
    dtls_fe_sub(x3, x3, j);
    dtls_fe_add(t2, v, v);
    dtls_fe_sub(x3, x3, t2);

    dtls_fe_sub(t2, v, x3);
    dtls_fe_mul(y3, rr, t2);
    dtls_fe_mul(t2, s1, j);
    dtls_fe_add(t2, t2, t2);
    dtls_fe_sub(y3, y3, t2);

    dtls_fe_add(z3, p->z, q->z);
    dtls_fe_sqr(z3, z3);
    dtls_fe_sub(z3, z3, z1z1);
    dtls_fe_sub(z3, z3, z2z2);
    dtls_fe_mul(z3, z3, h);

    memcpy(r->x, x3, sizeof(x3));
    memcpy(r->y, y3, sizeof(y3));
    memcpy(r->z, z3, sizeof(z3));
    r->inf = false;
}

static bool dtls_p384_scalar_mul_g(uint32_t out_x[12], const uint32_t k[12]) {
    dtls_p384_init_mont();
    dtls_p384_jac base, acc;
    dtls_fe_mul(base.x, k_dtls_p384_gx, g_dtls_pr2);
    dtls_fe_mul(base.y, k_dtls_p384_gy, g_dtls_pr2);
    memcpy(base.z, g_dtls_pone, sizeof(base.z));
    base.inf = false;
    acc.inf = true;

    for (int i = 11; i >= 0; i--) {
        for (int b = 31; b >= 0; b--) {
            if (!acc.inf) dtls_p384_jac_dbl(&acc, &acc);
            if ((k[i] >> b) & 1u) dtls_p384_jac_add(&acc, &acc, &base);
        }
    }
    if (acc.inf || dtls_bn_is_zero(acc.z)) return false;

    uint32_t zinv[12], zinv2[12], xm[12], one[12];
    dtls_fe_inv_mont(zinv, acc.z);
    dtls_fe_sqr(zinv2, zinv);
    dtls_fe_mul(xm, acc.x, zinv2);
    memset(one, 0, sizeof(one));
    one[0] = 1;
    dtls_fe_mul(out_x, xm, one);
    return true;
}

static void dtls_sc_mul(uint32_t r[12], const uint32_t a[12], const uint32_t b[12]) {
    uint32_t am[12], bm[12], rm[12], one[12];
    memset(one, 0, sizeof(one));
    one[0] = 1;
    dtls_mont_mul(am, a, g_dtls_nr2, k_dtls_p384_n, g_dtls_ninv);
    dtls_mont_mul(bm, b, g_dtls_nr2, k_dtls_p384_n, g_dtls_ninv);
    dtls_mont_mul(rm, am, bm, k_dtls_p384_n, g_dtls_ninv);
    dtls_mont_mul(r, rm, one, k_dtls_p384_n, g_dtls_ninv);
}

static void dtls_sc_inv(uint32_t r[12], const uint32_t a[12]) {
    uint32_t am[12], acc[12], one[12];
    memset(one, 0, sizeof(one));
    one[0] = 1;
    dtls_mont_mul(acc, one, g_dtls_nr2, k_dtls_p384_n, g_dtls_ninv);
    dtls_mont_mul(am, a, g_dtls_nr2, k_dtls_p384_n, g_dtls_ninv);
    for (int i = 11; i >= 0; i--) {
        for (int b = 31; b >= 0; b--) {
            dtls_mont_mul(acc, acc, acc, k_dtls_p384_n, g_dtls_ninv);
            if ((k_dtls_p384_n_minus2[i] >> b) & 1u) {
                dtls_mont_mul(acc, acc, am, k_dtls_p384_n, g_dtls_ninv);
            }
        }
    }
    dtls_mont_mul(r, acc, one, k_dtls_p384_n, g_dtls_ninv);
}

static bool dtls_p384_random_scalar(uint32_t k[12]) {
    uint8_t raw[48];
    for (int tries = 0; tries < 64; tries++) {
        if (!dtls_csprng_fill(raw, 48)) return false;
        dtls_bn_from_be48(k, raw);
        if (!dtls_bn_is_zero(k) && dtls_bn_cmp(k, k_dtls_p384_n) < 0) return true;
    }
    return false;
}

static bool dtls_p384_sign_es384_raw(const uint8_t priv48[48], const uint8_t *msg, size_t msg_len, uint8_t sig96[96]) {
    dtls_p384_init_mont();
    uint32_t d[12];
    dtls_bn_from_be48(d, priv48);
    if (dtls_bn_is_zero(d) || dtls_bn_cmp(d, k_dtls_p384_n) >= 0) return false;

    uint8_t hash[48];
    dtls_sha384_bytes(msg, msg_len, hash);
    uint32_t z[12];
    dtls_bn_from_be48(z, hash);
    while (dtls_bn_cmp(z, k_dtls_p384_n) >= 0) dtls_bn_sub(z, z, k_dtls_p384_n);

    for (int attempt = 0; attempt < 16; attempt++) {
        uint32_t k[12], rx[12], r[12], s[12], kinv[12], rd[12], sum[12];
        if (!dtls_p384_random_scalar(k)) return false;
        if (!dtls_p384_scalar_mul_g(rx, k)) continue;
        memcpy(r, rx, sizeof(r));
        while (dtls_bn_cmp(r, k_dtls_p384_n) >= 0) dtls_bn_sub(r, r, k_dtls_p384_n);
        if (dtls_bn_is_zero(r)) continue;

        dtls_sc_mul(rd, r, d);
        dtls_bn_mod_add(sum, z, rd, k_dtls_p384_n);
        dtls_sc_inv(kinv, k);
        dtls_sc_mul(s, kinv, sum);
        if (dtls_bn_is_zero(s)) continue;

        dtls_bn_to_be48(sig96, r);
        dtls_bn_to_be48(sig96 + 48, s);
        return true;
    }
    return false;
}

/* ==================== X.509 v3 Self-Signed P-384 DER Certificate ==================== */

static size_t dtls_der_write_tag_len(uint8_t *out, uint8_t tag, size_t len) {
    size_t p = 0;
    out[p++] = tag;
    if (len < 128u) {
        out[p++] = (uint8_t)len;
    } else if (len < 256u) {
        out[p++] = 0x81u;
        out[p++] = (uint8_t)len;
    } else {
        out[p++] = 0x82u;
        out[p++] = (uint8_t)(len >> 8);
        out[p++] = (uint8_t)(len & 0xFFu);
    }
    return p;
}

bool lw_p384_self_signed_cert_der(lw_csl_u8 priv48, lw_csl_u8 pub96, gs_rref out) {
    if (priv48.len != 48 || !priv48.data) return false;
    if (pub96.len != 96 || !pub96.data) return false;

    /* [0] EXPLICIT INTEGER 2 (X.509 v3) */
    static const uint8_t k_version_v3[5] = { 0xA0, 0x03, 0x02, 0x01, 0x02 };

    /* AlgorithmIdentifier: ecdsa-with-SHA384 (1.2.840.10045.4.3.3), parameters omitted */
    static const uint8_t k_alg_ecdsa_sha384[12] = {
        0x30, 0x0A, 0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x03
    };

    /* Name: CN=LivingWorld (UTF8String) */
    static const uint8_t k_dn_livingworld[24] = {
        0x30, 0x16, 0x31, 0x14, 0x30, 0x12,
        0x06, 0x03, 0x55, 0x04, 0x03,
        0x0C, 0x0B, 'L','i','v','i','n','g','W','o','r','l','d'
    };

    /* Validity: 2025-01-01 00:00:00 UTC to 2035-01-01 00:00:00 UTC (UTCTime per RFC 5280) */
    static const uint8_t k_validity[32] = {
        0x30, 0x1E,
        0x17, 0x0D, '2','5','0','1','0','1','0','0','0','0','0','0','Z',
        0x17, 0x0D, '3','5','0','1','0','1','0','0','0','0','0','0','Z'
    };

    /* SubjectPublicKeyInfo prefix for secp384r1 uncompressed point (24B + 96B = 120B) */
    static const uint8_t k_spki_prefix[24] = {
        0x30, 0x76, 0x30, 0x10, 0x06, 0x07, 0x2A, 0x86,
        0x48, 0xCE, 0x3D, 0x02, 0x01, 0x06, 0x05, 0x2B,
        0x81, 0x04, 0x00, 0x22, 0x03, 0x62, 0x00, 0x04
    };

    /* Random positive 8-byte serial number (MSB cleared, bit 6 set so no leading 0x00 needed) */
    uint8_t serial[8];
    if (!dtls_csprng_fill(serial, sizeof(serial))) return false;
    serial[0] = (uint8_t)((serial[0] & 0x3Fu) | 0x40u);

    uint8_t tbs_body[320];
    size_t b = 0;
    memcpy(tbs_body + b, k_version_v3, sizeof(k_version_v3)); b += sizeof(k_version_v3);
    tbs_body[b++] = 0x02u;
    tbs_body[b++] = 8u;
    memcpy(tbs_body + b, serial, 8); b += 8;
    memcpy(tbs_body + b, k_alg_ecdsa_sha384, sizeof(k_alg_ecdsa_sha384)); b += sizeof(k_alg_ecdsa_sha384);
    memcpy(tbs_body + b, k_dn_livingworld, sizeof(k_dn_livingworld)); b += sizeof(k_dn_livingworld);
    memcpy(tbs_body + b, k_validity, sizeof(k_validity)); b += sizeof(k_validity);
    memcpy(tbs_body + b, k_dn_livingworld, sizeof(k_dn_livingworld)); b += sizeof(k_dn_livingworld);
    memcpy(tbs_body + b, k_spki_prefix, sizeof(k_spki_prefix)); b += sizeof(k_spki_prefix);
    memcpy(tbs_body + b, pub96.data, 96); b += 96;

    uint8_t tbs[360];
    size_t tbs_hdr = dtls_der_write_tag_len(tbs, 0x30u, b);
    memcpy(tbs + tbs_hdr, tbs_body, b);
    size_t tbs_len = tbs_hdr + b;

    uint8_t raw_sig[96];
    if (!dtls_p384_sign_es384_raw(priv48.data, tbs, tbs_len, raw_sig)) return false;

    uint8_t sig_der[112];
    size_t sig_der_len = dtls_raw96_to_der_buf(raw_sig, sig_der);

    /* BIT STRING wrapping sig_der: 0x03 <len> 0x00 <sig_der> */
    uint8_t sig_bitstr[120];
    size_t sb_hdr = dtls_der_write_tag_len(sig_bitstr, 0x03u, sig_der_len + 1u);
    sig_bitstr[sb_hdr] = 0x00u;
    memcpy(sig_bitstr + sb_hdr + 1u, sig_der, sig_der_len);
    size_t sb_len = sb_hdr + 1u + sig_der_len;

    size_t cert_body_len = tbs_len + sizeof(k_alg_ecdsa_sha384) + sb_len;
    uint8_t cert[640];
    size_t c = dtls_der_write_tag_len(cert, 0x30u, cert_body_len);
    memcpy(cert + c, tbs, tbs_len); c += tbs_len;
    memcpy(cert + c, k_alg_ecdsa_sha384, sizeof(k_alg_ecdsa_sha384)); c += sizeof(k_alg_ecdsa_sha384);
    memcpy(cert + c, sig_bitstr, sb_len); c += sb_len;

    gs_bld_append(out, cert, c);
    return true;
}
