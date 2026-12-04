/*
 * Native C99 Unit Tests for LivingWorld Extension IPC Bridge (lw_ext_bridge.c)
 *
 * Covers:
 *  1. Handle open/close & stale generation (ABA) rejection
 *  2. 64-slot ring buffer push/pop FIFO & full backpressure (outbound + inbound)
 *  3. >16 KiB frame rejection & exact 16 KiB boundary acceptance
 *  4. 3 consecutive failures tripping circuit breaker & cooldown recovery
 */

#include "lw_ext_bridge.h"

#include <stdint.h>
#include <stdio.h>
#include <string.h>

static int g_failures = 0;

#define CHECK(cond, msg)                                                       \
    do {                                                                       \
        if (!(cond)) {                                                         \
            fprintf(stderr, "[FAIL] %s (line %d)\n", (msg), __LINE__);         \
            g_failures++;                                                      \
        }                                                                      \
    } while (0)

static void test_handle_lifecycle_and_stale_generation(void) {
    CHECK(lw_ext_abi_version() == LW_EXT_ABI_VERSION, "abi version matches 1");

    int32_t h1 = lw_ext_host_create(1u);
    CHECK(h1 > 0, "first handle created");
    CHECK(lw_ext_host_get_state(h1) == LW_EXT_STATE_READY, "new host is READY");
    CHECK(lw_ext_host_is_healthy(h1, 0u) == 1, "new host is healthy");

    CHECK(lw_ext_host_destroy(h1) == LW_EXT_OK, "destroy h1 succeeds");
    CHECK(lw_ext_host_destroy(h1) == LW_EXT_ERR_INVALID_HANDLE,
          "double destroy rejects stale handle");
    CHECK(lw_ext_host_get_state(h1) == LW_EXT_ERR_INVALID_HANDLE,
          "get_state rejects destroyed handle");
    CHECK(lw_ext_host_is_healthy(h1, 0u) == LW_EXT_ERR_INVALID_HANDLE,
          "is_healthy rejects destroyed handle");

    int32_t h2 = lw_ext_host_create(2u);
    CHECK(h2 > 0, "second handle created");
    CHECK(h2 != h1, "reused slot increments generation (no ABA)");

    uint8_t payload[4] = {1u, 2u, 3u, 4u};
    CHECK(lw_ext_host_push_outbound(h1, payload, 4u) == LW_EXT_ERR_INVALID_HANDLE,
          "stale generation rejected on push_outbound");
    CHECK(lw_ext_host_push_inbound(h1, payload, 4u) == LW_EXT_ERR_INVALID_HANDLE,
          "stale generation rejected on push_inbound");
    CHECK(lw_ext_host_record_failure(h1, 100u) == LW_EXT_ERR_INVALID_HANDLE,
          "stale generation rejected on record_failure");

    CHECK(lw_ext_host_destroy(h2) == LW_EXT_OK, "destroy h2 succeeds");
}

static void test_ring_buffer_fifo_and_backpressure(void) {
    int32_t h = lw_ext_host_create(3u);
    CHECK(h > 0, "ring test host created");

    uint8_t msg[8];
    uint8_t out[16];
    uint32_t out_len = 0u;

    CHECK(lw_ext_host_pop_outbound(h, out, sizeof(out), &out_len) ==
              LW_EXT_ERR_RING_EMPTY,
          "empty outbound ring returns RING_EMPTY");
    CHECK(lw_ext_host_pop_inbound(h, out, sizeof(out), &out_len) ==
              LW_EXT_ERR_RING_EMPTY,
          "empty inbound ring returns RING_EMPTY");

    for (uint32_t i = 0u; i < LW_EXT_RING_CAP; i++) {
        msg[0] = (uint8_t)i;
        msg[1] = (uint8_t)(i ^ 0x5Au);
        CHECK(lw_ext_host_push_outbound(h, msg, 2u) == LW_EXT_OK,
              "outbound push within 64-slot cap succeeds");
    }
    msg[0] = 0xFFu;
    msg[1] = 0xEEu;
    CHECK(lw_ext_host_push_outbound(h, msg, 2u) == LW_EXT_ERR_RING_FULL,
          "65th outbound push returns RING_FULL");

    out_len = 0u;
    CHECK(lw_ext_host_pop_outbound(h, out, 1u, &out_len) ==
              LW_EXT_ERR_BUFFER_TOO_SMALL,
          "small buffer returns BUFFER_TOO_SMALL");
    CHECK(out_len == 2u, "small buffer sets required out_len");

    for (uint32_t i = 0u; i < LW_EXT_RING_CAP; i++) {
        out_len = 0u;
        int32_t rc = lw_ext_host_pop_outbound(h, out, sizeof(out), &out_len);
        CHECK(rc == LW_EXT_OK, "outbound pop succeeds");
        CHECK(out_len == 2u && out[0] == (uint8_t)i &&
                  out[1] == (uint8_t)(i ^ 0x5Au),
              "outbound FIFO payload matches");
    }
    CHECK(lw_ext_host_pop_outbound(h, out, sizeof(out), &out_len) ==
              LW_EXT_ERR_RING_EMPTY,
          "outbound ring empty after draining 64 frames");

    for (uint32_t i = 0u; i < LW_EXT_RING_CAP; i++) {
        msg[0] = (uint8_t)(0x80u + i);
        CHECK(lw_ext_host_push_inbound(h, msg, 1u) == LW_EXT_OK,
              "inbound push within 64-slot cap succeeds");
    }
    CHECK(lw_ext_host_push_inbound(h, msg, 1u) == LW_EXT_ERR_RING_FULL,
          "65th inbound push returns RING_FULL");
    for (uint32_t i = 0u; i < LW_EXT_RING_CAP; i++) {
        out_len = 0u;
        CHECK(lw_ext_host_pop_inbound(h, out, sizeof(out), &out_len) == LW_EXT_OK,
              "inbound pop succeeds");
        CHECK(out_len == 1u && out[0] == (uint8_t)(0x80u + i),
              "inbound FIFO payload matches");
    }

    CHECK(lw_ext_host_destroy(h) == LW_EXT_OK, "destroy ring host succeeds");
}

