/*
 * LivingWorld Native C99 Shim (lw_net.c)
 *
 * Provides minimal OS and compression primitives not present in Goose stdlib:
 *   - Cross-platform non-blocking TCP listener & client sockets (Java Edition)
 *   - Cross-platform non-blocking UDP sockets (Bedrock Edition / RakNet)
 *     with Windows SIO_UDP_CONNRESET disable and transient ICMP error ignore
 *   - SIGINT / SIGTERM graceful shutdown flag
 *   - IEEE CRC-32, Adler-32, and FIPS 180-4 SHA-256 hashing
 *   - Self-contained RFC 1951 raw DEFLATE & RFC 1950 zlib compress/decompress
 *     (stored, fixed Huffman, and dynamic Huffman; strict 16 MiB output cap)
 *   - Minimal RGBA8888 PNG encoder (skinbridge)
 *   - Optional dynamic-WinHTTP HTTPS/HTTP client helper (Windows) + clean stub
 *   - Non-blocking stdin, local wall-clock HH:MM:SS, and alt-screen TUI shim
 */

#include "goose.h"
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <stdio.h>
#include <time.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <io.h>
typedef SOCKET lw_sock_t;
#define LW_INVALID_SOCK INVALID_SOCKET
#ifndef SIO_UDP_CONNRESET
#define SIO_UDP_CONNRESET 0x9800000Cu
#endif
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
    /* Request 1ms Windows scheduler resolution so 20Hz server ticks run at 50ms instead of 62.5ms. */
    HMODULE winmm = LoadLibraryA("winmm.dll");
    if (winmm) {
        typedef unsigned int (WINAPI *lw_time_begin_period_fn)(unsigned int);
        lw_time_begin_period_fn fn = (lw_time_begin_period_fn)(void *)GetProcAddress(winmm, "timeBeginPeriod");
        if (fn) fn(1);
    }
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

/* Formats local wall-clock time as "HH:MM:SS" (matching Go time.Now().Format("15:04:05")). */
void lw_local_time_hms(gs_rref out) {
    time_t now = time(NULL);
    struct tm tmv;
    memset(&tmv, 0, sizeof(tmv));
#ifdef _WIN32
    struct tm *ptm = localtime(&now);
    if (ptm) tmv = *ptm;
#else
    localtime_r(&now, &tmv);
#endif
    char buf[16];
    int n = snprintf(buf, sizeof(buf), "%02d:%02d:%02d",
                     tmv.tm_hour % 24, tmv.tm_min % 60, tmv.tm_sec % 60);
    if (n > 0) gs_bld_append(out, buf, (size_t)n);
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

    char hbuf[64];
    bool want_dual = false;
    if (host.len <= 0 || host.len >= (int64_t)sizeof(hbuf)) {
        want_dual = true;
    } else {
        memcpy(hbuf, host.data, (size_t)host.len);
        hbuf[host.len] = '\0';
        if (strcmp(hbuf, "0.0.0.0") == 0 || strcmp(hbuf, "*") == 0 || strcmp(hbuf, "::") == 0) {
            want_dual = true;
        }
    }

    /* Try dual-stack IPv6+IPv4 socket first for wildcard binds so Java (25565)
     * and Bedrock NetherNet HTTP (TCP 19132) accept both 127.0.0.1 and ::1. */
    if (want_dual) {
        lw_sock_t fd6 = socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP);
        if (fd6 != LW_INVALID_SOCK) {
            int v6only = 0;
            if (setsockopt(fd6, IPPROTO_IPV6, IPV6_V6ONLY, (const char *)&v6only, sizeof(v6only)) == 0) {
                int opt = 1;
                setsockopt(fd6, SOL_SOCKET, SO_REUSEADDR, (const char *)&opt, sizeof(opt));
                struct sockaddr_in6 addr6;
                memset(&addr6, 0, sizeof(addr6));
                addr6.sin6_family = AF_INET6;
                addr6.sin6_port = htons((uint16_t)port);
                addr6.sin6_addr = in6addr_any;
                if (bind(fd6, (struct sockaddr *)&addr6, sizeof(addr6)) == 0 &&
                    listen(fd6, 64) == 0) {
                    lw_set_nonblocking(fd6);
                    return (int64_t)fd6;
                }
            }
            lw_close_raw(fd6);
        }
    }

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
    struct sockaddr_storage client_addr;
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
    if (errno == EWOULDBLOCK || errno == EAGAIN || errno == EINTR) return 0;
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
    if (errno == EWOULDBLOCK || errno == EAGAIN || errno == EINTR) return 0;
#endif
    return -1;
}

void lw_sock_close(int64_t fd) {
    if (fd >= 0) lw_close_raw((lw_sock_t)fd);
}

int64_t lw_udp_bind(lw_sl_u8 host, int32_t port) {
    if (lw_net_init() != 0) return -1;

    char hbuf[64];
    bool want_dual = false;
    if (host.len <= 0 || host.len >= (int64_t)sizeof(hbuf)) {
        want_dual = true;
    } else {
        memcpy(hbuf, host.data, (size_t)host.len);
        hbuf[host.len] = '\0';
        if (strcmp(hbuf, "0.0.0.0") == 0 || strcmp(hbuf, "*") == 0 || strcmp(hbuf, "::") == 0) {
            want_dual = true;
        }
    }

    /* Try dual-stack IPv6+IPv4 socket first for wildcard binds so Bedrock clients
     * connecting via either 127.0.0.1/IPv4 or ::1/IPv6 always reach the server. */
    if (want_dual) {
        lw_sock_t fd6 = socket(AF_INET6, SOCK_DGRAM, IPPROTO_UDP);
        if (fd6 != LW_INVALID_SOCK) {
            int v6only = 0;
            if (setsockopt(fd6, IPPROTO_IPV6, IPV6_V6ONLY, (const char *)&v6only, sizeof(v6only)) == 0) {
                int opt = 1;
#ifdef _WIN32
                setsockopt(fd6, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, (const char *)&opt, sizeof(opt));
#else
                setsockopt(fd6, SOL_SOCKET, SO_REUSEADDR, (const char *)&opt, sizeof(opt));
#endif
                int udp_buf = 512 * 1024;
                setsockopt(fd6, SOL_SOCKET, SO_SNDBUF, (const char *)&udp_buf, sizeof(udp_buf));
                setsockopt(fd6, SOL_SOCKET, SO_RCVBUF, (const char *)&udp_buf, sizeof(udp_buf));
#ifdef _WIN32
                BOOL connreset_behavior = FALSE;
                DWORD bytes_returned = 0;
                WSAIoctl(fd6, SIO_UDP_CONNRESET, &connreset_behavior, sizeof(connreset_behavior),
                         NULL, 0, &bytes_returned, NULL, NULL);
#endif
                struct sockaddr_in6 addr6;
                memset(&addr6, 0, sizeof(addr6));
                addr6.sin6_family = AF_INET6;
                addr6.sin6_port = htons((uint16_t)port);
                addr6.sin6_addr = in6addr_any;
                if (bind(fd6, (struct sockaddr *)&addr6, sizeof(addr6)) == 0) {
                    lw_set_nonblocking(fd6);
                    return (int64_t)fd6;
                }
            }
            lw_close_raw(fd6);
        }
    }

    lw_sock_t fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (fd == LW_INVALID_SOCK) return -1;

    int opt = 1;
#ifdef _WIN32
    setsockopt(fd, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, (const char *)&opt, sizeof(opt));
#else
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, (const char *)&opt, sizeof(opt));
#endif
    int udp_buf = 512 * 1024;
    setsockopt(fd, SOL_SOCKET, SO_SNDBUF, (const char *)&udp_buf, sizeof(udp_buf));
    setsockopt(fd, SOL_SOCKET, SO_RCVBUF, (const char *)&udp_buf, sizeof(udp_buf));

#ifdef _WIN32
    /* Disable Windows UDP ICMP Port Unreachable -> WSAECONNRESET reporting. */
    BOOL connreset_behavior = FALSE;
    DWORD bytes_returned = 0;
    WSAIoctl(fd, SIO_UDP_CONNRESET, &connreset_behavior, sizeof(connreset_behavior),
             NULL, 0, &bytes_returned, NULL, NULL);
#endif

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

/* Appends "ip:port" (or "[ipv6]:port") to peer_out and datagram bytes to data_out.
 * Returns >0 bytes, 0 would-block/transient, -1 error. */
