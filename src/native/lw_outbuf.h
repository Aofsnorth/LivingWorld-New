/*
 * Shared inflate output buffer ABI (PF08-01 fix).
 * Prevents struct size mismatch (24B vs 32B) between lw_net.c and lw_png.c.
 */
#ifndef LW_OUTBUF_H
#define LW_OUTBUF_H

#include <stdbool.h>
#include <stdint.h>

typedef struct {
    uint8_t *data;
    int64_t len;
    int64_t cap;
    int64_t max_out;
} lw_outbuf;

extern bool lw_inflate_raw_buf(const uint8_t *src, int64_t src_len, int64_t max_out,
                               lw_outbuf *ob, int64_t *out_consumed);

#endif /* LW_OUTBUF_H */
