/*
 * Standalone C99 Test for RSA-1024 Multiplicative Blinding & Constant-Time PKCS#1 v1.5 Unpadding (CRYPTO-06)
 *
 * Tests:
 *  1. Valid RSA-1024 PKCS#1 v1.5 encrypt/decrypt roundtrips (0B, 1B, 16B shared secret, 32B, 117B max)
 *  2. Repeated decryptions of the same ciphertext under randomized multiplicative blinding
 *  3. Bleichenbacher malformed-padding rejection:
 *     - bad prefix (0x00 0x01 and 0x01 0x02)
 *     - too-short PS (< 8 non-zero bytes before 0x00 separator)
 *     - missing 0x00 separator
 *     - zero ciphertext
 *     - out-of-range ciphertext (c == n, c == 0xFF..FF)
 */

#include "lw_crypto_ct.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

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

extern bool lw_rsa1024_keygen(gs_rref priv_out, gs_rref pub_der_out);
extern bool lw_rsa1024_pkcs1_encrypt(lw_csl_u8 pub, lw_csl_u8 plain, gs_rref cipher_out);
extern bool lw_rsa1024_pkcs1_decrypt(lw_csl_u8 priv448, lw_csl_u8 cipher128, gs_rref plain_out);

/* Minimal 1024-bit textbook RSA public exponentiation (m^65537 mod n) for crafting malformed-padding ciphertexts. */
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

static int g_pass = 0;
static int g_fail = 0;

static void check(bool cond, const char *name) {
    if (cond) {
        g_pass++;
    } else {
        g_fail++;
        fprintf(stderr, "[FAIL] %s\n", name);
    }
}

