/* Dynamic SteelMC native worldgen loader & SWG1 chunk decoder for LivingWorld.
 * Mirrors D:\LivingWorld\internal\dimension\overworld\native.go & generator.go.
 * Zero heap allocations on the SWG1 decode path; owns SteelContext on a dedicated
 * 8 MiB-stack worker thread for strict thread-affinity and bounded FFI timeouts;
 * gracefully degrades when DLL/SO is absent, malformed, or times out.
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
#ifndef LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR
#define LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR 0x00000100u
#endif
#ifndef LOAD_LIBRARY_SEARCH_SYSTEM32
#define LOAD_LIBRARY_SEARCH_SYSTEM32 0x00000800u
#endif
typedef HMODULE lw_lib_handle;
static lw_lib_handle lw_lib_open_safe(const char *abs_path) {
    HMODULE h = LoadLibraryExA(
        abs_path, NULL,
        LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32
    );
    if (!h && GetLastError() == ERROR_INVALID_PARAMETER) {
        h = LoadLibraryExA(abs_path, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
    }
    return h;
}
static void *lw_lib_sym(lw_lib_handle h, const char *name) { return (void *)GetProcAddress(h, name); }
static void lw_lib_close(lw_lib_handle h) { if (h) FreeLibrary(h); }
#else
#include <dlfcn.h>
#include <unistd.h>
#include <pthread.h>
#include <time.h>
#include <errno.h>
#include <limits.h>
typedef void *lw_lib_handle;
static lw_lib_handle lw_lib_open_safe(const char *abs_path) { return dlopen(abs_path, RTLD_NOW | RTLD_LOCAL); }
static void *lw_lib_sym(lw_lib_handle h, const char *name) { return dlsym(h, name); }
static void lw_lib_close(lw_lib_handle h) { if (h) dlclose(h); }
#endif

/* Bounds & circuit-breaker constants */
#define LW_STEEL_BLOCK_COUNT            98304u
#define LW_STEEL_BIOME_COUNT            1536u
#define LW_STEEL_MAX_SECTIONS           64u
#define LW_STEEL_TARGET_SECTIONS        24u
#define LW_STEEL_MAX_BLOCK_PALETTE      4096u
#define LW_STEEL_MAX_BIOME_PALETTE      64u
#define LW_STEEL_MAX_SWG1_BYTES         (32u * 1024u * 1024u)
#define LW_STEEL_MAX_STR_LEN            1024u
#define LW_STEEL_MAX_PATH_LEN           4096u
#define LW_STEEL_WORKER_STACK_BYTES     (8u * 1024u * 1024u)
#define LW_STEEL_DEFAULT_TIMEOUT_MS     30000u
#define LW_STEEL_MIN_TIMEOUT_MS         50u
#define LW_STEEL_MAX_TIMEOUT_MS         120000u
#define LW_STEEL_CIRCUIT_FAIL_THRESHOLD 3u
#define LW_STEEL_CIRCUIT_COOLDOWN_MS    30000u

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

typedef enum {
    LW_STEEL_OP_NONE = 0,
    LW_STEEL_OP_INIT = 1,
    LW_STEEL_OP_GEN = 2,
    LW_STEEL_OP_SHUTDOWN = 3
} lw_steel_op_t;

/* Bridge global state (guarded by lw_steel_lock/unlock) */
static lw_lib_handle g_steel_lib = NULL;
static bool g_steel_probed = false;
static bool g_steel_loaded = false;
static lw_steel_ctx_new_fn g_fn_ctx_new = NULL;
static lw_steel_gen_chunk_fn g_fn_gen_chunk = NULL;
static lw_steel_ctx_free_fn g_fn_ctx_free = NULL;
static lw_steel_buf_free_fn g_fn_buf_free = NULL;

static bool g_steel_has_ctx = false;
static int64_t g_steel_seed = 0;
static bool g_steel_det = false;
static uint32_t g_steel_fail_streak = 0u;
static uint64_t g_steel_circuit_open_until_ms = 0u;

/* Monotonic clock in milliseconds */
static uint64_t lw_steel_now_ms(void) {
#ifdef _WIN32
    LARGE_INTEGER freq;
    LARGE_INTEGER counter;
    if (QueryPerformanceFrequency(&freq) && freq.QuadPart > 0 && QueryPerformanceCounter(&counter)) {
        uint64_t c = (uint64_t)counter.QuadPart;
        uint64_t f = (uint64_t)freq.QuadPart;
        uint64_t sec = c / f;
        uint64_t rem = c % f;
        return sec * 1000ULL + (rem * 1000ULL) / f;
    }
    return (uint64_t)GetTickCount();
#else
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) == 0) {
        return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)(ts.tv_nsec / 1000000L);
    }
    return 0ULL;
#endif
}

/* Cross-platform lock for bridge API serialization (SRWLOCK on Windows, pthread_mutex on POSIX) */
#ifdef _WIN32
static SRWLOCK g_steel_srw = SRWLOCK_INIT;
static void lw_steel_lock(void) { AcquireSRWLockExclusive(&g_steel_srw); }
static void lw_steel_unlock(void) { ReleaseSRWLockExclusive(&g_steel_srw); }
#else
static pthread_mutex_t g_steel_mu = PTHREAD_MUTEX_INITIALIZER;
static void lw_steel_lock(void) { pthread_mutex_lock(&g_steel_mu); }
static void lw_steel_unlock(void) { pthread_mutex_unlock(&g_steel_mu); }
#endif

/* Generation-tagged opaque handle table for per-worker SteelContext* (PF08-06).
 * Prevents UAF, double-free, and forged pointer dereference across the uint64_t FFI ABI.
 */
#define LW_STEEL_MAX_CTX_HANDLES 64u

typedef struct {
    SteelContext *ctx;
    uint32_t generation;
    uint32_t refcount;
    bool occupied;
    bool closing;
} lw_steel_ctx_slot_t;

static lw_steel_ctx_slot_t g_ctx_slots[LW_STEEL_MAX_CTX_HANDLES];

static bool lw_steel_decode_handle(uint64_t handle, uint32_t *out_idx, uint32_t *out_gen) {
    if (handle == 0u) return false;
    uint32_t slot_p1 = (uint32_t)(handle & 0xFFFFFFFFu);
    uint32_t gen = (uint32_t)(handle >> 32);
    if (slot_p1 == 0u || slot_p1 > LW_STEEL_MAX_CTX_HANDLES || gen == 0u) return false;
    *out_idx = slot_p1 - 1u;
    *out_gen = gen;
    return true;
}

static uint64_t lw_steel_encode_handle(uint32_t idx, uint32_t gen) {
    return ((uint64_t)gen << 32) | (uint64_t)(idx + 1u);
}

/* Dedicated single-owner worker thread mailbox.
 * SteelContext is created, queried, and freed exclusively on this thread so
 * Rust/Rayon thread-affinity and stack depth (8 MiB) are always satisfied.
 */
static bool g_w_started = false;
static bool g_w_busy = false;
static bool g_w_abandoned = false;
static bool g_w_pending_shutdown = false;
static uint64_t g_w_req_id = 0u;
static uint64_t g_w_done_id = 0u;
static lw_steel_op_t g_w_op = LW_STEEL_OP_NONE;
static int64_t g_w_init_seed = 0;
static uint32_t g_w_init_workers = 1u;
static uint32_t g_w_init_cache = 64u;
static bool g_w_init_det = false;
static int32_t g_w_cx = 0;
static int32_t g_w_cz = 0;
static bool g_w_init_ok = false;
static SteelBuffer g_w_result = { NULL, 0u, 1u };
static SteelContext *g_w_owned_ctx = NULL; /* Touched ONLY by worker thread */

