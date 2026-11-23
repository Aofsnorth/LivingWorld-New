/*
 * LivingWorld Native C99 Shim (lw_net.c)
 *
 * Provides minimal OS primitives not yet present in Goose stdlib:
 *   - Cross-platform non-blocking TCP listener & client sockets (Java Edition)
 *   - Cross-platform non-blocking UDP sockets (Bedrock Edition / RakNet)
 *   - SIGINT / SIGTERM graceful shutdown flag
 *   - IEEE CRC-32 and FIPS 180-4 SHA-256 hashing (LWR2 regions & skinbridge)
 */

#include "goose.h"
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <signal.h>
#include <stdio.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <io.h>
typedef SOCKET lw_sock_t;
#define LW_INVALID_SOCK INVALID_SOCKET
#else
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/ioctl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <unistd.h>
#include <termios.h>
#include <errno.h>
typedef int lw_sock_t;
#define LW_INVALID_SOCK (-1)
#endif

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_sl_u8;

static volatile sig_atomic_t g_lw_stop_requested = 0;
static int g_lw_net_inited = 0;

static void lw_signal_handler(int sig) {
    (void)sig;
    g_lw_stop_requested = 1;
}

int64_t lw_net_init(void) {
    if (g_lw_net_inited) return 0;
    signal(SIGINT, lw_signal_handler);
#ifdef SIGTERM
    signal(SIGTERM, lw_signal_handler);
#endif
#ifdef _WIN32
    SetConsoleOutputCP(CP_UTF8);
    SetConsoleCP(CP_UTF8);
    WSADATA wsa;
    if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) {
        return -1;
    }
#endif
    g_lw_net_inited = 1;
    return 0;
}

bool lw_stop_requested(void) {
    return g_lw_stop_requested != 0;
}

void lw_request_stop(void) {
    g_lw_stop_requested = 1;
}

static void lw_set_nonblocking(lw_sock_t fd) {
#ifdef _WIN32
    u_long mode = 1;
    ioctlsocket(fd, FIONBIO, &mode);
#else
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) {
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    }
#endif
}

static void lw_close_raw(lw_sock_t fd) {
#ifdef _WIN32
    closesocket(fd);
#else
    close(fd);
#endif
}

static int lw_parse_ipv4(lw_sl_u8 host, struct in_addr *out) {
    char buf[64];
    if (host.len <= 0 || host.len >= (int64_t)sizeof(buf)) {
        out->s_addr = htonl(INADDR_ANY);
        return 1;
    }
    memcpy(buf, host.data, (size_t)host.len);
    buf[host.len] = '\0';
    if (strcmp(buf, "0.0.0.0") == 0 || strcmp(buf, "*") == 0) {
        out->s_addr = htonl(INADDR_ANY);
        return 1;
    }
    if (strcmp(buf, "localhost") == 0) {
        out->s_addr = htonl(INADDR_LOOPBACK);
        return 1;
    }
    return inet_pton(AF_INET, buf, out) == 1;
}

int64_t lw_tcp_listen(lw_sl_u8 host, int32_t port) {
    if (lw_net_init() != 0) return -1;
    lw_sock_t fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (fd == LW_INVALID_SOCK) return -1;

    int opt = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, (const char *)&opt, sizeof(opt));

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons((uint16_t)port);
    if (!lw_parse_ipv4(host, &addr.sin_addr)) {
        lw_close_raw(fd);
        return -1;
    }

    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        lw_close_raw(fd);
        return -1;
    }
    if (listen(fd, 64) != 0) {
        lw_close_raw(fd);
        return -1;
    }
    lw_set_nonblocking(fd);
    return (int64_t)fd;
}

int64_t lw_tcp_accept(int64_t listen_fd) {
    if (listen_fd < 0) return -1;
    struct sockaddr_in client_addr;
    socklen_t len = sizeof(client_addr);
    lw_sock_t cfd = accept((lw_sock_t)listen_fd, (struct sockaddr *)&client_addr, &len);
    if (cfd == LW_INVALID_SOCK) return -1;

    int nodelay = 1;
    setsockopt(cfd, IPPROTO_TCP, TCP_NODELAY, (const char *)&nodelay, sizeof(nodelay));
    int buf_sz = 1024 * 1024;
    setsockopt(cfd, SOL_SOCKET, SO_SNDBUF, (const char *)&buf_sz, sizeof(buf_sz));
    setsockopt(cfd, SOL_SOCKET, SO_RCVBUF, (const char *)&buf_sz, sizeof(buf_sz));
    lw_set_nonblocking(cfd);
    return (int64_t)cfd;
}

