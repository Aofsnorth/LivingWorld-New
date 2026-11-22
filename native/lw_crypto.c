/*
 * LivingWorld Native Online-Mode Crypto Shim (lw_crypto.c)
 *
 * Self-contained C99 implementations (zero external dependencies):
 *   - Minecraft Signed-Hex SHA-1 (Mojang sessionserver serverId hash)
 *   - FIPS-197 AES-128 + CFB8 stream cipher (Java Edition online-mode TCP encryption)
 *   - RFC 4648 Base64URL decoder (Bedrock Edition Xbox Live JWT identity chains)
 */

#include "goose.h"
#include <stdint.h>
#include <stdbool.h>
#include <string.h>

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_csl_u8;

/* ==================== SHA-1 (Minecraft Signed-Hex) ==================== */
static inline uint32_t lw_rotl32(uint32_t x, uint32_t n) {
    return (x << n) | (x >> (32 - n));
}

static void lw_sha1_block(uint32_t h[5], const uint8_t blk[64]) {
    uint32_t w[80];
    for (int i = 0; i < 16; i++) {
        w[i] = ((uint32_t)blk[i*4] << 24) | ((uint32_t)blk[i*4+1] << 16) |
               ((uint32_t)blk[i*4+2] << 8) | (uint32_t)blk[i*4+3];
    }
    for (int i = 16; i < 80; i++) {
        w[i] = lw_rotl32(w[i-3] ^ w[i-8] ^ w[i-14] ^ w[i-16], 1);
    }
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
    for (int i = 0; i < 80; i++) {
        uint32_t f, k;
        if (i < 20)      { f = (b & c) | ((~b) & d); k = 0x5A827999u; }
        else if (i < 40) { f = b ^ c ^ d;            k = 0x6ED9EBA1u; }
        else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDCu; }
        else             { f = b ^ c ^ d;            k = 0xCA62C1D6u; }
        uint32_t tmp = lw_rotl32(a, 5) + f + e + k + w[i];
        e = d; d = c; c = lw_rotl32(b, 30); b = a; a = tmp;
    }
    h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e;
}

void lw_mc_sha1_hex(lw_csl_u8 data, gs_rref out) {
    uint32_t h[5] = { 0x67452301u, 0xEFCDAB89u, 0x98BADCFEu, 0x10325476u, 0xC3D2E1F0u };
    int64_t pos = 0;
    while (pos + 64 <= data.len) {
        lw_sha1_block(h, data.data + pos);
        pos += 64;
    }
    uint8_t tail[128];
    memset(tail, 0, sizeof(tail));
    int64_t rem = data.len - pos;
    if (rem > 0) memcpy(tail, data.data + pos, (size_t)rem);
    tail[rem] = 0x80u;
    int64_t total = (rem < 56) ? 64 : 128;
    uint64_t bits = (uint64_t)data.len * 8u;
    for (int i = 0; i < 8; i++) tail[total - 1 - i] = (uint8_t)((bits >> (i * 8)) & 0xFFu);
    lw_sha1_block(h, tail);
    if (total == 128) lw_sha1_block(h, tail + 64);

    uint8_t digest[20];
    for (int i = 0; i < 5; i++) {
        digest[i*4]   = (uint8_t)(h[i] >> 24);
        digest[i*4+1] = (uint8_t)(h[i] >> 16);
        digest[i*4+2] = (uint8_t)(h[i] >> 8);
        digest[i*4+3] = (uint8_t)(h[i]);
    }
    bool neg = (digest[0] & 0x80u) != 0;
    if (neg) {
        uint16_t carry = 1;
        for (int i = 19; i >= 0; i--) {
            uint16_t v = (uint16_t)(~digest[i] & 0xFFu) + carry;
            digest[i] = (uint8_t)(v & 0xFFu);
            carry = v >> 8;
        }
    }
    static const char hex[] = "0123456789abcdef";
    char buf[42];
    int n = 0;
    if (neg) buf[n++] = '-';
    bool started = false;
    for (int i = 0; i < 20; i++) {
        char hi = hex[(digest[i] >> 4) & 0xFu];
        char lo = hex[digest[i] & 0xFu];
        if (started || hi != '0') { buf[n++] = hi; started = true; }
        if (started || lo != '0' || i == 19) { buf[n++] = lo; started = true; }
    }
    gs_bld_append(out, buf, (size_t)n);
}

