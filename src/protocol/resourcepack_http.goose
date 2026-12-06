// Bounded HTTP downloads for Java packs registered from local archives.
namespace resourcepack;

import std;
import core.net;
import protocol.resourcepack;

const PACK_HTTP_CONNECTIONS:       i64  = 16;
const PACK_HTTP_REQUEST_CAP:       i64  = 4096;
const PACK_HTTP_HEADER_CAP:        i64  = 256;
const PACK_HTTP_SEND_CAP:          i64  = 32768;
const PACK_HTTP_TIMEOUT_NS:        i64  = 5000000000;
const PACK_HTTP_HEADER_TIMEOUT_NS: i64  = 10000000000;
const PACK_HTTP_MAX_LIFETIME_NS:   i64  = 60000000000;
const PACK_HTTP_MAX_READS:         i32  = 64;
const PACK_HTTP_UUID_LEN:          i64  = 36;
const PACK_HTTP_EXT_LEN:           i64  = 4;
const PACK_HTTP_ACCEPT_BURST:      i64  = 4;
const PACK_HTTP_PATH_PREFIX:       u8[] = "/resourcepacks/";

struct PackHttpClient {
    fd:          i64                         = -1,
    opened_at:   i64                         = 0,
    last_io:     i64                         = 0,
    read_chunks: i32                         = 0,
    request:     u8[..PACK_HTTP_REQUEST_CAP] = "",
    header:      u8[..PACK_HTTP_HEADER_CAP]  = "",
    header_sent: i64                         = 0,
    pack_index:  i64                         = -1,
    pack_sent:   i64                         = 0,
}

var g_pack_http_fd:      i64 = -1;
var g_pack_http_clients: PackHttpClient[PACK_HTTP_CONNECTIONS];

fn start_pack_http(bind: const u8[:], port: i32) -> bool {
    if g_pack_http_fd >= 0 { stop_pack_http(); }
    g_pack_http_fd = net::tcp_listen(bind, port);
    return g_pack_http_fd >= 0;
}

fn pack_http_running() -> bool { return g_pack_http_fd >= 0; }

fn close_pack_http_client(client: PackHttpClient&) {
    if client.fd >= 0 { net::close(client.fd); }
    client.fd = -1;
}

fn stop_pack_http() {
    if g_pack_http_fd >= 0 { net::close(g_pack_http_fd); }
    g_pack_http_fd = -1;
    for &client in g_pack_http_clients { close_pack_http_client(client); }
}

fn close_http_pack_response(client: PackHttpClient&, body_len: i64, status: const u8[:]) {
    var response: u8[>..] = [];
    format(response, "HTTP/1.1 ", status, "\r\nConnection: close\r\nContent-Length: ", body_len, "\r\n");
    if body_len > 0 {
        response.append("Content-Type: application/zip\r\n");
    }
    response.append("\r\n");
    for b in response { client.header.push(b); }
}

fn queue_http_pack_response(client: PackHttpClient&, request: const u8[:]) {
    let method_end = find_http_char(request, ' ', 0);
    if method_end < 0 { close_http_pack_response(client, 0, "400 Bad Request"); return; }
    let head = request[..method_end] == "HEAD";
    if !head && request[..method_end] != "GET" {
        close_http_pack_response(client, 0, "405 Method Not Allowed");
        return;
    }
    let path_end = find_http_char(request, ' ', method_end + 1);
    if path_end < 0 { close_http_pack_response(client, 0, "400 Bad Request"); return; }
    let path = request[method_end + 1..path_end];
    let prefix = PACK_HTTP_PATH_PREFIX.len;
    if path.len != prefix + PACK_HTTP_UUID_LEN + PACK_HTTP_EXT_LEN
        || path[..prefix] != PACK_HTTP_PATH_PREFIX
        || path[prefix + PACK_HTTP_UUID_LEN..] != ".zip"
    {
        close_http_pack_response(client, 0, "404 Not Found");
        return;
    }
    let index = find_by_uuid(g_packs, path[prefix..prefix + PACK_HTTP_UUID_LEN]);
    if index < 0 || !g_packs.packs[index].java_only || g_packs.packs[index].data_len == 0 {
        close_http_pack_response(client, 0, "404 Not Found");
        return;
    }
    if !head { client.pack_index = index; }
    close_http_pack_response(client, g_packs.packs[index].data_len, "200 OK");
}

