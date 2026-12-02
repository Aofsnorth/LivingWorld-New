// Cross-platform non-blocking TCP/UDP socket, signal, compression (DEFLATE/zlib),
// HTTP/HTTPS, CRC-32, SHA-256, and TUI FFI.
//
// Public invariants:
// - Hard native FFI boundary: validates lengths in Goose and never exposes raw C pointers to domain layers.
// - All DEFLATE/zlib wrappers enforce `MAX_DECOMPRESS_BYTES` (16 MiB) and clamp compression levels to `[0..9]`;
//   `zlib_decompress_limit` rejects inputs shorter than 6 bytes (header + Adler-32).
// - `http_request` validates method (`1..16` B) and URL (`1..4096` B) and defaults non-positive timeouts to 10,000 ms.
namespace net;

import std;

const MAX_DECOMPRESS_BYTES:   i64 = 16777216; // 16 MiB strict decompression cap
const DEFAULT_COMPRESS_LEVEL: i32 = 6;

extern fn init() -> i64 = "lw_net_init";
extern fn stop_requested() -> bool = "lw_stop_requested";
extern fn request_stop() = "lw_request_stop";
extern fn local_time_hms(out: u8[>..]&) = "lw_local_time_hms";

extern fn tcp_listen(host: const u8[:], port: i32) -> i64 = "lw_tcp_listen";
extern fn tcp_accept(listen_fd: i64) -> i64 = "lw_tcp_accept";
extern fn tcp_connect(host: const u8[:], port: i32) -> i64 = "lw_tcp_connect";
extern fn tcp_recv(fd: i64, out: u8[>..]&, max_bytes: i64) -> i64 = "lw_tcp_recv";
extern fn tcp_send(fd: i64, data: const u8[:]) -> i64 = "lw_tcp_send";

extern fn udp_bind(host: const u8[:], port: i32) -> i64 = "lw_udp_bind";
extern fn udp_recvfrom(fd: i64, peer_out: u8[>..]&, data_out: u8[>..]&) -> i64 = "lw_udp_recvfrom";
extern fn udp_sendto(fd: i64, host: const u8[:], port: i32, data: const u8[:]) -> i64 = "lw_udp_sendto";
extern fn local_ipv4(out: u8[>..]&) -> bool = "lw_local_ipv4";

extern fn close(fd: i64) = "lw_sock_close";

extern fn crc32(data: const u8[:]) -> u32 = "lw_crc32";
extern fn adler32(data: const u8[:]) -> u32 = "lw_adler32";
extern fn zlib_wrap(data: const u8[:], out: u8[>..]&) = "lw_zlib_wrap";
extern fn flate_compress_raw(src: const u8[:], level: i32, out: u8[>..]&) -> bool = "lw_flate_compress";
extern fn flate_decompress_raw(src: const u8[:], max_out: i64, out: u8[>..]&) -> bool = "lw_flate_decompress";
extern fn zlib_compress_raw(src: const u8[:], level: i32, out: u8[>..]&) -> bool = "lw_zlib_compress";
extern fn zlib_decompress_raw(src: const u8[:], max_out: i64, out: u8[>..]&) -> bool = "lw_zlib_decompress";

extern fn http_request_raw(
    method:     const u8[:],
    url:        const u8[:],
    headers:    const u8[:],
    body:       const u8[:],
    timeout_ms: i32,
    resp_out:   u8[>..]&,
) -> i32 = "lw_http_request";

extern fn png_encode_rgba(rgba: const u8[:], width: i32, height: i32, out: u8[>..]&) -> bool = "lw_png_encode_rgba";
extern fn png_decode_rgba(png: const u8[:], out_rgba: u8[>..]&) -> i64 = "lw_png_decode_rgba";
extern fn sha256_hex(data: const u8[:], out: u8[>..]&) = "lw_sha256_hex";
extern fn stdin_readline(out: u8[>..]&) -> bool = "lw_stdin_readline";