int64_t lw_tcp_connect(lw_sl_u8 host, int32_t port) {
    if (lw_net_init() != 0) return -1;
    lw_sock_t fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (fd == LW_INVALID_SOCK) return -1;

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons((uint16_t)port);
    if (!lw_parse_ipv4(host, &addr.sin_addr)) {
        lw_close_raw(fd);
        return -1;
    }

    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        lw_close_raw(fd);
        return -1;
    }
    int nodelay = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, (const char *)&nodelay, sizeof(nodelay));
    int buf_sz = 1024 * 1024;
    setsockopt(fd, SOL_SOCKET, SO_SNDBUF, (const char *)&buf_sz, sizeof(buf_sz));
    setsockopt(fd, SOL_SOCKET, SO_RCVBUF, (const char *)&buf_sz, sizeof(buf_sz));
    lw_set_nonblocking(fd);
    return (int64_t)fd;
}

/* Returns >0 bytes appended, 0 if would-block, -1 if closed/error. */
int64_t lw_tcp_recv(int64_t fd, gs_rref out, int64_t max_bytes) {
    if (fd < 0 || max_bytes <= 0) return -1;
    uint8_t buf[4096];
    int64_t want = max_bytes < (int64_t)sizeof(buf) ? max_bytes : (int64_t)sizeof(buf);
    int n = (int)recv((lw_sock_t)fd, (char *)buf, (int)want, 0);
    if (n > 0) {
        gs_bld_append(out, buf, (size_t)n);
        return (int64_t)n;
    }
    if (n == 0) return -1;
#ifdef _WIN32
    int err = WSAGetLastError();
    if (err == WSAEWOULDBLOCK) return 0;
#else
    if (errno == EWOULDBLOCK || errno == EAGAIN) return 0;
#endif
    return -1;
}

int64_t lw_tcp_send(int64_t fd, lw_sl_u8 data) {
    if (fd < 0) return -1;
    if (data.len <= 0) return 0;
    int n = (int)send((lw_sock_t)fd, (const char *)data.data, (int)data.len, 0);
    if (n >= 0) return (int64_t)n;
#ifdef _WIN32
    if (WSAGetLastError() == WSAEWOULDBLOCK) return 0;
#else
    if (errno == EWOULDBLOCK || errno == EAGAIN) return 0;
#endif
    return -1;
}

void lw_sock_close(int64_t fd) {
    if (fd >= 0) lw_close_raw((lw_sock_t)fd);
}

int64_t lw_udp_bind(lw_sl_u8 host, int32_t port) {
    if (lw_net_init() != 0) return -1;
    lw_sock_t fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (fd == LW_INVALID_SOCK) return -1;

    int opt = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, (const char *)&opt, sizeof(opt));
    int udp_buf = 512 * 1024;
    setsockopt(fd, SOL_SOCKET, SO_SNDBUF, (const char *)&udp_buf, sizeof(udp_buf));
    setsockopt(fd, SOL_SOCKET, SO_RCVBUF, (const char *)&udp_buf, sizeof(udp_buf));

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons((uint16_t)port);
    if (!lw_parse_ipv4(host, &addr.sin_addr)) {
        lw_close_raw(fd);
        return -1;
    }
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        lw_close_raw(fd);
        return -1;
    }
    lw_set_nonblocking(fd);
    return (int64_t)fd;
}

/* Appends "ip:port" to peer_out and datagram bytes to data_out. Returns >0 bytes, 0 would-block, -1 error. */
int64_t lw_udp_recvfrom(int64_t fd, gs_rref peer_out, gs_rref data_out) {
    if (fd < 0) return -1;
    uint8_t buf[2048];
    struct sockaddr_in from;
    socklen_t from_len = sizeof(from);
    int n = (int)recvfrom((lw_sock_t)fd, (char *)buf, (int)sizeof(buf), 0,
                          (struct sockaddr *)&from, &from_len);
    if (n > 0) {
        char ip[INET_ADDRSTRLEN];
        char peer[96];
        inet_ntop(AF_INET, &from.sin_addr, ip, sizeof(ip));
        int plen = snprintf(peer, sizeof(peer), "%s:%u", ip, (unsigned)ntohs(from.sin_port));
        if (plen > 0) gs_bld_append(peer_out, peer, (size_t)plen);
        gs_bld_append(data_out, buf, (size_t)n);
        return (int64_t)n;
    }
#ifdef _WIN32
    if (WSAGetLastError() == WSAEWOULDBLOCK) return 0;
#else
    if (errno == EWOULDBLOCK || errno == EAGAIN) return 0;
#endif
    return -1;
}

