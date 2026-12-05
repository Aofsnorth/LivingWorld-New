/*
 * Deterministic Bounded Fuzz & Mutation Tests for Native C99 Crypto Parsers
 *
 * Covers:
 *  1. lw_aes128_gcm_decrypt & lw_dtls12_record_decrypt (lw_dtls_crypto.c)
 *  2. lw_p384_verify_es384 (lw_crypto_asym.c)
 *  3. lw_rsa1024_pkcs1_decrypt (lw_crypto_asym.c)
 *  4. lw_p384_self_signed_cert_der (lw_dtls_x509.c)
 *
 * Standalone compile (with minimal goose.h shim in a temp include dir):
 *   gcc -std=c99 -Wall -Wextra -Isrc/native -I<tmp_shim_dir> \
 *       tests/c/fuzz_crypto_parsers.c src/native/lw_crypto.c \
 *       src/native/lw_crypto_asym.c src/native/lw_dtls_crypto.c \
 *       src/native/lw_dtls_x509.c -o <tmp_exe>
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
    uint8_t data[4096];
    size_t len;
    bool overflow;
} lw_fuzz_buf;

static void fbuf_reset(lw_fuzz_buf *b) {
    memset(b->data, 0, sizeof(b->data));
    b->len = 0;
    b->overflow = false;
}

void gs_bld_append(gs_rref out, const void *src, size_t n) {
    lw_fuzz_buf *b = (lw_fuzz_buf *)out;
    if (!b || !src || n == 0) return;
    if (b->len + n > sizeof(b->data)) {
        b->overflow = true;
        return;
    }
    memcpy(b->data + b->len, src, n);
    b->len += n;
}

/* External C99 crypto declarations matching src/native/ */
extern bool lw_aes128_gcm_encrypt(lw_csl_u8 key16, lw_csl_u8 nonce12, lw_csl_u8 aad, lw_csl_u8 plain, gs_rref out);
extern bool lw_aes128_gcm_decrypt(lw_csl_u8 key16, lw_csl_u8 nonce12, lw_csl_u8 aad, lw_csl_u8 cipher_and_tag, gs_rref out);
extern bool lw_dtls12_record_encrypt(lw_csl_u8 key16, lw_csl_u8 iv4, uint8_t ct, uint16_t epoch, uint64_t seq,
                                     lw_csl_u8 plain, gs_rref out);
extern bool lw_dtls12_record_decrypt(lw_csl_u8 key16, lw_csl_u8 iv4, uint8_t ct, uint8_t ver_maj, uint8_t ver_min,
                                     uint16_t epoch, uint64_t seq, lw_csl_u8 frag, gs_rref plain_out);
extern bool lw_p384_keygen(gs_rref priv_out, gs_rref pub_out);
extern bool lw_p384_pub_to_spki(lw_csl_u8 pub96, gs_rref der_out);
extern bool lw_p384_sign_es384(lw_csl_u8 priv48, lw_csl_u8 msg, gs_rref sig_out);
extern bool lw_p384_verify_es384(lw_csl_u8 pub, lw_csl_u8 msg, lw_csl_u8 sig96);
extern bool lw_rsa1024_keygen(gs_rref priv_out, gs_rref pub_der_out);
extern bool lw_rsa1024_pkcs1_encrypt(lw_csl_u8 pub, lw_csl_u8 plain, gs_rref cipher_out);
extern bool lw_rsa1024_pkcs1_decrypt(lw_csl_u8 priv448, lw_csl_u8 cipher128, gs_rref plain_out);
extern bool lw_p384_self_signed_cert_der(lw_csl_u8 priv48, lw_csl_u8 pub96, gs_rref out);

static int g_passed = 0;
static int g_failures = 0;
static uint64_t g_rng = 0x5A17F00D2666263ULL;

#define CHECK(cond, msg)                                                       \
    do {                                                                       \
        if (!(cond)) {                                                         \
            fprintf(stderr, "[FAIL] %s (line %d)\n", (msg), __LINE__);         \
            g_failures++;                                                      \
        } else {                                                               \
            g_passed++;                                                        \
        }                                                                      \
    } while (0)

static lw_csl_u8 sl(const uint8_t *p, int64_t n) {
    lw_csl_u8 s;
    s.data = p;
    s.len = n;
    return s;
}

static uint64_t xorshift64(void) {
    uint64_t x = g_rng;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    g_rng = x;
    return x * 0x2545F4914F6CDD1DULL;
}

