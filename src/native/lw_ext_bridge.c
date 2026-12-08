/*
 * LivingWorld Native C99 Extension IPC Bridge (lw_ext_bridge.c)
 *
 * Opaque host session table, bounded length-prefixed frame ring buffers,
 * per-host circuit breaker, and cross-platform non-blocking OS subprocess
 * (stdio pipe) + IPv4 loopback TCP ABI v1 <I (uint32_le, 1..16384 B) driver.
 *
 * Guarantees: zero dynamic alloc until lw_ext_host_create(); zero per-frame
 * heap alloc on push/pop/poll_io; generation-tagged opaque handles (no ABA);
 * thread-safe SRWLOCK (Windows) / pthread_mutex_t (POSIX); lazy ws2_32.dll
 * loading on Windows so standalone C99 tests link without -lws2_32.
 */
#if !defined(_WIN32) && !defined(_POSIX_C_SOURCE)
#define _POSIX_C_SOURCE 200809L
#endif

#include "lw_ext_bridge.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <winsock2.h>
#include <windows.h>
#include <stdio.h>
#ifndef FILE_FLAG_FIRST_PIPE_INSTANCE
#define FILE_FLAG_FIRST_PIPE_INSTANCE 0x00080000u
#endif
#ifndef PIPE_REJECT_REMOTE_CLIENTS
#define PIPE_REJECT_REMOTE_CLIENTS    0x00000008u
#endif
#define LW_EXT_WIN_WRITE_TIMEOUT_MS   0u

static SRWLOCK g_ext_lock = SRWLOCK_INIT;
static void lw_ext_lock(void) { AcquireSRWLockExclusive(&g_ext_lock); }
static void lw_ext_unlock(void) { ReleaseSRWLockExclusive(&g_ext_lock); }
static volatile LONG g_ext_pipe_seq = 0;

static struct {
    bool    probed, loaded;
    HMODULE dll;
    int    (WSAAPI *startup)(WORD, LPWSADATA);
    SOCKET (WSAAPI *sock)(int, int, int);
    int    (WSAAPI *conn)(SOCKET, const struct sockaddr *, int);
    int    (WSAAPI *send_fn)(SOCKET, const char *, int, int);
    int    (WSAAPI *recv_fn)(SOCKET, char *, int, int);
    int    (WSAAPI *close_fn)(SOCKET);
    int    (WSAAPI *ioctl_fn)(SOCKET, long, u_long *);
    int    (WSAAPI *select_fn)(int, fd_set *, fd_set *, fd_set *, const struct timeval *);
    int    (WSAAPI *getsockopt_fn)(SOCKET, int, int, char *, int *);
    int    (WSAAPI *lasterr_fn)(void);
} g_wsa;

typedef struct {
    uint8_t kind;
    bool    proc_exited;
    HANDLE  proc_handle, stdin_wr, stdin_evt, stdout_rd;
    SOCKET  tcp_sock;
} lw_ext_proc_t;
#else
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static pthread_mutex_t g_ext_lock = PTHREAD_MUTEX_INITIALIZER;
static void lw_ext_lock(void) { (void)pthread_mutex_lock(&g_ext_lock); }
static void lw_ext_unlock(void) { (void)pthread_mutex_unlock(&g_ext_lock); }

typedef struct {
    uint8_t kind;
    bool    proc_exited;
    pid_t   child_pid;
    int     stdin_fd, stdout_fd, tcp_fd;
} lw_ext_proc_t;
#endif

#define LW_EXT_FRAME_SLOT_BYTES (LW_EXT_FRAME_HEADER_BYTES + LW_EXT_MAX_FRAME_BYTES)
#define LW_EXT_HANDLE_SLOT_MASK 0xFFu
#define LW_EXT_HANDLE_GEN_SHIFT 8u
#define LW_EXT_HANDLE_GEN_MAX   0x007FFFFFu
#define LW_EXT_PIPE_BUF_BYTES   65536u
#define LW_EXT_TCP_CONNECT_MS   200
#define LW_EXT_RAW_ERR          (-1)
#define LW_EXT_RAW_WOULDBLOCK   (-2)

typedef struct {
    uint32_t head, tail, count;
    uint8_t  slots[LW_EXT_RING_CAP][LW_EXT_FRAME_SLOT_BYTES];
} lw_ext_ring_t;

typedef struct {
    uint8_t  tx_buf[LW_EXT_FRAME_SLOT_BYTES];
    uint32_t tx_len, tx_sent;
    uint8_t  rx_hdr[LW_EXT_FRAME_HEADER_BYTES];
    uint32_t rx_hdr_got, rx_body_len, rx_body_got;
    uint8_t  rx_body[LW_EXT_MAX_FRAME_BYTES];
} lw_ext_io_buf_t;

typedef struct {
    lw_ext_ring_t   outbound;
    lw_ext_ring_t   inbound;
    lw_ext_io_buf_t io;
} lw_ext_host_rings_t;

typedef struct {
    bool                 in_use, spawning, cooldown_pending;
    uint32_t             generation, failure_count;
    uint8_t              provider_kind, state;
    uint64_t             cooldown_until_ms;
    int32_t              last_error;
    lw_ext_proc_t        proc;
    lw_ext_host_rings_t *rings;
} lw_ext_host_slot_t;

static lw_ext_host_slot_t g_ext_hosts[LW_EXT_MAX_HOSTS];

