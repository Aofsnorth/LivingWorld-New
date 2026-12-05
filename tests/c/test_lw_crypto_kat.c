/*
 * Native C99 Cryptographic Known-Answer Tests (KAT) & Negative-Input Tests
 *
 * Covers:
 *  1. lw_crypto_ct.h   — lw_ct_memeq, lw_secure_zero, CT masks/selects/swaps, lw_os_csprng_fill
 *  2. lw_crypto.c      — FIPS 180-4 SHA-1 (+ Minecraft signed-hex), SHA-256 (+ Bedrock MAC),
 *                        SHA-384, NIST SP 800-38A AES-128-CFB8 & AES-256-CTR (+ offset)
 *  3. lw_dtls_crypto.c — NIST SP 800-38D AES-128-GCM (TC1/TC2/TC3/TC4, GMAC, >1536B multi-chunk,
 *                        trailing-0x00 length-block, 0xE1 reduction edge + tamper/truncation),
 *                        DTLS 1.2 record encrypt/decrypt, RFC 4231 HMAC-SHA256, RFC 5246 PRF
 *  4. lw_crypto_asym.c — NIST P-384 ECDH valid KATs (96B/97B/120B SPKI) + off-curve/zero/
 *                        out-of-range scalar & point rejection, P-384 ECDSA ES384 sign/verify
 *  5. lw_dtls_x509.c   — X.509 v3 self-signed P-384 DER generation, ASN.1 structure & signature verify
 *
 * Standalone compile (supply a minimal goose.h shim in a temp include dir defining
 * `typedef void *gs_rref; void gs_bld_append(gs_rref out, const void *data, size_t len);`):
 *   gcc -std=c99 -Wall -Wextra -Isrc/native -I<tmp_shim_dir> \
 *       tests/c/test_lw_crypto_kat.c src/native/lw_crypto.c \
 *       src/native/lw_crypto_asym.c src/native/lw_dtls_crypto.c \
 *       src/native/lw_dtls_x509.c -o <tmp_exe>
 */

#include "lw_crypto_ct.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

/* ==================== Minimal Goose Builder Shim ==================== */

typedef void *gs_rref;

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_csl_u8;