static void fill_prng(uint8_t *dst, size_t n) {
    for (size_t i = 0; i < n; i++) {
        dst[i] = (uint8_t)(xorshift64() >> 56);
    }
}

static void fuzz_dtls_gcm_decrypt(void) {
    uint8_t key[32], nonce[24], iv4[8], aad[32], plain[64], big[2048], scratch[256];
    fill_prng(key, sizeof(key));
    fill_prng(nonce, sizeof(nonce));
    fill_prng(iv4, sizeof(iv4));
    fill_prng(aad, sizeof(aad));
    fill_prng(plain, sizeof(plain));
    fill_prng(big, sizeof(big));

    lw_fuzz_buf ct, rec, out;
    fbuf_reset(&ct);
    CHECK(lw_aes128_gcm_encrypt(sl(key, 16), sl(nonce, 12), sl(aad, 32), sl(plain, 64), &ct), "gcm_enc_seed");
    CHECK(ct.len == 80 && !ct.overflow, "gcm_enc_len");

    /* Empty, NULL, negative, boundary, truncated tag, and oversized inputs */
    static const int64_t bad_lens[] = { -1, 0, 1, 7, 15, 16, 17, 2048 };
    for (size_t i = 0; i < sizeof(bad_lens) / sizeof(bad_lens[0]); i++) {
        fbuf_reset(&out);
        CHECK(!lw_aes128_gcm_decrypt(sl(key, 16), sl(nonce, 12), sl(aad, 32), sl(big, bad_lens[i]), &out) && out.len == 0,
              "gcm_bad_ct_len");
        fbuf_reset(&out);
        CHECK(!lw_dtls12_record_decrypt(sl(key, 16), sl(iv4, 4), 23, 0xFE, 0xFD, 1, 7, sl(big, bad_lens[i]), &out) && out.len == 0,
              "dtls_bad_frag_len");
    }
    fbuf_reset(&out);
    CHECK(!lw_aes128_gcm_decrypt(sl(NULL, 16), sl(nonce, 12), sl(aad, 32), sl(ct.data, (int64_t)ct.len), &out), "gcm_null_key");
    CHECK(!lw_aes128_gcm_decrypt(sl(key, 15), sl(nonce, 12), sl(aad, 32), sl(ct.data, (int64_t)ct.len), &out), "gcm_short_key");
    CHECK(!lw_aes128_gcm_decrypt(sl(key, 17), sl(nonce, 12), sl(aad, 32), sl(ct.data, (int64_t)ct.len), &out), "gcm_long_key");
    CHECK(!lw_aes128_gcm_decrypt(sl(key, 16), sl(nonce, 11), sl(aad, 32), sl(ct.data, (int64_t)ct.len), &out), "gcm_short_nonce");
    CHECK(!lw_aes128_gcm_decrypt(sl(key, 16), sl(nonce, 13), sl(aad, 32), sl(ct.data, (int64_t)ct.len), &out), "gcm_long_nonce");
    CHECK(!lw_dtls12_record_decrypt(sl(key, 15), sl(iv4, 4), 23, 0xFE, 0xFD, 1, 7, sl(big, 32), &out), "dtls_short_key");
    CHECK(!lw_dtls12_record_decrypt(sl(key, 16), sl(iv4, 3), 23, 0xFE, 0xFD, 1, 7, sl(big, 32), &out), "dtls_short_iv");

    /* Bit-flip every byte of valid GCM ciphertext + tag */
    for (size_t i = 0; i < ct.len; i++) {
        uint8_t mut[80];
        memcpy(mut, ct.data, ct.len);
        mut[i] ^= (uint8_t)(1u << (i & 7u));
        fbuf_reset(&out);
        CHECK(!lw_aes128_gcm_decrypt(sl(key, 16), sl(nonce, 12), sl(aad, 32), sl(mut, (int64_t)ct.len), &out) && out.len == 0,
              "gcm_bitflip_reject");
    }

    /* Valid DTLS 1.2 record (13B header + 88B fragment) + roundtrip + bit-flips */
    fbuf_reset(&rec);
    CHECK(lw_dtls12_record_encrypt(sl(key, 16), sl(iv4, 4), 23, 1, 42, sl(plain, 64), &rec) && rec.len == 101, "dtls_enc_seed");
    const uint8_t *frag = rec.data + 13;
    const size_t frag_len = rec.len - 13;
    fbuf_reset(&out);
    CHECK(lw_dtls12_record_decrypt(sl(key, 16), sl(iv4, 4), 23, 0xFE, 0xFD, 1, 42, sl(frag, (int64_t)frag_len), &out)
          && out.len == 64 && memcmp(out.data, plain, 64) == 0, "dtls_dec_roundtrip");
    for (size_t i = 0; i < frag_len; i += 4) {
        uint8_t mut[88];
        memcpy(mut, frag, frag_len);
        mut[i] ^= 0x80;
        fbuf_reset(&out);
        CHECK(!lw_dtls12_record_decrypt(sl(key, 16), sl(iv4, 4), 23, 0xFE, 0xFD, 1, 42, sl(mut, (int64_t)frag_len), &out) && out.len == 0,
              "dtls_bitflip_reject");
    }
    fbuf_reset(&out);
    CHECK(!lw_dtls12_record_decrypt(sl(key, 16), sl(iv4, 4), 22, 0xFE, 0xFD, 1, 42, sl(frag, (int64_t)frag_len), &out), "dtls_bad_ct");
    CHECK(!lw_dtls12_record_decrypt(sl(key, 16), sl(iv4, 4), 23, 0xFE, 0xFD, 2, 42, sl(frag, (int64_t)frag_len), &out), "dtls_bad_epoch");
    CHECK(!lw_dtls12_record_decrypt(sl(key, 16), sl(iv4, 4), 23, 0xFE, 0xFD, 1, 43, sl(frag, (int64_t)frag_len), &out), "dtls_bad_seq");

    /* Deterministic PRNG random-length fuzz corpus */
    for (int i = 0; i < 64; i++) {
        size_t n = (size_t)(xorshift64() % sizeof(scratch));
        fill_prng(scratch, n);
        fbuf_reset(&out);
        CHECK(!lw_aes128_gcm_decrypt(sl(key, 16), sl(nonce, 12), sl(aad, 32), sl(scratch, (int64_t)n), &out) && !out.overflow,
              "gcm_prng_reject");
        fbuf_reset(&out);
        CHECK(!lw_dtls12_record_decrypt(sl(key, 16), sl(iv4, 4), 23, 0xFE, 0xFD, 1, (uint64_t)i, sl(scratch, (int64_t)n), &out) && !out.overflow,
              "dtls_prng_reject");
    }
}