static void lw_ext_write_u32_le(uint8_t d[4], uint32_t v) {
    d[0] = (uint8_t)(v & 0xFFu); d[1] = (uint8_t)((v >> 8u) & 0xFFu);
    d[2] = (uint8_t)((v >> 16u) & 0xFFu); d[3] = (uint8_t)((v >> 24u) & 0xFFu);
}
static uint32_t lw_ext_read_u32_le(const uint8_t s[4]) {
    return ((uint32_t)s[0]) | (((uint32_t)s[1]) << 8u) | (((uint32_t)s[2]) << 16u) | (((uint32_t)s[3]) << 24u);
}
static void lw_ext_fill_loopback_addr(struct sockaddr_in *addr, uint16_t port) {
    uint8_t pb[2] = { (uint8_t)(port >> 8u), (uint8_t)(port & 0xFFu) }, lo[4] = { 127u, 0u, 0u, 1u };
    memset(addr, 0, sizeof(*addr));
    addr->sin_family = AF_INET;
    memcpy(&addr->sin_port, pb, 2u);
    memcpy(&addr->sin_addr, lo, 4u);
}
static void lw_ext_proc_init(lw_ext_proc_t *p) {
    p->kind = (uint8_t)LW_EXT_TRANSPORT_NONE; p->proc_exited = false;
#ifdef _WIN32
    p->proc_handle = NULL; p->stdin_wr = NULL; p->stdin_evt = NULL; p->stdout_rd = NULL; p->tcp_sock = INVALID_SOCKET;
#else
    p->child_pid = (pid_t)-1; p->stdin_fd = -1; p->stdout_fd = -1; p->tcp_fd = -1;
#endif
}
static void lw_ext_io_reset(lw_ext_io_buf_t *io) {
    io->tx_len = io->tx_sent = io->rx_hdr_got = io->rx_body_len = io->rx_body_got = 0u;
}
static lw_ext_host_slot_t *lw_ext_resolve_locked(int32_t handle) {
    if (handle <= 0) return NULL;
    uint32_t raw = (uint32_t)handle, idx = raw & LW_EXT_HANDLE_SLOT_MASK, gen = raw >> LW_EXT_HANDLE_GEN_SHIFT;
    if (idx >= LW_EXT_MAX_HOSTS || gen == 0u) return NULL;
    lw_ext_host_slot_t *s = &g_ext_hosts[idx];
    return (s->in_use && s->generation == gen && s->rings != NULL) ? s : NULL;
}
static lw_ext_proc_t lw_ext_detach_proc_locked(lw_ext_host_slot_t *s) {
    lw_ext_proc_t detached = s->proc;
    lw_ext_proc_init(&s->proc);
    if (s->rings != NULL) lw_ext_io_reset(&s->rings->io);
    return detached;
}
static int32_t lw_ext_ring_push(lw_ext_ring_t *r, const uint8_t *data, uint32_t len) {
    if (len > LW_EXT_MAX_FRAME_BYTES) return LW_EXT_ERR_FRAME_TOO_LARGE;
    if (len > 0u && data == NULL) return LW_EXT_ERR_INVALID_ARG;
    if (r->count >= LW_EXT_RING_CAP) return LW_EXT_ERR_RING_FULL;
    uint8_t *slot = r->slots[r->tail];
    lw_ext_write_u32_le(slot, len);
    if (len > 0u) memcpy(slot + LW_EXT_FRAME_HEADER_BYTES, data, (size_t)len);
    r->tail = (r->tail + 1u) % LW_EXT_RING_CAP;
    r->count++;
    return LW_EXT_OK;
}
static int32_t lw_ext_ring_pop(lw_ext_ring_t *r, uint8_t *buf, uint32_t cap, uint32_t *out_len) {
    if (out_len == NULL) return LW_EXT_ERR_INVALID_ARG;
    if (r->count == 0u) { *out_len = 0u; return LW_EXT_ERR_RING_EMPTY; }
    const uint8_t *slot = r->slots[r->head];
    uint32_t flen = lw_ext_read_u32_le(slot);
    if (flen > LW_EXT_MAX_FRAME_BYTES) { *out_len = 0u; return LW_EXT_ERR_FRAME_TOO_LARGE; }
    *out_len = flen;
    if (flen > cap || (flen > 0u && buf == NULL)) return LW_EXT_ERR_BUFFER_TOO_SMALL;
    if (flen > 0u) memcpy(buf, slot + LW_EXT_FRAME_HEADER_BYTES, (size_t)flen);
    r->head = (r->head + 1u) % LW_EXT_RING_CAP;
    r->count--;
    return LW_EXT_OK;
}
static bool lw_ext_strnlen_bounded(const char *s, uint32_t max_len, uint32_t *out_len) {
    if (s == NULL) return false;
    uint32_t n = 0u;
    while (n <= max_len && s[n] != '\0') n++;
    if (n > max_len) return false;
    *out_len = n;
    return true;
}
static bool lw_ext_copy_safe_text(const uint8_t *src, uint32_t len, uint32_t max_len, bool need_non_ws, bool allow_tab, char *dst) {
    if (len > max_len || (len > 0u && src == NULL)) return false;
    bool saw = false;
    for (uint32_t i = 0u; i < len; i++) {
        uint8_t c = src[i];
        if (c == 0u || c == 0x7Fu || (c < 0x20u && !(allow_tab && c == (uint8_t)'\t'))) return false;
        if (c != (uint8_t)' ' && c != (uint8_t)'\t') saw = true;
        dst[i] = (char)c;
    }
    dst[len] = '\0';
    return !need_non_ws || saw;
}
static int32_t lw_ext_validate_wire_len(uint32_t flen) {
    if (flen == 0u) return LW_EXT_ERR_INVALID_ARG;
    return (flen > LW_EXT_MAX_FRAME_BYTES) ? LW_EXT_ERR_FRAME_TOO_LARGE : LW_EXT_OK;
}

/* ==================== Platform Transport Layer ==================== */
#ifdef _WIN32

static void lw_ext_close_handle(HANDLE h) {
    if (h != NULL && h != INVALID_HANDLE_VALUE) CloseHandle(h);
}
static int32_t lw_ext_pipe_err(void) {
    DWORD e = GetLastError();
    return (e == ERROR_BROKEN_PIPE || e == ERROR_PIPE_NOT_CONNECTED) ? 0 : LW_EXT_RAW_ERR;
}
static bool lw_ext_load_sym(HMODULE mod, const char *name, void *fn_out) {
    FARPROC sym = GetProcAddress(mod, name);
    if (sym == NULL) return false;
    memcpy(fn_out, &sym, sizeof(sym));
    return true;
}
static bool lw_ext_wsa_ensure(void) {
    lw_ext_lock();
    if (!g_wsa.probed) {
        g_wsa.probed = true;
        HMODULE dll = LoadLibraryA("ws2_32.dll");
        WSADATA wd;
        if (dll != NULL &&
            lw_ext_load_sym(dll, "WSAStartup", &g_wsa.startup) && lw_ext_load_sym(dll, "socket", &g_wsa.sock) &&
            lw_ext_load_sym(dll, "connect", &g_wsa.conn) && lw_ext_load_sym(dll, "send", &g_wsa.send_fn) &&
            lw_ext_load_sym(dll, "recv", &g_wsa.recv_fn) && lw_ext_load_sym(dll, "closesocket", &g_wsa.close_fn) &&
            lw_ext_load_sym(dll, "ioctlsocket", &g_wsa.ioctl_fn) && lw_ext_load_sym(dll, "select", &g_wsa.select_fn) &&
            lw_ext_load_sym(dll, "getsockopt", &g_wsa.getsockopt_fn) &&
            lw_ext_load_sym(dll, "WSAGetLastError", &g_wsa.lasterr_fn) &&
            g_wsa.startup(MAKEWORD(2, 2), &wd) == 0) {
            g_wsa.dll = dll; g_wsa.loaded = true;
        } else if (dll != NULL) {
            FreeLibrary(dll);
        }
    }
    bool ok = g_wsa.loaded;
    lw_ext_unlock();
    return ok;
}
static bool lw_ext_create_overlapped_stdin_pipe(
    SECURITY_ATTRIBUTES *child_sa,
    HANDLE *out_rd,
    HANDLE *out_wr,
    HANDLE *out_evt
) {
    *out_rd = NULL;
    *out_wr = NULL;
    *out_evt = NULL;

    HANDLE evt = CreateEventA(NULL, TRUE, FALSE, NULL);
    if (evt == NULL) return false;

    SECURITY_ATTRIBUTES srv_sa = { (DWORD)sizeof(SECURITY_ATTRIBUTES), NULL, FALSE };
    HANDLE wr = INVALID_HANDLE_VALUE;
    char pipe_name[96];
    DWORD pid = GetCurrentProcessId();
    for (int attempt = 0; attempt < 8; attempt++) {
        LONG seq = InterlockedIncrement(&g_ext_pipe_seq);
        int n = snprintf(pipe_name, sizeof(pipe_name),
                         "\\\\.\\pipe\\lw_ext_in_%lu_%lu",
                         (unsigned long)pid, (unsigned long)seq);
        if (n <= 0 || n >= (int)sizeof(pipe_name)) {
            CloseHandle(evt);
            return false;
        }
        wr = CreateNamedPipeA(
            pipe_name,
            (DWORD)(PIPE_ACCESS_OUTBOUND | FILE_FLAG_OVERLAPPED | FILE_FLAG_FIRST_PIPE_INSTANCE),
            (DWORD)(PIPE_TYPE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS),
            1u,
            (DWORD)LW_EXT_PIPE_BUF_BYTES,
            (DWORD)LW_EXT_PIPE_BUF_BYTES,
            0u,
            &srv_sa
        );
        if (wr != INVALID_HANDLE_VALUE) break;
        DWORD err = GetLastError();
        if (err != ERROR_ACCESS_DENIED && err != ERROR_PIPE_BUSY) break;
    }
    if (wr == INVALID_HANDLE_VALUE) {
        CloseHandle(evt);
        return false;
    }

    HANDLE rd = CreateFileA(
        pipe_name,
        GENERIC_READ,
        0u,
        child_sa,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        NULL
    );
    if (rd == INVALID_HANDLE_VALUE) {
        CloseHandle(wr);
        CloseHandle(evt);
        return false;
    }

    *out_rd = rd;
    *out_wr = wr;
    *out_evt = evt;
    return true;
}

