/*
 * LivingWorld Native C99 Shim - Transport, OS & Console (lw_net_transport.c)
 *
 * Provides minimal OS, socket, HTTP, hashing, and console primitives:
 *   - Cross-platform non-blocking TCP listener & client sockets (Java Edition)
 *   - Cross-platform non-blocking UDP sockets (Bedrock Edition / RakNet)
 *     with Windows SIO_UDP_CONNRESET disable and transient ICMP error ignore
 *   - SIGINT / SIGTERM graceful shutdown flag & local wall-clock HH:MM:SS
 *   - IEEE CRC-32 and FIPS 180-4 SHA-256 hashing
 *   - Optional dynamic-WinHTTP HTTPS/HTTP client helper (Windows) + clean stub
 *   - Non-blocking stdin and alt-screen TUI shim
 *
 * DEFLATE/zlib and PNG codec primitives live in lw_net.c.
 */

#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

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
#include <sys/uio.h>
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
#ifdef SIGPIPE
    signal(SIGPIPE, SIG_IGN);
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

#ifdef MSG_NOSIGNAL
#define LW_SEND_FLAGS MSG_NOSIGNAL
#else
#define LW_SEND_FLAGS 0
#endif

#define LW_MAX_HOST_LEN           64
#define LW_MAX_TCP_IO_BYTES       (16 * 1024 * 1024)
#define LW_MAX_UDP_DATAGRAM_BYTES 65507
#define LW_MAX_BATCH_BYTES        (4 * 1024 * 1024)
#define LW_TCP_RECV_CHUNK         32768
#define LW_TCP_RECV_DEFAULT_READS 16
#define LW_TCP_RECV_MAX_READS     64
#define LW_TCP_BATCH_IOV_MAX      32
#define LW_UDP_RECV_BUF_BYTES     4096
#define LW_UDP_MMSG_CHUNK         16
#define LW_UDP_BATCH_HARD_CAP     64
#define LW_UDP_FD_CACHE_CAP       16
#define LW_UDP_PEER_CACHE_CAP     32
#define LW_MIN_SOCK_BUF_BYTES     4096
#define LW_MAX_SOCK_BUF_BYTES     (16 * 1024 * 1024)
#define LW_TCP_LISTEN_BACKLOG     128

static inline uint16_t lw_rd_u16_le(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static inline uint32_t lw_rd_u32_le(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline void lw_wr_u16_le(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
}

static inline void lw_wr_u32_le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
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

static void lw_set_sock_buf_best_effort(lw_sock_t fd, int optname, int target, int fallback) {
    if (setsockopt(fd, SOL_SOCKET, optname, (const char *)&target, sizeof(target)) != 0 && fallback > 0) {
        setsockopt(fd, SOL_SOCKET, optname, (const char *)&fallback, sizeof(fallback));
    }
}

static void lw_tune_tcp_socket(lw_sock_t fd) {
    int nodelay = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, (const char *)&nodelay, sizeof(nodelay));
#ifdef SO_NOSIGPIPE
    int nosig = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, (const char *)&nosig, sizeof(nosig));
#endif
    lw_set_sock_buf_best_effort(fd, SO_SNDBUF, 1024 * 1024, 256 * 1024);
    lw_set_sock_buf_best_effort(fd, SO_RCVBUF, 1024 * 1024, 256 * 1024);
    lw_set_nonblocking(fd);
}

static bool lw_is_wouldblock_tcp(void) {
#ifdef _WIN32
    return WSAGetLastError() == WSAEWOULDBLOCK;
#else
    return errno == EWOULDBLOCK || errno == EAGAIN || errno == EINTR;
#endif
}

static bool lw_is_transient_udp(void) {
#ifdef _WIN32
    int err = WSAGetLastError();
    return err == WSAEWOULDBLOCK || err == WSAECONNRESET || err == WSAECONNREFUSED ||
           err == WSAEHOSTUNREACH || err == WSAENETUNREACH || err == WSAECONNABORTED ||
           err == WSAEMSGSIZE;
#else
    return errno == EWOULDBLOCK || errno == EAGAIN || errno == EINTR ||
           errno == ECONNRESET || errno == ECONNREFUSED || errno == EHOSTUNREACH ||
           errno == ENETUNREACH;
#endif
}

/* Fixed-size zero-allocation caches eliminating per-datagram getsockname() & inet_pton(). */
typedef struct {
    int64_t fd;
    uint8_t valid;
    uint8_t is_v6;
} lw_udp_fd_entry;

static lw_udp_fd_entry g_lw_udp_fd_cache[LW_UDP_FD_CACHE_CAP];
static uint32_t g_lw_udp_fd_next = 0;

static void lw_udp_fd_cache_set(int64_t fd, bool is_v6) {
    for (int i = 0; i < LW_UDP_FD_CACHE_CAP; i++) {
        if (g_lw_udp_fd_cache[i].valid && g_lw_udp_fd_cache[i].fd == fd) {
            g_lw_udp_fd_cache[i].is_v6 = is_v6 ? 1 : 0;
            return;
        }
    }
    uint32_t slot = g_lw_udp_fd_next % LW_UDP_FD_CACHE_CAP;
    g_lw_udp_fd_next++;
    g_lw_udp_fd_cache[slot].fd = fd;
    g_lw_udp_fd_cache[slot].valid = 1;
    g_lw_udp_fd_cache[slot].is_v6 = is_v6 ? 1 : 0;
}

