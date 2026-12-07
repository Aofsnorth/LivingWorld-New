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
const MAX_HOST_LEN:           i64 = 63;       // Matches LW_MAX_HOST_LEN (64) minus C NUL terminator
const MAX_TCP_IO_BYTES:       i64 = 16777216; // 16 MiB strict TCP I/O cap
const MAX_UDP_DATAGRAM_BYTES: i64 = 65507;
const MAX_BATCH_BYTES:        i64 = 4194304;  // 4 MiB strict batch buffer cap
const MAX_HTTP_HEADERS_BYTES: i64 = 8192;
const MAX_HTTP_BODY_BYTES:    i64 = 4194304;  // 4 MiB strict HTTP request body cap
const MAX_TCP_BATCH_READS:    i32 = 64;
const MAX_UDP_BATCH_PKTS:     i32 = 64;
const MIN_SOCK_BUF_BYTES:     i32 = 4096;
const MAX_SOCK_BUF_BYTES:     i32 = 16777216;
const HTTP_ASYNC_PENDING:     i32 = -2;

// Zero-copy slice bounds for a single datagram decoded from udp_recv_batch().
struct UdpBatchItem {
    peer_start:  i64,
    peer_end:    i64,
    data_start:  i64,
    data_end:    i64,
    next_cursor: i64,
    ok:          bool,
}

extern fn init() -> i64 = "lw_net_init";
extern fn stop_requested() -> bool = "lw_stop_requested";
extern fn request_stop() = "lw_request_stop";
extern fn local_time_hms(out: u8[>..]&) = "lw_local_time_hms";

extern fn tcp_listen_raw(host: const u8[:], port: i32) -> i64 = "lw_tcp_listen";
extern fn tcp_accept_raw(listen_fd: i64) -> i64 = "lw_tcp_accept";
extern fn tcp_peer_ip_raw(fd: i64, out: u8[>..]&) -> bool = "lw_tcp_peer_ip";
extern fn tcp_connect_raw(host: const u8[:], port: i32) -> i64 = "lw_tcp_connect";
extern fn tcp_recv_raw(fd: i64, out: u8[>..]&, max_bytes: i64) -> i64 = "lw_tcp_recv";
extern fn tcp_recv_batch_raw(fd: i64, out: u8[>..]&, max_bytes: i64, max_reads: i32) -> i64 = "lw_tcp_recv_batch";
extern fn tcp_send_raw(fd: i64, data: const u8[:]) -> i64 = "lw_tcp_send";
extern fn tcp_send_pair_raw(fd: i64, first: const u8[:], second: const u8[:]) -> i64 = "lw_tcp_send_pair";
extern fn tcp_send_batch_raw(fd: i64, batch: const u8[:]) -> i64 = "lw_tcp_send_batch";

extern fn udp_bind_raw(host: const u8[:], port: i32) -> i64 = "lw_udp_bind";
extern fn udp_recvfrom_raw(fd: i64, peer_out: u8[>..]&, data_out: u8[>..]&) -> i64 = "lw_udp_recvfrom";
extern fn udp_recv_batch_raw(fd: i64, out: u8[>..]&, max_pkts: i32) -> i64 = "lw_udp_recv_batch";
extern fn udp_sendto_raw(fd: i64, host: const u8[:], port: i32, data: const u8[:]) -> i64 = "lw_udp_sendto";
extern fn udp_send_batch_raw(fd: i64, batch: const u8[:]) -> i64 = "lw_udp_send_batch";
extern fn sock_set_buffers_raw(fd: i64, rcv_bytes: i32, snd_bytes: i32) -> bool = "lw_sock_set_buffers";
extern fn sock_set_nodelay_raw(fd: i64, enabled: bool) -> bool = "lw_sock_set_nodelay";
extern fn local_ipv4(out: u8[>..]&) -> bool = "lw_local_ipv4";