static void test_max_frame_size_enforcement(void) {
    static uint8_t big_buf[LW_EXT_MAX_FRAME_BYTES + 1u];
    static uint8_t rx_buf[LW_EXT_MAX_FRAME_BYTES];
    uint32_t out_len = 0u;

    memset(big_buf, 0xA5, sizeof(big_buf));
    big_buf[0] = 0x11u;
    big_buf[LW_EXT_MAX_FRAME_BYTES - 1u] = 0x22u;

    int32_t h = lw_ext_host_create(4u);
    CHECK(h > 0, "frame-size host created");

    CHECK(lw_ext_host_push_outbound(h, big_buf, LW_EXT_MAX_FRAME_BYTES + 1u) ==
              LW_EXT_ERR_FRAME_TOO_LARGE,
          "outbound rejects >16 KiB frame");
    CHECK(lw_ext_host_push_inbound(h, big_buf, LW_EXT_MAX_FRAME_BYTES + 1u) ==
              LW_EXT_ERR_FRAME_TOO_LARGE,
          "inbound rejects >16 KiB frame");

    CHECK(lw_ext_host_push_outbound(h, big_buf, LW_EXT_MAX_FRAME_BYTES) ==
              LW_EXT_OK,
          "outbound accepts exact 16 KiB frame");
    CHECK(lw_ext_host_pop_outbound(h, rx_buf, LW_EXT_MAX_FRAME_BYTES, &out_len) ==
              LW_EXT_OK,
          "outbound pops exact 16 KiB frame");
    CHECK(out_len == LW_EXT_MAX_FRAME_BYTES &&
              rx_buf[0] == 0x11u &&
              rx_buf[LW_EXT_MAX_FRAME_BYTES - 1u] == 0x22u,
          "exact 16 KiB payload preserved");

    CHECK(lw_ext_host_destroy(h) == LW_EXT_OK, "destroy frame-size host");
}

