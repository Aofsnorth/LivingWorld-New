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
typedef SOCKET lw_sock_t;
#define LW_INVALID_SOCK INVALID_SOCKET
#else
#include <sys/types.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <unistd.h>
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