static void fuzz_p384_verify_es384(void) {
    lw_fuzz_buf priv, pub, spki, sig;
    uint8_t msg[64], zeros[128], ones[128], mut[128];
    fill_prng(msg, sizeof(msg));
    memset(zeros, 0x00, sizeof(zeros));
    memset(ones, 0xFF, sizeof(ones));

    fbuf_reset(&priv); fbuf_reset(&pub); fbuf_reset(&spki); fbuf_reset(&sig);
    CHECK(lw_p384_keygen(&priv, &pub) && priv.len == 48 && pub.len == 96, "p384_keygen");
    CHECK(lw_p384_pub_to_spki(sl(pub.data, 96), &spki) && spki.len == 120, "p384_spki");
    CHECK(lw_p384_sign_es384(sl(priv.data, 48), sl(msg, 64), &sig) && sig.len == 96, "p384_sign");
    CHECK(lw_p384_verify_es384(sl(pub.data, 96), sl(msg, 64), sl(sig.data, 96)), "p384_verify_raw_ok");
    CHECK(lw_p384_verify_es384(sl(spki.data, 120), sl(msg, 64), sl(sig.data, 96)), "p384_verify_spki_ok");

    /* Empty, NULL, negative, truncated, bad-SPKI, and oversized inputs */
    static const int64_t bad_lens[] = { -1, 0, 1, 48, 95, 97, 119, 121 };
    for (size_t i = 0; i < sizeof(bad_lens) / sizeof(bad_lens[0]); i++) {
        CHECK(!lw_p384_verify_es384(sl(zeros, bad_lens[i]), sl(msg, 64), sl(sig.data, 96)), "p384_bad_pub_len");
        CHECK(!lw_p384_verify_es384(sl(pub.data, 96), sl(msg, 64), sl(zeros, bad_lens[i])), "p384_bad_sig_len");
    }
    CHECK(!lw_p384_verify_es384(sl(NULL, 96), sl(msg, 64), sl(sig.data, 96)), "p384_null_pub");
    CHECK(!lw_p384_verify_es384(sl(pub.data, 96), sl(NULL, 64), sl(sig.data, 96)), "p384_null_msg");
    CHECK(!lw_p384_verify_es384(sl(pub.data, 96), sl(msg, -1), sl(sig.data, 96)), "p384_neg_msg");
    CHECK(!lw_p384_verify_es384(sl(pub.data, 96), sl(msg, 64), sl(NULL, 96)), "p384_null_sig");
    CHECK(!lw_p384_verify_es384(sl(zeros, 96), sl(msg, 64), sl(sig.data, 96)), "p384_zero_pub");
    CHECK(!lw_p384_verify_es384(sl(ones, 96), sl(msg, 64), sl(sig.data, 96)), "p384_ones_pub");
    CHECK(!lw_p384_verify_es384(sl(pub.data, 96), sl(msg, 64), sl(zeros, 96)), "p384_zero_sig");
    CHECK(!lw_p384_verify_es384(sl(pub.data, 96), sl(msg, 64), sl(ones, 96)), "p384_ones_sig");

    memcpy(mut, spki.data, 120);
    mut[0] ^= 0x01;
    CHECK(!lw_p384_verify_es384(sl(mut, 120), sl(msg, 64), sl(sig.data, 96)), "p384_bad_spki_prefix");

    /* Bit-flip mutations across signature, message, and public key + PRNG fuzz */
    for (size_t i = 0; i < 96; i += 6) {
        memcpy(mut, sig.data, 96);
        mut[i] ^= 0x40;
        CHECK(!lw_p384_verify_es384(sl(pub.data, 96), sl(msg, 64), sl(mut, 96)), "p384_sig_bitflip");
    }
    for (int i = 0; i < 24; i++) {
        fill_prng(mut, 120);
        CHECK(!lw_p384_verify_es384(sl(pub.data, 96), sl(msg, 64), sl(mut, 96)), "p384_prng_sig");
        CHECK(!lw_p384_verify_es384(sl(mut, 96), sl(msg, 64), sl(sig.data, 96)), "p384_prng_pub");
    }
}