static int32_t lw_ext_os_spawn_stdio(char *cmd_mut, const char *wd_or_null, lw_ext_proc_t *out) {
    lw_ext_proc_init(out);
    SECURITY_ATTRIBUTES sa = { (DWORD)sizeof(SECURITY_ATTRIBUTES), NULL, TRUE };
    HANDLE in_r = NULL, in_w = NULL, in_evt = NULL, out_r = NULL, out_w = NULL;
    if (!lw_ext_create_overlapped_stdin_pipe(&sa, &in_r, &in_w, &in_evt) ||
        !CreatePipe(&out_r, &out_w, &sa, (DWORD)LW_EXT_PIPE_BUF_BYTES) ||
        !SetHandleInformation(out_r, HANDLE_FLAG_INHERIT, 0u)) {
        goto fail;
    }
    HANDLE err_h = GetStdHandle(STD_ERROR_HANDLE);
    STARTUPINFOA si;
    PROCESS_INFORMATION pi;
    memset(&si, 0, sizeof(si)); memset(&pi, 0, sizeof(pi));
    si.cb = (DWORD)sizeof(si); si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdInput = in_r; si.hStdOutput = out_w;
    si.hStdError = (err_h == INVALID_HANDLE_VALUE) ? NULL : err_h;
    BOOL ok = CreateProcessA(NULL, cmd_mut, NULL, NULL, TRUE, CREATE_NO_WINDOW, NULL, wd_or_null, &si, &pi);
    CloseHandle(in_r); in_r = NULL; CloseHandle(out_w); out_w = NULL;
    if (!ok) goto fail;
    CloseHandle(pi.hThread);
    out->kind = (uint8_t)LW_EXT_TRANSPORT_STDIO;
    out->proc_handle = pi.hProcess; out->stdin_wr = in_w; out->stdin_evt = in_evt; out->stdout_rd = out_r;
    return LW_EXT_OK;
fail:
    lw_ext_close_handle(in_r); lw_ext_close_handle(in_w); lw_ext_close_handle(in_evt);
    lw_ext_close_handle(out_r); lw_ext_close_handle(out_w);
    return LW_EXT_ERR_SPAWN_FAILED;
}

static int32_t lw_ext_os_connect_tcp(uint16_t port, lw_ext_proc_t *out) {
    lw_ext_proc_init(out);
    if (!lw_ext_wsa_ensure()) return LW_EXT_ERR_IO;
    SOCKET s = g_wsa.sock(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET) return LW_EXT_ERR_IO;
    u_long nb = 1uL;
    if (g_wsa.ioctl_fn(s, FIONBIO, &nb) != 0) { (void)g_wsa.close_fn(s); return LW_EXT_ERR_IO; }
    struct sockaddr_in addr;
    lw_ext_fill_loopback_addr(&addr, port);
    if (g_wsa.conn(s, (const struct sockaddr *)&addr, (int)sizeof(addr)) == SOCKET_ERROR) {
        int err = g_wsa.lasterr_fn(), so_err = 0, opt_len = (int)sizeof(so_err);
        fd_set wfds, efds;
        wfds.fd_count = 1u; wfds.fd_array[0] = s;
        efds.fd_count = 1u; efds.fd_array[0] = s;
        struct timeval tv = { 0, LW_EXT_TCP_CONNECT_MS * 1000 };
        if ((err != WSAEWOULDBLOCK && err != WSAEINPROGRESS) ||
            g_wsa.select_fn(0, NULL, &wfds, &efds, &tv) <= 0 || wfds.fd_count == 0u || efds.fd_count > 0u ||
            g_wsa.getsockopt_fn(s, SOL_SOCKET, SO_ERROR, (char *)&so_err, &opt_len) != 0 || so_err != 0) {
            (void)g_wsa.close_fn(s);
            return LW_EXT_ERR_SPAWN_FAILED;
        }
    }
    out->kind = (uint8_t)LW_EXT_TRANSPORT_TCP;
    out->tcp_sock = s;
    return LW_EXT_OK;
}

static int32_t lw_ext_os_raw_write(lw_ext_proc_t *p, const uint8_t *buf, uint32_t len) {
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_STDIO && p->stdin_wr != NULL) {
        if (len == 0u) return 0;
        if (p->stdin_evt == NULL || !ResetEvent(p->stdin_evt)) return LW_EXT_RAW_ERR;
        OVERLAPPED ov;
        memset(&ov, 0, sizeof(ov));
        ov.hEvent = p->stdin_evt;
        DWORD w = 0u;
        if (WriteFile(p->stdin_wr, buf, (DWORD)len, NULL, &ov)) {
            if (!GetOverlappedResult(p->stdin_wr, &ov, &w, FALSE)) return LW_EXT_RAW_ERR;
            return (w > 0u && w <= (DWORD)len) ? (int32_t)w : LW_EXT_RAW_WOULDBLOCK;
        }
        if (GetLastError() != ERROR_IO_PENDING) return LW_EXT_RAW_ERR;
        DWORD wr = WaitForSingleObject(p->stdin_evt, (DWORD)LW_EXT_WIN_WRITE_TIMEOUT_MS);
        if (wr == WAIT_OBJECT_0) {
            w = 0u;
            if (!GetOverlappedResult(p->stdin_wr, &ov, &w, FALSE)) return LW_EXT_RAW_ERR;
            return (w > 0u && w <= (DWORD)len) ? (int32_t)w : LW_EXT_RAW_WOULDBLOCK;
        }
        /* Pipe buffer full (or wait failure): cancel this IRP and drain completion
         * before stack-allocated OVERLAPPED leaves scope. */
        (void)CancelIoEx(p->stdin_wr, &ov);
        w = 0u;
        if (GetOverlappedResult(p->stdin_wr, &ov, &w, TRUE)) {
            return (w > 0u && w <= (DWORD)len) ? (int32_t)w : LW_EXT_RAW_WOULDBLOCK;
        }
        if (wr == WAIT_TIMEOUT && GetLastError() == ERROR_OPERATION_ABORTED) {
            return (w > 0u && w <= (DWORD)len) ? (int32_t)w : LW_EXT_RAW_WOULDBLOCK;
        }
        return LW_EXT_RAW_ERR;
    }
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_TCP && p->tcp_sock != INVALID_SOCKET && g_wsa.loaded) {
        int n = g_wsa.send_fn(p->tcp_sock, (const char *)buf, (int)len, 0);
        if (n > 0) return (int32_t)n;
        return (n == SOCKET_ERROR && g_wsa.lasterr_fn() == WSAEWOULDBLOCK) ? LW_EXT_RAW_WOULDBLOCK : LW_EXT_RAW_ERR;
    }
    return LW_EXT_RAW_ERR;
}

