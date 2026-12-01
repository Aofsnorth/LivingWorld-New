/*
 * LivingWorld Native Online-Mode Crypto Shim (lw_crypto.c)
 *
 * Self-contained portable C99 implementations (zero external dependencies):
 *   - RFC 1321 MD5 (Minecraft v3 offline UUID & Bedrock pocket-auth-1-xuid UUID)
 *   - Minecraft Signed-Hex SHA-1 (Mojang sessionserver serverId hash)
 *   - FIPS 180-4 SHA-256 raw & SHA-384 raw (Bedrock key derivation, MAC, ES384)
 *   - FIPS-197 AES-128-CFB8 (Java online-mode TCP encryption)
 *   - FIPS-197 AES-256-CTR + Bedrock 8-byte SHA-256 trailer MAC
 *   - RFC 4648 Base64 & Base64URL encode/decode
 *   - NIST P-384 (secp384r1) ECDH, ECDSA ES384 sign/verify, X.509 SPKI DER
 *   - RSA-1024 keygen, X.509 SPKI DER, PKCS#1 v1.5 encrypt/decrypt (Java online-mode)
 */

#include "goose.h"
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <stdio.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <fcntl.h>
#include <unistd.h>
#endif

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_csl_u8;

/* ==================== OS CSPRNG ==================== */

static bool lw_csprng_fill(uint8_t *buf, size_t len) {
    if (len == 0) return true;
#ifdef _WIN32
    typedef BOOLEAN (WINAPI *pfn_RtlGenRandom)(PVOID, ULONG);
    static pfn_RtlGenRandom fnRtl = NULL;
    static int inited = 0;
    if (!inited) {
        inited = 1;
        HMODULE adv = LoadLibraryA("advapi32.dll");
        if (adv) fnRtl = (pfn_RtlGenRandom)GetProcAddress(adv, "SystemFunction036");
    }
    if (fnRtl && fnRtl(buf, (ULONG)len)) return true;

    typedef LONG (WINAPI *pfn_BCryptGenRandom)(PVOID, PUCHAR, ULONG, ULONG);
    static pfn_BCryptGenRandom fnBcr = NULL;
    static int bcr_inited = 0;
    if (!bcr_inited) {
        bcr_inited = 1;
        HMODULE bcr = LoadLibraryA("bcrypt.dll");
        if (bcr) fnBcr = (pfn_BCryptGenRandom)GetProcAddress(bcr, "BCryptGenRandom");
    }
    if (fnBcr && fnBcr(NULL, buf, (ULONG)len, 2u /* BCRYPT_USE_SYSTEM_PREFERRED_RNG */) == 0) {
        return true;
    }
    return false;
#else
    int fd = open("/dev/urandom", O_RDONLY);
    if (fd < 0) return false;
    size_t got = 0;
    while (got < len) {
        ssize_t n = read(fd, buf + got, len - got);
        if (n <= 0) { close(fd); return false; }
        got += (size_t)n;
    }
    close(fd);
    return true;
#endif
}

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
}

static void lw_sha1_digest(lw_csl_u8 data, uint8_t digest[20]) {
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
}

void lw_sha1_hex(lw_csl_u8 data, gs_rref out) {
    static const char hex[] = "0123456789abcdef";
    uint8_t digest[20];
    char buf[40];
    lw_sha1_digest(data, digest);
    for (int i = 0; i < 20; i++) {
        buf[i*2] = hex[digest[i] >> 4];
        buf[i*2+1] = hex[digest[i] & 0xFu];
    }
    gs_bld_append(out, buf, sizeof(buf));
}

void lw_mc_sha1_hex(lw_csl_u8 data, gs_rref out) {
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

typedef struct {
    uint32_t state[8];
    uint8_t buf[64];
    uint64_t total;
    size_t used;
} lw_sha256_ctx;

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
}

static void lw_sha256_init(lw_sha256_ctx *ctx) {
    ctx->state[0]=0x6a09e667u; ctx->state[1]=0xbb67ae85u;
    ctx->state[2]=0x3c6ef372u; ctx->state[3]=0xa54ff53au;
    ctx->state[4]=0x510e527fu; ctx->state[5]=0x9b05688cu;
    ctx->state[6]=0x1f83d9abu; ctx->state[7]=0x5be0cd19u;
    ctx->total = 0;
    ctx->used = 0;
}