static void fuzz_rsa1024_pkcs1_decrypt(void) {
    lw_fuzz_buf priv, pub, ct, out;
    uint8_t pt[16], zeros[512], ones[512], mut[512];
    fill_prng(pt, sizeof(pt));
    memset(zeros, 0x00, sizeof(zeros));
    memset(ones, 0xFF, sizeof(ones));

    fbuf_reset(&priv); fbuf_reset(&pub); fbuf_reset(&ct); fbuf_reset(&out);
    CHECK(lw_rsa1024_keygen(&priv, &pub) && priv.len == 448 && pub.len > 0, "rsa_keygen");
    CHECK(lw_rsa1024_pkcs1_encrypt(sl(pub.data, (int64_t)pub.len), sl(pt, 16), &ct) && ct.len == 128, "rsa_enc");
    CHECK(lw_rsa1024_pkcs1_decrypt(sl(priv.data, 448), sl(ct.data, 128), &out) && out.len == 16 && memcmp(out.data, pt, 16) == 0,
          "rsa_dec_roundtrip");

    /* Empty, NULL, negative, truncated, and oversized lengths */
    static const int64_t bad_ct[] = { -1, 0, 1, 127, 129, 512 };
    for (size_t i = 0; i < sizeof(bad_ct) / sizeof(bad_ct[0]); i++) {
        fbuf_reset(&out);
        CHECK(!lw_rsa1024_pkcs1_decrypt(sl(priv.data, 448), sl(zeros, bad_ct[i]), &out) && out.len == 0, "rsa_bad_ct_len");
    }
    static const int64_t bad_priv[] = { -1, 0, 1, 447, 449, 512 };
    for (size_t i = 0; i < sizeof(bad_priv) / sizeof(bad_priv[0]); i++) {
        fbuf_reset(&out);
        CHECK(!lw_rsa1024_pkcs1_decrypt(sl(zeros, bad_priv[i]), sl(ct.data, 128), &out) && out.len == 0, "rsa_bad_priv_len");
    }
    fbuf_reset(&out);
    CHECK(!lw_rsa1024_pkcs1_decrypt(sl(NULL, 448), sl(ct.data, 128), &out), "rsa_null_priv");
    CHECK(!lw_rsa1024_pkcs1_decrypt(sl(priv.data, 448), sl(NULL, 128), &out), "rsa_null_ct");
    CHECK(!lw_rsa1024_pkcs1_decrypt(sl(priv.data, 448), sl(zeros, 128), &out) && out.len == 0, "rsa_zero_ct");
    CHECK(!lw_rsa1024_pkcs1_decrypt(sl(priv.data, 448), sl(ones, 128), &out) && out.len == 0, "rsa_ones_ct");

    /* Bit-flipped & PRNG ciphertexts + malformed 448B private keys */
    for (size_t i = 0; i < 128; i += 4) {
        memcpy(mut, ct.data, 128);
        mut[i] ^= (uint8_t)(1u << (i & 7u));
        fbuf_reset(&out);
        CHECK(!lw_rsa1024_pkcs1_decrypt(sl(priv.data, 448), sl(mut, 128), &out) && out.len == 0, "rsa_ct_bitflip");
    }
    for (int i = 0; i < 24; i++) {
        fill_prng(mut, 128);
        fbuf_reset(&out);
        CHECK(!lw_rsa1024_pkcs1_decrypt(sl(priv.data, 448), sl(mut, 128), &out) && !out.overflow, "rsa_prng_ct");
    }
    fbuf_reset(&out);
    CHECK(!lw_rsa1024_pkcs1_decrypt(sl(zeros, 448), sl(ct.data, 128), &out) && out.len == 0, "rsa_zero_priv");
    CHECK(!lw_rsa1024_pkcs1_decrypt(sl(ones, 448), sl(ct.data, 128), &out) && out.len == 0, "rsa_ones_priv");
    for (int i = 0; i < 16; i++) {
        fill_prng(mut, 448);
        fbuf_reset(&out);
        (void)lw_rsa1024_pkcs1_decrypt(sl(mut, 448), sl(ct.data, 128), &out);
        CHECK(!out.overflow, "rsa_prng_priv_no_ub");
    }
}