static void lw_udp_fd_cache_evict(int64_t fd) {
    for (int i = 0; i < LW_UDP_FD_CACHE_CAP; i++) {
        if (g_lw_udp_fd_cache[i].valid && g_lw_udp_fd_cache[i].fd == fd) {
            g_lw_udp_fd_cache[i].valid = 0;
        }
    }
}

static bool lw_udp_fd_is_v6(int64_t fd) {
    for (int i = 0; i < LW_UDP_FD_CACHE_CAP; i++) {
        if (g_lw_udp_fd_cache[i].valid && g_lw_udp_fd_cache[i].fd == fd) {
            return g_lw_udp_fd_cache[i].is_v6 != 0;
        }
    }
    struct sockaddr_storage local_ss;
    socklen_t local_len = sizeof(local_ss);
    bool is_v6 = (getsockname((lw_sock_t)fd, (struct sockaddr *)&local_ss, &local_len) == 0 &&
                  local_ss.ss_family == AF_INET6);
    lw_udp_fd_cache_set(fd, is_v6);
    return is_v6;
}

typedef struct {
    uint8_t valid;
    uint8_t is_v6;
    uint16_t port;
    uint16_t host_len;
    char host[LW_MAX_HOST_LEN];
    struct sockaddr_storage ss;
    socklen_t ss_len;
} lw_udp_peer_entry;

static lw_udp_peer_entry g_lw_udp_peer_cache[LW_UDP_PEER_CACHE_CAP];
static uint32_t g_lw_udp_peer_next = 0;