static void lw_sha256_update(lw_sha256_ctx *ctx, const uint8_t *data, size_t len) {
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

static void lw_sha256_final(lw_sha256_ctx *ctx, uint8_t out[32]) {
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
}

void lw_sha256_raw(lw_csl_u8 data, gs_rref out) {
    lw_sha256_ctx ctx;
    lw_sha256_init(&ctx);
    if (data.len > 0) lw_sha256_update(&ctx, data.data, (size_t)data.len);
    uint8_t digest[32];
    lw_sha256_final(&ctx, digest);
    gs_bld_append(out, digest, 32);
}

/* Bedrock 8-byte SHA-256 trailer MAC: SHA256(LE64(counter) || plain || key)[:8] */
bool lw_bedrock_mac(uint64_t counter, lw_csl_u8 plain, lw_csl_u8 key, gs_rref out) {
    if (key.len != 32 || plain.len < 0) return false;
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
}

static void lw_sha384_bytes(const uint8_t *data, int64_t len, uint8_t out[48]) {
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
}

void lw_sha384_raw(lw_csl_u8 data, gs_rref out) {
    uint8_t digest[48];
    lw_sha384_bytes(data.data, data.len, digest);
    gs_bld_append(out, digest, 48);
}

/* ==================== FIPS-197 AES-128 & AES-256 ==================== */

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

static void lw_aes_encrypt_rounds(const uint8_t *rk, int nr, const uint8_t in[16], uint8_t out[16]) {
    uint8_t s[16];
    for (int i = 0; i < 16; i++) s[i] = in[i] ^ rk[i];
    for (int r = 1; r <= nr; r++) {
        uint8_t t[16];
        for (int i = 0; i < 16; i++) t[i] = k_aes_sbox[s[i]];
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
}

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

static void lw_aes256_expand(const uint8_t key[32], uint8_t rk[240]) {
    static const uint8_t rcon[8] = { 0x01,0x02,0x04,0x08,0x10,0x20,0x40,0x80 };
    memcpy(rk, key, 32);
    for (int i = 8; i < 60; i++) {
        uint8_t t[4];
        memcpy(t, rk + (i - 1) * 4, 4);
        if ((i & 7) == 0) {
            uint8_t tmp = t[0];
            t[0] = k_aes_sbox[t[1]] ^ rcon[i / 8 - 1];
            t[1] = k_aes_sbox[t[2]];
            t[2] = k_aes_sbox[t[3]];
            t[3] = k_aes_sbox[tmp];
        } else if ((i & 7) == 4) {
            for (int j = 0; j < 4; j++) t[j] = k_aes_sbox[t[j]];
        }
        for (int j = 0; j < 4; j++) rk[i * 4 + j] = rk[(i - 8) * 4 + j] ^ t[j];
    }
}

bool lw_aes128_cfb8_crypt(lw_csl_u8 key, lw_csl_u8 iv, lw_csl_u8 data, bool encrypt, gs_rref out) {
    if (key.len != 16 || iv.len != 16) return false;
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
    if (key.len != 32 || iv.len != 16 || data.len < 0) return false;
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

static void lw_b64_encode_impl(const uint8_t *src, int64_t len, const char *alpha, bool pad, gs_rref out) {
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
}

void lw_base64url_encode(lw_csl_u8 src, gs_rref out) {
    static const char alpha[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    lw_b64_encode_impl(src.data, src.len, alpha, false, out);
}

void lw_base64_std_encode(lw_csl_u8 src, bool pad, gs_rref out) {
    static const char alpha[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    lw_b64_encode_impl(src.data, src.len, alpha, pad, out);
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

static bool bn_is_zero(const uint32_t *a, int n) {
    uint32_t acc = 0;
    for (int i = 0; i < n; i++) acc |= a[i];
    return acc == 0;
}

static int bn_cmp(const uint32_t *a, const uint32_t *b, int n) {
    for (int i = n - 1; i >= 0; i--) {
        if (a[i] < b[i]) return -1;
        if (a[i] > b[i]) return 1;
    }
    return 0;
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
    uint32_t c = bn_add(r, a, b, n);
    if (c || bn_cmp(r, m, n) >= 0) {
        bn_sub(r, r, m, n);
    }
}

static void bn_mod_sub(uint32_t *r, const uint32_t *a, const uint32_t *b, const uint32_t *m, int n) {
    if (bn_sub(r, a, b, n)) {
        bn_add(r, r, m, n);
    }
}

/* Compute -m[0]^(-1) mod 2^32 for odd modulus m. */
static uint32_t bn_mont_inv32(uint32_t m0) {
    uint32_t x = 1;
    for (int i = 0; i < 5; i++) {
        x = x * (2u - m0 * x);
    }
    return 0u - x;
}

/* Compute R^2 mod m where R = 2^(32*n). */
static void bn_mont_r2(uint32_t *r2, const uint32_t *m, int n) {
    bn_zero(r2, n);
    r2[0] = 1;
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
    if (t[n] || bn_cmp(t, m, n) >= 0) {
        bn_sub(r, t, m, n);
    } else {
        bn_copy(r, t, n);
    }
}

/* r = base^exp mod m (odd m). base, exp, m, r all n limbs. */
static void bn_mod_exp(uint32_t *r, const uint32_t *base, const uint32_t *exp, int exp_limbs,
                       const uint32_t *m, int n) {
    uint32_t m_inv = bn_mont_inv32(m[0]);
    uint32_t r2[BN_MAX_LIMBS], one[BN_MAX_LIMBS];
    uint32_t acc[BN_MAX_LIMBS], bmont[BN_MAX_LIMBS], b_red[BN_MAX_LIMBS];
    bn_mont_r2(r2, m, n);
    bn_zero(one, n);
    one[0] = 1;

    /* Reduce base modulo m if base >= m (single subtraction suffices for base < 2m; loop for general). */
    bn_copy(b_red, base, n);
    while (bn_cmp(b_red, m, n) >= 0) bn_sub(b_red, b_red, m, n);

    bn_mont_mul(acc, one, r2, m, m_inv, n);
    bn_mont_mul(bmont, b_red, r2, m, m_inv, n);

    int top_limb = exp_limbs - 1;
    while (top_limb > 0 && exp[top_limb] == 0) top_limb--;
    int top_bit = 31;
    while (top_bit > 0 && ((exp[top_limb] >> top_bit) & 1u) == 0) top_bit--;

    for (int i = top_limb; i >= 0; i--) {
        int start_b = (i == top_limb) ? top_bit : 31;
        for (int b = start_b; b >= 0; b--) {
            bn_mont_mul(acc, acc, acc, m, m_inv, n);
            if ((exp[i] >> b) & 1u) {
                bn_mont_mul(acc, acc, bmont, m, m_inv, n);
            }
        }
    }
    bn_mont_mul(r, acc, one, m, m_inv, n);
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

static int g_p384_mont_ready = 0;
static uint32_t g_p384_pinv = 0;
static uint32_t g_p384_pr2[12];
static uint32_t g_p384_pone[12]; /* 1 in Montgomery form mod p */
static uint32_t g_p384_ninv = 0;
static uint32_t g_p384_nr2[12];

static void p384_init_mont(void) {
    if (g_p384_mont_ready) return;
    g_p384_pinv = bn_mont_inv32(k_p384_p[0]);
    bn_mont_r2(g_p384_pr2, k_p384_p, P384_LIMBS);
    uint32_t one[12];
    bn_zero(one, P384_LIMBS);
    one[0] = 1;
    bn_mont_mul(g_p384_pone, one, g_p384_pr2, k_p384_p, g_p384_pinv, P384_LIMBS);
    g_p384_ninv = bn_mont_inv32(k_p384_n[0]);
    bn_mont_r2(g_p384_nr2, k_p384_n, P384_LIMBS);
    g_p384_mont_ready = 1;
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
}

typedef struct {
    uint32_t x[12];
    uint32_t y[12];
    uint32_t z[12];
    bool inf;
} p384_jac;

/* Jacobian point doubling for a = -3 (EFD dbl-2001-b, in Montgomery domain). */
static void p384_jac_dbl(p384_jac *r, const p384_jac *p) {
    if (p->inf || bn_is_zero(p->y, 12)) { r->inf = true; return; }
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

    bn_copy(r->x, x3, 12);
    bn_copy(r->y, y3, 12);
    bn_copy(r->z, z3, 12);
    r->inf = false;
}

/* Jacobian point addition (EFD add-2007-bl, in Montgomery domain). */
static void p384_jac_add(p384_jac *r, const p384_jac *p, const p384_jac *q) {
    if (p->inf) { *r = *q; return; }
    if (q->inf) { *r = *p; return; }
    uint32_t z1z1[12], z2z2[12], u1[12], u2[12], s1[12], s2[12];
    uint32_t h[12], i[12], j[12], rr[12], v[12], t1[12], t2[12];
    uint32_t x3[12], y3[12], z3[12];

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
    if (bn_is_zero(h, 12)) {
        if (bn_is_zero(t1, 12)) {
            p384_jac_dbl(r, p);
        } else {
            r->inf = true;
        }
        return;
    }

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
    fe_mul(t1, s1, j);
    fe_add(t1, t1, t1);
    fe_sub(y3, y3, t1);               /* Y3 = r*(V - X3) - 2*S1*J */

    fe_add(z3, p->z, q->z);
    fe_sqr(z3, z3);
    fe_sub(z3, z3, z1z1);
    fe_sub(z3, z3, z2z2);
    fe_mul(z3, z3, h);                /* Z3 = ((Z1 + Z2)^2 - Z1Z1 - Z2Z2)*H */

    bn_copy(r->x, x3, 12);
    bn_copy(r->y, y3, 12);
    bn_copy(r->z, z3, 12);
    r->inf = false;
}

static bool p384_jac_to_affine(uint32_t out_x[12], uint32_t out_y[12], const p384_jac *p) {
    if (p->inf || bn_is_zero(p->z, 12)) return false;
    uint32_t zinv[12], zinv2[12], zinv3[12], xm[12], ym[12];
    fe_inv_mont(zinv, p->z);
    fe_sqr(zinv2, zinv);
    fe_mul(zinv3, zinv2, zinv);
    fe_mul(xm, p->x, zinv2);
    fe_mul(ym, p->y, zinv3);
    fe_from_mont(out_x, xm);
    fe_from_mont(out_y, ym);
    return true;
}

static bool p384_on_curve(const uint32_t x[12], const uint32_t y[12]) {
    if (bn_cmp(x, k_p384_p, 12) >= 0 || bn_cmp(y, k_p384_p, 12) >= 0) return false;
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
    return bn_cmp(lhs, rhs, 12) == 0;
}

static bool p384_scalar_mul(uint32_t out_x[12], uint32_t out_y[12],
                            const uint32_t k[12], const uint32_t px[12], const uint32_t py[12]) {
    p384_init_mont();
    p384_jac base, acc;
    fe_to_mont(base.x, px);
    fe_to_mont(base.y, py);
    bn_copy(base.z, g_p384_pone, 12);
    base.inf = false;
    acc.inf = true;

    for (int i = 11; i >= 0; i--) {
        for (int b = 31; b >= 0; b--) {
            p384_jac_dbl(&acc, &acc);
            if ((k[i] >> b) & 1u) {
                p384_jac_add(&acc, &acc, &base);
            }
        }
    }
    return p384_jac_to_affine(out_x, out_y, &acc);
}

static bool p384_random_scalar(uint32_t k[12]) {
    uint8_t raw[48];
    for (int tries = 0; tries < 64; tries++) {
        if (!lw_csprng_fill(raw, 48)) return false;
        bn_from_be(k, 12, raw, 48);
        if (!bn_is_zero(k, 12) && bn_cmp(k, k_p384_n, 12) < 0) return true;
    }
    return false;
}

/* Generates NIST P-384 keypair: appends 48-byte private scalar to priv_out and 96-byte (X||Y) to pub_out. */
bool lw_p384_keygen(gs_rref priv_out, gs_rref pub_out) {
    uint32_t d[12], qx[12], qy[12];
    if (!p384_random_scalar(d)) return false;
    if (!p384_scalar_mul(qx, qy, d, k_p384_gx, k_p384_gy)) return false;
    uint8_t d_be[48], pub_be[96];
    bn_to_be(d_be, 48, d, 12);
    bn_to_be(pub_be, 48, qx, 12);
    bn_to_be(pub_be + 48, 48, qy, 12);
    gs_bld_append(priv_out, d_be, 48);
    gs_bld_append(pub_out, pub_be, 96);
    return true;
}

/* Exact 24-byte X.509 SubjectPublicKeyInfo prefix for uncompressed NIST P-384 (secp384r1) point. */
static const uint8_t k_p384_spki_prefix[24] = {
    0x30, 0x76, 0x30, 0x10, 0x06, 0x07, 0x2a, 0x86,
    0x48, 0xce, 0x3d, 0x02, 0x01, 0x06, 0x05, 0x2b,
    0x81, 0x04, 0x00, 0x22, 0x03, 0x62, 0x00, 0x04
};

bool lw_p384_pub_to_spki(lw_csl_u8 pub96, gs_rref der_out) {
    if (pub96.len != 96) return false;
    uint8_t der[120];
    memcpy(der, k_p384_spki_prefix, 24);
    memcpy(der + 24, pub96.data, 96);
    gs_bld_append(der_out, der, 120);
    return true;
}

bool lw_p384_spki_to_pub(lw_csl_u8 der120, gs_rref pub_out) {
    if (der120.len != 120) return false;
    if (memcmp(der120.data, k_p384_spki_prefix, 24) != 0) return false;
    uint32_t qx[12], qy[12];
    bn_from_be(qx, 12, der120.data + 24, 48);
    bn_from_be(qy, 12, der120.data + 72, 48);
    if (!p384_on_curve(qx, qy)) return false;
    gs_bld_append(pub_out, der120.data + 24, 96);
    return true;
}

/* Computes 48-byte ECDH shared secret (X coordinate of priv * peer_pub). peer_pub may be 96B raw (X||Y) or 120B SPKI DER. */
bool lw_p384_shared_secret(lw_csl_u8 priv48, lw_csl_u8 peer_pub, gs_rref secret_out) {
    if (priv48.len != 48) return false;
    const uint8_t *xy = NULL;
    if (peer_pub.len == 96) {
        xy = peer_pub.data;
    } else if (peer_pub.len == 120 && memcmp(peer_pub.data, k_p384_spki_prefix, 24) == 0) {
        xy = peer_pub.data + 24;
    } else if (peer_pub.len == 97 && peer_pub.data[0] == 0x04) {
        xy = peer_pub.data + 1;
    } else {
        return false;
    }

    uint32_t d[12], qx[12], qy[12], sx[12], sy[12];
    bn_from_be(d, 12, priv48.data, 48);
    if (bn_is_zero(d, 12) || bn_cmp(d, k_p384_n, 12) >= 0) return false;
    bn_from_be(qx, 12, xy, 48);
    bn_from_be(qy, 12, xy + 48, 48);
    if (!p384_on_curve(qx, qy)) return false;
    if (!p384_scalar_mul(sx, sy, d, qx, qy)) return false;

    uint8_t sec[48];
    bn_to_be(sec, 48, sx, 12);
    gs_bld_append(secret_out, sec, 48);
    return true;
}

static void sc_mul(uint32_t r[12], const uint32_t a[12], const uint32_t b[12]) {
    uint32_t am[12], bm[12], rm[12], one[12];
    bn_zero(one, 12);
    one[0] = 1;
    bn_mont_mul(am, a, g_p384_nr2, k_p384_n, g_p384_ninv, 12);
    bn_mont_mul(bm, b, g_p384_nr2, k_p384_n, g_p384_ninv, 12);
    bn_mont_mul(rm, am, bm, k_p384_n, g_p384_ninv, 12);
    bn_mont_mul(r, rm, one, k_p384_n, g_p384_ninv, 12);
}

static void sc_inv(uint32_t r[12], const uint32_t a[12]) {
    bn_mod_exp(r, a, k_p384_n_minus2, 12, k_p384_n, 12);
}

/* Signs message using ECDSA P-384 + SHA-384, appending 96-byte JWS ES384 (R || S) raw signature. */
bool lw_p384_sign_es384(lw_csl_u8 priv48, lw_csl_u8 msg, gs_rref sig_out) {
    if (priv48.len != 48 || msg.len < 0) return false;
    p384_init_mont();
    uint32_t d[12];
    bn_from_be(d, 12, priv48.data, 48);
    if (bn_is_zero(d, 12) || bn_cmp(d, k_p384_n, 12) >= 0) return false;

    uint8_t hash[48];
    lw_sha384_bytes(msg.data, msg.len, hash);
    uint32_t z[12];
    bn_from_be(z, 12, hash, 48);
    while (bn_cmp(z, k_p384_n, 12) >= 0) bn_sub(z, z, k_p384_n, 12);

    for (int attempt = 0; attempt < 16; attempt++) {
        uint32_t k[12], rx[12], ry[12], r[12], s[12], kinv[12], rd[12], sum[12];
        if (!p384_random_scalar(k)) return false;
        if (!p384_scalar_mul(rx, ry, k, k_p384_gx, k_p384_gy)) continue;
        bn_copy(r, rx, 12);
        while (bn_cmp(r, k_p384_n, 12) >= 0) bn_sub(r, r, k_p384_n, 12);
        if (bn_is_zero(r, 12)) continue;

        sc_mul(rd, r, d);
        bn_mod_add(sum, z, rd, k_p384_n, 12);
        sc_inv(kinv, k);
        sc_mul(s, kinv, sum);
        if (bn_is_zero(s, 12)) continue;

        uint8_t sig[96];
        bn_to_be(sig, 48, r, 12);
        bn_to_be(sig + 48, 48, s, 12);
        gs_bld_append(sig_out, sig, 96);
        return true;
    }
    return false;
}

/* Verifies 96-byte raw JWS ES384 (R || S) signature against 96B raw pubkey or 120B SPKI DER. */
bool lw_p384_verify_es384(lw_csl_u8 pub, lw_csl_u8 msg, lw_csl_u8 sig96) {
    if (sig96.len != 96 || msg.len < 0) return false;
    const uint8_t *xy = NULL;
    if (pub.len == 96) xy = pub.data;
    else if (pub.len == 120 && memcmp(pub.data, k_p384_spki_prefix, 24) == 0) xy = pub.data + 24;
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
    while (bn_cmp(z, k_p384_n, 12) >= 0) bn_sub(z, z, k_p384_n, 12);

    sc_inv(w, s);
    sc_mul(u1, z, w);
    sc_mul(u2, r, w);

    uint32_t p1x[12], p1y[12], p2x[12], p2y[12];
    bool ok1 = p384_scalar_mul(p1x, p1y, u1, k_p384_gx, k_p384_gy);
    bool ok2 = p384_scalar_mul(p2x, p2y, u2, qx, qy);
    p384_jac j1, j2, jsum;
    j1.inf = !ok1;
    if (ok1) { fe_to_mont(j1.x, p1x); fe_to_mont(j1.y, p1y); bn_copy(j1.z, g_p384_pone, 12); }
    j2.inf = !ok2;
    if (ok2) { fe_to_mont(j2.x, p2x); fe_to_mont(j2.y, p2y); bn_copy(j2.z, g_p384_pone, 12); }
    p384_jac_add(&jsum, &j1, &j2);

    uint32_t rx[12], ry[12];
    if (!p384_jac_to_affine(rx, ry, &jsum)) return false;
    while (bn_cmp(rx, k_p384_n, 12) >= 0) bn_sub(rx, rx, k_p384_n, 12);
    return bn_cmp(rx, r, 12) == 0;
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
    for (int i = 0; i < n && carry > 0; i++) {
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

/* Reduce a[2*n] modulo m[n] -> r[n] using shift-and-subtract (only used for CRT setup/decrypt). */
static void bn_mod_2n(uint32_t *r, const uint32_t *a, const uint32_t *m, int n) {
    bn_zero(r, n);
    for (int i = 2 * n - 1; i >= 0; i--) {
        for (int b = 31; b >= 0; b--) {
            /* r = (r << 1) | bit */
            uint32_t top = (r[n - 1] >> 31) & 1u;
            for (int k = n - 1; k > 0; k--) {
                r[k] = (r[k] << 1) | (r[k - 1] >> 31);
            }
            r[0] = (r[0] << 1) | ((a[i] >> b) & 1u);
            if (top || bn_cmp(r, m, n) >= 0) {
                bn_sub(r, r, m, n);
            }
        }
    }
}

/* Compute e^(-1) mod phi for e = 65537 using extended binary GCD (phi is even, e is odd). */
static bool bn_inv_e65537(uint32_t *d_out, const uint32_t *phi, int n) {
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
    return rem == 0;
}

static bool bn_is_probable_prime(const uint32_t *cand, int n) {
    static const uint32_t bases[8] = { 2, 3, 5, 7, 11, 13, 17, 19 };
    uint32_t one[BN_MAX_LIMBS], n_minus1[BN_MAX_LIMBS], d[BN_MAX_LIMBS];
    bn_zero(one, n); one[0] = 1;
    bn_sub(n_minus1, cand, one, n);
    bn_copy(d, n_minus1, n);
    int s = 0;
    while ((d[0] & 1u) == 0) {
        bn_shr1(d, n);
        s++;
    }

    uint32_t m_inv = bn_mont_inv32(cand[0]);
    uint32_t r2[BN_MAX_LIMBS], one_m[BN_MAX_LIMBS], nm1_m[BN_MAX_LIMBS];
    bn_mont_r2(r2, cand, n);
    bn_mont_mul(one_m, one, r2, cand, m_inv, n);
    bn_mont_mul(nm1_m, n_minus1, r2, cand, m_inv, n);

    int top_limb = n - 1;
    while (top_limb > 0 && d[top_limb] == 0) top_limb--;
    int top_bit = 31;
    while (top_bit > 0 && ((d[top_limb] >> top_bit) & 1u) == 0) top_bit--;

    for (int bi = 0; bi < 8; bi++) {
        uint32_t a[BN_MAX_LIMBS], am[BN_MAX_LIMBS], x[BN_MAX_LIMBS];
        bn_zero(a, n);
        a[0] = bases[bi];
        bn_mont_mul(am, a, r2, cand, m_inv, n);
        bn_copy(x, one_m, n);
        for (int i = top_limb; i >= 0; i--) {
            int sb = (i == top_limb) ? top_bit : 31;
            for (int b = sb; b >= 0; b--) {
                bn_mont_mul(x, x, x, cand, m_inv, n);
                if ((d[i] >> b) & 1u) {
                    bn_mont_mul(x, x, am, cand, m_inv, n);
                }
            }
        }
        if (bn_cmp(x, one_m, n) == 0 || bn_cmp(x, nm1_m, n) == 0) continue;
        bool composite = true;
        for (int r = 1; r < s; r++) {
            bn_mont_mul(x, x, x, cand, m_inv, n);
            if (bn_cmp(x, nm1_m, n) == 0) { composite = false; break; }
        }
        if (composite) return false;
    }
    return true;
}

static bool rsa_gen_prime512(uint32_t p[RSA_HALF_LIMBS]) {
    uint8_t raw[64];
    for (int outer = 0; outer < 64; outer++) {
        if (!lw_csprng_fill(raw, 64)) return false;
        raw[0] |= 0xC0u;  /* Ensure top two bits set so p*q is strictly 1024 bits */
        raw[63] |= 0x01u; /* Odd */
        bn_from_be(p, RSA_HALF_LIMBS, raw, 64);

        uint16_t rems[128];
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
                        return true;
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
    return false;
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
    uint32_t p[RSA_HALF_LIMBS], q[RSA_HALF_LIMBS], n[RSA_FULL_LIMBS];
    uint32_t pm1[RSA_HALF_LIMBS], qm1[RSA_HALF_LIMBS];
    uint32_t dp[RSA_HALF_LIMBS], dq[RSA_HALF_LIMBS], qinv[RSA_HALF_LIMBS];
    uint32_t one[RSA_HALF_LIMBS], two[RSA_HALF_LIMBS], pm2[RSA_HALF_LIMBS];
    bn_zero(one, RSA_HALF_LIMBS); one[0] = 1;
    bn_zero(two, RSA_HALF_LIMBS); two[0] = 2;

    for (int tries = 0; tries < 8; tries++) {
        if (!rsa_gen_prime512(p)) return false;
        if (!rsa_gen_prime512(q)) return false;
        if (bn_cmp(p, q, RSA_HALF_LIMBS) == 0) continue;
        if (bn_cmp(p, q, RSA_HALF_LIMBS) < 0) {
            uint32_t tmp[RSA_HALF_LIMBS];
            bn_copy(tmp, p, RSA_HALF_LIMBS);
            bn_copy(p, q, RSA_HALF_LIMBS);
            bn_copy(q, tmp, RSA_HALF_LIMBS);
        }
        bn_mul_full(n, p, q, RSA_HALF_LIMBS);
        if ((n[RSA_FULL_LIMBS - 1] & 0x80000000u) == 0) continue;

        bn_sub(pm1, p, one, RSA_HALF_LIMBS);
        bn_sub(qm1, q, one, RSA_HALF_LIMBS);
        if (!bn_inv_e65537(dp, pm1, RSA_HALF_LIMBS)) continue;
        if (!bn_inv_e65537(dq, qm1, RSA_HALF_LIMBS)) continue;

        /* qinv = q^(-1) mod p = q^(p - 2) mod p (Fermat's Little Theorem since p is prime!) */
        bn_sub(pm2, p, two, RSA_HALF_LIMBS);
        bn_mod_exp(qinv, q, pm2, RSA_HALF_LIMBS, p, RSA_HALF_LIMBS);

        uint8_t priv[448];
        bn_to_be(priv + 0,   128, n,    RSA_FULL_LIMBS);
        bn_to_be(priv + 128, 64,  p,    RSA_HALF_LIMBS);
        bn_to_be(priv + 192, 64,  q,    RSA_HALF_LIMBS);
        bn_to_be(priv + 256, 64,  dp,   RSA_HALF_LIMBS);
        bn_to_be(priv + 320, 64,  dq,   RSA_HALF_LIMBS);
        bn_to_be(priv + 384, 64,  qinv, RSA_HALF_LIMBS);

        uint8_t der[162];
        memcpy(der, k_rsa1024_spki_hdr, 29);
        memcpy(der + 29, priv, 128);
        memcpy(der + 157, k_rsa1024_spki_trl, 5);

        gs_bld_append(priv_out, priv, 448);
        gs_bld_append(pub_der_out, der, 162);
        return true;
    }
    return false;
}

/* Encrypts plain (<= 117 bytes) using RSA-1024 PKCS#1 v1.5 and 162B SPKI DER (or 128B raw N). */
bool lw_rsa1024_pkcs1_encrypt(lw_csl_u8 pub, lw_csl_u8 plain, gs_rref cipher_out) {
    if (plain.len < 0 || plain.len > 117) return false;
    const uint8_t *n_bytes = NULL;
    if (pub.len == 162 && memcmp(pub.data, k_rsa1024_spki_hdr, 29) == 0 &&
        memcmp(pub.data + 157, k_rsa1024_spki_trl, 5) == 0) {
        n_bytes = pub.data + 29;
    } else if (pub.len == 128) {
        n_bytes = pub.data;
    } else {
        return false;
    }

    uint8_t em[128];
    em[0] = 0x00;
    em[1] = 0x02;
    size_t ps_len = (size_t)(128 - 3 - plain.len);
    for (size_t i = 0; i < ps_len; i++) {
        uint8_t b = 0;
        while (b == 0) {
            if (!lw_csprng_fill(&b, 1)) return false;
        }
        em[2 + i] = b;
    }
    em[2 + ps_len] = 0x00;
    if (plain.len > 0) memcpy(em + 3 + ps_len, plain.data, (size_t)plain.len);

    uint32_t m[RSA_FULL_LIMBS], n[RSA_FULL_LIMBS], c[RSA_FULL_LIMBS], e_val[1];
    bn_from_be(m, RSA_FULL_LIMBS, em, 128);
    bn_from_be(n, RSA_FULL_LIMBS, n_bytes, 128);
    if ((n[0] & 1u) == 0 || (n[RSA_FULL_LIMBS - 1] & 0x80000000u) == 0) return false;
    if (bn_cmp(m, n, RSA_FULL_LIMBS) >= 0) return false;
    e_val[0] = 65537u;
    bn_mod_exp(c, m, e_val, 1, n, RSA_FULL_LIMBS);

    uint8_t out_c[128];
    bn_to_be(out_c, 128, c, RSA_FULL_LIMBS);
    gs_bld_append(cipher_out, out_c, 128);
    return true;
}

/* Decrypts 128-byte RSA-1024 PKCS#1 v1.5 ciphertext using 448B CRT private key blob. */
bool lw_rsa1024_pkcs1_decrypt(lw_csl_u8 priv448, lw_csl_u8 cipher128, gs_rref plain_out) {
    if (priv448.len != 448 || cipher128.len != 128 || !priv448.data || !cipher128.data) return false;
    uint32_t n[RSA_FULL_LIMBS], c[RSA_FULL_LIMBS];
    uint32_t p[RSA_HALF_LIMBS], q[RSA_HALF_LIMBS];
    uint32_t dp[RSA_HALF_LIMBS], dq[RSA_HALF_LIMBS], qinv[RSA_HALF_LIMBS];

    bn_from_be(n,    RSA_FULL_LIMBS, priv448.data + 0,   128);
    bn_from_be(p,    RSA_HALF_LIMBS, priv448.data + 128, 64);
    bn_from_be(q,    RSA_HALF_LIMBS, priv448.data + 192, 64);
    bn_from_be(dp,   RSA_HALF_LIMBS, priv448.data + 256, 64);
    bn_from_be(dq,   RSA_HALF_LIMBS, priv448.data + 320, 64);
    bn_from_be(qinv, RSA_HALF_LIMBS, priv448.data + 384, 64);
    bn_from_be(c,    RSA_FULL_LIMBS, cipher128.data,     128);

    if ((n[0] & 1u) == 0 || (p[0] & 1u) == 0 || (q[0] & 1u) == 0) return false;
    if (bn_is_zero(p, RSA_HALF_LIMBS) || bn_is_zero(q, RSA_HALF_LIMBS)) return false;
    if (bn_cmp(c, n, RSA_FULL_LIMBS) >= 0) return false;

    /* CRT: cp = c mod p, cq = c mod q; m1 = cp^dp mod p, m2 = cq^dq mod q */
    uint32_t cp[RSA_HALF_LIMBS], cq[RSA_HALF_LIMBS];
    uint32_t m1[RSA_HALF_LIMBS], m2[RSA_HALF_LIMBS];
    bn_mod_2n(cp, c, p, RSA_HALF_LIMBS);
    bn_mod_2n(cq, c, q, RSA_HALF_LIMBS);
    bn_mod_exp(m1, cp, dp, RSA_HALF_LIMBS, p, RSA_HALF_LIMBS);
    bn_mod_exp(m2, cq, dq, RSA_HALF_LIMBS, q, RSA_HALF_LIMBS);

    /* h = qinv * (m1 - m2 mod p) mod p */
    uint32_t m2_mod_p[RSA_HALF_LIMBS], diff[RSA_HALF_LIMBS];
    bn_copy(m2_mod_p, m2, RSA_HALF_LIMBS);
    while (bn_cmp(m2_mod_p, p, RSA_HALF_LIMBS) >= 0) bn_sub(m2_mod_p, m2_mod_p, p, RSA_HALF_LIMBS);
    bn_mod_sub(diff, m1, m2_mod_p, p, RSA_HALF_LIMBS);

    uint32_t prod_hq[RSA_FULL_LIMBS], h[RSA_HALF_LIMBS];
    bn_mul_full(prod_hq, qinv, diff, RSA_HALF_LIMBS);
    bn_mod_2n(h, prod_hq, p, RSA_HALF_LIMBS);

    /* m = m2 + h * q */
    uint32_t hq[RSA_FULL_LIMBS], m2_full[RSA_FULL_LIMBS], m[RSA_FULL_LIMBS];
    bn_mul_full(hq, h, q, RSA_HALF_LIMBS);
    bn_zero(m2_full, RSA_FULL_LIMBS);
    bn_copy(m2_full, m2, RSA_HALF_LIMBS);
    bn_add(m, hq, m2_full, RSA_FULL_LIMBS);

    uint8_t em[128];
    bn_to_be(em, 128, m, RSA_FULL_LIMBS);
    if (em[0] != 0x00u || em[1] != 0x02u) return false;
    int sep = -1;
    for (int i = 2; i < 128; i++) {
        if (em[i] == 0x00u) { sep = i; break; }
    }
    if (sep < 10) return false; /* Require >= 8 non-zero padding bytes */
    int plen = 128 - (sep + 1);
    if (plen > 0) gs_bld_append(plain_out, em + sep + 1, (size_t)plen);
    return true;
}