typedef struct {
    uint8_t data[4096];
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

/* lw_crypto.c */
extern void lw_sha1_hex(lw_csl_u8 data, gs_rref out);
extern void lw_mc_sha1_hex(lw_csl_u8 data, gs_rref out);
extern void lw_sha256_raw(lw_csl_u8 data, gs_rref out);
extern bool lw_bedrock_mac(uint64_t counter, lw_csl_u8 plain, lw_csl_u8 key, gs_rref out);
extern void lw_sha384_bytes(const uint8_t *data, int64_t len, uint8_t out[48]);
extern void lw_sha384_raw(lw_csl_u8 data, gs_rref out);
extern bool lw_aes128_cfb8_crypt(lw_csl_u8 key, lw_csl_u8 iv, lw_csl_u8 data, bool encrypt, gs_rref out);
extern bool lw_aes256_ctr_xor_at(lw_csl_u8 key, lw_csl_u8 iv, uint64_t byte_offset, lw_csl_u8 data, gs_rref out);
extern bool lw_aes256_ctr_xor(lw_csl_u8 key, lw_csl_u8 iv, lw_csl_u8 data, gs_rref out);

/* lw_dtls_crypto.c */
extern void lw_hmac_sha256(lw_csl_u8 key, lw_csl_u8 data, gs_rref out);
extern void lw_tls12_prf_sha256(lw_csl_u8 secret, lw_csl_u8 label, lw_csl_u8 seed, int64_t out_len, gs_rref out);
extern bool lw_aes128_gcm_encrypt(lw_csl_u8 key16, lw_csl_u8 nonce12, lw_csl_u8 aad, lw_csl_u8 plain, gs_rref out);
extern bool lw_aes128_gcm_decrypt(lw_csl_u8 key16, lw_csl_u8 nonce12, lw_csl_u8 aad, lw_csl_u8 cipher_and_tag, gs_rref out);
extern bool lw_dtls12_record_encrypt(lw_csl_u8 key16, lw_csl_u8 iv4, uint8_t ct, uint16_t epoch, uint64_t seq,
                                     lw_csl_u8 plain, gs_rref out);
extern bool lw_dtls12_record_decrypt(lw_csl_u8 key16, lw_csl_u8 iv4, uint8_t ct, uint8_t ver_maj, uint8_t ver_min,
                                     uint16_t epoch, uint64_t seq, lw_csl_u8 frag, gs_rref plain_out);

/* lw_crypto_asym.c */
extern bool lw_p384_keygen(gs_rref priv_out, gs_rref pub_out);
extern bool lw_p384_pub_to_spki(lw_csl_u8 pub96, gs_rref der_out);
extern bool lw_p384_spki_to_pub(lw_csl_u8 der120, gs_rref pub_out);
extern bool lw_p384_shared_secret(lw_csl_u8 priv48, lw_csl_u8 peer_pub, gs_rref secret_out);
extern bool lw_p384_sign_es384(lw_csl_u8 priv48, lw_csl_u8 msg, gs_rref sig_out);
extern bool lw_p384_verify_es384(lw_csl_u8 pub, lw_csl_u8 msg, lw_csl_u8 sig96);

/* lw_dtls_x509.c */
extern bool lw_p384_self_signed_cert_der(lw_csl_u8 priv48, lw_csl_u8 pub96, gs_rref out);

/* ==================== Test Harness Helpers ==================== */

static int g_passed = 0;
static int g_failures = 0;

#define CHECK(cond, msg)                                                       \
    do {                                                                       \
        if (!(cond)) {                                                         \
            fprintf(stderr, "[FAIL] %s (line %d)\n", (msg), __LINE__);         \
            g_failures++;                                                      \
        } else {                                                               \
            g_passed++;                                                        \
        }                                                                      \
    } while (0)

static lw_csl_u8 sl_bytes(const uint8_t *p, int64_t n) {
    lw_csl_u8 s;
    s.data = p;
    s.len = n;
    return s;
}

static lw_csl_u8 sl_str(const char *s) {
    return sl_bytes((const uint8_t *)s, (int64_t)strlen(s));
}

static int hex_nibble(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static size_t hex_decode(const char *hex, uint8_t *out, size_t max_out) {
    size_t hlen = strlen(hex);
    if ((hlen & 1u) != 0 || hlen / 2 > max_out) return 0;
    for (size_t i = 0; i < hlen / 2; i++) {
        int hi = hex_nibble(hex[i * 2]);
        int lo = hex_nibble(hex[i * 2 + 1]);
        if (hi < 0 || lo < 0) return 0;
        out[i] = (uint8_t)((hi << 4) | lo);
    }
    return hlen / 2;
}

static bool buf_eq_hex(const uint8_t *actual, size_t actual_len, const char *expected_hex) {
    uint8_t exp[256];
    size_t exp_len = hex_decode(expected_hex, exp, sizeof(exp));
    if (exp_len != actual_len) return false;
    return memcmp(actual, exp, exp_len) == 0;
}

static bool buf_eq_str(const lw_test_buf *b, const char *expected) {
    size_t n = strlen(expected);
    return !b->overflow && b->len == n && memcmp(b->data, expected, n) == 0;
}

/* ==================== Suite 1: lw_crypto_ct.h ==================== */

static void test_ct_helpers_and_secure_zero(void) {
    uint8_t a[16] = {0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15};
    uint8_t b[16] = {0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15};

    CHECK(lw_ct_memeq(a, b, 16), "ct_memeq equal 16-byte buffers");
    CHECK(lw_ct_memeq(a, b, 0), "ct_memeq zero length returns true");

    b[0] ^= 0x01u;
    CHECK(!lw_ct_memeq(a, b, 16), "ct_memeq detects first-byte 1-bit diff");
    b[0] ^= 0x01u;

    b[7] ^= 0x80u;
    CHECK(!lw_ct_memeq(a, b, 16), "ct_memeq detects middle-byte diff");
    b[7] ^= 0x80u;

    b[15] ^= 0x01u;
    CHECK(!lw_ct_memeq(a, b, 16), "ct_memeq detects last-byte diff");
    b[15] ^= 0x01u;

    /* lw_secure_zero */
    uint8_t secret[32];
    memset(secret, 0xA5, sizeof(secret));
    lw_secure_zero(secret, sizeof(secret));
    volatile const uint8_t *vp = secret;
    uint8_t acc = 0;
    for (size_t i = 0; i < sizeof(secret); i++) acc |= vp[i];
    CHECK(acc == 0u, "secure_zero clears all 32 bytes");

    /* Safe no-op on NULL / zero length */
    lw_secure_zero(NULL, 16);
    secret[0] = 0x5Au;
    lw_secure_zero(secret, 0);
    CHECK(vp[0] == 0x5Au, "secure_zero len=0 leaves buffer untouched");
    lw_secure_zero(secret, 1);
    CHECK(vp[0] == 0u, "secure_zero len=1 clears single byte");

    /* CT masks, selects, conditional copy/swap */
    CHECK(lw_ct_mask_from_bit(0u) == 0u, "ct_mask_from_bit(0) == 0");
    CHECK(lw_ct_mask_from_bit(1u) == 0xFFFFFFFFu, "ct_mask_from_bit(1) == all-1s");
    CHECK(lw_ct_mask_from_bit(2u) == 0u, "ct_mask_from_bit(2) uses LSB only");
    CHECK(lw_ct_is_zero_u32(0u) == 0xFFFFFFFFu, "ct_is_zero_u32(0) == all-1s");
    CHECK(lw_ct_is_zero_u32(1u) == 0u, "ct_is_zero_u32(1) == 0");
    CHECK(lw_ct_is_zero_u32(0x80000000u) == 0u, "ct_is_zero_u32(MSB) == 0");
    CHECK(lw_ct_is_nonzero_u32(0u) == 0u, "ct_is_nonzero_u32(0) == 0");
    CHECK(lw_ct_is_nonzero_u32(0xFFFFFFFFu) == 0xFFFFFFFFu, "ct_is_nonzero_u32(MAX) == all-1s");
    CHECK(lw_ct_eq_u32(0x12345678u, 0x12345678u) == 0xFFFFFFFFu, "ct_eq_u32 equal");
    CHECK(lw_ct_eq_u32(0x12345678u, 0x12345679u) == 0u, "ct_eq_u32 unequal");
    CHECK(lw_ct_select_u32(0xFFFFFFFFu, 0x11u, 0x22u) == 0x11u, "ct_select_u32 true");
    CHECK(lw_ct_select_u32(0u, 0x11u, 0x22u) == 0x22u, "ct_select_u32 false");
    CHECK(lw_ct_select_u8(0xFFu, 0xAAu, 0x55u) == 0xAAu, "ct_select_u8 true");
    CHECK(lw_ct_select_u8(0x00u, 0xAAu, 0x55u) == 0x55u, "ct_select_u8 false");

    uint32_t x[3] = {1u, 2u, 3u};
    uint32_t y[3] = {4u, 5u, 6u};
    lw_ct_cond_copy_u32(0u, x, y, 3);
    CHECK(x[0] == 1u && x[1] == 2u && x[2] == 3u, "ct_cond_copy mask=0 no-op");
    lw_ct_cond_copy_u32(0xFFFFFFFFu, x, y, 3);
    CHECK(x[0] == 4u && x[1] == 5u && x[2] == 6u, "ct_cond_copy mask=1 copies");

    uint32_t u[2] = {0xAAu, 0xBBu};
    uint32_t v[2] = {0xCCu, 0xDDu};
    lw_ct_cond_swap_u32(0u, u, v, 2);
    CHECK(u[0] == 0xAAu && v[0] == 0xCCu, "ct_cond_swap mask=0 no-op");
    lw_ct_cond_swap_u32(0xFFFFFFFFu, u, v, 2);
    CHECK(u[0] == 0xCCu && u[1] == 0xDDu && v[0] == 0xAAu && v[1] == 0xBBu,
          "ct_cond_swap mask=1 swaps");

    /* OS CSPRNG */
    uint8_t r1[32], r2[32];
    CHECK(lw_os_csprng_fill(NULL, 0), "csprng_fill(NULL, 0) succeeds");
    CHECK(!lw_os_csprng_fill(NULL, 16), "csprng_fill(NULL, 16) fails closed");
    CHECK(lw_os_csprng_fill(r1, sizeof(r1)), "csprng_fill 32B #1 succeeds");
    CHECK(lw_os_csprng_fill(r2, sizeof(r2)), "csprng_fill 32B #2 succeeds");
    CHECK(!lw_ct_memeq(r1, r2, sizeof(r1)), "two 32B CSPRNG outputs differ");
}

/* ==================== Suite 2: SHA-1 / SHA-256 / SHA-384 (FIPS 180-4) ==================== */

static void test_sha_family_kats(void) {
    lw_test_buf out;

    /* SHA-1 FIPS 180-4 */
    tbuf_reset(&out);
    lw_sha1_hex(sl_str(""), &out);
    CHECK(buf_eq_str(&out, "da39a3ee5e6b4b0d3255bfef95601890afd80709"),
          "SHA-1 empty string KAT");

    tbuf_reset(&out);
    lw_sha1_hex(sl_str("abc"), &out);
    CHECK(buf_eq_str(&out, "a9993e364706816aba3e25717850c26c9cd0d89d"),
          "SHA-1 'abc' KAT");

    tbuf_reset(&out);
    lw_sha1_hex(sl_str("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"), &out);
    CHECK(buf_eq_str(&out, "84983e441c3bd26ebaae4aa1f95129e5e54670f1"),
          "SHA-1 56-byte 2-block KAT");

    /* Minecraft signed-hex SHA-1 */
    tbuf_reset(&out);
    lw_mc_sha1_hex(sl_str("Notch"), &out);
    CHECK(buf_eq_str(&out, "4ed1f46bbe04bc756bcb17c0c7ce3e4632f06a48"),
          "MC signed-hex SHA-1 'Notch' (positive)");

    tbuf_reset(&out);
    lw_mc_sha1_hex(sl_str("jeb_"), &out);
    CHECK(buf_eq_str(&out, "-7c9d5b0044c130109a5d7b5fb5c317c02b4e28c1"),
          "MC signed-hex SHA-1 'jeb_' (negative two's complement)");

    tbuf_reset(&out);
    lw_mc_sha1_hex(sl_str("simon"), &out);
    CHECK(buf_eq_str(&out, "88e16a1019277b15d58faf0541e11910eb756f6"),
          "MC signed-hex SHA-1 'simon' (leading zero stripped)");

    /* SHA-256 FIPS 180-4 */
    tbuf_reset(&out);
    lw_sha256_raw(sl_str(""), &out);
    CHECK(buf_eq_hex(out.data, out.len,
                     "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
          "SHA-256 empty string KAT");

    tbuf_reset(&out);
    lw_sha256_raw(sl_str("abc"), &out);
    CHECK(buf_eq_hex(out.data, out.len,
                     "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
          "SHA-256 'abc' KAT");

    tbuf_reset(&out);
    lw_sha256_raw(sl_str("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"), &out);
    CHECK(buf_eq_hex(out.data, out.len,
                     "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"),
          "SHA-256 56-byte 2-block KAT");

    /* Bedrock 8-byte SHA-256 trailer MAC */
    uint8_t mac_key[32];
    for (int i = 0; i < 32; i++) mac_key[i] = (uint8_t)i;
    tbuf_reset(&out);
    CHECK(lw_bedrock_mac(42u, sl_str("hello bedrock"), sl_bytes(mac_key, 32), &out),
          "bedrock_mac valid inputs succeed");
    CHECK(buf_eq_hex(out.data, out.len, "031f966ad3f035e6"),
          "bedrock_mac KAT matches SHA256(LE64(42)||plain||key)[:8]");

    tbuf_reset(&out);
    CHECK(!lw_bedrock_mac(42u, sl_str("hello"), sl_bytes(mac_key, 16), &out) && out.len == 0,
          "bedrock_mac rejects 16-byte key");
    CHECK(!lw_bedrock_mac(42u, sl_str("hello"), sl_bytes(mac_key, 31), &out) && out.len == 0,
          "bedrock_mac rejects 31-byte key");
    CHECK(!lw_bedrock_mac(42u, sl_bytes(mac_key, -1), sl_bytes(mac_key, 32), &out) && out.len == 0,
          "bedrock_mac rejects negative plain.len");

    /* SHA-384 FIPS 180-4 */
    uint8_t d384[48];
    lw_sha384_bytes((const uint8_t *)"", 0, d384);
    CHECK(buf_eq_hex(d384, 48,
                     "38b060a751ac96384cd9327eb1b1e36a21fdb71114be07434c0cc7bf63f6e1da274edebfe76f65fbd51ad2f14898b95b"),
          "SHA-384 empty string KAT (lw_sha384_bytes)");

    tbuf_reset(&out);
    lw_sha384_raw(sl_str("abc"), &out);
    CHECK(buf_eq_hex(out.data, out.len,
                     "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7"),
          "SHA-384 'abc' KAT (lw_sha384_raw)");

    tbuf_reset(&out);
    lw_sha384_raw(
        sl_str("abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmno"
               "ijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu"),
        &out);
    CHECK(buf_eq_hex(out.data, out.len,
                     "09330c33f71147e83d192fc782cd1b4753111b173b3b05d22fa08086e3b0f712fcc7c71a557e2db966c3e9fa91746039"),
          "SHA-384 112-byte 2-block KAT");
}

/* ==================== Suite 3: AES-128-CFB8 & AES-256-CTR (NIST SP 800-38A) ==================== */

static void test_aes_cfb8_and_ctr_kats(void) {
    lw_test_buf out, dec;

    /* NIST SP 800-38A F.3.13 / F.3.14 CFB8-AES128 */
    uint8_t k128[16], iv128[16], pt_cfb8[18];
    hex_decode("2b7e151628aed2a6abf7158809cf4f3c", k128, sizeof(k128));
    hex_decode("000102030405060708090a0b0c0d0e0f", iv128, sizeof(iv128));
    hex_decode("6bc1bee22e409f96e93d7e117393172aae2d", pt_cfb8, sizeof(pt_cfb8));

    tbuf_reset(&out);
    CHECK(lw_aes128_cfb8_crypt(sl_bytes(k128, 16), sl_bytes(iv128, 16),
                               sl_bytes(pt_cfb8, 18), true, &out),
          "AES-128-CFB8 encrypt returns true");
    CHECK(buf_eq_hex(out.data, out.len, "3b79424c9c0dd436bace9e0ed4586a4f32b9"),
          "AES-128-CFB8 NIST SP 800-38A F.3.13 encrypt KAT");

    tbuf_reset(&dec);
    CHECK(lw_aes128_cfb8_crypt(sl_bytes(k128, 16), sl_bytes(iv128, 16),
                               sl_bytes(out.data, (int64_t)out.len), false, &dec),
          "AES-128-CFB8 decrypt returns true");
    CHECK(dec.len == 18 && memcmp(dec.data, pt_cfb8, 18) == 0,
          "AES-128-CFB8 F.3.14 decrypt roundtrip matches plaintext");

    /* CFB8 empty input & negative key/IV lengths */
    tbuf_reset(&out);
    CHECK(lw_aes128_cfb8_crypt(sl_bytes(k128, 16), sl_bytes(iv128, 16),
                               sl_bytes(pt_cfb8, 0), true, &out) && out.len == 0,
          "AES-128-CFB8 empty input succeeds with 0 bytes");
    CHECK(!lw_aes128_cfb8_crypt(sl_bytes(k128, 15), sl_bytes(iv128, 16),
                                sl_bytes(pt_cfb8, 18), true, &out),
          "AES-128-CFB8 rejects 15-byte key");
    CHECK(!lw_aes128_cfb8_crypt(sl_bytes(k128, 16), sl_bytes(iv128, 12),
                                sl_bytes(pt_cfb8, 18), true, &out),
          "AES-128-CFB8 rejects 12-byte IV");

    /* NIST SP 800-38A F.5.5 / F.5.6 CTR-AES256 */
    uint8_t k256[32], iv_ctr[16], pt_ctr[64];
    hex_decode("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4", k256, sizeof(k256));
    hex_decode("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff", iv_ctr, sizeof(iv_ctr));
    hex_decode("6bc1bee22e409f96e93d7e117393172a"
               "ae2d8a571e03ac9c9eb76fac45af8e51"
               "30c81c46a35ce411e5fbc1191a0a52ef"
               "f69f2445df4f9b17ad2b417be66c3710",
               pt_ctr, sizeof(pt_ctr));

    tbuf_reset(&out);
    CHECK(lw_aes256_ctr_xor(sl_bytes(k256, 32), sl_bytes(iv_ctr, 16),
                            sl_bytes(pt_ctr, 64), &out),
          "AES-256-CTR encrypt returns true");
    CHECK(buf_eq_hex(out.data, out.len,
                     "601ec313775789a5b7a7f504bbf3d228"
                     "f443e3ca4d62b59aca84e990cacaf5c5"
                     "2b0930daa23de94ce87017ba2d84988d"
                     "dfc9c58db67aada613c2dd08457941a6"),
          "AES-256-CTR NIST SP 800-38A F.5.5 encrypt KAT (with counter carry)");

    tbuf_reset(&dec);
    CHECK(lw_aes256_ctr_xor(sl_bytes(k256, 32), sl_bytes(iv_ctr, 16),
                            sl_bytes(out.data, (int64_t)out.len), &dec),
          "AES-256-CTR decrypt returns true");
    CHECK(dec.len == 64 && memcmp(dec.data, pt_ctr, 64) == 0,
          "AES-256-CTR F.5.6 decrypt matches plaintext");

    /* Arbitrary non-block-aligned stream byte offset */
    tbuf_reset(&dec);
    CHECK(lw_aes256_ctr_xor_at(sl_bytes(k256, 32), sl_bytes(iv_ctr, 16), 17u,
                               sl_bytes(pt_ctr + 17, 64 - 17), &dec),
          "AES-256-CTR xor_at offset 17 succeeds");
    CHECK(dec.len == 64 - 17 && memcmp(dec.data, out.data + 17, 64 - 17) == 0,
          "AES-256-CTR xor_at offset 17 matches offset-0 tail");

    /* CTR empty & negative inputs */
    tbuf_reset(&out);
    CHECK(lw_aes256_ctr_xor(sl_bytes(k256, 32), sl_bytes(iv_ctr, 16),
                            sl_bytes(pt_ctr, 0), &out) && out.len == 0,
          "AES-256-CTR empty input succeeds with 0 bytes");
    CHECK(!lw_aes256_ctr_xor(sl_bytes(k256, 16), sl_bytes(iv_ctr, 16),
                             sl_bytes(pt_ctr, 16), &out),
          "AES-256-CTR rejects 16-byte key");
    CHECK(!lw_aes256_ctr_xor(sl_bytes(k256, 32), sl_bytes(iv_ctr, 12),
                             sl_bytes(pt_ctr, 16), &out),
          "AES-256-CTR rejects 12-byte IV");
    CHECK(!lw_aes256_ctr_xor(sl_bytes(k256, 32), sl_bytes(iv_ctr, 16),
                             sl_bytes(pt_ctr, -1), &out),
          "AES-256-CTR rejects negative data length");
}

/* ==================== Suite 4: AES-128-GCM, DTLS 1.2 Record, HMAC & PRF ==================== */

static void test_dtls_gcm_hmac_prf_kats(void) {
    lw_test_buf out, dec;

    /* NIST SP 800-38D Test Case 1: all-zero key/IV, empty PT, empty AAD */
    uint8_t z16[16] = {0}, z12[12] = {0};
    tbuf_reset(&out);
    CHECK(lw_aes128_gcm_encrypt(sl_bytes(z16, 16), sl_bytes(z12, 12),
                                sl_bytes(NULL, 0), sl_bytes(NULL, 0), &out),
          "AES-128-GCM TC1 encrypt succeeds");
    CHECK(buf_eq_hex(out.data, out.len, "58e2fccefa7e3061367f1d57a4e7455a"),
          "AES-128-GCM NIST SP 800-38D TC1 tag KAT");

    tbuf_reset(&dec);
    CHECK(lw_aes128_gcm_decrypt(sl_bytes(z16, 16), sl_bytes(z12, 12),
                                sl_bytes(NULL, 0), sl_bytes(out.data, (int64_t)out.len), &dec) &&
              dec.len == 0,
          "AES-128-GCM TC1 decrypt succeeds with 0 bytes");

    /* NIST SP 800-38D Test Case 2: all-zero key/IV, 16 zero-byte PT, empty AAD */
    tbuf_reset(&out);
    CHECK(lw_aes128_gcm_encrypt(sl_bytes(z16, 16), sl_bytes(z12, 12),
                                sl_bytes(NULL, 0), sl_bytes(z16, 16), &out),
          "AES-128-GCM TC2 encrypt succeeds");
    CHECK(buf_eq_hex(out.data, out.len,
                     "0388dace60b6a392f328c2b971b2fe78"
                     "ab6e47d42cec13bdf53a67b21257bddf"),
          "AES-128-GCM NIST SP 800-38D TC2 CT||Tag KAT");

    /* NIST SP 800-38D Test Case 3: 64-byte PT + 0-byte AAD */
    uint8_t k3[16], iv3[12], pt3[64];
    hex_decode("feffe9928665731c6d6a8f9467308308", k3, sizeof(k3));
    hex_decode("cafebabefacedbaddecaf888", iv3, sizeof(iv3));
    hex_decode("d9313225f88406e5a55909c5aff5269a"
               "86a7a9531534f7da2e4c303d8a318a72"
               "1c3c0c95956809532fcf0e2449a6b525"
               "b16aedf5aa0de657ba637b391aafd255",
               pt3, sizeof(pt3));

    tbuf_reset(&out);
    CHECK(lw_aes128_gcm_encrypt(sl_bytes(k3, 16), sl_bytes(iv3, 12),
                                sl_bytes(NULL, 0), sl_bytes(pt3, 64), &out),
          "AES-128-GCM TC3 encrypt succeeds");
    CHECK(buf_eq_hex(out.data, out.len,
                     "42831ec2217774244b7221b784d0d49c"
                     "e3aa212f2c02a4e035c17e2329aca12e"
                     "21d514b25466931c7d8f6a5aac84aa05"
                     "1ba30b396a0aac973d58e091473f5985"
                     "4d5c2af327cd64a62cf35abd2ba6fab4"),
          "AES-128-GCM NIST SP 800-38D TC3 CT||Tag KAT (64B PT / 0B AAD)");

    tbuf_reset(&dec);
    CHECK(lw_aes128_gcm_decrypt(sl_bytes(k3, 16), sl_bytes(iv3, 12),
                                sl_bytes(NULL, 0), sl_bytes(out.data, (int64_t)out.len), &dec) &&
              dec.len == 64 && memcmp(dec.data, pt3, 64) == 0,
          "AES-128-GCM TC3 decrypt roundtrip matches 64B plaintext");

    /* NIST SP 800-38D Test Case 4: 60-byte PT + 20-byte AAD */
    uint8_t k4[16], iv4[12], pt4[60], aad4[20];
    hex_decode("feffe9928665731c6d6a8f9467308308", k4, sizeof(k4));
    hex_decode("cafebabefacedbaddecaf888", iv4, sizeof(iv4));
    hex_decode("d9313225f88406e5a55909c5aff5269a"
               "86a7a9531534f7da2e4c303d8a318a72"
               "1c3c0c95956809532fcf0e2449a6b525"
               "b16aedf5aa0de657ba637b39",
               pt4, sizeof(pt4));
    hex_decode("feedfacedeadbeeffeedfacedeadbeefabaddad2", aad4, sizeof(aad4));

    tbuf_reset(&out);
    CHECK(lw_aes128_gcm_encrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                sl_bytes(aad4, 20), sl_bytes(pt4, 60), &out),
          "AES-128-GCM TC4 encrypt succeeds");
    CHECK(buf_eq_hex(out.data, out.len,
                     "42831ec2217774244b7221b784d0d49c"
                     "e3aa212f2c02a4e035c17e2329aca12e"
                     "21d514b25466931c7d8f6a5aac84aa05"
                     "1ba30b396a0aac973d58e091"
                     "5bc94fbc3221a5db94fae95ae7121a47"),
          "AES-128-GCM NIST SP 800-38D TC4 CT||Tag KAT");

    tbuf_reset(&dec);
    CHECK(lw_aes128_gcm_decrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                sl_bytes(aad4, 20), sl_bytes(out.data, (int64_t)out.len), &dec),
          "AES-128-GCM TC4 decrypt succeeds");
    CHECK(dec.len == 60 && memcmp(dec.data, pt4, 60) == 0,
          "AES-128-GCM TC4 decrypted plaintext matches");

    /* GCM negative / tamper tests (must return false AND leak 0 bytes) */
    uint8_t tampered[76];
    memcpy(tampered, out.data, 76);

    tampered[0] ^= 0x01u;
    tbuf_reset(&dec);
    CHECK(!lw_aes128_gcm_decrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                 sl_bytes(aad4, 20), sl_bytes(tampered, 76), &dec) && dec.len == 0,
          "AES-128-GCM rejects flipped ciphertext bit without leaking plaintext");
    tampered[0] ^= 0x01u;

    tampered[75] ^= 0x01u;
    tbuf_reset(&dec);
    CHECK(!lw_aes128_gcm_decrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                 sl_bytes(aad4, 20), sl_bytes(tampered, 76), &dec) && dec.len == 0,
          "AES-128-GCM rejects flipped tag bit without leaking plaintext");
    tampered[75] ^= 0x01u;

    aad4[0] ^= 0x80u;
    tbuf_reset(&dec);
    CHECK(!lw_aes128_gcm_decrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                 sl_bytes(aad4, 20), sl_bytes(tampered, 76), &dec) && dec.len == 0,
          "AES-128-GCM rejects flipped AAD bit");
    aad4[0] ^= 0x80u;

    k4[0] ^= 0x01u;
    tbuf_reset(&dec);
    CHECK(!lw_aes128_gcm_decrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                 sl_bytes(aad4, 20), sl_bytes(tampered, 76), &dec) && dec.len == 0,
          "AES-128-GCM rejects wrong key");
    k4[0] ^= 0x01u;

    /* GCM invalid lengths / NULL pointers */
    CHECK(!lw_aes128_gcm_decrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                 sl_bytes(aad4, 20), sl_bytes(tampered, 15), &dec),
          "AES-128-GCM decrypt rejects truncated <16B input");
    CHECK(!lw_aes128_gcm_encrypt(sl_bytes(k4, 15), sl_bytes(iv4, 12),
                                 sl_bytes(NULL, 0), sl_bytes(pt4, 16), &out),
          "AES-128-GCM encrypt rejects 15-byte key");
    CHECK(!lw_aes128_gcm_encrypt(sl_bytes(k4, 16), sl_bytes(iv4, 11),
                                 sl_bytes(NULL, 0), sl_bytes(pt4, 16), &out),
          "AES-128-GCM encrypt rejects 11-byte nonce");
    CHECK(!lw_aes128_gcm_encrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                 sl_bytes(NULL, 4), sl_bytes(pt4, 16), &out),
          "AES-128-GCM encrypt rejects NULL AAD with nonzero len");

    /* (b) AAD-only GMAC (0B PT, 20B AAD) + tamper rejection */
    tbuf_reset(&out);
    CHECK(lw_aes128_gcm_encrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                sl_bytes(aad4, 20), sl_bytes(NULL, 0), &out) && out.len == 16,
          "AES-128-GCM AAD-only GMAC produces 16B tag");
    tbuf_reset(&dec);
    CHECK(lw_aes128_gcm_decrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                sl_bytes(aad4, 20), sl_bytes(out.data, 16), &dec) && dec.len == 0,
          "AES-128-GCM AAD-only GMAC decrypt verifies cleanly with 0B output");
    aad4[19] ^= 0x01u;
    tbuf_reset(&dec);
    CHECK(!lw_aes128_gcm_decrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                 sl_bytes(aad4, 20), sl_bytes(out.data, 16), &dec) && dec.len == 0,
          "AES-128-GCM AAD-only GMAC rejects flipped last AAD bit");
    aad4[19] ^= 0x01u;

    /* (c) Multi-chunk boundary sizes (>1536B DTLS_GCM_OUT_CHUNK) with partial tail */
    uint8_t big_pt[3100];
    for (size_t i = 0; i < sizeof(big_pt); i++) {
        big_pt[i] = (uint8_t)((i * 37u + 13u) & 0xFFu);
    }
    const size_t chunk_lens[2] = { 1537u, 3100u };
    for (int ci = 0; ci < 2; ci++) {
        size_t clen = chunk_lens[ci];
        tbuf_reset(&out);
        CHECK(lw_aes128_gcm_encrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                    sl_bytes(aad4, 20), sl_bytes(big_pt, (int64_t)clen), &out) &&
                  !out.overflow && out.len == clen + 16u,
              "AES-128-GCM multi-chunk (>1536B) encrypt succeeds with exact length");
        tbuf_reset(&dec);
        CHECK(lw_aes128_gcm_decrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                    sl_bytes(aad4, 20), sl_bytes(out.data, (int64_t)out.len), &dec) &&
                  !dec.overflow && dec.len == clen && memcmp(dec.data, big_pt, clen) == 0,
              "AES-128-GCM multi-chunk (>1536B) decrypt roundtrip matches plaintext");
        out.data[clen - 1u] ^= 0x01u;
        tbuf_reset(&dec);
        CHECK(!lw_aes128_gcm_decrypt(sl_bytes(k4, 16), sl_bytes(iv4, 12),
                                     sl_bytes(aad4, 20), sl_bytes(out.data, (int64_t)out.len), &dec) &&
                  dec.len == 0,
              "AES-128-GCM multi-chunk (>1536B) rejects tampered tail byte without leaking");
    }

    /* (d) Trailing-0x00 length-block sensitivity (15B vs 16B zero PT and AAD must produce distinct tags) */
    lw_test_buf out_z15, out_z16;
    tbuf_reset(&out_z15);
    tbuf_reset(&out_z16);
    CHECK(lw_aes128_gcm_encrypt(sl_bytes(z16, 16), sl_bytes(z12, 12),
                                sl_bytes(NULL, 0), sl_bytes(z16, 15), &out_z15) && out_z15.len == 31u,
          "AES-128-GCM 15B trailing-0x00 PT encrypt succeeds");
    CHECK(lw_aes128_gcm_encrypt(sl_bytes(z16, 16), sl_bytes(z12, 12),
                                sl_bytes(NULL, 0), sl_bytes(z16, 16), &out_z16) && out_z16.len == 32u,
          "AES-128-GCM 16B trailing-0x00 PT encrypt succeeds");
    CHECK(!lw_ct_memeq(out_z15.data + 15, out_z16.data + 16, 16),
          "AES-128-GCM 15B vs 16B zero-PT tags differ (length-block sensitivity)");

    tbuf_reset(&out_z15);
    tbuf_reset(&out_z16);
    CHECK(lw_aes128_gcm_encrypt(sl_bytes(z16, 16), sl_bytes(z12, 12),
                                sl_bytes(z16, 15), sl_bytes(NULL, 0), &out_z15) && out_z15.len == 16u,
          "AES-128-GCM 15B trailing-0x00 AAD encrypt succeeds");
    CHECK(lw_aes128_gcm_encrypt(sl_bytes(z16, 16), sl_bytes(z12, 12),
                                sl_bytes(z16, 16), sl_bytes(NULL, 0), &out_z16) && out_z16.len == 16u,
          "AES-128-GCM 16B trailing-0x00 AAD encrypt succeeds");
    CHECK(!lw_ct_memeq(out_z15.data, out_z16.data, 16),
          "AES-128-GCM 15B vs 16B zero-AAD tags differ (length-block sensitivity)");

    /* (e) High-bit 0xE1 reduction edge vector (all-0xFF key/IV/AAD/PT exercising 0xE1 polynomial reduction) */
    uint8_t ff_key[16], ff_iv[12], ff_aad[16], ff_pt[32];
    memset(ff_key, 0xFF, sizeof(ff_key));
    memset(ff_iv, 0xFF, sizeof(ff_iv));
    memset(ff_aad, 0xFF, sizeof(ff_aad));
    memset(ff_pt, 0xFF, sizeof(ff_pt));
    tbuf_reset(&out);
    CHECK(lw_aes128_gcm_encrypt(sl_bytes(ff_key, 16), sl_bytes(ff_iv, 12),
                                sl_bytes(ff_aad, 16), sl_bytes(ff_pt, 32), &out) && out.len == 48u,
          "AES-128-GCM 0xE1 high-bit reduction edge vector encrypt succeeds");
    tbuf_reset(&dec);
    CHECK(lw_aes128_gcm_decrypt(sl_bytes(ff_key, 16), sl_bytes(ff_iv, 12),
                                sl_bytes(ff_aad, 16), sl_bytes(out.data, 48), &dec) &&
              dec.len == 32u && memcmp(dec.data, ff_pt, 32) == 0,
          "AES-128-GCM 0xE1 high-bit reduction edge vector decrypt roundtrip matches");
    out.data[31] ^= 0x80u;
    tbuf_reset(&dec);
    CHECK(!lw_aes128_gcm_decrypt(sl_bytes(ff_key, 16), sl_bytes(ff_iv, 12),
                                 sl_bytes(ff_aad, 16), sl_bytes(out.data, 48), &dec) && dec.len == 0,
          "AES-128-GCM 0xE1 edge vector rejects MSB flip");
    out.data[31] ^= 0x80u;
    out.data[31] ^= 0x01u;
    tbuf_reset(&dec);
    CHECK(!lw_aes128_gcm_decrypt(sl_bytes(ff_key, 16), sl_bytes(ff_iv, 12),
                                 sl_bytes(ff_aad, 16), sl_bytes(out.data, 48), &dec) && dec.len == 0,
          "AES-128-GCM 0xE1 edge vector rejects LSB flip");

    /* DTLS 1.2 fused record encrypt/decrypt + tamper rejection */
    uint8_t dtls_iv4[4] = {0x11, 0x22, 0x33, 0x44};
    const char *app_msg = "nethernet-dtls-payload";
    tbuf_reset(&out);
    CHECK(lw_dtls12_record_encrypt(sl_bytes(k4, 16), sl_bytes(dtls_iv4, 4),
                                   23u, 1u, 7u, sl_str(app_msg), &out),
          "DTLS 1.2 record encrypt succeeds");
    CHECK(out.len == 13u + 8u + strlen(app_msg) + 16u,
          "DTLS 1.2 record wire length matches 13B hdr + 8B explicit nonce + PT + 16B tag");

    tbuf_reset(&dec);
    CHECK(lw_dtls12_record_decrypt(sl_bytes(k4, 16), sl_bytes(dtls_iv4, 4),
                                   23u, 0xFEu, 0xFDu, 1u, 7u,
                                   sl_bytes(out.data + 13, (int64_t)(out.len - 13)), &dec),
          "DTLS 1.2 record decrypt succeeds");
    CHECK(buf_eq_str(&dec, app_msg), "DTLS 1.2 record decrypted payload matches");

    tbuf_reset(&dec);
    CHECK(!lw_dtls12_record_decrypt(sl_bytes(k4, 16), sl_bytes(dtls_iv4, 4),
                                    23u, 0xFEu, 0xFDu, 1u, 8u,
                                    sl_bytes(out.data + 13, (int64_t)(out.len - 13)), &dec) &&
              dec.len == 0,
          "DTLS 1.2 record decrypt rejects mismatched sequence number");
    CHECK(!lw_dtls12_record_decrypt(sl_bytes(k4, 16), sl_bytes(dtls_iv4, 4),
                                    23u, 0xFEu, 0xFDu, 1u, 7u,
                                    sl_bytes(out.data + 13, 23), &dec),
          "DTLS 1.2 record decrypt rejects truncated <24B fragment");
    CHECK(!lw_dtls12_record_encrypt(sl_bytes(k4, 16), sl_bytes(dtls_iv4, 3),
                                    23u, 1u, 7u, sl_str(app_msg), &out),
          "DTLS 1.2 record encrypt rejects 3-byte implicit IV");

    /* RFC 4231 HMAC-SHA256 TC1 & TC2 */
    uint8_t hmac_k1[20];
    memset(hmac_k1, 0x0Bu, sizeof(hmac_k1));
    tbuf_reset(&out);
    lw_hmac_sha256(sl_bytes(hmac_k1, 20), sl_str("Hi There"), &out);
    CHECK(buf_eq_hex(out.data, out.len,
                     "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"),
          "HMAC-SHA256 RFC 4231 TC1 KAT");

    tbuf_reset(&out);
    lw_hmac_sha256(sl_str("Jefe"), sl_str("what do ya want for nothing?"), &out);
    CHECK(buf_eq_hex(out.data, out.len,
                     "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"),
          "HMAC-SHA256 RFC 4231 TC2 KAT");

    /* RFC 5246 TLS 1.2 PRF P_SHA256 */
    tbuf_reset(&out);
    lw_tls12_prf_sha256(sl_str("secret"), sl_str("test label"), sl_str("seed"), 48, &out);
    CHECK(buf_eq_hex(out.data, out.len,
                     "bfc72aea54e12f176b7549dc7d0082fe"
                     "cd2be093284636015f9149017f433669"
                     "e453c27d2993bfb7cd5abd8c655edc7a"),
          "TLS 1.2 PRF P_SHA256 48-byte KAT");

    tbuf_reset(&out);
    lw_tls12_prf_sha256(sl_str("secret"), sl_str("test label"), sl_str("seed"), 0, &out);
    CHECK(out.len == 0, "TLS 1.2 PRF out_len=0 produces 0 bytes");
}