static int lw_parse_ipv4(lw_sl_u8 host, struct in_addr *out) {
    if (out == NULL) return 0;
    if (host.len < 0 || host.len >= LW_MAX_HOST_LEN || (host.len > 0 && !host.data)) return 0;
    char buf[LW_MAX_HOST_LEN];
    if (host.len == 0) {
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

static int lw_parse_ipv6(lw_sl_u8 host, struct in6_addr *out, uint32_t *out_scope_id) {
    if (out == NULL) return 0;
    if (out_scope_id != NULL) *out_scope_id = 0;
    if (host.len <= 0 || host.len >= LW_MAX_HOST_LEN || !host.data) return 0;
    const uint8_t *p = host.data;
    int64_t n = host.len;
    if (n >= 2 && p[0] == '[' && p[n - 1] == ']') {
        p++;
        n -= 2;
    }
    if (n <= 0 || n >= LW_MAX_HOST_LEN) return 0;
    char buf[LW_MAX_HOST_LEN];
    memcpy(buf, p, (size_t)n);
    buf[n] = '\0';
    char *pct = strchr(buf, '%');
    if (pct != NULL) {
        *pct = '\0';
        if (out_scope_id != NULL) {
            *out_scope_id = (uint32_t)strtoul(pct + 1, NULL, 10);
        }
    }
    return inet_pton(AF_INET6, buf, out) == 1;
}

static bool lw_resolve_udp_peer(
    bool is_v6,
    const uint8_t *host,
    int64_t host_len,
    int32_t port,
    struct sockaddr_storage *out_ss,
    socklen_t *out_len
) {
    if (out_ss == NULL || out_len == NULL) return false;
    if (host == NULL || host_len <= 0 || host_len >= LW_MAX_HOST_LEN) return false;
    if (port <= 0 || port > 65535) return false;

    uint8_t v6_flag = is_v6 ? 1 : 0;
    uint16_t uport = (uint16_t)port;
    uint16_t ulen = (uint16_t)host_len;

    for (int i = 0; i < LW_UDP_PEER_CACHE_CAP; i++) {
        const lw_udp_peer_entry *e = &g_lw_udp_peer_cache[i];
        if (e->valid && e->is_v6 == v6_flag && e->port == uport &&
            e->host_len == ulen && memcmp(e->host, host, (size_t)ulen) == 0) {
            *out_ss = e->ss;
            *out_len = e->ss_len;
            return true;
        }
    }

    lw_sl_u8 host_sl = { host, host_len };
    memset(out_ss, 0, sizeof(*out_ss));
    if (is_v6) {
        struct sockaddr_in6 *to6 = (struct sockaddr_in6 *)out_ss;
        to6->sin6_family = AF_INET6;
        to6->sin6_port = htons(uport);
        struct in_addr v4;
        if (lw_parse_ipv4(host_sl, &v4)) {
            /* IPv4-mapped IPv6 address ::ffff:a.b.c.d */
            to6->sin6_addr.s6_addr[10] = 0xFF;
            to6->sin6_addr.s6_addr[11] = 0xFF;
            memcpy(&to6->sin6_addr.s6_addr[12], &v4, 4);
        } else {
            char hbuf[LW_MAX_HOST_LEN];
            memcpy(hbuf, host, (size_t)host_len);
            hbuf[host_len] = '\0';
            char *pct = strchr(hbuf, '%');
            if (pct != NULL) {
                *pct = '\0';
                to6->sin6_scope_id = (uint32_t)strtoul(pct + 1, NULL, 10);
            }
            if (inet_pton(AF_INET6, hbuf, &to6->sin6_addr) != 1) return false;
        }
        *out_len = (socklen_t)sizeof(struct sockaddr_in6);
    } else {
        struct sockaddr_in *to = (struct sockaddr_in *)out_ss;
        to->sin_family = AF_INET;
        to->sin_port = htons(uport);
        if (!lw_parse_ipv4(host_sl, &to->sin_addr)) return false;
        *out_len = (socklen_t)sizeof(struct sockaddr_in);
    }

    uint32_t slot = g_lw_udp_peer_next % LW_UDP_PEER_CACHE_CAP;
    g_lw_udp_peer_next++;
    lw_udp_peer_entry *dst = &g_lw_udp_peer_cache[slot];
    dst->valid = 1;
    dst->is_v6 = v6_flag;
    dst->port = uport;
    dst->host_len = ulen;
    memcpy(dst->host, host, (size_t)ulen);
    dst->ss = *out_ss;
    dst->ss_len = *out_len;
    return true;
}

static int lw_format_peer(const struct sockaddr_storage *from, char peer[128]) {
    if (from == NULL || peer == NULL) return 0;
    if (from->ss_family == AF_INET) {
        const struct sockaddr_in *sin4 = (const struct sockaddr_in *)from;
        char ip[INET_ADDRSTRLEN];
        if (inet_ntop(AF_INET, &sin4->sin_addr, ip, sizeof(ip)) == NULL) return 0;
        return snprintf(peer, 128, "%s:%u", ip, (unsigned)ntohs(sin4->sin_port));
    }
    if (from->ss_family == AF_INET6) {
        const struct sockaddr_in6 *sin6 = (const struct sockaddr_in6 *)from;
        if (IN6_IS_ADDR_V4MAPPED(&sin6->sin6_addr)) {
            struct in_addr v4;
            memcpy(&v4, &sin6->sin6_addr.s6_addr[12], 4);
            char ip[INET_ADDRSTRLEN];
            if (inet_ntop(AF_INET, &v4, ip, sizeof(ip)) == NULL) return 0;
            return snprintf(peer, 128, "%s:%u", ip, (unsigned)ntohs(sin6->sin6_port));
        }
        char ip6[INET6_ADDRSTRLEN];
        if (inet_ntop(AF_INET6, &sin6->sin6_addr, ip6, sizeof(ip6)) == NULL) return 0;
        if (sin6->sin6_scope_id != 0) {
            return snprintf(peer, 128, "[%s%%%u]:%u", ip6,
                            (unsigned)sin6->sin6_scope_id, (unsigned)ntohs(sin6->sin6_port));
        }
        return snprintf(peer, 128, "[%s]:%u", ip6, (unsigned)ntohs(sin6->sin6_port));
    }
    return 0;
}

int64_t lw_tcp_listen(lw_sl_u8 host, int32_t port) {
    if (host.len < 0 || host.len >= LW_MAX_HOST_LEN || (host.len > 0 && !host.data)) return -1;
    if (port < 0 || port > 65535) return -1;
    if (lw_net_init() != 0) return -1;

    char hbuf[LW_MAX_HOST_LEN];
    bool want_dual = false;
    if (host.len == 0) {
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
                    listen(fd6, LW_TCP_LISTEN_BACKLOG) == 0) {
                    lw_set_nonblocking(fd6);
                    return (int64_t)fd6;
                }
            }
            lw_close_raw(fd6);
        }
    }

    /* Explicit non-wildcard IPv6 literal bind (e.g., ::1 or [::1]). */
    if (!want_dual) {
        struct in6_addr in6;
        uint32_t scope_id = 0;
        if (lw_parse_ipv6(host, &in6, &scope_id)) {
            lw_sock_t fd6 = socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP);
            if (fd6 == LW_INVALID_SOCK) return -1;
            int v6only = 1;
            setsockopt(fd6, IPPROTO_IPV6, IPV6_V6ONLY, (const char *)&v6only, sizeof(v6only));
            int opt = 1;
            setsockopt(fd6, SOL_SOCKET, SO_REUSEADDR, (const char *)&opt, sizeof(opt));
            struct sockaddr_in6 addr6;
            memset(&addr6, 0, sizeof(addr6));
            addr6.sin6_family = AF_INET6;
            addr6.sin6_port = htons((uint16_t)port);
            addr6.sin6_addr = in6;
            addr6.sin6_scope_id = scope_id;
            if (bind(fd6, (struct sockaddr *)&addr6, sizeof(addr6)) != 0 ||
                listen(fd6, LW_TCP_LISTEN_BACKLOG) != 0) {
                lw_close_raw(fd6);
                return -1;
            }
            lw_set_nonblocking(fd6);
            return (int64_t)fd6;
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
    if (listen(fd, LW_TCP_LISTEN_BACKLOG) != 0) {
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

    lw_tune_tcp_socket(cfd);
    return (int64_t)cfd;
}

/* Appends canonical remote peer IP (no port) for a connected TCP socket.
 * Strips IPv4-mapped IPv6 prefix (::ffff:a.b.c.d -> a.b.c.d). */
bool lw_tcp_peer_ip(int64_t fd, gs_rref out) {
    if (fd < 0) return false;
    struct sockaddr_storage ss;
    memset(&ss, 0, sizeof(ss));
    socklen_t len = sizeof(ss);
    if (getpeername((lw_sock_t)fd, (struct sockaddr *)&ss, &len) != 0) return false;
    if (ss.ss_family == AF_INET) {
        if (len < (socklen_t)sizeof(struct sockaddr_in)) return false;
        const struct sockaddr_in *sin4 = (const struct sockaddr_in *)&ss;
        char ip[INET_ADDRSTRLEN];
        if (inet_ntop(AF_INET, &sin4->sin_addr, ip, sizeof(ip)) == NULL) return false;
        gs_bld_append(out, ip, strlen(ip));
        return true;
    }
    if (ss.ss_family == AF_INET6) {
        if (len < (socklen_t)sizeof(struct sockaddr_in6)) return false;
        const struct sockaddr_in6 *sin6 = (const struct sockaddr_in6 *)&ss;
        if (IN6_IS_ADDR_V4MAPPED(&sin6->sin6_addr)) {
            struct in_addr v4;
            memcpy(&v4, &sin6->sin6_addr.s6_addr[12], 4);
            char ip[INET_ADDRSTRLEN];
            if (inet_ntop(AF_INET, &v4, ip, sizeof(ip)) == NULL) return false;
            gs_bld_append(out, ip, strlen(ip));
            return true;
        }
        char ip6[INET6_ADDRSTRLEN];
        if (inet_ntop(AF_INET6, &sin6->sin6_addr, ip6, sizeof(ip6)) == NULL) return false;
        gs_bld_append(out, ip6, strlen(ip6));
        return true;
    }
    return false;
}

int64_t lw_tcp_connect(lw_sl_u8 host, int32_t port) {
    if (host.len <= 0 || host.len >= LW_MAX_HOST_LEN || !host.data) return -1;
    if (port <= 0 || port > 65535) return -1;
    if (lw_net_init() != 0) return -1;

    struct in_addr v4;
    if (lw_parse_ipv4(host, &v4)) {
        lw_sock_t fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
        if (fd == LW_INVALID_SOCK) return -1;
        struct sockaddr_in addr;
        memset(&addr, 0, sizeof(addr));
        addr.sin_family = AF_INET;
        addr.sin_port = htons((uint16_t)port);
        addr.sin_addr = v4;
        if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
            lw_close_raw(fd);
            return -1;
        }
        lw_tune_tcp_socket(fd);
        return (int64_t)fd;
    }

    struct in6_addr in6;
    uint32_t scope_id = 0;
    if (lw_parse_ipv6(host, &in6, &scope_id)) {
        lw_sock_t fd6 = socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP);
        if (fd6 == LW_INVALID_SOCK) return -1;
        struct sockaddr_in6 addr6;
        memset(&addr6, 0, sizeof(addr6));
        addr6.sin6_family = AF_INET6;
        addr6.sin6_port = htons((uint16_t)port);
        addr6.sin6_addr = in6;
        addr6.sin6_scope_id = scope_id;
        if (connect(fd6, (struct sockaddr *)&addr6, sizeof(addr6)) != 0) {
            lw_close_raw(fd6);
            return -1;
        }
        lw_tune_tcp_socket(fd6);
        return (int64_t)fd6;
    }
    return -1;
}