static void test_circuit_breaker_and_cooldown(void) {
    int32_t h = lw_ext_host_create(5u);
    CHECK(h > 0, "circuit-breaker host created");

    CHECK(lw_ext_host_record_failure(h, 100u) == LW_EXT_STATE_READY,
          "1st failure keeps READY");
    CHECK(lw_ext_host_record_failure(h, 200u) == LW_EXT_STATE_READY,
          "2nd failure keeps READY");
    CHECK(lw_ext_host_record_success(h) == LW_EXT_OK,
          "record_success resets failure counter");

    CHECK(lw_ext_host_record_failure(h, 1000u) == LW_EXT_STATE_READY,
          "streak failure 1/3 stays READY");
    CHECK(lw_ext_host_record_failure(h, 1010u) == LW_EXT_STATE_READY,
          "streak failure 2/3 stays READY");
    CHECK(lw_ext_host_record_failure(h, 1020u) == LW_EXT_STATE_CIRCUIT_OPEN,
          "streak failure 3/3 opens circuit breaker");

    CHECK(lw_ext_host_get_state(h) == LW_EXT_STATE_CIRCUIT_OPEN,
          "state is CIRCUIT_OPEN");
    uint8_t blocked_payload[2] = {0x12u, 0x34u};
    CHECK(lw_ext_host_push_outbound(h, blocked_payload, 2u) == LW_EXT_ERR_CIRCUIT_OPEN,
          "push_outbound rejects CIRCUIT_OPEN with LW_EXT_ERR_CIRCUIT_OPEN");
    CHECK(lw_ext_host_push_inbound(h, blocked_payload, 2u) == LW_EXT_ERR_CIRCUIT_OPEN,
          "push_inbound rejects CIRCUIT_OPEN with LW_EXT_ERR_CIRCUIT_OPEN");
    CHECK(lw_ext_host_is_healthy(h, 1020u + LW_EXT_CIRCUIT_COOLDOWN_MS - 1u) == 0,
          "unhealthy before cooldown expires");
    CHECK(lw_ext_host_get_state(h) == LW_EXT_STATE_CIRCUIT_OPEN,
          "state remains CIRCUIT_OPEN before cooldown expires");

    CHECK(lw_ext_host_is_healthy(h, 1020u + LW_EXT_CIRCUIT_COOLDOWN_MS) == 1,
          "healthy once cooldown elapses");
    CHECK(lw_ext_host_get_state(h) == LW_EXT_STATE_READY,
          "state auto-recovered to READY");
    CHECK(lw_ext_host_push_outbound(h, blocked_payload, 2u) == LW_EXT_OK,
          "push_outbound succeeds after cooldown recovery");
    CHECK(lw_ext_host_record_failure(h, 50000u) == LW_EXT_STATE_READY,
          "failure counter reset after cooldown recovery");

    /* set_state(CIRCUIT_OPEN) arms cooldown_until_ms so it stays open until cooldown elapses */
    CHECK(lw_ext_host_set_state(h, (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN) == LW_EXT_OK,
          "set_state(CIRCUIT_OPEN) succeeds");
    CHECK(lw_ext_host_is_healthy(h, 0u) == 0,
          "set_state(CIRCUIT_OPEN) is unhealthy at t=0");
    CHECK(lw_ext_host_is_healthy(h, LW_EXT_CIRCUIT_COOLDOWN_MS - 1u) == 0,
          "set_state(CIRCUIT_OPEN) stays unhealthy before cooldown");
    CHECK(lw_ext_host_push_outbound(h, blocked_payload, 2u) == LW_EXT_ERR_CIRCUIT_OPEN,
          "push_outbound blocked after set_state(CIRCUIT_OPEN)");
    CHECK(lw_ext_host_is_healthy(h, LW_EXT_CIRCUIT_COOLDOWN_MS) == 1,
          "set_state(CIRCUIT_OPEN) recovers once cooldown elapses");

    /* STOPPED host fails closed on push and does not transition on record_failure */
    CHECK(lw_ext_host_set_state(h, (uint8_t)LW_EXT_STATE_STOPPED) == LW_EXT_OK,
          "set_state(STOPPED) succeeds");
    CHECK(lw_ext_host_push_outbound(h, blocked_payload, 2u) == LW_EXT_ERR_CIRCUIT_OPEN,
          "push_outbound fails closed on STOPPED host");
    CHECK(lw_ext_host_push_inbound(h, blocked_payload, 2u) == LW_EXT_ERR_CIRCUIT_OPEN,
          "push_inbound fails closed on STOPPED host");
    for (int i = 0; i < 5; i++) {
        CHECK(lw_ext_host_record_failure(h, (uint64_t)(60000 + i)) == LW_EXT_STATE_STOPPED,
              "record_failure on STOPPED host remains STOPPED");
    }
    CHECK(lw_ext_host_get_state(h) == LW_EXT_STATE_STOPPED,
          "STOPPED host never transitions to CIRCUIT_OPEN/READY on failures");

    CHECK(lw_ext_host_destroy(h) == LW_EXT_OK, "destroy circuit host");
}

int main(void) {
    test_handle_lifecycle_and_stale_generation();
    test_ring_buffer_fifo_and_backpressure();
    test_max_frame_size_enforcement();
    test_circuit_breaker_and_cooldown();

    if (g_failures != 0) {
        fprintf(stderr, "[FAIL] test_lw_ext_bridge: %d failure(s)\n", g_failures);
        return 1;
    }
    printf("[PASS] test_lw_ext_bridge (all 4 C99 bridge test suites passed)\n");
    return 0;
}
