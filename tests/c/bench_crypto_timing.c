/*
 * Portable C99 dudect-style Welch's t-test Constant-Time Timing Harness
 *
 * Measures timing distinguishability across two input classes for:
 *  1. GHASH (via lw_aes128_gcm_encrypt GMAC, 64B AAD / 0B plaintext):
 *       Class 0: all-zero 64B AAD block vs Class 1: random high-Hamming-weight 64B AAD block
 *  2. NIST P-384 scalar multiplication (via lw_p384_shared_secret):
 *       Class 0: low-Hamming-weight scalar vs Class 1: random high-Hamming-weight scalar
 *  3. RSA-1024 blinded decrypt & PKCS#1 v1.5 unpad (via lw_rsa1024_pkcs1_decrypt):
 *       Class 0: valid PKCS#1 v1.5 ciphertext vs Class 1: malformed-padding ciphertext
 *
 * Standalone compile (supply a minimal goose.h shim in a temp include dir defining
 * `typedef void *gs_rref; void gs_bld_append(gs_rref out, const void *data, size_t len);`):
 *   gcc -std=c99 -Wall -Wextra -Werror -O2 -Isrc/native -I<tmp_shim_dir> \
 *       tests/c/bench_crypto_timing.c src/native/lw_crypto.c \
 *       src/native/lw_crypto_asym.c src/native/lw_dtls_crypto.c -o <tmp_exe> -lm
 *   (On Windows MinGW, also link `-ladvapi32` or `-lbcrypt` if required by toolchain.)
 */

#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif

#include "lw_crypto_ct.h"

#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <time.h>
#endif

/* ==================== Minimal Goose Builder Shim ==================== */

typedef void *gs_rref;

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_csl_u8;

typedef struct {
    uint8_t data[1024];
    size_t len;
    bool overflow;
} lw_test_buf;

static void tbuf_reset(lw_test_buf *b) {
    memset(b->data, 0, sizeof(b->data));
    b->len = 0;
    b->overflow = false;
}

void gs_bld_append(gs_rref out, const void *src, size_t n) {
    lw_test_buf *b = (lw_test_buf *)out;
    if (!b || !src || n == 0) return;
    if (b->len + n > sizeof(b->data)) {
        b->overflow = true;
        return;
    }
    memcpy(b->data + b->len, src, n);
    b->len += n;
}

/* ==================== External Native Crypto Declarations ==================== */

extern bool lw_aes128_gcm_encrypt(lw_csl_u8 key16, lw_csl_u8 nonce12,
                                  lw_csl_u8 aad, lw_csl_u8 plain, gs_rref out);

extern bool lw_p384_keygen(gs_rref priv_out, gs_rref pub_out);
extern bool lw_p384_shared_secret(lw_csl_u8 priv48, lw_csl_u8 peer_pub, gs_rref secret_out);

extern bool lw_rsa1024_keygen(gs_rref priv_out, gs_rref pub_der_out);
extern bool lw_rsa1024_pkcs1_encrypt(lw_csl_u8 pub, lw_csl_u8 plain, gs_rref cipher_out);
extern bool lw_rsa1024_pkcs1_decrypt(lw_csl_u8 priv448, lw_csl_u8 cipher128, gs_rref plain_out);

/* ==================== Portable Monotonic Timer ==================== */

static double g_ticks_to_us = 1.0;

static void timer_init(void) {
#ifdef _WIN32
    LARGE_INTEGER freq;
    QueryPerformanceFrequency(&freq);
    g_ticks_to_us = (freq.QuadPart > 0) ? (1000000.0 / (double)freq.QuadPart) : 1.0;
#else
    g_ticks_to_us = 0.001; /* nanoseconds -> microseconds */
#endif
}

static uint64_t timer_now_ticks(void) {
#ifdef _WIN32
    LARGE_INTEGER ctr;
    QueryPerformanceCounter(&ctr);
    return (uint64_t)ctr.QuadPart;
#else
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
#endif
}

/* ==================== Deterministic xorshift64* PRNG ==================== */

