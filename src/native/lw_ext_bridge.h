/*
 * LivingWorld Native C99 Extension IPC Bridge (lw_ext_bridge.h)
 *
 * Zero-overhead-when-disabled, bounded C99 host session table and
 * length-prefixed frame ring buffer foundation for supervised out-of-process
 * extension runtime hosts (JVM, PHP, Python, Go, C++, JS).
 *
 * Contract:
 * - Opaque generation-tagged int32_t handles only (never expose internal pointers).
 * - Zero dynamic allocation when no extension hosts are created.
 * - Strict frame size and ring capacity bounds on every push/pop.
 * - Deterministic per-host circuit breaker with cooldown auto-recovery.
 */

#ifndef LW_EXT_BRIDGE_H
#define LW_EXT_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ABI & bounded capacity constants */
#define LW_EXT_ABI_VERSION            1u
#define LW_EXT_MAX_HOSTS              16u
#define LW_EXT_RING_CAP               64u
#define LW_EXT_MAX_FRAME_BYTES        16384u
#define LW_EXT_FRAME_HEADER_BYTES     4u
#define LW_EXT_CIRCUIT_FAIL_THRESHOLD 3u
#define LW_EXT_CIRCUIT_COOLDOWN_MS    30000u

/* Host lifecycle & circuit-breaker states */
typedef enum {
    LW_EXT_STATE_STOPPED      = 0,
    LW_EXT_STATE_STARTING     = 1,
    LW_EXT_STATE_READY        = 2,
    LW_EXT_STATE_CIRCUIT_OPEN = 3
} lw_ext_host_state_t;

/* Status / error codes (0 = success, negative = error) */
#define LW_EXT_OK                     0
#define LW_EXT_ERR_INVALID_ARG       -1
#define LW_EXT_ERR_INVALID_HANDLE    -2
#define LW_EXT_ERR_HOST_TABLE_FULL   -3
#define LW_EXT_ERR_OUT_OF_MEMORY     -4
#define LW_EXT_ERR_RING_FULL         -5
#define LW_EXT_ERR_RING_EMPTY        -6
#define LW_EXT_ERR_FRAME_TOO_LARGE   -7
#define LW_EXT_ERR_BUFFER_TOO_SMALL  -8
#define LW_EXT_ERR_CIRCUIT_OPEN      -9

/* Returns LW_EXT_ABI_VERSION (1). */
uint32_t lw_ext_abi_version(void);

/*
 * Allocates an opaque host session slot and initializes its bounded
 * inbound/outbound length-prefixed frame ring buffers.
 * Returns a positive opaque handle (> 0) on success, or a negative LW_EXT_ERR_* code.
 */
int32_t lw_ext_host_create(uint8_t provider_kind);

/*
 * Destroys a host session, frees its ring buffers, and invalidates the handle.
 * Returns LW_EXT_OK on success, or LW_EXT_ERR_INVALID_HANDLE.
 */
int32_t lw_ext_host_destroy(int32_t handle);

/*
 * Pushes a length-prefixed frame onto the host's outbound ring buffer.
 * Returns LW_EXT_OK on success, or a negative LW_EXT_ERR_* code.
 */
int32_t lw_ext_host_push_outbound(
    int32_t handle,
    const uint8_t *data,
    uint32_t len
);

/*
 * Pops the oldest length-prefixed frame from the host's outbound ring buffer.
 * On LW_EXT_ERR_BUFFER_TOO_SMALL, *out_len receives the required payload length
 * and the frame remains queued.
 */
int32_t lw_ext_host_pop_outbound(
    int32_t handle,
    uint8_t *out_buf,
    uint32_t out_cap,
    uint32_t *out_len
);

/*
 * Pushes a length-prefixed frame onto the host's inbound ring buffer.
 * Returns LW_EXT_OK on success, or a negative LW_EXT_ERR_* code.
 */
int32_t lw_ext_host_push_inbound(
    int32_t handle,
    const uint8_t *data,
    uint32_t len
);

/*
 * Pops the oldest length-prefixed frame from the host's inbound ring buffer.
 * On LW_EXT_ERR_BUFFER_TOO_SMALL, *out_len receives the required payload length
 * and the frame remains queued.
 */
int32_t lw_ext_host_pop_inbound(
    int32_t handle,
    uint8_t *out_buf,
    uint32_t out_cap,
    uint32_t *out_len
);

/*
 * Records a host failure at now_ms. When consecutive failures reach
 * LW_EXT_CIRCUIT_FAIL_THRESHOLD, transitions state to LW_EXT_STATE_CIRCUIT_OPEN
 * with cooldown_until_ms = now_ms + LW_EXT_CIRCUIT_COOLDOWN_MS (saturating).
 * Returns the resulting lw_ext_host_state_t (>= 0) on success, or negative error.
 */
int32_t lw_ext_host_record_failure(int32_t handle, uint64_t now_ms);

/*
 * Checks whether the host is healthy at now_ms.
 * If state is LW_EXT_STATE_CIRCUIT_OPEN and now_ms >= cooldown_until_ms,
 * automatically transitions the host back to LW_EXT_STATE_READY and resets
 * the failure counter.
 * Returns 1 if healthy, 0 if unhealthy/open/stopped, or negative error for invalid handle.
 */
int32_t lw_ext_host_is_healthy(int32_t handle, uint64_t now_ms);

/*
 * Optional lifecycle helpers: update or inspect state and clear failure counts.
 */
int32_t lw_ext_host_set_state(int32_t handle, uint8_t state);
int32_t lw_ext_host_get_state(int32_t handle);
int32_t lw_ext_host_record_success(int32_t handle);

#ifdef __cplusplus
}
#endif

#endif /* LW_EXT_BRIDGE_H */
