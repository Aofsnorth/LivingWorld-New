/*
 * LivingWorld Native Cryptographic Constant-Time, Zeroization, Thread-Safe Init & CSPRNG Header
 *
 * Portable C99 (Windows MinGW/MSVC & POSIX GCC/Clang, zero external dependencies).
 * Shared by lw_crypto.c, lw_crypto_asym.c, lw_dtls_crypto.c, and lw_dtls_x509.c.
 */
#ifndef LW_CRYPTO_CT_H
#define LW_CRYPTO_CT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#else
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <unistd.h>
#if defined(__linux__)
#include <sys/random.h>
#endif
#endif

/* ==================== Secure Memory Zeroization ==================== */

static inline void lw_secure_zero(void *ptr, size_t len) {
    if (!ptr || len == 0) return;
#ifdef _WIN32
    SecureZeroMemory(ptr, len);
#else
    typedef void *(*lw_memset_fn)(void *, int, size_t);
    static volatile lw_memset_fn lw_volatile_memset = memset;
    lw_volatile_memset(ptr, 0, len);
#if defined(__GNUC__) || defined(__clang__)
    __asm__ __volatile__("" : : "r"(ptr) : "memory");
#endif
#endif
}

/* ==================== Constant-Time Helpers ==================== */

/* Returns 0xFFFFFFFFu if bit == 1, else 0x00000000u. */
static inline uint32_t lw_ct_mask_from_bit(uint32_t bit) {
    return 0u - (bit & 1u);
}

/* Returns 0xFFFFFFFFu if x == 0, else 0x00000000u. */
static inline uint32_t lw_ct_is_zero_u32(uint32_t x) {
    return 0u - (((x | (0u - x)) >> 31) ^ 1u);
}

/* Returns 0xFFFFFFFFu if x != 0, else 0x00000000u. */
static inline uint32_t lw_ct_is_nonzero_u32(uint32_t x) {
    return 0u - ((x | (0u - x)) >> 31);
}

/* Returns 0xFFFFFFFFu if a == b, else 0x00000000u. */
static inline uint32_t lw_ct_eq_u32(uint32_t a, uint32_t b) {
    return lw_ct_is_zero_u32(a ^ b);
}

/* Constant-time select: returns a when mask == 0xFFFFFFFFu, b when mask == 0. */
static inline uint32_t lw_ct_select_u32(uint32_t mask, uint32_t a, uint32_t b) {
    return (a & mask) | (b & ~mask);
}

static inline uint8_t lw_ct_select_u8(uint8_t mask, uint8_t a, uint8_t b) {
    return (uint8_t)((a & mask) | (b & (uint8_t)(~mask)));
}

/* Constant-time conditional copy: dst[i] = mask ? src[i] : dst[i]. */
static inline void lw_ct_cond_copy_u32(uint32_t mask, uint32_t *dst, const uint32_t *src, int n) {
    for (int i = 0; i < n; i++) {
        dst[i] = lw_ct_select_u32(mask, src[i], dst[i]);
    }
}

/* Constant-time conditional swap: swaps a[0..n-1] and b[0..n-1] iff mask == 0xFFFFFFFFu. */
static inline void lw_ct_cond_swap_u32(uint32_t mask, uint32_t *a, uint32_t *b, int n) {
    for (int i = 0; i < n; i++) {
        uint32_t d = (a[i] ^ b[i]) & mask;
        a[i] ^= d;
        b[i] ^= d;
    }
}

/* Constant-time byte-slice equality. */
static inline bool lw_ct_memeq(const uint8_t *a, const uint8_t *b, size_t n) {
    uint8_t diff = 0;
    for (size_t i = 0; i < n; i++) {
        diff |= (uint8_t)(a[i] ^ b[i]);
    }
    return diff == 0;
}

/* ==================== Thread-Safe One-Time Initialization ==================== */

#ifdef _WIN32
typedef INIT_ONCE lw_once_t;
#define LW_ONCE_INIT INIT_ONCE_STATIC_INIT

static BOOL CALLBACK lw_once_trampoline(PINIT_ONCE once, PVOID param, PVOID *ctx) {
    (void)once;
    (void)ctx;
    void (*fn)(void) = (void (*)(void))param;
    fn();
    return TRUE;
}

