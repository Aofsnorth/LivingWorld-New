/*
 * LivingWorld Native C99 Shim - P-384 ECDSA DER & X.509 v3 Self-Signed Cert (lw_dtls_x509.c)
 *
 * Extracted from lw_dtls_crypto.c (ADR-0006).
 * Delegates SHA-384 (`lw_crypto.c`), constant-time P-384 ES384 signing (`lw_crypto_asym.c`),
 * and OS CSPRNG (`lw_crypto_ct.h`) to the single canonical implementations (CRYPTO-03).
 */

#include "goose.h"
#include "lw_crypto_ct.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_csl_u8;

extern int lw_p384_sign_es384_raw(const uint8_t priv48[48], const uint8_t *msg, int64_t msg_len, uint8_t sig96[96]);
extern bool lw_p384_verify_es384(lw_csl_u8 pub, lw_csl_u8 msg, lw_csl_u8 sig96);

/* ==================== Bounded ASN.1 DER Helpers ==================== */

static bool dtls_der_append(uint8_t *dst, size_t cap, size_t *pos, const uint8_t *src, size_t n) {
    if (!dst || !pos || (n > 0u && !src)) return false;
    if (n > cap || *pos > cap - n) return false;
    if (n > 0u) {
        memcpy(dst + *pos, src, n);
        *pos += n;
    }
    return true;
}

