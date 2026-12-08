/*
 * LivingWorld Native Online-Mode Crypto Shim - Hashing, AES & Base64 (lw_crypto.c)
 *
 * Self-contained portable C99 implementations (zero external dependencies):
 *   - RFC 1321 MD5 (Minecraft v3 offline UUID & Bedrock pocket-auth-1-xuid UUID)
 *   - Minecraft Signed-Hex SHA-1 (Mojang sessionserver serverId hash)
 *   - FIPS 180-4 SHA-256 raw & SHA-384 raw (Bedrock key derivation, MAC, ES384)
 *   - FIPS-197 AES-128-CFB8 (Java online-mode TCP encryption)
 *   - FIPS-197 AES-256-CTR + Bedrock 8-byte SHA-256 trailer MAC
 *   - RFC 4648 Base64 & Base64URL encode/decode
 *
 * Asymmetric crypto (CSPRNG, BigInt/Montgomery, NIST P-384, RSA-1024) lives in lw_crypto_asym.c.
 */

#include "goose.h"
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <stdio.h>
#include "lw_crypto_ct.h"

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_csl_u8;

/* ==================== RFC 1321 MD5 ==================== */

static inline uint32_t lw_rotl32(uint32_t x, uint32_t n) {
    return (x << n) | (x >> (32 - n));
}

static inline uint32_t lw_rotr32_c(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32 - n));
}

static inline uint64_t lw_rotr64(uint64_t x, uint32_t n) {
    return (x >> n) | (x << (64 - n));
}

static const uint32_t k_md5_k[64] = {
    0xd76aa478u,0xe8c7b756u,0x242070dbu,0xc1bdceeeu,0xf57c0fafu,0x4787c62au,0xa8304613u,0xfd469501u,
    0x698098d8u,0x8b44f7afu,0xffff5bb1u,0x895cd7beu,0x6b901122u,0xfd987193u,0xa679438eu,0x49b40821u,
    0xf61e2562u,0xc040b340u,0x265e5a51u,0xe9b6c7aau,0xd62f105du,0x02441453u,0xd8a1e681u,0xe7d3fbc8u,
    0x21e1cde6u,0xc33707d6u,0xf4d50d87u,0x455a14edu,0xa9e3e905u,0xfcefa3f8u,0x676f02d9u,0x8d2a4c8au,
    0xfffa3942u,0x8771f681u,0x6d9d6122u,0xfde5380cu,0xa4beea44u,0x4bdecfa9u,0xf6bb4b60u,0xbebfbc70u,
    0x289b7ec6u,0xeaa127fau,0xd4ef3085u,0x04881d05u,0xd9d4d039u,0xe6db99e5u,0x1fa27cf8u,0xc4ac5665u,
    0xf4292244u,0x432aff97u,0xab9423a7u,0xfc93a039u,0x655b59c3u,0x8f0ccc92u,0xffeff47du,0x85845dd1u,
    0x6fa87e4fu,0xfe2ce6e0u,0xa3014314u,0x4e0811a1u,0xf7537e82u,0xbd3af235u,0x2ad7d2bbu,0xeb86d391u
};
static const uint8_t k_md5_s[64] = {
    7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,
    5, 9,14,20,5, 9,14,20,5, 9,14,20,5, 9,14,20,
    4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,
    6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21
};

static void lw_md5_block(uint32_t s[4], const uint8_t blk[64]) {
    uint32_t m[16];
    for (int i = 0; i < 16; i++) {
        m[i] = (uint32_t)blk[i*4] | ((uint32_t)blk[i*4+1] << 8) |
               ((uint32_t)blk[i*4+2] << 16) | ((uint32_t)blk[i*4+3] << 24);
    }
    uint32_t a = s[0], b = s[1], c = s[2], d = s[3];
    for (int i = 0; i < 64; i++) {
        uint32_t f, g;
        if (i < 16)      { f = (b & c) | ((~b) & d); g = (uint32_t)i; }
        else if (i < 32) { f = (d & b) | ((~d) & c); g = (uint32_t)((5 * i + 1) & 15); }
        else if (i < 48) { f = b ^ c ^ d;            g = (uint32_t)((3 * i + 5) & 15); }
        else             { f = c ^ (b | (~d));       g = (uint32_t)((7 * i) & 15); }
        uint32_t tmp = d;
        d = c;
        c = b;
        b = b + lw_rotl32(a + f + k_md5_k[i] + m[g], k_md5_s[i]);
        a = tmp;
    }
    s[0] += a; s[1] += b; s[2] += c; s[3] += d;
    lw_secure_zero(m, sizeof(m));
}