/* Drains up to max_bytes across up to max_reads non-blocking recv() calls in one FFI crossing.
 * Returns >0 total bytes appended, 0 if would-block on first read, -1 if closed/error with 0 bytes read. */
int64_t lw_tcp_recv_batch(int64_t fd, gs_rref out, int64_t max_bytes, int32_t max_reads) {
    if (fd < 0 || max_bytes <= 0) return -1;
    int64_t cap = max_bytes > LW_MAX_TCP_IO_BYTES ? LW_MAX_TCP_IO_BYTES : max_bytes;
    int32_t reads = max_reads;
    if (reads <= 0) reads = 1;
    if (reads > LW_TCP_RECV_MAX_READS) reads = LW_TCP_RECV_MAX_READS;

    uint8_t buf[LW_TCP_RECV_CHUNK];
    int64_t total = 0;

    for (int32_t r = 0; r < reads && total < cap; r++) {
        int64_t rem = cap - total;
        int64_t want = rem < (int64_t)sizeof(buf) ? rem : (int64_t)sizeof(buf);
        int n = (int)recv((lw_sock_t)fd, (char *)buf, (int)want, 0);
        if (n > 0) {
            gs_bld_append(out, buf, (size_t)n);
            total += (int64_t)n;
            /* Short read indicates kernel receive queue is drained; avoid an extra EWOULDBLOCK syscall. */
            if (n < (int)want) break;
            continue;
        }
        if (n == 0) {
            return total > 0 ? total : -1;
        }
        if (lw_is_wouldblock_tcp()) {
            return total;
        }
        return total > 0 ? total : -1;
    }
    return total;
}

/* Returns >0 bytes appended, 0 if would-block, -1 if closed/error. */
int64_t lw_tcp_recv(int64_t fd, gs_rref out, int64_t max_bytes) {
    return lw_tcp_recv_batch(fd, out, max_bytes, LW_TCP_RECV_DEFAULT_READS);
}