static size_t dtls_der_write_tag_len(uint8_t *out, size_t out_cap, uint8_t tag, size_t len) {
    if (!out || len > 0xFFFFu) return 0u;
    size_t hdr_len = (len < 128u) ? 2u : ((len < 256u) ? 3u : 4u);
    if (hdr_len > out_cap) return 0u;
    size_t p = 0u;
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

/* ==================== ASN.1 DER ECDSA P-384 Signature ==================== */

static size_t dtls_der_encode_uint(const uint8_t *be, size_t len, uint8_t *out, size_t out_cap) {
    if (!be || !out || len == 0u || len > 126u) return 0u;
    size_t off = 0u;
    while (off + 1u < len && be[off] == 0x00u) off++;
    size_t sig_len = len - off;
    bool pad = (be[off] & 0x80u) != 0u;
    size_t val_len = sig_len + (pad ? 1u : 0u);
    if (val_len == 0u || val_len >= 128u || 2u + val_len > out_cap) return 0u;
    size_t p = 0u;
    out[p++] = 0x02u;
    out[p++] = (uint8_t)val_len;
    if (pad) out[p++] = 0x00u;
    memcpy(out + p, be + off, sig_len);
    return p + sig_len;
}

static size_t dtls_raw96_to_der_buf(const uint8_t raw96[96], uint8_t *out, size_t out_cap) {
    if (!raw96 || !out) return 0u;
    uint8_t r_enc[52], s_enc[52];
    size_t r_len = dtls_der_encode_uint(raw96, 48u, r_enc, sizeof(r_enc));
    size_t s_len = dtls_der_encode_uint(raw96 + 48u, 48u, s_enc, sizeof(s_enc));
    size_t total = 0u;
    if (r_len > 0u && s_len > 0u) {
        size_t seq_len = r_len + s_len;
        size_t p = dtls_der_write_tag_len(out, out_cap, 0x30u, seq_len);
        if (p > 0u &&
            dtls_der_append(out, out_cap, &p, r_enc, r_len) &&
            dtls_der_append(out, out_cap, &p, s_enc, s_len)) {
            total = p;
        }
    }
    lw_secure_zero(r_enc, sizeof(r_enc));
    lw_secure_zero(s_enc, sizeof(s_enc));
    if (total == 0u) lw_secure_zero(out, out_cap);
    return total;
}

bool lw_p384_raw_to_der_sig(lw_csl_u8 raw96, gs_rref out) {
    if (raw96.len != 96 || !raw96.data) return false;
    uint8_t der[112];
    size_t der_len = dtls_raw96_to_der_buf(raw96.data, der, sizeof(der));
    if (der_len == 0u) return false;
    gs_bld_append(out, der, der_len);
    lw_secure_zero(der, sizeof(der));
    return true;
}

/* ==================== X.509 v3 Self-Signed P-384 DER Certificate ==================== */

bool lw_p384_self_signed_cert_der(lw_csl_u8 priv48, lw_csl_u8 pub96, gs_rref out) {
    if (priv48.len != 48 || !priv48.data) return false;
    if (pub96.len != 96 || !pub96.data) return false;

    /* Reject degenerate all-zero private scalar in constant time before touching CSPRNG. */
    uint8_t priv_or = 0u;
    for (size_t i = 0u; i < 48u; i++) {
        priv_or |= priv48.data[i];
    }
    if (priv_or == 0u) return false;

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

    static const uint8_t k_serial_hdr[2] = { 0x02u, 0x08u };
    static const uint8_t k_zero_byte[1] = { 0x00u };

    /* Stack-local buffers only (thread-safe, zero shared mutable state, zero heap). */
    uint8_t serial[8];
    uint8_t tbs_body[320];
    uint8_t tbs[360];
    uint8_t raw_sig[96];
    uint8_t sig_der[112];
    uint8_t sig_bitstr[120];
    uint8_t cert[640];
    bool ok = false;

    memset(serial, 0, sizeof(serial));
    memset(raw_sig, 0, sizeof(raw_sig));
    memset(sig_der, 0, sizeof(sig_der));

    /* Random positive 8-byte serial number (MSB cleared, bit 6 set so no leading 0x00 needed) */
    if (!lw_os_csprng_fill(serial, sizeof(serial))) goto cleanup;
    serial[0] = (uint8_t)((serial[0] & 0x3Fu) | 0x40u);

    size_t b = 0u;
    if (!dtls_der_append(tbs_body, sizeof(tbs_body), &b, k_version_v3, sizeof(k_version_v3)) ||
        !dtls_der_append(tbs_body, sizeof(tbs_body), &b, k_serial_hdr, sizeof(k_serial_hdr)) ||
        !dtls_der_append(tbs_body, sizeof(tbs_body), &b, serial, sizeof(serial)) ||
        !dtls_der_append(tbs_body, sizeof(tbs_body), &b, k_alg_ecdsa_sha384, sizeof(k_alg_ecdsa_sha384)) ||
        !dtls_der_append(tbs_body, sizeof(tbs_body), &b, k_dn_livingworld, sizeof(k_dn_livingworld)) ||
        !dtls_der_append(tbs_body, sizeof(tbs_body), &b, k_validity, sizeof(k_validity)) ||
        !dtls_der_append(tbs_body, sizeof(tbs_body), &b, k_dn_livingworld, sizeof(k_dn_livingworld)) ||
        !dtls_der_append(tbs_body, sizeof(tbs_body), &b, k_spki_prefix, sizeof(k_spki_prefix)) ||
        !dtls_der_append(tbs_body, sizeof(tbs_body), &b, pub96.data, 96u)) {
        goto cleanup;
    }

    size_t tbs_len = dtls_der_write_tag_len(tbs, sizeof(tbs), 0x30u, b);
    if (tbs_len == 0u || !dtls_der_append(tbs, sizeof(tbs), &tbs_len, tbs_body, b)) {
        goto cleanup;
    }

    if (!lw_p384_sign_es384_raw(priv48.data, tbs, (int64_t)tbs_len, raw_sig)) {
        goto cleanup;
    }

    /* PF08-12: Validate pub96 is on secp384r1 and matches priv48 (self-signature check)
     * before embedding into the X.509 certificate. */
    lw_csl_u8 tbs_sl = { tbs, (int64_t)tbs_len };
    lw_csl_u8 sig_sl = { raw_sig, 96 };
    if (!lw_p384_verify_es384(pub96, tbs_sl, sig_sl)) {
        goto cleanup;
    }

    size_t sig_der_len = dtls_raw96_to_der_buf(raw_sig, sig_der, sizeof(sig_der));
    lw_secure_zero(raw_sig, sizeof(raw_sig));
    if (sig_der_len == 0u) {
        goto cleanup;
    }

    /* BIT STRING wrapping sig_der: 0x03 <len> 0x00 <sig_der> */
    size_t sb_len = dtls_der_write_tag_len(sig_bitstr, sizeof(sig_bitstr), 0x03u, sig_der_len + 1u);
    if (sb_len == 0u ||
        !dtls_der_append(sig_bitstr, sizeof(sig_bitstr), &sb_len, k_zero_byte, sizeof(k_zero_byte)) ||
        !dtls_der_append(sig_bitstr, sizeof(sig_bitstr), &sb_len, sig_der, sig_der_len)) {
        goto cleanup;
    }

    size_t cert_body_len = tbs_len + sizeof(k_alg_ecdsa_sha384) + sb_len;
    size_t c = dtls_der_write_tag_len(cert, sizeof(cert), 0x30u, cert_body_len);
    if (c == 0u ||
        !dtls_der_append(cert, sizeof(cert), &c, tbs, tbs_len) ||
        !dtls_der_append(cert, sizeof(cert), &c, k_alg_ecdsa_sha384, sizeof(k_alg_ecdsa_sha384)) ||
        !dtls_der_append(cert, sizeof(cert), &c, sig_bitstr, sb_len)) {
        goto cleanup;
    }

    gs_bld_append(out, cert, c);
    ok = true;

cleanup:
    lw_secure_zero(raw_sig, sizeof(raw_sig));
    lw_secure_zero(sig_der, sizeof(sig_der));
    lw_secure_zero(sig_bitstr, sizeof(sig_bitstr));
    lw_secure_zero(serial, sizeof(serial));
    lw_secure_zero(tbs_body, sizeof(tbs_body));
    lw_secure_zero(tbs, sizeof(tbs));
    lw_secure_zero(cert, sizeof(cert));
    return ok;
}