extern fn tui_init() -> bool = "lw_tui_init";
extern fn tui_shutdown() = "lw_tui_shutdown";
extern fn tui_size() -> i64 = "lw_tui_size";
extern fn tui_poll_key() -> i32 = "lw_tui_poll_key";
extern fn tui_write(data: const u8[:]) = "lw_tui_write";

// Safe bounds-checked RFC 1951 raw DEFLATE wrappers (used by Bedrock 0x00 Flate batches).
fn flate_compress_level(src: const u8[:], level: i32, out: u8[>..]&) -> bool {
    if src.len > MAX_DECOMPRESS_BYTES { return false; }
    var lvl = level;
    if lvl < 0 { lvl = 0; }
    if lvl > 9 { lvl = 9; }
    return flate_compress_raw(src, lvl, out);
}

fn flate_compress(src: const u8[:], out: u8[>..]&) -> bool {
    return flate_compress_level(src, DEFAULT_COMPRESS_LEVEL, out);
}

fn flate_decompress_limit(src: const u8[:], max_out: i64, out: u8[>..]&) -> bool {
    if src.len == 0 || src.len > MAX_DECOMPRESS_BYTES { return false; }
    var lim = max_out;
    if lim <= 0 || lim > MAX_DECOMPRESS_BYTES { lim = MAX_DECOMPRESS_BYTES; }
    return flate_decompress_raw(src, lim, out);
}

fn flate_decompress(src: const u8[:], out: u8[>..]&) -> bool {
    return flate_decompress_limit(src, MAX_DECOMPRESS_BYTES, out);
}

// Safe bounds-checked RFC 1950 zlib wrappers (used by Java SetCompression, LWR2, Anvil .mca).
fn zlib_compress_level(src: const u8[:], level: i32, out: u8[>..]&) -> bool {
    if src.len > MAX_DECOMPRESS_BYTES { return false; }
    var lvl = level;
    if lvl < 0 { lvl = 0; }
    if lvl > 9 { lvl = 9; }
    return zlib_compress_raw(src, lvl, out);
}

fn zlib_compress(src: const u8[:], out: u8[>..]&) -> bool {
    return zlib_compress_level(src, DEFAULT_COMPRESS_LEVEL, out);
}

fn zlib_decompress_limit(src: const u8[:], max_out: i64, out: u8[>..]&) -> bool {
    if src.len < 6 || src.len > MAX_DECOMPRESS_BYTES { return false; }
    var lim = max_out;
    if lim <= 0 || lim > MAX_DECOMPRESS_BYTES { lim = MAX_DECOMPRESS_BYTES; }
    return zlib_decompress_raw(src, lim, out);
}

fn zlib_decompress(src: const u8[:], out: u8[>..]&) -> bool {
    return zlib_decompress_limit(src, MAX_DECOMPRESS_BYTES, out);
}

// Safe optional HTTP/HTTPS request helpers (returns HTTP status code or -1 on error/unsupported).
fn http_request(
    method:     const u8[:],
    url:        const u8[:],
    headers:    const u8[:],
    body:       const u8[:],
    timeout_ms: i32,
    resp_out:   u8[>..]&,
) -> i32 {
    if method.len == 0 || method.len > 16 || url.len == 0 || url.len > 4096 { return -1; }
    let tmo = if timeout_ms > 0 { timeout_ms } else { 10000 };
    return http_request_raw(method, url, headers, body, tmo, resp_out);
}

fn http_get(url: const u8[:], headers: const u8[:], timeout_ms: i32, resp_out: u8[>..]&) -> i32 {
    return http_request("GET", url, headers, "", timeout_ms, resp_out);
}

fn http_post(url: const u8[:], headers: const u8[:], body: const u8[:], timeout_ms: i32, resp_out: u8[>..]&) -> i32 {
    return http_request("POST", url, headers, body, timeout_ms, resp_out);
}
