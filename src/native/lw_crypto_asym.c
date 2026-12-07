/*
 * LivingWorld Native Online-Mode Crypto Shim - Asymmetric Public-Key (lw_crypto_asym.c)
 *
 * Self-contained portable C99 implementations (zero external dependencies):
 *   - OS CSPRNG (Windows RtlGenRandom/BCryptGenRandom, POSIX /dev/urandom)
 *   - Portable 32-bit limb BigInt & Montgomery modular arithmetic engine
 *   - NIST P-384 (secp384r1) ECDH, ECDSA ES384 sign/verify, X.509 SPKI DER
 *   - RSA-1024 keygen, X.509 SPKI DER, PKCS#1 v1.5 encrypt/decrypt (Java online-mode)
 *
 * Hashing (MD5/SHA-1/SHA-256/SHA-384), AES, and Base64 live in lw_crypto.c.
 */

#include "goose.h"
#include "lw_crypto_ct.h"

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_csl_u8;

/* Defined in lw_crypto.c (used by ECDSA ES384 sign/verify). */
extern void lw_sha384_bytes(const uint8_t *data, int64_t len, uint8_t out[48]);

/* ==================== OS CSPRNG ==================== */

static bool lw_csprng_fill(uint8_t *buf, size_t len) {
    return lw_os_csprng_fill(buf, len);
}

/* ==================== Portable 32-bit Limb BigInt & Montgomery Engine ==================== */
/* Supports up to 32 limbs (1024 bits), zero __int128 dependency (MSVC/TCC/GCC/Clang clean). */

#define BN_MAX_LIMBS 32

static void bn_zero(uint32_t *a, int n) {
    memset(a, 0, (size_t)n * sizeof(uint32_t));
}

static void bn_copy(uint32_t *dst, const uint32_t *src, int n) {
    memcpy(dst, src, (size_t)n * sizeof(uint32_t));
}

static uint32_t bn_is_zero_mask(const uint32_t *a, int n) {
    uint32_t acc = 0;
    for (int i = 0; i < n; i++) acc |= a[i];
    return lw_ct_is_zero_u32(acc);
}

static bool bn_is_zero(const uint32_t *a, int n) {
    return bn_is_zero_mask(a, n) != 0u;
}