void lw_md5(lw_csl_u8 data, gs_rref out) {
    if (data.len < 0 || (data.len > 0 && !data.data)) return;
    uint32_t s[4] = { 0x67452301u, 0xefcdab89u, 0x98badcfeu, 0x10325476u };
    int64_t pos = 0;
    while (pos + 64 <= data.len) {
        lw_md5_block(s, data.data + pos);
        pos += 64;
    }
    uint8_t tail[128];
    memset(tail, 0, sizeof(tail));
    int64_t rem = data.len - pos;
    if (rem > 0) memcpy(tail, data.data + pos, (size_t)rem);
    tail[rem] = 0x80u;
    int64_t total = (rem < 56) ? 64 : 128;
    uint64_t bits = (uint64_t)data.len * 8u;
    for (int i = 0; i < 8; i++) tail[total - 8 + i] = (uint8_t)((bits >> (i * 8)) & 0xFFu);
    lw_md5_block(s, tail);
    if (total == 128) lw_md5_block(s, tail + 64);

    uint8_t digest[16];
    for (int i = 0; i < 4; i++) {
        digest[i*4]   = (uint8_t)(s[i] & 0xFFu);
        digest[i*4+1] = (uint8_t)((s[i] >> 8) & 0xFFu);
        digest[i*4+2] = (uint8_t)((s[i] >> 16) & 0xFFu);
        digest[i*4+3] = (uint8_t)((s[i] >> 24) & 0xFFu);
    }
    gs_bld_append(out, digest, 16);
    lw_secure_zero(digest, sizeof(digest));
    lw_secure_zero(tail, sizeof(tail));
    lw_secure_zero(s, sizeof(s));
}

/* ==================== SHA-1 (Minecraft Signed-Hex) ==================== */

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
    lw_secure_zero(w, sizeof(w));
}

static void lw_sha1_digest(lw_csl_u8 data, uint8_t digest[20]) {
    if (data.len < 0 || (data.len > 0 && !data.data)) {
        lw_secure_zero(digest, 20);
        return;
    }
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

    for (int i = 0; i < 5; i++) {
        digest[i*4]   = (uint8_t)(h[i] >> 24);
        digest[i*4+1] = (uint8_t)(h[i] >> 16);
        digest[i*4+2] = (uint8_t)(h[i] >> 8);
        digest[i*4+3] = (uint8_t)(h[i]);
    }
    lw_secure_zero(tail, sizeof(tail));
    lw_secure_zero(h, sizeof(h));
}

void lw_sha1_hex(lw_csl_u8 data, gs_rref out) {
    if (data.len < 0 || (data.len > 0 && !data.data)) return;
    static const char hex[] = "0123456789abcdef";
    uint8_t digest[20];
    char buf[40];
    lw_sha1_digest(data, digest);
    for (int i = 0; i < 20; i++) {
        buf[i*2] = hex[digest[i] >> 4];
        buf[i*2+1] = hex[digest[i] & 0xFu];
    }
    gs_bld_append(out, buf, sizeof(buf));
    lw_secure_zero(buf, sizeof(buf));
    lw_secure_zero(digest, sizeof(digest));
}

void lw_mc_sha1_hex(lw_csl_u8 data, gs_rref out) {
    if (data.len < 0 || (data.len > 0 && !data.data)) return;
    uint8_t digest[20];
    lw_sha1_digest(data, digest);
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
    lw_secure_zero(buf, sizeof(buf));
    lw_secure_zero(digest, sizeof(digest));
}

/* ==================== FIPS 180-4 SHA-256 (Streaming) ==================== */