fn find_http_char(text: const u8[:], byte: u8, start: i64) -> i64 {
    for i in start..text.len {
        if text[i] == byte { return i; }
    }
    return -1;
}

fn find_http_header_end(text: const u8[:]) -> i64 {
    if text.len < 4 { return -1; }
    for i in text.len - 3 {
        if text[i] == '\r' && text[i + 1] == '\n' && text[i + 2] == '\r' && text[i + 3] == '\n' {
            return i;
        }
    }
    return -1;
}

fn accept_pack_http(now: i64) {
    for _ in PACK_HTTP_ACCEPT_BURST {
        let fd = net::tcp_accept(g_pack_http_fd);
        if fd < 0 { return; }
        var assigned = false;
        for &client in g_pack_http_clients {
            if client.fd >= 0 { continue; }
            client = PackHttpClient { fd: fd, opened_at: now, last_io: now };
            assigned = true;
            break;
        }
        if !assigned { net::close(fd); }
    }
}

fn read_pack_http(client: PackHttpClient&, now: i64) {
    var bytes: u8[>..] = [];
    let n = net::tcp_recv(client.fd, bytes, PACK_HTTP_REQUEST_CAP - client.request.len);
    if n < 0 { close_pack_http_client(client); return; }
    if n == 0 { return; }
    client.last_io = now;
    client.read_chunks++;
    for b in bytes {
        if client.request.len >= PACK_HTTP_REQUEST_CAP { break; }
        client.request.push(b);
    }
    let hdr_end = find_http_header_end(client.request);
    if hdr_end >= 0 {
        let line_end = find_http_char(client.request, '\n', 0);
        if line_end >= 1 && client.request[line_end - 1] == '\r' {
            // Use a separate request slice so the response writer can borrow the client.
            bytes.clear();
            bytes.append(client.request[..line_end - 1]);
            queue_http_pack_response(client, bytes);
        } else {
            close_http_pack_response(client, 0, "400 Bad Request");
        }
    } else if client.request.len >= PACK_HTTP_REQUEST_CAP {
        close_http_pack_response(client, 0, "400 Bad Request");
    } else if client.read_chunks >= PACK_HTTP_MAX_READS {
        close_pack_http_client(client);
    }
}

fn write_pack_http(client: PackHttpClient&, now: i64) {
    if client.header_sent < client.header.len {
        let written = net::tcp_send(client.fd, client.header[client.header_sent..]);
        if written < 0 { close_pack_http_client(client); return; }
        client.header_sent += written;
        if written > 0 { client.last_io = now; }
        if client.header_sent < client.header.len { return; }
    }
    if client.pack_index >= 0 {
        let pack = g_packs.packs[client.pack_index];
        let first = pack.data_offset + client.pack_sent;
        let end = min(first + PACK_HTTP_SEND_CAP, pack.data_offset + pack.data_len);
        let written = net::tcp_send(client.fd, g_packs.blob[first..end]);
        if written < 0 { close_pack_http_client(client); return; }
        client.pack_sent += written;
        if written > 0 { client.last_io = now; }
        if client.pack_sent < pack.data_len { return; }
    }
    close_pack_http_client(client);
}

// Each connection sends at most one bounded chunk per tick; pack bytes stay in the registry.
fn poll_pack_http() {
    if g_pack_http_fd < 0 { return; }
    let now = clock_ns();
    accept_pack_http(now);
    for &client in g_pack_http_clients {
        if client.fd < 0 { continue; }
        if now - client.last_io > PACK_HTTP_TIMEOUT_NS
            || now - client.opened_at > PACK_HTTP_MAX_LIFETIME_NS
            || (client.header.len == 0 && now - client.opened_at > PACK_HTTP_HEADER_TIMEOUT_NS)
        {
            close_pack_http_client(client);
            continue;
        }
        if client.header.len == 0 { read_pack_http(client, now); }
        if client.fd >= 0 && client.header.len > 0 { write_pack_http(client, now); }
    }
}