int64_t lw_tcp_send(int64_t fd, lw_sl_u8 data) {
    if (fd < 0) return -1;
    if (data.len < 0 || (data.len > 0 && !data.data)) return -1;
    if (data.len == 0) return 0;
    if (data.len > LW_MAX_TCP_IO_BYTES) return -1;
    int n = (int)send((lw_sock_t)fd, (const char *)data.data, (int)data.len, LW_SEND_FLAGS);
    if (n >= 0) return (int64_t)n;
    if (lw_is_wouldblock_tcp()) return 0;
    return -1;
}

/* Single-syscall vectored TCP write (WSASend on Windows, sendmsg+MSG_NOSIGNAL on POSIX). */
static int64_t lw_tcp_send_iov(lw_sock_t fd, const uint8_t *const *ptrs, const int64_t *lens, int count) {
    if (count <= 0) return 0;
    if (ptrs == NULL || lens == NULL) return -1;
    if (count > LW_TCP_BATCH_IOV_MAX) count = LW_TCP_BATCH_IOV_MAX;
#ifdef _WIN32
    WSABUF bufs[LW_TCP_BATCH_IOV_MAX];
    DWORD nbufs = 0;
    for (int i = 0; i < count; i++) {
        if (lens[i] < 0 || (lens[i] > 0 && !ptrs[i])) return -1;
        if (lens[i] == 0) continue;
        bufs[nbufs].buf = (CHAR *)(uintptr_t)ptrs[i];
        bufs[nbufs].len = (ULONG)lens[i];
        nbufs++;
    }
    if (nbufs == 0) return 0;
    DWORD sent = 0;
    int rc = WSASend(fd, bufs, nbufs, &sent, 0, NULL, NULL);
    if (rc == 0) return (int64_t)sent;
    if (WSAGetLastError() == WSAEWOULDBLOCK) return 0;
    return -1;
#else
    struct iovec iov[LW_TCP_BATCH_IOV_MAX];
    size_t nvecs = 0;
    for (int i = 0; i < count; i++) {
        if (lens[i] < 0 || (lens[i] > 0 && !ptrs[i])) return -1;
        if (lens[i] == 0) continue;
        iov[nvecs].iov_base = (void *)(uintptr_t)ptrs[i];
        iov[nvecs].iov_len = (size_t)lens[i];
        nvecs++;
    }
    if (nvecs == 0) return 0;
    struct msghdr msg;
    memset(&msg, 0, sizeof(msg));
    msg.msg_iov = iov;
    msg.msg_iovlen = nvecs;
    ssize_t n = sendmsg(fd, &msg, LW_SEND_FLAGS);
    if (n >= 0) return (int64_t)n;
    if (lw_is_wouldblock_tcp()) return 0;
    return -1;
#endif
}

/* Sends two slices in a single vectored syscall with zero intermediate copy. */
int64_t lw_tcp_send_pair(int64_t fd, lw_sl_u8 first, lw_sl_u8 second) {
    if (fd < 0) return -1;
    if (first.len < 0 || second.len < 0) return -1;
    if (first.len > LW_MAX_TCP_IO_BYTES || second.len > LW_MAX_TCP_IO_BYTES - first.len) return -1;
    if (first.len == 0 && second.len == 0) return 0;
    if ((first.len > 0 && first.data == NULL) || (second.len > 0 && second.data == NULL)) return -1;

    const uint8_t *ptrs[2];
    int64_t lens[2];
    int n = 0;
    if (first.len > 0) {
        ptrs[n] = first.data;
        lens[n] = first.len;
        n++;
    }
    if (second.len > 0) {
        ptrs[n] = second.data;
        lens[n] = second.len;
        n++;
    }
    return lw_tcp_send_iov((lw_sock_t)fd, ptrs, lens, n);
}

/* Sends a length-prefixed batch ([u32_le len][bytes]...) using vectored I/O (up to 32 frames/syscall).
 * Validates all frame boundaries up front before touching the socket.
 * Returns total payload bytes sent (>=0), or -1 on error / malformed batch. */
int64_t lw_tcp_send_batch(int64_t fd, lw_sl_u8 batch) {
    if (fd < 0) return -1;
    if (batch.len == 0) return 0;
    if (batch.data == NULL || batch.len < 0 || batch.len > LW_MAX_BATCH_BYTES) return -1;

    /* Pass 1: strict full-batch bounds validation. */
    int64_t pos = 0;
    while (pos < batch.len) {
        if (batch.len - pos < 4) return -1;
        uint32_t flen = lw_rd_u32_le(batch.data + pos);
        pos += 4;
        if ((int64_t)flen > batch.len - pos) return -1;
        pos += (int64_t)flen;
    }

    /* Pass 2: gather up to LW_TCP_BATCH_IOV_MAX frames per vectored syscall. */
    int64_t total_sent = 0;
    pos = 0;
    while (pos < batch.len) {
        const uint8_t *ptrs[LW_TCP_BATCH_IOV_MAX];
        int64_t lens[LW_TCP_BATCH_IOV_MAX];
        int count = 0;
        int64_t chunk_bytes = 0;
        while (pos < batch.len && count < LW_TCP_BATCH_IOV_MAX) {
            uint32_t flen = lw_rd_u32_le(batch.data + pos);
            pos += 4;
            if (flen > 0) {
                ptrs[count] = batch.data + pos;
                lens[count] = (int64_t)flen;
                count++;
                chunk_bytes += (int64_t)flen;
            }
            pos += (int64_t)flen;
        }
        if (count == 0) continue;
        int64_t sent = lw_tcp_send_iov((lw_sock_t)fd, ptrs, lens, count);
        if (sent < 0) {
            return total_sent > 0 ? total_sent : -1;
        }
        total_sent += sent;
        if (sent < chunk_bytes) {
            break;
        }
    }
    return total_sent;
}

