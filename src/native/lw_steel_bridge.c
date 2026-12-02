/* Dynamic SteelMC native worldgen loader & SWG1 chunk decoder for LivingWorld.
 * Mirrors D:\LivingWorld\internal\dimension\overworld\native.go & generator.go.
 * Zero heap allocations on the SWG1 decode path; gracefully degrades when DLL/SO is absent.
 */
#include "goose.h"
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
typedef HMODULE lw_lib_handle;
static lw_lib_handle lw_lib_open(const char *path) { return LoadLibraryA(path); }
static void *lw_lib_sym(lw_lib_handle h, const char *name) { return (void *)GetProcAddress(h, name); }
static void lw_lib_close(lw_lib_handle h) { if (h) FreeLibrary(h); }

static volatile LONG g_steel_lock = 0;
static void lw_steel_lock_acquire(void) {
    while (InterlockedCompareExchange(&g_steel_lock, 1, 0) != 0) {
        Sleep(0);
    }
}
static void lw_steel_lock_release(void) {
    InterlockedExchange(&g_steel_lock, 0);
}
#else
#include <dlfcn.h>
#include <pthread.h>
#include <unistd.h>
typedef void *lw_lib_handle;
static lw_lib_handle lw_lib_open(const char *path) { return dlopen(path, RTLD_NOW | RTLD_LOCAL); }
static void *lw_lib_sym(lw_lib_handle h, const char *name) { return dlsym(h, name); }
static void lw_lib_close(lw_lib_handle h) { if (h) dlclose(h); }

static pthread_mutex_t g_steel_lock = PTHREAD_MUTEX_INITIALIZER;
static void lw_steel_lock_acquire(void) { pthread_mutex_lock(&g_steel_lock); }
static void lw_steel_lock_release(void) { pthread_mutex_unlock(&g_steel_lock); }
#endif

/* From native/lw_block_table_26_3.c */
extern uint16_t lw_block_resolve_swg1_state(
    const char *state, size_t state_len,
    const char *def, size_t def_len,
    uint8_t flags
);
extern uint8_t lw_biome_id_by_name_raw(const char *s, size_t n);

/* Exact ABI matching D:\LivingWorld\native\steel.h */
typedef struct SteelContext SteelContext;

typedef struct {
    uint8_t *data;
    size_t len;
    uint8_t failed;
} SteelBuffer;

typedef SteelContext *(*lw_steel_ctx_new_fn)(
    int64_t seed, uint32_t workers, uint32_t cache_chunks,
    uint8_t deterministic, SteelBuffer *error
);
typedef SteelBuffer (*lw_steel_gen_chunk_fn)(const SteelContext *ctx, int32_t cx, int32_t cz);
typedef void (*lw_steel_ctx_free_fn)(SteelContext *ctx);
typedef void (*lw_steel_buf_free_fn)(SteelBuffer buf);

/* Goose mutable slice ABI */
typedef struct {
    uint16_t *data;
    int64_t len;
} lw_sb_sl_u16;

typedef struct {
    uint8_t *data;
    int64_t len;
} lw_sb_sl_u8;

static lw_lib_handle g_steel_lib = NULL;
static bool g_steel_probed = false;
static bool g_steel_loaded = false;
static lw_steel_ctx_new_fn g_fn_ctx_new = NULL;
static lw_steel_gen_chunk_fn g_fn_gen_chunk = NULL;
static lw_steel_ctx_free_fn g_fn_ctx_free = NULL;
static lw_steel_buf_free_fn g_fn_buf_free = NULL;

static SteelContext *g_steel_ctx = NULL;
static int64_t g_steel_seed = 0;
static bool g_steel_det = false;

static bool lw_steel_try_load_path(const char *path) {
    if (!path || path[0] == '\0') return false;
    lw_lib_handle h = lw_lib_open(path);
    if (!h) return false;
    lw_steel_ctx_new_fn f_new = (lw_steel_ctx_new_fn)lw_lib_sym(h, "steel_context_new");
    lw_steel_gen_chunk_fn f_gen = (lw_steel_gen_chunk_fn)lw_lib_sym(h, "steel_generate_chunk");
    lw_steel_ctx_free_fn f_cfree = (lw_steel_ctx_free_fn)lw_lib_sym(h, "steel_context_free");
    lw_steel_buf_free_fn f_bfree = (lw_steel_buf_free_fn)lw_lib_sym(h, "steel_buffer_free");
    if (!f_new || !f_gen || !f_cfree || !f_bfree) {
        lw_lib_close(h);
        return false;
    }
    g_steel_lib = h;
    g_fn_ctx_new = f_new;
    g_fn_gen_chunk = f_gen;
    g_fn_ctx_free = f_cfree;
    g_fn_buf_free = f_bfree;
    g_steel_loaded = true;
    return true;
}

