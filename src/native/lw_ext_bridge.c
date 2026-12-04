/*
 * LivingWorld Native C99 Extension IPC Bridge (lw_ext_bridge.c)
 *
 * Implements the opaque host session table, bounded length-prefixed frame ring
 * buffers, and per-host circuit breaker declared in lw_ext_bridge.h.
 *
 * Memory & concurrency guarantees:
 * - Zero dynamic allocation until lw_ext_host_create() is called.
 * - Zero per-frame heap allocation on push/pop (fixed bounded ring buffers per active host).
 * - Generation-tagged opaque handles prevent use-after-destroy / ABA collisions.
 * - Thread-safe via statically initialized SRWLOCK (Windows) or pthread_mutex_t (POSIX).
 */

#include "lw_ext_bridge.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
static SRWLOCK g_ext_lock = SRWLOCK_INIT;
static void lw_ext_lock(void) { AcquireSRWLockExclusive(&g_ext_lock); }
static void lw_ext_unlock(void) { ReleaseSRWLockExclusive(&g_ext_lock); }
#else
#include <pthread.h>
static pthread_mutex_t g_ext_lock = PTHREAD_MUTEX_INITIALIZER;
static void lw_ext_lock(void) { (void)pthread_mutex_lock(&g_ext_lock); }
static void lw_ext_unlock(void) { (void)pthread_mutex_unlock(&g_ext_lock); }
#endif

#define LW_EXT_FRAME_SLOT_BYTES (LW_EXT_FRAME_HEADER_BYTES + LW_EXT_MAX_FRAME_BYTES)
#define LW_EXT_HANDLE_SLOT_MASK 0xFFu
#define LW_EXT_HANDLE_GEN_SHIFT 8u
#define LW_EXT_HANDLE_GEN_MAX   0x007FFFFFu

typedef struct {
    uint32_t head;
    uint32_t tail;
    uint32_t count;
    uint8_t  slots[LW_EXT_RING_CAP][LW_EXT_FRAME_SLOT_BYTES];
} lw_ext_ring_t;

typedef struct {
    lw_ext_ring_t outbound;
    lw_ext_ring_t inbound;
} lw_ext_host_rings_t;

typedef struct {
    bool                in_use;
    uint32_t            generation;
    uint8_t             provider_kind;
    uint8_t             state;
    uint32_t            failure_count;
    uint64_t            cooldown_until_ms;
    lw_ext_host_rings_t *rings;
} lw_ext_host_slot_t;

/* Tiny static host descriptor table; ring buffers are allocated only for active hosts. */
static lw_ext_host_slot_t g_ext_hosts[LW_EXT_MAX_HOSTS];

static void lw_ext_write_u32_le(uint8_t dst[4], uint32_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8u) & 0xFFu);
    dst[2] = (uint8_t)((v >> 16u) & 0xFFu);
    dst[3] = (uint8_t)((v >> 24u) & 0xFFu);
}

static uint32_t lw_ext_read_u32_le(const uint8_t src[4]) {
    return ((uint32_t)src[0]) |
           (((uint32_t)src[1]) << 8u) |
           (((uint32_t)src[2]) << 16u) |
           (((uint32_t)src[3]) << 24u);
}

static uint32_t lw_ext_next_generation(uint32_t prev) {
    uint32_t next = prev + 1u;
    if (next == 0u || next > LW_EXT_HANDLE_GEN_MAX) {
        next = 1u;
    }
    return next;
}

static int32_t lw_ext_encode_handle(uint32_t slot_idx, uint32_t gen) {
    return (int32_t)((gen << LW_EXT_HANDLE_GEN_SHIFT) | (slot_idx & LW_EXT_HANDLE_SLOT_MASK));
}

static lw_ext_host_slot_t *lw_ext_resolve_locked(int32_t handle) {
    if (handle <= 0) {
        return NULL;
    }
    uint32_t raw = (uint32_t)handle;
    uint32_t slot_idx = raw & LW_EXT_HANDLE_SLOT_MASK;
    uint32_t gen = raw >> LW_EXT_HANDLE_GEN_SHIFT;
    if (slot_idx >= LW_EXT_MAX_HOSTS || gen == 0u) {
        return NULL;
    }
    lw_ext_host_slot_t *slot = &g_ext_hosts[slot_idx];
    if (!slot->in_use || slot->generation != gen || slot->rings == NULL) {
        return NULL;
    }
    return slot;
}

static int32_t lw_ext_ring_push(lw_ext_ring_t *ring, const uint8_t *data, uint32_t len) {
    if (len > LW_EXT_MAX_FRAME_BYTES) {
        return LW_EXT_ERR_FRAME_TOO_LARGE;
    }
    if (len > 0u && data == NULL) {
        return LW_EXT_ERR_INVALID_ARG;
    }
    if (ring->count >= LW_EXT_RING_CAP) {
        return LW_EXT_ERR_RING_FULL;
    }

    uint8_t *slot = ring->slots[ring->tail];
    lw_ext_write_u32_le(slot, len);
    if (len > 0u) {
        memcpy(slot + LW_EXT_FRAME_HEADER_BYTES, data, (size_t)len);
    }

    ring->tail = (ring->tail + 1u) % LW_EXT_RING_CAP;
    ring->count++;
    return LW_EXT_OK;
}

