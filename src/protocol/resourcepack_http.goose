// Bounded HTTP downloads for Java and Bedrock packs registered from local archives.
namespace resourcepack;

import std;
import core.net;
import protocol.resourcepack;

const PACK_HTTP_CONNECTIONS:       i64  = 16;
const PACK_HTTP_REQUEST_CAP:       i64  = 4096;
const PACK_HTTP_HEADER_CAP:        i64  = 256;
const PACK_HTTP_SEND_CAP:          i64  = 262144;
const PACK_HTTP_SEND_BURST:        i64  = 4;
const PACK_HTTP_TIMEOUT_NS:        i64  = 5000000000;
const PACK_HTTP_HEADER_TIMEOUT_NS: i64  = 10000000000;
const PACK_HTTP_MAX_LIFETIME_NS:   i64  = 180000000000;
const PACK_HTTP_MAX_READS:         i32  = 64;
const PACK_HTTP_UUID_LEN:          i64  = 36;
const PACK_HTTP_EXT_LEN:           i64  = 4;
const PACK_HTTP_MCPACK_EXT_LEN:    i64  = 7;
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
    for b in response {
        if client.header.len < PACK_HTTP_HEADER_CAP {
            client.header.push(b);
        }
    }
}

fn has_http_dotdot(path: const u8[:]) -> bool {
    if path.len < 2 { return false; }
    for i in path.len - 1 {
        if path[i] == '.' && path[i + 1] == '.' { return true; }
    }
    return false;
}

fn eq_http_ascii_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        var ca = a[i];
        var cb = b[i];
        if ca >= 'A' && ca <= 'Z' { ca = ca - 'A' + 'a'; }
        if cb >= 'A' && cb <= 'Z' { cb = cb - 'A' + 'a'; }
        if ca != cb { return false; }
    }
    return true;
}

fn find_http_pack_index(uuid: const u8[:]) -> i64 {
    let exact = find_by_uuid(g_packs, uuid);
    if exact >= 0 { return exact; }
    for i in g_packs.packs.len {
        if eq_http_ascii_ci(g_packs.packs[i].uuid, uuid) { return i; }
    }
    return -1;
}

fn is_valid_http_pack_path(path: const u8[:]) -> bool {
    let prefix = PACK_HTTP_PATH_PREFIX.len;
    let uuid_end = prefix + PACK_HTTP_UUID_LEN;
    let is_zip = path.len == uuid_end + PACK_HTTP_EXT_LEN && path[uuid_end..] == ".zip";
    let is_mcpack = path.len == uuid_end + PACK_HTTP_MCPACK_EXT_LEN && path[uuid_end..] == ".mcpack";
    if (!is_zip && !is_mcpack) || path[..prefix] != PACK_HTTP_PATH_PREFIX || has_http_dotdot(path) {
        return false;
    }
    return is_canonical_uuid_str(path[prefix..uuid_end]);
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
    if !is_valid_http_pack_path(path) {
        close_http_pack_response(client, 0, "404 Not Found");
        return;
    }
    let prefix = PACK_HTTP_PATH_PREFIX.len;
    let index = find_http_pack_index(path[prefix..prefix + PACK_HTTP_UUID_LEN]);
    if index < 0 {
        close_http_pack_response(client, 0, "404 Not Found");
        return;
    }
    let pack = g_packs.packs[index];
    if pack.data_len <= 0 || pack.data_offset < 0 || pack.data_offset > g_packs.blob.len - pack.data_len {
        close_http_pack_response(client, 0, "404 Not Found");
        return;
    }
    if !head { client.pack_index = index; }
    close_http_pack_response(client, pack.data_len, "200 OK");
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
        if written == 0 { return; }
        client.header_sent += written;
        client.last_io = now;
        if client.header_sent < client.header.len { return; }
    }
    if client.pack_index >= 0 {
        if client.pack_index >= g_packs.packs.len {
            close_pack_http_client(client);
            return;
        }
        let pack = g_packs.packs[client.pack_index];
        if pack.data_offset < 0 || pack.data_len <= 0 || pack.data_offset > g_packs.blob.len - pack.data_len {
            close_pack_http_client(client);
            return;
        }
        let blob_end = pack.data_offset + pack.data_len;
        for _ in PACK_HTTP_SEND_BURST {
            if client.pack_sent >= pack.data_len { break; }
            let first = pack.data_offset + client.pack_sent;
            let end = min(first + PACK_HTTP_SEND_CAP, blob_end);
            let want = end - first;
            let written = net::tcp_send(client.fd, g_packs.blob[first..end]);
            if written < 0 { close_pack_http_client(client); return; }
            if written == 0 { return; }
            client.pack_sent += written;
            client.last_io = now;
            if written < want { return; }
        }
        if client.pack_sent < pack.data_len { return; }
    }
    close_pack_http_client(client);
}

// Each connection writes at most PACK_HTTP_SEND_BURST bounded non-blocking slices per tick,
// yielding immediately on EAGAIN or partial write; pack bytes stay in the registry.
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