static const uint32_t k_c_sha256[64] = {
    0x428a2f98u,0x71374491u,0xb5c0fbcfu,0xe9b5dba5u,0x3956c25bu,0x59f111f1u,0x923f82a4u,0xab1c5ed5u,
    0xd807aa98u,0x12835b01u,0x243185beu,0x550c7dc3u,0x72be5d74u,0x80deb1feu,0x9bdc06a7u,0xc19bf174u,
    0xe49b69c1u,0xefbe4786u,0x0fc19dc6u,0x240ca1ccu,0x2de92c6fu,0x4a7484aau,0x5cb0a9dcu,0x76f988dau,
    0x983e5152u,0xa831c66du,0xb00327c8u,0xbf597fc7u,0xc6e00bf3u,0xd5a79147u,0x06ca6351u,0x14292967u,
    0x27b70a85u,0x2e1b2138u,0x4d2c6dfcu,0x53380d13u,0x650a7354u,0x766a0abbu,0x81c2c92eu,0x92722c85u,
    0xa2bfe8a1u,0xa81a664bu,0xc24b8b70u,0xc76c51a3u,0xd192e819u,0xd6990624u,0xf40e3585u,0x106aa070u,
    0x19a4c116u,0x1e376c08u,0x2748774cu,0x34b0bcb5u,0x391c0cb3u,0x4ed8aa4au,0x5b9cca4fu,0x682e6ff3u,
    0x748f82eeu,0x78a5636fu,0x84c87814u,0x8cc70208u,0x90befffau,0xa4506cebu,0xbef9a3f7u,0xc67178f2u
};

static void lw_c_sha256_block(uint32_t state[8], const uint8_t blk[64]) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) {
        w[i] = ((uint32_t)blk[i*4] << 24) | ((uint32_t)blk[i*4+1] << 16) |
               ((uint32_t)blk[i*4+2] << 8) | (uint32_t)blk[i*4+3];
    }
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = lw_rotr32_c(w[i-15], 7) ^ lw_rotr32_c(w[i-15], 18) ^ (w[i-15] >> 3);
        uint32_t s1 = lw_rotr32_c(w[i-2], 17) ^ lw_rotr32_c(w[i-2], 19) ^ (w[i-2] >> 10);
        w[i] = w[i-16] + s0 + w[i-7] + s1;
    }
    uint32_t a=state[0], b=state[1], c=state[2], d=state[3];
    uint32_t e=state[4], f=state[5], g=state[6], h=state[7];
    for (int i = 0; i < 64; i++) {
        uint32_t S1 = lw_rotr32_c(e, 6) ^ lw_rotr32_c(e, 11) ^ lw_rotr32_c(e, 25);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = h + S1 + ch + k_c_sha256[i] + w[i];
        uint32_t S0 = lw_rotr32_c(a, 2) ^ lw_rotr32_c(a, 13) ^ lw_rotr32_c(a, 22);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + maj;
        h=g; g=f; f=e; e=d+t1; d=c; c=b; b=a; a=t1+t2;
    }
    state[0]+=a; state[1]+=b; state[2]+=c; state[3]+=d;
    state[4]+=e; state[5]+=f; state[6]+=g; state[7]+=h;
    lw_secure_zero(w, sizeof(w));
}

void lw_sha256_init(lw_sha256_ctx *ctx) {
    ctx->state[0]=0x6a09e667u; ctx->state[1]=0xbb67ae85u;
    ctx->state[2]=0x3c6ef372u; ctx->state[3]=0xa54ff53au;
    ctx->state[4]=0x510e527fu; ctx->state[5]=0x9b05688cu;
    ctx->state[6]=0x1f83d9abu; ctx->state[7]=0x5be0cd19u;
    ctx->total = 0;
    ctx->used = 0;
}

void lw_sha256_update(lw_sha256_ctx *ctx, const uint8_t *data, size_t len) {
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
            lw_c_sha256_block(ctx->state, ctx->buf);
            ctx->used = 0;
        }
    }
    while (pos + 64 <= len) {
        lw_c_sha256_block(ctx->state, data + pos);
        pos += 64;
    }
    if (pos < len) {
        ctx->used = len - pos;
        memcpy(ctx->buf, data + pos, ctx->used);
    }
}