static int32_t lw_ext_os_raw_read(lw_ext_proc_t *p, uint8_t *buf, uint32_t cap) {
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_STDIO) {
        if (p->stdout_rd == NULL) return 0;
        DWORD avail = 0u, got = 0u;
        if (!PeekNamedPipe(p->stdout_rd, NULL, 0u, NULL, &avail, NULL)) return lw_ext_pipe_err();
        if (avail == 0u) return LW_EXT_RAW_WOULDBLOCK;
        DWORD want = (avail < (DWORD)cap) ? avail : (DWORD)cap;
        if (!ReadFile(p->stdout_rd, buf, want, &got, NULL)) return lw_ext_pipe_err();
        return (int32_t)got;
    }
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_TCP && p->tcp_sock != INVALID_SOCKET && g_wsa.loaded) {
        int n = g_wsa.recv_fn(p->tcp_sock, (char *)buf, (int)cap, 0);
        if (n >= 0) return (int32_t)n;
        return (g_wsa.lasterr_fn() == WSAEWOULDBLOCK) ? LW_EXT_RAW_WOULDBLOCK : LW_EXT_RAW_ERR;
    }
    return LW_EXT_RAW_ERR;
}

static int32_t lw_ext_os_is_alive(lw_ext_proc_t *p) {
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_STDIO) {
        if (p->proc_exited || p->proc_handle == NULL) return 0;
        DWORD wr = WaitForSingleObject(p->proc_handle, 0u);
        if (wr == WAIT_TIMEOUT) return 1;
        if (wr == WAIT_OBJECT_0) { p->proc_exited = true; return 0; }
        return LW_EXT_ERR_IO;
    }
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_TCP && p->tcp_sock != INVALID_SOCKET && g_wsa.loaded) {
        char probe = 0;
        int n = g_wsa.recv_fn(p->tcp_sock, &probe, 1, MSG_PEEK);
        return (n > 0 || (n < 0 && g_wsa.lasterr_fn() == WSAEWOULDBLOCK)) ? 1 : 0;
    }
    return 0;
}

static void lw_ext_proc_close_detached(lw_ext_proc_t *p) {
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_STDIO) {
        lw_ext_close_handle(p->stdin_wr);
        lw_ext_close_handle(p->stdin_evt);
        if (p->proc_handle != NULL) {
            if (!p->proc_exited && WaitForSingleObject(p->proc_handle, 50u) == WAIT_TIMEOUT) {
                (void)TerminateProcess(p->proc_handle, 1u);
                (void)WaitForSingleObject(p->proc_handle, 200u);
            }
            CloseHandle(p->proc_handle);
        }
        lw_ext_close_handle(p->stdout_rd);
    } else if (p->kind == (uint8_t)LW_EXT_TRANSPORT_TCP && p->tcp_sock != INVALID_SOCKET && g_wsa.loaded) {
        (void)g_wsa.close_fn(p->tcp_sock);
    }
    lw_ext_proc_init(p);
}

#else /* POSIX */

#ifdef SIGPIPE
static bool g_ext_sigpipe_inited = false;
static void lw_ext_ensure_sigpipe_ignored_locked(void) {
    if (g_ext_sigpipe_inited) return;
    g_ext_sigpipe_inited = true;
    struct sigaction old_sa;
    memset(&old_sa, 0, sizeof(old_sa));
    if (sigaction(SIGPIPE, NULL, &old_sa) == 0 &&
        ((old_sa.sa_flags & SA_SIGINFO) != 0 || old_sa.sa_handler != SIG_DFL)) {
        return;
    }
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = SIG_IGN;
    (void)sigemptyset(&sa.sa_mask);
    (void)sigaction(SIGPIPE, &sa, NULL);
}
static void lw_ext_ensure_sigpipe_ignored(void) {
    lw_ext_lock();
    lw_ext_ensure_sigpipe_ignored_locked();
    lw_ext_unlock();
}
#else
static void lw_ext_ensure_sigpipe_ignored_locked(void) {}
static void lw_ext_ensure_sigpipe_ignored(void) {}
#endif

static void lw_ext_close_fd(int fd) { if (fd >= 0) close(fd); }
static bool lw_ext_fd_flag(int fd, int get_cmd, int set_cmd, int flag) {
    int fl = fcntl(fd, get_cmd);
    return fl >= 0 && fcntl(fd, set_cmd, fl | flag) == 0;
}
static void lw_ext_child_fail(int err_fd) {
    uint8_t code = (uint8_t)(errno != 0 ? errno : 1);
    ssize_t w = write(err_fd, &code, 1u);
    (void)w;
    _exit(127);
}
static bool lw_ext_wait_reap(pid_t pid, int tries) {
    int st = 0;
    struct timespec ts = { 0, 10000000L };
    for (int i = 0; i < tries; i++) {
        pid_t r = waitpid(pid, &st, WNOHANG);
        if (r == pid || (r < 0 && errno == ECHILD)) return true;
        (void)nanosleep(&ts, NULL);
    }
    return false;
}

static int32_t lw_ext_parse_argv(const char *cmd, char *buf, size_t cap, char *argv[LW_EXT_MAX_ARGV]) {
    uint32_t argc = 0u;
    size_t pos = 0u;
    for (const char *p = cmd; *p != '\0'; ) {
        while (*p == ' ' || *p == '\t') p++;
        if (*p == '\0') break;
        if (argc >= LW_EXT_MAX_ARGV - 1u) return LW_EXT_ERR_INVALID_ARG;
        argv[argc++] = buf + pos;
        char q = '\0';
        while (*p != '\0') {
            char c = *p;
            if (q == '\0') {
                if (c == ' ' || c == '\t') break;
                if (c == '\'' || c == '"') { q = c; p++; continue; }
                if (c == '\\') {
                    if (*++p == '\0') { return LW_EXT_ERR_INVALID_ARG; }
                    c = *p;
                }
            } else if (c == q) {
                q = '\0'; p++; continue;
            } else if (q == '"' && c == '\\' && (p[1] == '"' || p[1] == '\\')) {
                c = *++p;
            }
            if (pos + 1u >= cap) return LW_EXT_ERR_INVALID_ARG;
            buf[pos++] = c; p++;
        }
        if (q != '\0' || pos >= cap) return LW_EXT_ERR_INVALID_ARG;
        buf[pos++] = '\0';
    }
    if (argc == 0u) return LW_EXT_ERR_INVALID_ARG;
    argv[argc] = NULL;
    return LW_EXT_OK;
}