/* ==================== Suite 5: P-384 ECDH & ECDSA ES384 (lw_crypto_asym.c) ==================== */

static void test_p384_ecdh_and_es384(void) {
    lw_test_buf out, out2, spki;

    /* Known P-384 ECDH KAT (independent pure-Python reference verified) */
    uint8_t dA[48], dB[48], qA[96], qB[96];
    hex_decode("099f3c7034d4a2c699884d73a375a67f7624ef7c6b3c0f160647b67414dce655e35b538041e649ee3faef896783ab194",
               dA, sizeof(dA));
    hex_decode("41cb0779b4bdb85d4784672fba7ec3329a087039a2185c1b8b5b9f96e4b52e15a562d9e777d7041c24e6e85374a96412",
               dB, sizeof(dB));
    hex_decode("667842d7d180ac2cde6f74f37551f55755c7645c20ef73e31634fe72b4c55ee6de3ac808acb4bdb4c88732aee95f41aa"
               "9482ed1fc0eeb9cafc4984625ccfc23f65032149e0e144ada024181535a0f38eeb9fcff3c2c947dae69b4c634573a81c",
               qA, sizeof(qA));
    hex_decode("7a5c2f53f47d94a947374637b044d521e476b13b567c0c73628f7e741621c5a4c2e6a1b5e34df7c162a241330f416a84"
               "f14cacfd6c5c4fe0629b51130d732643729ab957ae4e5585c81dde03c3143a17245037d70a48d5cc806704e0fe89d42e",
               qB, sizeof(qB));
    const char *exp_shared =
        "69fbb36ebf5390601f54cc30b3e54825ab606ca9983bdeb4d789ed5c8b5a1bec4aa65530e28b9d6d4e1b3d140033c7a6";

    /* 1. ECDH(dA, qB raw 96B) == expected */
    tbuf_reset(&out);
    CHECK(lw_p384_shared_secret(sl_bytes(dA, 48), sl_bytes(qB, 96), &out),
          "P-384 ECDH(dA, qB 96B raw) succeeds");
    CHECK(buf_eq_hex(out.data, out.len, exp_shared),
          "P-384 ECDH(dA, qB) matches reference shared X");

    /* 2. ECDH(dB, qA 97B SEC1 uncompressed 0x04||X||Y) == expected */
    uint8_t qA_sec1[97];
    qA_sec1[0] = 0x04u;
    memcpy(qA_sec1 + 1, qA, 96);
    tbuf_reset(&out2);
    CHECK(lw_p384_shared_secret(sl_bytes(dB, 48), sl_bytes(qA_sec1, 97), &out2),
          "P-384 ECDH(dB, qA 97B SEC1) succeeds");
    CHECK(buf_eq_hex(out2.data, out2.len, exp_shared),
          "P-384 ECDH(dB, qA) matches reference shared X");

    /* 3. ECDH via 120B X.509 SPKI DER */
    tbuf_reset(&spki);
    CHECK(lw_p384_pub_to_spki(sl_bytes(qB, 96), &spki) && spki.len == 120,
          "P-384 pub_to_spki produces 120B DER");
    tbuf_reset(&out);
    CHECK(lw_p384_shared_secret(sl_bytes(dA, 48), sl_bytes(spki.data, 120), &out),
          "P-384 ECDH(dA, qB 120B SPKI) succeeds");
    CHECK(buf_eq_hex(out.data, out.len, exp_shared),
          "P-384 ECDH via SPKI matches reference shared X");

    tbuf_reset(&out2);
    CHECK(lw_p384_spki_to_pub(sl_bytes(spki.data, 120), &out2) &&
              out2.len == 96 && memcmp(out2.data, qB, 96) == 0,
          "P-384 spki_to_pub roundtrips valid point");

    /* 4. d = 1 with generator G yields Gx */
    uint8_t d1[48] = {0}, gen[96];
    d1[47] = 1u;
    hex_decode("aa87ca22be8b05378eb1c71ef320ad746e1d3b628ba79b9859f741e082542a385502f25dbf55296c3a545e3872760ab7"
               "3617de4a96262c6f5d9e98bf9292dc29f8f41dbd289a147ce9da3113b5f0b8c00a60b1ce1d7e819d7a431d7c90ea0e5f",
               gen, sizeof(gen));
    tbuf_reset(&out);
    CHECK(lw_p384_shared_secret(sl_bytes(d1, 48), sl_bytes(gen, 96), &out),
          "P-384 ECDH(1, G) succeeds");
    CHECK(out.len == 48 && memcmp(out.data, gen, 48) == 0,
          "P-384 ECDH(1, G) equals Gx");

    /* 5. Negative P-384 ECDH tests: off-curve, zero point, out-of-range, zero/order scalar */
    uint8_t off_curve[96];
    memcpy(off_curve, qB, 96);
    off_curve[95] ^= 0x01u; /* corrupt Y so point is off-curve */
    tbuf_reset(&out);
    CHECK(!lw_p384_shared_secret(sl_bytes(dA, 48), sl_bytes(off_curve, 96), &out) && out.len == 0,
          "P-384 ECDH rejects off-curve public point (raw 96B)");

    tbuf_reset(&spki);
    lw_p384_pub_to_spki(sl_bytes(off_curve, 96), &spki);
    tbuf_reset(&out);
    CHECK(!lw_p384_shared_secret(sl_bytes(dA, 48), sl_bytes(spki.data, 120), &out) && out.len == 0,
          "P-384 ECDH rejects off-curve public point (SPKI 120B)");
    CHECK(!lw_p384_spki_to_pub(sl_bytes(spki.data, 120), &out) && out.len == 0,
          "P-384 spki_to_pub rejects off-curve point");

    uint8_t zero_pt[96] = {0};
    tbuf_reset(&out);
    CHECK(!lw_p384_shared_secret(sl_bytes(dA, 48), sl_bytes(zero_pt, 96), &out) && out.len == 0,
          "P-384 ECDH rejects all-zero public point (0, 0)");

    uint8_t max_pt[96];
    memset(max_pt, 0xFF, sizeof(max_pt));
    tbuf_reset(&out);
    CHECK(!lw_p384_shared_secret(sl_bytes(dA, 48), sl_bytes(max_pt, 96), &out) && out.len == 0,
          "P-384 ECDH rejects out-of-field coordinates (x,y >= p)");

    uint8_t zero_priv[48] = {0};
    tbuf_reset(&out);
    CHECK(!lw_p384_shared_secret(sl_bytes(zero_priv, 48), sl_bytes(qB, 96), &out) && out.len == 0,
          "P-384 ECDH rejects zero private scalar");

    uint8_t order_n[48];
    hex_decode("ffffffffffffffffffffffffffffffffffffffffffffffffc7634d81f4372ddf581a0db248b0a77aecec196accc52973",
               order_n, sizeof(order_n));
    tbuf_reset(&out);
    CHECK(!lw_p384_shared_secret(sl_bytes(order_n, 48), sl_bytes(qB, 96), &out) && out.len == 0,
          "P-384 ECDH rejects private scalar d == n");

    qA_sec1[0] = 0x02u; /* compressed prefix unsupported */
    CHECK(!lw_p384_shared_secret(sl_bytes(dB, 48), sl_bytes(qA_sec1, 97), &out),
          "P-384 ECDH rejects 97B point with non-0x04 prefix");
    CHECK(!lw_p384_shared_secret(sl_bytes(dA, 47), sl_bytes(qB, 96), &out),
          "P-384 ECDH rejects 47-byte private key");
    CHECK(!lw_p384_shared_secret(sl_bytes(dA, 48), sl_bytes(qB, 95), &out),
          "P-384 ECDH rejects 95-byte public key");

    /* 6. Random keypair ECDH commutativity + ES384 sign/verify + negative signature tests */
    lw_test_buf priv1, pub1, priv2, pub2, s1, s2, sig;
    tbuf_reset(&priv1); tbuf_reset(&pub1);
    tbuf_reset(&priv2); tbuf_reset(&pub2);
    CHECK(lw_p384_keygen(&priv1, &pub1) && priv1.len == 48 && pub1.len == 96,
          "P-384 keygen #1 produces 48B priv + 96B pub");
    CHECK(lw_p384_keygen(&priv2, &pub2) && priv2.len == 48 && pub2.len == 96,
          "P-384 keygen #2 produces 48B priv + 96B pub");

    tbuf_reset(&s1); tbuf_reset(&s2);
    CHECK(lw_p384_shared_secret(sl_bytes(priv1.data, 48), sl_bytes(pub2.data, 96), &s1),
          "P-384 random ECDH A->B succeeds");
    CHECK(lw_p384_shared_secret(sl_bytes(priv2.data, 48), sl_bytes(pub1.data, 96), &s2),
          "P-384 random ECDH B->A succeeds");
    CHECK(s1.len == 48 && lw_ct_memeq(s1.data, s2.data, 48),
          "P-384 random ECDH shared secrets match");

    const char *jwt_msg = "eyJhbGciOiJFUzM4NCJ9.eyJzdWIiOiJsaXZpbmd3b3JsZCJ9";
    tbuf_reset(&sig);
    CHECK(lw_p384_sign_es384(sl_bytes(priv1.data, 48), sl_str(jwt_msg), &sig) && sig.len == 96,
          "P-384 ES384 sign produces 96B R||S signature");
    CHECK(lw_p384_verify_es384(sl_bytes(pub1.data, 96), sl_str(jwt_msg), sl_bytes(sig.data, 96)),
          "P-384 ES384 verify accepts valid signature (raw 96B pubkey)");

    tbuf_reset(&spki);
    lw_p384_pub_to_spki(sl_bytes(pub1.data, 96), &spki);
    CHECK(lw_p384_verify_es384(sl_bytes(spki.data, 120), sl_str(jwt_msg), sl_bytes(sig.data, 96)),
          "P-384 ES384 verify accepts valid signature (SPKI 120B pubkey)");

    /* ES384 negative tests */
    CHECK(!lw_p384_verify_es384(sl_bytes(pub1.data, 96), sl_str("tampered-msg"), sl_bytes(sig.data, 96)),
          "P-384 ES384 rejects tampered message");
    sig.data[0] ^= 0x01u;
    CHECK(!lw_p384_verify_es384(sl_bytes(pub1.data, 96), sl_str(jwt_msg), sl_bytes(sig.data, 96)),
          "P-384 ES384 rejects tampered R");
    sig.data[0] ^= 0x01u;
    sig.data[95] ^= 0x01u;
    CHECK(!lw_p384_verify_es384(sl_bytes(pub1.data, 96), sl_str(jwt_msg), sl_bytes(sig.data, 96)),
          "P-384 ES384 rejects tampered S");
    sig.data[95] ^= 0x01u;

    uint8_t zero_sig[96] = {0};
    CHECK(!lw_p384_verify_es384(sl_bytes(pub1.data, 96), sl_str(jwt_msg), sl_bytes(zero_sig, 96)),
          "P-384 ES384 rejects r==0, s==0 signature");
    CHECK(!lw_p384_verify_es384(sl_bytes(off_curve, 96), sl_str(jwt_msg), sl_bytes(sig.data, 96)),
          "P-384 ES384 rejects off-curve public key");
    CHECK(!lw_p384_sign_es384(sl_bytes(zero_priv, 48), sl_str(jwt_msg), &out),
          "P-384 ES384 sign rejects zero private scalar");

    /* 7. X.509 v3 self-signed P-384 DER roundtrip & cryptographic signature verification */
    lw_test_buf cert;
    tbuf_reset(&cert);
    CHECK(lw_p384_self_signed_cert_der(sl_bytes(priv1.data, 48), sl_bytes(pub1.data, 96), &cert) &&
              !cert.overflow && cert.len > 300u,
          "X.509 P-384 self-signed DER generation succeeds (>300B)");

    /* Verify outer ASN.1 SEQUENCE tag & length == cert.len */
    size_t pos = 0, outer_len = 0;
    bool der_ok = (cert.len >= 4u && cert.data[0] == 0x30u);
    if (der_ok) {
        if ((cert.data[1] & 0x80u) == 0u) {
            outer_len = cert.data[1];
            pos = 2u;
        } else if (cert.data[1] == 0x81u && cert.len >= 3u) {
            outer_len = cert.data[2];
            pos = 3u;
        } else if (cert.data[1] == 0x82u && cert.len >= 4u) {
            outer_len = ((size_t)cert.data[2] << 8) | cert.data[3];
            pos = 4u;
        } else {
            der_ok = false;
        }
    }
    CHECK(der_ok && pos + outer_len == cert.len,
          "X.509 DER outer ASN.1 SEQUENCE length matches exact buffer size");

    /* Extract TBSCertificate SEQUENCE slice */
    size_t tbs_start = pos, tbs_len = 0;
    bool tbs_ok = (der_ok && pos + 4u <= cert.len && cert.data[pos] == 0x30u);
    if (tbs_ok) {
        size_t hdr = 0, body = 0;
        if ((cert.data[pos + 1u] & 0x80u) == 0u) {
            body = cert.data[pos + 1u]; hdr = 2u;
        } else if (cert.data[pos + 1u] == 0x81u) {
            body = cert.data[pos + 2u]; hdr = 3u;
        } else if (cert.data[pos + 1u] == 0x82u) {
            body = ((size_t)cert.data[pos + 2u] << 8) | cert.data[pos + 3u]; hdr = 4u;
        } else {
            tbs_ok = false;
        }
        tbs_len = hdr + body;
        if (tbs_start + tbs_len > cert.len) tbs_ok = false;
    }
    CHECK(tbs_ok && tbs_len > 150u,
          "X.509 DER contains valid TBSCertificate SEQUENCE");

    /* Verify signatureAlgorithm OID = ecdsa-with-SHA384 (1.2.840.10045.4.3.3) */
    static const uint8_t k_alg_ecdsa_sha384[12] = {
        0x30, 0x0A, 0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x03
    };
    size_t alg_pos = tbs_start + tbs_len;
    bool alg_ok = (tbs_ok && alg_pos + 12u <= cert.len &&
                   memcmp(cert.data + alg_pos, k_alg_ecdsa_sha384, 12u) == 0);
    CHECK(alg_ok, "X.509 DER signatureAlgorithm matches ecdsa-with-SHA384 OID");

    /* Extract BIT STRING -> DER SEQUENCE { INTEGER r, INTEGER s } -> raw 96B R||S and verify ES384 */
    size_t bs_pos = alg_pos + 12u;
    uint8_t cert_sig96[96];
    memset(cert_sig96, 0, sizeof(cert_sig96));
    bool sig_parse_ok = (alg_ok && bs_pos + 6u <= cert.len && cert.data[bs_pos] == 0x03u);
    if (sig_parse_ok) {
        size_t bs_hdr = (cert.data[bs_pos + 1u] == 0x81u) ? 3u : 2u;
        size_t p = bs_pos + bs_hdr;
        if (p + 3u >= cert.len || cert.data[p] != 0x00u || cert.data[p + 1u] != 0x30u) {
            sig_parse_ok = false;
        } else {
            p += 1u; /* skip unused-bits byte 0x00 */
            p += (cert.data[p + 1u] == 0x81u) ? 3u : 2u; /* skip signature SEQUENCE header */
            for (int part = 0; part < 2 && sig_parse_ok; part++) {
                if (p + 2u > cert.len || cert.data[p] != 0x02u) { sig_parse_ok = false; break; }
                size_t ilen = cert.data[p + 1u];
                p += 2u;
                if (p + ilen > cert.len || ilen == 0u || ilen > 49u) { sig_parse_ok = false; break; }
                if (ilen == 49u && cert.data[p] == 0x00u) { p += 1u; ilen = 48u; }
                if (ilen > 48u) { sig_parse_ok = false; break; }
                memcpy(cert_sig96 + (size_t)part * 48u + (48u - ilen), cert.data + p, ilen);
                p += ilen;
            }
            if (p != cert.len) sig_parse_ok = false;
        }
    }
    CHECK(sig_parse_ok, "X.509 DER signature BIT STRING parses to valid ECDSA (r, s)");
    CHECK(sig_parse_ok &&
              lw_p384_verify_es384(sl_bytes(pub1.data, 96),
                                   sl_bytes(cert.data + tbs_start, (int64_t)tbs_len),
                                   sl_bytes(cert_sig96, 96)),
          "X.509 P-384 self-signed DER signature cryptographically verifies over TBSCertificate");

    tbuf_reset(&cert);
    CHECK(!lw_p384_self_signed_cert_der(sl_bytes(priv1.data, 47), sl_bytes(pub1.data, 96), &cert) &&
              cert.len == 0u,
          "X.509 P-384 self-signed DER rejects 47-byte private key");
    CHECK(!lw_p384_self_signed_cert_der(sl_bytes(priv1.data, 48), sl_bytes(pub1.data, 95), &cert) &&
              cert.len == 0u,
          "X.509 P-384 self-signed DER rejects 95-byte public key");
}

int main(void) {
    test_ct_helpers_and_secure_zero();
    test_sha_family_kats();
    test_aes_cfb8_and_ctr_kats();
    test_dtls_gcm_hmac_prf_kats();
    test_p384_ecdh_and_es384();

    if (g_failures != 0) {
        fprintf(stderr, "[FAIL] test_lw_crypto_kat: %d passed, %d failed\n", g_passed, g_failures);
        return 1;
    }
    printf("[PASS] test_lw_crypto_kat: %d passed, 0 failed (all 5 C99 crypto KAT suites passed)\n",
           g_passed);
    return 0;
}
