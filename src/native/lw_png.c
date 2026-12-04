/*
 * LivingWorld Native C99 Shim - Minimal RGBA8888 PNG Codec (lw_png.c)
 *
 * Extracted from lw_net.c (ADR-0006). Uses Adler-32 and zlib inflate from lw_net.c.
 */

#include "goose.h"
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_sl_u8;

typedef struct {
    uint8_t *data;
    int64_t len;
    int64_t cap;
} lw_outbuf;

extern uint32_t lw_adler32(lw_sl_u8 data);
extern bool lw_inflate_raw_buf(const uint8_t *src, int64_t src_len, int64_t max_out,
                               lw_outbuf *ob, int64_t *out_consumed);

/* ==================== PNG Encoder (RGBA8888 <= 64x64) ==================== */

static void lw_png_put_u32be(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)((v >> 24) & 0xFFu);
    p[1] = (uint8_t)((v >> 16) & 0xFFu);
    p[2] = (uint8_t)((v >> 8) & 0xFFu);
    p[3] = (uint8_t)(v & 0xFFu);
}

static uint32_t lw_crc32_chunk(const uint8_t type[4], const uint8_t *body, int64_t len) {
    uint32_t crc = 0xFFFFFFFFu;
    for (int i = 0; i < 4; i++) {
        crc ^= type[i];
        for (int k = 0; k < 8; k++) crc = (crc >> 1) ^ (0xEDB88320u & (0u - (crc & 1u)));
    }
    for (int64_t i = 0; i < len; i++) {
        crc ^= body[i];
        for (int k = 0; k < 8; k++) crc = (crc >> 1) ^ (0xEDB88320u & (0u - (crc & 1u)));
    }
    return ~crc;
}

/* Encode an RGBA8888 image (up to 64x64 for skins) into a standard valid PNG byte stream. */
bool lw_png_encode_rgba(lw_sl_u8 rgba, int32_t width, int32_t height, gs_rref out) {
    if (width <= 0 || height <= 0 || width > 64 || height > 64) return false;
    if (rgba.len != (int64_t)width * (int64_t)height * 4) return false;

    static const uint8_t sig[8] = { 137, 80, 78, 71, 13, 10, 26, 10 };
    gs_bld_append(out, sig, 8);

    /* IHDR */
    uint8_t ihdr[13];
    lw_png_put_u32be(ihdr + 0, (uint32_t)width);
    lw_png_put_u32be(ihdr + 4, (uint32_t)height);
    ihdr[8] = 8;  /* bit depth */
    ihdr[9] = 6;  /* color type RGBA */
    ihdr[10] = 0; /* compression */
    ihdr[11] = 0; /* filter */
    ihdr[12] = 0; /* interlace */
    uint8_t ihdr_hdr[8];
    lw_png_put_u32be(ihdr_hdr, 13);
    memcpy(ihdr_hdr + 4, "IHDR", 4);
    gs_bld_append(out, ihdr_hdr, 8);
    gs_bld_append(out, ihdr, 13);
    uint8_t crc_buf[4];
    lw_png_put_u32be(crc_buf, lw_crc32_chunk((const uint8_t *)"IHDR", ihdr, 13));
    gs_bld_append(out, crc_buf, 4);

    /* Filtered scanlines (filter=0 per row) -> zlib stored stream (max 64*(1+256)=16448 bytes) */
    uint8_t raw[16448];
    int64_t rpos = 0;
    int64_t row_bytes = (int64_t)width * 4;
    for (int32_t y = 0; y < height; y++) {
        raw[rpos++] = 0;
        memcpy(raw + rpos, rgba.data + (int64_t)y * row_bytes, (size_t)row_bytes);
        rpos += row_bytes;
    }

    /* Build IDAT body into stack buffer (zlib header 2 + block header 5 + raw + adler 4) */
    uint8_t idat[16500];
    int64_t ipos = 0;
    idat[ipos++] = 0x78;
    idat[ipos++] = 0x01;
    idat[ipos++] = 0x01; /* final stored block */
    uint16_t blk = (uint16_t)rpos;
    uint16_t nlen = (uint16_t)(~blk);
    idat[ipos++] = (uint8_t)(blk & 0xFFu);
    idat[ipos++] = (uint8_t)((blk >> 8) & 0xFFu);
    idat[ipos++] = (uint8_t)(nlen & 0xFFu);
    idat[ipos++] = (uint8_t)((nlen >> 8) & 0xFFu);
    memcpy(idat + ipos, raw, (size_t)rpos);
    ipos += rpos;
    lw_sl_u8 raw_sl = { raw, rpos };
    uint32_t adler = lw_adler32(raw_sl);
    lw_png_put_u32be(idat + ipos, adler);
    ipos += 4;

    uint8_t idat_hdr[8];
    lw_png_put_u32be(idat_hdr, (uint32_t)ipos);
    memcpy(idat_hdr + 4, "IDAT", 4);
    gs_bld_append(out, idat_hdr, 8);
    gs_bld_append(out, idat, (size_t)ipos);
    lw_png_put_u32be(crc_buf, lw_crc32_chunk((const uint8_t *)"IDAT", idat, ipos));
    gs_bld_append(out, crc_buf, 4);

    /* IEND */
    static const uint8_t iend[12] = { 0, 0, 0, 0, 'I', 'E', 'N', 'D', 0xAE, 0x42, 0x60, 0x82 };
    gs_bld_append(out, iend, 12);
    return true;
}