static bool lw_steel_ensure_loaded_locked(void) {
    if (g_steel_probed) return g_steel_loaded;
    g_steel_probed = true;

    const char *env1 = getenv("LW_STEEL_BRIDGE_PATH");
    if (lw_steel_try_load_path(env1)) return true;
    const char *env2 = getenv("LIVINGWORLD_STEEL_BRIDGE_PATH");
    if (lw_steel_try_load_path(env2)) return true;

#ifdef _WIN32
    static const char *const k_candidates[] = {
        "./steel_bridge.dll",
        "./src/native/steel_bridge.dll",
        "./native/steel_bridge.dll",
        "./native/target/release/steel_bridge.dll",
        "../LivingWorld/native/target/release/steel_bridge.dll",
        "D:\\LivingWorld\\native\\target\\release\\steel_bridge.dll",
        "steel_bridge.dll",
    };
#elif defined(__APPLE__)
    static const char *const k_candidates[] = {
        "./libsteel_bridge.dylib",
        "./src/native/libsteel_bridge.dylib",
        "./native/libsteel_bridge.dylib",
        "./native/target/release/libsteel_bridge.dylib",
        "../LivingWorld/native/target/release/libsteel_bridge.dylib",
        "libsteel_bridge.dylib",
    };
#else
    static const char *const k_candidates[] = {
        "./libsteel_bridge.so",
        "./src/native/libsteel_bridge.so",
        "./native/libsteel_bridge.so",
        "./native/target/release/libsteel_bridge.so",
        "../LivingWorld/native/target/release/libsteel_bridge.so",
        "libsteel_bridge.so",
    };
#endif

    size_t count = sizeof(k_candidates) / sizeof(k_candidates[0]);
    for (size_t i = 0; i < count; i++) {
        if (lw_steel_try_load_path(k_candidates[i])) return true;
    }
    return false;
}

static void lw_steel_shutdown_locked(void) {
    if (g_steel_ctx && g_fn_ctx_free) {
        g_fn_ctx_free(g_steel_ctx);
        g_steel_ctx = NULL;
    }
}

bool lw_steel_available(void) {
    lw_steel_lock_acquire();
    bool avail = lw_steel_ensure_loaded_locked();
    lw_steel_lock_release();
    return avail;
}

void lw_steel_shutdown(void) {
    lw_steel_lock_acquire();
    lw_steel_shutdown_locked();
    lw_steel_lock_release();
}

static uint32_t lw_steel_default_workers(void) {
    uint32_t cores = 2u;
#ifdef _WIN32
    SYSTEM_INFO si;
    GetSystemInfo(&si);
    if (si.dwNumberOfProcessors > 0u) {
        cores = (uint32_t)si.dwNumberOfProcessors;
    }
#else
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    if (n > 0) {
        cores = (uint32_t)n;
    }
#endif
    if (cores < 2u) cores = 2u;
    if (cores > 8u) cores = 8u;
    return cores;
}

static uint32_t lw_steel_normalize_workers(uint32_t workers) {
    if (workers == 0u) {
        return lw_steel_default_workers();
    }
    if (workers > 8u) {
        return 8u;
    }
    return workers;
}

static uint32_t lw_steel_normalize_cache(uint32_t cache_chunks) {
    if (cache_chunks == 0u) {
        return 256u;
    }
    if (cache_chunks < 64u) {
        return 64u;
    }
    return cache_chunks;
}

bool lw_steel_init(int64_t seed, uint32_t workers, uint32_t cache_chunks, bool deterministic) {
    lw_steel_lock_acquire();
    if (!lw_steel_ensure_loaded_locked()) {
        lw_steel_lock_release();
        return false;
    }
    if (g_steel_ctx && g_steel_seed == seed && g_steel_det == deterministic) {
        lw_steel_lock_release();
        return true;
    }
    lw_steel_shutdown_locked();
    workers = lw_steel_normalize_workers(workers);
    cache_chunks = lw_steel_normalize_cache(cache_chunks);
    SteelBuffer err_buf;
    err_buf.data = NULL;
    err_buf.len = 0;
    err_buf.failed = 0;
    SteelContext *ctx = g_fn_ctx_new(seed, workers, cache_chunks, deterministic ? 1u : 0u, &err_buf);
    if (err_buf.data != NULL && g_fn_buf_free) {
        g_fn_buf_free(err_buf);
    }
    if (!ctx) {
        lw_steel_lock_release();
        return false;
    }
    g_steel_ctx = ctx;
    g_steel_seed = seed;
    g_steel_det = deterministic;
    lw_steel_lock_release();
    return true;
}

