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
#define LW_EXT_MAX_CMDLINE_BYTES      4096u
#define LW_EXT_MAX_WORKDIR_BYTES      1024u
#define LW_EXT_MAX_ARGV               64u

/* Active host transport kind */
typedef enum {
    LW_EXT_TRANSPORT_NONE  = 0,
    LW_EXT_TRANSPORT_STDIO = 1,
    LW_EXT_TRANSPORT_TCP   = 2
} lw_ext_transport_t;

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
#define LW_EXT_ERR_SPAWN_FAILED     -10
#define LW_EXT_ERR_IO               -11
#define LW_EXT_ERR_NOT_RUNNING      -12
#define LW_EXT_ERR_ALREADY_RUNNING  -13
#define LW_EXT_ERR_EOF              -14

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

/*
 * Spawns an out-of-process extension host using binary stdin/stdout pipes.
 * `workdir` may be NULL or empty ("") to inherit the current working directory.
 * Rejects empty, oversized, or control-character command lines fail-closed.
 * Returns LW_EXT_OK on success, or a negative LW_EXT_ERR_* code.
 */
int32_t lw_ext_host_spawn_stdio(
    int32_t handle,
    const char *cmdline,
    const char *workdir
);

/*
 * Explicit byte-length variant of lw_ext_host_spawn_stdio for FFI callers
 * (rejects embedded NUL bytes; exact const uint8_t* ABI match for Goose).
 */
int32_t lw_ext_host_spawn_stdio_bytes(
    int32_t handle,
    const uint8_t *cmdline,
    uint32_t cmdline_len,
    const uint8_t *workdir,
    uint32_t workdir_len
);

/*
 * Connects the host session to an IPv4 loopback (127.0.0.1) TCP sidecar port
 * in non-blocking mode using the same ABI v1 <I framed binary protocol.
 * Rejects port 0 with LW_EXT_ERR_INVALID_ARG.
 */
int32_t lw_ext_host_connect_tcp(int32_t handle, uint16_t port);

/*
 * Non-blocking ABI v1 <I (uint32_le, 1..16384 B) I/O pump:
 * - Writes up to max_frames queued outbound frames prefixed with 4-byte LE len.
 * - Reads up to max_frames available inbound frames into the inbound ring.
 * - Rejects len == 0, len > 16384, or trailing '\n' inside frame with
 *   LW_EXT_ERR_INVALID_ARG / LW_EXT_ERR_FRAME_TOO_LARGE, closing the transport
 *   and recording the error cleanly.
 * Returns total frames transferred (>= 0) on success, or negative LW_EXT_ERR_*.
 */
int32_t lw_ext_host_poll_io(int32_t handle, uint32_t max_frames);

/*
 * Checks whether the host's attached subprocess or TCP socket is alive.
 * Returns 1 if running/connected, 0 if exited/not attached, or negative error.
 */
int32_t lw_ext_host_is_alive(int32_t handle);

/*
 * Stops the host's attached subprocess or TCP transport (closes stdin EOF,
 * terminates if still alive, closes handles / reaps POSIX child zombie).
 * Idempotent when no process is active; also invoked by lw_ext_host_destroy().
 */
int32_t lw_ext_host_stop_process(int32_t handle);

/*
 * Inspects the last recorded transport/framing error (LW_EXT_*) or active
 * lw_ext_transport_t kind for the given host handle.
 */
int32_t lw_ext_host_last_error(int32_t handle);
int32_t lw_ext_host_transport_kind(int32_t handle);

/*
 * Validates a raw ABI v1 <I length-prefixed wire buffer (1..16384 B, no
 * trailing '\n'). On LW_EXT_OK or LW_EXT_ERR_BUFFER_TOO_SMALL (truncated body),
 * *out_payload_len receives the decoded header length.
 */
int32_t lw_ext_validate_wire_frame(
    const uint8_t *wire,
    uint32_t wire_len,
    uint32_t *out_payload_len
);

#ifdef __cplusplus
}
#endif

#endif /* LW_EXT_BRIDGE_H */