int64_t lw_udp_recvfrom(int64_t fd, gs_rref peer_out, gs_rref data_out) {
    if (fd < 0) return -1;
    uint8_t buf[4096];
    struct sockaddr_storage from;
    socklen_t from_len = sizeof(from);
    int n = (int)recvfrom((lw_sock_t)fd, (char *)buf, (int)sizeof(buf), 0,
                          (struct sockaddr *)&from, &from_len);
    if (n > 0) {
        char peer[128];
        int plen = 0;
        if (from.ss_family == AF_INET) {
            struct sockaddr_in *sin4 = (struct sockaddr_in *)&from;
            char ip[INET_ADDRSTRLEN];
            inet_ntop(AF_INET, &sin4->sin_addr, ip, sizeof(ip));
            plen = snprintf(peer, sizeof(peer), "%s:%u", ip, (unsigned)ntohs(sin4->sin_port));
        } else if (from.ss_family == AF_INET6) {
            struct sockaddr_in6 *sin6 = (struct sockaddr_in6 *)&from;
            if (IN6_IS_ADDR_V4MAPPED(&sin6->sin6_addr)) {
                struct in_addr v4;
                memcpy(&v4, &sin6->sin6_addr.s6_addr[12], 4);
                char ip[INET_ADDRSTRLEN];
                inet_ntop(AF_INET, &v4, ip, sizeof(ip));
                plen = snprintf(peer, sizeof(peer), "%s:%u", ip, (unsigned)ntohs(sin6->sin6_port));
            } else {
                char ip6[INET6_ADDRSTRLEN];
                inet_ntop(AF_INET6, &sin6->sin6_addr, ip6, sizeof(ip6));
                if (sin6->sin6_scope_id != 0) {
                    plen = snprintf(peer, sizeof(peer), "[%s%%%u]:%u", ip6,
                                    (unsigned)sin6->sin6_scope_id, (unsigned)ntohs(sin6->sin6_port));
                } else {
                    plen = snprintf(peer, sizeof(peer), "[%s]:%u", ip6, (unsigned)ntohs(sin6->sin6_port));
                }
            }
        }
        if (plen > 0) gs_bld_append(peer_out, peer, (size_t)plen);
        gs_bld_append(data_out, buf, (size_t)n);
        return (int64_t)n;
    }
    if (n == 0) return 0;
#ifdef _WIN32
    int err = WSAGetLastError();
    if (err == WSAEWOULDBLOCK || err == WSAECONNRESET || err == WSAECONNREFUSED ||
        err == WSAEHOSTUNREACH || err == WSAENETUNREACH || err == WSAECONNABORTED ||
        err == WSAEMSGSIZE) {
        return 0;
    }
#else
    if (errno == EWOULDBLOCK || errno == EAGAIN || errno == EINTR ||
        errno == ECONNRESET || errno == ECONNREFUSED || errno == EHOSTUNREACH ||
        errno == ENETUNREACH) {
        return 0;
    }
#endif
    return -1;
}

int64_t lw_udp_sendto(int64_t fd, lw_sl_u8 host, int32_t port, lw_sl_u8 data) {
    if (fd < 0 || data.len <= 0) return -1;
    struct sockaddr_storage local_ss;
    socklen_t local_len = sizeof(local_ss);
    bool is_v6_sock = (getsockname((lw_sock_t)fd, (struct sockaddr *)&local_ss, &local_len) == 0 &&
                       local_ss.ss_family == AF_INET6);

    if (is_v6_sock) {
        struct sockaddr_in6 to6;
        memset(&to6, 0, sizeof(to6));
        to6.sin6_family = AF_INET6;
        to6.sin6_port = htons((uint16_t)port);
        struct in_addr v4;
        if (lw_parse_ipv4(host, &v4)) {
            /* IPv4-mapped IPv6 address ::ffff:a.b.c.d */
            to6.sin6_addr.s6_addr[10] = 0xFF;
            to6.sin6_addr.s6_addr[11] = 0xFF;
            memcpy(&to6.sin6_addr.s6_addr[12], &v4, 4);
        } else {
            char hbuf[80];
            if (host.len <= 0 || host.len >= (int64_t)sizeof(hbuf)) return -1;
            memcpy(hbuf, host.data, (size_t)host.len);
            hbuf[host.len] = '\0';
            char *pct = strchr(hbuf, '%');
            if (pct != NULL) {
                *pct = '\0';
                to6.sin6_scope_id = (uint32_t)strtoul(pct + 1, NULL, 10);
            }
            if (inet_pton(AF_INET6, hbuf, &to6.sin6_addr) != 1) return -1;
        }
        int n = (int)sendto((lw_sock_t)fd, (const char *)data.data, (int)data.len, 0,
                            (struct sockaddr *)&to6, sizeof(to6));
        return (int64_t)n;
    }

    struct sockaddr_in to;
    memset(&to, 0, sizeof(to));
    to.sin_family = AF_INET;
    to.sin_port = htons((uint16_t)port);
    if (!lw_parse_ipv4(host, &to.sin_addr)) return -1;
    int n = (int)sendto((lw_sock_t)fd, (const char *)data.data, (int)data.len, 0,
                        (struct sockaddr *)&to, sizeof(to));
    return (int64_t)n;
}