int main(void) {
    lw_test_buf priv, pub, cipher, plain;
    tbuf_reset(&priv);
    tbuf_reset(&pub);
    check(lw_rsa1024_keygen(&priv, &pub), "rsa1024_keygen");
    check(priv.len == 448 && pub.len == 162, "rsa1024_key_sizes");

    lw_csl_u8 priv_sl = { priv.data, (int64_t)priv.len };
    lw_csl_u8 pub_sl  = { pub.data,  (int64_t)pub.len };
    const uint8_t *n_be = priv.data;

    /* 1. Valid encrypt/decrypt roundtrips across boundary plaintext sizes */
    const size_t sizes[5] = { 0, 1, 16, 32, 117 };
    for (int si = 0; si < 5; si++) {
        uint8_t msg[117];
        for (size_t i = 0; i < sizes[si]; i++) msg[i] = (uint8_t)(0x31u + i);
        lw_csl_u8 msg_sl = { msg, (int64_t)sizes[si] };

        tbuf_reset(&cipher);
        check(lw_rsa1024_pkcs1_encrypt(pub_sl, msg_sl, &cipher), "encrypt_valid");
        check(cipher.len == 128, "cipher_len_128");

        lw_csl_u8 c_sl = { cipher.data, (int64_t)cipher.len };
        tbuf_reset(&plain);
        check(lw_rsa1024_pkcs1_decrypt(priv_sl, c_sl, &plain), "decrypt_valid");
        check(plain.len == sizes[si], "decrypt_len_match");
        check(sizes[si] == 0 || memcmp(plain.data, msg, sizes[si]) == 0, "decrypt_bytes_match");
    }

    /* 2. Repeated decryptions of the same ciphertext under randomized blinding */
    {
        uint8_t secret[16] = { 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16 };
        lw_csl_u8 s_sl = { secret, 16 };
        tbuf_reset(&cipher);
        check(lw_rsa1024_pkcs1_encrypt(pub_sl, s_sl, &cipher), "encrypt_repeat");
        lw_csl_u8 c_sl = { cipher.data, 128 };
        for (int iter = 0; iter < 16; iter++) {
            tbuf_reset(&plain);
            bool ok = lw_rsa1024_pkcs1_decrypt(priv_sl, c_sl, &plain);
            check(ok && plain.len == 16 && memcmp(plain.data, secret, 16) == 0, "decrypt_repeat_blinding");
        }
    }

    /* 3a. Bleichenbacher malformed prefix: 0x00 0x01 */
    {
        uint8_t em[128], bad_c[128];
        memset(em, 0xFF, sizeof(em));
        em[0] = 0x00; em[1] = 0x01; em[20] = 0x00;
        tb_raw_rsa_encrypt(bad_c, em, n_be);
        tbuf_reset(&plain);
        lw_csl_u8 c_sl = { bad_c, 128 };
        check(!lw_rsa1024_pkcs1_decrypt(priv_sl, c_sl, &plain) && plain.len == 0, "reject_bad_prefix_00_01");
    }

    /* 3b. Bleichenbacher malformed prefix: 0x01 0x02 */
    {
        uint8_t em[128], bad_c[128];
        memset(em, 0xAA, sizeof(em));
        em[0] = 0x01; em[1] = 0x02; em[20] = 0x00;
        tb_raw_rsa_encrypt(bad_c, em, n_be);
        tbuf_reset(&plain);
        lw_csl_u8 c_sl = { bad_c, 128 };
        check(!lw_rsa1024_pkcs1_decrypt(priv_sl, c_sl, &plain) && plain.len == 0, "reject_bad_prefix_01_02");
    }

    /* 3c. Too-short PS (< 8 non-zero bytes: 0x00 separator at index 9 -> only 7 PS bytes) */
    {
        uint8_t em[128], bad_c[128];
        memset(em, 0x55, sizeof(em));
        em[0] = 0x00; em[1] = 0x02; em[9] = 0x00;
        tb_raw_rsa_encrypt(bad_c, em, n_be);
        tbuf_reset(&plain);
        lw_csl_u8 c_sl = { bad_c, 128 };
        check(!lw_rsa1024_pkcs1_decrypt(priv_sl, c_sl, &plain) && plain.len == 0, "reject_short_ps_7bytes");
    }

    /* 3d. Missing 0x00 separator */
    {
        uint8_t em[128], bad_c[128];
        memset(em, 0x77, sizeof(em));
        em[0] = 0x00; em[1] = 0x02;
        tb_raw_rsa_encrypt(bad_c, em, n_be);
        tbuf_reset(&plain);
        lw_csl_u8 c_sl = { bad_c, 128 };
        check(!lw_rsa1024_pkcs1_decrypt(priv_sl, c_sl, &plain) && plain.len == 0, "reject_missing_separator");
    }

    /* 3e. Zero ciphertext */
    {
        uint8_t zero_c[128];
        memset(zero_c, 0, sizeof(zero_c));
        tbuf_reset(&plain);
        lw_csl_u8 c_sl = { zero_c, 128 };
        check(!lw_rsa1024_pkcs1_decrypt(priv_sl, c_sl, &plain) && plain.len == 0, "reject_zero_ciphertext");
    }

    /* 3f. Out-of-range ciphertext (c == n and c == 0xFF..FF) */
    {
        uint8_t max_c[128];
        memset(max_c, 0xFF, sizeof(max_c));
        tbuf_reset(&plain);
        lw_csl_u8 cn_sl = { n_be, 128 };
        lw_csl_u8 cm_sl = { max_c, 128 };
        check(!lw_rsa1024_pkcs1_decrypt(priv_sl, cn_sl, &plain) && plain.len == 0, "reject_c_eq_n");
        check(!lw_rsa1024_pkcs1_decrypt(priv_sl, cm_sl, &plain) && plain.len == 0, "reject_c_all_ff");
    }

    printf("[%s] test_rsa_blinding: %d passed, %d failed\n", g_fail == 0 ? "PASS" : "FAIL", g_pass, g_fail);
    return g_fail == 0 ? 0 : 1;
}
