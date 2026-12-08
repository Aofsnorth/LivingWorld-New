/*
 * LivingWorld-New Native C99 Cryptographic Backend Selection & ABI Contract
 *
 * Provides compile-time backend selection between:
 *   - LW_CRYPTO_BACKEND_IN_TREE=1 (default): hardened in-tree C99 implementation
 *     (lw_crypto.c, lw_crypto_asym.c, lw_dtls_crypto.c, lw_dtls_x509.c).
 *   - LW_CRYPTO_BACKEND_MBEDTLS=1: future vendored third_party/mbedtls (Apache-2.0)
 *     adapter implementing the exact same Goose C99 FFI surface.
 *
 * Design invariants:
 *   - Pure C99 header; compiles cleanly under `gcc -std=c99 -Wall -Wextra -Werror`.
 *   - Mutual-exclusion guards prevent conflicting or missing backend selection.
 *   - Preserves exact Java 26.3 (Protocol 777) and Bedrock 26.66 (Protocol 2225)
 *     wire compatibility without altering Goose FFI signatures.
 */
#ifndef LW_CRYPTO_BACKEND_H
#define LW_CRYPTO_BACKEND_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ==================== Compile-Time Backend Selection ==================== */

#ifndef LW_CRYPTO_BACKEND_MBEDTLS
#define LW_CRYPTO_BACKEND_MBEDTLS 0
#endif

#ifndef LW_CRYPTO_BACKEND_IN_TREE
#if LW_CRYPTO_BACKEND_MBEDTLS
#define LW_CRYPTO_BACKEND_IN_TREE 0
#else
#define LW_CRYPTO_BACKEND_IN_TREE 1
#endif
#endif

#if (LW_CRYPTO_BACKEND_IN_TREE) && (LW_CRYPTO_BACKEND_MBEDTLS)
#error "Exactly one of LW_CRYPTO_BACKEND_IN_TREE or LW_CRYPTO_BACKEND_MBEDTLS may be enabled."
#endif

#if !(LW_CRYPTO_BACKEND_IN_TREE) && !(LW_CRYPTO_BACKEND_MBEDTLS)
#error "One of LW_CRYPTO_BACKEND_IN_TREE or LW_CRYPTO_BACKEND_MBEDTLS must be enabled."
#endif

#if LW_CRYPTO_BACKEND_MBEDTLS
#define LW_CRYPTO_BACKEND_NAME "mbedtls"
#else
#define LW_CRYPTO_BACKEND_NAME "in-tree-c99"
#endif

/* ==================== Backend Capability Macros ==================== */

#define LW_CRYPTO_CAP_SHA1           1
#define LW_CRYPTO_CAP_SHA256         1
#define LW_CRYPTO_CAP_SHA384         1
#define LW_CRYPTO_CAP_HMAC_SHA256    1
#define LW_CRYPTO_CAP_TLS12_PRF      1
#define LW_CRYPTO_CAP_AES128_CFB8    1
#define LW_CRYPTO_CAP_AES256_CTR     1
#define LW_CRYPTO_CAP_AES128_GCM     1
#define LW_CRYPTO_CAP_P384_ECDH      1
#define LW_CRYPTO_CAP_P384_ES384     1
#define LW_CRYPTO_CAP_RSA1024_PKCS1  1
#define LW_CRYPTO_CAP_X509_P384_DER  1
#define LW_CRYPTO_CAP_OS_CSPRNG      1

#define LW_CRYPTO_CAP_ALL_REQUIRED                                             \
    (LW_CRYPTO_CAP_SHA1 && LW_CRYPTO_CAP_SHA256 && LW_CRYPTO_CAP_SHA384 &&     \
     LW_CRYPTO_CAP_HMAC_SHA256 && LW_CRYPTO_CAP_TLS12_PRF &&                   \
     LW_CRYPTO_CAP_AES128_CFB8 && LW_CRYPTO_CAP_AES256_CTR &&                  \
     LW_CRYPTO_CAP_AES128_GCM && LW_CRYPTO_CAP_P384_ECDH &&                    \
     LW_CRYPTO_CAP_P384_ES384 && LW_CRYPTO_CAP_RSA1024_PKCS1 &&                \
     LW_CRYPTO_CAP_X509_P384_DER && LW_CRYPTO_CAP_OS_CSPRNG)

/* ==================== Goose FFI ABI Types ==================== */