static inline void lw_call_once(lw_once_t *once, void (*fn)(void)) {
    InitOnceExecuteOnce(once, lw_once_trampoline, (PVOID)fn, NULL);
}
#else
typedef pthread_once_t lw_once_t;
#define LW_ONCE_INIT PTHREAD_ONCE_INIT

static inline void lw_call_once(lw_once_t *once, void (*fn)(void)) {
    pthread_once(once, fn);
}
#endif

/* ==================== Unified Fail-Closed OS CSPRNG ==================== */

#ifdef _WIN32
typedef LONG (WINAPI *lw_pfn_BCryptGenRandom)(PVOID, PUCHAR, ULONG, ULONG);
typedef BOOLEAN (WINAPI *lw_pfn_RtlGenRandom)(PVOID, ULONG);

static lw_once_t g_lw_csprng_once = LW_ONCE_INIT;
static lw_pfn_BCryptGenRandom g_lw_fn_bcrypt = NULL;
static lw_pfn_RtlGenRandom g_lw_fn_rtl = NULL;

static void lw_csprng_init_win32(void) {
    HMODULE bcr = LoadLibraryA("bcrypt.dll");
    if (bcr) {
        union {
            FARPROC raw;
            lw_pfn_BCryptGenRandom fn;
        } u;
        u.raw = GetProcAddress(bcr, "BCryptGenRandom");
        g_lw_fn_bcrypt = u.fn;
    }
    HMODULE adv = LoadLibraryA("advapi32.dll");
    if (adv) {
        union {
            FARPROC raw;
            lw_pfn_RtlGenRandom fn;
        } u;
        u.raw = GetProcAddress(adv, "SystemFunction036");
        g_lw_fn_rtl = u.fn;
    }
}
#endif

/*
 * Fills `buf[0..len-1]` with OS cryptographic randomness.
 * Never falls back to a non-cryptographic PRNG; returns false on entropy failure.
 */
static inline bool lw_os_csprng_fill(uint8_t *buf, size_t len) {
    if (len == 0) return true;
    if (!buf) return false;
#ifdef _WIN32
    lw_call_once(&g_lw_csprng_once, lw_csprng_init_win32);
    size_t off = 0;
    while (off < len) {
        size_t chunk = len - off;
        if (chunk > 0x7FFFFFFFu) chunk = 0x7FFFFFFFu;
        if (g_lw_fn_bcrypt &&
            g_lw_fn_bcrypt(NULL, buf + off, (ULONG)chunk, 2u /* BCRYPT_USE_SYSTEM_PREFERRED_RNG */) == 0) {
            off += chunk;
            continue;
        }
        if (g_lw_fn_rtl && g_lw_fn_rtl(buf + off, (ULONG)chunk)) {
            off += chunk;
            continue;
        }
        lw_secure_zero(buf, len);
        return false;
    }
    return true;
#else
    size_t got = 0;
#if defined(__linux__)
    while (got < len) {
        ssize_t n = getrandom(buf + got, len - got, 0);
        if (n > 0) {
            got += (size_t)n;
            continue;
        }
        if (n < 0 && errno == EINTR) continue;
        break;
    }
    if (got == len) return true;
#endif
    int fd = open("/dev/urandom", O_RDONLY);
    if (fd < 0) {
        lw_secure_zero(buf, len);
        return false;
    }
    while (got < len) {
        ssize_t n = read(fd, buf + got, len - got);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) {
            close(fd);
            lw_secure_zero(buf, len);
            return false;
        }
        got += (size_t)n;
    }
    close(fd);
    return true;
#endif
}

/* ==================== Shared Internal Primitives (implemented in lw_crypto.c) ==================== */

typedef struct {
    uint32_t state[8];
    uint8_t buf[64];
    uint64_t total;
    size_t used;
} lw_sha256_ctx;

void lw_sha256_init(lw_sha256_ctx *ctx);
void lw_sha256_update(lw_sha256_ctx *ctx, const uint8_t *data, size_t len);
void lw_sha256_final(lw_sha256_ctx *ctx, uint8_t out[32]);

void lw_aes128_expand(const uint8_t key[16], uint8_t rk[176]);
void lw_aes128_encrypt_block(const uint8_t rk[176], const uint8_t in[16], uint8_t out[16]);

#endif /* LW_CRYPTO_CT_H */