static int32_t lw_ext_os_spawn_stdio(char *cmd_mut, const char *wd_or_null, lw_ext_proc_t *out) {
    lw_ext_proc_init(out);
    char arg_buf[LW_EXT_MAX_CMDLINE_BYTES + 2u];
    char *argv[LW_EXT_MAX_ARGV];
    int32_t prc = lw_ext_parse_argv(cmd_mut, arg_buf, sizeof(arg_buf), argv);
    if (prc != LW_EXT_OK) return prc;
    int in_p[2] = { -1, -1 }, out_p[2] = { -1, -1 }, err_p[2] = { -1, -1 };
    if (pipe(in_p) != 0 || pipe(out_p) != 0 || pipe(err_p) != 0 ||
        !lw_ext_fd_flag(in_p[1], F_GETFD, F_SETFD, FD_CLOEXEC) ||
        !lw_ext_fd_flag(out_p[0], F_GETFD, F_SETFD, FD_CLOEXEC) ||
        !lw_ext_fd_flag(err_p[0], F_GETFD, F_SETFD, FD_CLOEXEC) ||
        !lw_ext_fd_flag(err_p[1], F_GETFD, F_SETFD, FD_CLOEXEC)) {
        goto fail;
    }
    pid_t pid = fork();
    if (pid < 0) goto fail;
    if (pid == 0) {
        close(in_p[1]); close(out_p[0]); close(err_p[0]);
        /* Relocate err_p[1] and out_p[1] above fd 2 so dup2(..., 0/1) never clobbers them. */
        if (err_p[1] == STDIN_FILENO || err_p[1] == STDOUT_FILENO) {
            int moved = fcntl(err_p[1], F_DUPFD, 3);
            if (moved < 0 || !lw_ext_fd_flag(moved, F_GETFD, F_SETFD, FD_CLOEXEC)) lw_ext_child_fail(err_p[1]);
            close(err_p[1]);
            err_p[1] = moved;
        }
        if (out_p[1] == STDIN_FILENO) {
            int moved = fcntl(out_p[1], F_DUPFD, 3);
            if (moved < 0) lw_ext_child_fail(err_p[1]);
            close(out_p[1]);
            out_p[1] = moved;
        }
        if (dup2(in_p[0], STDIN_FILENO) < 0) lw_ext_child_fail(err_p[1]);
        if (in_p[0] != STDIN_FILENO) close(in_p[0]);
        if (dup2(out_p[1], STDOUT_FILENO) < 0) lw_ext_child_fail(err_p[1]);
        if (out_p[1] != STDOUT_FILENO) close(out_p[1]);
        if (wd_or_null != NULL && chdir(wd_or_null) != 0) lw_ext_child_fail(err_p[1]);
#ifdef SIGPIPE
        (void)signal(SIGPIPE, SIG_DFL);
#endif
        execvp(argv[0], argv);
        lw_ext_child_fail(err_p[1]);
    }
    close(in_p[0]); in_p[0] = -1; close(out_p[1]); out_p[1] = -1; close(err_p[1]); err_p[1] = -1;
    uint8_t exec_err = 0u;
    ssize_t er;
    do { er = read(err_p[0], &exec_err, 1u); } while (er < 0 && errno == EINTR);
    close(err_p[0]); err_p[0] = -1;
    if (er > 0) {
        int st = 0;
        while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
        goto fail;
    }
    (void)lw_ext_fd_flag(in_p[1], F_GETFL, F_SETFL, O_NONBLOCK);
    (void)lw_ext_fd_flag(out_p[0], F_GETFL, F_SETFL, O_NONBLOCK);
#ifdef F_SETNOSIGPIPE
    (void)fcntl(in_p[1], F_SETNOSIGPIPE, 1);
#endif
    lw_ext_ensure_sigpipe_ignored();
    out->kind = (uint8_t)LW_EXT_TRANSPORT_STDIO;
    out->child_pid = pid; out->stdin_fd = in_p[1]; out->stdout_fd = out_p[0];
    return LW_EXT_OK;
fail:
    lw_ext_close_fd(in_p[0]); lw_ext_close_fd(in_p[1]);
    lw_ext_close_fd(out_p[0]); lw_ext_close_fd(out_p[1]);
    lw_ext_close_fd(err_p[0]); lw_ext_close_fd(err_p[1]);
    return LW_EXT_ERR_SPAWN_FAILED;
}

static int32_t lw_ext_os_connect_tcp(uint16_t port, lw_ext_proc_t *out) {
    lw_ext_proc_init(out);
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return LW_EXT_ERR_IO;
    if (!lw_ext_fd_flag(fd, F_GETFD, F_SETFD, FD_CLOEXEC) ||
        !lw_ext_fd_flag(fd, F_GETFL, F_SETFL, O_NONBLOCK)) {
        close(fd); return LW_EXT_ERR_IO;
    }
#ifdef SO_NOSIGPIPE
    int one = 1;
    (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, (socklen_t)sizeof(one));
#endif
    struct sockaddr_in addr;
    lw_ext_fill_loopback_addr(&addr, port);
    if (connect(fd, (const struct sockaddr *)&addr, (socklen_t)sizeof(addr)) < 0) {
        struct pollfd pfd = { fd, POLLOUT, 0 };
        int so_err = 0;
        socklen_t opt_len = (socklen_t)sizeof(so_err);
        if ((errno != EINPROGRESS && errno != EINTR) || poll(&pfd, (nfds_t)1, LW_EXT_TCP_CONNECT_MS) <= 0 ||
            (pfd.revents & (POLLERR | POLLHUP | POLLNVAL)) != 0 ||
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &opt_len) != 0 || so_err != 0) {
            close(fd); return LW_EXT_ERR_SPAWN_FAILED;
        }
    }
    lw_ext_ensure_sigpipe_ignored();
    out->kind = (uint8_t)LW_EXT_TRANSPORT_TCP;
    out->tcp_fd = fd;
    return LW_EXT_OK;
}

static int32_t lw_ext_os_raw_write(lw_ext_proc_t *p, const uint8_t *buf, uint32_t len) {
    lw_ext_ensure_sigpipe_ignored_locked();
    ssize_t n = -1;
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_STDIO && p->stdin_fd >= 0) {
        do { n = write(p->stdin_fd, buf, (size_t)len); } while (n < 0 && errno == EINTR);
    } else if (p->kind == (uint8_t)LW_EXT_TRANSPORT_TCP && p->tcp_fd >= 0) {
#ifdef MSG_NOSIGNAL
        int flags = MSG_NOSIGNAL;
#else
        int flags = 0;
#endif
        do { n = send(p->tcp_fd, buf, (size_t)len, flags); } while (n < 0 && errno == EINTR);
    } else {
        return LW_EXT_RAW_ERR;
    }
    if (n > 0) return (int32_t)n;
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return LW_EXT_RAW_WOULDBLOCK;
    /* EPIPE (broken sidecar pipe / peer reset) and other errors return LW_EXT_RAW_ERR. */
    return LW_EXT_RAW_ERR;
}

static int32_t lw_ext_os_raw_read(lw_ext_proc_t *p, uint8_t *buf, uint32_t cap) {
    ssize_t n = -1;
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_STDIO && p->stdout_fd >= 0) {
        do { n = read(p->stdout_fd, buf, (size_t)cap); } while (n < 0 && errno == EINTR);
    } else if (p->kind == (uint8_t)LW_EXT_TRANSPORT_TCP && p->tcp_fd >= 0) {
        do { n = recv(p->tcp_fd, buf, (size_t)cap, 0); } while (n < 0 && errno == EINTR);
    } else {
        return 0;
    }
    if (n >= 0) return (int32_t)n;
    return (errno == EAGAIN || errno == EWOULDBLOCK) ? LW_EXT_RAW_WOULDBLOCK : LW_EXT_RAW_ERR;
}