extern fn close_raw(fd: i64) = "lw_sock_close";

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

extern fn http_async_start_raw(
    method:     const u8[:],
    url:        const u8[:],
    headers:    const u8[:],
    body:       const u8[:],
    timeout_ms: i32,
) -> i64 = "lw_http_async_start";

extern fn http_async_poll_raw(job_id: i64, resp_out: u8[>..]&) -> i32 = "lw_http_async_poll";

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
    if src.len == 0 || src.len > MAX_DECOMPRESS_BYTES || max_out <= 0 { return false; }
    let lim = if max_out > MAX_DECOMPRESS_BYTES { MAX_DECOMPRESS_BYTES } else { max_out };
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
    if src.len < 6 || src.len > MAX_DECOMPRESS_BYTES || max_out <= 0 { return false; }
    let lim = if max_out > MAX_DECOMPRESS_BYTES { MAX_DECOMPRESS_BYTES } else { max_out };
    return zlib_decompress_raw(src, lim, out);
}

fn zlib_decompress(src: const u8[:], out: u8[>..]&) -> bool {
    return zlib_decompress_limit(src, MAX_DECOMPRESS_BYTES, out);
}

fn cnet_has_nul(s: const u8[:]) -> bool {
    for i in s.len {
        if s[i] == 0 { return true; }
    }
    return false;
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
    if headers.len > MAX_HTTP_HEADERS_BYTES || body.len > MAX_HTTP_BODY_BYTES { return -1; }
    if cnet_has_nul(method) || cnet_has_nul(url) || cnet_has_nul(headers) { return -1; }
    let tmo = if timeout_ms > 0 { timeout_ms } else { 10000 };
    return http_request_raw(method, url, headers, body, tmo, resp_out);
}

fn http_get(url: const u8[:], headers: const u8[:], timeout_ms: i32, resp_out: u8[>..]&) -> i32 {
    return http_request("GET", url, headers, "", timeout_ms, resp_out);
}

fn http_post(url: const u8[:], headers: const u8[:], body: const u8[:], timeout_ms: i32, resp_out: u8[>..]&) -> i32 {
    return http_request("POST", url, headers, body, timeout_ms, resp_out);
}

fn http_async_start(
    method:     const u8[:],
    url:        const u8[:],
    headers:    const u8[:],
    body:       const u8[:],
    timeout_ms: i32,
) -> i64 {
    if method.len == 0 || method.len > 16 || url.len == 0 || url.len > 4096 { return -1; }
    if headers.len > MAX_HTTP_HEADERS_BYTES || body.len > MAX_HTTP_BODY_BYTES { return -1; }
    if cnet_has_nul(method) || cnet_has_nul(url) || cnet_has_nul(headers) { return -1; }
    let tmo = if timeout_ms > 0 { timeout_ms } else { 10000 };
    return http_async_start_raw(method, url, headers, body, tmo);
}

fn http_async_post(url: const u8[:], headers: const u8[:], body: const u8[:], timeout_ms: i32) -> i64 {
    return http_async_start("POST", url, headers, body, timeout_ms);
}

fn http_async_poll(job_id: i64, resp_out: u8[>..]&) -> i32 {
    if job_id <= 0 { return -1; }
    return http_async_poll_raw(job_id, resp_out);
}

fn push_u16_le(out: u8[>..]&, v: i32) {
    out.push((v & 0xFF) as u8);
    out.push(((v >> 8) & 0xFF) as u8);
}

fn push_u32_le(out: u8[>..]&, v: i64) {
    out.push((v & 0xFF) as u8);
    out.push(((v >> 8) & 0xFF) as u8);
    out.push(((v >> 16) & 0xFF) as u8);
    out.push(((v >> 24) & 0xFF) as u8);
}

fn read_u16_le(buf: const u8[:], off: i64) -> i64 {
    let b0: i64 = buf[off];
    let b1: i64 = buf[off + 1];
    return b0 | (b1 << 8);
}