void lw_sha256_final(lw_sha256_ctx *ctx, uint8_t out[32]) {
    uint64_t bits = ctx->total * 8u;
    ctx->buf[ctx->used++] = 0x80u;
    if (ctx->used > 56) {
        memset(ctx->buf + ctx->used, 0, 64 - ctx->used);
        lw_c_sha256_block(ctx->state, ctx->buf);
        ctx->used = 0;
    }
    memset(ctx->buf + ctx->used, 0, 56 - ctx->used);
    for (int i = 0; i < 8; i++) {
        ctx->buf[63 - i] = (uint8_t)((bits >> (i * 8)) & 0xFFu);
    }
    lw_c_sha256_block(ctx->state, ctx->buf);
    for (int i = 0; i < 8; i++) {
        out[i*4]   = (uint8_t)(ctx->state[i] >> 24);
        out[i*4+1] = (uint8_t)(ctx->state[i] >> 16);
        out[i*4+2] = (uint8_t)(ctx->state[i] >> 8);
        out[i*4+3] = (uint8_t)(ctx->state[i]);
    }
    lw_secure_zero(ctx, sizeof(*ctx));
}

void lw_sha256_raw(lw_csl_u8 data, gs_rref out) {
    if (data.len < 0 || (data.len > 0 && !data.data)) return;
    lw_sha256_ctx ctx;
    lw_sha256_init(&ctx);
    if (data.len > 0) lw_sha256_update(&ctx, data.data, (size_t)data.len);
    uint8_t digest[32];
    lw_sha256_final(&ctx, digest);
    gs_bld_append(out, digest, 32);
    lw_secure_zero(digest, sizeof(digest));
}

/* Bedrock 8-byte SHA-256 trailer MAC: SHA256(LE64(counter) || plain || key)[:8] */
bool lw_bedrock_mac(uint64_t counter, lw_csl_u8 plain, lw_csl_u8 key, gs_rref out) {
    if (key.len != 32 || !key.data || plain.len < 0 || (plain.len > 0 && !plain.data)) return false;
    uint8_t ctr[8];
    for (int i = 0; i < 8; i++) ctr[i] = (uint8_t)((counter >> (i * 8)) & 0xFFu);
    lw_sha256_ctx ctx;
    lw_sha256_init(&ctx);
    lw_sha256_update(&ctx, ctr, 8);
    if (plain.len > 0) lw_sha256_update(&ctx, plain.data, (size_t)plain.len);
    lw_sha256_update(&ctx, key.data, 32);
    uint8_t digest[32];
    lw_sha256_final(&ctx, digest);
    gs_bld_append(out, digest, 8);
    lw_secure_zero(digest, sizeof(digest));
    lw_secure_zero(ctr, sizeof(ctr));
    lw_secure_zero(&ctx, sizeof(ctx));
    return true;
}

/* ==================== FIPS 180-4 SHA-384 ==================== */