static void lw_steel_worker_exec_op(
    lw_steel_op_t op,
    int64_t seed, uint32_t workers, uint32_t cache_chunks, bool det,
    int32_t cx, int32_t cz,
    lw_steel_ctx_new_fn fn_new,
    lw_steel_gen_chunk_fn fn_gen,
    lw_steel_ctx_free_fn fn_cfree,
    lw_steel_buf_free_fn fn_bfree,
    bool *out_init_ok,
    SteelBuffer *out_buf
) {
    *out_init_ok = false;
    out_buf->data = NULL;
    out_buf->len = 0u;
    out_buf->failed = 1u;

    if (op == LW_STEEL_OP_SHUTDOWN) {
        if (g_w_owned_ctx != NULL && fn_cfree != NULL) {
            fn_cfree(g_w_owned_ctx);
            g_w_owned_ctx = NULL;
        }
        *out_init_ok = true;
        return;
    }

    if (op == LW_STEEL_OP_INIT) {
        if (g_w_owned_ctx != NULL && fn_cfree != NULL) {
            fn_cfree(g_w_owned_ctx);
            g_w_owned_ctx = NULL;
        }
        if (!fn_new) return;
        SteelBuffer err_buf;
        err_buf.data = NULL;
        err_buf.len = 0u;
        err_buf.failed = 0u;
        SteelContext *ctx = fn_new(seed, workers, cache_chunks, det ? 1u : 0u, &err_buf);
        uint8_t init_failed = err_buf.failed;
        if (err_buf.data != NULL && fn_bfree != NULL) {
            fn_bfree(err_buf);
        }
        if (!ctx || init_failed != 0u) {
            if (ctx != NULL && fn_cfree != NULL) {
                fn_cfree(ctx);
            }
            return;
        }
        g_w_owned_ctx = ctx;
        *out_init_ok = true;
        return;
    }

    if (op == LW_STEEL_OP_GEN) {
        if (g_w_owned_ctx != NULL && fn_gen != NULL) {
            *out_buf = fn_gen(g_w_owned_ctx, cx, cz);
        }
    }
}

#ifdef _WIN32
static SRWLOCK g_w_srw = SRWLOCK_INIT;
static HANDLE g_w_ev_req = NULL;
static HANDLE g_w_ev_done = NULL;
static HANDLE g_w_thread = NULL;

static void lw_w_lock(void) { AcquireSRWLockExclusive(&g_w_srw); }
static void lw_w_unlock(void) { ReleaseSRWLockExclusive(&g_w_srw); }

static DWORD WINAPI lw_steel_worker_main(LPVOID arg) {
    (void)arg;
    for (;;) {
        DWORD wr = WaitForSingleObject(g_w_ev_req, INFINITE);
        if (wr != WAIT_OBJECT_0) continue;

        lw_w_lock();
        lw_steel_op_t op = g_w_op;
        int64_t seed = g_w_init_seed;
        uint32_t workers = g_w_init_workers;
        uint32_t cache_chunks = g_w_init_cache;
        bool det = g_w_init_det;
        int32_t cx = g_w_cx;
        int32_t cz = g_w_cz;
        uint64_t req_id = g_w_req_id;
        lw_steel_ctx_new_fn fn_new = g_fn_ctx_new;
        lw_steel_gen_chunk_fn fn_gen = g_fn_gen_chunk;
        lw_steel_ctx_free_fn fn_cfree = g_fn_ctx_free;
        lw_steel_buf_free_fn fn_bfree = g_fn_buf_free;
        lw_w_unlock();

        bool init_ok = false;
        SteelBuffer buf;
        lw_steel_worker_exec_op(
            op, seed, workers, cache_chunks, det, cx, cz,
            fn_new, fn_gen, fn_cfree, fn_bfree, &init_ok, &buf
        );

        lw_w_lock();
        bool do_deferred_shutdown = g_w_pending_shutdown;
        g_w_pending_shutdown = false;
        if (g_w_abandoned) {
            if (buf.data != NULL && fn_bfree != NULL) {
                fn_bfree(buf);
            }
            g_w_result.data = NULL;
            g_w_result.len = 0u;
            g_w_result.failed = 1u;
            g_w_init_ok = false;
            g_w_abandoned = false;
        } else {
            g_w_result = buf;
            g_w_init_ok = init_ok;
            g_w_done_id = req_id;
        }
        if (do_deferred_shutdown && g_w_owned_ctx != NULL && fn_cfree != NULL) {
            fn_cfree(g_w_owned_ctx);
            g_w_owned_ctx = NULL;
        }
        g_w_busy = false;
        SetEvent(g_w_ev_done);
        lw_w_unlock();
    }
    return 0;
}

static bool lw_steel_worker_ensure_started(void) {
    if (g_w_started) return true;
    g_w_ev_req = CreateEventA(NULL, FALSE, FALSE, NULL);
    g_w_ev_done = CreateEventA(NULL, TRUE, FALSE, NULL);
    if (!g_w_ev_req || !g_w_ev_done) {
        if (g_w_ev_req) { CloseHandle(g_w_ev_req); g_w_ev_req = NULL; }
        if (g_w_ev_done) { CloseHandle(g_w_ev_done); g_w_ev_done = NULL; }
        return false;
    }
    g_w_thread = CreateThread(NULL, LW_STEEL_WORKER_STACK_BYTES, lw_steel_worker_main, NULL, 0, NULL);
    if (!g_w_thread) {
        CloseHandle(g_w_ev_req); g_w_ev_req = NULL;
        CloseHandle(g_w_ev_done); g_w_ev_done = NULL;
        return false;
    }
    g_w_started = true;
    return true;
}
#else
static pthread_mutex_t g_w_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_w_cv_req = PTHREAD_COND_INITIALIZER;
static pthread_cond_t g_w_cv_done = PTHREAD_COND_INITIALIZER;
static uint64_t g_w_seen_req = 0u;

static void *lw_steel_worker_main(void *arg) {
    (void)arg;
    for (;;) {
        pthread_mutex_lock(&g_w_mu);
        while (g_w_req_id == g_w_seen_req) {
            pthread_cond_wait(&g_w_cv_req, &g_w_mu);
        }
        g_w_seen_req = g_w_req_id;
        lw_steel_op_t op = g_w_op;
        int64_t seed = g_w_init_seed;
        uint32_t workers = g_w_init_workers;
        uint32_t cache_chunks = g_w_init_cache;
        bool det = g_w_init_det;
        int32_t cx = g_w_cx;
        int32_t cz = g_w_cz;
        uint64_t req_id = g_w_req_id;
        lw_steel_ctx_new_fn fn_new = g_fn_ctx_new;
        lw_steel_gen_chunk_fn fn_gen = g_fn_gen_chunk;
        lw_steel_ctx_free_fn fn_cfree = g_fn_ctx_free;
        lw_steel_buf_free_fn fn_bfree = g_fn_buf_free;
        pthread_mutex_unlock(&g_w_mu);

        bool init_ok = false;
        SteelBuffer buf;
        lw_steel_worker_exec_op(
            op, seed, workers, cache_chunks, det, cx, cz,
            fn_new, fn_gen, fn_cfree, fn_bfree, &init_ok, &buf
        );

        pthread_mutex_lock(&g_w_mu);
        bool do_deferred_shutdown = g_w_pending_shutdown;
        g_w_pending_shutdown = false;
        if (g_w_abandoned) {
            if (buf.data != NULL && fn_bfree != NULL) {
                fn_bfree(buf);
            }
            g_w_result.data = NULL;
            g_w_result.len = 0u;
            g_w_result.failed = 1u;
            g_w_init_ok = false;
            g_w_abandoned = false;
        } else {
            g_w_result = buf;
            g_w_init_ok = init_ok;
            g_w_done_id = req_id;
        }
        if (do_deferred_shutdown && g_w_owned_ctx != NULL && fn_cfree != NULL) {
            fn_cfree(g_w_owned_ctx);
            g_w_owned_ctx = NULL;
        }
        g_w_busy = false;
        pthread_cond_signal(&g_w_cv_done);
        pthread_mutex_unlock(&g_w_mu);
    }
    return NULL;
}

static bool lw_steel_worker_ensure_started(void) {
    if (g_w_started) return true;
    pthread_attr_t attr;
    pthread_t th;
    if (pthread_attr_init(&attr) != 0) return false;
    (void)pthread_attr_setstacksize(&attr, LW_STEEL_WORKER_STACK_BYTES);
    int rc = pthread_create(&th, &attr, lw_steel_worker_main, NULL);
    pthread_attr_destroy(&attr);
    if (rc != 0) return false;
    pthread_detach(th);
    g_w_started = true;
    return true;
}
#endif