/* Thread-safe opaque per-worker context handle API (ICR-BS06-01). */
uint64_t lw_steel_ctx_create(int64_t seed, uint32_t workers, uint32_t cache_chunks, bool deterministic) {
    lw_steel_lock_acquire();
    bool loaded = lw_steel_ensure_loaded_locked();
    lw_steel_ctx_new_fn f_new = g_fn_ctx_new;
    lw_steel_buf_free_fn f_bfree = g_fn_buf_free;
    lw_steel_lock_release();
    if (!loaded || !f_new) return 0u;

    workers = lw_steel_normalize_workers(workers);
    cache_chunks = lw_steel_normalize_cache(cache_chunks);
    SteelBuffer err_buf;
    err_buf.data = NULL;
    err_buf.len = 0;
    err_buf.failed = 0;
    SteelContext *ctx = f_new(seed, workers, cache_chunks, deterministic ? 1u : 0u, &err_buf);
    if (err_buf.data != NULL && f_bfree) {
        f_bfree(err_buf);
    }
    return (uint64_t)(uintptr_t)ctx;
}

void lw_steel_ctx_destroy(uint64_t handle) {
    if (handle == 0u) return;
    lw_steel_lock_acquire();
    lw_steel_ctx_free_fn f_cfree = g_fn_ctx_free;
    lw_steel_lock_release();
    if (f_cfree) {
        f_cfree((SteelContext *)(uintptr_t)handle);
    }
}

static bool swg1_u16le(const uint8_t *buf, size_t len, size_t *pos, uint16_t *out) {
    if (len - *pos < 2u) return false;
    *out = (uint16_t)buf[*pos] | ((uint16_t)buf[*pos + 1] << 8);
    *pos += 2u;
    return true;
}

static bool swg1_u8(const uint8_t *buf, size_t len, size_t *pos, uint8_t *out) {
    if (len - *pos < 1u) return false;
    *out = buf[*pos];
    *pos += 1u;
    return true;
}

static bool swg1_str(const uint8_t *buf, size_t len, size_t *pos, const char **ptr, size_t *slen) {
    uint16_t n = 0;
    if (!swg1_u16le(buf, len, pos, &n)) return false;
    if (len - *pos < (size_t)n) return false;
    *ptr = (const char *)(buf + *pos);
    *slen = (size_t)n;
    *pos += (size_t)n;
    return true;
}