int64_t lw_udp_sendto(int64_t fd, lw_sl_u8 host, int32_t port, lw_sl_u8 data) {
    if (fd < 0 || data.len <= 0) return -1;
    struct sockaddr_in to;
    memset(&to, 0, sizeof(to));
    to.sin_family = AF_INET;
    to.sin_port = htons((uint16_t)port);
    if (!lw_parse_ipv4(host, &to.sin_addr)) return -1;
    int n = (int)sendto((lw_sock_t)fd, (const char *)data.data, (int)data.len, 0,
                        (struct sockaddr *)&to, sizeof(to));
    return (int64_t)n;
}

/* IEEE CRC-32 for LWR2 region integrity checks. */
uint32_t lw_crc32(lw_sl_u8 data) {
    uint32_t crc = 0xFFFFFFFFu;
    for (int64_t i = 0; i < data.len; i++) {
        crc ^= data.data[i];
        for (int k = 0; k < 8; k++) {
            crc = (crc >> 1) ^ (0xEDB88320u & (0u - (crc & 1u)));
        }
    }
    return ~crc;
}

/* FIPS 180-4 SHA-256 (lowercase hex appended to out) for skinbridge caching. */
static inline uint32_t lw_rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32 - n));
}

static const uint32_t k_sha256[64] = {
    0x428a2f98u,0x71374491u,0xb5c0fbcfu,0xe9b5dba5u,0x3956c25bu,0x59f111f1u,0x923f82a4u,0xab1c5ed5u,
    0xd807aa98u,0x12835b01u,0x243185beu,0x550c7dc3u,0x72be5d74u,0x80deb1feu,0x9bdc06a7u,0xc19bf174u,
    0xe49b69c1u,0xefbe4786u,0x0fc19dc6u,0x240ca1ccu,0x2de92c6fu,0x4a7484aau,0x5cb0a9dcu,0x76f988dau,
    0x983e5152u,0xa831c66du,0xb00327c8u,0xbf597fc7u,0xc6e00bf3u,0xd5a79147u,0x06ca6351u,0x14292967u,
    0x27b70a85u,0x2e1b2138u,0x4d2c6dfcu,0x53380d13u,0x650a7354u,0x766a0abbu,0x81c2c92eu,0x92722c85u,
    0xa2bfe8a1u,0xa81a664bu,0xc24b8b70u,0xc76c51a3u,0xd192e819u,0xd6990624u,0xf40e3585u,0x106aa070u,
    0x19a4c116u,0x1e376c08u,0x2748774cu,0x34b0bcb5u,0x391c0cb3u,0x4ed8aa4au,0x5b9cca4fu,0x682e6ff3u,
    0x748f82eeu,0x78a5636fu,0x84c87814u,0x8cc70208u,0x90befffau,0xa4506cebu,0xbef9a3f7u,0xc67178f2u
};

static void lw_sha256_block(uint32_t state[8], const uint8_t blk[64]) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) {
        w[i] = ((uint32_t)blk[i*4] << 24) | ((uint32_t)blk[i*4+1] << 16) |
               ((uint32_t)blk[i*4+2] << 8) | (uint32_t)blk[i*4+3];
    }
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = lw_rotr32(w[i-15], 7) ^ lw_rotr32(w[i-15], 18) ^ (w[i-15] >> 3);
        uint32_t s1 = lw_rotr32(w[i-2], 17) ^ lw_rotr32(w[i-2], 19) ^ (w[i-2] >> 10);
        w[i] = w[i-16] + s0 + w[i-7] + s1;
    }
    uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
    uint32_t e = state[4], f = state[5], g = state[6], h = state[7];
    for (int i = 0; i < 64; i++) {
        uint32_t S1 = lw_rotr32(e, 6) ^ lw_rotr32(e, 11) ^ lw_rotr32(e, 25);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = h + S1 + ch + k_sha256[i] + w[i];
        uint32_t S0 = lw_rotr32(a, 2) ^ lw_rotr32(a, 13) ^ lw_rotr32(a, 22);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + maj;
        h = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    state[0] += a; state[1] += b; state[2] += c; state[3] += d;
    state[4] += e; state[5] += f; state[6] += g; state[7] += h;
}