static uint32_t lw_steel_timeout_ms(void) {
    const char *env = getenv("LW_STEEL_TIMEOUT_MS");
    if (!env || env[0] == '\0') return LW_STEEL_DEFAULT_TIMEOUT_MS;
    size_t i = 0u;
    while (env[i] == ' ' || env[i] == '\t' || env[i] == '\r' || env[i] == '\n') i++;
    uint64_t val = 0u;
    bool any = false;
    while (env[i] >= '0' && env[i] <= '9') {
        any = true;
        val = val * 10u + (uint64_t)(env[i] - '0');
        if (val > (uint64_t)LW_STEEL_MAX_TIMEOUT_MS) {
            val = (uint64_t)LW_STEEL_MAX_TIMEOUT_MS;
        }
        i++;
    }
    while (env[i] == ' ' || env[i] == '\t' || env[i] == '\r' || env[i] == '\n') i++;
    if (!any || env[i] != '\0' || val == 0u) return LW_STEEL_DEFAULT_TIMEOUT_MS;
    if (val < (uint64_t)LW_STEEL_MIN_TIMEOUT_MS) return LW_STEEL_MIN_TIMEOUT_MS;
    return (uint32_t)val;
}

static bool lw_steel_circuit_open_locked(uint64_t now_ms) {
    return (g_steel_circuit_open_until_ms > 0u) && (now_ms < g_steel_circuit_open_until_ms);
}

static void lw_steel_record_failure_locked(uint64_t now_ms, bool hard_trip) {
    g_steel_fail_streak++;
    if (hard_trip || g_steel_fail_streak >= LW_STEEL_CIRCUIT_FAIL_THRESHOLD) {
        g_steel_circuit_open_until_ms = now_ms + (uint64_t)LW_STEEL_CIRCUIT_COOLDOWN_MS;
    }
}

static void lw_steel_record_success_locked(void) {
    g_steel_fail_streak = 0u;
    g_steel_circuit_open_until_ms = 0u;
}

static void lw_steel_zero_outputs(lw_sb_sl_u16 out_blocks, lw_sb_sl_u8 out_biomes) {
    if (out_blocks.data != NULL && out_blocks.len > 0) {
        size_t n = (out_blocks.len >= (int64_t)LW_STEEL_BLOCK_COUNT)
            ? (size_t)LW_STEEL_BLOCK_COUNT
            : (size_t)out_blocks.len;
        memset(out_blocks.data, 0, n * sizeof(uint16_t));
    }
    if (out_biomes.data != NULL && out_biomes.len > 0) {
        size_t n = (out_biomes.len >= (int64_t)LW_STEEL_BIOME_COUNT)
            ? (size_t)LW_STEEL_BIOME_COUNT
            : (size_t)out_biomes.len;
        memset(out_biomes.data, 0, n);
    }
}

/* Dispatch an operation to the dedicated worker thread with bounded timeout.
 * Returns true if the worker finished within timeout_ms; false if busy or timed out.
 */
static bool lw_steel_dispatch_timed(
    lw_steel_op_t op,
    int64_t seed, uint32_t workers, uint32_t cache_chunks, bool det,
    int32_t cx, int32_t cz,
    uint32_t timeout_ms,
    bool *out_init_ok,
    SteelBuffer *out_buf,
    bool *out_timed_out
) {
    *out_init_ok = false;
    out_buf->data = NULL;
    out_buf->len = 0u;
    out_buf->failed = 1u;
    *out_timed_out = false;

    if (!lw_steel_worker_ensure_started()) {
        uint64_t t0 = lw_steel_now_ms();
        lw_steel_worker_exec_op(
            op, seed, workers, cache_chunks, det, cx, cz,
            g_fn_ctx_new, g_fn_gen_chunk, g_fn_ctx_free, g_fn_buf_free,
            out_init_ok, out_buf
        );
        if ((lw_steel_now_ms() - t0) >= (uint64_t)timeout_ms) {
            *out_timed_out = true;
        }
        return true;
    }

#ifdef _WIN32
    lw_w_lock();
    if (g_w_busy) {
        if (op == LW_STEEL_OP_SHUTDOWN) {
            g_w_pending_shutdown = true;
        }
        lw_w_unlock();
        *out_timed_out = true;
        return false;
    }
    g_w_busy = true;
    g_w_abandoned = false;
    g_w_req_id++;
    uint64_t my_req = g_w_req_id;
    g_w_op = op;
    g_w_init_seed = seed;
    g_w_init_workers = workers;
    g_w_init_cache = cache_chunks;
    g_w_init_det = det;
    g_w_cx = cx;
    g_w_cz = cz;
    g_w_init_ok = false;
    g_w_result.data = NULL;
    g_w_result.len = 0u;
    g_w_result.failed = 1u;
    ResetEvent(g_w_ev_done);
    SetEvent(g_w_ev_req);
    lw_w_unlock();

    DWORD wr = WaitForSingleObject(g_w_ev_done, (DWORD)timeout_ms);
    lw_w_lock();
    if (wr == WAIT_OBJECT_0 || g_w_done_id == my_req) {
        *out_init_ok = g_w_init_ok;
        *out_buf = g_w_result;
        g_w_result.data = NULL;
        g_w_result.len = 0u;
        g_w_result.failed = 1u;
        lw_w_unlock();
        return true;
    }
    g_w_abandoned = true;
    if (op == LW_STEEL_OP_SHUTDOWN) {
        g_w_pending_shutdown = true;
    }
    lw_w_unlock();
    *out_timed_out = true;
    return false;
#else
    pthread_mutex_lock(&g_w_mu);
    if (g_w_busy) {
        if (op == LW_STEEL_OP_SHUTDOWN) {
            g_w_pending_shutdown = true;
        }
        pthread_mutex_unlock(&g_w_mu);
        *out_timed_out = true;
        return false;
    }
    g_w_busy = true;
    g_w_abandoned = false;
    g_w_req_id++;
    uint64_t my_req = g_w_req_id;
    g_w_op = op;
    g_w_init_seed = seed;
    g_w_init_workers = workers;
    g_w_init_cache = cache_chunks;
    g_w_init_det = det;
    g_w_cx = cx;
    g_w_cz = cz;
    g_w_init_ok = false;
    g_w_result.data = NULL;
    g_w_result.len = 0u;
    g_w_result.failed = 1u;
    pthread_cond_signal(&g_w_cv_req);

    struct timespec deadline;
    clock_gettime(CLOCK_REALTIME, &deadline);
    deadline.tv_sec += (time_t)(timeout_ms / 1000u);
    long add_ns = (long)((timeout_ms % 1000u) * 1000000u);
    deadline.tv_nsec += add_ns;
    if (deadline.tv_nsec >= 1000000000L) {
        deadline.tv_sec += 1;
        deadline.tv_nsec -= 1000000000L;
    }

    int rc = 0;
    while (g_w_done_id != my_req && rc == 0) {
        rc = pthread_cond_timedwait(&g_w_cv_done, &g_w_mu, &deadline);
    }
    if (g_w_done_id == my_req) {
        *out_init_ok = g_w_init_ok;
        *out_buf = g_w_result;
        g_w_result.data = NULL;
        g_w_result.len = 0u;
        g_w_result.failed = 1u;
        pthread_mutex_unlock(&g_w_mu);
        return true;
    }
    g_w_abandoned = true;
    if (op == LW_STEEL_OP_SHUTDOWN) {
        g_w_pending_shutdown = true;
    }
    pthread_mutex_unlock(&g_w_mu);
    *out_timed_out = true;
    return false;
#endif
}

static bool lw_steel_has_dotdot_segment(const char *path) {
    if (!path) return true;
    const char *p = path;
    while (*p != '\0') {
        if (p[0] == '.' && p[1] == '.' && (p[2] == '\0' || p[2] == '/' || p[2] == '\\')) {
            return true;
        }
        while (*p != '\0' && *p != '/' && *p != '\\') p++;
        while (*p == '/' || *p == '\\') p++;
    }
    return false;
}