static int32_t lw_ext_os_is_alive(lw_ext_proc_t *p) {
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_STDIO) {
        if (p->proc_exited || p->child_pid <= 0) return 0;
        int st = 0;
        pid_t r;
        do { r = waitpid(p->child_pid, &st, WNOHANG); } while (r < 0 && errno == EINTR);
        if (r == 0) return 1;
        if (r == p->child_pid || (r < 0 && errno == ECHILD)) {
            p->proc_exited = true; p->child_pid = (pid_t)-1; return 0;
        }
        return LW_EXT_ERR_IO;
    }
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_TCP && p->tcp_fd >= 0) {
        uint8_t probe = 0u;
        ssize_t n;
        do { n = recv(p->tcp_fd, &probe, 1u, MSG_PEEK); } while (n < 0 && errno == EINTR);
        return (n > 0 || (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK))) ? 1 : 0;
    }
    return 0;
}

static void lw_ext_proc_close_detached(lw_ext_proc_t *p) {
    if (p->kind == (uint8_t)LW_EXT_TRANSPORT_STDIO) {
        lw_ext_close_fd(p->stdin_fd);
        if (!p->proc_exited && p->child_pid > 0) {
            bool reaped = lw_ext_wait_reap(p->child_pid, 5);
            if (!reaped) { (void)kill(p->child_pid, SIGTERM); reaped = lw_ext_wait_reap(p->child_pid, 2); }
            if (!reaped) {
                int st = 0;
                (void)kill(p->child_pid, SIGKILL);
                while (waitpid(p->child_pid, &st, 0) < 0 && errno == EINTR) {}
            }
        }
        lw_ext_close_fd(p->stdout_fd);
    } else if (p->kind == (uint8_t)LW_EXT_TRANSPORT_TCP && p->tcp_fd >= 0) {
        close(p->tcp_fd);
    }
    lw_ext_proc_init(p);
}
#endif /* _WIN32 */

/* ==================== Public ABI v1 Core Functions ==================== */

uint32_t lw_ext_abi_version(void) { return LW_EXT_ABI_VERSION; }

int32_t lw_ext_host_create(uint8_t provider_kind) {
    lw_ext_host_rings_t *rings = (lw_ext_host_rings_t *)calloc(1u, sizeof(lw_ext_host_rings_t));
    if (rings == NULL) return LW_EXT_ERR_OUT_OF_MEMORY;
    lw_ext_lock();
    int32_t handle = LW_EXT_ERR_HOST_TABLE_FULL;
    for (uint32_t i = 0u; i < LW_EXT_MAX_HOSTS; i++) {
        lw_ext_host_slot_t *s = &g_ext_hosts[i];
        if (!s->in_use) {
            uint32_t g = s->generation + 1u;
            s->generation = (g == 0u || g > LW_EXT_HANDLE_GEN_MAX) ? 1u : g;
            s->in_use = true; s->spawning = false; s->cooldown_pending = false;
            s->provider_kind = provider_kind; s->state = (uint8_t)LW_EXT_STATE_READY;
            s->failure_count = 0u; s->cooldown_until_ms = 0u; s->last_error = LW_EXT_OK;
            lw_ext_proc_init(&s->proc);
            s->rings = rings; rings = NULL;
            handle = (int32_t)((s->generation << LW_EXT_HANDLE_GEN_SHIFT) | (i & LW_EXT_HANDLE_SLOT_MASK));
            break;
        }
    }
    lw_ext_unlock();
    free(rings);
    return handle;
}

int32_t lw_ext_host_destroy(int32_t handle) {
    lw_ext_proc_t detached;
    lw_ext_proc_init(&detached);
    lw_ext_lock();
    lw_ext_host_slot_t *s = lw_ext_resolve_locked(handle);
    if (s == NULL) { lw_ext_unlock(); return LW_EXT_ERR_INVALID_HANDLE; }
    detached = lw_ext_detach_proc_locked(s);
    lw_ext_host_rings_t *rings = s->rings;
    s->in_use = false; s->spawning = false; s->cooldown_pending = false; s->provider_kind = 0u;
    s->state = (uint8_t)LW_EXT_STATE_STOPPED; s->failure_count = 0u;
    s->cooldown_until_ms = 0u; s->last_error = LW_EXT_OK; s->rings = NULL;
    lw_ext_unlock();
    lw_ext_proc_close_detached(&detached);
    free(rings);
    return LW_EXT_OK;
}