/* ==================== AES-128 + CFB8 ==================== */
static const uint8_t k_aes_sbox[256] = {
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

static inline uint8_t lw_xtime(uint8_t x) { return (uint8_t)((x << 1) ^ (((x >> 7) & 1u) * 0x1bu)); }

static void lw_aes128_expand(const uint8_t key[16], uint8_t rk[176]) {
    static const uint8_t rcon[10] = { 0x01,0x02,0x04,0x08,0x10,0x20,0x40,0x80,0x1b,0x36 };
    memcpy(rk, key, 16);
    for (int i = 4; i < 44; i++) {
        uint8_t t[4];
        memcpy(t, rk + (i - 1) * 4, 4);
        if ((i & 3) == 0) {
            uint8_t tmp = t[0];
            t[0] = k_aes_sbox[t[1]] ^ rcon[i / 4 - 1];
            t[1] = k_aes_sbox[t[2]];
            t[2] = k_aes_sbox[t[3]];
            t[3] = k_aes_sbox[tmp];
        }
        for (int j = 0; j < 4; j++) rk[i * 4 + j] = rk[(i - 4) * 4 + j] ^ t[j];
    }
}

static void lw_aes128_encrypt_block(const uint8_t rk[176], const uint8_t in[16], uint8_t out[16]) {
    uint8_t s[16];
    for (int i = 0; i < 16; i++) s[i] = in[i] ^ rk[i];
    for (int r = 1; r <= 10; r++) {
        uint8_t t[16];
        for (int i = 0; i < 16; i++) t[i] = k_aes_sbox[s[i]];
        /* ShiftRows */
        s[0]=t[0];  s[4]=t[4];  s[8]=t[8];   s[12]=t[12];
        s[1]=t[5];  s[5]=t[9];  s[9]=t[13];  s[13]=t[1];
        s[2]=t[10]; s[6]=t[14]; s[10]=t[2];  s[14]=t[6];
        s[3]=t[15]; s[7]=t[3];  s[11]=t[7];  s[15]=t[11];
        if (r < 10) {
            for (int c = 0; c < 4; c++) {
                uint8_t a0=s[c*4], a1=s[c*4+1], a2=s[c*4+2], a3=s[c*4+3];
                uint8_t u = a0 ^ a1 ^ a2 ^ a3;
                s[c*4]   = a0 ^ u ^ lw_xtime(a0 ^ a1);
                s[c*4+1] = a1 ^ u ^ lw_xtime(a1 ^ a2);
                s[c*4+2] = a2 ^ u ^ lw_xtime(a2 ^ a3);
                s[c*4+3] = a3 ^ u ^ lw_xtime(a3 ^ a0);
            }
        }
        for (int i = 0; i < 16; i++) s[i] ^= rk[r * 16 + i];
    }
    memcpy(out, s, 16);
}

bool lw_aes128_cfb8_crypt(lw_csl_u8 key, lw_csl_u8 iv, lw_csl_u8 data, bool encrypt, gs_rref out) {
    if (key.len != 16 || iv.len != 16) return false;
    uint8_t rk[176];
    lw_aes128_expand(key.data, rk);
    uint8_t reg[16], ks[16];
    memcpy(reg, iv.data, 16);
    for (int64_t i = 0; i < data.len; i++) {
        lw_aes128_encrypt_block(rk, reg, ks);
        uint8_t inb = data.data[i];
        uint8_t outb = inb ^ ks[0];
        gs_bld_append(out, &outb, 1);
        memmove(reg, reg + 1, 15);
        reg[15] = encrypt ? outb : inb;
    }
    return true;
}

/* ==================== RFC 4648 Base64URL Decoder ==================== */
static int lw_b64_val(uint8_t c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '-' || c == '+') return 62;
    if (c == '_' || c == '/') return 63;
    return -1;
}

bool lw_base64url_decode(lw_csl_u8 src, gs_rref out) {
    uint32_t acc = 0;
    int bits = 0;
    for (int64_t i = 0; i < src.len; i++) {
        uint8_t c = src.data[i];
        if (c == '=' || c == '\r' || c == '\n' || c == ' ') continue;
        int v = lw_b64_val(c);
        if (v < 0) return false;
        acc = (acc << 6) | (uint32_t)v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            uint8_t b = (uint8_t)((acc >> bits) & 0xFFu);
            gs_bld_append(out, &b, 1);
        }
    }
    return true;
}