void lw_sha256_hex(lw_sl_u8 data, gs_rref out) {
    uint32_t state[8] = {
        0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
        0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
    };
    int64_t pos = 0;
    while (pos + 64 <= data.len) {
        lw_sha256_block(state, data.data + pos);
        pos += 64;
    }
    uint8_t tail[128];
    memset(tail, 0, sizeof(tail));
    int64_t rem = data.len - pos;
    if (rem > 0) memcpy(tail, data.data + pos, (size_t)rem);
    tail[rem] = 0x80u;
    int64_t total_len = (rem < 56) ? 64 : 128;
    uint64_t bits = (uint64_t)data.len * 8u;
    for (int i = 0; i < 8; i++) {
        tail[total_len - 1 - i] = (uint8_t)((bits >> (i * 8)) & 0xFFu);
    }
    lw_sha256_block(state, tail);
    if (total_len == 128) lw_sha256_block(state, tail + 64);

    static const char hex[] = "0123456789abcdef";
    char digest[64];
    for (int i = 0; i < 8; i++) {
        for (int j = 0; j < 8; j++) {
            digest[i * 8 + j] = hex[(state[i] >> (28 - j * 4)) & 0xFu];
        }
    }
    gs_bld_append(out, digest, 64);
}

/* Adler-32 checksum (RFC 1950) for zlib framing. */
uint32_t lw_adler32(lw_sl_u8 data) {
    uint32_t a = 1, b = 0;
    for (int64_t i = 0; i < data.len; i++) {
        a = (a + data.data[i]) % 65521u;
        b = (b + a) % 65521u;
    }
    return (b << 16) | a;
}

/* RFC 1950 zlib stream using valid stored DEFLATE blocks (no external zlib dep). */
static void lw_zlib_store_raw(const uint8_t *src, int64_t len, gs_rref out) {
    uint8_t hdr[2] = { 0x78, 0x01 };
    gs_bld_append(out, hdr, 2);
    int64_t pos = 0;
    do {
        int64_t rem = len - pos;
        uint16_t blk = (rem > 65535) ? 65535u : (uint16_t)rem;
        uint8_t bfinal = (pos + blk >= len) ? 1u : 0u;
        uint16_t nlen = (uint16_t)(~blk);
        uint8_t bhdr[5];
        bhdr[0] = bfinal;
        bhdr[1] = (uint8_t)(blk & 0xFFu);
        bhdr[2] = (uint8_t)((blk >> 8) & 0xFFu);
        bhdr[3] = (uint8_t)(nlen & 0xFFu);
        bhdr[4] = (uint8_t)((nlen >> 8) & 0xFFu);
        gs_bld_append(out, bhdr, 5);
        if (blk > 0) gs_bld_append(out, src + pos, blk);
        pos += blk;
    } while (pos < len);
    lw_sl_u8 sl = { src, len };
    uint32_t adler = lw_adler32(sl);
    uint8_t trl[4] = {
        (uint8_t)((adler >> 24) & 0xFFu),
        (uint8_t)((adler >> 16) & 0xFFu),
        (uint8_t)((adler >> 8) & 0xFFu),
        (uint8_t)(adler & 0xFFu)
    };
    gs_bld_append(out, trl, 4);
}

void lw_zlib_wrap(lw_sl_u8 data, gs_rref out) {
    lw_zlib_store_raw(data.data, data.len, out);
}

static void lw_png_put_u32be(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)((v >> 24) & 0xFFu);
    p[1] = (uint8_t)((v >> 16) & 0xFFu);
    p[2] = (uint8_t)((v >> 8) & 0xFFu);
    p[3] = (uint8_t)(v & 0xFFu);
}

static uint32_t lw_crc32_buf(const uint8_t *data, int64_t len) {
    lw_sl_u8 sl = { data, len };
    return lw_crc32(sl);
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
    (void)lw_crc32_buf;
    return true;
}

