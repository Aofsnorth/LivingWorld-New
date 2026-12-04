/*
 * LivingWorld Native C99 Shim - P-384 ECDSA Sign, SHA-384 & X.509 v3 DER Cert (lw_dtls_x509.c)
 *
 * Extracted from lw_dtls_crypto.c (ADR-0006).
 */

#include "goose.h"
#include "lw_crypto_ct.h"
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_csl_u8;

extern bool dtls_csprng_fill(uint8_t *buf, size_t len);

static inline uint64_t dtls_rotr64(uint64_t x, uint32_t n) {
    return (x >> n) | (x << (64u - n));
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
    lw_secure_zero(w, sizeof(w));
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
    lw_secure_zero(state, sizeof(state));
    lw_secure_zero(tail, sizeof(tail));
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

static lw_once_t g_dtls_p384_once = LW_ONCE_INIT;
static uint32_t g_dtls_pinv = 0;
static uint32_t g_dtls_pr2[12];
static uint32_t g_dtls_pone[12];
static uint32_t g_dtls_ninv = 0;
static uint32_t g_dtls_nr2[12];

static uint32_t dtls_bn_is_zero_mask(const uint32_t a[12]) {
    uint32_t v = 0;
    for (int i = 0; i < 12; i++) v |= a[i];
    return lw_ct_is_zero_u32(v);
}

static bool dtls_bn_is_zero(const uint32_t a[12]) {
    return dtls_bn_is_zero_mask(a) != 0u;
}

static int dtls_bn_cmp(const uint32_t a[12], const uint32_t b[12]) {
    uint32_t gt = 0;
    uint32_t lt = 0;
    for (int i = 11; i >= 0; i--) {
        uint64_t diff_ab = (uint64_t)a[i] - (uint64_t)b[i];
        uint64_t diff_ba = (uint64_t)b[i] - (uint64_t)a[i];
        uint32_t a_lt_b = (uint32_t)((diff_ab >> 63) & 1u);
        uint32_t a_gt_b = (uint32_t)((diff_ba >> 63) & 1u);
        uint32_t undecided = (gt | lt) ^ 1u;
        lt |= a_lt_b & undecided;
        gt |= a_gt_b & undecided;
    }
    return (int)gt - (int)lt;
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
    uint32_t sum[12], sub[12];
    uint32_t c = dtls_bn_add(sum, a, b);
    uint32_t borrow = dtls_bn_sub(sub, sum, m);
    uint32_t reduce_mask = lw_ct_mask_from_bit(c | (borrow ^ 1u));
    for (int i = 0; i < 12; i++) {
        r[i] = lw_ct_select_u32(reduce_mask, sub[i], sum[i]);
    }
    lw_secure_zero(sum, sizeof(sum));
    lw_secure_zero(sub, sizeof(sub));
}

static void dtls_bn_mod_sub(uint32_t r[12], const uint32_t a[12], const uint32_t b[12], const uint32_t m[12]) {
    uint32_t diff[12], added[12];
    uint32_t borrow = dtls_bn_sub(diff, a, b);
    dtls_bn_add(added, diff, m);
    uint32_t mask = lw_ct_mask_from_bit(borrow);
    for (int i = 0; i < 12; i++) {
        r[i] = lw_ct_select_u32(mask, added[i], diff[i]);
    }
    lw_secure_zero(diff, sizeof(diff));
    lw_secure_zero(added, sizeof(added));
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
    uint32_t sub[12];
    uint32_t borrow = dtls_bn_sub(sub, t, m);
    uint32_t need_sub = lw_ct_is_nonzero_u32(t[12]) | lw_ct_mask_from_bit(borrow ^ 1u);
    for (int i = 0; i < 12; i++) {
        r[i] = lw_ct_select_u32(need_sub, sub[i], t[i]);
    }
    lw_secure_zero(t, sizeof(t));
    lw_secure_zero(sub, sizeof(sub));
}

static void dtls_p384_init_mont_once(void) {
    g_dtls_pinv = dtls_mont_inv32(k_dtls_p384_p[0]);
    dtls_mont_r2(g_dtls_pr2, k_dtls_p384_p);
    uint32_t one[12];
    memset(one, 0, sizeof(one));
    one[0] = 1;
    dtls_mont_mul(g_dtls_pone, one, g_dtls_pr2, k_dtls_p384_p, g_dtls_pinv);
    g_dtls_ninv = dtls_mont_inv32(k_dtls_p384_n[0]);
    dtls_mont_r2(g_dtls_nr2, k_dtls_p384_n);
}

static void dtls_p384_init_mont(void) {
    lw_call_once(&g_dtls_p384_once, dtls_p384_init_mont_once);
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
    lw_secure_zero(acc, sizeof(acc));
}

typedef struct {
    uint32_t x[12];
    uint32_t y[12];
    uint32_t z[12];
    uint32_t inf;
} dtls_p384_jac;

static void dtls_jac_ct_select(dtls_p384_jac *dst, const dtls_p384_jac *src, uint32_t mask) {
    lw_ct_cond_copy_u32(mask, dst->x, src->x, 12);
    lw_ct_cond_copy_u32(mask, dst->y, src->y, 12);
    lw_ct_cond_copy_u32(mask, dst->z, src->z, 12);
    dst->inf = lw_ct_select_u32(mask, src->inf, dst->inf);
}

static void dtls_p384_jac_dbl(dtls_p384_jac *r, const dtls_p384_jac *p) {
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

    uint32_t is_inf = p->inf | dtls_bn_is_zero_mask(p->y);
    uint32_t keep = ~is_inf;
    for (int i = 0; i < 12; i++) {
        r->x[i] = x3[i] & keep;
        r->y[i] = y3[i] & keep;
        r->z[i] = z3[i] & keep;
    }
    r->inf = is_inf;

    lw_secure_zero(delta, sizeof(delta));
    lw_secure_zero(gamma, sizeof(gamma));
    lw_secure_zero(beta, sizeof(beta));
    lw_secure_zero(alpha, sizeof(alpha));
    lw_secure_zero(t1, sizeof(t1));
    lw_secure_zero(t2, sizeof(t2));
    lw_secure_zero(x3, sizeof(x3));
    lw_secure_zero(y3, sizeof(y3));
    lw_secure_zero(z3, sizeof(z3));
}

static void dtls_p384_jac_add(dtls_p384_jac *r, const dtls_p384_jac *p, const dtls_p384_jac *q) {
    uint32_t z1z1[12], z2z2[12], u1[12], u2[12], s1[12], s2[12];
    uint32_t h[12], i[12], j[12], rr[12], v[12], t1[12], t2[12];
    uint32_t x3[12], y3[12], z3[12];
    dtls_p384_jac dbl_p, out;

    dtls_p384_jac_dbl(&dbl_p, p);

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

    memcpy(out.x, x3, sizeof(x3));
    memcpy(out.y, y3, sizeof(y3));
    memcpy(out.z, z3, sizeof(z3));
    out.inf = 0u;

    uint32_t p_inf = p->inf;
    uint32_t q_inf = q->inf;
    uint32_t h_zero = dtls_bn_is_zero_mask(h);
    uint32_t t1_zero = dtls_bn_is_zero_mask(t1);
    uint32_t both_finite = (~p_inf) & (~q_inf);
    uint32_t is_dbl = both_finite & h_zero & t1_zero;
    uint32_t is_neg = both_finite & h_zero & (~t1_zero);

    dtls_jac_ct_select(&out, &dbl_p, is_dbl);
    out.inf = lw_ct_select_u32(is_neg, 0xFFFFFFFFu, out.inf);
    dtls_jac_ct_select(&out, p, q_inf);
    dtls_jac_ct_select(&out, q, p_inf);

    *r = out;

    lw_secure_zero(z1z1, sizeof(z1z1));
    lw_secure_zero(z2z2, sizeof(z2z2));
    lw_secure_zero(u1, sizeof(u1));
    lw_secure_zero(u2, sizeof(u2));
    lw_secure_zero(s1, sizeof(s1));
    lw_secure_zero(s2, sizeof(s2));
    lw_secure_zero(h, sizeof(h));
    lw_secure_zero(i, sizeof(i));
    lw_secure_zero(j, sizeof(j));
    lw_secure_zero(rr, sizeof(rr));
    lw_secure_zero(v, sizeof(v));
    lw_secure_zero(t1, sizeof(t1));
    lw_secure_zero(t2, sizeof(t2));
    lw_secure_zero(x3, sizeof(x3));
    lw_secure_zero(y3, sizeof(y3));
    lw_secure_zero(z3, sizeof(z3));
    lw_secure_zero(&dbl_p, sizeof(dbl_p));
    lw_secure_zero(&out, sizeof(out));
}

static bool dtls_p384_scalar_mul_g(uint32_t out_x[12], const uint32_t k[12]) {
    dtls_p384_init_mont();
    dtls_p384_jac base, acc, sum;
    memset(&base, 0, sizeof(base));
    memset(&acc, 0, sizeof(acc));
    memset(&sum, 0, sizeof(sum));

    dtls_fe_mul(base.x, k_dtls_p384_gx, g_dtls_pr2);
    dtls_fe_mul(base.y, k_dtls_p384_gy, g_dtls_pr2);
    memcpy(base.z, g_dtls_pone, sizeof(base.z));
    base.inf = 0u;
    acc.inf = 0xFFFFFFFFu;

    for (int i = 11; i >= 0; i--) {
        for (int b = 31; b >= 0; b--) {
            dtls_p384_jac_dbl(&acc, &acc);
            dtls_p384_jac_add(&sum, &acc, &base);
            uint32_t bit_mask = lw_ct_mask_from_bit((k[i] >> b) & 1u);
            dtls_jac_ct_select(&acc, &sum, bit_mask);
        }
    }

    bool ok = (acc.inf == 0u) && !dtls_bn_is_zero(acc.z);
    if (ok) {
        uint32_t zinv[12], zinv2[12], xm[12], one[12];
        dtls_fe_inv_mont(zinv, acc.z);
        dtls_fe_sqr(zinv2, zinv);
        dtls_fe_mul(xm, acc.x, zinv2);
        memset(one, 0, sizeof(one));
        one[0] = 1;
        dtls_fe_mul(out_x, xm, one);
        lw_secure_zero(zinv, sizeof(zinv));
        lw_secure_zero(zinv2, sizeof(zinv2));
        lw_secure_zero(xm, sizeof(xm));
        lw_secure_zero(one, sizeof(one));
    }

    lw_secure_zero(&base, sizeof(base));
    lw_secure_zero(&acc, sizeof(acc));
    lw_secure_zero(&sum, sizeof(sum));
    return ok;
}

static void dtls_sc_mul(uint32_t r[12], const uint32_t a[12], const uint32_t b[12]) {
    uint32_t am[12], bm[12], rm[12], one[12];
    memset(one, 0, sizeof(one));
    one[0] = 1;
    dtls_mont_mul(am, a, g_dtls_nr2, k_dtls_p384_n, g_dtls_ninv);
    dtls_mont_mul(bm, b, g_dtls_nr2, k_dtls_p384_n, g_dtls_ninv);
    dtls_mont_mul(rm, am, bm, k_dtls_p384_n, g_dtls_ninv);
    dtls_mont_mul(r, rm, one, k_dtls_p384_n, g_dtls_ninv);
    lw_secure_zero(am, sizeof(am));
    lw_secure_zero(bm, sizeof(bm));
    lw_secure_zero(rm, sizeof(rm));
    lw_secure_zero(one, sizeof(one));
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
    lw_secure_zero(am, sizeof(am));
    lw_secure_zero(acc, sizeof(acc));
    lw_secure_zero(one, sizeof(one));
}

static bool dtls_p384_random_scalar(uint32_t k[12]) {
    uint8_t raw[48];
    for (int tries = 0; tries < 64; tries++) {
        if (!dtls_csprng_fill(raw, 48)) {
            lw_secure_zero(raw, sizeof(raw));
            lw_secure_zero(k, 12 * sizeof(uint32_t));
            return false;
        }
        dtls_bn_from_be48(k, raw);
        if (!dtls_bn_is_zero(k) && dtls_bn_cmp(k, k_dtls_p384_n) < 0) {
            lw_secure_zero(raw, sizeof(raw));
            return true;
        }
    }
    lw_secure_zero(raw, sizeof(raw));
    lw_secure_zero(k, 12 * sizeof(uint32_t));
    return false;
}

static bool dtls_p384_sign_es384_raw(const uint8_t priv48[48], const uint8_t *msg, size_t msg_len, uint8_t sig96[96]) {
    dtls_p384_init_mont();
    bool ok = false;
    uint32_t d[12];
    uint8_t hash[48];
    uint32_t z[12];
    memset(hash, 0, sizeof(hash));
    memset(z, 0, sizeof(z));

    dtls_bn_from_be48(d, priv48);
    if (dtls_bn_is_zero(d) || dtls_bn_cmp(d, k_dtls_p384_n) >= 0) {
        goto cleanup;
    }

    dtls_sha384_bytes(msg, msg_len, hash);
    dtls_bn_from_be48(z, hash);
    while (dtls_bn_cmp(z, k_dtls_p384_n) >= 0) dtls_bn_sub(z, z, k_dtls_p384_n);

    for (int attempt = 0; attempt < 16; attempt++) {
        uint32_t k[12], rx[12], r[12], s[12], kinv[12], rd[12], sum[12];
        memset(k, 0, sizeof(k));
        memset(rx, 0, sizeof(rx));
        memset(r, 0, sizeof(r));
        memset(s, 0, sizeof(s));
        memset(kinv, 0, sizeof(kinv));
        memset(rd, 0, sizeof(rd));
        memset(sum, 0, sizeof(sum));

        if (!dtls_p384_random_scalar(k)) {
            lw_secure_zero(k, sizeof(k));
            break;
        }
        if (dtls_p384_scalar_mul_g(rx, k)) {
            memcpy(r, rx, sizeof(r));
            while (dtls_bn_cmp(r, k_dtls_p384_n) >= 0) dtls_bn_sub(r, r, k_dtls_p384_n);
            if (!dtls_bn_is_zero(r)) {
                dtls_sc_mul(rd, r, d);
                dtls_bn_mod_add(sum, z, rd, k_dtls_p384_n);
                dtls_sc_inv(kinv, k);
                dtls_sc_mul(s, kinv, sum);
                if (!dtls_bn_is_zero(s)) {
                    dtls_bn_to_be48(sig96, r);
                    dtls_bn_to_be48(sig96 + 48, s);
                    ok = true;
                }
            }
        }

        lw_secure_zero(k, sizeof(k));
        lw_secure_zero(rx, sizeof(rx));
        lw_secure_zero(r, sizeof(r));
        lw_secure_zero(s, sizeof(s));
        lw_secure_zero(kinv, sizeof(kinv));
        lw_secure_zero(rd, sizeof(rd));
        lw_secure_zero(sum, sizeof(sum));
        if (ok) break;
    }

cleanup:
    if (!ok) lw_secure_zero(sig96, 96);
    lw_secure_zero(d, sizeof(d));
    lw_secure_zero(hash, sizeof(hash));
    lw_secure_zero(z, sizeof(z));
    return ok;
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