static int bn_cmp(const uint32_t *a, const uint32_t *b, int n) {
    uint32_t gt = 0;
    uint32_t lt = 0;
    for (int i = n - 1; i >= 0; i--) {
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

static uint32_t bn_add(uint32_t *r, const uint32_t *a, const uint32_t *b, int n) {
    uint64_t carry = 0;
    for (int i = 0; i < n; i++) {
        uint64_t s = (uint64_t)a[i] + (uint64_t)b[i] + carry;
        r[i] = (uint32_t)s;
        carry = s >> 32;
    }
    return (uint32_t)carry;
}

static uint32_t bn_sub(uint32_t *r, const uint32_t *a, const uint32_t *b, int n) {
    uint64_t borrow = 0;
    for (int i = 0; i < n; i++) {
        uint64_t diff = (uint64_t)a[i] - (uint64_t)b[i] - borrow;
        r[i] = (uint32_t)diff;
        borrow = (diff >> 63) & 1u;
    }
    return (uint32_t)borrow;
}

static void bn_from_be(uint32_t *dst, int n, const uint8_t *src, size_t len) {
    bn_zero(dst, n);
    size_t max_bytes = (size_t)n * 4;
    if (len > max_bytes) {
        src += (len - max_bytes);
        len = max_bytes;
    }
    for (size_t i = 0; i < len; i++) {
        size_t rev = len - 1 - i;
        dst[rev / 4] |= ((uint32_t)src[i]) << ((rev % 4) * 8);
    }
}

static void bn_to_be(uint8_t *dst, size_t len, const uint32_t *src, int n) {
    memset(dst, 0, len);
    for (size_t i = 0; i < len; i++) {
        size_t rev = len - 1 - i;
        size_t limb = rev / 4;
        if ((int)limb < n) {
            dst[i] = (uint8_t)((src[limb] >> ((rev % 4) * 8)) & 0xFFu);
        }
    }
}

static void bn_mod_add(uint32_t *r, const uint32_t *a, const uint32_t *b, const uint32_t *m, int n) {
    uint32_t sum[BN_MAX_LIMBS], sub[BN_MAX_LIMBS];
    uint32_t c = bn_add(sum, a, b, n);
    uint32_t borrow = bn_sub(sub, sum, m, n);
    uint32_t reduce_mask = lw_ct_mask_from_bit(c | (borrow ^ 1u));
    for (int i = 0; i < n; i++) {
        r[i] = lw_ct_select_u32(reduce_mask, sub[i], sum[i]);
    }
    lw_secure_zero(sum, sizeof(sum));
    lw_secure_zero(sub, sizeof(sub));
}

static void bn_mod_sub(uint32_t *r, const uint32_t *a, const uint32_t *b, const uint32_t *m, int n) {
    uint32_t diff[BN_MAX_LIMBS], added[BN_MAX_LIMBS];
    uint32_t borrow = bn_sub(diff, a, b, n);
    bn_add(added, diff, m, n);
    uint32_t mask = lw_ct_mask_from_bit(borrow);
    for (int i = 0; i < n; i++) {
        r[i] = lw_ct_select_u32(mask, added[i], diff[i]);
    }
    lw_secure_zero(diff, sizeof(diff));
    lw_secure_zero(added, sizeof(added));
}

/* Compute -m[0]^(-1) mod 2^32 for odd modulus m. */
static uint32_t bn_mont_inv32(uint32_t m0) {
    uint32_t x = 1;
    for (int i = 0; i < 5; i++) {
        x = x * (2u - m0 * x);
    }
    return 0u - x;
}

/* Constant-time single conditional subtraction: r[n] = (r >= m) ? (r - m) : r. */
static void bn_csub(uint32_t *r, const uint32_t *m, int n) {
    uint32_t tmp[BN_MAX_LIMBS];
    uint32_t borrow = bn_sub(tmp, r, m, n);
    uint32_t do_sub = ~lw_ct_is_nonzero_u32(borrow);
    lw_ct_cond_copy_u32(do_sub, r, tmp, n);
    lw_secure_zero(tmp, sizeof(tmp));
}

/* Constant-time shift-and-subtract reduction: r[n] = a[a_limbs] mod m[n] (m > 0, n <= BN_MAX_LIMBS). */
static void bn_mod_limbs(uint32_t *r, const uint32_t *a, int a_limbs, const uint32_t *m, int n) {
    if (n <= 0 || n > BN_MAX_LIMBS || a_limbs < 0) return;
    uint32_t rem[BN_MAX_LIMBS], tmp[BN_MAX_LIMBS];
    bn_zero(rem, n);
    for (int i = a_limbs - 1; i >= 0; i--) {
        uint32_t word = a[i];
        for (int b = 31; b >= 0; b--) {
            /* (top, rem) = (rem << 1) | bit_b(word) */
            uint32_t top = (rem[n - 1] >> 31) & 1u;
            for (int k = n - 1; k > 0; k--) {
                rem[k] = (rem[k] << 1) | (rem[k - 1] >> 31);
            }
            rem[0] = (rem[0] << 1) | ((word >> b) & 1u);
            /* Unconditional subtraction; select tmp iff top != 0 or rem >= m (borrow == 0). */
            uint32_t borrow = bn_sub(tmp, rem, m, n);
            uint32_t do_sub = lw_ct_is_nonzero_u32(top) | ~lw_ct_is_nonzero_u32(borrow);
            lw_ct_cond_copy_u32(do_sub, rem, tmp, n);
        }
    }
    bn_copy(r, rem, n);
    lw_secure_zero(rem, sizeof(rem));
    lw_secure_zero(tmp, sizeof(tmp));
}

/* Compute R^2 mod m where R = 2^(32*n). */
static void bn_mont_r2(uint32_t *r2, const uint32_t *m, int n) {
    bn_zero(r2, n);
    r2[0] = 1;
    bn_csub(r2, m, n); /* Branchless 1 mod m (yields 0 when m == 1). */
    for (int i = 0; i < n * 64; i++) {
        bn_mod_add(r2, r2, r2, m, n);
    }
}

/* CIOS Montgomery multiplication: r = a * b * R^(-1) mod m. */
static void bn_mont_mul(uint32_t *r, const uint32_t *a, const uint32_t *b,
                        const uint32_t *m, uint32_t m_inv, int n) {
    uint32_t t[BN_MAX_LIMBS + 2];
    memset(t, 0, (size_t)(n + 2) * sizeof(uint32_t));
    for (int i = 0; i < n; i++) {
        uint64_t carry = 0;
        uint64_t ai = a[i];
        for (int j = 0; j < n; j++) {
            uint64_t prod = (uint64_t)t[j] + ai * (uint64_t)b[j] + carry;
            t[j] = (uint32_t)prod;
            carry = prod >> 32;
        }
        uint64_t s1 = (uint64_t)t[n] + carry;
        t[n] = (uint32_t)s1;
        t[n + 1] = (uint32_t)(s1 >> 32);

        uint32_t u = t[0] * m_inv;
        uint64_t prod0 = (uint64_t)t[0] + (uint64_t)u * (uint64_t)m[0];
        carry = prod0 >> 32;
        for (int j = 1; j < n; j++) {
            uint64_t prod = (uint64_t)t[j] + (uint64_t)u * (uint64_t)m[j] + carry;
            t[j - 1] = (uint32_t)prod;
            carry = prod >> 32;
        }
        uint64_t s2 = (uint64_t)t[n] + carry;
        t[n - 1] = (uint32_t)s2;
        t[n] = t[n + 1] + (uint32_t)(s2 >> 32);
        t[n + 1] = 0;
    }
    uint32_t sub[BN_MAX_LIMBS];
    uint32_t borrow = bn_sub(sub, t, m, n);
    uint32_t need_sub = lw_ct_is_nonzero_u32(t[n]) | lw_ct_mask_from_bit(borrow ^ 1u);
    for (int i = 0; i < n; i++) {
        r[i] = lw_ct_select_u32(need_sub, sub[i], t[i]);
    }
    lw_secure_zero(t, sizeof(t));
    lw_secure_zero(sub, sizeof(sub));
}

/* Fixed-bit-width constant-time r = base^exp mod m (odd m >= 1) via square-and-multiply-always (PF08-03).
 * base, m, r are n limbs; exp is exp_limbs (public bit-width 32 * exp_limbs). */
static void bn_mod_exp_ct(uint32_t *r, const uint32_t *base, const uint32_t *exp, int exp_limbs,
                          const uint32_t *m, int n) {
    if (n <= 0 || n > BN_MAX_LIMBS || exp_limbs < 0) return;
    uint32_t m_inv = bn_mont_inv32(m[0]);
    uint32_t r2[BN_MAX_LIMBS], one[BN_MAX_LIMBS];
    uint32_t acc[BN_MAX_LIMBS], bmont[BN_MAX_LIMBS], b_red[BN_MAX_LIMBS], prod[BN_MAX_LIMBS];
    bn_mont_r2(r2, m, n);
    bn_zero(one, n);
    one[0] = 1u;

    /* Constant-time reduction of base modulo m (handles arbitrary base >= m and m == 1). */
    bn_mod_limbs(b_red, base, n, m, n);

    /* acc = 1 mod m in Montgomery domain (0 when m == 1); bmont = (base mod m) * R mod m. */
    bn_mont_mul(acc, one, r2, m, m_inv, n);
    bn_mont_mul(bmont, b_red, r2, m, m_inv, n);

    for (int i = exp_limbs - 1; i >= 0; i--) {
        uint32_t w = exp[i];
        for (int b = 31; b >= 0; b--) {
            uint32_t mask = lw_ct_mask_from_bit((w >> b) & 1u);
            bn_mont_mul(acc, acc, acc, m, m_inv, n);
            bn_mont_mul(prod, acc, bmont, m, m_inv, n);
            lw_ct_cond_copy_u32(mask, acc, prod, n);
        }
    }
    bn_mont_mul(r, acc, one, m, m_inv, n);
    lw_secure_zero(r2, sizeof(r2));
    lw_secure_zero(one, sizeof(one));
    lw_secure_zero(acc, sizeof(acc));
    lw_secure_zero(bmont, sizeof(bmont));
    lw_secure_zero(b_red, sizeof(b_red));
    lw_secure_zero(prod, sizeof(prod));
}

/* Public-exponent wrapper (also delegates to fixed-width constant-time exponentiation). */
static void bn_mod_exp(uint32_t *r, const uint32_t *base, const uint32_t *exp, int exp_limbs,
                       const uint32_t *m, int n) {
    bn_mod_exp_ct(r, base, exp, exp_limbs, m, n);
}

/* ==================== NIST P-384 (secp384r1) ECDH & ECDSA ES384 ==================== */

#define P384_LIMBS 12

/* p = 2^384 - 2^128 - 2^96 + 2^32 - 1 (little-endian 32-bit limbs) */
static const uint32_t k_p384_p[12] = {
    0xffffffffu, 0x00000000u, 0x00000000u, 0xffffffffu,
    0xfffffffeu, 0xffffffffu, 0xffffffffu, 0xffffffffu,
    0xffffffffu, 0xffffffffu, 0xffffffffu, 0xffffffffu
};
static const uint32_t k_p384_p_minus2[12] = {
    0xfffffffdu, 0x00000000u, 0x00000000u, 0xffffffffu,
    0xfffffffeu, 0xffffffffu, 0xffffffffu, 0xffffffffu,
    0xffffffffu, 0xffffffffu, 0xffffffffu, 0xffffffffu
};
/* n = group order */
static const uint32_t k_p384_n[12] = {
    0xccc52973u, 0xecec196au, 0x48b0a77au, 0x581a0db2u,
    0xf4372ddfu, 0xc7634d81u, 0xffffffffu, 0xffffffffu,
    0xffffffffu, 0xffffffffu, 0xffffffffu, 0xffffffffu
};
static const uint32_t k_p384_n_minus2[12] = {
    0xccc52971u, 0xecec196au, 0x48b0a77au, 0x581a0db2u,
    0xf4372ddfu, 0xc7634d81u, 0xffffffffu, 0xffffffffu,
    0xffffffffu, 0xffffffffu, 0xffffffffu, 0xffffffffu
};
/* b = 0xb3312fa7e23ee7e4988e056be3f82d19181d9c6efe8141120314088f5013875ac656398d8a2ed19d2a85c8edd3ec2aef */
static const uint32_t k_p384_b[12] = {
    0xd3ec2aefu, 0x2a85c8edu, 0x8a2ed19du, 0xc656398du,
    0x5013875au, 0x0314088fu, 0xfe814112u, 0x181d9c6eu,
    0xe3f82d19u, 0x988e056bu, 0xe23ee7e4u, 0xb3312fa7u
};
/* Gx = 0xaa87ca22be8b05378eb1c71ef320ad746e1d3b628ba79b9859f741e082542a385502f25dbf55296c3a545e3872760ab7 */
static const uint32_t k_p384_gx[12] = {
    0x72760ab7u, 0x3a545e38u, 0xbf55296cu, 0x5502f25du,
    0x82542a38u, 0x59f741e0u, 0x8ba79b98u, 0x6e1d3b62u,
    0xf320ad74u, 0x8eb1c71eu, 0xbe8b0537u, 0xaa87ca22u
};
/* Gy = 0x3617de4a96262c6f5d9e98bf9292dc29f8f41dbd289a147ce9da3113b5f0b8c00a60b1ce1d7e819d7a431d7c90ea0e5f */
static const uint32_t k_p384_gy[12] = {
    0x90ea0e5fu, 0x7a431d7cu, 0x1d7e819du, 0x0a60b1ceu,
    0xb5f0b8c0u, 0xe9da3113u, 0x289a147cu, 0xf8f41dbdu,
    0x9292dc29u, 0x5d9e98bfu, 0x96262c6fu, 0x3617de4au
};

static lw_once_t g_p384_mont_once = LW_ONCE_INIT;
static uint32_t g_p384_pinv = 0;
static uint32_t g_p384_pr2[12];
static uint32_t g_p384_pone[12]; /* 1 in Montgomery form mod p */
static uint32_t g_p384_ninv = 0;
static uint32_t g_p384_nr2[12];

static void p384_init_mont_once(void) {
    g_p384_pinv = bn_mont_inv32(k_p384_p[0]);
    bn_mont_r2(g_p384_pr2, k_p384_p, P384_LIMBS);
    uint32_t one[12];
    bn_zero(one, P384_LIMBS);
    one[0] = 1;
    bn_mont_mul(g_p384_pone, one, g_p384_pr2, k_p384_p, g_p384_pinv, P384_LIMBS);
    g_p384_ninv = bn_mont_inv32(k_p384_n[0]);
    bn_mont_r2(g_p384_nr2, k_p384_n, P384_LIMBS);
}

static void p384_init_mont(void) {
    lw_call_once(&g_p384_mont_once, p384_init_mont_once);
}

static inline void fe_add(uint32_t r[12], const uint32_t a[12], const uint32_t b[12]) {
    bn_mod_add(r, a, b, k_p384_p, P384_LIMBS);
}
static inline void fe_sub(uint32_t r[12], const uint32_t a[12], const uint32_t b[12]) {
    bn_mod_sub(r, a, b, k_p384_p, P384_LIMBS);
}
static inline void fe_mul(uint32_t r[12], const uint32_t a[12], const uint32_t b[12]) {
    bn_mont_mul(r, a, b, k_p384_p, g_p384_pinv, P384_LIMBS);
}
static inline void fe_sqr(uint32_t r[12], const uint32_t a[12]) {
    bn_mont_mul(r, a, a, k_p384_p, g_p384_pinv, P384_LIMBS);
}
static void fe_to_mont(uint32_t r[12], const uint32_t a[12]) {
    fe_mul(r, a, g_p384_pr2);
}
static void fe_from_mont(uint32_t r[12], const uint32_t a[12]) {
    uint32_t one[12];
    bn_zero(one, P384_LIMBS);
    one[0] = 1;
    fe_mul(r, a, one);
}
static void fe_inv_mont(uint32_t r[12], const uint32_t a_mont[12]) {
    uint32_t acc[12];
    bn_copy(acc, g_p384_pone, P384_LIMBS);
    for (int i = 11; i >= 0; i--) {
        for (int b = 31; b >= 0; b--) {
            fe_sqr(acc, acc);
            if ((k_p384_p_minus2[i] >> b) & 1u) {
                fe_mul(acc, acc, a_mont);
            }
        }
    }
    bn_copy(r, acc, P384_LIMBS);
    lw_secure_zero(acc, sizeof(acc));
}

typedef struct {
    uint32_t x[12];
    uint32_t y[12];
    uint32_t z[12];
    uint32_t inf;
} p384_jac;

static void p384_jac_ct_select(p384_jac *dst, const p384_jac *src, uint32_t mask) {
    lw_ct_cond_copy_u32(mask, dst->x, src->x, 12);
    lw_ct_cond_copy_u32(mask, dst->y, src->y, 12);
    lw_ct_cond_copy_u32(mask, dst->z, src->z, 12);
    dst->inf = lw_ct_select_u32(mask, src->inf, dst->inf);
}

/* Constant-time Jacobian point doubling for a = -3 (EFD dbl-2001-b, in Montgomery domain). */
static void p384_jac_dbl(p384_jac *r, const p384_jac *p) {
    uint32_t delta[12], gamma[12], beta[12], alpha[12];
    uint32_t t1[12], t2[12], x3[12], y3[12], z3[12];

    fe_sqr(delta, p->z);              /* delta = Z^2 */
    fe_sqr(gamma, p->y);              /* gamma = Y^2 */
    fe_mul(beta, p->x, gamma);        /* beta = X * gamma */

    fe_sub(t1, p->x, delta);          /* X - delta */
    fe_add(t2, p->x, delta);          /* X + delta */
    fe_mul(alpha, t1, t2);            /* (X - delta)(X + delta) */
    fe_add(t1, alpha, alpha);
    fe_add(alpha, t1, alpha);         /* alpha = 3 * (X - delta) * (X + delta) */

    fe_sqr(x3, alpha);
    fe_add(t1, beta, beta);           /* 2*beta */
    fe_add(t1, t1, t1);               /* 4*beta */
    fe_add(t2, t1, t1);               /* 8*beta */
    fe_sub(x3, x3, t2);               /* X3 = alpha^2 - 8*beta */

    fe_add(z3, p->y, p->z);
    fe_sqr(z3, z3);
    fe_sub(z3, z3, gamma);
    fe_sub(z3, z3, delta);            /* Z3 = (Y + Z)^2 - gamma - delta */

    fe_sub(t1, t1, x3);               /* 4*beta - X3 */
    fe_mul(y3, alpha, t1);            /* alpha*(4*beta - X3) */
    fe_sqr(t2, gamma);                /* gamma^2 */
    fe_add(t2, t2, t2);               /* 2*gamma^2 */
    fe_add(t2, t2, t2);               /* 4*gamma^2 */
    fe_add(t2, t2, t2);               /* 8*gamma^2 */
    fe_sub(y3, y3, t2);               /* Y3 = alpha*(4*beta - X3) - 8*gamma^2 */

    uint32_t is_inf = p->inf | bn_is_zero_mask(p->y, 12);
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

/* Constant-time Jacobian point addition (EFD add-2007-bl, in Montgomery domain). */
static void p384_jac_add(p384_jac *r, const p384_jac *p, const p384_jac *q) {
    uint32_t z1z1[12], z2z2[12], u1[12], u2[12], s1[12], s2[12];
    uint32_t h[12], i[12], j[12], rr[12], v[12], t1[12], t2[12];
    uint32_t x3[12], y3[12], z3[12];
    p384_jac dbl_p, out;

    p384_jac_dbl(&dbl_p, p);

    fe_sqr(z1z1, p->z);
    fe_sqr(z2z2, q->z);
    fe_mul(u1, p->x, z2z2);
    fe_mul(u2, q->x, z1z1);
    fe_mul(t1, q->z, z2z2);
    fe_mul(s1, p->y, t1);
    fe_mul(t2, p->z, z1z1);
    fe_mul(s2, q->y, t2);

    fe_sub(h, u2, u1);
    fe_sub(t1, s2, s1);

    fe_add(i, h, h);
    fe_sqr(i, i);                     /* I = (2*H)^2 */
    fe_mul(j, h, i);                  /* J = H*I */
    fe_add(rr, t1, t1);               /* r = 2*(S2 - S1) */
    fe_mul(v, u1, i);                 /* V = U1*I */

    fe_sqr(x3, rr);
    fe_sub(x3, x3, j);
    fe_add(t2, v, v);
    fe_sub(x3, x3, t2);               /* X3 = r^2 - J - 2*V */

    fe_sub(t2, v, x3);
    fe_mul(y3, rr, t2);
    fe_mul(t2, s1, j);
    fe_add(t2, t2, t2);
    fe_sub(y3, y3, t2);               /* Y3 = r*(V - X3) - 2*S1*J */

    fe_add(z3, p->z, q->z);
    fe_sqr(z3, z3);
    fe_sub(z3, z3, z1z1);
    fe_sub(z3, z3, z2z2);
    fe_mul(z3, z3, h);                /* Z3 = ((Z1 + Z2)^2 - Z1Z1 - Z2Z2)*H */

    bn_copy(out.x, x3, 12);
    bn_copy(out.y, y3, 12);
    bn_copy(out.z, z3, 12);
    out.inf = 0u;

    uint32_t p_inf = p->inf;
    uint32_t q_inf = q->inf;
    uint32_t h_zero = bn_is_zero_mask(h, 12);
    uint32_t t1_zero = bn_is_zero_mask(t1, 12);
    uint32_t both_finite = (~p_inf) & (~q_inf);
    uint32_t is_dbl = both_finite & h_zero & t1_zero;
    uint32_t is_neg = both_finite & h_zero & (~t1_zero);

    p384_jac_ct_select(&out, &dbl_p, is_dbl);
    out.inf = lw_ct_select_u32(is_neg, 0xFFFFFFFFu, out.inf);
    p384_jac_ct_select(&out, p, q_inf);
    p384_jac_ct_select(&out, q, p_inf);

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

static bool p384_jac_to_affine(uint32_t out_x[12], uint32_t out_y[12], const p384_jac *p) {
    if (p->inf != 0u || bn_is_zero(p->z, 12)) return false;
    uint32_t zinv[12], zinv2[12], zinv3[12], xm[12], ym[12];
    fe_inv_mont(zinv, p->z);
    fe_sqr(zinv2, zinv);
    fe_mul(zinv3, zinv2, zinv);
    fe_mul(xm, p->x, zinv2);
    fe_mul(ym, p->y, zinv3);
    fe_from_mont(out_x, xm);
    fe_from_mont(out_y, ym);
    lw_secure_zero(zinv, sizeof(zinv));
    lw_secure_zero(zinv2, sizeof(zinv2));
    lw_secure_zero(zinv3, sizeof(zinv3));
    lw_secure_zero(xm, sizeof(xm));
    lw_secure_zero(ym, sizeof(ym));
    return true;
}

static bool p384_on_curve(const uint32_t x[12], const uint32_t y[12]) {
    if (bn_cmp(x, k_p384_p, 12) >= 0 || bn_cmp(y, k_p384_p, 12) >= 0) return false;
    if (bn_is_zero(x, 12) && bn_is_zero(y, 12)) return false;
    p384_init_mont();
    uint32_t xm[12], ym[12], bm[12], lhs[12], rhs[12], x3[12], tx[12];
    fe_to_mont(xm, x);
    fe_to_mont(ym, y);
    fe_to_mont(bm, k_p384_b);
    fe_sqr(lhs, ym);          /* y^2 */
    fe_sqr(rhs, xm);
    fe_mul(x3, rhs, xm);      /* x^3 */
    fe_add(tx, xm, xm);
    fe_add(tx, tx, xm);       /* 3x */
    fe_sub(rhs, x3, tx);      /* x^3 - 3x */
    fe_add(rhs, rhs, bm);     /* x^3 - 3x + b */
    bool ok = lw_ct_memeq((const uint8_t *)lhs, (const uint8_t *)rhs, sizeof(lhs));
    lw_secure_zero(xm, sizeof(xm));
    lw_secure_zero(ym, sizeof(ym));
    lw_secure_zero(lhs, sizeof(lhs));
    lw_secure_zero(rhs, sizeof(rhs));
    lw_secure_zero(x3, sizeof(x3));
    lw_secure_zero(tx, sizeof(tx));
    return ok;
}

static bool p384_scalar_mul(uint32_t out_x[12], uint32_t out_y[12],
                            const uint32_t k[12], const uint32_t px[12], const uint32_t py[12]) {
    if (bn_is_zero(k, 12) || bn_cmp(k, k_p384_n, 12) >= 0) return false;
    p384_init_mont();
    p384_jac base, acc, sum;
    memset(&base, 0, sizeof(base));
    memset(&acc, 0, sizeof(acc));
    memset(&sum, 0, sizeof(sum));
    fe_to_mont(base.x, px);
    fe_to_mont(base.y, py);
    bn_copy(base.z, g_p384_pone, 12);
    base.inf = 0u;
    acc.inf = 0xFFFFFFFFu;

    for (int i = 11; i >= 0; i--) {
        for (int b = 31; b >= 0; b--) {
            uint32_t mask = lw_ct_mask_from_bit((k[i] >> b) & 1u);
            p384_jac_dbl(&acc, &acc);
            p384_jac_add(&sum, &acc, &base);
            p384_jac_ct_select(&acc, &sum, mask);
        }
    }
    bool ok = p384_jac_to_affine(out_x, out_y, &acc);
    lw_secure_zero(&base, sizeof(base));
    lw_secure_zero(&acc, sizeof(acc));
    lw_secure_zero(&sum, sizeof(sum));
    return ok;
}

static bool p384_random_scalar(uint32_t k[12]) {
    uint8_t raw[48];
    bool ok = false;
    for (int tries = 0; tries < 64; tries++) {
        if (!lw_csprng_fill(raw, 48)) break;
        bn_from_be(k, 12, raw, 48);
        if (!bn_is_zero(k, 12) && bn_cmp(k, k_p384_n, 12) < 0) {
            ok = true;
            break;
        }
    }
    lw_secure_zero(raw, sizeof(raw));
    if (!ok) lw_secure_zero(k, 12 * sizeof(uint32_t));
    return ok;
}

/* Generates NIST P-384 keypair: appends 48-byte private scalar to priv_out and 96-byte (X||Y) to pub_out. */
bool lw_p384_keygen(gs_rref priv_out, gs_rref pub_out) {
    uint32_t d[12], qx[12], qy[12];
    uint8_t d_be[48], pub_be[96];
    memset(d, 0, sizeof(d));
    memset(qx, 0, sizeof(qx));
    memset(qy, 0, sizeof(qy));
    memset(d_be, 0, sizeof(d_be));
    memset(pub_be, 0, sizeof(pub_be));
    bool ok = false;
    if (!p384_random_scalar(d)) goto cleanup;
    if (!p384_scalar_mul(qx, qy, d, k_p384_gx, k_p384_gy)) goto cleanup;
    if (!p384_on_curve(qx, qy)) goto cleanup;
    bn_to_be(d_be, 48, d, 12);
    bn_to_be(pub_be, 48, qx, 12);
    bn_to_be(pub_be + 48, 48, qy, 12);
    gs_bld_append(priv_out, d_be, 48);
    gs_bld_append(pub_out, pub_be, 96);
    ok = true;
cleanup:
    lw_secure_zero(d, sizeof(d));
    lw_secure_zero(qx, sizeof(qx));
    lw_secure_zero(qy, sizeof(qy));
    lw_secure_zero(d_be, sizeof(d_be));
    lw_secure_zero(pub_be, sizeof(pub_be));
    return ok;
}

/* Exact 24-byte X.509 SubjectPublicKeyInfo prefix for uncompressed NIST P-384 (secp384r1) point. */
static const uint8_t k_p384_spki_prefix[24] = {
    0x30, 0x76, 0x30, 0x10, 0x06, 0x07, 0x2a, 0x86,
    0x48, 0xce, 0x3d, 0x02, 0x01, 0x06, 0x05, 0x2b,
    0x81, 0x04, 0x00, 0x22, 0x03, 0x62, 0x00, 0x04
};

bool lw_p384_pub_to_spki(lw_csl_u8 pub96, gs_rref der_out) {
    if (pub96.len != 96 || !pub96.data) return false;
    uint8_t der[120];
    memcpy(der, k_p384_spki_prefix, 24);
    memcpy(der + 24, pub96.data, 96);
    gs_bld_append(der_out, der, 120);
    return true;
}

bool lw_p384_spki_to_pub(lw_csl_u8 der120, gs_rref pub_out) {
    if (der120.len != 120 || !der120.data) return false;
    if (!lw_ct_memeq(der120.data, k_p384_spki_prefix, 24)) return false;
    uint32_t qx[12], qy[12];
    bn_from_be(qx, 12, der120.data + 24, 48);
    bn_from_be(qy, 12, der120.data + 72, 48);
    if (!p384_on_curve(qx, qy)) return false;
    gs_bld_append(pub_out, der120.data + 24, 96);
    return true;
}

/* Computes 48-byte ECDH shared secret (X coordinate of priv * peer_pub). peer_pub may be 96B raw (X||Y) or 120B SPKI DER. */
bool lw_p384_shared_secret(lw_csl_u8 priv48, lw_csl_u8 peer_pub, gs_rref secret_out) {
    if (priv48.len != 48 || !priv48.data || !peer_pub.data) return false;
    const uint8_t *xy = NULL;
    if (peer_pub.len == 96) {
        xy = peer_pub.data;
    } else if (peer_pub.len == 120 && lw_ct_memeq(peer_pub.data, k_p384_spki_prefix, 24)) {
        xy = peer_pub.data + 24;
    } else if (peer_pub.len == 97 && peer_pub.data[0] == 0x04) {
        xy = peer_pub.data + 1;
    } else {
        return false;
    }

    bool ok = false;
    uint32_t d[12], qx[12], qy[12], sx[12], sy[12];
    uint8_t sec[48];
    memset(sx, 0, sizeof(sx));
    memset(sy, 0, sizeof(sy));
    memset(sec, 0, sizeof(sec));

    bn_from_be(d, 12, priv48.data, 48);
    if (bn_is_zero(d, 12) || bn_cmp(d, k_p384_n, 12) >= 0) goto cleanup;
    bn_from_be(qx, 12, xy, 48);
    bn_from_be(qy, 12, xy + 48, 48);
    if (!p384_on_curve(qx, qy)) goto cleanup;
    if (!p384_scalar_mul(sx, sy, d, qx, qy)) goto cleanup;
    if (!p384_on_curve(sx, sy)) goto cleanup;

    bn_to_be(sec, 48, sx, 12);
    gs_bld_append(secret_out, sec, 48);
    ok = true;
cleanup:
    lw_secure_zero(d, sizeof(d));
    lw_secure_zero(qx, sizeof(qx));
    lw_secure_zero(qy, sizeof(qy));
    lw_secure_zero(sx, sizeof(sx));
    lw_secure_zero(sy, sizeof(sy));
    lw_secure_zero(sec, sizeof(sec));
    return ok;
}

static void sc_mul(uint32_t r[12], const uint32_t a[12], const uint32_t b[12]) {
    uint32_t am[12], bm[12], rm[12], one[12];
    bn_zero(one, 12);
    one[0] = 1;
    bn_mont_mul(am, a, g_p384_nr2, k_p384_n, g_p384_ninv, 12);
    bn_mont_mul(bm, b, g_p384_nr2, k_p384_n, g_p384_ninv, 12);
    bn_mont_mul(rm, am, bm, k_p384_n, g_p384_ninv, 12);
    bn_mont_mul(r, rm, one, k_p384_n, g_p384_ninv, 12);
    lw_secure_zero(am, sizeof(am));
    lw_secure_zero(bm, sizeof(bm));
    lw_secure_zero(rm, sizeof(rm));
    lw_secure_zero(one, sizeof(one));
}

static void sc_inv(uint32_t r[12], const uint32_t a[12]) {
    uint32_t am[12], acc[12], one[12];
    bn_zero(one, 12);
    one[0] = 1;
    bn_mont_mul(acc, one, g_p384_nr2, k_p384_n, g_p384_ninv, 12);
    bn_mont_mul(am, a, g_p384_nr2, k_p384_n, g_p384_ninv, 12);
    for (int i = 11; i >= 0; i--) {
        for (int b = 31; b >= 0; b--) {
            bn_mont_mul(acc, acc, acc, k_p384_n, g_p384_ninv, 12);
            if ((k_p384_n_minus2[i] >> b) & 1u) {
                bn_mont_mul(acc, acc, am, k_p384_n, g_p384_ninv, 12);
            }
        }
    }
    bn_mont_mul(r, acc, one, k_p384_n, g_p384_ninv, 12);
    lw_secure_zero(am, sizeof(am));
    lw_secure_zero(acc, sizeof(acc));
    lw_secure_zero(one, sizeof(one));
}

/* Internal C helper: signs message using ECDSA P-384 + SHA-384, writing 96-byte (R || S) to sig96. Returns 1 on success, 0 on failure. */
int lw_p384_sign_es384_raw(const uint8_t priv48[48], const uint8_t *msg, int64_t msg_len, uint8_t sig96[96]) {
    if (!priv48 || !sig96 || msg_len < 0 || (msg_len > 0 && !msg)) return 0;
    p384_init_mont();
    bool ok = false;
    uint32_t d[12], z[12];
    uint8_t hash[48];
    memset(z, 0, sizeof(z));
    memset(hash, 0, sizeof(hash));

    bn_from_be(d, 12, priv48, 48);
    if (bn_is_zero(d, 12) || bn_cmp(d, k_p384_n, 12) >= 0) goto cleanup;

    lw_sha384_bytes(msg, msg_len, hash);
    bn_from_be(z, 12, hash, 48);
    bn_csub(z, k_p384_n, 12);

    for (int attempt = 0; attempt < 16; attempt++) {
        uint32_t k[12], rx[12], ry[12], r[12], s[12], kinv[12], rd[12], sum[12];
        memset(rx, 0, sizeof(rx));
        memset(ry, 0, sizeof(ry));
        memset(r, 0, sizeof(r));
        memset(s, 0, sizeof(s));
        memset(kinv, 0, sizeof(kinv));
        memset(rd, 0, sizeof(rd));
        memset(sum, 0, sizeof(sum));
        bool gen_ok = p384_random_scalar(k);
        if (gen_ok && p384_scalar_mul(rx, ry, k, k_p384_gx, k_p384_gy)) {
            bn_copy(r, rx, 12);
            bn_csub(r, k_p384_n, 12);
            if (!bn_is_zero(r, 12)) {
                sc_mul(rd, r, d);
                bn_mod_add(sum, z, rd, k_p384_n, 12);
                sc_inv(kinv, k);
                sc_mul(s, kinv, sum);
                if (!bn_is_zero(s, 12)) {
                    bn_to_be(sig96, 48, r, 12);
                    bn_to_be(sig96 + 48, 48, s, 12);
                    ok = true;
                }
            }
        }
        lw_secure_zero(k, sizeof(k));
        lw_secure_zero(rx, sizeof(rx));
        lw_secure_zero(ry, sizeof(ry));
        lw_secure_zero(r, sizeof(r));
        lw_secure_zero(s, sizeof(s));
        lw_secure_zero(kinv, sizeof(kinv));
        lw_secure_zero(rd, sizeof(rd));
        lw_secure_zero(sum, sizeof(sum));
        if (!gen_ok || ok) break;
    }
cleanup:
    if (!ok) lw_secure_zero(sig96, 96);
    lw_secure_zero(d, sizeof(d));
    lw_secure_zero(z, sizeof(z));
    lw_secure_zero(hash, sizeof(hash));
    return ok ? 1 : 0;
}

/* Signs message using ECDSA P-384 + SHA-384, appending 96-byte JWS ES384 (R || S) raw signature. */
bool lw_p384_sign_es384(lw_csl_u8 priv48, lw_csl_u8 msg, gs_rref sig_out) {
    if (priv48.len != 48 || !priv48.data || msg.len < 0 || (msg.len > 0 && !msg.data)) return false;
    uint8_t sig[96];
    bool ok = lw_p384_sign_es384_raw(priv48.data, msg.data, msg.len, sig) != 0;
    if (ok) gs_bld_append(sig_out, sig, 96);
    lw_secure_zero(sig, sizeof(sig));
    return ok;
}

/* Verifies 96-byte raw JWS ES384 (R || S) signature against 96B raw pubkey or 120B SPKI DER. */
bool lw_p384_verify_es384(lw_csl_u8 pub, lw_csl_u8 msg, lw_csl_u8 sig96) {
    if (sig96.len != 96 || !sig96.data || !pub.data || msg.len < 0 || (msg.len > 0 && !msg.data)) return false;
    const uint8_t *xy = NULL;
    if (pub.len == 96) xy = pub.data;
    else if (pub.len == 120 && lw_ct_memeq(pub.data, k_p384_spki_prefix, 24)) xy = pub.data + 24;
    else return false;

    p384_init_mont();
    uint32_t qx[12], qy[12], r[12], s[12];
    bn_from_be(qx, 12, xy, 48);
    bn_from_be(qy, 12, xy + 48, 48);
    if (!p384_on_curve(qx, qy)) return false;

    bn_from_be(r, 12, sig96.data, 48);
    bn_from_be(s, 12, sig96.data + 48, 48);
    if (bn_is_zero(r, 12) || bn_cmp(r, k_p384_n, 12) >= 0) return false;
    if (bn_is_zero(s, 12) || bn_cmp(s, k_p384_n, 12) >= 0) return false;

    uint8_t hash[48];
    lw_sha384_bytes(msg.data, msg.len, hash);
    uint32_t z[12], w[12], u1[12], u2[12];
    bn_from_be(z, 12, hash, 48);
    bn_csub(z, k_p384_n, 12);

    sc_inv(w, s);
    sc_mul(u1, z, w);
    sc_mul(u2, r, w);

    uint32_t p1x[12], p1y[12], p2x[12], p2y[12];
    bool ok1 = p384_scalar_mul(p1x, p1y, u1, k_p384_gx, k_p384_gy);
    bool ok2 = p384_scalar_mul(p2x, p2y, u2, qx, qy);
    p384_jac j1, j2, jsum;
    memset(&j1, 0, sizeof(j1));
    memset(&j2, 0, sizeof(j2));
    memset(&jsum, 0, sizeof(jsum));
    j1.inf = ok1 ? 0u : 0xFFFFFFFFu;
    if (ok1) { fe_to_mont(j1.x, p1x); fe_to_mont(j1.y, p1y); bn_copy(j1.z, g_p384_pone, 12); }
    j2.inf = ok2 ? 0u : 0xFFFFFFFFu;
    if (ok2) { fe_to_mont(j2.x, p2x); fe_to_mont(j2.y, p2y); bn_copy(j2.z, g_p384_pone, 12); }
    p384_jac_add(&jsum, &j1, &j2);

    uint32_t rx[12], ry[12];
    if (!p384_jac_to_affine(rx, ry, &jsum)) return false;
    bn_csub(rx, k_p384_n, 12);
    return lw_ct_memeq((const uint8_t *)rx, (const uint8_t *)r, sizeof(rx));
}

/* ==================== RSA-1024 Keygen, SPKI DER & PKCS#1 v1.5 ==================== */
/*
 * Serialized RSA-1024 private key blob (448 bytes, big-endian):
 *   N (128B) || p (64B) || q (64B) || dp (64B) || dq (64B) || qinv (64B)
 * Serialized RSA-1024 X.509 SubjectPublicKeyInfo DER (162 bytes, e = 65537):
 *   exact match with Go x509.MarshalPKIXPublicKey on a 1024-bit RSA key.
 */

#define RSA_HALF_LIMBS 16
#define RSA_FULL_LIMBS 32

static const uint16_t k_small_primes[128] = {
    3,5,7,11,13,17,19,23,29,31,37,41,43,47,53,59,
    61,67,71,73,79,83,89,97,101,103,107,109,113,127,131,137,
    139,149,151,157,163,167,173,179,181,191,193,197,199,211,223,227,
    229,233,239,241,251,257,263,269,271,277,281,283,293,307,311,313,
    317,331,337,347,349,353,359,367,373,379,383,389,397,401,409,419,
    421,431,433,439,443,449,457,461,463,467,479,487,491,499,503,509,
    521,523,541,547,557,563,569,571,577,587,593,599,601,607,613,617,
    619,631,641,643,647,653,659,661,673,677,683,691,701,709,719,727
};

static uint32_t bn_mod_u32(const uint32_t *a, int n, uint32_t d) {
    uint64_t rem = 0;
    for (int i = n - 1; i >= 0; i--) {
        rem = ((rem << 32) | (uint64_t)a[i]) % (uint64_t)d;
    }
    return (uint32_t)rem;
}

static void bn_add_u32(uint32_t *a, int n, uint32_t v) {
    uint64_t carry = v;
    for (int i = 0; i < n; i++) {
        uint64_t s = (uint64_t)a[i] + carry;
        a[i] = (uint32_t)s;
        carry = s >> 32;
    }
}

static void bn_shr1(uint32_t *a, int n) {
    uint32_t carry = 0;
    for (int i = n - 1; i >= 0; i--) {
        uint32_t next = a[i] & 1u;
        a[i] = (a[i] >> 1) | (carry << 31);
        carry = next;
    }
}

/* Compute exact schoolbook product c[2*n] = a[n] * b[n]. */
static void bn_mul_full(uint32_t *c, const uint32_t *a, const uint32_t *b, int n) {
    bn_zero(c, n * 2);
    for (int i = 0; i < n; i++) {
        uint64_t carry = 0;
        uint64_t ai = a[i];
        for (int j = 0; j < n; j++) {
            uint64_t prod = (uint64_t)c[i + j] + ai * (uint64_t)b[j] + carry;
            c[i + j] = (uint32_t)prod;
            carry = prod >> 32;
        }
        c[i + n] = (uint32_t)carry;
    }
}

/* Constant-time reduction of a[2*n] modulo m[n] -> r[n] via branchless shift-and-subtract (PF08-03). */
static void bn_mod_2n(uint32_t *r, const uint32_t *a, const uint32_t *m, int n) {
    bn_mod_limbs(r, a, 2 * n, m, n);
}

/* Compute e^(-1) mod phi for e = 65537 using extended binary GCD (phi is even, e is odd). */
static bool bn_inv_e65537(uint32_t *d_out, const uint32_t *phi, int n) {
    if (n <= 0 || n > BN_MAX_LIMBS) return false;
    /* Since e = 65537 is prime, if phi % 65537 == 0 then no inverse exists. */
    uint32_t r0 = bn_mod_u32(phi, n, 65537u);
    if (r0 == 0) return false;
    /* Find k in 1..65536 such that (1 + k * phi) is divisible by 65537:
     * 1 + k * r0 == 0 (mod 65537) => k == -r0^(-1) mod 65537. */
    uint32_t inv_r0 = 1;
    uint32_t base = r0, exp = 65535u; /* 65537 is prime -> r0^(65535) = r0^(-1) mod 65537 */
    while (exp > 0) {
        if (exp & 1u) inv_r0 = (uint32_t)(((uint64_t)inv_r0 * base) % 65537ULL);
        base = (uint32_t)(((uint64_t)base * base) % 65537ULL);
        exp >>= 1;
    }
    uint32_t k = (65537u - inv_r0) % 65537u;
    if (k == 0) return false;

    /* Compute (k * phi + 1) / 65537 exactly! */
    uint32_t tmp[BN_MAX_LIMBS + 1];
    uint64_t carry = 1;
    for (int i = 0; i < n; i++) {
        uint64_t prod = (uint64_t)phi[i] * (uint64_t)k + carry;
        tmp[i] = (uint32_t)prod;
        carry = prod >> 32;
    }
    tmp[n] = (uint32_t)carry;

    uint64_t rem = 0;
    for (int i = n; i >= 0; i--) {
        uint64_t cur = (rem << 32) | (uint64_t)tmp[i];
        uint64_t q = cur / 65537ULL;
        rem = cur % 65537ULL;
        if (i < n) d_out[i] = (uint32_t)q;
    }
    lw_secure_zero(tmp, sizeof(tmp));
    if (rem != 0) {
        lw_secure_zero(d_out, (size_t)n * sizeof(uint32_t));
        return false;
    }
    return true;
}

static bool bn_is_probable_prime(const uint32_t *cand, int n) {
    if (n <= 0 || n > BN_MAX_LIMBS || (cand[0] & 1u) == 0u) return false;
    static const uint32_t bases[8] = { 2, 3, 5, 7, 11, 13, 17, 19 };
    uint32_t one[BN_MAX_LIMBS], n_minus1[BN_MAX_LIMBS], d[BN_MAX_LIMBS];
    uint32_t r2[BN_MAX_LIMBS], one_m[BN_MAX_LIMBS], nm1_m[BN_MAX_LIMBS];
    uint32_t a[BN_MAX_LIMBS], am[BN_MAX_LIMBS], x[BN_MAX_LIMBS], prod[BN_MAX_LIMBS];
    bool is_prime = true;
    bn_zero(one, n); one[0] = 1u;
    bn_sub(n_minus1, cand, one, n);
    if (bn_is_zero(n_minus1, n)) {
        lw_secure_zero(one, sizeof(one));
        lw_secure_zero(n_minus1, sizeof(n_minus1));
        return false;
    }
    bn_copy(d, n_minus1, n);
    int s = 0;
    while ((d[0] & 1u) == 0) {
        bn_shr1(d, n);
        s++;
    }

    uint32_t m_inv = bn_mont_inv32(cand[0]);
    bn_mont_r2(r2, cand, n);
    bn_mont_mul(one_m, one, r2, cand, m_inv, n);
    bn_mont_mul(nm1_m, n_minus1, r2, cand, m_inv, n);
    bn_zero(a, n);
    bn_zero(am, n);
    bn_zero(x, n);
    bn_zero(prod, n);

    for (int bi = 0; bi < 8; bi++) {
        bn_zero(a, n);
        a[0] = bases[bi];
        bn_mont_mul(am, a, r2, cand, m_inv, n);
        bn_copy(x, one_m, n);
        for (int i = n - 1; i >= 0; i--) {
            uint32_t w = d[i];
            for (int b = 31; b >= 0; b--) {
                uint32_t mask = lw_ct_mask_from_bit((w >> b) & 1u);
                bn_mont_mul(x, x, x, cand, m_inv, n);
                bn_mont_mul(prod, x, am, cand, m_inv, n);
                lw_ct_cond_copy_u32(mask, x, prod, n);
            }
        }
        if (bn_cmp(x, one_m, n) == 0 || bn_cmp(x, nm1_m, n) == 0) continue;
        bool composite = true;
        for (int r = 1; r < s; r++) {
            bn_mont_mul(x, x, x, cand, m_inv, n);
            if (bn_cmp(x, nm1_m, n) == 0) { composite = false; break; }
        }
        if (composite) {
            is_prime = false;
            break;
        }
    }
    lw_secure_zero(one, sizeof(one));
    lw_secure_zero(n_minus1, sizeof(n_minus1));
    lw_secure_zero(d, sizeof(d));
    lw_secure_zero(r2, sizeof(r2));
    lw_secure_zero(one_m, sizeof(one_m));
    lw_secure_zero(nm1_m, sizeof(nm1_m));
    lw_secure_zero(a, sizeof(a));
    lw_secure_zero(am, sizeof(am));
    lw_secure_zero(x, sizeof(x));
    lw_secure_zero(prod, sizeof(prod));
    return is_prime;
}

static bool rsa_gen_prime512(uint32_t p[RSA_HALF_LIMBS]) {
    uint8_t raw[64];
    uint16_t rems[128];
    bool ok = false;
    for (int outer = 0; outer < 64 && !ok; outer++) {
        if (!lw_csprng_fill(raw, 64)) break;
        raw[0] |= 0xC0u;  /* Ensure top two bits set so p*q is strictly 1024 bits */
        raw[63] |= 0x01u; /* Odd */
        bn_from_be(p, RSA_HALF_LIMBS, raw, 64);

        for (int i = 0; i < 128; i++) rems[i] = (uint16_t)bn_mod_u32(p, RSA_HALF_LIMBS, k_small_primes[i]);

        for (uint32_t step = 0; step < 4096; step++) {
            bool div = false;
            for (int i = 0; i < 128; i++) {
                if (rems[i] == 0) { div = true; break; }
            }
            if (!div) {
                /* Ensure (p - 1) is coprime to e = 65537 */
                if (bn_mod_u32(p, RSA_HALF_LIMBS, 65537u) != 1u) {
                    if (bn_is_probable_prime(p, RSA_HALF_LIMBS)) {
                        ok = true;
                        break;
                    }
                }
            }
            bn_add_u32(p, RSA_HALF_LIMBS, 2u);
            for (int i = 0; i < 128; i++) {
                uint32_t v = (uint32_t)rems[i] + 2u;
                if (v >= k_small_primes[i]) v -= k_small_primes[i];
                rems[i] = (uint16_t)v;
            }
        }
    }
    lw_secure_zero(raw, sizeof(raw));
    lw_secure_zero(rems, sizeof(rems));
    if (!ok) lw_secure_zero(p, RSA_HALF_LIMBS * sizeof(uint32_t));
    return ok;
}

static const uint8_t k_rsa1024_spki_hdr[29] = {
    0x30, 0x81, 0x9f, 0x30, 0x0d, 0x06, 0x09, 0x2a,
    0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01,
    0x05, 0x00, 0x03, 0x81, 0x8d, 0x00, 0x30, 0x81,
    0x89, 0x02, 0x81, 0x81, 0x00
};
static const uint8_t k_rsa1024_spki_trl[5] = {
    0x02, 0x03, 0x01, 0x00, 0x01
};

/* Generates an RSA-1024 keypair: appends 448B private CRT blob to priv_out and 162B SPKI DER to pub_der_out. */
bool lw_rsa1024_keygen(gs_rref priv_out, gs_rref pub_der_out) {
    bool ok = false;
    uint32_t p[RSA_HALF_LIMBS], q[RSA_HALF_LIMBS], n[RSA_FULL_LIMBS];
    uint32_t pm1[RSA_HALF_LIMBS], qm1[RSA_HALF_LIMBS];
    uint32_t dp[RSA_HALF_LIMBS], dq[RSA_HALF_LIMBS], qinv[RSA_HALF_LIMBS];
    uint32_t one[RSA_HALF_LIMBS], two[RSA_HALF_LIMBS], pm2[RSA_HALF_LIMBS];
    uint8_t priv[448], der[162];
    memset(p, 0, sizeof(p));
    memset(q, 0, sizeof(q));
    memset(pm1, 0, sizeof(pm1));
    memset(qm1, 0, sizeof(qm1));
    memset(dp, 0, sizeof(dp));
    memset(dq, 0, sizeof(dq));
    memset(qinv, 0, sizeof(qinv));
    memset(pm2, 0, sizeof(pm2));
    memset(priv, 0, sizeof(priv));
    bn_zero(one, RSA_HALF_LIMBS); one[0] = 1;
    bn_zero(two, RSA_HALF_LIMBS); two[0] = 2;

    for (int tries = 0; tries < 8; tries++) {
        if (!rsa_gen_prime512(p)) goto cleanup;
        if (!rsa_gen_prime512(q)) goto cleanup;
        if (bn_cmp(p, q, RSA_HALF_LIMBS) == 0) continue;
        {
            uint32_t pq_diff[RSA_HALF_LIMBS];
            uint32_t p_lt_q = lw_ct_mask_from_bit(bn_sub(pq_diff, p, q, RSA_HALF_LIMBS));
            lw_ct_cond_swap_u32(p_lt_q, p, q, RSA_HALF_LIMBS);
            lw_secure_zero(pq_diff, sizeof(pq_diff));
        }
        bn_mul_full(n, p, q, RSA_HALF_LIMBS);
        if ((n[RSA_FULL_LIMBS - 1] & 0x80000000u) == 0) continue;

        bn_sub(pm1, p, one, RSA_HALF_LIMBS);
        bn_sub(qm1, q, one, RSA_HALF_LIMBS);
        if (!bn_inv_e65537(dp, pm1, RSA_HALF_LIMBS)) continue;
        if (!bn_inv_e65537(dq, qm1, RSA_HALF_LIMBS)) continue;

        /* qinv = q^(-1) mod p = q^(p - 2) mod p (Fermat's Little Theorem since p is prime!) */
        bn_sub(pm2, p, two, RSA_HALF_LIMBS);
        bn_mod_exp_ct(qinv, q, pm2, RSA_HALF_LIMBS, p, RSA_HALF_LIMBS);

        bn_to_be(priv + 0,   128, n,    RSA_FULL_LIMBS);
        bn_to_be(priv + 128, 64,  p,    RSA_HALF_LIMBS);
        bn_to_be(priv + 192, 64,  q,    RSA_HALF_LIMBS);
        bn_to_be(priv + 256, 64,  dp,   RSA_HALF_LIMBS);
        bn_to_be(priv + 320, 64,  dq,   RSA_HALF_LIMBS);
        bn_to_be(priv + 384, 64,  qinv, RSA_HALF_LIMBS);

        memcpy(der, k_rsa1024_spki_hdr, 29);
        memcpy(der + 29, priv, 128);
        memcpy(der + 157, k_rsa1024_spki_trl, 5);

        gs_bld_append(priv_out, priv, 448);
        gs_bld_append(pub_der_out, der, 162);
        ok = true;
        break;
    }
cleanup:
    lw_secure_zero(p, sizeof(p));
    lw_secure_zero(q, sizeof(q));
    lw_secure_zero(pm1, sizeof(pm1));
    lw_secure_zero(qm1, sizeof(qm1));
    lw_secure_zero(dp, sizeof(dp));
    lw_secure_zero(dq, sizeof(dq));
    lw_secure_zero(qinv, sizeof(qinv));
    lw_secure_zero(pm2, sizeof(pm2));
    lw_secure_zero(priv, sizeof(priv));
    return ok;
}

/* Encrypts plain (<= 117 bytes) using RSA-1024 PKCS#1 v1.5 and 162B SPKI DER (or 128B raw N). */
bool lw_rsa1024_pkcs1_encrypt(lw_csl_u8 pub, lw_csl_u8 plain, gs_rref cipher_out) {
    if (plain.len < 0 || plain.len > 117 || !pub.data || (plain.len > 0 && !plain.data)) return false;
    const uint8_t *n_bytes = NULL;
    if (pub.len == 162 && lw_ct_memeq(pub.data, k_rsa1024_spki_hdr, 29) &&
        lw_ct_memeq(pub.data + 157, k_rsa1024_spki_trl, 5)) {
        n_bytes = pub.data + 29;
    } else if (pub.len == 128) {
        n_bytes = pub.data;
    } else {
        return false;
    }

    bool ok = false;
    uint8_t em[128], out_c[128], pad_b = 0;
    uint32_t m[RSA_FULL_LIMBS], n[RSA_FULL_LIMBS], c[RSA_FULL_LIMBS], e_val[1];
    memset(em, 0, sizeof(em));
    memset(m, 0, sizeof(m));

    em[0] = 0x00;
    em[1] = 0x02;
    size_t ps_len = (size_t)(128 - 3 - plain.len);
    for (size_t i = 0; i < ps_len; i++) {
        pad_b = 0;
        while (pad_b == 0) {
            if (!lw_csprng_fill(&pad_b, 1)) goto cleanup;
        }
        em[2 + i] = pad_b;
    }
    em[2 + ps_len] = 0x00;
    if (plain.len > 0) memcpy(em + 3 + ps_len, plain.data, (size_t)plain.len);

    bn_from_be(m, RSA_FULL_LIMBS, em, 128);
    bn_from_be(n, RSA_FULL_LIMBS, n_bytes, 128);
    if ((n[0] & 1u) == 0 || (n[RSA_FULL_LIMBS - 1] & 0x80000000u) == 0) goto cleanup;
    if (bn_cmp(m, n, RSA_FULL_LIMBS) >= 0) goto cleanup;
    e_val[0] = 65537u;
    bn_mod_exp(c, m, e_val, 1, n, RSA_FULL_LIMBS);

    bn_to_be(out_c, 128, c, RSA_FULL_LIMBS);
    gs_bld_append(cipher_out, out_c, 128);
    ok = true;
cleanup:
    lw_secure_zero(&pad_b, sizeof(pad_b));
    lw_secure_zero(em, sizeof(em));
    lw_secure_zero(m, sizeof(m));
    return ok;
}

/* Decrypts 128-byte RSA-1024 PKCS#1 v1.5 ciphertext using 448B CRT private key blob
 * with multiplicative RSA blinding (c' = c * r^e mod n, m = m' * r^-1 mod n) and
 * constant-time PKCS#1 v1.5 padding validation (CRYPTO-06). */
bool lw_rsa1024_pkcs1_decrypt(lw_csl_u8 priv448, lw_csl_u8 cipher128, gs_rref plain_out) {
    if (priv448.len != 448 || cipher128.len != 128 || !priv448.data || !cipher128.data) return false;
    bool ok = false;
    uint32_t n[RSA_FULL_LIMBS], c[RSA_FULL_LIMBS];
    uint32_t p[RSA_HALF_LIMBS], q[RSA_HALF_LIMBS];
    uint32_t dp[RSA_HALF_LIMBS], dq[RSA_HALF_LIMBS], qinv[RSA_HALF_LIMBS];
    uint32_t r[RSA_FULL_LIMBS], rp[RSA_HALF_LIMBS], rq[RSA_HALF_LIMBS];
    uint32_t r_e[RSA_FULL_LIMBS], n_r2[RSA_FULL_LIMBS];
    uint32_t c_mont[RSA_FULL_LIMBS], c_blind[RSA_FULL_LIMBS];
    uint32_t cp[RSA_HALF_LIMBS], cq[RSA_HALF_LIMBS];
    uint32_t m1[RSA_HALF_LIMBS], m2[RSA_HALF_LIMBS];
    uint32_t m2_mod_p[RSA_HALF_LIMBS], diff[RSA_HALF_LIMBS];
    uint32_t prod_hq[RSA_FULL_LIMBS], h[RSA_HALF_LIMBS];
    uint32_t hq[RSA_FULL_LIMBS], m2_full[RSA_FULL_LIMBS], m_blind[RSA_FULL_LIMBS];
    uint32_t two[RSA_HALF_LIMBS], pm2[RSA_HALF_LIMBS], qm2[RSA_HALF_LIMBS];
    uint32_t rp_inv[RSA_HALF_LIMBS], rq_inv[RSA_HALF_LIMBS], rq_inv_mod_p[RSA_HALF_LIMBS];
    uint32_t r_diff[RSA_HALF_LIMBS], r_prod_hq[RSA_FULL_LIMBS], r_h[RSA_HALF_LIMBS];
    uint32_t r_hq[RSA_FULL_LIMBS], rq_inv_full[RSA_FULL_LIMBS], r_inv[RSA_FULL_LIMBS];
    uint32_t m_mont[RSA_FULL_LIMBS], m[RSA_FULL_LIMBS];
    uint8_t r_raw[128], em[128];
    memset(r, 0, sizeof(r));
    memset(rp, 0, sizeof(rp));
    memset(rq, 0, sizeof(rq));
    memset(r_e, 0, sizeof(r_e));
    memset(n_r2, 0, sizeof(n_r2));
    memset(c_mont, 0, sizeof(c_mont));
    memset(c_blind, 0, sizeof(c_blind));
    memset(cp, 0, sizeof(cp));
    memset(cq, 0, sizeof(cq));
    memset(m1, 0, sizeof(m1));
    memset(m2, 0, sizeof(m2));
    memset(m2_mod_p, 0, sizeof(m2_mod_p));
    memset(diff, 0, sizeof(diff));
    memset(prod_hq, 0, sizeof(prod_hq));
    memset(h, 0, sizeof(h));
    memset(hq, 0, sizeof(hq));
    memset(m2_full, 0, sizeof(m2_full));
    memset(m_blind, 0, sizeof(m_blind));
    memset(two, 0, sizeof(two));
    memset(pm2, 0, sizeof(pm2));
    memset(qm2, 0, sizeof(qm2));
    memset(rp_inv, 0, sizeof(rp_inv));
    memset(rq_inv, 0, sizeof(rq_inv));
    memset(rq_inv_mod_p, 0, sizeof(rq_inv_mod_p));
    memset(r_diff, 0, sizeof(r_diff));
    memset(r_prod_hq, 0, sizeof(r_prod_hq));
    memset(r_h, 0, sizeof(r_h));
    memset(r_hq, 0, sizeof(r_hq));
    memset(rq_inv_full, 0, sizeof(rq_inv_full));
    memset(r_inv, 0, sizeof(r_inv));
    memset(m_mont, 0, sizeof(m_mont));
    memset(m, 0, sizeof(m));
    memset(r_raw, 0, sizeof(r_raw));
    memset(em, 0, sizeof(em));

    bn_from_be(n,    RSA_FULL_LIMBS, priv448.data + 0,   128);
    bn_from_be(p,    RSA_HALF_LIMBS, priv448.data + 128, 64);
    bn_from_be(q,    RSA_HALF_LIMBS, priv448.data + 192, 64);
    bn_from_be(dp,   RSA_HALF_LIMBS, priv448.data + 256, 64);
    bn_from_be(dq,   RSA_HALF_LIMBS, priv448.data + 320, 64);
    bn_from_be(qinv, RSA_HALF_LIMBS, priv448.data + 384, 64);
    bn_from_be(c,    RSA_FULL_LIMBS, cipher128.data,     128);

    if ((n[0] & 1u) == 0 || (n[RSA_FULL_LIMBS - 1] & 0x80000000u) == 0) goto cleanup;
    if ((p[0] & 1u) == 0 || (q[0] & 1u) == 0) goto cleanup;
    two[0] = 2u;
    if (bn_cmp(p, two, RSA_HALF_LIMBS) <= 0 || bn_cmp(q, two, RSA_HALF_LIMBS) <= 0) goto cleanup;
    if (bn_is_zero(dp, RSA_HALF_LIMBS) || bn_cmp(dp, p, RSA_HALF_LIMBS) >= 0) goto cleanup;
    if (bn_is_zero(dq, RSA_HALF_LIMBS) || bn_cmp(dq, q, RSA_HALF_LIMBS) >= 0) goto cleanup;
    if (bn_is_zero(qinv, RSA_HALF_LIMBS) || bn_cmp(qinv, p, RSA_HALF_LIMBS) >= 0) goto cleanup;
    {
        uint32_t pq_check[RSA_FULL_LIMBS];
        bn_mul_full(pq_check, p, q, RSA_HALF_LIMBS);
        bool pq_ok = lw_ct_memeq((const uint8_t *)pq_check, (const uint8_t *)n, sizeof(n));
        lw_secure_zero(pq_check, sizeof(pq_check));
        if (!pq_ok) goto cleanup;
    }
    if (bn_cmp(c, n, RSA_FULL_LIMBS) >= 0) goto cleanup;

    /* Multiplicative RSA blinding: sample random r in [2, n - 1] with gcd(r, n) == 1. */
    {
        uint32_t one_full[RSA_FULL_LIMBS];
        bn_zero(one_full, RSA_FULL_LIMBS);
        one_full[0] = 1u;
        bool r_ok = false;
        for (int tries = 0; tries < 64; tries++) {
            if (!lw_os_csprng_fill(r_raw, sizeof(r_raw))) break;
            bn_from_be(r, RSA_FULL_LIMBS, r_raw, sizeof(r_raw));
            if (bn_cmp(r, one_full, RSA_FULL_LIMBS) <= 0) continue;
            if (bn_cmp(r, n, RSA_FULL_LIMBS) >= 0) continue;
            bn_mod_2n(rp, r, p, RSA_HALF_LIMBS);
            bn_mod_2n(rq, r, q, RSA_HALF_LIMBS);
            if (bn_is_zero(rp, RSA_HALF_LIMBS) || bn_is_zero(rq, RSA_HALF_LIMBS)) continue;
            r_ok = true;
            break;
        }
        if (!r_ok) goto cleanup;
    }

    /* Blind ciphertext: c' = c * r^65537 mod n. */
    {
        uint32_t e_val[1] = { 65537u };
        uint32_t n_inv = bn_mont_inv32(n[0]);
        bn_mont_r2(n_r2, n, RSA_FULL_LIMBS);
        bn_mod_exp(r_e, r, e_val, 1, n, RSA_FULL_LIMBS);
        bn_mont_mul(c_mont, c, n_r2, n, n_inv, RSA_FULL_LIMBS);
        bn_mont_mul(c_blind, c_mont, r_e, n, n_inv, RSA_FULL_LIMBS);

        /* CRT on blinded ciphertext: m' = (c')^d mod n = (m * r) mod n. */
        bn_mod_2n(cp, c_blind, p, RSA_HALF_LIMBS);
        bn_mod_2n(cq, c_blind, q, RSA_HALF_LIMBS);
        bn_mod_exp_ct(m1, cp, dp, RSA_HALF_LIMBS, p, RSA_HALF_LIMBS);
        bn_mod_exp_ct(m2, cq, dq, RSA_HALF_LIMBS, q, RSA_HALF_LIMBS);

        /* h = qinv * (m1 - m2 mod p) mod p */
        bn_mod_limbs(m2_mod_p, m2, RSA_HALF_LIMBS, p, RSA_HALF_LIMBS);
        bn_mod_sub(diff, m1, m2_mod_p, p, RSA_HALF_LIMBS);

        bn_mul_full(prod_hq, qinv, diff, RSA_HALF_LIMBS);
        bn_mod_2n(h, prod_hq, p, RSA_HALF_LIMBS);

        /* m_blind = m2 + h * q */
        bn_mul_full(hq, h, q, RSA_HALF_LIMBS);
        bn_zero(m2_full, RSA_FULL_LIMBS);
        bn_copy(m2_full, m2, RSA_HALF_LIMBS);
        bn_add(m_blind, hq, m2_full, RSA_FULL_LIMBS);

        /* Compute r^-1 mod n via CRT (Fermat's Little Theorem on prime factors p and q). */
        two[0] = 2u;
        bn_sub(pm2, p, two, RSA_HALF_LIMBS);
        bn_sub(qm2, q, two, RSA_HALF_LIMBS);
        bn_mod_exp_ct(rp_inv, rp, pm2, RSA_HALF_LIMBS, p, RSA_HALF_LIMBS);
        bn_mod_exp_ct(rq_inv, rq, qm2, RSA_HALF_LIMBS, q, RSA_HALF_LIMBS);

        bn_mod_limbs(rq_inv_mod_p, rq_inv, RSA_HALF_LIMBS, p, RSA_HALF_LIMBS);
        bn_mod_sub(r_diff, rp_inv, rq_inv_mod_p, p, RSA_HALF_LIMBS);
        bn_mul_full(r_prod_hq, qinv, r_diff, RSA_HALF_LIMBS);
        bn_mod_2n(r_h, r_prod_hq, p, RSA_HALF_LIMBS);
        bn_mul_full(r_hq, r_h, q, RSA_HALF_LIMBS);
        bn_zero(rq_inv_full, RSA_FULL_LIMBS);
        bn_copy(rq_inv_full, rq_inv, RSA_HALF_LIMBS);
        bn_add(r_inv, r_hq, rq_inv_full, RSA_FULL_LIMBS);

        /* Unblind: m = m_blind * r^-1 mod n. */
        bn_mont_mul(m_mont, m_blind, n_r2, n, n_inv, RSA_FULL_LIMBS);
        bn_mont_mul(m, m_mont, r_inv, n, n_inv, RSA_FULL_LIMBS);
    }

    bn_to_be(em, 128, m, RSA_FULL_LIMBS);
    {
        /* Constant-time PKCS#1 v1.5 padding validation (0x00 || 0x02 || >=8 non-zero PS || 0x00 || M).
         * Combines all Bleichenbacher conditions into a single mask with no secret-dependent early return. */
        uint32_t hdr_ok = lw_ct_eq_u32((uint32_t)em[0], 0x00u) & lw_ct_eq_u32((uint32_t)em[1], 0x02u);
        uint32_t ps_nonzero = 0xFFFFFFFFu;
        uint32_t found = 0u;
        uint32_t sep_idx = 0u;
        for (uint32_t i = 2u; i < 128u; i++) {
            uint32_t is_zero = lw_ct_is_zero_u32((uint32_t)em[i]);
            uint32_t in_min_ps = lw_ct_mask_from_bit((uint32_t)(i < 10u));
            ps_nonzero &= (~in_min_ps) | (~is_zero);
            uint32_t first_zero = is_zero & ~found;
            sep_idx = lw_ct_select_u32(first_zero, i, sep_idx);
            found |= is_zero;
        }
        uint32_t valid_mask = hdr_ok & ps_nonzero & found;
        uint32_t msg_start = lw_ct_select_u32(valid_mask, sep_idx + 1u, 128u);
        uint32_t plen = 128u - msg_start;
        ok = (valid_mask != 0u);
        if (ok && plen > 0u) {
            gs_bld_append(plain_out, em + msg_start, (size_t)plen);
        }
    }
cleanup:
    lw_secure_zero(p, sizeof(p));
    lw_secure_zero(q, sizeof(q));
    lw_secure_zero(dp, sizeof(dp));
    lw_secure_zero(dq, sizeof(dq));
    lw_secure_zero(qinv, sizeof(qinv));
    lw_secure_zero(r, sizeof(r));
    lw_secure_zero(rp, sizeof(rp));
    lw_secure_zero(rq, sizeof(rq));
    lw_secure_zero(r_e, sizeof(r_e));
    lw_secure_zero(n_r2, sizeof(n_r2));
    lw_secure_zero(c_mont, sizeof(c_mont));
    lw_secure_zero(c_blind, sizeof(c_blind));
    lw_secure_zero(cp, sizeof(cp));
    lw_secure_zero(cq, sizeof(cq));
    lw_secure_zero(m1, sizeof(m1));
    lw_secure_zero(m2, sizeof(m2));
    lw_secure_zero(m2_mod_p, sizeof(m2_mod_p));
    lw_secure_zero(diff, sizeof(diff));
    lw_secure_zero(prod_hq, sizeof(prod_hq));
    lw_secure_zero(h, sizeof(h));
    lw_secure_zero(hq, sizeof(hq));
    lw_secure_zero(m2_full, sizeof(m2_full));
    lw_secure_zero(m_blind, sizeof(m_blind));
    lw_secure_zero(two, sizeof(two));
    lw_secure_zero(pm2, sizeof(pm2));
    lw_secure_zero(qm2, sizeof(qm2));
    lw_secure_zero(rp_inv, sizeof(rp_inv));
    lw_secure_zero(rq_inv, sizeof(rq_inv));
    lw_secure_zero(rq_inv_mod_p, sizeof(rq_inv_mod_p));
    lw_secure_zero(r_diff, sizeof(r_diff));
    lw_secure_zero(r_prod_hq, sizeof(r_prod_hq));
    lw_secure_zero(r_h, sizeof(r_h));
    lw_secure_zero(r_hq, sizeof(r_hq));
    lw_secure_zero(rq_inv_full, sizeof(rq_inv_full));
    lw_secure_zero(r_inv, sizeof(r_inv));
    lw_secure_zero(m_mont, sizeof(m_mont));
    lw_secure_zero(m, sizeof(m));
    lw_secure_zero(r_raw, sizeof(r_raw));
    lw_secure_zero(em, sizeof(em));
    return ok;
}