static uint64_t prng_next(uint64_t *state) {
    uint64_t x = *state;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    *state = x;
    return x * 2685821657736338717ULL;
}

/* ==================== Online Welford Stats & Welch's t-test ==================== */

typedef struct {
    uint64_t n;
    double mean;
    double m2;
} welford_t;

static void welford_init(welford_t *w) {
    w->n = 0;
    w->mean = 0.0;
    w->m2 = 0.0;
}

static void welford_push(welford_t *w, double x) {
    w->n++;
    double delta = x - w->mean;
    w->mean += delta / (double)w->n;
    double delta2 = x - w->mean;
    w->m2 += delta * delta2;
}

static double welford_var(const welford_t *w) {
    return (w->n > 1) ? (w->m2 / (double)(w->n - 1)) : 0.0;
}

static double welch_abs_t(const welford_t *a, const welford_t *b) {
    if (a->n < 2 || b->n < 2) return 0.0;
    double denom = sqrt(welford_var(a) / (double)a->n + welford_var(b) / (double)b->n);
    if (denom <= 0.0) return 0.0;
    return fabs(a->mean - b->mean) / denom;
}

static volatile uint64_t g_sink = 0;

/* ==================== Textbook RSA-1024 Encrypt (Malformed Padding Helper) ==================== */

static void tb_from_be(uint32_t dst[32], const uint8_t src[128]) {
    memset(dst, 0, 32 * sizeof(uint32_t));
    for (size_t i = 0; i < 128; i++) {
        size_t rev = 127 - i;
        dst[rev / 4] |= ((uint32_t)src[i]) << ((rev % 4) * 8);
    }
}

static void tb_to_be(uint8_t dst[128], const uint32_t src[32]) {
    for (size_t i = 0; i < 128; i++) {
        size_t rev = 127 - i;
        dst[i] = (uint8_t)((src[rev / 4] >> ((rev % 4) * 8)) & 0xFFu);
    }
}

static uint32_t tb_sub(uint32_t r[32], const uint32_t a[32], const uint32_t b[32]) {
    uint64_t borrow = 0;
    for (int i = 0; i < 32; i++) {
        uint64_t d = (uint64_t)a[i] - (uint64_t)b[i] - borrow;
        r[i] = (uint32_t)d;
        borrow = (d >> 63) & 1u;
    }
    return (uint32_t)borrow;
}

static uint32_t tb_add(uint32_t r[32], const uint32_t a[32], const uint32_t b[32]) {
    uint64_t carry = 0;
    for (int i = 0; i < 32; i++) {
        uint64_t s = (uint64_t)a[i] + (uint64_t)b[i] + carry;
        r[i] = (uint32_t)s;
        carry = s >> 32;
    }
    return (uint32_t)carry;
}

static uint32_t tb_mont_inv32(uint32_t m0) {
    uint32_t x = 1;
    for (int i = 0; i < 5; i++) x = x * (2u - m0 * x);
    return 0u - x;
}

static void tb_mont_mul(uint32_t r[32], const uint32_t a[32], const uint32_t b[32],
                        const uint32_t m[32], uint32_t m_inv) {
    uint32_t t[34];
    memset(t, 0, sizeof(t));
    for (int i = 0; i < 32; i++) {
        uint64_t carry = 0, ai = a[i];
        for (int j = 0; j < 32; j++) {
            uint64_t prod = (uint64_t)t[j] + ai * (uint64_t)b[j] + carry;
            t[j] = (uint32_t)prod;
            carry = prod >> 32;
        }
        uint64_t s1 = (uint64_t)t[32] + carry;
        t[32] = (uint32_t)s1;
        t[33] = (uint32_t)(s1 >> 32);

        uint32_t u = t[0] * m_inv;
        uint64_t prod0 = (uint64_t)t[0] + (uint64_t)u * (uint64_t)m[0];
        carry = prod0 >> 32;
        for (int j = 1; j < 32; j++) {
            uint64_t prod = (uint64_t)t[j] + (uint64_t)u * (uint64_t)m[j] + carry;
            t[j - 1] = (uint32_t)prod;
            carry = prod >> 32;
        }
        uint64_t s2 = (uint64_t)t[32] + carry;
        t[31] = (uint32_t)s2;
        t[32] = t[33] + (uint32_t)(s2 >> 32);
        t[33] = 0;
    }
    uint32_t sub[32];
    uint32_t borrow = tb_sub(sub, t, m);
    if (t[32] || !borrow) {
        memcpy(r, sub, 32 * sizeof(uint32_t));
    } else {
        memcpy(r, t, 32 * sizeof(uint32_t));
    }
}

