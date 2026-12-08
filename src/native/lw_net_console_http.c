/*
 * LivingWorld Native C99 Shim - HTTP/HTTPS & Interactive TUI Console (lw_net_console_http.c)
 *
 * Extracted from lw_net_transport.c (ADR-0006).
 */

#include "goose.h"
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

#ifdef _WIN32
  #define WIN32_LEAN_AND_MEAN
  #include <windows.h>
  #include <io.h>
#else
  #include <unistd.h>
  #include <termios.h>
  #include <sys/ioctl.h>
  #include <sys/select.h>
#endif

typedef struct {
    const uint8_t *data;
    int64_t len;
} lw_sl_u8;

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
typedef BOOL (WINAPI *pfn_WinHttpSetOption)(LW_HINTERNET, DWORD, LPVOID, DWORD);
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
    if (!src || len <= 0) {
        if (dst && dst_cap > 0) dst[0] = 0;
        return 0;
    }
    int n = MultiByteToWideChar(CP_UTF8, 0, (const char *)src, (int)len, dst, dst_cap - 1);
    if (n < 0) n = 0;
    dst[n] = 0;
    return n;
}
#endif

/*
 * Thread-safe WinHTTP helper writing response bytes into a heap buffer (*out_buf, *out_len).
 * Never touches Goose runtime/builder APIs so it can run safely on background worker threads.
 */