static int32_t lw_ext_push_ring(int32_t handle, bool out, const uint8_t *data, uint32_t len) {
    lw_ext_lock();
    lw_ext_host_slot_t *s = lw_ext_resolve_locked(handle);
    int32_t rc = LW_EXT_ERR_INVALID_HANDLE;
    if (s != NULL) {
        if (s->state == (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN || s->state == (uint8_t)LW_EXT_STATE_STOPPED) {
            rc = LW_EXT_ERR_CIRCUIT_OPEN;
        } else {
            rc = lw_ext_ring_push(out ? &s->rings->outbound : &s->rings->inbound, data, len);
        }
    }
    lw_ext_unlock();
    return rc;
}

static int32_t lw_ext_pop_ring(int32_t handle, bool out, uint8_t *buf, uint32_t cap, uint32_t *out_len) {
    lw_ext_lock();
    lw_ext_host_slot_t *s = lw_ext_resolve_locked(handle);
    int32_t rc = (s == NULL) ? LW_EXT_ERR_INVALID_HANDLE
        : lw_ext_ring_pop(out ? &s->rings->outbound : &s->rings->inbound, buf, cap, out_len);
    lw_ext_unlock();
    return rc;
}

int32_t lw_ext_host_push_outbound(int32_t h, const uint8_t *d, uint32_t n) { return lw_ext_push_ring(h, true, d, n); }
int32_t lw_ext_host_pop_outbound(int32_t h, uint8_t *b, uint32_t c, uint32_t *n) { return lw_ext_pop_ring(h, true, b, c, n); }
int32_t lw_ext_host_push_inbound(int32_t h, const uint8_t *d, uint32_t n) { return lw_ext_push_ring(h, false, d, n); }
int32_t lw_ext_host_pop_inbound(int32_t h, uint8_t *b, uint32_t c, uint32_t *n) { return lw_ext_pop_ring(h, false, b, c, n); }

static uint64_t lw_ext_cooldown_deadline(uint64_t now_ms) {
    return (now_ms > UINT64_MAX - (uint64_t)LW_EXT_CIRCUIT_COOLDOWN_MS)
        ? UINT64_MAX : (now_ms + (uint64_t)LW_EXT_CIRCUIT_COOLDOWN_MS);
}

int32_t lw_ext_host_record_failure(int32_t handle, uint64_t now_ms) {
    lw_ext_lock();
    lw_ext_host_slot_t *s = lw_ext_resolve_locked(handle);
    if (s == NULL) { lw_ext_unlock(); return LW_EXT_ERR_INVALID_HANDLE; }
    if (s->state == (uint8_t)LW_EXT_STATE_STOPPED) { lw_ext_unlock(); return (int32_t)LW_EXT_STATE_STOPPED; }
    if (s->failure_count < UINT32_MAX) s->failure_count++;
    if (s->failure_count >= LW_EXT_CIRCUIT_FAIL_THRESHOLD) {
        s->state = (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN;
        s->cooldown_pending = false;
        s->cooldown_until_ms = lw_ext_cooldown_deadline(now_ms);
    } else if (s->state == (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN && s->cooldown_pending) {
        s->cooldown_pending = false;
        s->cooldown_until_ms = lw_ext_cooldown_deadline(now_ms);
    }
    int32_t state = (int32_t)s->state;
    lw_ext_unlock();
    return state;
}

int32_t lw_ext_host_is_healthy(int32_t handle, uint64_t now_ms) {
    lw_ext_lock();
    lw_ext_host_slot_t *s = lw_ext_resolve_locked(handle);
    if (s == NULL) { lw_ext_unlock(); return LW_EXT_ERR_INVALID_HANDLE; }
    if (s->state == (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN) {
        if (s->cooldown_pending) {
            s->cooldown_pending = false;
            s->cooldown_until_ms = lw_ext_cooldown_deadline(now_ms);
            lw_ext_unlock(); return 0;
        }
        if (now_ms >= s->cooldown_until_ms) {
            s->state = (uint8_t)LW_EXT_STATE_READY; s->failure_count = 0u;
            s->cooldown_until_ms = 0u; s->cooldown_pending = false;
        } else {
            lw_ext_unlock(); return 0;
        }
    }
    int32_t healthy = (s->state == (uint8_t)LW_EXT_STATE_READY) ? 1 : 0;
    lw_ext_unlock();
    return healthy;
}

int32_t lw_ext_host_set_state(int32_t handle, uint8_t state) {
    if (state > (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN) return LW_EXT_ERR_INVALID_ARG;
    lw_ext_lock();
    lw_ext_host_slot_t *s = lw_ext_resolve_locked(handle);
    if (s == NULL) { lw_ext_unlock(); return LW_EXT_ERR_INVALID_HANDLE; }
    s->state = state;
    if (state == (uint8_t)LW_EXT_STATE_READY || state == (uint8_t)LW_EXT_STATE_STOPPED) {
        s->failure_count = 0u; s->cooldown_until_ms = 0u; s->cooldown_pending = false;
    } else if (state == (uint8_t)LW_EXT_STATE_STARTING) {
        s->cooldown_until_ms = 0u; s->cooldown_pending = false;
    } else if (state == (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN && s->cooldown_until_ms == 0u) {
        /* Anchor deadline to caller's clock domain on first now_ms observation
         * (is_healthy / record_failure) instead of writing bare relative 30000 ms. */
        s->cooldown_pending = true;
    }
    lw_ext_unlock();
    return LW_EXT_OK;
}

static int32_t lw_ext_query_slot(int32_t handle, int field) {
    lw_ext_lock();
    lw_ext_host_slot_t *s = lw_ext_resolve_locked(handle);
    int32_t rc = LW_EXT_ERR_INVALID_HANDLE;
    if (s != NULL) {
        if (field == 0) rc = (int32_t)s->state;
        else if (field == 1) rc = s->last_error;
        else if (field == 2) rc = (int32_t)s->proc.kind;
        else rc = lw_ext_os_is_alive(&s->proc);
    }
    lw_ext_unlock();
    return rc;
}
int32_t lw_ext_host_get_state(int32_t handle) { return lw_ext_query_slot(handle, 0); }
int32_t lw_ext_host_record_success(int32_t handle) {
    return lw_ext_host_set_state(handle, (uint8_t)LW_EXT_STATE_READY);
}

/* ==================== Public ABI v1 Subprocess & TCP IPC ==================== */

static int32_t lw_ext_begin_attach(int32_t handle) {
    lw_ext_lock();
    lw_ext_host_slot_t *s = lw_ext_resolve_locked(handle);
    int32_t rc = LW_EXT_OK;
    if (s == NULL) rc = LW_EXT_ERR_INVALID_HANDLE;
    else if (s->state == (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN || s->state == (uint8_t)LW_EXT_STATE_STOPPED) rc = LW_EXT_ERR_CIRCUIT_OPEN;
    else if (s->spawning || s->proc.kind != (uint8_t)LW_EXT_TRANSPORT_NONE) rc = LW_EXT_ERR_ALREADY_RUNNING;
    else s->spawning = true;
    lw_ext_unlock();
    return rc;
}

static int32_t lw_ext_finish_attach(int32_t handle, int32_t rc, lw_ext_proc_t *spawned) {
    bool detach_spawned = false;
    lw_ext_lock();
    lw_ext_host_slot_t *s = lw_ext_resolve_locked(handle);
    if (s == NULL) {
        lw_ext_unlock();
        if (rc == LW_EXT_OK) lw_ext_proc_close_detached(spawned);
        return LW_EXT_ERR_INVALID_HANDLE;
    }
    s->spawning = false;
    if (s->state == (uint8_t)LW_EXT_STATE_CIRCUIT_OPEN || s->state == (uint8_t)LW_EXT_STATE_STOPPED) {
        detach_spawned = (rc == LW_EXT_OK);
        rc = LW_EXT_ERR_CIRCUIT_OPEN;
        s->last_error = rc;
    } else {
        s->last_error = rc;
        if (rc == LW_EXT_OK) { s->proc = *spawned; lw_ext_io_reset(&s->rings->io); }
    }
    lw_ext_unlock();
    if (detach_spawned) lw_ext_proc_close_detached(spawned);
    return rc;
}

/* Returns 1 when *got == want, 0 on would-block/partial/eof, or LW_EXT_ERR_IO. */
static int32_t lw_ext_read_chunk_nb(lw_ext_proc_t *p, uint8_t *dst, uint32_t *got, uint32_t want, bool *eof) {
    int32_t r = lw_ext_os_raw_read(p, dst + *got, want - *got);
    if (r == LW_EXT_RAW_WOULDBLOCK) return 0;
    if (r == 0) { *eof = true; return 0; }
    if (r < 0) return LW_EXT_ERR_IO;
    *got += (uint32_t)r;
    return (*got == want) ? 1 : 0;
}

int32_t lw_ext_host_spawn_stdio_bytes(
    int32_t handle, const uint8_t *cmdline, uint32_t cmdline_len, const uint8_t *workdir, uint32_t workdir_len
) {
    char cmd_mut[LW_EXT_MAX_CMDLINE_BYTES + 1u], wd_mut[LW_EXT_MAX_WORKDIR_BYTES + 1u];
    if (cmdline_len == 0u ||
        !lw_ext_copy_safe_text(cmdline, cmdline_len, LW_EXT_MAX_CMDLINE_BYTES, true, true, cmd_mut) ||
        !lw_ext_copy_safe_text(workdir, workdir_len, LW_EXT_MAX_WORKDIR_BYTES, false, false, wd_mut)) {
        return LW_EXT_ERR_INVALID_ARG;
    }
    int32_t guard = lw_ext_begin_attach(handle);
    if (guard != LW_EXT_OK) return guard;
    lw_ext_proc_t spawned;
    int32_t rc = lw_ext_os_spawn_stdio(cmd_mut, (workdir_len > 0u) ? wd_mut : NULL, &spawned);
    return lw_ext_finish_attach(handle, rc, &spawned);
}

int32_t lw_ext_host_spawn_stdio(int32_t handle, const char *cmdline, const char *workdir) {
    uint32_t cmd_len = 0u, wd_len = 0u;
    if (!lw_ext_strnlen_bounded(cmdline, LW_EXT_MAX_CMDLINE_BYTES, &cmd_len) || cmd_len == 0u) {
        return LW_EXT_ERR_INVALID_ARG;
    }
    if (workdir != NULL && !lw_ext_strnlen_bounded(workdir, LW_EXT_MAX_WORKDIR_BYTES, &wd_len)) {
        return LW_EXT_ERR_INVALID_ARG;
    }
    return lw_ext_host_spawn_stdio_bytes(handle, (const uint8_t *)cmdline, cmd_len, (const uint8_t *)workdir, wd_len);
}

int32_t lw_ext_host_connect_tcp(int32_t handle, uint16_t port) {
    if (port == 0u) return LW_EXT_ERR_INVALID_ARG;
    int32_t guard = lw_ext_begin_attach(handle);
    if (guard != LW_EXT_OK) return guard;
    lw_ext_proc_t spawned;
    int32_t rc = lw_ext_os_connect_tcp(port, &spawned);
    return lw_ext_finish_attach(handle, rc, &spawned);
}

int32_t lw_ext_host_poll_io(int32_t handle, uint32_t max_frames) {
    lw_ext_proc_t detached;
    lw_ext_proc_init(&detached);
    int32_t result = 0;

    lw_ext_lock();
    lw_ext_host_slot_t *s = lw_ext_resolve_locked(handle);
    if (s == NULL) { lw_ext_unlock(); return LW_EXT_ERR_INVALID_HANDLE; }
    if (s->proc.kind == (uint8_t)LW_EXT_TRANSPORT_NONE) { lw_ext_unlock(); return LW_EXT_ERR_NOT_RUNNING; }
    if (max_frames == 0u) { lw_ext_unlock(); return LW_EXT_OK; }

    uint32_t limit = (max_frames > LW_EXT_RING_CAP) ? LW_EXT_RING_CAP : max_frames;
    lw_ext_io_buf_t *io = &s->rings->io;
    lw_ext_ring_t *out_r = &s->rings->outbound, *in_r = &s->rings->inbound;
    uint32_t tx_done = 0u, rx_done = 0u;
    bool fatal = false, saw_eof = false;

    while (!fatal) {
        if (io->tx_sent < io->tx_len) {
            int32_t w = lw_ext_os_raw_write(&s->proc, io->tx_buf + io->tx_sent, io->tx_len - io->tx_sent);
            if (w > 0) {
                io->tx_sent += (uint32_t)w;
                if (io->tx_sent == io->tx_len) { io->tx_len = io->tx_sent = 0u; tx_done++; }
                continue;
            }
            if (w == LW_EXT_RAW_WOULDBLOCK) break;
            result = s->last_error = LW_EXT_ERR_IO;
            detached = lw_ext_detach_proc_locked(s); fatal = true; break;
        }
        if (tx_done >= limit || out_r->count == 0u) break;
        const uint8_t *raw = out_r->slots[out_r->head];
        uint32_t flen = lw_ext_read_u32_le(raw);
        int32_t vrc = lw_ext_validate_wire_len(flen);
        if (vrc == LW_EXT_OK && raw[LW_EXT_FRAME_HEADER_BYTES + flen - 1u] == (uint8_t)'\n') {
            vrc = LW_EXT_ERR_INVALID_ARG;
        }
        out_r->head = (out_r->head + 1u) % LW_EXT_RING_CAP; out_r->count--;
        if (vrc != LW_EXT_OK) {
            result = s->last_error = vrc;
            detached = lw_ext_detach_proc_locked(s);
            fatal = true;
            break;
        }
        io->tx_len = LW_EXT_FRAME_HEADER_BYTES + flen; io->tx_sent = 0u;
        memcpy(io->tx_buf, raw, (size_t)io->tx_len);
    }

    while (!fatal && !saw_eof && rx_done < limit && in_r->count < LW_EXT_RING_CAP) {
        if (io->rx_hdr_got < LW_EXT_FRAME_HEADER_BYTES) {
            int32_t hr = lw_ext_read_chunk_nb(&s->proc, io->rx_hdr, &io->rx_hdr_got, LW_EXT_FRAME_HEADER_BYTES, &saw_eof);
            if (hr < 0) { result = s->last_error = hr; detached = lw_ext_detach_proc_locked(s); fatal = true; break; }
            if (hr == 0) break;
            uint32_t flen = lw_ext_read_u32_le(io->rx_hdr);
            int32_t lrc = lw_ext_validate_wire_len(flen);
            if (lrc != LW_EXT_OK) { result = s->last_error = lrc; detached = lw_ext_detach_proc_locked(s); fatal = true; break; }
            io->rx_body_len = flen; io->rx_body_got = 0u;
        }
        int32_t br = lw_ext_read_chunk_nb(&s->proc, io->rx_body, &io->rx_body_got, io->rx_body_len, &saw_eof);
        if (br < 0) { result = s->last_error = br; detached = lw_ext_detach_proc_locked(s); fatal = true; break; }
        if (br == 0) break;
        if (io->rx_body[io->rx_body_len - 1u] == (uint8_t)'\n') {
            result = s->last_error = LW_EXT_ERR_INVALID_ARG;
            detached = lw_ext_detach_proc_locked(s); fatal = true; break;
        }
        int32_t prc = lw_ext_ring_push(in_r, io->rx_body, io->rx_body_len);
        io->rx_hdr_got = io->rx_body_len = io->rx_body_got = 0u;
        if (prc != LW_EXT_OK) { result = s->last_error = prc; fatal = true; break; }
        rx_done++;
    }

    if (!fatal) {
        uint32_t total = tx_done + rx_done;
        if (saw_eof) {
            bool trunc = (io->rx_hdr_got > 0u || io->rx_body_got > 0u);
            s->last_error = LW_EXT_ERR_EOF;
            detached = lw_ext_detach_proc_locked(s);
            result = (trunc || total == 0u) ? LW_EXT_ERR_EOF : (int32_t)total;
        } else {
            result = (int32_t)total;
        }
    }
    lw_ext_unlock();
    if (detached.kind != (uint8_t)LW_EXT_TRANSPORT_NONE) lw_ext_proc_close_detached(&detached);
    return result;
}

int32_t lw_ext_host_is_alive(int32_t handle) { return lw_ext_query_slot(handle, 3); }
int32_t lw_ext_host_last_error(int32_t handle) { return lw_ext_query_slot(handle, 1); }
int32_t lw_ext_host_transport_kind(int32_t handle) { return lw_ext_query_slot(handle, 2); }
int32_t lw_ext_host_stop_process(int32_t handle) {
    lw_ext_proc_t detached;
    lw_ext_proc_init(&detached);
    lw_ext_lock();
    lw_ext_host_slot_t *s = lw_ext_resolve_locked(handle);
    if (s == NULL) { lw_ext_unlock(); return LW_EXT_ERR_INVALID_HANDLE; }
    detached = lw_ext_detach_proc_locked(s);
    lw_ext_unlock();
    lw_ext_proc_close_detached(&detached);
    return LW_EXT_OK;
}

int32_t lw_ext_validate_wire_frame(const uint8_t *wire, uint32_t wire_len, uint32_t *out_payload_len) {
    if (out_payload_len == NULL) return LW_EXT_ERR_INVALID_ARG;
    *out_payload_len = 0u;
    if (wire == NULL || wire_len < LW_EXT_FRAME_HEADER_BYTES) return LW_EXT_ERR_INVALID_ARG;
    uint32_t flen = lw_ext_read_u32_le(wire);
    int32_t lrc = lw_ext_validate_wire_len(flen);
    if (lrc != LW_EXT_OK) return lrc;
    *out_payload_len = flen;
    if ((wire_len - LW_EXT_FRAME_HEADER_BYTES) < flen) return LW_EXT_ERR_BUFFER_TOO_SMALL;
    return (wire[LW_EXT_FRAME_HEADER_BYTES + flen - 1u] == (uint8_t)'\n') ? LW_EXT_ERR_INVALID_ARG : LW_EXT_OK;
}