static bool lw_steel_is_abs_local_path(const char *path) {
    if (!path || path[0] == '\0') return false;
#ifdef _WIN32
    /* Require drive-letter absolute path (X:\... or X:/...); reject UNC \\server\share */
    if (((path[0] >= 'A' && path[0] <= 'Z') || (path[0] >= 'a' && path[0] <= 'z'))
        && path[1] == ':' && (path[2] == '\\' || path[2] == '/')) {
        return true;
    }
    return false;
#else
    return path[0] == '/';
#endif
}

static bool lw_steel_canonicalize_existing_file(const char *path, char *out_abs, size_t out_cap) {
    if (!path || path[0] == '\0' || !out_abs || out_cap == 0u) return false;
    size_t plen = strlen(path);
    if (plen == 0u || plen > LW_STEEL_MAX_PATH_LEN) return false;
#ifdef _WIN32
    DWORD n = GetFullPathNameA(path, (DWORD)out_cap, out_abs, NULL);
    if (n == 0u || (size_t)n >= out_cap) return false;
    if (!lw_steel_is_abs_local_path(out_abs)) return false;
    DWORD attrs = GetFileAttributesA(out_abs);
    if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0u) {
        return false;
    }
    return true;
#else
    char resolved[PATH_MAX];
    if (!realpath(path, resolved)) return false;
    size_t rlen = strlen(resolved);
    if (rlen == 0u || rlen >= out_cap) return false;
    memcpy(out_abs, resolved, rlen + 1u);
    return true;
#endif
}