static int32_t lw_ext_ring_pop(
    lw_ext_ring_t *ring,
    uint8_t *out_buf,
    uint32_t out_cap,
    uint32_t *out_len
) {
    if (out_len == NULL) {
        return LW_EXT_ERR_INVALID_ARG;
    }
    if (ring->count == 0u) {
        *out_len = 0u;
        return LW_EXT_ERR_RING_EMPTY;
    }

    const uint8_t *slot = ring->slots[ring->head];
    uint32_t frame_len = lw_ext_read_u32_le(slot);
    if (frame_len > LW_EXT_MAX_FRAME_BYTES) {
        /* Defensive guard against corrupted internal state. */
        *out_len = 0u;
        return LW_EXT_ERR_FRAME_TOO_LARGE;
    }

    *out_len = frame_len;
    if (frame_len > out_cap || (frame_len > 0u && out_buf == NULL)) {
        return LW_EXT_ERR_BUFFER_TOO_SMALL;
    }

    if (frame_len > 0u) {
        memcpy(out_buf, slot + LW_EXT_FRAME_HEADER_BYTES, (size_t)frame_len);
    }

    ring->head = (ring->head + 1u) % LW_EXT_RING_CAP;
    ring->count--;
    return LW_EXT_OK;
}

uint32_t lw_ext_abi_version(void) {
    return LW_EXT_ABI_VERSION;
}

int32_t lw_ext_host_create(uint8_t provider_kind) {
    lw_ext_host_rings_t *rings = (lw_ext_host_rings_t *)calloc(1u, sizeof(lw_ext_host_rings_t));
    if (rings == NULL) {
        return LW_EXT_ERR_OUT_OF_MEMORY;
    }

    lw_ext_lock();
    int32_t handle = LW_EXT_ERR_HOST_TABLE_FULL;
    for (uint32_t i = 0u; i < LW_EXT_MAX_HOSTS; i++) {
        lw_ext_host_slot_t *slot = &g_ext_hosts[i];
        if (!slot->in_use) {
            slot->generation = lw_ext_next_generation(slot->generation);
            slot->in_use = true;
            slot->provider_kind = provider_kind;
            slot->state = (uint8_t)LW_EXT_STATE_READY;
            slot->failure_count = 0u;
            slot->cooldown_until_ms = 0u;
            slot->rings = rings;
            handle = lw_ext_encode_handle(i, slot->generation);
            rings = NULL;
            break;
        }
    }
    lw_ext_unlock();

    if (rings != NULL) {
        free(rings);
    }
    return handle;
}

int32_t lw_ext_host_destroy(int32_t handle) {
    lw_ext_host_rings_t *rings_to_free = NULL;

    lw_ext_lock();
    lw_ext_host_slot_t *slot = lw_ext_resolve_locked(handle);
    if (slot == NULL) {
        lw_ext_unlock();
        return LW_EXT_ERR_INVALID_HANDLE;
    }

    rings_to_free = slot->rings;
    slot->in_use = false;
    slot->provider_kind = 0u;
    slot->state = (uint8_t)LW_EXT_STATE_STOPPED;
    slot->failure_count = 0u;
    slot->cooldown_until_ms = 0u;
    slot->rings = NULL;
    lw_ext_unlock();

    if (rings_to_free != NULL) {
        free(rings_to_free);
    }
    return LW_EXT_OK;
}