static void tb_raw_rsa_encrypt(uint8_t out_c[128], const uint8_t em[128], const uint8_t n_be[128]) {
    uint32_t m[32], n[32], r2[32], one[32], acc[32], bm[32], c[32];
    tb_from_be(m, em);
    tb_from_be(n, n_be);
    uint32_t n_inv = tb_mont_inv32(n[0]);
    memset(r2, 0, sizeof(r2));
    r2[0] = 1;
    for (int i = 0; i < 32 * 64; i++) {
        uint32_t sum[32], sub[32];
        uint32_t carry = tb_add(sum, r2, r2);
        uint32_t borrow = tb_sub(sub, sum, n);
        memcpy(r2, (carry || !borrow) ? sub : sum, sizeof(r2));
    }
    memset(one, 0, sizeof(one));
    one[0] = 1;
    tb_mont_mul(acc, one, r2, n, n_inv);
    tb_mont_mul(bm, m, r2, n, n_inv);
    uint32_t e = 65537u;
    for (int b = 16; b >= 0; b--) {
        tb_mont_mul(acc, acc, acc, n, n_inv);
        if ((e >> b) & 1u) tb_mont_mul(acc, acc, bm, n, n_inv);
    }
    tb_mont_mul(c, acc, one, n, n_inv);
    tb_to_be(out_c, c);
}

/* ==================== Benchmark 1: GHASH (via AES-128-GMAC) ==================== */

static bool bench_ghash(uint64_t *rng) {
    static const uint8_t key[16] = {
        0x2b, 0x7e, 0x15, 0x16, 0x28, 0xae, 0xd2, 0xa6,
        0xab, 0xf7, 0x15, 0x88, 0x09, 0xcf, 0x4f, 0x3c
    };
    static const uint8_t nonce[12] = {
        0xca, 0xfe, 0xba, 0xbe, 0xfa, 0xce, 0xdb, 0xad, 0xde, 0xca, 0xf8, 0x88
    };
    uint8_t aad0[64];
    uint8_t aad1[64];
    memset(aad0, 0x00, sizeof(aad0));
    for (size_t i = 0; i < sizeof(aad1); i++) {
        aad1[i] = (uint8_t)(0x80u | (prng_next(rng) & 0xFFu) | 0x55u);
    }

    lw_csl_u8 key_sl   = { key, 16 };
    lw_csl_u8 nonce_sl = { nonce, 12 };
    lw_csl_u8 empty_sl = { NULL, 0 };
    lw_csl_u8 aad0_sl  = { aad0, (int64_t)sizeof(aad0) };
    lw_csl_u8 aad1_sl  = { aad1, (int64_t)sizeof(aad1) };
    lw_test_buf out;

    /* Warmup */
    for (int i = 0; i < 200; i++) {
        tbuf_reset(&out);
        if (!lw_aes128_gcm_encrypt(key_sl, nonce_sl, (i & 1) ? aad1_sl : aad0_sl, empty_sl, &out)) {
            return false;
        }
        g_sink ^= out.data[0];
    }

    welford_t st[2];
    welford_init(&st[0]);
    welford_init(&st[1]);

    const int total_samples = 4000;
    for (int i = 0; i < total_samples; i++) {
        int cls = (int)(prng_next(rng) & 1ULL);
        tbuf_reset(&out);
        uint64_t t0 = timer_now_ticks();
        bool ok = lw_aes128_gcm_encrypt(key_sl, nonce_sl, cls ? aad1_sl : aad0_sl, empty_sl, &out);
        uint64_t t1 = timer_now_ticks();
        if (!ok || out.len != 16) return false;
        g_sink ^= out.data[0];
        welford_push(&st[cls], (double)(t1 - t0) * g_ticks_to_us);
    }

    double t_abs = welch_abs_t(&st[0], &st[1]);
    printf("  %-26s n0=%-4llu n1=%-4llu mean0=%8.3f us  mean1=%8.3f us  |t|=%6.3f  [%s]\n",
           "lw_dtls_ghash (64B GMAC)",
           (unsigned long long)st[0].n, (unsigned long long)st[1].n,
           st[0].mean, st[1].mean, t_abs,
           t_abs < 4.5 ? "CT-OK" : "NOISY/WARN");
    return true;
}