bool lw_sock_set_buffers(int64_t fd, int32_t rcv_bytes, int32_t snd_bytes) {
    if (fd < 0) return false;
    if (rcv_bytes < LW_MIN_SOCK_BUF_BYTES || rcv_bytes > LW_MAX_SOCK_BUF_BYTES) return false;
    if (snd_bytes < LW_MIN_SOCK_BUF_BYTES || snd_bytes > LW_MAX_SOCK_BUF_BYTES) return false;
    int r = (int)rcv_bytes;
    int s = (int)snd_bytes;
    int rc1 = setsockopt((lw_sock_t)fd, SOL_SOCKET, SO_RCVBUF, (const char *)&r, sizeof(r));
    int rc2 = setsockopt((lw_sock_t)fd, SOL_SOCKET, SO_SNDBUF, (const char *)&s, sizeof(s));
    return rc1 == 0 && rc2 == 0;
}

bool lw_sock_set_nodelay(int64_t fd, bool enabled) {
    if (fd < 0) return false;
    int opt = enabled ? 1 : 0;
    return setsockopt((lw_sock_t)fd, IPPROTO_TCP, TCP_NODELAY, (const char *)&opt, sizeof(opt)) == 0;
}

void lw_sock_close(int64_t fd) {
    if (fd >= 0) {
        lw_udp_fd_cache_evict(fd);
        lw_close_raw((lw_sock_t)fd);
    }
}