static void fuzz_p384_self_signed_cert_der(void) {
    lw_fuzz_buf priv, pub, der;
    uint8_t zeros[256], ones[256], rpriv[48], rpub[96];
    memset(zeros, 0x00, sizeof(zeros));
    memset(ones, 0xFF, sizeof(ones));

    fbuf_reset(&priv); fbuf_reset(&pub); fbuf_reset(&der);
    CHECK(lw_p384_keygen(&priv, &pub) && priv.len == 48 && pub.len == 96, "cert_keygen");
    CHECK(lw_p384_self_signed_cert_der(sl(priv.data, 48), sl(pub.data, 96), &der) && der.len > 64 && der.data[0] == 0x30 && !der.overflow,
          "cert_valid_der");

    static const int64_t bad_p[] = { -1, 0, 1, 47, 49, 256 };
    for (size_t i = 0; i < sizeof(bad_p) / sizeof(bad_p[0]); i++) {
        fbuf_reset(&der);
        CHECK(!lw_p384_self_signed_cert_der(sl(zeros, bad_p[i]), sl(pub.data, 96), &der) && der.len == 0, "cert_bad_priv_len");
    }
    static const int64_t bad_q[] = { -1, 0, 1, 95, 97, 256 };
    for (size_t i = 0; i < sizeof(bad_q) / sizeof(bad_q[0]); i++) {
        fbuf_reset(&der);
        CHECK(!lw_p384_self_signed_cert_der(sl(priv.data, 48), sl(zeros, bad_q[i]), &der) && der.len == 0, "cert_bad_pub_len");
    }
    fbuf_reset(&der);
    CHECK(!lw_p384_self_signed_cert_der(sl(NULL, 48), sl(pub.data, 96), &der), "cert_null_priv");
    CHECK(!lw_p384_self_signed_cert_der(sl(priv.data, 48), sl(NULL, 96), &der), "cert_null_pub");
    CHECK(!lw_p384_self_signed_cert_der(sl(zeros, 48), sl(pub.data, 96), &der) && der.len == 0, "cert_zero_priv");
    CHECK(!lw_p384_self_signed_cert_der(sl(ones, 48), sl(pub.data, 96), &der) && der.len == 0, "cert_ones_priv");

    for (int i = 0; i < 16; i++) {
        fill_prng(rpriv, sizeof(rpriv));
        fill_prng(rpub, sizeof(rpub));
        fbuf_reset(&der);
        (void)lw_p384_self_signed_cert_der(sl(rpriv, 48), sl(rpub, 96), &der);
        CHECK(!der.overflow, "cert_prng_no_ub");
    }
}

int main(void) {
    fuzz_dtls_gcm_decrypt();
    fuzz_p384_verify_es384();
    fuzz_rsa1024_pkcs1_decrypt();
    fuzz_p384_self_signed_cert_der();
    if (g_failures > 0) {
        fprintf(stderr, "fuzz_crypto_parsers: %d FAILED (%d passed)\n", g_failures, g_passed);
        return 1;
    }
    printf("fuzz_crypto_parsers: PASS (%d/%d checks passed, 0 failures)\n", g_passed, g_passed);
    return 0;
}