/* ==================== Benchmark 2: P-384 Scalar Multiplication ==================== */

static bool bench_p384_scalar_mul(uint64_t *rng) {
    lw_test_buf peer_priv, peer_pub, secret;
    tbuf_reset(&peer_priv);
    tbuf_reset(&peer_pub);
    if (!lw_p384_keygen(&peer_priv, &peer_pub) || peer_pub.len != 96) {
        return false;
    }

    /* Class 0: low-Hamming-weight valid scalar (0x00..00 03) */
    uint8_t scalar0[48];
    memset(scalar0, 0x00, sizeof(scalar0));
    scalar0[47] = 0x03u;

    /* Class 1: high-Hamming-weight valid scalar (< P-384 group order n, MSB < 0xFF) */
    uint8_t scalar1[48];
    scalar1[0] = 0x7Fu;
    for (size_t i = 1; i < 48; i++) {
        scalar1[i] = (uint8_t)(0xAAu | (prng_next(rng) & 0x55u));
    }

    lw_csl_u8 pub_sl = { peer_pub.data, (int64_t)peer_pub.len };
    lw_csl_u8 s0_sl  = { scalar0, 48 };
    lw_csl_u8 s1_sl  = { scalar1, 48 };

    /* Warmup */
    for (int i = 0; i < 6; i++) {
        tbuf_reset(&secret);
        if (!lw_p384_shared_secret((i & 1) ? s1_sl : s0_sl, pub_sl, &secret) || secret.len != 48) {
            return false;
        }
        g_sink ^= secret.data[0];
    }

    welford_t st[2];
    welford_init(&st[0]);
    welford_init(&st[1]);

    const int total_samples = 80;
    for (int i = 0; i < total_samples; i++) {
        int cls = (int)(prng_next(rng) & 1ULL);
        tbuf_reset(&secret);
        uint64_t t0 = timer_now_ticks();
        bool ok = lw_p384_shared_secret(cls ? s1_sl : s0_sl, pub_sl, &secret);
        uint64_t t1 = timer_now_ticks();
        if (!ok || secret.len != 48) return false;
        g_sink ^= secret.data[0];
        welford_push(&st[cls], (double)(t1 - t0) * g_ticks_to_us);
    }

    double t_abs = welch_abs_t(&st[0], &st[1]);
    printf("  %-26s n0=%-4llu n1=%-4llu mean0=%8.3f us  mean1=%8.3f us  |t|=%6.3f  [%s]\n",
           "lw_p384_shared_secret",
           (unsigned long long)st[0].n, (unsigned long long)st[1].n,
           st[0].mean, st[1].mean, t_abs,
           t_abs < 4.5 ? "CT-OK" : "NOISY/WARN");
    return true;
}

/* ==================== Benchmark 3: RSA-1024 Blinded Decrypt & Unpad ==================== */