int32_t lw_ext_host_push_outbound(int32_t handle, const uint8_t *data, uint32_t len) {
    lw_ext_lock();
    lw_ext_host_slot_t *slot = lw_ext_resolve_locked(handle);
    if (slot == NULL) {
        lw_ext_unlock();
        return LW_EXT_ERR_INVALID_HANDLE;
    }
    if (slot->state == (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN ||
        slot->state == (uint8_t)LW_EXT_STATE_STOPPED) {
        lw_ext_unlock();
        return LW_EXT_ERR_CIRCUIT_OPEN;
    }
    int32_t rc = lw_ext_ring_push(&slot->rings->outbound, data, len);
    lw_ext_unlock();
    return rc;
}

int32_t lw_ext_host_pop_outbound(
    int32_t handle,
    uint8_t *out_buf,
    uint32_t out_cap,
    uint32_t *out_len
) {
    lw_ext_lock();
    lw_ext_host_slot_t *slot = lw_ext_resolve_locked(handle);
    if (slot == NULL) {
        lw_ext_unlock();
        return LW_EXT_ERR_INVALID_HANDLE;
    }
    int32_t rc = lw_ext_ring_pop(&slot->rings->outbound, out_buf, out_cap, out_len);
    lw_ext_unlock();
    return rc;
}

int32_t lw_ext_host_push_inbound(int32_t handle, const uint8_t *data, uint32_t len) {
    lw_ext_lock();
    lw_ext_host_slot_t *slot = lw_ext_resolve_locked(handle);
    if (slot == NULL) {
        lw_ext_unlock();
        return LW_EXT_ERR_INVALID_HANDLE;
    }
    if (slot->state == (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN ||
        slot->state == (uint8_t)LW_EXT_STATE_STOPPED) {
        lw_ext_unlock();
        return LW_EXT_ERR_CIRCUIT_OPEN;
    }
    int32_t rc = lw_ext_ring_push(&slot->rings->inbound, data, len);
    lw_ext_unlock();
    return rc;
}

int32_t lw_ext_host_pop_inbound(
    int32_t handle,
    uint8_t *out_buf,
    uint32_t out_cap,
    uint32_t *out_len
) {
    lw_ext_lock();
    lw_ext_host_slot_t *slot = lw_ext_resolve_locked(handle);
    if (slot == NULL) {
        lw_ext_unlock();
        return LW_EXT_ERR_INVALID_HANDLE;
    }
    int32_t rc = lw_ext_ring_pop(&slot->rings->inbound, out_buf, out_cap, out_len);
    lw_ext_unlock();
    return rc;
}

int32_t lw_ext_host_record_failure(int32_t handle, uint64_t now_ms) {
    lw_ext_lock();
    lw_ext_host_slot_t *slot = lw_ext_resolve_locked(handle);
    if (slot == NULL) {
        lw_ext_unlock();
        return LW_EXT_ERR_INVALID_HANDLE;
    }

    if (slot->state == (uint8_t)LW_EXT_STATE_STOPPED) {
        lw_ext_unlock();
        return (int32_t)LW_EXT_STATE_STOPPED;
    }

    if (slot->failure_count < UINT32_MAX) {
        slot->failure_count++;
    }
    if (slot->failure_count >= LW_EXT_CIRCUIT_FAIL_THRESHOLD) {
        slot->state = (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN;
        if (now_ms > UINT64_MAX - (uint64_t)LW_EXT_CIRCUIT_COOLDOWN_MS) {
            slot->cooldown_until_ms = UINT64_MAX;
        } else {
            slot->cooldown_until_ms = now_ms + (uint64_t)LW_EXT_CIRCUIT_COOLDOWN_MS;
        }
    }

    int32_t state = (int32_t)slot->state;
    lw_ext_unlock();
    return state;
}

int32_t lw_ext_host_is_healthy(int32_t handle, uint64_t now_ms) {
    lw_ext_lock();
    lw_ext_host_slot_t *slot = lw_ext_resolve_locked(handle);
    if (slot == NULL) {
        lw_ext_unlock();
        return LW_EXT_ERR_INVALID_HANDLE;
    }

    if (slot->state == (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN) {
        if (now_ms >= slot->cooldown_until_ms) {
            slot->state = (uint8_t)LW_EXT_STATE_READY;
            slot->failure_count = 0u;
            slot->cooldown_until_ms = 0u;
        } else {
            lw_ext_unlock();
            return 0;
        }
    }

    int32_t healthy = (slot->state == (uint8_t)LW_EXT_STATE_READY) ? 1 : 0;
    lw_ext_unlock();
    return healthy;
}

int32_t lw_ext_host_set_state(int32_t handle, uint8_t state) {
    if (state > (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN) {
        return LW_EXT_ERR_INVALID_ARG;
    }

    lw_ext_lock();
    lw_ext_host_slot_t *slot = lw_ext_resolve_locked(handle);
    if (slot == NULL) {
        lw_ext_unlock();
        return LW_EXT_ERR_INVALID_HANDLE;
    }

    slot->state = state;
    if (state == (uint8_t)LW_EXT_STATE_READY || state == (uint8_t)LW_EXT_STATE_STOPPED) {
        slot->failure_count = 0u;
        slot->cooldown_until_ms = 0u;
    } else if (state == (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN) {
        if (slot->cooldown_until_ms == 0u) {
            slot->cooldown_until_ms = (uint64_t)LW_EXT_CIRCUIT_COOLDOWN_MS;
        }
    }
    lw_ext_unlock();
    return LW_EXT_OK;
}

int32_t lw_ext_host_get_state(int32_t handle) {
    lw_ext_lock();
    lw_ext_host_slot_t *slot = lw_ext_resolve_locked(handle);
    if (slot == NULL) {
        lw_ext_unlock();
        return LW_EXT_ERR_INVALID_HANDLE;
    }

    int32_t state = (int32_t)slot->state;
    lw_ext_unlock();
    return state;
}

int32_t lw_ext_host_record_success(int32_t handle) {
    lw_ext_lock();
    lw_ext_host_slot_t *slot = lw_ext_resolve_locked(handle);
    if (slot == NULL) {
        lw_ext_unlock();
        return LW_EXT_ERR_INVALID_HANDLE;
    }

    slot->failure_count = 0u;
    slot->cooldown_until_ms = 0u;
    slot->state = (uint8_t)LW_EXT_STATE_READY;
    lw_ext_unlock();
    return LW_EXT_OK;
}