#ifdef _WIN32
static int32_t lw_http_request_buf(const uint8_t *method_data, int64_t method_len,
                                   const uint8_t *url_data, int64_t url_len,
                                   const uint8_t *headers_data, int64_t headers_len,
                                   const uint8_t *body_data, int64_t body_len,
                                   int32_t timeout_ms,
                                   uint8_t **out_buf, int64_t *out_len) {
    if (out_buf) *out_buf = NULL;
    if (out_len) *out_len = 0;
    if (method_len <= 0 || method_len > 16 || !method_data) return -1;
    if (url_len <= 0 || url_len > 4096 || !url_data) return -1;
    if (headers_len < 0 || headers_len > 8192 || (headers_len > 0 && !headers_data)) return -1;
    if (body_len < 0 || body_len > (4 * 1024 * 1024) || (body_len > 0 && !body_data)) return -1;

    static HMODULE hMod = NULL;
    static pfn_WinHttpOpen fnOpen = NULL;
    static pfn_WinHttpSetTimeouts fnTimeouts = NULL;
    static pfn_WinHttpSetOption fnSetOption = NULL;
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
    static volatile LONG loaded = 0;

    if (InterlockedCompareExchange(&loaded, 1, 0) == 0) {
        hMod = LoadLibraryA("winhttp.dll");
        if (hMod) {
            fnOpen = (pfn_WinHttpOpen)GetProcAddress(hMod, "WinHttpOpen");
            fnTimeouts = (pfn_WinHttpSetTimeouts)GetProcAddress(hMod, "WinHttpSetTimeouts");
            fnSetOption = (pfn_WinHttpSetOption)GetProcAddress(hMod, "WinHttpSetOption");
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
        InterlockedExchange(&loaded, 2);
    } else {
        while (InterlockedCompareExchange(&loaded, 2, 2) != 2) {
            Sleep(0);
        }
    }
    if (!fnOpen || !fnSetOption || !fnCrack || !fnConnect || !fnOpenReq || !fnSend ||
        !fnRecv || !fnQueryHdrs || !fnQueryAvail || !fnRead || !fnClose) {
        return -1;
    }

    WCHAR wmethod[32];
    WCHAR wurl[4100];
    WCHAR whost[512];
    WCHAR wpath[4100];
    whost[0] = 0;
    wpath[0] = 0;
    lw_utf8_to_wide(method_data, method_len, wmethod, 32);
    int wurl_len = lw_utf8_to_wide(url_data, url_len, wurl, 4100);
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
    uint8_t *acc = NULL;
    int64_t acc_len = 0;
    int64_t acc_cap = 0;
    LW_HINTERNET hConn = fnConnect(hSess, whost, uc.nPort, 0);
    LW_HINTERNET hReq = NULL;
    if (hConn) {
        DWORD req_flags = (uc.nScheme == 2 /* INTERNET_SCHEME_HTTPS */) ? 0x00800000u : 0u;
        hReq = fnOpenReq(hConn, wmethod, wpath[0] ? wpath : L"/", NULL, NULL, NULL, req_flags);
    }
    if (hReq) {
        /* Disable automatic redirects to prevent SSRF pivots and HTTPS->HTTP downgrades. */
        DWORD redir_policy = 0u; /* WINHTTP_OPTION_REDIRECT_POLICY_NEVER */
        if (!fnSetOption(hReq, 88u /* WINHTTP_OPTION_REDIRECT_POLICY */, &redir_policy, sizeof(redir_policy))) {
            fnClose(hReq);
            hReq = NULL;
        }
    }
    if (hReq) {
        if (headers_len > 0 && headers_len <= 8192 && fnAddHdrs) {
            WCHAR *whdrs = (WCHAR *)malloc((size_t)(headers_len + 2) * sizeof(WCHAR));
            if (whdrs) {
                int whlen = lw_utf8_to_wide(headers_data, headers_len, whdrs, (int)headers_len + 2);
                if (whlen > 0) {
                    fnAddHdrs(hReq, whdrs, (DWORD)whlen, 0x20000000u /* WINHTTP_ADDREQ_FLAG_ADD */);
                }
                free(whdrs);
            }
        }
        LPVOID opt_body = (body_len > 0) ? (LPVOID)body_data : NULL;
        DWORD blen = (DWORD)body_len;
        if (fnSend(hReq, NULL, 0, opt_body, blen, blen, 0) && fnRecv(hReq, NULL)) {
            DWORD code = 0;
            DWORD code_sz = sizeof(code);
            /* WINHTTP_QUERY_STATUS_CODE (19) | WINHTTP_QUERY_FLAG_NUMBER (0x20000000) */
            if (fnQueryHdrs(hReq, 19u | 0x20000000u, NULL, &code, &code_sz, NULL)) {
                status = (int32_t)code;
                const int64_t max_body = 4 * 1024 * 1024;
                for (;;) {
                    DWORD avail = 0;
                    if (!fnQueryAvail(hReq, &avail) || avail == 0) break;
                    if (acc_len >= max_body) break;
                    uint8_t chunk[4096];
                    DWORD want = avail < sizeof(chunk) ? avail : (DWORD)sizeof(chunk);
                    if (acc_len + want > max_body) want = (DWORD)(max_body - acc_len);
                    DWORD got = 0;
                    if (!fnRead(hReq, chunk, want, &got) || got == 0) break;
                    if (acc_len + (int64_t)got > acc_cap) {
                        int64_t ncap = acc_cap > 0 ? acc_cap * 2 : 4096;
                        while (ncap < acc_len + (int64_t)got) ncap *= 2;
                        if (ncap > max_body) ncap = max_body;
                        uint8_t *nb = (uint8_t *)realloc(acc, (size_t)ncap);
                        if (!nb) {
                            free(acc);
                            acc = NULL;
                            acc_len = 0;
                            status = -1;
                            break;
                        }
                        acc = nb;
                        acc_cap = ncap;
                    }
                    memcpy(acc + acc_len, chunk, (size_t)got);
                    acc_len += (int64_t)got;
                }
            }
        }
    }
    if (hReq) fnClose(hReq);
    if (hConn) fnClose(hConn);
    fnClose(hSess);
    if (out_buf && out_len) {
        *out_buf = acc;
        *out_len = acc_len;
    } else if (acc) {
        free(acc);
    }
    return status;
}

#define LW_ASYNC_HTTP_MAX_JOBS 8

typedef struct {
    volatile LONG state; /* 0 = free, 1 = running, 2 = done, 3 = initializing */
    int64_t job_id;
    uint8_t *method;
    int64_t method_len;
    uint8_t *url;
    int64_t url_len;
    uint8_t *headers;
    int64_t headers_len;
    uint8_t *body;
    int64_t body_len;
    int32_t timeout_ms;
    int32_t status;
    uint8_t *resp_buf;
    int64_t resp_len;
} lw_async_http_job_t;

static lw_async_http_job_t g_lw_async_http[LW_ASYNC_HTTP_MAX_JOBS];
static volatile LONG64 g_lw_async_http_next_id = 0;

static void lw_async_http_free_req(lw_async_http_job_t *j) {
    if (j->method) { free(j->method); j->method = NULL; }
    if (j->url) { free(j->url); j->url = NULL; }
    if (j->headers) { free(j->headers); j->headers = NULL; }
    if (j->body) { free(j->body); j->body = NULL; }
}

static DWORD WINAPI lw_async_http_worker(LPVOID arg) {
    lw_async_http_job_t *j = (lw_async_http_job_t *)arg;
    j->status = lw_http_request_buf(
        j->method, j->method_len,
        j->url, j->url_len,
        j->headers, j->headers_len,
        j->body, j->body_len,
        j->timeout_ms,
        &j->resp_buf, &j->resp_len
    );
    lw_async_http_free_req(j);
    InterlockedExchange(&j->state, 2);
    return 0;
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
    uint8_t *buf = NULL;
    int64_t len = 0;
    int32_t status = lw_http_request_buf(
        method.data, method.len,
        url.data, url.len,
        headers.data, headers.len,
        body.data, body.len,
        timeout_ms,
        &buf, &len
    );
    if (buf) {
        if (len > 0) gs_bld_append(resp_out, buf, (size_t)len);
        free(buf);
    }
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

/* Starts a non-blocking HTTP/HTTPS request on a background thread. Returns job_id > 0 or -1. */
int64_t lw_http_async_start(lw_sl_u8 method, lw_sl_u8 url, lw_sl_u8 headers,
                            lw_sl_u8 body, int32_t timeout_ms) {
#ifdef _WIN32
    if (method.len <= 0 || method.len > 16 || !method.data) return -1;
    if (url.len <= 0 || url.len > 4096 || !url.data) return -1;
    if (headers.len < 0 || headers.len > 8192 || (headers.len > 0 && !headers.data)) return -1;
    if (body.len < 0 || body.len > (4 * 1024 * 1024) || (body.len > 0 && !body.data)) return -1;

    int slot = -1;
    for (int i = 0; i < LW_ASYNC_HTTP_MAX_JOBS; i++) {
        if (InterlockedCompareExchange(&g_lw_async_http[i].state, 3, 0) == 0) {
            slot = i;
            break;
        }
    }
    if (slot < 0) return -1;

    lw_async_http_job_t *j = &g_lw_async_http[slot];
    j->method = (uint8_t *)malloc((size_t)method.len);
    j->url = (uint8_t *)malloc((size_t)url.len);
    j->headers = headers.len > 0 ? (uint8_t *)malloc((size_t)headers.len) : NULL;
    j->body = body.len > 0 ? (uint8_t *)malloc((size_t)body.len) : NULL;
    if (!j->method || !j->url || (headers.len > 0 && !j->headers) || (body.len > 0 && !j->body)) {
        lw_async_http_free_req(j);
        InterlockedExchange(&j->state, 0);
        return -1;
    }
    memcpy(j->method, method.data, (size_t)method.len);
    j->method_len = method.len;
    memcpy(j->url, url.data, (size_t)url.len);
    j->url_len = url.len;
    if (headers.len > 0) memcpy(j->headers, headers.data, (size_t)headers.len);
    j->headers_len = headers.len;
    if (body.len > 0) memcpy(j->body, body.data, (size_t)body.len);
    j->body_len = body.len;
    j->timeout_ms = timeout_ms > 0 ? timeout_ms : 10000;
    j->status = -1;
    j->resp_buf = NULL;
    j->resp_len = 0;
    int64_t jid = (int64_t)InterlockedIncrement64(&g_lw_async_http_next_id);
    if (jid <= 0) {
        InterlockedCompareExchange64(&g_lw_async_http_next_id, 1, jid);
        jid = (int64_t)InterlockedIncrement64(&g_lw_async_http_next_id);
    }
    j->job_id = jid;
    InterlockedExchange(&j->state, 1);

    HANDLE th = CreateThread(NULL, 0, lw_async_http_worker, j, 0, NULL);
    if (!th) {
        lw_async_http_free_req(j);
        j->job_id = 0;
        InterlockedExchange(&j->state, 0);
        return -1;
    }
    CloseHandle(th);
    return jid;
#else
    (void)method;
    (void)url;
    (void)headers;
    (void)body;
    (void)timeout_ms;
    return -1;
#endif
}

/* Polls an async HTTP job: -2 = pending, -1 = error/invalid, >= 0 = HTTP status (appends body to resp_out). */
int32_t lw_http_async_poll(int64_t job_id, gs_rref resp_out) {
#ifdef _WIN32
    if (job_id <= 0) return -1;
    for (int i = 0; i < LW_ASYNC_HTTP_MAX_JOBS; i++) {
        lw_async_http_job_t *j = &g_lw_async_http[i];
        LONG st = InterlockedCompareExchange(&j->state, 0, 0);
        if (st == 0 || st == 3 || j->job_id != job_id) continue;
        if (st == 1) return -2;
        if (InterlockedCompareExchange(&j->state, 3, 2) != 2) return -2;
        int32_t status = j->status;
        if (j->resp_buf) {
            if (j->resp_len > 0) gs_bld_append(resp_out, j->resp_buf, (size_t)j->resp_len);
            free(j->resp_buf);
            j->resp_buf = NULL;
            j->resp_len = 0;
        }
        j->job_id = 0;
        InterlockedExchange(&j->state, 0);
        return status;
    }
    return -1;
#else
    (void)job_id;
    (void)resp_out;
    return -1;
#endif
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
    if (data.len > 0 && data.data) {
        fwrite(data.data, 1, (size_t)data.len, stdout);
        fflush(stdout);
    }
}