static bool lw_steel_try_load_path(const char *path, bool require_abs_env) {
    if (!path || path[0] == '\0') return false;
    size_t plen = strlen(path);
    if (plen == 0u || plen > LW_STEEL_MAX_PATH_LEN) return false;
    if (require_abs_env) {
        if (!lw_steel_is_abs_local_path(path) || lw_steel_has_dotdot_segment(path)) {
            return false;
        }
    }
    char abs_path[LW_STEEL_MAX_PATH_LEN + 1u];
    if (!lw_steel_canonicalize_existing_file(path, abs_path, sizeof(abs_path))) {
        return false;
    }
    lw_lib_handle h = lw_lib_open_safe(abs_path);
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

static bool lw_steel_try_load_exe_relative(const char *rel_suffix) {
    if (!rel_suffix || rel_suffix[0] == '\0') return false;
#ifdef _WIN32
    char exe_buf[LW_STEEL_MAX_PATH_LEN + 1u];
    DWORD n = GetModuleFileNameA(NULL, exe_buf, (DWORD)LW_STEEL_MAX_PATH_LEN);
    if (n == 0u || n >= LW_STEEL_MAX_PATH_LEN) return false;
    exe_buf[n] = '\0';
    size_t sep = (size_t)n;
    while (sep > 0u && exe_buf[sep - 1u] != '\\' && exe_buf[sep - 1u] != '/') {
        sep--;
    }
    if (sep == 0u) return false;
    size_t slen = strlen(rel_suffix);
    if (sep + slen >= sizeof(exe_buf)) return false;
    memcpy(exe_buf + sep, rel_suffix, slen + 1u);
    return lw_steel_try_load_path(exe_buf, false);
#else
    (void)rel_suffix;
    return false;
#endif
}

static bool lw_steel_ensure_loaded_locked(void) {
    if (g_steel_probed) return g_steel_loaded;
    g_steel_probed = true;

    const char *env1 = getenv("LW_STEEL_BRIDGE_PATH");
    if (lw_steel_try_load_path(env1, true)) return true;
    const char *env2 = getenv("LIVINGWORLD_STEEL_BRIDGE_PATH");
    if (lw_steel_try_load_path(env2, true)) return true;

#ifdef _WIN32
    /* Prefer executable-directory paths first to prevent CWD DLL hijacking */
    static const char *const k_exe_rel[] = {
        "steel_bridge.dll",
        "src\\native\\steel_bridge.dll",
        "native\\steel_bridge.dll",
    };
    for (size_t i = 0u; i < sizeof(k_exe_rel) / sizeof(k_exe_rel[0]); i++) {
        if (lw_steel_try_load_exe_relative(k_exe_rel[i])) return true;
    }
    /* Canonicalized local workspace candidates (bare "steel_bridge.dll" intentionally excluded) */
    static const char *const k_candidates[] = {
        "./src/native/steel_bridge.dll",
        "./native/steel_bridge.dll",
        "./native/target/release/steel_bridge.dll",
        "../LivingWorld/native/target/release/steel_bridge.dll",
        "D:\\LivingWorld\\native\\target\\release\\steel_bridge.dll",
    };
#elif defined(__APPLE__)
    static const char *const k_candidates[] = {
        "./src/native/libsteel_bridge.dylib",
        "./native/libsteel_bridge.dylib",
        "./native/target/release/libsteel_bridge.dylib",
        "../LivingWorld/native/target/release/libsteel_bridge.dylib",
    };
#else
    static const char *const k_candidates[] = {
        "./src/native/libsteel_bridge.so",
        "./native/libsteel_bridge.so",
        "./native/target/release/libsteel_bridge.so",
        "../LivingWorld/native/target/release/libsteel_bridge.so",
    };
#endif

    size_t count = sizeof(k_candidates) / sizeof(k_candidates[0]);
    for (size_t i = 0u; i < count; i++) {
        if (lw_steel_try_load_path(k_candidates[i], false)) return true;
    }
    return false;
}

bool lw_steel_available(void) {
    lw_steel_lock();
    bool ok = lw_steel_ensure_loaded_locked();
    lw_steel_unlock();
    return ok;
}

static void lw_steel_shutdown_locked(void) {
    if (!g_steel_has_ctx && !g_w_started) return;
    g_steel_has_ctx = false;
    if (!g_fn_ctx_free) return;
    bool dummy_ok = false;
    SteelBuffer dummy_buf;
    bool timed_out = false;
    (void)lw_steel_dispatch_timed(
        LW_STEEL_OP_SHUTDOWN, 0, 0u, 0u, false, 0, 0,
        lw_steel_timeout_ms(), &dummy_ok, &dummy_buf, &timed_out
    );
}

void lw_steel_shutdown(void) {
    lw_steel_lock();
    lw_steel_shutdown_locked();
    lw_steel_unlock();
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
    lw_steel_lock();
    if (!lw_steel_ensure_loaded_locked() || !g_fn_ctx_new || !g_fn_gen_chunk || !g_fn_ctx_free || !g_fn_buf_free) {
        lw_steel_unlock();
        return false;
    }
    uint64_t now_ms = lw_steel_now_ms();
    if (lw_steel_circuit_open_locked(now_ms)) {
        lw_steel_unlock();
        return false;
    }
    if (g_steel_has_ctx && g_steel_seed == seed && g_steel_det == deterministic) {
        lw_steel_unlock();
        return true;
    }
    workers = lw_steel_normalize_workers(workers);
    cache_chunks = lw_steel_normalize_cache(cache_chunks);

    bool init_ok = false;
    SteelBuffer dummy_buf;
    bool timed_out = false;
    bool completed = lw_steel_dispatch_timed(
        LW_STEEL_OP_INIT, seed, workers, cache_chunks, deterministic, 0, 0,
        lw_steel_timeout_ms(), &init_ok, &dummy_buf, &timed_out
    );
    if (!completed || !init_ok) {
        g_steel_has_ctx = false;
        lw_steel_record_failure_locked(lw_steel_now_ms(), timed_out);
        lw_steel_unlock();
        return false;
    }
    g_steel_has_ctx = true;
    g_steel_seed = seed;
    g_steel_det = deterministic;
    lw_steel_record_success_locked();
    lw_steel_unlock();
    return true;
}

/* Thread-safe opaque per-worker context handle API (ICR-BS06-01), hardened with
 * circuit-breaker gating and err_buf.failed leak protection (W13-BL08).
 */
uint64_t lw_steel_ctx_create(int64_t seed, uint32_t workers, uint32_t cache_chunks, bool deterministic) {
    lw_steel_lock();
    bool loaded = lw_steel_ensure_loaded_locked();
    uint64_t now_ms = lw_steel_now_ms();
    bool circuit_open = lw_steel_circuit_open_locked(now_ms);
    lw_steel_ctx_new_fn f_new = g_fn_ctx_new;
    lw_steel_ctx_free_fn f_cfree = g_fn_ctx_free;
    lw_steel_buf_free_fn f_bfree = g_fn_buf_free;
    lw_steel_unlock();
    if (!loaded || circuit_open || !f_new || !f_cfree || !f_bfree) return 0u;

    workers = lw_steel_normalize_workers(workers);
    cache_chunks = lw_steel_normalize_cache(cache_chunks);
    uint64_t t0 = lw_steel_now_ms();
    SteelBuffer err_buf;
    err_buf.data = NULL;
    err_buf.len = 0u;
    err_buf.failed = 0u;
    SteelContext *ctx = f_new(seed, workers, cache_chunks, deterministic ? 1u : 0u, &err_buf);
    uint64_t t1 = lw_steel_now_ms();
    uint8_t init_failed = err_buf.failed;
    if (err_buf.data != NULL) {
        f_bfree(err_buf);
    }
    if (!ctx || init_failed != 0u) {
        if (ctx != NULL) {
            f_cfree(ctx);
        }
        bool timed_out = (t1 >= t0) && ((t1 - t0) >= (uint64_t)lw_steel_timeout_ms());
        lw_steel_lock();
        lw_steel_record_failure_locked(t1, timed_out);
        lw_steel_unlock();
        return 0u;
    }
    lw_steel_lock();
    uint32_t slot_idx = LW_STEEL_MAX_CTX_HANDLES;
    for (uint32_t i = 0u; i < LW_STEEL_MAX_CTX_HANDLES; i++) {
        if (!g_ctx_slots[i].occupied && g_ctx_slots[i].ctx == NULL && g_ctx_slots[i].refcount == 0u) {
            slot_idx = i;
            break;
        }
    }
    if (slot_idx >= LW_STEEL_MAX_CTX_HANDLES) {
        lw_steel_unlock();
        f_cfree(ctx);
        return 0u;
    }
    g_ctx_slots[slot_idx].generation++;
    if (g_ctx_slots[slot_idx].generation == 0u) {
        g_ctx_slots[slot_idx].generation = 1u;
    }
    g_ctx_slots[slot_idx].ctx = ctx;
    g_ctx_slots[slot_idx].refcount = 0u;
    g_ctx_slots[slot_idx].occupied = true;
    g_ctx_slots[slot_idx].closing = false;
    uint64_t handle = lw_steel_encode_handle(slot_idx, g_ctx_slots[slot_idx].generation);
    lw_steel_record_success_locked();
    lw_steel_unlock();
    return handle;
}

void lw_steel_ctx_destroy(uint64_t handle) {
    uint32_t idx = 0u;
    uint32_t gen = 0u;
    if (!lw_steel_decode_handle(handle, &idx, &gen)) return;

    SteelContext *ctx_to_free = NULL;
    lw_steel_lock();
    lw_steel_ctx_free_fn f_cfree = g_fn_ctx_free;
    lw_steel_ctx_slot_t *slot = &g_ctx_slots[idx];
    if (slot->occupied && !slot->closing && slot->generation == gen && slot->ctx != NULL) {
        if (slot->refcount == 0u) {
            ctx_to_free = slot->ctx;
            slot->ctx = NULL;
            slot->occupied = false;
            slot->closing = false;
            slot->generation++;
            if (slot->generation == 0u) slot->generation = 1u;
        } else {
            slot->closing = true;
        }
    }
    lw_steel_unlock();

    if (ctx_to_free != NULL && f_cfree != NULL) {
        f_cfree(ctx_to_free);
    }
}

static bool swg1_u16le(const uint8_t *buf, size_t len, size_t *pos, uint16_t *out) {
    if (!buf || !pos || !out || *pos > len || (len - *pos) < 2u) return false;
    *out = (uint16_t)buf[*pos] | ((uint16_t)buf[*pos + 1u] << 8);
    *pos += 2u;
    return true;
}

static bool swg1_u8(const uint8_t *buf, size_t len, size_t *pos, uint8_t *out) {
    if (!buf || !pos || !out || *pos > len || (len - *pos) < 1u) return false;
    *out = buf[*pos];
    *pos += 1u;
    return true;
}

static bool swg1_str(const uint8_t *buf, size_t len, size_t *pos, const char **ptr, size_t *slen) {
    if (!buf || !pos || !ptr || !slen) return false;
    uint16_t n = 0u;
    if (!swg1_u16le(buf, len, pos, &n)) return false;
    if ((size_t)n > LW_STEEL_MAX_STR_LEN) return false;
    if (*pos > len || (len - *pos) < (size_t)n) return false;
    *ptr = (const char *)(buf + *pos);
    *slen = (size_t)n;
    *pos += (size_t)n;
    return true;
}

/* Per-chunk zero-heap FNV-1a palette caches for SWG1 decoding (VP-PF04).
 * Keys borrow pointers directly from the immutable SWG1 input buffer and verify
 * exact byte equality, eliminating >90% of repeated state/biome lookups across
 * the 24 sections of a chunk with zero locks and zero collision risk.
 */
#define LW_STEEL_BLOCK_CACHE_SIZE 256u
#define LW_STEEL_BLOCK_CACHE_MASK (LW_STEEL_BLOCK_CACHE_SIZE - 1u)
#define LW_STEEL_BIOME_CACHE_SIZE 64u
#define LW_STEEL_BIOME_CACHE_MASK (LW_STEEL_BIOME_CACHE_SIZE - 1u)

typedef struct {
    uint64_t hash;
    const char *state_p;
    size_t state_n;
    const char *def_p;
    size_t def_n;
    uint16_t resolved;
    uint8_t flags;
    uint8_t valid;
} lw_swg1_block_cache_entry_t;

typedef struct {
    uint64_t hash;
    const char *name_p;
    size_t name_n;
    uint8_t resolved;
    uint8_t valid;
} lw_swg1_biome_cache_entry_t;

static uint64_t lw_fnv1a64_step(uint64_t h, const char *p, size_t n) {
    for (size_t i = 0u; i < n; i++) {
        h ^= (uint64_t)(uint8_t)p[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static uint16_t lw_swg1_resolve_block_cached(
    lw_swg1_block_cache_entry_t *cache,
    const char *state_p, size_t state_n,
    const char *def_p, size_t def_n,
    uint8_t flags
) {
    uint64_t h = 14695981039346656037ULL;
    h = lw_fnv1a64_step(h, state_p, state_n);
    h ^= 0xFFULL;
    h *= 1099511628211ULL;
    h = lw_fnv1a64_step(h, def_p, def_n);
    h ^= (uint64_t)flags;
    h *= 1099511628211ULL;

    lw_swg1_block_cache_entry_t *e = &cache[(size_t)(h & LW_STEEL_BLOCK_CACHE_MASK)];
    if (e->valid != 0u
        && e->hash == h
        && e->flags == flags
        && e->state_n == state_n
        && e->def_n == def_n
        && (state_n == 0u || memcmp(e->state_p, state_p, state_n) == 0)
        && (def_n == 0u || memcmp(e->def_p, def_p, def_n) == 0)) {
        return e->resolved;
    }
    uint16_t id = lw_block_resolve_swg1_state(state_p, state_n, def_p, def_n, flags);
    e->hash = h;
    e->state_p = state_p;
    e->state_n = state_n;
    e->def_p = def_p;
    e->def_n = def_n;
    e->flags = flags;
    e->resolved = id;
    e->valid = 1u;
    return id;
}

static uint8_t lw_swg1_resolve_biome_cached(
    lw_swg1_biome_cache_entry_t *cache,
    const char *bname_p, size_t bname_n
) {
    uint64_t h = lw_fnv1a64_step(14695981039346656037ULL, bname_p, bname_n);
    lw_swg1_biome_cache_entry_t *e = &cache[(size_t)(h & LW_STEEL_BIOME_CACHE_MASK)];
    if (e->valid != 0u
        && e->hash == h
        && e->name_n == bname_n
        && memcmp(e->name_p, bname_p, bname_n) == 0) {
        return e->resolved;
    }
    uint8_t bid = lw_biome_id_by_name_raw(bname_p, bname_n);
    e->hash = h;
    e->name_p = bname_p;
    e->name_n = bname_n;
    e->resolved = bid;
    e->valid = 1u;
    return bid;
}

/* Decodes an SWG1 payload directly into flat out_blocks[98304] and 3D out_biomes[1536].
 * Rejects truncated, partial-read, or out-of-range palette payloads strictly.
 */
static bool lw_steel_decode_swg1(
    const uint8_t *data, size_t len,
    uint16_t *out_blocks, uint8_t *out_biomes
) {
    if (!data || !out_blocks || !out_biomes) return false;
    if (len < 8u || len > LW_STEEL_MAX_SWG1_BYTES) return false;
    if (data[0] != 'S' || data[1] != 'W' || data[2] != 'G' || data[3] != '1') return false;

    size_t pos = 4u;
    uint16_t min_y_u = 0u, sections = 0u;
    if (!swg1_u16le(data, len, &pos, &min_y_u)) return false;
    if (!swg1_u16le(data, len, &pos, &sections)) return false;
    int16_t min_y = (int16_t)min_y_u;
    if (min_y < -2048 || min_y > 2048 || (((int32_t)min_y + 64) & 15) != 0) return false;
    if (sections == 0u || sections > LW_STEEL_MAX_SECTIONS) return false;

    int32_t sec_base = ((int32_t)min_y + 64) / 16;
    if (sec_base > 0) {
        size_t pre = (sec_base < (int32_t)LW_STEEL_TARGET_SECTIONS) ? (size_t)sec_base : (size_t)LW_STEEL_TARGET_SECTIONS;
        memset(out_blocks, 0, pre * 4096u * sizeof(uint16_t));
        memset(out_biomes, 41, pre * 64u);
    }

    uint16_t bpal[LW_STEEL_MAX_BLOCK_PALETTE];
    uint8_t biome_pal[LW_STEEL_MAX_BIOME_PALETTE];
    lw_swg1_block_cache_entry_t block_cache[LW_STEEL_BLOCK_CACHE_SIZE];
    lw_swg1_biome_cache_entry_t biome_cache[LW_STEEL_BIOME_CACHE_SIZE];
    memset(block_cache, 0, sizeof(block_cache));
    memset(biome_cache, 0, sizeof(biome_cache));

    for (uint16_t sec = 0u; sec < sections; sec++) {
        uint16_t pal_len = 0u;
        if (!swg1_u16le(data, len, &pos, &pal_len)) return false;
        if (pal_len == 0u || pal_len > LW_STEEL_MAX_BLOCK_PALETTE) return false;

        int32_t dst_sec = sec_base + (int32_t)sec;
        bool in_range = (dst_sec >= 0 && dst_sec < (int32_t)LW_STEEL_TARGET_SECTIONS);
        for (uint16_t i = 0u; i < pal_len; i++) {
            const char *state_p = NULL, *def_p = NULL;
            size_t state_n = 0u, def_n = 0u;
            uint8_t flags = 0u;
            if (!swg1_str(data, len, &pos, &state_p, &state_n)) return false;
            if (!swg1_str(data, len, &pos, &def_p, &def_n)) return false;
            if (!swg1_u8(data, len, &pos, &flags)) return false;
            if (state_n == 0u && def_n == 0u) return false;
            if (in_range) {
                bpal[i] = lw_swg1_resolve_block_cached(block_cache, state_p, state_n, def_p, def_n, flags);
            }
        }

        if (pos > len || (len - pos) < 4096u * 2u) return false;
        if (in_range) {
            uint16_t *dst = out_blocks + ((size_t)dst_sec * 4096u);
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
                    if (idx >= pal_len) return false;
                    dst[i] = bpal[idx];
                }
            }
        }
        pos += 4096u * 2u;

        uint16_t bpal_len = 0u;
        if (!swg1_u16le(data, len, &pos, &bpal_len)) return false;
        if (bpal_len == 0u || bpal_len > LW_STEEL_MAX_BIOME_PALETTE) return false;
        for (uint16_t i = 0u; i < bpal_len; i++) {
            const char *bname_p = NULL;
            size_t bname_n = 0u;
            if (!swg1_str(data, len, &pos, &bname_p, &bname_n)) return false;
            if (bname_n == 0u) return false;
            if (in_range) {
                biome_pal[i] = lw_swg1_resolve_biome_cached(biome_cache, bname_p, bname_n);
            }
        }

        if (pos > len || (len - pos) < 64u * 2u) return false;
        if (in_range) {
            uint8_t *bdst = out_biomes + ((size_t)dst_sec * 64u);
            if (bpal_len == 1u) {
                memset(bdst, biome_pal[0], 64u);
            } else {
                const uint8_t *bsrc = data + pos;
                for (size_t i = 0u; i < 64u; i++) {
                    uint16_t idx = (uint16_t)bsrc[0] | ((uint16_t)bsrc[1] << 8);
                    bsrc += 2u;
                    if (idx >= bpal_len) return false;
                    bdst[i] = biome_pal[idx];
                }
            }
        }
        pos += 64u * 2u;
    }

    if (pos > len) return false;

    int32_t end_sec = sec_base + (int32_t)sections;
    if (end_sec < 0) end_sec = 0;
    if (end_sec < (int32_t)LW_STEEL_TARGET_SECTIONS) {
        size_t rem = (size_t)((int32_t)LW_STEEL_TARGET_SECTIONS - end_sec);
        memset(out_blocks + ((size_t)end_sec * 4096u), 0, rem * 4096u * sizeof(uint16_t));
        memset(out_biomes + ((size_t)end_sec * 64u), 41, rem * 64u);
    }

    return true;
}

bool lw_steel_generate_chunk(int32_t cx, int32_t cz, lw_sb_sl_u16 out_blocks, lw_sb_sl_u8 out_biomes) {
    if (!out_blocks.data || out_blocks.len < (int64_t)LW_STEEL_BLOCK_COUNT) {
        lw_steel_zero_outputs(out_blocks, out_biomes);
        return false;
    }
    if (!out_biomes.data || out_biomes.len < (int64_t)LW_STEEL_BIOME_COUNT) {
        lw_steel_zero_outputs(out_blocks, out_biomes);
        return false;
    }

    lw_steel_lock();
    uint64_t now_ms = lw_steel_now_ms();
    if (!g_steel_has_ctx || !g_fn_gen_chunk || !g_fn_buf_free || lw_steel_circuit_open_locked(now_ms)) {
        lw_steel_unlock();
        lw_steel_zero_outputs(out_blocks, out_biomes);
        return false;
    }

    bool dummy_ok = false;
    SteelBuffer buf;
    bool timed_out = false;
    bool completed = lw_steel_dispatch_timed(
        LW_STEEL_OP_GEN, 0, 0u, 0u, false, cx, cz,
        lw_steel_timeout_ms(), &dummy_ok, &buf, &timed_out
    );
    if (!completed) {
        lw_steel_record_failure_locked(lw_steel_now_ms(), true);
        lw_steel_unlock();
        lw_steel_zero_outputs(out_blocks, out_biomes);
        return false;
    }

    bool ok = false;
    if (!buf.failed && buf.data != NULL && buf.len >= 8u && buf.len <= LW_STEEL_MAX_SWG1_BYTES) {
        ok = lw_steel_decode_swg1(buf.data, buf.len, out_blocks.data, out_biomes.data);
    }
    if (buf.data != NULL) {
        g_fn_buf_free(buf);
    }
    if (!ok) {
        lw_steel_record_failure_locked(lw_steel_now_ms(), timed_out);
        lw_steel_unlock();
        lw_steel_zero_outputs(out_blocks, out_biomes);
        return false;
    }

    lw_steel_record_success_locked();
    lw_steel_unlock();
    return true;
}

bool lw_steel_ctx_generate_chunk(
    uint64_t handle,
    int32_t cx,
    int32_t cz,
    lw_sb_sl_u16 out_blocks,
    lw_sb_sl_u8 out_biomes
) {
    uint32_t idx = 0u;
    uint32_t gen = 0u;
    if (!lw_steel_decode_handle(handle, &idx, &gen)) {
        lw_steel_zero_outputs(out_blocks, out_biomes);
        return false;
    }
    if (!out_blocks.data || out_blocks.len < (int64_t)LW_STEEL_BLOCK_COUNT) {
        lw_steel_zero_outputs(out_blocks, out_biomes);
        return false;
    }
    if (!out_biomes.data || out_biomes.len < (int64_t)LW_STEEL_BIOME_COUNT) {
        lw_steel_zero_outputs(out_blocks, out_biomes);
        return false;
    }

    const SteelContext *ctx = NULL;
    lw_steel_lock();
    bool circuit_open = lw_steel_circuit_open_locked(lw_steel_now_ms());
    lw_steel_gen_chunk_fn f_gen = g_fn_gen_chunk;
    lw_steel_buf_free_fn f_bfree = g_fn_buf_free;
    lw_steel_ctx_free_fn f_cfree = g_fn_ctx_free;
    lw_steel_ctx_slot_t *slot = &g_ctx_slots[idx];
    if (!circuit_open && f_gen && f_bfree
        && slot->occupied && !slot->closing && slot->generation == gen && slot->ctx != NULL) {
        slot->refcount++;
        ctx = slot->ctx;
    }
    lw_steel_unlock();
    if (!ctx) {
        lw_steel_zero_outputs(out_blocks, out_biomes);
        return false;
    }

    uint64_t t0 = lw_steel_now_ms();
    SteelBuffer buf = f_gen(ctx, cx, cz);
    uint64_t t1 = lw_steel_now_ms();
    bool timed_out = (t1 >= t0) && ((t1 - t0) >= (uint64_t)lw_steel_timeout_ms());

    bool ok = false;
    if (!buf.failed && buf.data != NULL && buf.len >= 8u && buf.len <= LW_STEEL_MAX_SWG1_BYTES) {
        ok = lw_steel_decode_swg1(buf.data, buf.len, out_blocks.data, out_biomes.data);
    }
    if (buf.data != NULL) {
        f_bfree(buf);
    }
    if (!ok) {
        lw_steel_zero_outputs(out_blocks, out_biomes);
    }

    SteelContext *deferred_free = NULL;
    lw_steel_lock();
    if (slot->refcount > 0u) {
        slot->refcount--;
    }
    if (slot->closing && slot->refcount == 0u) {
        deferred_free = slot->ctx;
        slot->ctx = NULL;
        slot->occupied = false;
        slot->closing = false;
        slot->generation++;
        if (slot->generation == 0u) slot->generation = 1u;
    }
    if (!ok) {
        lw_steel_record_failure_locked(t1, timed_out);
    } else {
        lw_steel_record_success_locked();
    }
    lw_steel_unlock();

    if (deferred_free != NULL && f_cfree != NULL) {
        f_cfree(deferred_free);
    }
    return ok;
}

/* ============================================================================
 * Non-blocking background SteelMC chunk prefetch queue (W15 chunkgen offload)
 * Runs g_fn_gen_chunk on a dedicated 8 MiB-stack worker thread owning its own
 * SteelContext so the 20 Hz server tick loop never blocks on Rust worldgen.
 * ============================================================================ */

typedef struct {
    int32_t *data;
    int64_t len;
} lw_sb_sl_i32;

#define LW_STEEL_ASYNC_CAP     64u
#define LW_STEEL_ASYNC_RECYCLE 512u

typedef struct {
    int64_t seed;
    int32_t cx;
    int32_t cz;
    bool det;
    uint64_t epoch;
} lw_steel_async_req_t;

typedef struct {
    int64_t seed;
    int32_t cx;
    int32_t cz;
    bool ok;
    SteelBuffer buf;
} lw_steel_async_done_t;

static lw_steel_async_req_t  g_a_pend[LW_STEEL_ASYNC_CAP];
static uint32_t              g_a_pend_head = 0u;
static uint32_t              g_a_pend_count = 0u;

static lw_steel_async_done_t g_a_done[LW_STEEL_ASYNC_CAP];
static uint32_t              g_a_done_head = 0u;
static uint32_t              g_a_done_count = 0u;

static uint64_t              g_a_epoch = 1u;
static bool                  g_a_started = false;

static SteelContext         *g_a_ctx = NULL;
static int64_t               g_a_ctx_seed = 0;
static bool                  g_a_ctx_det = false;
static uint32_t              g_a_ctx_chunks = 0u;

#ifdef _WIN32
static SRWLOCK g_a_srw = SRWLOCK_INIT;
static HANDLE  g_a_ev_req = NULL;
static HANDLE  g_a_thread = NULL;

static void lw_a_lock(void) { AcquireSRWLockExclusive(&g_a_srw); }
static void lw_a_unlock(void) { ReleaseSRWLockExclusive(&g_a_srw); }
#else
static pthread_mutex_t g_a_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t  g_a_cv_req = PTHREAD_COND_INITIALIZER;

static void lw_a_lock(void) { pthread_mutex_lock(&g_a_mu); }
static void lw_a_unlock(void) { pthread_mutex_unlock(&g_a_mu); }
#endif

static void lw_steel_async_exec_one(
    lw_steel_async_req_t req,
    lw_steel_ctx_new_fn fn_new,
    lw_steel_gen_chunk_fn fn_gen,
    lw_steel_ctx_free_fn fn_cfree,
    lw_steel_buf_free_fn fn_bfree,
    bool *out_ok,
    SteelBuffer *out_buf
) {
    *out_ok = false;
    out_buf->data = NULL;
    out_buf->len = 0u;
    out_buf->failed = 1u;
    if (!fn_new || !fn_gen || !fn_cfree || !fn_bfree) return;

    if (g_a_ctx != NULL && (g_a_ctx_seed != req.seed || g_a_ctx_det != req.det || g_a_ctx_chunks >= LW_STEEL_ASYNC_RECYCLE)) {
        fn_cfree(g_a_ctx);
        g_a_ctx = NULL;
        g_a_ctx_chunks = 0u;
    }
    if (g_a_ctx == NULL) {
        SteelBuffer err_buf;
        err_buf.data = NULL;
        err_buf.len = 0u;
        err_buf.failed = 0u;
        SteelContext *ctx = fn_new(req.seed, lw_steel_normalize_workers(1u), lw_steel_normalize_cache(4u), req.det ? 1u : 0u, &err_buf);
        uint8_t init_failed = err_buf.failed;
        if (err_buf.data != NULL) {
            fn_bfree(err_buf);
        }
        if (!ctx || init_failed != 0u) {
            if (ctx != NULL) fn_cfree(ctx);
            return;
        }
        g_a_ctx = ctx;
        g_a_ctx_seed = req.seed;
        g_a_ctx_det = req.det;
        g_a_ctx_chunks = 0u;
    }

    SteelBuffer buf = fn_gen(g_a_ctx, req.cx, req.cz);
    g_a_ctx_chunks++;
    if (!buf.failed && buf.data != NULL && buf.len >= 8u && buf.len <= LW_STEEL_MAX_SWG1_BYTES) {
        *out_ok = true;
        *out_buf = buf;
    } else {
        if (buf.data != NULL) fn_bfree(buf);
    }
}

#ifdef _WIN32
static DWORD WINAPI lw_steel_async_worker_main(LPVOID arg) {
    (void)arg;
    for (;;) {
        lw_a_lock();
        if (g_a_pend_count == 0u) {
            lw_a_unlock();
            WaitForSingleObject(g_a_ev_req, 50);
            continue;
        }
        lw_steel_async_req_t req = g_a_pend[g_a_pend_head];
        g_a_pend_head = (g_a_pend_head + 1u) % LW_STEEL_ASYNC_CAP;
        g_a_pend_count--;
        uint64_t cur_epoch = g_a_epoch;
        lw_a_unlock();

        if (req.epoch != cur_epoch) continue;

        lw_steel_lock();
        lw_steel_ctx_new_fn fn_new = g_fn_ctx_new;
        lw_steel_gen_chunk_fn fn_gen = g_fn_gen_chunk;
        lw_steel_ctx_free_fn fn_cfree = g_fn_ctx_free;
        lw_steel_buf_free_fn fn_bfree = g_fn_buf_free;
        lw_steel_unlock();

        bool ok = false;
        SteelBuffer buf;
        lw_steel_async_exec_one(req, fn_new, fn_gen, fn_cfree, fn_bfree, &ok, &buf);

        lw_a_lock();
        if (req.epoch == g_a_epoch && g_a_done_count < LW_STEEL_ASYNC_CAP) {
            uint32_t tail = (g_a_done_head + g_a_done_count) % LW_STEEL_ASYNC_CAP;
            g_a_done[tail].seed = req.seed;
            g_a_done[tail].cx = req.cx;
            g_a_done[tail].cz = req.cz;
            g_a_done[tail].ok = ok;
            g_a_done[tail].buf = buf;
            g_a_done_count++;
            lw_a_unlock();
        } else {
            lw_a_unlock();
            if (buf.data != NULL && fn_bfree != NULL) fn_bfree(buf);
        }
    }
    return 0;
}

static bool lw_steel_async_ensure_started(void) {
    if (g_a_started) return true;
    g_a_ev_req = CreateEventA(NULL, FALSE, FALSE, NULL);
    if (!g_a_ev_req) return false;
    g_a_thread = CreateThread(NULL, LW_STEEL_WORKER_STACK_BYTES, lw_steel_async_worker_main, NULL, 0, NULL);
    if (!g_a_thread) {
        CloseHandle(g_a_ev_req);
        g_a_ev_req = NULL;
        return false;
    }
    g_a_started = true;
    return true;
}
#else
static void *lw_steel_async_worker_main(void *arg) {
    (void)arg;
    for (;;) {
        lw_a_lock();
        while (g_a_pend_count == 0u) {
            pthread_cond_wait(&g_a_cv_req, &g_a_mu);
        }
        lw_steel_async_req_t req = g_a_pend[g_a_pend_head];
        g_a_pend_head = (g_a_pend_head + 1u) % LW_STEEL_ASYNC_CAP;
        g_a_pend_count--;
        uint64_t cur_epoch = g_a_epoch;
        lw_a_unlock();

        if (req.epoch != cur_epoch) continue;

        lw_steel_lock();
        lw_steel_ctx_new_fn fn_new = g_fn_ctx_new;
        lw_steel_gen_chunk_fn fn_gen = g_fn_gen_chunk;
        lw_steel_ctx_free_fn fn_cfree = g_fn_ctx_free;
        lw_steel_buf_free_fn fn_bfree = g_fn_buf_free;
        lw_steel_unlock();

        bool ok = false;
        SteelBuffer buf;
        lw_steel_async_exec_one(req, fn_new, fn_gen, fn_cfree, fn_bfree, &ok, &buf);

        lw_a_lock();
        if (req.epoch == g_a_epoch && g_a_done_count < LW_STEEL_ASYNC_CAP) {
            uint32_t tail = (g_a_done_head + g_a_done_count) % LW_STEEL_ASYNC_CAP;
            g_a_done[tail].seed = req.seed;
            g_a_done[tail].cx = req.cx;
            g_a_done[tail].cz = req.cz;
            g_a_done[tail].ok = ok;
            g_a_done[tail].buf = buf;
            g_a_done_count++;
            lw_a_unlock();
        } else {
            lw_a_unlock();
            if (buf.data != NULL && fn_bfree != NULL) fn_bfree(buf);
        }
    }
    return NULL;
}

static bool lw_steel_async_ensure_started(void) {
    if (g_a_started) return true;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    (void)pthread_attr_setstacksize(&attr, LW_STEEL_WORKER_STACK_BYTES);
    pthread_t th;
    int rc = pthread_create(&th, &attr, lw_steel_async_worker_main, NULL);
    pthread_attr_destroy(&attr);
    if (rc != 0) return false;
    pthread_detach(th);
    g_a_started = true;
    return true;
}
#endif

bool lw_steel_async_submit(int64_t seed, int32_t cx, int32_t cz, bool deterministic) {
    lw_steel_lock();
    bool loaded = lw_steel_ensure_loaded_locked();
    bool open = lw_steel_circuit_open_locked(lw_steel_now_ms());
    bool ready = loaded && !open && g_fn_ctx_new && g_fn_gen_chunk && g_fn_ctx_free && g_fn_buf_free;
    lw_steel_unlock();
    if (!ready) return false;

    lw_a_lock();
    if (!lw_steel_async_ensure_started()) {
        lw_a_unlock();
        return false;
    }
    if (g_a_pend_count >= LW_STEEL_ASYNC_CAP) {
        lw_a_unlock();
        return false;
    }
    uint32_t tail = (g_a_pend_head + g_a_pend_count) % LW_STEEL_ASYNC_CAP;
    g_a_pend[tail].seed = seed;
    g_a_pend[tail].cx = cx;
    g_a_pend[tail].cz = cz;
    g_a_pend[tail].det = deterministic;
    g_a_pend[tail].epoch = g_a_epoch;
    g_a_pend_count++;
#ifdef _WIN32
    SetEvent(g_a_ev_req);
#else
    pthread_cond_signal(&g_a_cv_req);
#endif
    lw_a_unlock();
    return true;
}

int32_t lw_steel_async_poll(
    lw_sb_sl_i32 out_coords,
    lw_sb_sl_u16 out_blocks,
    lw_sb_sl_u8 out_biomes
) {
    if (!out_coords.data || out_coords.len < 2) return 0;
    if (!out_blocks.data || out_blocks.len < (int64_t)LW_STEEL_BLOCK_COUNT) return 0;
    if (!out_biomes.data || out_biomes.len < (int64_t)LW_STEEL_BIOME_COUNT) return 0;

    lw_a_lock();
    if (g_a_done_count == 0u) {
        lw_a_unlock();
        return 0;
    }
    lw_steel_async_done_t item = g_a_done[g_a_done_head];
    g_a_done_head = (g_a_done_head + 1u) % LW_STEEL_ASYNC_CAP;
    g_a_done_count--;
    lw_a_unlock();

    out_coords.data[0] = item.cx;
    out_coords.data[1] = item.cz;

    bool decoded = false;
    if (item.ok && item.buf.data != NULL && item.buf.len >= 8u && item.buf.len <= LW_STEEL_MAX_SWG1_BYTES) {
        decoded = lw_steel_decode_swg1(item.buf.data, item.buf.len, out_blocks.data, out_biomes.data);
    }
    if (item.buf.data != NULL) {
        lw_steel_lock();
        lw_steel_buf_free_fn f_bfree = g_fn_buf_free;
        lw_steel_unlock();
        if (f_bfree) f_bfree(item.buf);
    }
    if (!decoded) {
        lw_steel_zero_outputs(out_blocks, out_biomes);
        lw_steel_lock();
        lw_steel_record_failure_locked(lw_steel_now_ms(), false);
        lw_steel_unlock();
        return -1;
    }
    lw_steel_lock();
    lw_steel_record_success_locked();
    lw_steel_unlock();
    return 1;
}

void lw_steel_async_reset(void) {
    lw_steel_lock();
    lw_steel_buf_free_fn f_bfree = g_fn_buf_free;
    lw_steel_unlock();

    SteelBuffer to_free[LW_STEEL_ASYNC_CAP];
    uint32_t n_free = 0u;

    lw_a_lock();
    g_a_epoch++;
    g_a_pend_head = 0u;
    g_a_pend_count = 0u;
    while (g_a_done_count > 0u) {
        lw_steel_async_done_t item = g_a_done[g_a_done_head];
        g_a_done_head = (g_a_done_head + 1u) % LW_STEEL_ASYNC_CAP;
        g_a_done_count--;
        if (item.buf.data != NULL && n_free < LW_STEEL_ASYNC_CAP) {
            to_free[n_free++] = item.buf;
        }
    }
    lw_a_unlock();

    if (f_bfree != NULL) {
        for (uint32_t i = 0u; i < n_free; i++) {
            f_bfree(to_free[i]);
        }
    }
}

