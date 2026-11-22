// Cross-platform non-blocking TCP/UDP socket, signal, CRC-32, and SHA-256 FFI.
namespace net;

import std;

extern fn init() -> i64 = "lw_net_init";
extern fn stop_requested() -> bool = "lw_stop_requested";
extern fn request_stop() = "lw_request_stop";

extern fn tcp_listen(host: const u8[:], port: i32) -> i64 = "lw_tcp_listen";
extern fn tcp_accept(listen_fd: i64) -> i64 = "lw_tcp_accept";
extern fn tcp_connect(host: const u8[:], port: i32) -> i64 = "lw_tcp_connect";
extern fn tcp_recv(fd: i64, out: u8[>..]&, max_bytes: i64) -> i64 = "lw_tcp_recv";
extern fn tcp_send(fd: i64, data: const u8[:]) -> i64 = "lw_tcp_send";

extern fn udp_bind(host: const u8[:], port: i32) -> i64 = "lw_udp_bind";
extern fn udp_recvfrom(fd: i64, peer_out: u8[>..]&, data_out: u8[>..]&) -> i64 = "lw_udp_recvfrom";
extern fn udp_sendto(fd: i64, host: const u8[:], port: i32, data: const u8[:]) -> i64 = "lw_udp_sendto";

extern fn close(fd: i64) = "lw_sock_close";

extern fn crc32(data: const u8[:]) -> u32 = "lw_crc32";
extern fn adler32(data: const u8[:]) -> u32 = "lw_adler32";
extern fn zlib_wrap(data: const u8[:], out: u8[>..]&) = "lw_zlib_wrap";
extern fn png_encode_rgba(rgba: const u8[:], width: i32, height: i32, out: u8[>..]&) -> bool = "lw_png_encode_rgba";
extern fn sha256_hex(data: const u8[:], out: u8[>..]&) = "lw_sha256_hex";
extern fn stdin_readline(out: u8[>..]&) -> bool = "lw_stdin_readline";

extern fn tui_init() -> bool = "lw_tui_init";
extern fn tui_shutdown() = "lw_tui_shutdown";
extern fn tui_size() -> i64 = "lw_tui_size";
extern fn tui_poll_key() -> i32 = "lw_tui_poll_key";
extern fn tui_write(data: const u8[:]) = "lw_tui_write";
