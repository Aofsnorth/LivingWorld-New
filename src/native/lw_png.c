/*
 * LivingWorld Native C99 Shim - Minimal RGBA8888 PNG Codec (lw_png.c)
 *
 * Extracted from lw_net.c (ADR-0006). Uses Adler-32 and zlib inflate from lw_net.c.
 */

#include "goose.h"
#include "lw_outbuf.h"
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_sl_u8;

extern uint32_t lw_adler32(lw_sl_u8 data);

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
    if (body && len > 0) {
        for (int64_t i = 0; i < len; i++) {
            crc ^= body[i];
            for (int k = 0; k < 8; k++) crc = (crc >> 1) ^ (0xEDB88320u & (0u - (crc & 1u)));
        }
    }
    return ~crc;
}

/* Encode an RGBA8888 image (up to 64x64 for skins) into a standard valid PNG byte stream. */
bool lw_png_encode_rgba(lw_sl_u8 rgba, int32_t width, int32_t height, gs_rref out) {
    if (width <= 0 || height <= 0 || width > 64 || height > 64) return false;
    int64_t expected_len = (int64_t)width * (int64_t)height * 4;
    if (rgba.len < 0 || !rgba.data || rgba.len != expected_len) return false;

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
    if (png.len < 33 || !png.data || memcmp(png.data, sig, 8) != 0) return 0;

    uint32_t width = 0, height = 0;
    uint8_t bit_depth = 0, color_type = 0, compression = 0, filter_method = 0, interlace = 0;
    bool seen_ihdr = false;
    bool seen_iend = false;
    uint8_t palette[256 * 3];
    uint8_t trns[256];
    int pal_entries = 0;
    memset(palette, 0, sizeof(palette));
    memset(trns, 255, sizeof(trns));

    uint8_t *idat_buf = NULL;
    int64_t idat_len = 0, idat_cap = 0;

    int64_t pos = 8;
    while (pos <= png.len - 12) {
        uint32_t clen = lw_png_get_u32be(png.data + pos);
        /* PNG spec caps chunk data length at 2^31 - 1; check remaining bytes without overflow. */
        if (clen > 0x7FFFFFFFu) { free(idat_buf); return 0; }
        if ((int64_t)clen > png.len - pos - 12) { free(idat_buf); return 0; }

        const uint8_t *ctype = png.data + pos + 4;
        const uint8_t *cdata = png.data + pos + 8;
        uint32_t stored_crc = lw_png_get_u32be(cdata + (int64_t)clen);
        uint32_t calc_crc = lw_crc32_chunk(ctype, cdata, (int64_t)clen);
        if (stored_crc != calc_crc) { free(idat_buf); return 0; }

        if (memcmp(ctype, "IHDR", 4) == 0) {
            if (seen_ihdr || clen != 13u) { free(idat_buf); return 0; }
            width = lw_png_get_u32be(cdata + 0);
            height = lw_png_get_u32be(cdata + 4);
            bit_depth = cdata[8];
            color_type = cdata[9];
            compression = cdata[10];
            filter_method = cdata[11];
            interlace = cdata[12];
            seen_ihdr = true;
        } else if (!seen_ihdr) {
            free(idat_buf);
            return 0;
        } else if (memcmp(ctype, "PLTE", 4) == 0) {
            if (clen < 3u || (clen % 3u) != 0u || clen > 256u * 3u) {
                free(idat_buf);
                return 0;
            }
            pal_entries = (int)(clen / 3u);
            memcpy(palette, cdata, (size_t)clen);
        } else if (memcmp(ctype, "tRNS", 4) == 0 && color_type == 3u) {
            uint32_t n = (clen > 256u) ? 256u : clen;
            if (n > 0u) memcpy(trns, cdata, (size_t)n);
        } else if (memcmp(ctype, "IDAT", 4) == 0 && clen > 0u) {
            if ((int64_t)clen > 524288 - idat_len) { free(idat_buf); return 0; }
            int64_t need = idat_len + (int64_t)clen;
            if (need > idat_cap) {
                int64_t ncap = idat_cap ? idat_cap : 16384;
                while (ncap < need) {
                    if (ncap >= 524288 / 2) { ncap = 524288; break; }
                    ncap *= 2;
                }
                uint8_t *nb = (uint8_t *)realloc(idat_buf, (size_t)ncap);
                if (!nb) { free(idat_buf); return 0; }
                idat_buf = nb;
                idat_cap = ncap;
            }
            memcpy(idat_buf + idat_len, cdata, (size_t)clen);
            idat_len = need;
        } else if (memcmp(ctype, "IEND", 4) == 0) {
            if (clen != 0u) { free(idat_buf); return 0; }
            seen_iend = true;
            break;
        }
        pos += 12 + (int64_t)clen;
    }

    if (!seen_ihdr || !seen_iend ||
        width == 0u || height == 0u || width > 256u || height > 256u ||
        bit_depth != 8u || compression != 0u || filter_method != 0u || interlace != 0u ||
        !idat_buf || idat_len < 6) {
        free(idat_buf);
        return 0;
    }

    int bpp = 0;
    if (color_type == 6u) bpp = 4;
    else if (color_type == 2u) bpp = 3;
    else if (color_type == 3u) {
        if (pal_entries <= 0) { free(idat_buf); return 0; }
        bpp = 1;
    }
    else if (color_type == 4u) bpp = 2;
    else if (color_type == 0u) bpp = 1;
    else { free(idat_buf); return 0; }

    /* Validate RFC 1950 zlib header: CM=8 (DEFLATE), CINFO<=7, FCHECK mod 31 == 0, no FDICT. */
    uint8_t cmf = idat_buf[0];
    uint8_t flg = idat_buf[1];
    if ((cmf & 0x0Fu) != 8u || (cmf >> 4) > 7u ||
        ((((uint32_t)cmf * 256u) + (uint32_t)flg) % 31u) != 0u ||
        (flg & 0x20u) != 0u) {
        free(idat_buf);
        return 0;
    }

    /* Overflow-safe scanline and output buffer size computation. */
    if ((int64_t)width > INT64_MAX / (int64_t)bpp) { free(idat_buf); return 0; }
    int64_t stride = (int64_t)width * (int64_t)bpp;
    if (stride > INT64_MAX - 1) { free(idat_buf); return 0; }
    int64_t row_total = 1 + stride;
    if ((int64_t)height > INT64_MAX / row_total) { free(idat_buf); return 0; }
    int64_t expected = (int64_t)height * row_total;
    if (expected <= 0 || expected > INT64_MAX - 64) { free(idat_buf); return 0; }

    uint32_t out_h = (width == 64u && height == 32u) ? 64u : height;
    if ((uint64_t)width > (uint64_t)SIZE_MAX / 4u ||
        (uint64_t)out_h > (uint64_t)SIZE_MAX / ((uint64_t)width * 4u)) {
        free(idat_buf);
        return 0;
    }
    size_t rgba_bytes = (size_t)width * (size_t)out_h * 4u;

    lw_outbuf raw = { NULL, 0, 0, 0 };
    int64_t consumed = 0;
    int64_t deflate_avail = idat_len - 6;
    bool ok = lw_inflate_raw_buf(idat_buf + 2, deflate_avail, expected + 64, &raw, &consumed);
    if (!ok || consumed < 0 || consumed > deflate_avail ||
        raw.len < expected || !raw.data) {
        free(idat_buf);
        free(raw.data);
        return 0;
    }

    /* Verify 4-byte big-endian RFC 1950 Adler-32 trailer (2 + consumed + 4 <= idat_len). */
    uint32_t stored_adler = lw_png_get_u32be(idat_buf + 2 + consumed);
    free(idat_buf);
    idat_buf = NULL;

    lw_sl_u8 raw_sl = { raw.data, raw.len };
    uint32_t calc_adler = lw_adler32(raw_sl);
    if (stored_adler != calc_adler) {
        free(raw.data);
        return 0;
    }

    uint8_t *prev = (uint8_t *)calloc((size_t)stride, 1);
    uint8_t *curr = (uint8_t *)calloc((size_t)stride, 1);
    uint8_t *rgba = (uint8_t *)calloc(rgba_bytes, 1);
    if (!prev || !curr || !rgba) {
        free(prev); free(curr); free(rgba); free(raw.data);
        return 0;
    }

    for (uint32_t y = 0; y < height; y++) {
        const uint8_t *src = raw.data + (int64_t)y * row_total;
        uint8_t ftype = src[0];
        if (ftype > 4u) {
            free(prev); free(curr); free(rgba); free(raw.data);
            return 0;
        }
        const uint8_t *srow = src + 1;
        for (int64_t i = 0; i < stride; i++) {
            uint8_t a = (i >= bpp) ? curr[i - bpp] : 0;
            uint8_t b = prev[i];
            uint8_t c = (i >= bpp) ? prev[i - bpp] : 0;
            uint8_t v = srow[i];
            if (ftype == 1u) v = (uint8_t)(v + a);
            else if (ftype == 2u) v = (uint8_t)(v + b);
            else if (ftype == 3u) v = (uint8_t)(v + (((int)a + (int)b) >> 1));
            else if (ftype == 4u) v = (uint8_t)(v + lw_paeth(a, b, c));
            curr[i] = v;
        }
        uint8_t *drow = rgba + (size_t)y * (size_t)width * 4u;
        for (uint32_t x = 0; x < width; x++) {
            uint8_t *px = drow + (size_t)x * 4u;
            if (color_type == 6u) {
                memcpy(px, curr + (size_t)x * 4u, 4);
            } else if (color_type == 2u) {
                size_t si = (size_t)x * 3u;
                px[0] = curr[si + 0]; px[1] = curr[si + 1]; px[2] = curr[si + 2]; px[3] = 255;
            } else if (color_type == 3u) {
                uint8_t idx = curr[x];
                size_t pi = (size_t)idx * 3u;
                px[0] = palette[pi + 0]; px[1] = palette[pi + 1]; px[2] = palette[pi + 2]; px[3] = trns[idx];
            } else if (color_type == 4u) {
                size_t si = (size_t)x * 2u;
                uint8_t g = curr[si + 0];
                px[0] = g; px[1] = g; px[2] = g; px[3] = curr[si + 1];
            } else {
                uint8_t g = curr[x];
                px[0] = g; px[1] = g; px[2] = g; px[3] = 255;
            }
        }
        memcpy(prev, curr, (size_t)stride);
    }

    gs_bld_append(out_rgba, rgba, rgba_bytes);
    free(prev);
    free(curr);
    free(rgba);
    free(raw.data);
    return ((int64_t)width << 32) | (int64_t)out_h;
}