/* Non-blocking stdin line reader for interactive server console commands. */
bool lw_stdin_readline(gs_rref out) {
#ifdef _WIN32
    HANDLE h = GetStdHandle(STD_INPUT_HANDLE);
    if (h == INVALID_HANDLE_VALUE || h == NULL) return false;
    DWORD mode = 0;
    if (GetConsoleMode(h, &mode)) {
        DWORD events = 0;
        if (!GetNumberOfConsoleInputEvents(h, &events) || events == 0) return false;
        INPUT_RECORD rec;
        DWORD nread = 0;
        static char line_buf[512];
        static int line_len = 0;
        while (GetNumberOfConsoleInputEvents(h, &events) && events > 0) {
            if (!ReadConsoleInputA(h, &rec, 1, &nread) || nread == 0) break;
            if (rec.EventType == KEY_EVENT && rec.Event.KeyEvent.bKeyDown) {
                char ch = rec.Event.KeyEvent.uChar.AsciiChar;
                if (ch == '\r' || ch == '\n') {
                    if (line_len > 0) {
                        gs_bld_append(out, line_buf, (size_t)line_len);
                        line_len = 0;
                        return true;
                    }
                } else if (ch == '\b' && line_len > 0) {
                    line_len--;
                } else if (ch >= 32 && ch <= 126 && line_len < (int)sizeof(line_buf) - 1) {
                    line_buf[line_len++] = ch;
                }
            }
        }
        return false;
    } else {
        DWORD avail = 0;
        if (!PeekNamedPipe(h, NULL, 0, NULL, &avail, NULL) || avail == 0) return false;
        char buf[512];
        DWORD to_read = avail < sizeof(buf) - 1 ? avail : (DWORD)(sizeof(buf) - 1);
        DWORD got = 0;
        if (!ReadFile(h, buf, to_read, &got, NULL) || got == 0) return false;
        DWORD len = got;
        while (len > 0 && (buf[len - 1] == '\n' || buf[len - 1] == '\r')) len--;
        if (len == 0) return false;
        gs_bld_append(out, buf, (size_t)len);
        return true;
    }
#else
    fd_set rfds;
    FD_ZERO(&rfds);
    FD_SET(0, &rfds);
    struct timeval tv;
    tv.tv_sec = 0;
    tv.tv_usec = 0;
    if (select(1, &rfds, NULL, NULL, &tv) <= 0) return false;
    char buf[512];
    if (!fgets(buf, sizeof(buf), stdin)) return false;
    size_t len = strlen(buf);
    while (len > 0 && (buf[len - 1] == '\n' || buf[len - 1] == '\r')) len--;
    if (len == 0) return false;
    gs_bld_append(out, buf, len);
    return true;
#endif
}

/* ==================== Interactive Alt-Screen TUI Console Shim ==================== */
static int g_lw_tui_active = 0;
#ifdef _WIN32
static DWORD g_lw_orig_in_mode = 0;
static DWORD g_lw_orig_out_mode = 0;
#else
static struct termios g_lw_orig_termios;
#endif

bool lw_tui_init(void) {
    if (g_lw_tui_active) return true;
#ifdef _WIN32
    if (!_isatty(_fileno(stdin)) || !_isatty(_fileno(stdout))) return false;
    HANDLE hin = GetStdHandle(STD_INPUT_HANDLE);
    HANDLE hout = GetStdHandle(STD_OUTPUT_HANDLE);
    if (hin == INVALID_HANDLE_VALUE || hout == INVALID_HANDLE_VALUE) return false;
    if (!GetConsoleMode(hin, &g_lw_orig_in_mode) || !GetConsoleMode(hout, &g_lw_orig_out_mode)) {
        return false;
    }
    SetConsoleOutputCP(CP_UTF8);
    SetConsoleCP(CP_UTF8);
    DWORD out_mode = g_lw_orig_out_mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING;
    SetConsoleMode(hout, out_mode);
    DWORD in_mode = g_lw_orig_in_mode & ~(ENABLE_LINE_INPUT | ENABLE_ECHO_INPUT | ENABLE_PROCESSED_INPUT);
    SetConsoleMode(hin, in_mode);
#else
    if (!isatty(0) || !isatty(1)) return false;
    if (tcgetattr(0, &g_lw_orig_termios) != 0) return false;
    struct termios raw = g_lw_orig_termios;
    raw.c_lflag &= ~(unsigned)(ICANON | ECHO | ISIG);
    raw.c_cc[VMIN] = 0;
    raw.c_cc[VTIME] = 0;
    if (tcsetattr(0, TCSANOW, &raw) != 0) return false;
#endif
    g_lw_tui_active = 1;
    const char *enter_seq = "\x1b[?1049h\x1b[?25l\x1b[2J\x1b[H";
    fwrite(enter_seq, 1, strlen(enter_seq), stdout);
    fflush(stdout);
    return true;
}