int64_t lw_udp_bind(lw_sl_u8 host, int32_t port) {
    if (host.len < 0 || host.len >= LW_MAX_HOST_LEN || (host.len > 0 && !host.data)) return -1;
    if (port < 0 || port > 65535) return -1;
    if (lw_net_init() != 0) return -1;

    char hbuf[LW_MAX_HOST_LEN];
    bool want_dual = false;
    if (host.len == 0) {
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
                lw_set_sock_buf_best_effort(fd6, SO_SNDBUF, 2 * 1024 * 1024, 512 * 1024);
                lw_set_sock_buf_best_effort(fd6, SO_RCVBUF, 2 * 1024 * 1024, 512 * 1024);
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
                    lw_udp_fd_cache_set((int64_t)fd6, true);
                    return (int64_t)fd6;
                }
            }
            lw_close_raw(fd6);
        }
    }

    /* Explicit non-wildcard IPv6 literal bind (e.g., ::1 or [::1]). */
    if (!want_dual) {
        struct in6_addr in6;
        uint32_t scope_id = 0;
        if (lw_parse_ipv6(host, &in6, &scope_id)) {
            lw_sock_t fd6 = socket(AF_INET6, SOCK_DGRAM, IPPROTO_UDP);
            if (fd6 == LW_INVALID_SOCK) return -1;
            int v6only = 1;
            setsockopt(fd6, IPPROTO_IPV6, IPV6_V6ONLY, (const char *)&v6only, sizeof(v6only));
            int opt = 1;
#ifdef _WIN32
            setsockopt(fd6, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, (const char *)&opt, sizeof(opt));
#else
            setsockopt(fd6, SOL_SOCKET, SO_REUSEADDR, (const char *)&opt, sizeof(opt));
#endif
            lw_set_sock_buf_best_effort(fd6, SO_SNDBUF, 2 * 1024 * 1024, 512 * 1024);
            lw_set_sock_buf_best_effort(fd6, SO_RCVBUF, 2 * 1024 * 1024, 512 * 1024);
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
            addr6.sin6_addr = in6;
            addr6.sin6_scope_id = scope_id;
            if (bind(fd6, (struct sockaddr *)&addr6, sizeof(addr6)) != 0) {
                lw_close_raw(fd6);
                return -1;
            }
            lw_set_nonblocking(fd6);
            lw_udp_fd_cache_set((int64_t)fd6, true);
            return (int64_t)fd6;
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
    lw_set_sock_buf_best_effort(fd, SO_SNDBUF, 2 * 1024 * 1024, 512 * 1024);
    lw_set_sock_buf_best_effort(fd, SO_RCVBUF, 2 * 1024 * 1024, 512 * 1024);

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
    lw_udp_fd_cache_set((int64_t)fd, false);
    return (int64_t)fd;
}

/* Appends "ip:port" (or "[ipv6]:port") to peer_out and datagram bytes to data_out.
 * Returns >0 bytes, 0 would-block/transient, -1 error. */
int64_t lw_udp_recvfrom(int64_t fd, gs_rref peer_out, gs_rref data_out) {
    if (fd < 0) return -1;
    uint8_t buf[LW_UDP_RECV_BUF_BYTES];
    struct sockaddr_storage from;
    socklen_t from_len = sizeof(from);
    int n = (int)recvfrom((lw_sock_t)fd, (char *)buf, (int)sizeof(buf), 0,
                          (struct sockaddr *)&from, &from_len);
    if (n > 0) {
        char peer[128];
        int plen = lw_format_peer(&from, peer);
        if (plen > 0) gs_bld_append(peer_out, peer, (size_t)plen);
        gs_bld_append(data_out, buf, (size_t)n);
        return (int64_t)n;
    }
    if (n == 0) return 0;
    if (lw_is_transient_udp()) return 0;
    return -1;
}

/* Receives up to max_pkts datagrams in one FFI crossing (recvmmsg on Linux, tight drain loop on Windows/macOS).
 * Appends framed records [u16_le peer_len][u32_le data_len][peer_bytes][data_bytes] to out.
 * Returns >=0 datagram count received, or -1 on fatal socket error. */
int64_t lw_udp_recv_batch(int64_t fd, gs_rref out, int32_t max_pkts) {
    if (fd < 0) return -1;
    int32_t limit = max_pkts;
    if (limit <= 0) return 0;
    if (limit > LW_UDP_BATCH_HARD_CAP) limit = LW_UDP_BATCH_HARD_CAP;

    int64_t count = 0;

#if defined(__linux__)
    while (count < (int64_t)limit) {
        int32_t chunk = (int32_t)((int64_t)limit - count);
        if (chunk > LW_UDP_MMSG_CHUNK) chunk = LW_UDP_MMSG_CHUNK;

        uint8_t bufs[LW_UDP_MMSG_CHUNK][LW_UDP_RECV_BUF_BYTES];
        struct sockaddr_storage addrs[LW_UDP_MMSG_CHUNK];
        struct iovec iovs[LW_UDP_MMSG_CHUNK];
        struct mmsghdr msgs[LW_UDP_MMSG_CHUNK];
        memset(msgs, 0, sizeof(msgs));

        for (int32_t i = 0; i < chunk; i++) {
            iovs[i].iov_base = bufs[i];
            iovs[i].iov_len = sizeof(bufs[i]);
            msgs[i].msg_hdr.msg_name = &addrs[i];
            msgs[i].msg_hdr.msg_namelen = sizeof(addrs[i]);
            msgs[i].msg_hdr.msg_iov = &iovs[i];
            msgs[i].msg_hdr.msg_iovlen = 1;
        }

        int got = recvmmsg((lw_sock_t)fd, msgs, (unsigned int)chunk, MSG_DONTWAIT, NULL);
        if (got < 0) {
            if (lw_is_transient_udp()) break;
            return count > 0 ? count : -1;
        }
        if (got == 0) break;

        for (int i = 0; i < got; i++) {
            unsigned int dlen = msgs[i].msg_len;
            if (dlen == 0) continue;
            char peer[128];
            int plen = lw_format_peer(&addrs[i], peer);
            if (plen < 0 || plen > 127) plen = 0;
            uint8_t hdr[6];
            lw_wr_u16_le(hdr, (uint16_t)plen);
            lw_wr_u32_le(hdr + 2, (uint32_t)dlen);
            gs_bld_append(out, hdr, 6);
            if (plen > 0) gs_bld_append(out, peer, (size_t)plen);
            gs_bld_append(out, bufs[i], (size_t)dlen);
            count++;
        }
        if (got < chunk) break;
    }
#else
    uint8_t buf[LW_UDP_RECV_BUF_BYTES];
    for (int32_t i = 0; i < limit; i++) {
        struct sockaddr_storage from;
        socklen_t from_len = sizeof(from);
        int n = (int)recvfrom((lw_sock_t)fd, (char *)buf, (int)sizeof(buf), 0,
                              (struct sockaddr *)&from, &from_len);
        if (n > 0) {
            char peer[128];
            int plen = lw_format_peer(&from, peer);
            if (plen < 0 || plen > 127) plen = 0;
            uint8_t hdr[6];
            lw_wr_u16_le(hdr, (uint16_t)plen);
            lw_wr_u32_le(hdr + 2, (uint32_t)n);
            gs_bld_append(out, hdr, 6);
            if (plen > 0) gs_bld_append(out, peer, (size_t)plen);
            gs_bld_append(out, buf, (size_t)n);
            count++;
            continue;
        }
        if (n == 0) break;
        if (lw_is_transient_udp()) break;
        return count > 0 ? count : -1;
    }
#endif
    return count;
}

int64_t lw_udp_sendto(int64_t fd, lw_sl_u8 host, int32_t port, lw_sl_u8 data) {
    if (fd < 0 || host.len <= 0 || !host.data) return -1;
    if (data.len <= 0 || data.len > LW_MAX_UDP_DATAGRAM_BYTES || !data.data) return -1;
    bool is_v6_sock = lw_udp_fd_is_v6(fd);
    struct sockaddr_storage to_ss;
    socklen_t to_len = 0;
    if (!lw_resolve_udp_peer(is_v6_sock, host.data, host.len, port, &to_ss, &to_len)) {
        return -1;
    }
    int n = (int)sendto((lw_sock_t)fd, (const char *)data.data, (int)data.len, LW_SEND_FLAGS,
                        (struct sockaddr *)&to_ss, to_len);
    if (n >= 0) return (int64_t)n;
    if (lw_is_wouldblock_tcp()) return 0;
    return -1;
}

/* Sends a batch of framed UDP datagrams ([u16_le host_len][u16_le port_le][u32_le data_len][host][data]...)
 * in one FFI crossing (sendmmsg on Linux, cached-peer sendto loop on Windows/macOS).
 * Validates all record headers up front. Returns >=0 datagrams sent, or -1 on error / malformed batch. */
int64_t lw_udp_send_batch(int64_t fd, lw_sl_u8 batch) {
    if (fd < 0) return -1;
    if (batch.len == 0) return 0;
    if (batch.data == NULL || batch.len < 0 || batch.len > LW_MAX_BATCH_BYTES) return -1;

    /* Pass 1: strict full-batch bounds & field validation. */
    int64_t pos = 0;
    while (pos < batch.len) {
        if (batch.len - pos < 8) return -1;
        uint16_t hlen = lw_rd_u16_le(batch.data + pos);
        uint16_t port = lw_rd_u16_le(batch.data + pos + 2);
        uint32_t dlen = lw_rd_u32_le(batch.data + pos + 4);
        pos += 8;
        if (hlen == 0 || hlen >= LW_MAX_HOST_LEN) return -1;
        if (port == 0) return -1;
        if (dlen == 0 || dlen > LW_MAX_UDP_DATAGRAM_BYTES) return -1;
        if ((int64_t)hlen > batch.len - pos) return -1;
        pos += (int64_t)hlen;
        if ((int64_t)dlen > batch.len - pos) return -1;
        pos += (int64_t)dlen;
    }

    bool is_v6_sock = lw_udp_fd_is_v6(fd);
    int64_t sent_pkts = 0;
    pos = 0;

#if defined(__linux__)
    while (pos < batch.len) {
        struct sockaddr_storage addrs[LW_UDP_MMSG_CHUNK];
        struct iovec iovs[LW_UDP_MMSG_CHUNK];
        struct mmsghdr msgs[LW_UDP_MMSG_CHUNK];
        memset(msgs, 0, sizeof(msgs));
        int chunk = 0;

        while (pos < batch.len && chunk < LW_UDP_MMSG_CHUNK) {
            uint16_t hlen = lw_rd_u16_le(batch.data + pos);
            uint16_t port = lw_rd_u16_le(batch.data + pos + 2);
            uint32_t dlen = lw_rd_u32_le(batch.data + pos + 4);
            const uint8_t *host = batch.data + pos + 8;
            const uint8_t *data = host + hlen;
            pos += 8 + (int64_t)hlen + (int64_t)dlen;

            socklen_t alen = 0;
            if (!lw_resolve_udp_peer(is_v6_sock, host, (int64_t)hlen, (int32_t)port, &addrs[chunk], &alen)) {
                return sent_pkts > 0 ? sent_pkts : -1;
            }
            iovs[chunk].iov_base = (void *)(uintptr_t)data;
            iovs[chunk].iov_len = (size_t)dlen;
            msgs[chunk].msg_hdr.msg_name = &addrs[chunk];
            msgs[chunk].msg_hdr.msg_namelen = alen;
            msgs[chunk].msg_hdr.msg_iov = &iovs[chunk];
            msgs[chunk].msg_hdr.msg_iovlen = 1;
            chunk++;
        }

        int rc = sendmmsg((lw_sock_t)fd, msgs, (unsigned int)chunk, MSG_DONTWAIT | LW_SEND_FLAGS);
        if (rc < 0) {
            if (lw_is_wouldblock_tcp()) break;
            return sent_pkts > 0 ? sent_pkts : -1;
        }
        sent_pkts += (int64_t)rc;
        if (rc < chunk) break;
    }
#else
    while (pos < batch.len) {
        uint16_t hlen = lw_rd_u16_le(batch.data + pos);
        uint16_t port = lw_rd_u16_le(batch.data + pos + 2);
        uint32_t dlen = lw_rd_u32_le(batch.data + pos + 4);
        const uint8_t *host = batch.data + pos + 8;
        const uint8_t *data = host + hlen;
        pos += 8 + (int64_t)hlen + (int64_t)dlen;

        struct sockaddr_storage to_ss;
        socklen_t to_len = 0;
        if (!lw_resolve_udp_peer(is_v6_sock, host, (int64_t)hlen, (int32_t)port, &to_ss, &to_len)) {
            return sent_pkts > 0 ? sent_pkts : -1;
        }
        int n = (int)sendto((lw_sock_t)fd, (const char *)data, (int)dlen, LW_SEND_FLAGS,
                            (struct sockaddr *)&to_ss, to_len);
        if (n >= 0) {
            sent_pkts++;
            continue;
        }
        if (lw_is_wouldblock_tcp()) break;
        return sent_pkts > 0 ? sent_pkts : -1;
    }
#endif
    return sent_pkts;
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
    if (data.len < 0 || (data.len > 0 && !data.data)) return 0u;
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
    if (data.len < 0 || (data.len > 0 && !data.data)) return;
    uint32_t state[8] = {
        0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
        0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
    };
    int64_t pos = 0;
    while (data.len - pos >= 64) {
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