/* Decodes an SWG1 payload directly into flat out_blocks[98304] and 3D out_biomes[1536]. */
static bool lw_steel_decode_swg1(
    const uint8_t *data, size_t len,
    uint16_t *out_blocks, uint8_t *out_biomes
) {
    if (!data || len < 8u) return false;
    if (data[0] != 'S' || data[1] != 'W' || data[2] != 'G' || data[3] != '1') return false;

    size_t pos = 4u;
    uint16_t min_y_u = 0, sections = 0;
    if (!swg1_u16le(data, len, &pos, &min_y_u)) return false;
    if (!swg1_u16le(data, len, &pos, &sections)) return false;
    int16_t min_y = (int16_t)min_y_u;
    (void)min_y;
    if (sections == 0u || sections > 64u) return false;

    uint16_t bpal[4096];
    uint8_t biome_pal[64];

    for (uint16_t sec = 0u; sec < sections; sec++) {
        uint16_t pal_len = 0u;
        if (!swg1_u16le(data, len, &pos, &pal_len)) return false;
        if (pal_len == 0u || pal_len > 4096u) return false;

        bool in_range = (sec < 24u);
        for (uint16_t i = 0u; i < pal_len; i++) {
            const char *state_p = NULL, *def_p = NULL;
            size_t state_n = 0u, def_n = 0u;
            uint8_t flags = 0u;
            if (!swg1_str(data, len, &pos, &state_p, &state_n)) return false;
            if (!swg1_str(data, len, &pos, &def_p, &def_n)) return false;
            if (!swg1_u8(data, len, &pos, &flags)) return false;
            if (in_range) {
                bpal[i] = lw_block_resolve_swg1_state(state_p, state_n, def_p, def_n, flags);
            }
        }

        if (len - pos < 4096u * 2u) return false;
        if (in_range) {
            uint16_t *dst = out_blocks + ((size_t)sec * 4096u);
            if (pal_len == 1u) {
                uint16_t fill = bpal[0];
                if (fill == 0u) {
                    memset(dst, 0, 4096u * sizeof(uint16_t));
                } else {
                    for (size_t i = 0u; i < 4096u; i++) {
                        dst[i] = fill;
                    }
                }
            } else {
                const uint8_t *src = data + pos;
                for (size_t i = 0u; i < 4096u; i++) {
                    uint16_t idx = (uint16_t)src[0] | ((uint16_t)src[1] << 8);
                    src += 2u;
                    dst[i] = (idx < pal_len) ? bpal[idx] : 0u;
                }
            }
        }
        pos += 4096u * 2u;

        uint16_t bpal_len = 0u;
        if (!swg1_u16le(data, len, &pos, &bpal_len)) return false;
        if (bpal_len == 0u || bpal_len > 64u) return false;
        for (uint16_t i = 0u; i < bpal_len; i++) {
            const char *bname_p = NULL;
            size_t bname_n = 0u;
            if (!swg1_str(data, len, &pos, &bname_p, &bname_n)) return false;
            if (in_range) {
                biome_pal[i] = lw_biome_id_by_name_raw(bname_p, bname_n);
            }
        }

        if (len - pos < 64u * 2u) return false;
        if (in_range) {
            uint8_t *bdst = out_biomes + ((size_t)sec * 64u);
            if (bpal_len == 1u) {
                memset(bdst, biome_pal[0], 64u);
            } else {
                const uint8_t *bsrc = data + pos;
                for (size_t i = 0u; i < 64u; i++) {
                    uint16_t idx = (uint16_t)bsrc[0] | ((uint16_t)bsrc[1] << 8);
                    bsrc += 2u;
                    bdst[i] = (idx < bpal_len) ? biome_pal[idx] : 41u;
                }
            }
        }
        pos += 64u * 2u;
    }

    if (sections < 24u) {
        size_t rem = (size_t)(24u - sections);
        memset(out_blocks + ((size_t)sections * 4096u), 0, rem * 4096u * sizeof(uint16_t));
        memset(out_biomes + ((size_t)sections * 64u), 41, rem * 64u);
    }

    return true;
}

bool lw_steel_generate_chunk(int32_t cx, int32_t cz, lw_sb_sl_u16 out_blocks, lw_sb_sl_u8 out_biomes) {
    if (!out_blocks.data || out_blocks.len < 98304) return false;
    if (!out_biomes.data || out_biomes.len < 1536) return false;

    lw_steel_lock_acquire();
    if (!g_steel_ctx || !g_fn_gen_chunk || !g_fn_buf_free) {
        lw_steel_lock_release();
        return false;
    }
    SteelBuffer buf = g_fn_gen_chunk(g_steel_ctx, cx, cz);
    lw_steel_buf_free_fn f_bfree = g_fn_buf_free;
    lw_steel_lock_release();

    bool ok = false;
    if (!buf.failed && buf.data != NULL && buf.len >= 8) {
        ok = lw_steel_decode_swg1(buf.data, buf.len, out_blocks.data, out_biomes.data);
    }
    if (buf.data != NULL && f_bfree) {
        f_bfree(buf);
    }
    return ok;
}

bool lw_steel_ctx_generate_chunk(
    uint64_t handle,
    int32_t cx,
    int32_t cz,
    lw_sb_sl_u16 out_blocks,
    lw_sb_sl_u8 out_biomes
) {
    if (handle == 0u) return false;
    if (!out_blocks.data || out_blocks.len < 98304) return false;
    if (!out_biomes.data || out_biomes.len < 1536) return false;

    lw_steel_lock_acquire();
    lw_steel_gen_chunk_fn f_gen = g_fn_gen_chunk;
    lw_steel_buf_free_fn f_bfree = g_fn_buf_free;
    lw_steel_lock_release();
    if (!f_gen || !f_bfree) return false;

    const SteelContext *ctx = (const SteelContext *)(uintptr_t)handle;
    SteelBuffer buf = f_gen(ctx, cx, cz);
    bool ok = false;
    if (!buf.failed && buf.data != NULL && buf.len >= 8) {
        ok = lw_steel_decode_swg1(buf.data, buf.len, out_blocks.data, out_biomes.data);
    }
    if (buf.data != NULL) {
        f_bfree(buf);
    }
    return ok;
}