fn read_u32_le(buf: const u8[:], off: i64) -> i64 {
    let b0: i64 = buf[off];
    let b1: i64 = buf[off + 1];
    let b2: i64 = buf[off + 2];
    let b3: i64 = buf[off + 3];
    return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
}

// Safe bounds-checked TCP socket wrappers.
fn tcp_listen(host: const u8[:], port: i32) -> i64 {
    if host.len > MAX_HOST_LEN || cnet_has_nul(host) || port < 0 || port > 65535 { return -1; }
    return tcp_listen_raw(host, port);
}

fn tcp_accept(listen_fd: i64) -> i64 {
    if listen_fd < 0 { return -1; }
    return tcp_accept_raw(listen_fd);
}

fn tcp_peer_ip(fd: i64, out: u8[>..]&) -> bool {
    out.clear();
    if fd < 0 { return false; }
    return tcp_peer_ip_raw(fd, out);
}

fn tcp_connect(host: const u8[:], port: i32) -> i64 {
    if host.len == 0 || host.len > MAX_HOST_LEN || cnet_has_nul(host) || port <= 0 || port > 65535 {
        return -1;
    }
    return tcp_connect_raw(host, port);
}

fn tcp_recv(fd: i64, out: u8[>..]&, max_bytes: i64) -> i64 {
    if fd < 0 || max_bytes <= 0 { return -1; }
    let lim = if max_bytes > MAX_TCP_IO_BYTES { MAX_TCP_IO_BYTES } else { max_bytes };
    return tcp_recv_raw(fd, out, lim);
}

fn tcp_recv_batch(fd: i64, out: u8[>..]&, max_bytes: i64, max_reads: i32) -> i64 {
    if fd < 0 || max_bytes <= 0 { return -1; }
    let lim = if max_bytes > MAX_TCP_IO_BYTES { MAX_TCP_IO_BYTES } else { max_bytes };
    var reads = max_reads;
    if reads <= 0 { reads = 1; }
    if reads > MAX_TCP_BATCH_READS { reads = MAX_TCP_BATCH_READS; }
    return tcp_recv_batch_raw(fd, out, lim, reads);
}

fn tcp_send(fd: i64, data: const u8[:]) -> i64 {
    if fd < 0 || data.len > MAX_TCP_IO_BYTES { return -1; }
    if data.len == 0 { return 0; }
    return tcp_send_raw(fd, data);
}

fn tcp_send_pair(fd: i64, first: const u8[:], second: const u8[:]) -> i64 {
    if fd < 0 { return -1; }
    if first.len > MAX_TCP_IO_BYTES || second.len > MAX_TCP_IO_BYTES - first.len { return -1; }
    if first.len == 0 && second.len == 0 { return 0; }
    return tcp_send_pair_raw(fd, first, second);
}

// Appends a length-prefixed frame ([u32_le len][payload]) into a TCP send batch buffer.
fn tcp_batch_push(batch: u8[>..]&, payload: const u8[:]) -> bool {
    if payload.len == 0 || batch.len > MAX_BATCH_BYTES - 4 { return false; }
    if payload.len > MAX_BATCH_BYTES - 4 - batch.len { return false; }
    push_u32_le(batch, payload.len);
    batch.append(payload);
    return true;
}

fn tcp_send_batch(fd: i64, batch: const u8[:]) -> i64 {
    if fd < 0 || batch.len > MAX_BATCH_BYTES { return -1; }
    if batch.len == 0 { return 0; }
    return tcp_send_batch_raw(fd, batch);
}

// Safe bounds-checked UDP socket wrappers.
fn udp_bind(host: const u8[:], port: i32) -> i64 {
    if host.len > MAX_HOST_LEN || cnet_has_nul(host) || port < 0 || port > 65535 { return -1; }
    return udp_bind_raw(host, port);
}