static const uint64_t k_sha512[80] = {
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

static void lw_sha384_block(uint64_t state[8], const uint8_t blk[128]) {
    uint64_t w[80];
    for (int i = 0; i < 16; i++) {
        w[i] = ((uint64_t)blk[i*8] << 56) | ((uint64_t)blk[i*8+1] << 48) |
               ((uint64_t)blk[i*8+2] << 40) | ((uint64_t)blk[i*8+3] << 32) |
               ((uint64_t)blk[i*8+4] << 24) | ((uint64_t)blk[i*8+5] << 16) |
               ((uint64_t)blk[i*8+6] << 8)  | (uint64_t)blk[i*8+7];
    }
    for (int i = 16; i < 80; i++) {
        uint64_t s0 = lw_rotr64(w[i-15], 1) ^ lw_rotr64(w[i-15], 8) ^ (w[i-15] >> 7);
        uint64_t s1 = lw_rotr64(w[i-2], 19) ^ lw_rotr64(w[i-2], 61) ^ (w[i-2] >> 6);
        w[i] = w[i-16] + s0 + w[i-7] + s1;
    }
    uint64_t a=state[0], b=state[1], c=state[2], d=state[3];
    uint64_t e=state[4], f=state[5], g=state[6], h=state[7];
    for (int i = 0; i < 80; i++) {
        uint64_t S1 = lw_rotr64(e, 14) ^ lw_rotr64(e, 18) ^ lw_rotr64(e, 41);
        uint64_t ch = (e & f) ^ ((~e) & g);
        uint64_t t1 = h + S1 + ch + k_sha512[i] + w[i];
        uint64_t S0 = lw_rotr64(a, 28) ^ lw_rotr64(a, 34) ^ lw_rotr64(a, 39);
        uint64_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint64_t t2 = S0 + maj;
        h=g; g=f; f=e; e=d+t1; d=c; c=b; b=a; a=t1+t2;
    }
    state[0]+=a; state[1]+=b; state[2]+=c; state[3]+=d;
    state[4]+=e; state[5]+=f; state[6]+=g; state[7]+=h;
    lw_secure_zero(w, sizeof(w));
}

void lw_sha384_bytes(const uint8_t *data, int64_t len, uint8_t out[48]) {
    if (len < 0 || (len > 0 && !data)) {
        lw_secure_zero(out, 48);
        return;
    }
    uint64_t state[8] = {
        0xcbbb9d5dc1059ed8ULL, 0x629a292a367cd507ULL,
        0x9159015a3070dd17ULL, 0x152fecd8f70e5939ULL,
        0x67332667ffc00b31ULL, 0x8eb44a8768581511ULL,
        0xdb0c2e0d64f98fa7ULL, 0x47b5481dbefa4fa4ULL
    };
    int64_t pos = 0;
    while (pos + 128 <= len) {
        lw_sha384_block(state, data + pos);
        pos += 128;
    }
    uint8_t tail[256];
    memset(tail, 0, sizeof(tail));
    int64_t rem = len - pos;
    if (rem > 0) memcpy(tail, data + pos, (size_t)rem);
    tail[rem] = 0x80u;
    int64_t total = (rem < 112) ? 128 : 256;
    uint64_t bits_lo = (uint64_t)len * 8u;
    uint64_t bits_hi = (uint64_t)len >> 61;
    for (int i = 0; i < 8; i++) {
        tail[total - 1 - i] = (uint8_t)((bits_lo >> (i * 8)) & 0xFFu);
        tail[total - 9 - i] = (uint8_t)((bits_hi >> (i * 8)) & 0xFFu);
    }
    lw_sha384_block(state, tail);
    if (total == 256) lw_sha384_block(state, tail + 128);
    for (int i = 0; i < 6; i++) {
        for (int j = 0; j < 8; j++) {
            out[i * 8 + j] = (uint8_t)((state[i] >> (56 - j * 8)) & 0xFFu);
        }
    }
    lw_secure_zero(tail, sizeof(tail));
    lw_secure_zero(state, sizeof(state));
}

void lw_sha384_raw(lw_csl_u8 data, gs_rref out) {
    if (data.len < 0 || (data.len > 0 && !data.data)) return;
    uint8_t digest[48];
    lw_sha384_bytes(data.data, data.len, digest);
    gs_bld_append(out, digest, 48);
    lw_secure_zero(digest, sizeof(digest));
}

/* ==================== FIPS-197 AES-128 & AES-256 ==================== */

static inline uint8_t lw_xtime(uint8_t x) {
    uint8_t mask = (uint8_t)(0u - ((x >> 7) & 1u));
    return (uint8_t)((x << 1) ^ (mask & 0x1bu));
}

/* Constant-time GF(2^8) multiply mod (x^8 + x^4 + x^3 + x + 1). */
static inline uint8_t lw_gf_mul(uint8_t a, uint8_t b) {
    uint8_t p = 0;
    for (int i = 0; i < 8; i++) {
        uint8_t mask = (uint8_t)(0u - ((b >> i) & 1u));
        p ^= (uint8_t)(a & mask);
        a = lw_xtime(a);
    }
    return p;
}

/* Constant-time FIPS-197 AES S-box via GF(2^8) inversion (x^254) + affine map (no secret table lookup). */
static inline uint8_t lw_aes_sbox_ct(uint8_t x) {
    uint8_t x2   = lw_gf_mul(x, x);
    uint8_t x3   = lw_gf_mul(x2, x);
    uint8_t x6   = lw_gf_mul(x3, x3);
    uint8_t x12  = lw_gf_mul(x6, x6);
    uint8_t x15  = lw_gf_mul(x12, x3);
    uint8_t x30  = lw_gf_mul(x15, x15);
    uint8_t x60  = lw_gf_mul(x30, x30);
    uint8_t x120 = lw_gf_mul(x60, x60);
    uint8_t x126 = lw_gf_mul(x120, x6);
    uint8_t x252 = lw_gf_mul(x126, x126);
    uint8_t inv  = lw_gf_mul(x252, x2);
    uint8_t s = inv;
    s ^= (uint8_t)((inv << 1) | (inv >> 7));
    s ^= (uint8_t)((inv << 2) | (inv >> 6));
    s ^= (uint8_t)((inv << 3) | (inv >> 5));
    s ^= (uint8_t)((inv << 4) | (inv >> 4));
    return (uint8_t)(s ^ 0x63u);
}

static void lw_aes_encrypt_rounds(const uint8_t *rk, int nr, const uint8_t in[16], uint8_t out[16]) {
    uint8_t s[16];
    uint8_t t[16];
    for (int i = 0; i < 16; i++) s[i] = in[i] ^ rk[i];
    for (int r = 1; r <= nr; r++) {
        for (int i = 0; i < 16; i++) t[i] = lw_aes_sbox_ct(s[i]);
        s[0]=t[0];  s[4]=t[4];  s[8]=t[8];   s[12]=t[12];
        s[1]=t[5];  s[5]=t[9];  s[9]=t[13];  s[13]=t[1];
        s[2]=t[10]; s[6]=t[14]; s[10]=t[2];  s[14]=t[6];
        s[3]=t[15]; s[7]=t[3];  s[11]=t[7];  s[15]=t[11];
        if (r < nr) {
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
    lw_secure_zero(t, sizeof(t));
    lw_secure_zero(s, sizeof(s));
}

void lw_aes128_expand(const uint8_t key[16], uint8_t rk[176]) {
    static const uint8_t rcon[10] = { 0x01,0x02,0x04,0x08,0x10,0x20,0x40,0x80,0x1b,0x36 };
    memcpy(rk, key, 16);
    uint8_t t[4];
    for (int i = 4; i < 44; i++) {
        memcpy(t, rk + (i - 1) * 4, 4);
        if ((i & 3) == 0) {
            uint8_t tmp = t[0];
            t[0] = lw_aes_sbox_ct(t[1]) ^ rcon[i / 4 - 1];
            t[1] = lw_aes_sbox_ct(t[2]);
            t[2] = lw_aes_sbox_ct(t[3]);
            t[3] = lw_aes_sbox_ct(tmp);
        }
        for (int j = 0; j < 4; j++) rk[i * 4 + j] = rk[(i - 4) * 4 + j] ^ t[j];
    }
    lw_secure_zero(t, sizeof(t));
}

void lw_aes128_encrypt_block(const uint8_t rk[176], const uint8_t in[16], uint8_t out[16]) {
    lw_aes_encrypt_rounds(rk, 10, in, out);
}

static void lw_aes256_expand(const uint8_t key[32], uint8_t rk[240]) {
    static const uint8_t rcon[8] = { 0x01,0x02,0x04,0x08,0x10,0x20,0x40,0x80 };
    memcpy(rk, key, 32);
    uint8_t t[4];
    for (int i = 8; i < 60; i++) {
        memcpy(t, rk + (i - 1) * 4, 4);
        if ((i & 7) == 0) {
            uint8_t tmp = t[0];
            t[0] = lw_aes_sbox_ct(t[1]) ^ rcon[i / 8 - 1];
            t[1] = lw_aes_sbox_ct(t[2]);
            t[2] = lw_aes_sbox_ct(t[3]);
            t[3] = lw_aes_sbox_ct(tmp);
        } else if ((i & 7) == 4) {
            for (int j = 0; j < 4; j++) t[j] = lw_aes_sbox_ct(t[j]);
        }
        for (int j = 0; j < 4; j++) rk[i * 4 + j] = rk[(i - 8) * 4 + j] ^ t[j];
    }
    lw_secure_zero(t, sizeof(t));
}

bool lw_aes128_cfb8_crypt(lw_csl_u8 key, lw_csl_u8 iv, lw_csl_u8 data, bool encrypt, gs_rref out) {
    if (key.len != 16 || !key.data || iv.len != 16 || !iv.data ||
        data.len < 0 || (data.len > 0 && !data.data)) return false;
    uint8_t rk[176];
    lw_aes128_expand(key.data, rk);
    uint8_t reg[16], ks[16];
    memcpy(reg, iv.data, 16);
    for (int64_t i = 0; i < data.len; i++) {
        lw_aes_encrypt_rounds(rk, 10, reg, ks);
        uint8_t inb = data.data[i];
        uint8_t outb = inb ^ ks[0];
        gs_bld_append(out, &outb, 1);
        memmove(reg, reg + 1, 15);
        reg[15] = encrypt ? outb : inb;
    }
    lw_secure_zero(ks, sizeof(ks));
    lw_secure_zero(reg, sizeof(reg));
    lw_secure_zero(rk, sizeof(rk));
    return true;
}

static void lw_ctr128_add(uint8_t ctr[16], uint64_t add) {
    uint64_t carry = add;
    for (int i = 15; i >= 0 && carry > 0; i--) {
        uint64_t sum = (uint64_t)ctr[i] + (carry & 0xFFu);
        ctr[i] = (uint8_t)(sum & 0xFFu);
        carry = (carry >> 8) + (sum >> 8);
    }
}

/* AES-256-CTR starting at arbitrary stream byte offset (matches Go cipher.NewCTR). */
bool lw_aes256_ctr_xor_at(lw_csl_u8 key, lw_csl_u8 iv, uint64_t byte_offset, lw_csl_u8 data, gs_rref out) {
    if (key.len != 32 || !key.data || iv.len != 16 || !iv.data ||
        data.len < 0 || (data.len > 0 && !data.data)) return false;
    if (data.len == 0) return true;
    uint8_t rk[240];
    lw_aes256_expand(key.data, rk);
    uint8_t ctr[16], ks[16], tmp[256];
    memcpy(ctr, iv.data, 16);
    lw_ctr128_add(ctr, byte_offset / 16u);
    size_t blk_off = (size_t)(byte_offset % 16u);
    lw_aes_encrypt_rounds(rk, 14, ctr, ks);

    int64_t pos = 0;
    while (pos < data.len) {
        size_t chunk = 0;
        while (pos < data.len && chunk < sizeof(tmp)) {
            if (blk_off == 16) {
                lw_ctr128_add(ctr, 1u);
                lw_aes_encrypt_rounds(rk, 14, ctr, ks);
                blk_off = 0;
            }
            tmp[chunk++] = data.data[pos++] ^ ks[blk_off++];
        }
        gs_bld_append(out, tmp, chunk);
    }
    lw_secure_zero(tmp, sizeof(tmp));
    lw_secure_zero(ks, sizeof(ks));
    lw_secure_zero(ctr, sizeof(ctr));
    lw_secure_zero(rk, sizeof(rk));
    return true;
}

bool lw_aes256_ctr_xor(lw_csl_u8 key, lw_csl_u8 iv, lw_csl_u8 data, gs_rref out) {
    return lw_aes256_ctr_xor_at(key, iv, 0, data, out);
}

/* ==================== RFC 4648 Base64 & Base64URL ==================== */

static int lw_b64_val(uint8_t c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '-' || c == '+') return 62;
    if (c == '_' || c == '/') return 63;
    return -1;
}

bool lw_base64url_decode(lw_csl_u8 src, gs_rref out) {
    if (src.len < 0 || (src.len > 0 && !src.data)) return false;
    if (src.len == 0) return true;

    int64_t pad = 0;
    while (pad < src.len && src.data[src.len - 1 - pad] == '=') {
        pad++;
    }
    if (pad > 2) return false;
    if (pad > 0 && (src.len % 4) != 0) return false;

    int64_t data_len = src.len - pad;
    int64_t rem = data_len % 4;
    if (rem == 1) return false;

    bool seen_std = false;
    bool seen_url = false;
    for (int64_t i = 0; i < data_len; i++) {
        uint8_t c = src.data[i];
        int v = lw_b64_val(c);
        if (v < 0) return false;
        if (c == '+' || c == '/') seen_std = true;
        else if (c == '-' || c == '_') seen_url = true;
    }
    if (seen_std && seen_url) return false;

    /* RFC 4648 section 3.5: canonical encoding requires unused trailing bits to be zero. */
    if (rem == 2) {
        int last = lw_b64_val(src.data[data_len - 1]);
        if ((last & 0x0F) != 0) return false;
    } else if (rem == 3) {
        int last = lw_b64_val(src.data[data_len - 1]);
        if ((last & 0x03) != 0) return false;
    }

    uint8_t buf[256];
    size_t bpos = 0;
    uint32_t acc = 0;
    int bits = 0;
    for (int64_t i = 0; i < data_len; i++) {
        int v = lw_b64_val(src.data[i]);
        acc = (acc << 6) | (uint32_t)v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            buf[bpos++] = (uint8_t)((acc >> bits) & 0xFFu);
            if (bpos == sizeof(buf)) {
                gs_bld_append(out, buf, bpos);
                bpos = 0;
            }
        }
    }
    if (bpos > 0) gs_bld_append(out, buf, bpos);
    lw_secure_zero(buf, sizeof(buf));
    return true;
}

static void lw_b64_encode_impl(const uint8_t *src, int64_t len, const char *alpha, bool pad, gs_rref out) {
    if (len < 0 || (len > 0 && !src)) return;
    char buf[256];
    size_t bpos = 0;
    int64_t i = 0;
    while (i + 3 <= len) {
        uint32_t v = ((uint32_t)src[i] << 16) | ((uint32_t)src[i+1] << 8) | (uint32_t)src[i+2];
        buf[bpos++] = alpha[(v >> 18) & 63u];
        buf[bpos++] = alpha[(v >> 12) & 63u];
        buf[bpos++] = alpha[(v >> 6) & 63u];
        buf[bpos++] = alpha[v & 63u];
        i += 3;
        if (bpos >= sizeof(buf) - 4) {
            gs_bld_append(out, buf, bpos);
            bpos = 0;
        }
    }
    int64_t rem = len - i;
    if (rem == 1) {
        uint32_t v = (uint32_t)src[i] << 16;
        buf[bpos++] = alpha[(v >> 18) & 63u];
        buf[bpos++] = alpha[(v >> 12) & 63u];
        if (pad) { buf[bpos++] = '='; buf[bpos++] = '='; }
    } else if (rem == 2) {
        uint32_t v = ((uint32_t)src[i] << 16) | ((uint32_t)src[i+1] << 8);
        buf[bpos++] = alpha[(v >> 18) & 63u];
        buf[bpos++] = alpha[(v >> 12) & 63u];
        buf[bpos++] = alpha[(v >> 6) & 63u];
        if (pad) { buf[bpos++] = '='; }
    }
    if (bpos > 0) gs_bld_append(out, buf, bpos);
    lw_secure_zero(buf, sizeof(buf));
}

void lw_base64url_encode(lw_csl_u8 src, gs_rref out) {
    static const char alpha[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    lw_b64_encode_impl(src.data, src.len, alpha, false, out);
}

void lw_base64_std_encode(lw_csl_u8 src, bool pad, gs_rref out) {
    static const char alpha[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    lw_b64_encode_impl(src.data, src.len, alpha, pad, out);
}