/* Discovers the primary local non-loopback IPv4 interface address without sending any packets. */
bool lw_local_ipv4(gs_rref out) {
    if (lw_net_init() != 0) return false;
    lw_sock_t fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (fd == LW_INVALID_SOCK) return false;
    struct sockaddr_in dst;
    memset(&dst, 0, sizeof(dst));
    dst.sin_family = AF_INET;
    dst.sin_port = htons(80);
    inet_pton(AF_INET, "8.8.8.8", &dst.sin_addr);
    bool ok = false;
    if (connect(fd, (struct sockaddr *)&dst, sizeof(dst)) == 0) {
        struct sockaddr_in loc;
        socklen_t len = sizeof(loc);
        if (getsockname(fd, (struct sockaddr *)&loc, &len) == 0) {
            char ip[INET_ADDRSTRLEN];
            if (inet_ntop(AF_INET, &loc.sin_addr, ip, sizeof(ip)) != NULL &&
                strcmp(ip, "0.0.0.0") != 0) {
                gs_bld_append(out, ip, strlen(ip));
                ok = true;
            }
        }
    }
    lw_close_raw(fd);
    return ok;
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
static uint32_t lw_adler32_raw(const uint8_t *data, int64_t len) {
    uint32_t a = 1, b = 0;
    int64_t i = 0;
    while (i < len) {
        int64_t blk = len - i;
        if (blk > 5552) blk = 5552;
        for (int64_t k = 0; k < blk; k++) {
            a += data[i + k];
            b += a;
        }
        a %= 65521u;
        b %= 65521u;
        i += blk;
    }
    return (b << 16) | a;
}

uint32_t lw_adler32(lw_sl_u8 data) {
    return lw_adler32_raw(data.data, data.len);
}

/* ==================== RFC 1951 Raw DEFLATE & RFC 1950 Zlib ==================== */

#define LW_FLATE_MAX_OUT (16 * 1024 * 1024)
#define LW_FLATE_WIN_SIZE 32768
#define LW_FLATE_WIN_MASK (LW_FLATE_WIN_SIZE - 1)
#define LW_FLATE_HASH_BITS 15
#define LW_FLATE_HASH_SIZE (1 << LW_FLATE_HASH_BITS)
#define LW_FLATE_HASH_MASK (LW_FLATE_HASH_SIZE - 1)

static const uint16_t k_len_base[29] = {
    3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,
    35,43,51,59,67,83,99,115,131,163,195,227,258
};
static const uint8_t k_len_extra[29] = {
    0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,
    3,3,3,3,4,4,4,4,5,5,5,5,0
};
static const uint16_t k_dist_base[30] = {
    1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,
    257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577
};
static const uint8_t k_dist_extra[30] = {
    0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,
    7,7,8,8,9,9,10,10,11,11,12,12,13,13
};
static const uint8_t k_cl_order[19] = {
    16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15
};

static uint16_t lw_bitrev16(uint16_t v, int bits) {
    uint16_t r = 0;
    for (int i = 0; i < bits; i++) {
        r = (uint16_t)((r << 1) | (v & 1u));
        v >>= 1;
    }
    return r;
}

/* ---------- Inflate (RFC 1951) ---------- */

typedef struct {
    const uint8_t *src;
    int64_t len;
    int64_t pos;
    uint64_t bitbuf;
    int bitcnt;
} lw_bitreader;

static inline bool lw_br_ensure(lw_bitreader *br, int n) {
    while (br->bitcnt < n) {
        if (br->pos >= br->len) return false;
        br->bitbuf |= ((uint64_t)br->src[br->pos++]) << br->bitcnt;
        br->bitcnt += 8;
    }
    return true;
}

static inline bool lw_br_read(lw_bitreader *br, int n, uint32_t *out) {
    if (n == 0) { *out = 0; return true; }
    if (!lw_br_ensure(br, n)) return false;
    *out = (uint32_t)(br->bitbuf & ((1ULL << n) - 1ULL));
    br->bitbuf >>= n;
    br->bitcnt -= n;
    return true;
}

static inline void lw_br_align_byte(lw_bitreader *br) {
    int drop = br->bitcnt & 7;
    br->bitbuf >>= drop;
    br->bitcnt -= drop;
}

static inline int64_t lw_br_bytes_consumed(const lw_bitreader *br) {
    return br->pos - (int64_t)(br->bitcnt / 8);
}

#define LW_FAST_BITS 9
#define LW_FAST_SIZE (1 << LW_FAST_BITS)
#define LW_FAST_MASK (LW_FAST_SIZE - 1)

typedef struct {
    uint16_t fast[LW_FAST_SIZE]; /* (bits << 12) | sym; 0 = slow/invalid */
    uint16_t count[16];
    uint16_t symbol[288];
    int max_bits;
    int total_syms;
} lw_huff_dec;

static bool lw_huff_dec_build(lw_huff_dec *h, const uint8_t *lengths, int nsyms, bool allow_empty) {
    memset(h, 0, sizeof(*h));
    if (nsyms <= 0 || nsyms > 288) return false;

    for (int i = 0; i < nsyms; i++) {
        if (lengths[i] > 15) return false;
        if (lengths[i] > 0) {
            h->count[lengths[i]]++;
            if (lengths[i] > h->max_bits) h->max_bits = lengths[i];
        }
    }

    int left = 1;
    for (int len = 1; len <= 15; len++) {
        left <<= 1;
        left -= (int)h->count[len];
        if (left < 0) return false; /* oversubscribed */
    }
    if (h->max_bits == 0) {
        return allow_empty;
    }
    /* Reject incomplete trees except valid single-symbol trees (len 1, count[1]==1). */
    if (left > 0 && !(h->max_bits == 1 && h->count[1] == 1)) {
        return false;
    }

    uint16_t offs[16];
    uint16_t total = 0;
    for (int len = 1; len <= 15; len++) {
        offs[len] = total;
        total = (uint16_t)(total + h->count[len]);
    }
    h->total_syms = (int)total;

    for (int sym = 0; sym < nsyms; sym++) {
        uint8_t l = lengths[sym];
        if (l > 0) {
            h->symbol[offs[l]++] = (uint16_t)sym;
        }
    }

    /* Populate fast lookup table for codes up to LW_FAST_BITS. */
    uint32_t code = 0;
    int idx = 0;
    for (int len = 1; len <= h->max_bits; len++) {
        for (int k = 0; k < (int)h->count[len]; k++) {
            uint16_t sym = h->symbol[idx++];
            if (len <= LW_FAST_BITS) {
                uint16_t rev = lw_bitrev16((uint16_t)code, len);
                uint16_t entry = (uint16_t)(((uint32_t)len << 12) | sym);
                uint32_t step = 1u << len;
                for (uint32_t slot = rev; slot < LW_FAST_SIZE; slot += step) {
                    h->fast[slot] = entry;
                }
            }
            code++;
        }
        code <<= 1;
    }
    return true;
}

static bool lw_huff_decode_sym(lw_bitreader *br, const lw_huff_dec *h, uint16_t *out_sym) {
    if (h->max_bits == 0) return false;

    /* Refill up to 15 bits opportunistically without failing at EOF for short codes. */
    while (br->bitcnt < 15 && br->pos < br->len) {
        br->bitbuf |= ((uint64_t)br->src[br->pos++]) << br->bitcnt;
        br->bitcnt += 8;
    }

    if (br->bitcnt > 0) {
        uint16_t entry = h->fast[br->bitbuf & LW_FAST_MASK];
        if (entry != 0) {
            int bits = (int)(entry >> 12);
            if (bits <= br->bitcnt) {
                br->bitbuf >>= bits;
                br->bitcnt -= bits;
                *out_sym = (uint16_t)(entry & 0x0FFFu);
                return true;
            }
        }
    }

    /* Slow canonical decode bit-by-bit (handles 10..15 bit codes and tight EOF). */
    int code = 0;
    int first = 0;
    int index = 0;
    for (int len = 1; len <= h->max_bits; len++) {
        uint32_t bit = 0;
        if (!lw_br_read(br, 1, &bit)) return false;
        code = (code << 1) | (int)bit;
        int cnt = (int)h->count[len];
        if (code - cnt < first) {
            *out_sym = h->symbol[index + (code - first)];
            return true;
        }
        index += cnt;
        first = (first + cnt) << 1;
    }
    return false;
}

typedef struct {
    uint8_t *data;
    int64_t len;
    int64_t cap;
    int64_t max_out;
} lw_outbuf;

static bool lw_ob_reserve(lw_outbuf *ob, int64_t extra) {
    if (extra < 0 || ob->len > ob->max_out - extra) return false;
    int64_t need = ob->len + extra;
    if (need <= ob->cap) return true;
    int64_t ncap = ob->cap > 0 ? ob->cap : 4096;
    while (ncap < need) {
        if (ncap > ob->max_out / 2) {
            ncap = ob->max_out;
            break;
        }
        ncap *= 2;
    }
    if (ncap < need) ncap = need;
    uint8_t *p = (uint8_t *)realloc(ob->data, (size_t)ncap);
    if (!p) return false;
    ob->data = p;
    ob->cap = ncap;
    return true;
}

static bool lw_inflate_raw_buf(const uint8_t *src, int64_t src_len, int64_t max_out,
                               lw_outbuf *ob, int64_t *out_consumed) {
    if (src_len < 0 || (src_len > 0 && !src)) return false;
    if (max_out <= 0 || max_out > LW_FLATE_MAX_OUT) max_out = LW_FLATE_MAX_OUT;
    ob->data = NULL;
    ob->len = 0;
    ob->cap = 0;
    ob->max_out = max_out;

    lw_bitreader br;
    br.src = src;
    br.len = src_len;
    br.pos = 0;
    br.bitbuf = 0;
    br.bitcnt = 0;

    lw_huff_dec lit_dec, dist_dec, cl_dec;
    bool bfinal = false;
    while (!bfinal) {
        uint32_t hdr = 0;
        if (!lw_br_read(&br, 3, &hdr)) return false;
        bfinal = (hdr & 1u) != 0;
        uint32_t btype = (hdr >> 1) & 3u;

        if (btype == 0) {
            lw_br_align_byte(&br);
            uint32_t blen = 0, bnlen = 0;
            if (!lw_br_read(&br, 16, &blen)) return false;
            if (!lw_br_read(&br, 16, &bnlen)) return false;
            if ((blen ^ 0xFFFFu) != bnlen) return false;
            int64_t cur_pos = lw_br_bytes_consumed(&br);
            if (cur_pos < 0 || cur_pos + (int64_t)blen > src_len) return false;
            if (!lw_ob_reserve(ob, (int64_t)blen)) return false;
            if (blen > 0) {
                memcpy(ob->data + ob->len, src + cur_pos, (size_t)blen);
                ob->len += (int64_t)blen;
            }
            br.pos = cur_pos + (int64_t)blen;
            br.bitbuf = 0;
            br.bitcnt = 0;
            continue;
        } else if (btype == 1) {
            uint8_t ll[288], dl[32];
            for (int i = 0; i <= 143; i++) ll[i] = 8;
            for (int i = 144; i <= 255; i++) ll[i] = 9;
            for (int i = 256; i <= 279; i++) ll[i] = 7;
            for (int i = 280; i <= 287; i++) ll[i] = 8;
            for (int i = 0; i < 32; i++) dl[i] = 5;
            if (!lw_huff_dec_build(&lit_dec, ll, 288, false)) return false;
            if (!lw_huff_dec_build(&dist_dec, dl, 32, false)) return false;
        } else if (btype == 2) {
            uint32_t hlit_r = 0, hdist_r = 0, hclen_r = 0;
            if (!lw_br_read(&br, 5, &hlit_r)) return false;
            if (!lw_br_read(&br, 5, &hdist_r)) return false;
            if (!lw_br_read(&br, 4, &hclen_r)) return false;
            int hlit = (int)hlit_r + 257;
            int hdist = (int)hdist_r + 1;
            int hclen = (int)hclen_r + 4;
            if (hlit > 286 || hdist > 30) return false;

            uint8_t cl_lens[19];
            memset(cl_lens, 0, sizeof(cl_lens));
            for (int i = 0; i < hclen; i++) {
                uint32_t v = 0;
                if (!lw_br_read(&br, 3, &v)) return false;
                cl_lens[k_cl_order[i]] = (uint8_t)v;
            }
            if (!lw_huff_dec_build(&cl_dec, cl_lens, 19, false)) return false;

            uint8_t all_lens[286 + 30];
            int total = hlit + hdist;
            int idx = 0;
            while (idx < total) {
                uint16_t sym = 0;
                if (!lw_huff_decode_sym(&br, &cl_dec, &sym)) return false;
                if (sym < 16) {
                    all_lens[idx++] = (uint8_t)sym;
                } else if (sym == 16) {
                    if (idx == 0) return false;
                    uint32_t rep = 0;
                    if (!lw_br_read(&br, 2, &rep)) return false;
                    int cnt = (int)rep + 3;
                    if (idx + cnt > total) return false;
                    uint8_t prev = all_lens[idx - 1];
                    for (int k = 0; k < cnt; k++) all_lens[idx++] = prev;
                } else if (sym == 17) {
                    uint32_t rep = 0;
                    if (!lw_br_read(&br, 3, &rep)) return false;
                    int cnt = (int)rep + 3;
                    if (idx + cnt > total) return false;
                    for (int k = 0; k < cnt; k++) all_lens[idx++] = 0;
                } else if (sym == 18) {
                    uint32_t rep = 0;
                    if (!lw_br_read(&br, 7, &rep)) return false;
                    int cnt = (int)rep + 11;
                    if (idx + cnt > total) return false;
                    for (int k = 0; k < cnt; k++) all_lens[idx++] = 0;
                } else {
                    return false;
                }
            }
            if (all_lens[256] == 0) return false;
            if (!lw_huff_dec_build(&lit_dec, all_lens, hlit, false)) return false;
            if (!lw_huff_dec_build(&dist_dec, all_lens + hlit, hdist, true)) return false;
        } else {
            return false; /* reserved BTYPE=3 */
        }

        /* Decode compressed block symbols. */
        for (;;) {
            uint16_t sym = 0;
            if (!lw_huff_decode_sym(&br, &lit_dec, &sym)) return false;
            if (sym < 256) {
                if (!lw_ob_reserve(ob, 1)) return false;
                ob->data[ob->len++] = (uint8_t)sym;
            } else if (sym == 256) {
                break;
            } else {
                int lidx = (int)sym - 257;
                if (lidx < 0 || lidx >= 29) return false;
                uint32_t lextra = 0;
                if (k_len_extra[lidx] > 0 && !lw_br_read(&br, k_len_extra[lidx], &lextra)) return false;
                int64_t mlen = (int64_t)k_len_base[lidx] + (int64_t)lextra;

                uint16_t dsym = 0;
                if (!lw_huff_decode_sym(&br, &dist_dec, &dsym)) return false;
                if (dsym >= 30) return false;
                uint32_t dextra = 0;
                if (k_dist_extra[dsym] > 0 && !lw_br_read(&br, k_dist_extra[dsym], &dextra)) return false;
                int64_t dist = (int64_t)k_dist_base[dsym] + (int64_t)dextra;
                if (dist <= 0 || dist > ob->len) return false;
                if (!lw_ob_reserve(ob, mlen)) return false;

                uint8_t *dst = ob->data + ob->len;
                const uint8_t *ref = dst - dist;
                for (int64_t k = 0; k < mlen; k++) {
                    dst[k] = ref[k];
                }
                ob->len += mlen;
            }
        }
    }

    lw_br_align_byte(&br);
    if (out_consumed) *out_consumed = lw_br_bytes_consumed(&br);
    return true;
}

/* ---------- Deflate (RFC 1951: Stored + Fixed + Dynamic Huffman LZ77) ---------- */

typedef struct {
    lw_outbuf *ob;
    uint64_t bitbuf;
    int bitcnt;
    bool err;
} lw_bitwriter;

static void lw_bw_put(lw_bitwriter *bw, uint32_t bits, int n) {
    if (bw->err || n <= 0) return;
    bw->bitbuf |= ((uint64_t)(bits & ((1ULL << n) - 1ULL))) << bw->bitcnt;
    bw->bitcnt += n;
    while (bw->bitcnt >= 8) {
        if (!lw_ob_reserve(bw->ob, 1)) { bw->err = true; return; }
        bw->ob->data[bw->ob->len++] = (uint8_t)(bw->bitbuf & 0xFFu);
        bw->bitbuf >>= 8;
        bw->bitcnt -= 8;
    }
}

static void lw_bw_flush(lw_bitwriter *bw) {
    if (bw->err) return;
    if (bw->bitcnt > 0) {
        if (!lw_ob_reserve(bw->ob, 1)) { bw->err = true; return; }
        bw->ob->data[bw->ob->len++] = (uint8_t)(bw->bitbuf & 0xFFu);
        bw->bitbuf = 0;
        bw->bitcnt = 0;
    }
}

static void lw_bw_write_stored(lw_bitwriter *bw, const uint8_t *data, int64_t len, bool final_blk) {
    int64_t pos = 0;
    do {
        int64_t rem = len - pos;
        uint16_t chunk = (rem > 65535) ? 65535u : (uint16_t)rem;
        bool is_last = final_blk && (pos + chunk >= len);
        lw_bw_put(bw, is_last ? 1u : 0u, 3); /* bfinal | (BTYPE=00 << 1) */
        lw_bw_flush(bw);
        if (bw->err || !lw_ob_reserve(bw->ob, 4 + (int64_t)chunk)) { bw->err = true; return; }
        uint16_t nlen = (uint16_t)(~chunk);
        bw->ob->data[bw->ob->len++] = (uint8_t)(chunk & 0xFFu);
        bw->ob->data[bw->ob->len++] = (uint8_t)((chunk >> 8) & 0xFFu);
        bw->ob->data[bw->ob->len++] = (uint8_t)(nlen & 0xFFu);
        bw->ob->data[bw->ob->len++] = (uint8_t)((nlen >> 8) & 0xFFu);
        if (chunk > 0) {
            memcpy(bw->ob->data + bw->ob->len, data + pos, chunk);
            bw->ob->len += chunk;
        }
        pos += chunk;
    } while (pos < len);
}

/* Length-limited canonical Huffman encoder table builder (max_bits <= 15). */
static void lw_huff_build_lengths(const uint32_t *freq, int nsyms, int max_bits, uint8_t *lengths) {
    memset(lengths, 0, (size_t)nsyms);
    int syms[288];
    int n = 0;
    for (int i = 0; i < nsyms; i++) {
        if (freq[i] > 0) syms[n++] = i;
    }
    if (n == 0) return;
    if (n == 1) {
        lengths[syms[0]] = 1;
        return;
    }

    /* Sort active symbols by ascending frequency (insertion sort; n <= 286). */
    for (int i = 1; i < n; i++) {
        int key = syms[i];
        uint32_t fk = freq[key];
        int j = i - 1;
        while (j >= 0 && freq[syms[j]] > fk) {
            syms[j + 1] = syms[j];
            j--;
        }
        syms[j + 1] = key;
    }

    /* Build binary Huffman tree using two-queue merge (O(n)). */
    uint64_t weight[576];
    int parent[576];
    int depth[576];
    for (int i = 0; i < n; i++) {
        weight[i] = freq[syms[i]];
        parent[i] = -1;
        depth[i] = 0;
    }
    int leaf_idx = 0;
    int node_read = n;
    int node_write = n;
    for (int step = 0; step < n - 1; step++) {
        int c[2];
        for (int k = 0; k < 2; k++) {
            if (leaf_idx < n && (node_read >= node_write || weight[leaf_idx] <= weight[node_read])) {
                c[k] = leaf_idx++;
            } else {
                c[k] = node_read++;
            }
        }
        weight[node_write] = weight[c[0]] + weight[c[1]];
        parent[c[0]] = node_write;
        parent[c[1]] = node_write;
        parent[node_write] = -1;
        node_write++;
    }

    int bl_count[32];
    memset(bl_count, 0, sizeof(bl_count));
    depth[node_write - 1] = 0;
    for (int i = node_write - 2; i >= 0; i--) {
        depth[i] = depth[parent[i]] + 1;
    }
    bool overflow = false;
    for (int i = 0; i < n; i++) {
        int d = depth[i];
        if (d > max_bits) { d = max_bits; overflow = true; }
        bl_count[d]++;
    }

    /* Enforce exact Kraft inequality sum(bl_count[L] * 2^(max_bits - L)) == 2^max_bits. */
    if (overflow) {
        uint32_t limit = 1u << max_bits;
        uint32_t kraft = 0;
        for (int l = 1; l <= max_bits; l++) {
            kraft += (uint32_t)bl_count[l] << (max_bits - l);
        }
        while (kraft > limit) {
            int l = max_bits - 1;
            while (l >= 1 && bl_count[l] == 0) l--;
            if (l < 1) break;
            bl_count[l]--;
            bl_count[l + 1]++;
            kraft -= 1u << (max_bits - l - 1);
        }
        while (kraft < limit) {
            bool moved = false;
            for (int l = 2; l <= max_bits; l++) {
                uint32_t step = 1u << (max_bits - l);
                if (bl_count[l] > 0 && kraft + step <= limit) {
                    bl_count[l]--;
                    bl_count[l - 1]++;
                    kraft += step;
                    moved = true;
                    break;
                }
            }
            if (!moved) break;
        }
    }

    /* Assign shortest lengths to most frequent symbols (syms is sorted ascending). */
    int pos = n - 1;
    for (int l = 1; l <= max_bits; l++) {
        for (int k = 0; k < bl_count[l] && pos >= 0; k++) {
            lengths[syms[pos--]] = (uint8_t)l;
        }
    }
}

static void lw_huff_build_codes(const uint8_t *lengths, int nsyms, uint16_t *codes) {
    uint16_t bl_count[16];
    uint16_t next_code[16];
    memset(bl_count, 0, sizeof(bl_count));
    for (int i = 0; i < nsyms; i++) {
        if (lengths[i] > 0) bl_count[lengths[i]]++;
    }
    uint16_t code = 0;
    next_code[0] = 0;
    for (int bits = 1; bits <= 15; bits++) {
        code = (uint16_t)((code + bl_count[bits - 1]) << 1);
        next_code[bits] = code;
    }
    for (int i = 0; i < nsyms; i++) {
        uint8_t l = lengths[i];
        if (l > 0) {
            codes[i] = lw_bitrev16(next_code[l]++, l);
        } else {
            codes[i] = 0;
        }
    }
}

static int lw_len_to_code(int len) {
    for (int i = 0; i < 29; i++) {
        int next_b = (i < 28) ? (int)k_len_base[i + 1] : 259;
        if (len < next_b) return i;
    }
    return 28;
}

static int lw_dist_to_code(int dist) {
    for (int i = 0; i < 30; i++) {
        int next_b = (i < 29) ? (int)k_dist_base[i + 1] : 32769;
        if (dist < next_b) return i;
    }
    return 29;
}

typedef struct {
    uint16_t lit_or_len; /* < 256 literal, >= 257 match len (stored as 256 + len) */
    uint16_t dist;       /* 0 for literal, 1..32768 for match */
} lw_lz_tok;

#define LW_TOK_CAP 32768

static void lw_emit_tokens(lw_bitwriter *bw, const lw_lz_tok *toks, int ntoks,
                           const uint8_t *blk_src, int64_t blk_len, bool is_final) {
    /* Frequency tables */
    uint32_t lit_freq[286];
    uint32_t dist_freq[30];
    memset(lit_freq, 0, sizeof(lit_freq));
    memset(dist_freq, 0, sizeof(dist_freq));
    lit_freq[256] = 1; /* EOB */

    for (int i = 0; i < ntoks; i++) {
        if (toks[i].dist == 0) {
            lit_freq[toks[i].lit_or_len]++;
        } else {
            int mlen = (int)toks[i].lit_or_len - 256;
            lit_freq[257 + lw_len_to_code(mlen)]++;
            dist_freq[lw_dist_to_code((int)toks[i].dist)]++;
        }
    }

    /* Fixed Huffman lengths */
    uint8_t fix_ll[288], fix_dl[32];
    uint16_t fix_lc[288], fix_dc[32];
    for (int i = 0; i <= 143; i++) fix_ll[i] = 8;
    for (int i = 144; i <= 255; i++) fix_ll[i] = 9;
    for (int i = 256; i <= 279; i++) fix_ll[i] = 7;
    for (int i = 280; i <= 287; i++) fix_ll[i] = 8;
    for (int i = 0; i < 32; i++) fix_dl[i] = 5;
    lw_huff_build_codes(fix_ll, 288, fix_lc);
    lw_huff_build_codes(fix_dl, 32, fix_dc);

    /* Compute fixed Huffman bit cost */
    uint64_t fixed_bits = 3;
    for (int i = 0; i < 286; i++) {
        if (lit_freq[i] > 0) {
            uint64_t eb = (i >= 257) ? k_len_extra[i - 257] : 0;
            fixed_bits += (uint64_t)lit_freq[i] * ((uint64_t)fix_ll[i] + eb);
        }
    }
    for (int i = 0; i < 30; i++) {
        if (dist_freq[i] > 0) {
            fixed_bits += (uint64_t)dist_freq[i] * (5ULL + (uint64_t)k_dist_extra[i]);
        }
    }

    /* Dynamic Huffman lengths */
    uint8_t dyn_ll[286], dyn_dl[30];
    lw_huff_build_lengths(lit_freq, 286, 15, dyn_ll);
    lw_huff_build_lengths(dist_freq, 30, 15, dyn_dl);

    int hlit = 286;
    while (hlit > 257 && dyn_ll[hlit - 1] == 0) hlit--;
    int hdist = 30;
    while (hdist > 1 && dyn_dl[hdist - 1] == 0) hdist--;
    /* Ensure at least 1 distance symbol in dynamic header (RFC 1951 allows single 0-length or 1-length). */
    bool any_dist = false;
    for (int i = 0; i < hdist; i++) { if (dyn_dl[i] > 0) { any_dist = true; break; } }
    if (!any_dist) { dyn_dl[0] = 1; hdist = 1; }

    /* RLE-encode combined lengths for code-length Huffman tree */
    uint8_t combined[286 + 30];
    memcpy(combined, dyn_ll, (size_t)hlit);
    memcpy(combined + hlit, dyn_dl, (size_t)hdist);
    int total_lens = hlit + hdist;

    uint8_t rle_sym[320];
    uint8_t rle_ext[320];
    int nrle = 0;
    uint32_t cl_freq[19];
    memset(cl_freq, 0, sizeof(cl_freq));

    int idx = 0;
    while (idx < total_lens) {
        uint8_t v = combined[idx];
        int run = 1;
        while (idx + run < total_lens && combined[idx + run] == v) run++;
        int orig_run = run;
        if (v == 0) {
            while (run >= 11) {
                int c = run > 138 ? 138 : run;
                rle_sym[nrle] = 18; rle_ext[nrle] = (uint8_t)(c - 11); nrle++;
                cl_freq[18]++;
                run -= c;
            }
            if (run >= 3) {
                rle_sym[nrle] = 17; rle_ext[nrle] = (uint8_t)(run - 3); nrle++;
                cl_freq[17]++;
                run = 0;
            }
            while (run-- > 0) {
                rle_sym[nrle] = 0; rle_ext[nrle] = 0; nrle++;
                cl_freq[0]++;
            }
        } else {
            rle_sym[nrle] = v; rle_ext[nrle] = 0; nrle++;
            cl_freq[v]++;
            run--;
            while (run >= 3) {
                int c = run > 6 ? 6 : run;
                rle_sym[nrle] = 16; rle_ext[nrle] = (uint8_t)(c - 3); nrle++;
                cl_freq[16]++;
                run -= c;
            }
            while (run-- > 0) {
                rle_sym[nrle] = v; rle_ext[nrle] = 0; nrle++;
                cl_freq[v]++;
            }
        }
        idx += orig_run;
    }

    uint8_t cl_lens[19];
    uint16_t cl_codes[19];
    lw_huff_build_lengths(cl_freq, 19, 7, cl_lens);
    lw_huff_build_codes(cl_lens, 19, cl_codes);

    int hclen = 19;
    while (hclen > 4 && cl_lens[k_cl_order[hclen - 1]] == 0) hclen--;

    /* Compute dynamic Huffman bit cost */
    uint64_t dyn_bits = 3 + 5 + 5 + 4 + (uint64_t)hclen * 3;
    for (int i = 0; i < nrle; i++) {
        uint8_t s = rle_sym[i];
        dyn_bits += cl_lens[s];
        if (s == 16) dyn_bits += 2;
        else if (s == 17) dyn_bits += 3;
        else if (s == 18) dyn_bits += 7;
    }
    for (int i = 0; i < 286; i++) {
        if (lit_freq[i] > 0) {
            uint64_t eb = (i >= 257) ? k_len_extra[i - 257] : 0;
            dyn_bits += (uint64_t)lit_freq[i] * ((uint64_t)dyn_ll[i] + eb);
        }
    }
    for (int i = 0; i < 30; i++) {
        if (dist_freq[i] > 0) {
            dyn_bits += (uint64_t)dist_freq[i] * ((uint64_t)dyn_dl[i] + (uint64_t)k_dist_extra[i]);
        }
    }

    /* Stored block bit cost (approximate upper bound including byte align + 4-byte header per 64K) */
    int64_t stored_blocks = (blk_len == 0) ? 1 : ((blk_len + 65534) / 65535);
    uint64_t stored_bits = (uint64_t)stored_blocks * 40ULL + (uint64_t)blk_len * 8ULL;

    if (stored_bits < fixed_bits && stored_bits < dyn_bits) {
        lw_bw_write_stored(bw, blk_src, blk_len, is_final);
        return;
    }

    const uint8_t *use_ll = fix_ll;
    const uint8_t *use_dl = fix_dl;
    uint16_t dyn_lc[286], dyn_dc[30];
    const uint16_t *use_lc = fix_lc;
    const uint16_t *use_dc = fix_dc;

    if (dyn_bits < fixed_bits) {
        lw_huff_build_codes(dyn_ll, 286, dyn_lc);
        lw_huff_build_codes(dyn_dl, 30, dyn_dc);
        use_ll = dyn_ll;
        use_dl = dyn_dl;
        use_lc = dyn_lc;
        use_dc = dyn_dc;

        lw_bw_put(bw, (is_final ? 1u : 0u) | (2u << 1), 3); /* BTYPE=10 dynamic */
        lw_bw_put(bw, (uint32_t)(hlit - 257), 5);
        lw_bw_put(bw, (uint32_t)(hdist - 1), 5);
        lw_bw_put(bw, (uint32_t)(hclen - 4), 4);
        for (int i = 0; i < hclen; i++) {
            lw_bw_put(bw, cl_lens[k_cl_order[i]], 3);
        }
        for (int i = 0; i < nrle; i++) {
            uint8_t s = rle_sym[i];
            lw_bw_put(bw, cl_codes[s], cl_lens[s]);
            if (s == 16) lw_bw_put(bw, rle_ext[i], 2);
            else if (s == 17) lw_bw_put(bw, rle_ext[i], 3);
            else if (s == 18) lw_bw_put(bw, rle_ext[i], 7);
        }
    } else {
        lw_bw_put(bw, (is_final ? 1u : 0u) | (1u << 1), 3); /* BTYPE=01 fixed */
    }

    for (int i = 0; i < ntoks; i++) {
        if (toks[i].dist == 0) {
            uint16_t lit = toks[i].lit_or_len;
            lw_bw_put(bw, use_lc[lit], use_ll[lit]);
        } else {
            int mlen = (int)toks[i].lit_or_len - 256;
            int lc = lw_len_to_code(mlen);
            int dc = lw_dist_to_code((int)toks[i].dist);
            lw_bw_put(bw, use_lc[257 + lc], use_ll[257 + lc]);
            if (k_len_extra[lc] > 0) {
                lw_bw_put(bw, (uint32_t)(mlen - k_len_base[lc]), k_len_extra[lc]);
            }
            lw_bw_put(bw, use_dc[dc], use_dl[dc]);
            if (k_dist_extra[dc] > 0) {
                lw_bw_put(bw, (uint32_t)((int)toks[i].dist - k_dist_base[dc]), k_dist_extra[dc]);
            }
        }
    }
    lw_bw_put(bw, use_lc[256], use_ll[256]); /* EOB */
}

static inline uint32_t lw_lz_hash3(const uint8_t *p) {
    return (((uint32_t)p[0] << 10) ^ ((uint32_t)p[1] << 5) ^ (uint32_t)p[2]) & LW_FLATE_HASH_MASK;
}

#if defined(_MSC_VER)
#define LW_THREAD_LOCAL __declspec(thread)
#elif defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L && !defined(__STDC_NO_THREADS__)
#define LW_THREAD_LOCAL _Thread_local
#elif defined(__GNUC__) || defined(__clang__)
#define LW_THREAD_LOCAL __thread
#else
#define LW_THREAD_LOCAL
#endif

typedef struct {
    int32_t   head[LW_FLATE_HASH_SIZE];
    int32_t   prev[LW_FLATE_WIN_SIZE];
    lw_lz_tok toks[LW_TOK_CAP];
} lw_deflate_scratch;

static LW_THREAD_LOCAL lw_deflate_scratch g_lw_deflate_scratch;

static bool lw_deflate_raw_buf(const uint8_t *src, int64_t src_len, int32_t level, lw_outbuf *ob) {
    if (src_len < 0 || (src_len > 0 && !src)) return false;
    int64_t max_out = src_len + (src_len / 16) + 1024;
    if (max_out > LW_FLATE_MAX_OUT + 65536) max_out = LW_FLATE_MAX_OUT + 65536;
    ob->data = NULL;
    ob->len = 0;
    ob->cap = 0;
    ob->max_out = max_out;

    lw_bitwriter bw;
    bw.ob = ob;
    bw.bitbuf = 0;
    bw.bitcnt = 0;
    bw.err = false;

    if (level <= 0 || src_len == 0) {
        if (src_len == 0) {
            /* Minimal 2-byte empty final fixed block (0x03 0x00), matches Go compress/flate. */
            lw_bw_put(&bw, 1u | (1u << 1), 3); /* final + fixed */
            lw_bw_put(&bw, 0u, 7);             /* EOB (code 0, 7 bits) */
            lw_bw_flush(&bw);
        } else {
            lw_bw_write_stored(&bw, src, src_len, true);
        }
        return !bw.err;
    }

    int max_chain = 16;
    if (level <= 2) max_chain = 4;
    else if (level <= 5) max_chain = 16;
    else if (level <= 8) max_chain = 48;
    else max_chain = 128;
    bool use_lazy = (level >= 4);

    lw_deflate_scratch *scratch = &g_lw_deflate_scratch;
    int32_t *head = scratch->head;
    int32_t *prev = scratch->prev;
    lw_lz_tok *toks = scratch->toks;
    memset(head, 0xFF, sizeof(scratch->head));
    memset(prev, 0xFF, sizeof(scratch->prev));

    int ntoks = 0;
    int64_t blk_start = 0;
    int64_t pos = 0;

    while (pos < src_len) {
        int best_len = 0;
        int best_dist = 0;

        if (pos + 3 <= src_len) {
            uint32_t h = lw_lz_hash3(src + pos);
            int32_t cand = head[h];
            prev[pos & LW_FLATE_WIN_MASK] = cand;
            head[h] = (int32_t)pos;

            int chain = 0;
            int64_t max_mlen = src_len - pos;
            if (max_mlen > 258) max_mlen = 258;

            while (cand >= 0 && chain < max_chain) {
                int64_t dist = pos - (int64_t)cand;
                if (dist <= 0 || dist > LW_FLATE_WIN_SIZE) break;
                if (src[cand + best_len] == src[pos + best_len] &&
                    src[cand] == src[pos] && src[cand + 1] == src[pos + 1] && src[cand + 2] == src[pos + 2]) {
                    int mlen = 3;
                    while (mlen < max_mlen && src[cand + mlen] == src[pos + mlen]) mlen++;
                    if (mlen > best_len) {
                        best_len = mlen;
                        best_dist = (int)dist;
                        if (mlen >= max_mlen) break;
                    }
                }
                int32_t next_cand = prev[cand & LW_FLATE_WIN_MASK];
                if (next_cand >= cand) break;
                cand = next_cand;
                chain++;
            }
        }

        /* Optional 1-step lazy matching: emit literal if pos+1 yields a longer match. */
        if (use_lazy && best_len >= 3 && best_len < 64 && pos + best_len + 2 <= src_len) {
            uint32_t h2 = lw_lz_hash3(src + pos + 1);
            int32_t cand2 = head[h2];
            int chain2 = 0;
            int64_t max_m2 = src_len - (pos + 1);
            if (max_m2 > 258) max_m2 = 258;
            int best_len2 = best_len;
            while (cand2 >= 0 && chain2 < (max_chain / 2 + 1) && best_len2 < max_m2) {
                int64_t dist2 = (pos + 1) - (int64_t)cand2;
                if (dist2 <= 0 || dist2 > LW_FLATE_WIN_SIZE) break;
                if (src[cand2 + best_len2] == src[pos + 1 + best_len2] &&
                    src[cand2] == src[pos + 1] && src[cand2 + 1] == src[pos + 2] && src[cand2 + 2] == src[pos + 3]) {
                    int mlen = 3;
                    while (mlen < max_m2 && src[cand2 + mlen] == src[pos + 1 + mlen]) mlen++;
                    if (mlen > best_len2) {
                        best_len2 = mlen;
                        break;
                    }
                }
                int32_t next_cand2 = prev[cand2 & LW_FLATE_WIN_MASK];
                if (next_cand2 >= cand2) break;
                cand2 = next_cand2;
                chain2++;
            }
            if (best_len2 > best_len + 1) {
                best_len = 0; /* Defer to next position */
            }
        }

        if (best_len >= 3) {
            toks[ntoks].lit_or_len = (uint16_t)(256 + best_len);
            toks[ntoks].dist = (uint16_t)best_dist;
            ntoks++;
            /* Insert intermediate positions into hash chain for better compression. */
            for (int k = 1; k < best_len; k++) {
                int64_t ip = pos + k;
                if (ip + 3 <= src_len) {
                    uint32_t ih = lw_lz_hash3(src + ip);
                    prev[ip & LW_FLATE_WIN_MASK] = head[ih];
                    head[ih] = (int32_t)ip;
                }
            }
            pos += best_len;
        } else {
            toks[ntoks].lit_or_len = src[pos];
            toks[ntoks].dist = 0;
            ntoks++;
            pos++;
        }

        if (ntoks >= LW_TOK_CAP || pos >= src_len) {
            bool is_final = (pos >= src_len);
            lw_emit_tokens(&bw, toks, ntoks, src + blk_start, pos - blk_start, is_final);
            ntoks = 0;
            blk_start = pos;
            if (bw.err) break;
        }
    }

    lw_bw_flush(&bw);
    return !bw.err;
}

bool lw_flate_compress(lw_sl_u8 src, int32_t level, gs_rref out) {
    lw_outbuf ob;
    bool ok = lw_deflate_raw_buf(src.data, src.len, level, &ob);
    if (ok && ob.len > 0) {
        gs_bld_append(out, ob.data, (size_t)ob.len);
    }
    free(ob.data);
    return ok;
}

bool lw_flate_decompress(lw_sl_u8 src, int64_t max_out, gs_rref out) {
    lw_outbuf ob;
    int64_t consumed = 0;
    bool ok = lw_inflate_raw_buf(src.data, src.len, max_out, &ob, &consumed);
    if (ok && ob.len > 0) {
        gs_bld_append(out, ob.data, (size_t)ob.len);
    }
    free(ob.data);
    return ok;
}

bool lw_zlib_compress(lw_sl_u8 src, int32_t level, gs_rref out) {
    lw_outbuf ob;
    bool ok = lw_deflate_raw_buf(src.data, src.len, level, &ob);
    if (!ok) {
        free(ob.data);
        return false;
    }
    uint8_t hdr[2];
    hdr[0] = 0x78u;
    if (level <= 0) hdr[1] = 0x01u;
    else if (level <= 5) hdr[1] = 0x5Eu;
    else if (level <= 8) hdr[1] = 0x9Cu;
    else hdr[1] = 0xDAu;

    uint32_t adler = lw_adler32_raw(src.data, src.len);
    uint8_t trl[4] = {
        (uint8_t)((adler >> 24) & 0xFFu),
        (uint8_t)((adler >> 16) & 0xFFu),
        (uint8_t)((adler >> 8) & 0xFFu),
        (uint8_t)(adler & 0xFFu)
    };
    gs_bld_append(out, hdr, 2);
    if (ob.len > 0) gs_bld_append(out, ob.data, (size_t)ob.len);
    gs_bld_append(out, trl, 4);
    free(ob.data);
    return true;
}

bool lw_zlib_decompress(lw_sl_u8 src, int64_t max_out, gs_rref out) {
    if (src.len < 6 || !src.data) return false;
    uint8_t cmf = src.data[0];
    uint8_t flg = src.data[1];
    if ((cmf & 0x0Fu) != 8u) return false;
    if ((cmf >> 4) > 7u) return false;
    if (((((uint32_t)cmf) << 8) | (uint32_t)flg) % 31u != 0u) return false;
    if ((flg & 0x20u) != 0u) return false; /* FDICT preset dictionary unsupported */

    lw_outbuf ob;
    int64_t consumed = 0;
    int64_t deflate_avail = src.len - 6;
    bool ok = lw_inflate_raw_buf(src.data + 2, deflate_avail, max_out, &ob, &consumed);
    if (!ok || consumed != deflate_avail) {
        free(ob.data);
        return false;
    }

    const uint8_t *t = src.data + 2 + consumed;
    uint32_t want_adler = ((uint32_t)t[0] << 24) | ((uint32_t)t[1] << 16) |
                          ((uint32_t)t[2] << 8) | (uint32_t)t[3];
    uint32_t got_adler = lw_adler32_raw(ob.data, ob.len);
    if (got_adler != want_adler) {
        free(ob.data);
        return false;
    }

    if (ob.len > 0) {
        gs_bld_append(out, ob.data, (size_t)ob.len);
    }
    free(ob.data);
    return true;
}

/* RFC 1950 zlib stream using valid stored DEFLATE blocks (preserved for backwards compat). */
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

/* ==================== Optional HTTP/HTTPS Helper (Dynamic WinHTTP on Windows) ==================== */

#ifdef _WIN32
typedef void *LW_HINTERNET;
typedef uint16_t LW_INTERNET_PORT;
typedef struct {
    DWORD dwStructSize;
    LPWSTR lpszScheme;
    DWORD dwSchemeLength;
    int nScheme;
    LPWSTR lpszHostName;
    DWORD dwHostNameLength;
    LW_INTERNET_PORT nPort;
    LPWSTR lpszUserName;
    DWORD dwUserNameLength;
    LPWSTR lpszPassword;
    DWORD dwPasswordLength;
    LPWSTR lpszUrlPath;
    DWORD dwUrlPathLength;
    LPWSTR lpszExtraInfo;
    DWORD dwExtraInfoLength;
} LW_URL_COMPONENTSW;

typedef LW_HINTERNET (WINAPI *pfn_WinHttpOpen)(LPCWSTR, DWORD, LPCWSTR, LPCWSTR, DWORD);
typedef BOOL (WINAPI *pfn_WinHttpSetTimeouts)(LW_HINTERNET, int, int, int, int);
typedef BOOL (WINAPI *pfn_WinHttpCrackUrl)(LPCWSTR, DWORD, DWORD, LW_URL_COMPONENTSW *);
typedef LW_HINTERNET (WINAPI *pfn_WinHttpConnect)(LW_HINTERNET, LPCWSTR, LW_INTERNET_PORT, DWORD);
typedef LW_HINTERNET (WINAPI *pfn_WinHttpOpenRequest)(LW_HINTERNET, LPCWSTR, LPCWSTR, LPCWSTR, LPCWSTR, LPCWSTR *, DWORD);
typedef BOOL (WINAPI *pfn_WinHttpAddRequestHeaders)(LW_HINTERNET, LPCWSTR, DWORD, DWORD);
typedef BOOL (WINAPI *pfn_WinHttpSendRequest)(LW_HINTERNET, LPCWSTR, DWORD, LPVOID, DWORD, DWORD, DWORD_PTR);
typedef BOOL (WINAPI *pfn_WinHttpReceiveResponse)(LW_HINTERNET, LPVOID);
typedef BOOL (WINAPI *pfn_WinHttpQueryHeaders)(LW_HINTERNET, DWORD, LPCWSTR, LPVOID, LPDWORD, LPDWORD);
typedef BOOL (WINAPI *pfn_WinHttpQueryDataAvailable)(LW_HINTERNET, LPDWORD);
typedef BOOL (WINAPI *pfn_WinHttpReadData)(LW_HINTERNET, LPVOID, DWORD, LPDWORD);
typedef BOOL (WINAPI *pfn_WinHttpCloseHandle)(LW_HINTERNET);

static int lw_utf8_to_wide(const uint8_t *src, int64_t len, WCHAR *dst, int dst_cap) {
    if (len <= 0) {
        if (dst_cap > 0) dst[0] = 0;
        return 0;
    }
    int n = MultiByteToWideChar(CP_UTF8, 0, (const char *)src, (int)len, dst, dst_cap - 1);
    if (n < 0) n = 0;
    dst[n] = 0;
    return n;
}
#endif

/*
 * Performs an HTTP/HTTPS request (method: "GET"/"POST", url, optional CRLF headers,
 * optional body, timeout_ms). Appends response body (capped at 4 MiB) to resp_out.
 * Returns HTTP status code (e.g. 200) or -1 on transport/platform error.
 */
int32_t lw_http_request(lw_sl_u8 method, lw_sl_u8 url, lw_sl_u8 headers,
                        lw_sl_u8 body, int32_t timeout_ms, gs_rref resp_out) {
#ifdef _WIN32
    if (method.len <= 0 || method.len > 16 || url.len <= 0 || url.len > 4096) return -1;
    if (body.len < 0 || body.len > (4 * 1024 * 1024)) return -1;

    static HMODULE hMod = NULL;
    static pfn_WinHttpOpen fnOpen = NULL;
    static pfn_WinHttpSetTimeouts fnTimeouts = NULL;
    static pfn_WinHttpCrackUrl fnCrack = NULL;
    static pfn_WinHttpConnect fnConnect = NULL;
    static pfn_WinHttpOpenRequest fnOpenReq = NULL;
    static pfn_WinHttpAddRequestHeaders fnAddHdrs = NULL;
    static pfn_WinHttpSendRequest fnSend = NULL;
    static pfn_WinHttpReceiveResponse fnRecv = NULL;
    static pfn_WinHttpQueryHeaders fnQueryHdrs = NULL;
    static pfn_WinHttpQueryDataAvailable fnQueryAvail = NULL;
    static pfn_WinHttpReadData fnRead = NULL;
    static pfn_WinHttpCloseHandle fnClose = NULL;
    static int loaded = 0;

    if (!loaded) {
        loaded = 1;
        hMod = LoadLibraryA("winhttp.dll");
        if (hMod) {
            fnOpen = (pfn_WinHttpOpen)GetProcAddress(hMod, "WinHttpOpen");
            fnTimeouts = (pfn_WinHttpSetTimeouts)GetProcAddress(hMod, "WinHttpSetTimeouts");
            fnCrack = (pfn_WinHttpCrackUrl)GetProcAddress(hMod, "WinHttpCrackUrl");
            fnConnect = (pfn_WinHttpConnect)GetProcAddress(hMod, "WinHttpConnect");
            fnOpenReq = (pfn_WinHttpOpenRequest)GetProcAddress(hMod, "WinHttpOpenRequest");
            fnAddHdrs = (pfn_WinHttpAddRequestHeaders)GetProcAddress(hMod, "WinHttpAddRequestHeaders");
            fnSend = (pfn_WinHttpSendRequest)GetProcAddress(hMod, "WinHttpSendRequest");
            fnRecv = (pfn_WinHttpReceiveResponse)GetProcAddress(hMod, "WinHttpReceiveResponse");
            fnQueryHdrs = (pfn_WinHttpQueryHeaders)GetProcAddress(hMod, "WinHttpQueryHeaders");
            fnQueryAvail = (pfn_WinHttpQueryDataAvailable)GetProcAddress(hMod, "WinHttpQueryDataAvailable");
            fnRead = (pfn_WinHttpReadData)GetProcAddress(hMod, "WinHttpReadData");
            fnClose = (pfn_WinHttpCloseHandle)GetProcAddress(hMod, "WinHttpCloseHandle");
        }
    }
    if (!fnOpen || !fnCrack || !fnConnect || !fnOpenReq || !fnSend ||
        !fnRecv || !fnQueryHdrs || !fnQueryAvail || !fnRead || !fnClose) {
        return -1;
    }

    WCHAR wmethod[32];
    WCHAR wurl[4100];
    WCHAR whost[512];
    WCHAR wpath[4100];
    whost[0] = 0;
    wpath[0] = 0;
    lw_utf8_to_wide(method.data, method.len, wmethod, 32);
    int wurl_len = lw_utf8_to_wide(url.data, url.len, wurl, 4100);
    if (wurl_len <= 0) return -1;

    LW_URL_COMPONENTSW uc;
    memset(&uc, 0, sizeof(uc));
    uc.dwStructSize = sizeof(uc);
    uc.lpszHostName = whost;
    uc.dwHostNameLength = 512;
    uc.lpszUrlPath = wpath;
    uc.dwUrlPathLength = 4100;
    if (!fnCrack(wurl, (DWORD)wurl_len, 0, &uc) || uc.dwHostNameLength == 0) return -1;

    /* WinHttpCrackUrl puts query in lpszExtraInfo unless dwExtraInfoLength == 0. */
    LW_HINTERNET hSess = fnOpen(L"LivingWorld/1.0", 0 /* WINHTTP_ACCESS_TYPE_DEFAULT_PROXY */, NULL, NULL, 0);
    if (!hSess) return -1;

    int tmo = timeout_ms > 0 ? timeout_ms : 10000;
    if (fnTimeouts) fnTimeouts(hSess, tmo, tmo, tmo, tmo);

    int32_t status = -1;
    LW_HINTERNET hConn = fnConnect(hSess, whost, uc.nPort, 0);
    LW_HINTERNET hReq = NULL;
    if (hConn) {
        DWORD req_flags = (uc.nScheme == 2 /* INTERNET_SCHEME_HTTPS */) ? 0x00800000u : 0u;
        hReq = fnOpenReq(hConn, wmethod, wpath[0] ? wpath : L"/", NULL, NULL, NULL, req_flags);
    }
    if (hReq) {
        if (headers.len > 0 && headers.len <= 8192 && fnAddHdrs) {
            WCHAR *whdrs = (WCHAR *)malloc((size_t)(headers.len + 2) * sizeof(WCHAR));
            if (whdrs) {
                int whlen = lw_utf8_to_wide(headers.data, headers.len, whdrs, (int)headers.len + 2);
                if (whlen > 0) {
                    fnAddHdrs(hReq, whdrs, (DWORD)whlen, 0x20000000u /* WINHTTP_ADDREQ_FLAG_ADD */);
                }
                free(whdrs);
            }
        }
        LPVOID opt_body = (body.len > 0) ? (LPVOID)body.data : NULL;
        DWORD body_len = (DWORD)body.len;
        if (fnSend(hReq, NULL, 0, opt_body, body_len, body_len, 0) && fnRecv(hReq, NULL)) {
            DWORD code = 0;
            DWORD code_sz = sizeof(code);
            /* WINHTTP_QUERY_STATUS_CODE (19) | WINHTTP_QUERY_FLAG_NUMBER (0x20000000) */
            if (fnQueryHdrs(hReq, 19u | 0x20000000u, NULL, &code, &code_sz, NULL)) {
                status = (int32_t)code;
                int64_t total_read = 0;
                const int64_t max_body = 4 * 1024 * 1024;
                for (;;) {
                    DWORD avail = 0;
                    if (!fnQueryAvail(hReq, &avail) || avail == 0) break;
                    if (total_read >= max_body) break;
                    uint8_t chunk[4096];
                    DWORD want = avail < sizeof(chunk) ? avail : (DWORD)sizeof(chunk);
                    if (total_read + want > max_body) want = (DWORD)(max_body - total_read);
                    DWORD got = 0;
                    if (!fnRead(hReq, chunk, want, &got) || got == 0) break;
                    gs_bld_append(resp_out, chunk, (size_t)got);
                    total_read += (int64_t)got;
                }
            }
        }
    }
    if (hReq) fnClose(hReq);
    if (hConn) fnClose(hConn);
    fnClose(hSess);
    return status;
#else
    (void)method;
    (void)url;
    (void)headers;
    (void)body;
    (void)timeout_ms;
    (void)resp_out;
    return -1;
#endif
}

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
    DWORD out_mode = g_lw_orig_out_mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING;
    if (!SetConsoleMode(hout, out_mode)) return false;
    /* Console text selection can suspend stdout writes on the server tick thread. */
    DWORD in_mode = (g_lw_orig_in_mode | ENABLE_EXTENDED_FLAGS) &
                    ~(ENABLE_LINE_INPUT | ENABLE_ECHO_INPUT | ENABLE_PROCESSED_INPUT | ENABLE_QUICK_EDIT_MODE);
    if (!SetConsoleMode(hin, in_mode)) {
        SetConsoleMode(hout, g_lw_orig_out_mode);
        return false;
    }
    SetConsoleOutputCP(CP_UTF8);
    SetConsoleCP(CP_UTF8);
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