static uint32_t lw_png_get_u32be(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static uint8_t lw_paeth(uint8_t a, uint8_t b, uint8_t c) {
    int p = (int)a + (int)b - (int)c;
    int pa = p - (int)a; if (pa < 0) pa = -pa;
    int pb = p - (int)b; if (pb < 0) pb = -pb;
    int pc = p - (int)c; if (pc < 0) pc = -pc;
    if (pa <= pb && pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
}

/* Decode an 8-bit non-interlaced PNG (e.g. Mojang 64x64, 64x32, or 128x128 skin) into RGBA bytes.
 * Legacy 64x32 skins are padded to 64x64 with transparent lower rows for Bedrock compatibility.
 * Returns ((int64_t)width << 32) | height on success, or 0 on error. */
int64_t lw_png_decode_rgba(lw_sl_u8 png, gs_rref out_rgba) {
    static const uint8_t sig[8] = { 137, 80, 78, 71, 13, 10, 26, 10 };
    if (png.len < 33 || memcmp(png.data, sig, 8) != 0) return 0;

    uint32_t width = 0, height = 0;
    uint8_t bit_depth = 0, color_type = 0, interlace = 0;
    uint8_t palette[256 * 3];
    uint8_t trns[256];
    int pal_entries = 0;
    memset(palette, 0, sizeof(palette));
    memset(trns, 255, sizeof(trns));

    uint8_t *idat_buf = NULL;
    int64_t idat_len = 0, idat_cap = 0;

    int64_t pos = 8;
    while (pos + 12 <= png.len) {
        uint32_t clen = lw_png_get_u32be(png.data + pos);
        const uint8_t *ctype = png.data + pos + 4;
        if (pos + 12 + (int64_t)clen > png.len) { free(idat_buf); return 0; }
        const uint8_t *cdata = png.data + pos + 8;

        if (memcmp(ctype, "IHDR", 4) == 0 && clen == 13) {
            width = lw_png_get_u32be(cdata + 0);
            height = lw_png_get_u32be(cdata + 4);
            bit_depth = cdata[8];
            color_type = cdata[9];
            interlace = cdata[12];
        } else if (memcmp(ctype, "PLTE", 4) == 0 && clen >= 3) {
            pal_entries = (int)(clen / 3);
            if (pal_entries > 256) pal_entries = 256;
            memcpy(palette, cdata, (size_t)(pal_entries * 3));
        } else if (memcmp(ctype, "tRNS", 4) == 0 && color_type == 3) {
            int n = (int)clen;
            if (n > 256) n = 256;
            memcpy(trns, cdata, (size_t)n);
        } else if (memcmp(ctype, "IDAT", 4) == 0 && clen > 0) {
            if (idat_len + (int64_t)clen > 524288) { free(idat_buf); return 0; }
            if (idat_len + (int64_t)clen > idat_cap) {
                int64_t ncap = idat_cap ? idat_cap * 2 : 16384;
                while (ncap < idat_len + (int64_t)clen) ncap *= 2;
                uint8_t *nb = (uint8_t *)realloc(idat_buf, (size_t)ncap);
                if (!nb) { free(idat_buf); return 0; }
                idat_buf = nb;
                idat_cap = ncap;
            }
            memcpy(idat_buf + idat_len, cdata, clen);
            idat_len += (int64_t)clen;
        } else if (memcmp(ctype, "IEND", 4) == 0) {
            break;
        }
        pos += 12 + (int64_t)clen;
    }

    if (width == 0 || height == 0 || width > 256 || height > 256 || bit_depth != 8 || interlace != 0 || idat_len < 6) {
        free(idat_buf);
        return 0;
    }
    int bpp = 0;
    if (color_type == 6) bpp = 4;
    else if (color_type == 2) bpp = 3;
    else if (color_type == 3) bpp = 1;
    else if (color_type == 4) bpp = 2;
    else if (color_type == 0) bpp = 1;
    else { free(idat_buf); return 0; }

    int64_t stride = (int64_t)width * bpp;
    int64_t expected = (int64_t)height * (1 + stride);
    lw_outbuf raw = { NULL, 0, 0 };
    int64_t consumed = 0;
    bool ok = lw_inflate_raw_buf(idat_buf + 2, idat_len - 2, expected + 64, &raw, &consumed);
    free(idat_buf);
    if (!ok || raw.len < expected) {
        free(raw.data);
        return 0;
    }

    uint8_t *prev = (uint8_t *)calloc((size_t)stride, 1);
    uint8_t *curr = (uint8_t *)calloc((size_t)stride, 1);
    uint32_t out_h = (width == 64 && height == 32) ? 64 : height;
    uint8_t *rgba = (uint8_t *)calloc((size_t)width * (size_t)out_h * 4, 1);
    if (!prev || !curr || !rgba) {
        free(prev); free(curr); free(rgba); free(raw.data);
        return 0;
    }

    for (uint32_t y = 0; y < height; y++) {
        const uint8_t *src = raw.data + (int64_t)y * (1 + stride);
        uint8_t ftype = src[0];
        const uint8_t *srow = src + 1;
        for (int64_t i = 0; i < stride; i++) {
            uint8_t a = (i >= bpp) ? curr[i - bpp] : 0;
            uint8_t b = prev[i];
            uint8_t c = (i >= bpp) ? prev[i - bpp] : 0;
            uint8_t v = srow[i];
            if (ftype == 1) v = (uint8_t)(v + a);
            else if (ftype == 2) v = (uint8_t)(v + b);
            else if (ftype == 3) v = (uint8_t)(v + (((int)a + (int)b) >> 1));
            else if (ftype == 4) v = (uint8_t)(v + lw_paeth(a, b, c));
            curr[i] = v;
        }
        uint8_t *drow = rgba + (int64_t)y * (int64_t)width * 4;
        for (uint32_t x = 0; x < width; x++) {
            uint8_t *px = drow + (int64_t)x * 4;
            if (color_type == 6) {
                memcpy(px, curr + (int64_t)x * 4, 4);
            } else if (color_type == 2) {
                px[0] = curr[x * 3 + 0]; px[1] = curr[x * 3 + 1]; px[2] = curr[x * 3 + 2]; px[3] = 255;
            } else if (color_type == 3) {
                uint8_t idx = curr[x];
                px[0] = palette[idx * 3 + 0]; px[1] = palette[idx * 3 + 1]; px[2] = palette[idx * 3 + 2]; px[3] = trns[idx];
            } else if (color_type == 4) {
                uint8_t g = curr[x * 2 + 0];
                px[0] = g; px[1] = g; px[2] = g; px[3] = curr[x * 2 + 1];
            } else {
                uint8_t g = curr[x];
                px[0] = g; px[1] = g; px[2] = g; px[3] = 255;
            }
        }
        memcpy(prev, curr, (size_t)stride);
    }

    gs_bld_append(out_rgba, rgba, (size_t)width * (size_t)out_h * 4);
    free(prev);
    free(curr);
    free(rgba);
    free(raw.data);
    return ((int64_t)width << 32) | (int64_t)out_h;
}