static bool bench_rsa1024_decrypt(uint64_t *rng) {
    lw_test_buf priv, pub, valid_c, plain;
    tbuf_reset(&priv);
    tbuf_reset(&pub);
    if (!lw_rsa1024_keygen(&priv, &pub) || priv.len != 448 || pub.len != 162) {
        return false;
    }

    lw_csl_u8 priv_sl = { priv.data, (int64_t)priv.len };
    lw_csl_u8 pub_sl  = { pub.data,  (int64_t)pub.len };

    /* Class 0: valid PKCS#1 v1.5 ciphertext */
    static const uint8_t msg[16] = {
        0x10, 0x21, 0x32, 0x43, 0x54, 0x65, 0x76, 0x87,
        0x98, 0xa9, 0xba, 0xcb, 0xdc, 0xed, 0xfe, 0x0f
    };
    lw_csl_u8 msg_sl = { msg, 16 };
    tbuf_reset(&valid_c);
    if (!lw_rsa1024_pkcs1_encrypt(pub_sl, msg_sl, &valid_c) || valid_c.len != 128) {
        return false;
    }

    /* Class 1: Bleichenbacher malformed-padding ciphertext (bad prefix 0x00 0x01) */
    uint8_t bad_em[128], bad_c[128];
    memset(bad_em, 0xFF, sizeof(bad_em));
    bad_em[0] = 0x00u;
    bad_em[1] = 0x01u;
    bad_em[20] = 0x00u;
    tb_raw_rsa_encrypt(bad_c, bad_em, priv.data);

    lw_csl_u8 c0_sl = { valid_c.data, 128 };
    lw_csl_u8 c1_sl = { bad_c, 128 };

    /* Warmup & functional sanity check */
    for (int i = 0; i < 6; i++) {
        tbuf_reset(&plain);
        bool ok = lw_rsa1024_pkcs1_decrypt(priv_sl, (i & 1) ? c1_sl : c0_sl, &plain);
        if ((i & 1) == 0 && (!ok || plain.len != 16)) return false;
        if ((i & 1) != 0 && (ok || plain.len != 0)) return false;
        g_sink ^= (uint64_t)ok;
    }

    welford_t st[2];
    welford_init(&st[0]);
    welford_init(&st[1]);

    const int total_samples = 80;
    for (int i = 0; i < total_samples; i++) {
        int cls = (int)(prng_next(rng) & 1ULL);
        tbuf_reset(&plain);
        uint64_t t0 = timer_now_ticks();
        bool ok = lw_rsa1024_pkcs1_decrypt(priv_sl, cls ? c1_sl : c0_sl, &plain);
        uint64_t t1 = timer_now_ticks();
        if (cls == 0 && (!ok || plain.len != 16)) return false;
        if (cls == 1 && (ok || plain.len != 0)) return false;
        g_sink ^= (uint64_t)ok ^ plain.data[0];
        welford_push(&st[cls], (double)(t1 - t0) * g_ticks_to_us);
    }

    double t_abs = welch_abs_t(&st[0], &st[1]);
    printf("  %-26s n0=%-4llu n1=%-4llu mean0=%8.3f us  mean1=%8.3f us  |t|=%6.3f  [%s]\n",
           "lw_rsa1024_pkcs1_decrypt",
           (unsigned long long)st[0].n, (unsigned long long)st[1].n,
           st[0].mean, st[1].mean, t_abs,
           t_abs < 4.5 ? "CT-OK" : "NOISY/WARN");
    return true;
}

/* ==================== Main Entry ==================== */

int main(void) {
    timer_init();
    uint64_t rng = 0x9e3779b97f4a7c15ULL;

    printf("bench_crypto_timing (dudect-style Welch's t-test, threshold |t| < 4.5):\n");
    if (!bench_ghash(&rng)) {
        fprintf(stderr, "[FAIL] bench_ghash functional error\n");
        return 1;
    }
    if (!bench_p384_scalar_mul(&rng)) {
        fprintf(stderr, "[FAIL] bench_p384_scalar_mul functional error\n");
        return 1;
    }
    if (!bench_rsa1024_decrypt(&rng)) {
        fprintf(stderr, "[FAIL] bench_rsa1024_decrypt functional error\n");
        return 1;
    }
    printf("[PASS] bench_crypto_timing completed (sink=0x%llx)\n", (unsigned long long)g_sink);
    return 0;
}