fn udp_recvfrom(fd: i64, peer_out: u8[>..]&, data_out: u8[>..]&) -> i64 {
    if fd < 0 { return -1; }
    return udp_recvfrom_raw(fd, peer_out, data_out);
}

fn udp_recv_batch(fd: i64, out: u8[>..]&, max_pkts: i32) -> i64 {
    if fd < 0 { return -1; }
    if max_pkts <= 0 { return 0; }
    let lim = if max_pkts > MAX_UDP_BATCH_PKTS { MAX_UDP_BATCH_PKTS } else { max_pkts };
    return udp_recv_batch_raw(fd, out, lim);
}

// Decodes the next framed datagram from udp_recv_batch() output with strict bounds checks.
fn udp_recv_batch_next(batch: const u8[:], cursor: i64) -> UdpBatchItem {
    if cursor < 0 || cursor >= batch.len || batch.len - cursor < 6 {
        return UdpBatchItem { .. };
    }
    let plen = read_u16_le(batch, cursor);
    let dlen = read_u32_le(batch, cursor + 2);
    let peer_start = cursor + 6;
    if plen > batch.len - peer_start { return UdpBatchItem { .. }; }
    let data_start = peer_start + plen;
    if dlen > batch.len - data_start { return UdpBatchItem { .. }; }
    let data_end = data_start + dlen;
    return UdpBatchItem {
        peer_start:  peer_start,
        peer_end:    data_start,
        data_start:  data_start,
        data_end:    data_end,
        next_cursor: data_end,
        ok:          true,
    };
}

fn udp_sendto(fd: i64, host: const u8[:], port: i32, data: const u8[:]) -> i64 {
    if fd < 0 || host.len == 0 || host.len > MAX_HOST_LEN || cnet_has_nul(host) { return -1; }
    if port <= 0 || port > 65535 { return -1; }
    if data.len == 0 || data.len > MAX_UDP_DATAGRAM_BYTES { return -1; }
    return udp_sendto_raw(fd, host, port, data);
}

// Appends a framed datagram ([u16_le host_len][u16_le port_le][u32_le data_len][host][data]) into a UDP send batch.
fn udp_send_batch_push(batch: u8[>..]&, host: const u8[:], port: i32, data: const u8[:]) -> bool {
    if host.len == 0 || host.len > MAX_HOST_LEN || cnet_has_nul(host) { return false; }
    if port <= 0 || port > 65535 { return false; }
    if data.len == 0 || data.len > MAX_UDP_DATAGRAM_BYTES { return false; }
    if batch.len > MAX_BATCH_BYTES - 8 { return false; }
    if host.len + data.len > MAX_BATCH_BYTES - 8 - batch.len { return false; }
    push_u16_le(batch, host.len as i32);
    push_u16_le(batch, port);
    push_u32_le(batch, data.len);
    batch.append(host);
    batch.append(data);
    return true;
}

fn udp_send_batch(fd: i64, batch: const u8[:]) -> i64 {
    if fd < 0 || batch.len > MAX_BATCH_BYTES { return -1; }
    if batch.len == 0 { return 0; }
    return udp_send_batch_raw(fd, batch);
}

fn sock_set_buffers(fd: i64, rcv_bytes: i32, snd_bytes: i32) -> bool {
    if fd < 0 { return false; }
    if rcv_bytes < MIN_SOCK_BUF_BYTES || rcv_bytes > MAX_SOCK_BUF_BYTES { return false; }
    if snd_bytes < MIN_SOCK_BUF_BYTES || snd_bytes > MAX_SOCK_BUF_BYTES { return false; }
    return sock_set_buffers_raw(fd, rcv_bytes, snd_bytes);
}

fn sock_set_nodelay(fd: i64, enabled: bool) -> bool {
    if fd < 0 { return false; }
    return sock_set_nodelay_raw(fd, enabled);
}

fn close(fd: i64) {
    if fd >= 0 { close_raw(fd); }
}