#ifndef LW_CRYPTO_FFI_TYPES_DEFINED
#define LW_CRYPTO_FFI_TYPES_DEFINED
#if !defined(GOOSE_H) && !defined(GOOSE_H_TEST_SHIM)
typedef void *gs_rref;
#endif
typedef struct lw_csl_u8_s {
    const uint8_t *data;
    int64_t len;
} lw_csl_u8;
#endif

/* ==================== Canonical C99 Backend Prototypes ==================== */

/* Symmetric & Hash Primitives (lw_crypto.c / mbedtls adapter) */
extern void lw_sha1_hex(lw_csl_u8 data, gs_rref out);
extern void lw_mc_sha1_hex(lw_csl_u8 data, gs_rref out);
extern void lw_sha256_raw(lw_csl_u8 data, gs_rref out);
extern bool lw_bedrock_mac(uint64_t counter, lw_csl_u8 plain, lw_csl_u8 key, gs_rref out);
extern void lw_sha384_bytes(const uint8_t *data, int64_t len, uint8_t out[48]);
extern void lw_sha384_raw(lw_csl_u8 data, gs_rref out);
extern bool lw_aes128_cfb8_crypt(lw_csl_u8 key, lw_csl_u8 iv, lw_csl_u8 data, bool encrypt, gs_rref out);
extern bool lw_aes256_ctr_xor_at(lw_csl_u8 key, lw_csl_u8 iv, uint64_t byte_offset, lw_csl_u8 data, gs_rref out);
extern bool lw_aes256_ctr_xor(lw_csl_u8 key, lw_csl_u8 iv, lw_csl_u8 data, gs_rref out);

/* DTLS 1.2 PRF, HMAC & AEAD (lw_dtls_crypto.c / mbedtls adapter) */
extern void lw_hmac_sha256(lw_csl_u8 key, lw_csl_u8 data, gs_rref out);
extern void lw_tls12_prf_sha256(lw_csl_u8 secret, lw_csl_u8 label, lw_csl_u8 seed, int64_t out_len, gs_rref out);
extern bool lw_aes128_gcm_encrypt(lw_csl_u8 key16, lw_csl_u8 nonce12, lw_csl_u8 aad, lw_csl_u8 plain, gs_rref out);
extern bool lw_aes128_gcm_decrypt(lw_csl_u8 key16, lw_csl_u8 nonce12, lw_csl_u8 aad, lw_csl_u8 cipher_and_tag, gs_rref out);
extern bool lw_dtls12_record_encrypt(lw_csl_u8 key16, lw_csl_u8 iv4, uint8_t ct, uint16_t epoch, uint64_t seq,
                                     lw_csl_u8 plain, gs_rref out);
extern bool lw_dtls12_record_decrypt(lw_csl_u8 key16, lw_csl_u8 iv4, uint8_t ct, uint8_t ver_maj, uint8_t ver_min,
                                     uint16_t epoch, uint64_t seq, lw_csl_u8 frag, gs_rref plain_out);

/* Asymmetric Primitives: NIST P-384 & RSA-1024 (lw_crypto_asym.c / mbedtls adapter) */
extern bool lw_p384_keygen(gs_rref priv_out, gs_rref pub_out);
extern bool lw_p384_pub_to_spki(lw_csl_u8 pub96, gs_rref der_out);
extern bool lw_p384_spki_to_pub(lw_csl_u8 der120, gs_rref pub_out);
extern bool lw_p384_shared_secret(lw_csl_u8 priv48, lw_csl_u8 peer_pub, gs_rref secret_out);
extern int lw_p384_sign_es384_raw(const uint8_t priv48[48], const uint8_t *msg, int64_t msg_len, uint8_t sig96[96]);
extern bool lw_p384_sign_es384(lw_csl_u8 priv48, lw_csl_u8 msg, gs_rref sig_out);
extern bool lw_p384_verify_es384(lw_csl_u8 pub, lw_csl_u8 msg, lw_csl_u8 sig96);
extern bool lw_rsa1024_keygen(gs_rref priv_out, gs_rref pub_der_out);
extern bool lw_rsa1024_pkcs1_encrypt(lw_csl_u8 pub, lw_csl_u8 plain, gs_rref cipher_out);
extern bool lw_rsa1024_pkcs1_decrypt(lw_csl_u8 priv448, lw_csl_u8 cipher128, gs_rref plain_out);

/* X.509 v3 Self-Signed P-384 DER Certificate (lw_dtls_x509.c / mbedtls adapter) */
extern bool lw_p384_self_signed_cert_der(lw_csl_u8 priv48, lw_csl_u8 pub96, gs_rref out);

#ifdef __cplusplus
}
#endif

#endif /* LW_CRYPTO_BACKEND_H */