void lw_tui_shutdown(void) {
    if (!g_lw_tui_active) return;
    const char *exit_seq = "\x1b[0m\x1b[?25h\x1b[?1049l";
    fwrite(exit_seq, 1, strlen(exit_seq), stdout);
    fflush(stdout);
#ifdef _WIN32
    HANDLE hin = GetStdHandle(STD_INPUT_HANDLE);
    HANDLE hout = GetStdHandle(STD_OUTPUT_HANDLE);
    if (hin != INVALID_HANDLE_VALUE) SetConsoleMode(hin, g_lw_orig_in_mode);
    if (hout != INVALID_HANDLE_VALUE) SetConsoleMode(hout, g_lw_orig_out_mode);
#else
    tcsetattr(0, TCSANOW, &g_lw_orig_termios);
#endif
    g_lw_tui_active = 0;
}

/* Returns (width << 16) | height. */
int64_t lw_tui_size(void) {
    int w = 100, h = 28;
#ifdef _WIN32
    HANDLE hout = GetStdHandle(STD_OUTPUT_HANDLE);
    CONSOLE_SCREEN_BUFFER_INFO csbi;
    if (hout != INVALID_HANDLE_VALUE && GetConsoleScreenBufferInfo(hout, &csbi)) {
        int cw = (int)(csbi.srWindow.Right - csbi.srWindow.Left + 1);
        int ch = (int)(csbi.srWindow.Bottom - csbi.srWindow.Top + 1);
        if (cw >= 20) w = cw;
        if (ch >= 8) h = ch;
    }
#else
    struct winsize ws;
    if (ioctl(1, TIOCGWINSZ, &ws) == 0) {
        if (ws.ws_col >= 20) w = (int)ws.ws_col;
        if (ws.ws_row >= 8) h = (int)ws.ws_row;
    }
#endif
    return (((int64_t)w) << 16) | (int64_t)h;
}

/* Non-blocking key poll: 0=none, 3=Ctrl+C, 8=Backspace, 13=Enter, 1001=Up, 1002=Down, 1003=PgUp, 1004=PgDn, 32..126=ASCII */
int32_t lw_tui_poll_key(void) {
    if (!g_lw_tui_active) return 0;
#ifdef _WIN32
    HANDLE hin = GetStdHandle(STD_INPUT_HANDLE);
    if (hin == INVALID_HANDLE_VALUE) return 0;
    DWORD events = 0;
    while (GetNumberOfConsoleInputEvents(hin, &events) && events > 0) {
        INPUT_RECORD rec;
        DWORD nread = 0;
        if (!ReadConsoleInputW(hin, &rec, 1, &nread) || nread == 0) break;
        if (rec.EventType != KEY_EVENT || !rec.Event.KeyEvent.bKeyDown) continue;
        WORD vk = rec.Event.KeyEvent.wVirtualKeyCode;
        WCHAR ch = rec.Event.KeyEvent.uChar.UnicodeChar;
        DWORD ctrl = rec.Event.KeyEvent.dwControlKeyState;
        if ((ctrl & (LEFT_CTRL_PRESSED | RIGHT_CTRL_PRESSED)) && (vk == 'C' || ch == 3)) return 3;
        if (vk == VK_RETURN || ch == '\r' || ch == '\n') return 13;
        if (vk == VK_BACK || ch == 8) return 8;
        if (vk == VK_UP) return 1001;
        if (vk == VK_DOWN) return 1002;
        if (vk == VK_PRIOR) return 1003;
        if (vk == VK_NEXT) return 1004;
        if (ch >= 32 && ch <= 126) return (int32_t)ch;
    }
    return 0;
#else
    unsigned char ch = 0;
    ssize_t n = read(0, &ch, 1);
    if (n <= 0) return 0;
    if (ch == 3) return 3;
    if (ch == '\r' || ch == '\n') return 13;
    if (ch == 8 || ch == 127) return 8;
    if (ch == 27) {
        unsigned char seq[2] = {0, 0};
        if (read(0, &seq[0], 1) == 1 && seq[0] == '[' && read(0, &seq[1], 1) == 1) {
            if (seq[1] == 'A') return 1001;
            if (seq[1] == 'B') return 1002;
            if (seq[1] == '5') { unsigned char t; (void)read(0, &t, 1); return 1003; }
            if (seq[1] == '6') { unsigned char t; (void)read(0, &t, 1); return 1004; }
        }
        return 0;
    }
    if (ch >= 32 && ch <= 126) return (int32_t)ch;
    return 0;
#endif
}

void lw_tui_write(lw_sl_u8 data) {
    if (data.len > 0) {
        fwrite(data.data, 1, (size_t)data.len, stdout);
        fflush(stdout);
    }
}
