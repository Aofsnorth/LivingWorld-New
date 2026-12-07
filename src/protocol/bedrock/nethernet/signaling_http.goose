// Pure-Goose Bedrock 26.66 (Protocol 2225) NetherNet HTTP/1.1 Signaling Transport & Request Routing.
namespace bedrock_proto;

import std;
import os;
import core.net;
import core.logging;
import entity.player;
import protocol.bedrock.types;
import protocol.bedrock.nethernet.types;
import protocol.bedrock.nethernet.signaling;

const NNSH_MAX_BODY_BYTES:       i64 = 14000;
const NNSH_MAX_HEADERS:          i64 = 64;
const NNSH_MAX_CHUNK_LINE_BYTES: i64 = 256;
const NNSH_HTTP_MAX_LIFETIME_NS: i64 = 15000000000;

fn nn_find_crlfcrlf(buf: const u8[:]) -> i64 {
    if buf.len < 4 { return -1; }
    let lim = buf.len - 3;
    for i in lim {
        if buf[i] == '\r' && buf[i + 1] == '\n' && buf[i + 2] == '\r' && buf[i + 3] == '\n' {
            return i;
        }
    }
    return -1;
}

fn nn_header_starts_with_ci(line: const u8[:], prefix: const u8[:]) -> bool {
    if line.len < prefix.len { return false; }
    for k in prefix.len {
        var c = line[k];
        if c >= 'A' && c <= 'Z' { c += 32; }
        if c != prefix[k] { return false; }
    }
    return true;
}

fn nnsh_is_tchar(c: u8) -> bool {
    return (c >= '0' && c <= '9')
        || (c >= 'a' && c <= 'z')
        || (c >= 'A' && c <= 'Z')
        || c == '!' || c == '#' || c == '$' || c == '%' || c == '&'
        || c == '\'' || c == '*' || c == '+' || c == '-' || c == '.'
        || c == '^' || c == '_' || c == '`' || c == '|' || c == '~';
}

fn nnsh_header_section_start(hdr: const u8[:]) -> i64 {
    var i: i64 = 0;
    while i < hdr.len && hdr[i] != '\r' && hdr[i] != '\n' { i++; }
    if i + 1 < hdr.len && hdr[i] == '\r' && hdr[i + 1] == '\n' {
        return i + 2;
    }
    if i < hdr.len { return i + 1; }
    return hdr.len;
}

// Strict RFC 9112 header block validation: rejects bare CR/LF, NUL/CTL bytes,
// obs-fold, whitespace before ':', and excessive header counts.
fn nnsh_validate_headers(hdr: const u8[:]) -> bool {
    var req_end: i64 = 0;
    while req_end < hdr.len && hdr[req_end] != '\r' && hdr[req_end] != '\n' {
        let c = hdr[req_end];
        if c < 0x20 || c == 0x7F { return false; }
        req_end++;
    }
    if req_end == 0 { return false; }
    var pos: i64 = hdr.len;
    if req_end < hdr.len {
        if hdr[req_end] != '\r' || req_end + 1 >= hdr.len || hdr[req_end + 1] != '\n' {
            return false;
        }
        pos = req_end + 2;
    }
    var hdr_count: i64 = 0;
    while pos < hdr.len {
        hdr_count++;
        if hdr_count > NNSH_MAX_HEADERS { return false; }
        var eol = pos;
        while eol < hdr.len && hdr[eol] != '\r' && hdr[eol] != '\n' { eol++; }
        if eol < hdr.len {
            if hdr[eol] != '\r' || eol + 1 >= hdr.len || hdr[eol + 1] != '\n' {
                return false;
            }
        }
        let line = hdr[pos..eol];
        if line.len == 0 || line[0] == ' ' || line[0] == '\t' { return false; }
        var colon: i64 = -1;
        for k in line.len {
            let c = line[k];
            if c == ':' {
                colon = k;
                break;
            }
            if !nnsh_is_tchar(c) { return false; }
        }
        if colon <= 0 { return false; }
        for k in (colon + 1)..line.len {
            let c = line[k];
            if (c < 0x20 && c != '\t') || c == 0x7F { return false; }
        }
        pos = if eol < hdr.len { eol + 2 } else { hdr.len };
    }
    return true;
}

fn nnsh_count_header_ci(hdr: const u8[:], prefix: const u8[:]) -> i64 {
    var count: i64 = 0;
    var pos = nnsh_header_section_start(hdr);
    while pos < hdr.len {
        var eol = pos;
        while eol < hdr.len && hdr[eol] != '\r' && hdr[eol] != '\n' { eol++; }
        if nn_header_starts_with_ci(hdr[pos..eol], prefix) {
            count++;
        }
        if eol < hdr.len && hdr[eol] == '\r' && eol + 1 < hdr.len && hdr[eol + 1] == '\n' {
            pos = eol + 2;
        } else {
            pos = eol + 1;
        }
    }
    return count;
}

// Returns 0 if no Transfer-Encoding header, 1 if single exact "chunked", -1 if invalid/unsupported/duplicate.
fn nnsh_check_transfer_encoding(hdr: const u8[:]) -> i32 {
    var count: i64 = 0;
    var is_chunked = false;
    var pos = nnsh_header_section_start(hdr);
    while pos < hdr.len {
        var eol = pos;
        while eol < hdr.len && hdr[eol] != '\r' && hdr[eol] != '\n' { eol++; }
        let line = hdr[pos..eol];
        if nn_header_starts_with_ci(line, "transfer-encoding:") {
            count++;
            if count > 1 { return -1; }
            var s: i64 = 18;
            var e = line.len;
            while s < e && (line[s] == ' ' || line[s] == '\t') { s++; }
            while e > s && (line[e - 1] == ' ' || line[e - 1] == '\t') { e--; }
            if e <= s || !nn_eq_ci(line[s..e], "chunked") { return -1; }
            is_chunked = true;
        }
        if eol < hdr.len && hdr[eol] == '\r' && eol + 1 < hdr.len && hdr[eol + 1] == '\n' {
            pos = eol + 2;
        } else {
            pos = eol + 1;
        }
    }
    if count == 0 { return 0; }
    return if is_chunked { 1 } else { -1 };
}

fn nnsh_is_safe_network_id(s: const u8[:]) -> bool {
    if s.len == 0 || s.len > 64 { return false; }
    for i in s.len {
        let c = s[i];
        let ok = (c >= '0' && c <= '9')
            || (c >= 'a' && c <= 'z')
            || (c >= 'A' && c <= 'Z')
            || c == '-'
            || c == '_';
        if !ok { return false; }
    }
    return true;
}

fn nnsh_is_valid_sdp_offer(body: const u8[:]) -> bool {
    if body.len == 0 { return false; }
    var has_v0 = false;
    var pos: i64 = 0;
    while pos < body.len {
        var eol = pos;
        while eol < body.len && body[eol] != '\r' && body[eol] != '\n' {
            if body[eol] == 0 { return false; }
            eol++;
        }
        if eol - pos == 3 && body[pos] == 'v' && body[pos + 1] == '=' && body[pos + 2] == '0' {
            has_v0 = true;
        }
        if eol < body.len && body[eol] == '\r' && eol + 1 < body.len && body[eol + 1] == '\n' {
            pos = eol + 2;
        } else {
            pos = eol + 1;
        }
    }
    return has_v0;
}

// Read-only pre-check before expensive P-384 signing: returns 0 (ok), 409 (active peer conflict), or 503 (server full).
fn nnsh_precheck_peer_slot(net_id: const u8[:]) -> i32 {
    let nid = nn_prefix_64(net_id);
    var has_free_or_evictable = false;
    for i in NN_MAX_PEERS {
        if g_nn.peers[i].active && g_nn.peers[i].network_id == nid {
            if g_nn.peers[i].dtls_state >= 2 || g_nn.peers[i].sctp_ready || g_nn.peers[i].peer_idx >= 0 {
                return 409;
            }
            return 0;
        }
        if !g_nn.peers[i].active || g_nn.peers[i].peer_idx < 0 {
            has_free_or_evictable = true;
        }
    }
    return if has_free_or_evictable { 0 } else { 503 };
}

fn nn_parse_content_length(hdr: const u8[:]) -> i64 {
    var pos = nnsh_header_section_start(hdr);
    var found:           bool = false;
    var first:           i64  = 0;
    var first_too_large: bool = false;
    while pos < hdr.len {
        var eol = pos;
        while eol < hdr.len && hdr[eol] != '\r' && hdr[eol] != '\n' { eol++; }
        let line = hdr[pos..eol];
        if nn_header_starts_with_ci(line, "content-length:") {
            var j: i64 = 15;
            while j < line.len && (line[j] == ' ' || line[j] == '\t') { j++; }
            var val:       i64  = 0;
            var digits:    i64  = 0;
            var too_large: bool = false;
            while j < line.len && line[j] >= '0' && line[j] <= '9' {
                if !too_large {
                    val = val * 10 + (line[j] - '0');
                    if val > NN_HTTP_RX_CAP { too_large = true; }
                }
                digits++;
                j++;
            }
            while j < line.len && (line[j] == ' ' || line[j] == '\t') { j++; }
            if digits == 0 || j != line.len { return -1; }
            if found && (too_large || first_too_large || val != first) { return -1; }
            found = true;
            first = val;
            first_too_large = too_large;
        }
        if eol < hdr.len && hdr[eol] == '\r' && eol + 1 < hdr.len && hdr[eol + 1] == '\n' {
            pos = eol + 2;
        } else {
            pos = eol + 1;
        }
    }
    if !found { return 0; }
    return if first_too_large { NN_HTTP_RX_CAP + 1 } else { first };
}

fn nn_has_header_ci(hdr: const u8[:], prefix: const u8[:]) -> bool {
    var pos = nnsh_header_section_start(hdr);
    while pos < hdr.len {
        var eol = pos;
        while eol < hdr.len && hdr[eol] != '\r' && hdr[eol] != '\n' { eol++; }
        if nn_header_starts_with_ci(hdr[pos..eol], prefix) {
            return true;
        }
        if eol < hdr.len && hdr[eol] == '\r' && eol + 1 < hdr.len && hdr[eol + 1] == '\n' {
            pos = eol + 2;
        } else {
            pos = eol + 1;
        }
    }
    return false;
}

fn nn_has_header_token_ci(hdr: const u8[:], prefix: const u8[:], token: const u8[:]) -> bool {
    var pos = nnsh_header_section_start(hdr);
    while pos < hdr.len {
        var eol = pos;
        while eol < hdr.len && hdr[eol] != '\r' && hdr[eol] != '\n' { eol++; }
        let line = hdr[pos..eol];
        if nn_header_starts_with_ci(line, prefix) {
            let val = line[prefix.len..];
            var tp: i64 = 0;
            while tp < val.len {
                var te = tp;
                while te < val.len && val[te] != ',' { te++; }
                var s = tp;
                var e = te;
                while s < e && (val[s] == ' ' || val[s] == '\t') { s++; }
                while e > s && (val[e - 1] == ' ' || val[e - 1] == '\t') { e--; }
                if e > s && nn_eq_ci(val[s..e], token) {
                    return true;
                }
                tp = te + 1;
            }
        }
        if eol < hdr.len && hdr[eol] == '\r' && eol + 1 < hdr.len && hdr[eol + 1] == '\n' {
            pos = eol + 2;
        } else {
            pos = eol + 1;
        }
    }
    return false;
}

fn nn_is_safe_ice_token(s: const u8[:], max_len: i64) -> bool {
    if s.len == 0 || s.len > max_len { return false; }
    for i in s.len {
        let c = s[i];
        let ok = (c >= '0' && c <= '9')
            || (c >= 'a' && c <= 'z')
            || (c >= 'A' && c <= 'Z')
            || c == '+'
            || c == '/'
            || c == '-'
            || c == '_';
        if !ok { return false; }
    }
    return true;
}

fn nn_append_log_safe(out: u8[>..]&, s: const u8[:], max_len: i64) {
    let lim = if s.len < max_len { s.len } else { max_len };
    for i in lim {
        let c = s[i];
        if c >= 0x20 && c < 0x7F {
            out.push(c);
        } else {
            out.push('?');
        }
    }
}

// Decodes RFC 9112 Transfer-Encoding: chunked body. Returns (complete, ok).
fn nn_decode_chunked_body(raw: const u8[:], out: u8[>..]&) -> bool, bool {
    out.clear();
    var pos: i64 = 0;
    while true {
        var crlf: i64 = -1;
        var i = pos;
        while i < raw.len {
            if raw[i] == 0 { return false, false; }
            if raw[i] == '\r' {
                if i + 1 >= raw.len { return false, true; }
                if raw[i + 1] != '\n' { return false, false; }
                crlf = i;
                break;
            }
            if raw[i] == '\n' { return false, false; }
            if i - pos >= NNSH_MAX_CHUNK_LINE_BYTES { return false, false; }
            i++;
        }
        if crlf < 0 { return false, true; }
        var sz: i64 = 0;
        var digits = 0;
        var p = pos;
        while p < crlf && raw[p] != ';' && raw[p] != ' ' && raw[p] != '\t' {
            let c = raw[p];
            var nib: i64 = -1;
            if c >= '0' && c <= '9' { nib = c - '0'; }
            else if c >= 'a' && c <= 'f' { nib = 10 + (c - 'a'); }
            else if c >= 'A' && c <= 'F' { nib = 10 + (c - 'A'); }
            if nib < 0 { return false, false; }
            sz = (sz << 4) | nib;
            if sz > NNSH_MAX_BODY_BYTES { return false, false; }
            digits++;
            p++;
        }
        if digits == 0 { return false, false; }
        while p < crlf && (raw[p] == ' ' || raw[p] == '\t') { p++; }
        if p < crlf && raw[p] != ';' { return false, false; }
        pos = crlf + 2;
        if sz == 0 {
            if pos >= raw.len { return false, true; }
            if raw[pos] != '\r' { return false, false; }
            if pos + 1 >= raw.len { return false, true; }
            if raw[pos + 1] != '\n' { return false, false; }
            if pos + 2 != raw.len { return false, false; }
            return true, true;
        }
        if out.len + sz > NNSH_MAX_BODY_BYTES { return false, false; }
        if pos + sz + 2 > raw.len { return false, true; }
        out.append(raw[pos..pos + sz]);
        if raw[pos + sz] != '\r' || raw[pos + sz + 1] != '\n' { return false, false; }
        pos += sz + 2;
    }
    return false, false;
}

// Extracts the HTTP Host header value with any trailing :port stripped.
fn nn_parse_http_host(hdr: const u8[:], out: u8[>..]&) {
    var pos = nnsh_header_section_start(hdr);
    while pos < hdr.len {
        var eol = pos;
        while eol < hdr.len && hdr[eol] != '\r' && hdr[eol] != '\n' { eol++; }
        let line = hdr[pos..eol];
        if nn_header_starts_with_ci(line, "host:") {
            var s: i64 = 5;
            while s < line.len && (line[s] == ' ' || line[s] == '\t') { s++; }
            var e = line.len;
            while e > s && (line[e - 1] == ' ' || line[e - 1] == '\t') { e--; }
            let raw_host = line[s..e];
            if raw_host.len == 0 { return; }
            if raw_host[0] == '[' {
                var close_b: i64 = -1;
                for i in 1..raw_host.len {
                    if raw_host[i] == ']' {
                        close_b = i;
                        break;
                    }
                }
                if close_b > 1 {
                    out.append(raw_host[1..close_b]);
                }
                return;
            }
            var colon: i64 = -1;
            for i in raw_host.len {
                if raw_host[i] == ':' { colon = i; }
            }
            if colon > 0 {
                out.append(raw_host[..colon]);
            } else {
                out.append(raw_host);
            }
            return;
        }
        if eol < hdr.len && hdr[eol] == '\r' && eol + 1 < hdr.len && hdr[eol + 1] == '\n' {
            pos = eol + 2;
        } else {
            pos = eol + 1;
        }
    }
}

fn nn_queue_http_response(
    conn:         NetherNetHttpConn&,
    status_line:  const u8[:],
    content_type: const u8[:],
    body:         const u8[:],
) {
    var resp: u8[>..] = [];
    format(
        resp,
        "HTTP/1.1 ", status_line, "\r\n",
        "Content-Type: ", content_type, "\r\n",
        "Content-Length: ", body.len, "\r\n",
        "Connection: close\r\n",
        "\r\n",
    );
    resp.append(body);
    conn.tx_buf.clear();
    conn.tx_off = 0;
    if resp.len > 8192 {
        logging::warn("bedrock", "NetherNet HTTP response exceeded 8192-byte tx buffer");
        let err_resp = "HTTP/1.1 500 Internal Server Error\r\nContent-Type: text/plain\r\nContent-Length: 18\r\nConnection: close\r\n\r\nresponse too large";
        for i in err_resp.len { conn.tx_buf.push(err_resp[i]); }
    } else {
        for i in resp.len { conn.tx_buf.push(resp[i]); }
    }
    conn.closing = true;
}

fn nn_handle_http_request(s: Server&, conn: NetherNetHttpConn&, online: i32) {
    let hdr_end = nn_find_crlfcrlf(conn.rx_buf);
    if hdr_end < 0 { return; }
    let hdr = conn.rx_buf[..hdr_end];
    let body_off = hdr_end + 4;
    if !nnsh_validate_headers(hdr) {
        nn_queue_http_response(conn, "400 Bad Request", "text/plain", "malformed headers");
        return;
    }

    // Parse & validate request line: METHOD SP PATH SP HTTP/1.[01]
    var sp1:          i64  = -1;
    var sp2:          i64  = -1;
    var has_extra_sp: bool = false;
    var line_end:     i64  = 0;
    while line_end < hdr.len && hdr[line_end] != '\r' && hdr[line_end] != '\n' {
        if hdr[line_end] == ' ' {
            if sp1 < 0 { sp1 = line_end; }
            else if sp2 < 0 { sp2 = line_end; }
            else { has_extra_sp = true; }
        }
        line_end++;
    }
    if sp1 <= 0 || sp2 <= sp1 + 1 || sp2 + 1 >= line_end || has_extra_sp {
        nn_queue_http_response(conn, "400 Bad Request", "text/plain", "bad request");
        return;
    }
    let http_ver = hdr[sp2 + 1..line_end];
    if http_ver != "HTTP/1.1" && http_ver != "HTTP/1.0" {
        nn_queue_http_response(conn, "400 Bad Request", "text/plain", "unsupported http version");
        return;
    }
    if nnsh_count_header_ci(hdr, "host:") > 1 {
        nn_queue_http_response(conn, "400 Bad Request", "text/plain", "duplicate host header");
        return;
    }

    let te_state = nnsh_check_transfer_encoding(hdr);
    let has_cl = nn_has_header_ci(hdr, "content-length:");
    if te_state != 0 && has_cl {
        nn_queue_http_response(conn, "400 Bad Request", "text/plain", "conflicting headers");
        return;
    }
    if te_state < 0 {
        nn_queue_http_response(conn, "400 Bad Request", "text/plain", "unsupported transfer-encoding");
        return;
    }
    let is_chunked = te_state == 1;

    var chunked_body: u8[>..] = [];
    var clen:         i64     = 0;
    if !is_chunked {
        clen = nn_parse_content_length(hdr);
        if clen < 0 {
            nn_queue_http_response(conn, "400 Bad Request", "text/plain", "invalid content-length");
            return;
        }
        if clen > NNSH_MAX_BODY_BYTES || body_off + clen > NN_HTTP_RX_CAP {
            nn_queue_http_response(conn, "413 Payload Too Large", "text/plain", "payload too large");
            return;
        }
    }

    // WinHTTP / Windows GDK may send Expect: 100-continue on >1KB SDP POSTs.
    if (is_chunked || clen > 0) && nn_has_header_token_ci(hdr, "expect:", "100-continue") && conn.rx_buf.len == body_off && conn.tx_buf.len == 0 {
        let cont = "HTTP/1.1 100 Continue\r\n\r\n";
        let _ = net::tcp_send(conn.fd, cont);
    }

    if is_chunked {
        let complete, ok_ch = nn_decode_chunked_body(conn.rx_buf[body_off..], chunked_body);
        if !ok_ch {
            nn_queue_http_response(conn, "400 Bad Request", "text/plain", "invalid chunked body");
            return;
        }
        if !complete { return; }
        clen = chunked_body.len;
    } else {
        if conn.rx_buf.len < body_off + clen { return; }
    }

    let method = hdr[..sp1];
    let raw_path = hdr[sp1 + 1..sp2];
    var qpos = raw_path.len;
    for qi in raw_path.len {
        if raw_path[qi] == '?' {
            qpos = qi;
            break;
        }
    }
    let path = raw_path[..qpos];

    if (method == "GET" || method == "HEAD") && (path == "/v1/join" || path == "/v1/join/") {
        var jbody: u8[>..] = [];
        build_nethernet_join_json(s, online, jbody);
        if method == "HEAD" {
            var hresp: u8[>..] = [];
            format(
                hresp,
                "HTTP/1.1 200 OK\r\n",
                "Content-Type: application/json\r\n",
                "Content-Length: ", jbody.len, "\r\n",
                "Connection: close\r\n",
                "\r\n",
            );
            conn.tx_buf.clear();
            conn.tx_off = 0;
            for i in hresp.len { conn.tx_buf.push(hresp[i]); }
            conn.closing = true;
        } else {
            nn_queue_http_response(conn, "200 OK", "application/json", jbody);
        }
        return;
    }
    if method == "POST" && path.len > 9 && path[..9] == "/v1/join/" {
        let net_id_end = if path.len > 10 && path[path.len - 1] == '/' { path.len - 1 } else { path.len };
        let net_id = path[9..net_id_end];
        if !nnsh_is_safe_network_id(net_id) {
            nn_queue_http_response(conn, "400 Bad Request", "text/plain", "invalid network id");
            return;
        }
        var net_id_buf: u8[>..] = [];
        net_id_buf.append(net_id);
        let body: const u8[:] = if is_chunked { chunked_body } else { conn.rx_buf[body_off..body_off + clen] };
        if !nnsh_is_valid_sdp_offer(body) {
            nn_queue_http_response(conn, "400 Bad Request", "text/plain", "malformed sdp offer");
            return;
        }

        var remote_ufrag: u8[>..] = [];
        var remote_pwd:   u8[>..] = [];
        var offer_mid:    u8[>..] = [];
        let _ = nn_parse_sdp_attr(body, "a=ice-ufrag:", remote_ufrag);
        let _ = nn_parse_sdp_attr(body, "a=ice-pwd:", remote_pwd);
        if !nn_is_safe_ice_token(remote_ufrag, 32) {
            nn_queue_http_response(conn, "400 Bad Request", "text/plain", "invalid ice-ufrag");
            return;
        }
        if !nn_is_safe_ice_token(remote_pwd, 64) {
            nn_queue_http_response(conn, "400 Bad Request", "text/plain", "invalid ice-pwd");
            return;
        }
        if !nn_parse_sdp_attr(body, "a=mid:", offer_mid) {
            offer_mid.append("0");
        }

        let precheck = nnsh_precheck_peer_slot(net_id_buf);
        if precheck == 409 {
            nn_queue_http_response(conn, "409 Conflict", "text/plain", "session already active");
            return;
        }
        if precheck == 503 {
            nn_queue_http_response(conn, "503 Service Unavailable", "text/plain", "server full");
            return;
        }

        var http_host: u8[>..] = [];
        nn_parse_http_host(hdr, http_host);
        var cand_ip: u8[>..] = [];
        nn_resolve_candidate_ip(http_host, cand_ip);

        // Build SDP answer before allocating or mutating peer slots so 500 errors leak no state.
        var sdp_ans: u8[>..] = [];
        if !build_nethernet_sdp_answer_for_offer(s, cand_ip, body, sdp_ans) {
            logging::warn("bedrock", "NetherNet SDP answer generation failed (identity key error)");
            nn_queue_http_response(conn, "500 Internal Server Error", "text/plain", "identity key error");
            return;
        }

        let slot = nn_find_or_alloc_peer(net_id_buf);
        if slot < 0 {
            nn_queue_http_response(conn, "503 Service Unavailable", "text/plain", "server full");
            return;
        }
        // Do not let an unauthenticated POST /v1/join/{networkId} reset an active connected peer.
        if g_nn.peers[slot].dtls_state >= 2 || g_nn.peers[slot].sctp_ready || g_nn.peers[slot].peer_idx >= 0 {
            nn_queue_http_response(conn, "409 Conflict", "text/plain", "session already active");
            return;
        }

        g_nn.peers[slot].host.clear();
        g_nn.peers[slot].port = 0;
        g_nn.peers[slot].nominated = false;
        g_nn.peers[slot].last_active_ns = time_ns();
        g_nn.peers[slot].seen_count = 0;
        g_nn.peers[slot].ice_srv_check_acked = false;
        g_nn.peers[slot].dtls_state = 0;
        g_nn.peers[slot].sctp_ready = false;
        g_nn.peers[slot].peer_idx = -1;
        g_nn.peers[slot].dtls_reset_pending = true;
        g_nn.peers[slot].stun_logged = false;
        nn_copy_u8_32(g_nn.peers[slot].remote_ufrag, remote_ufrag);
        nn_copy_u8_64(g_nn.peers[slot].remote_pwd, remote_pwd);
        nn_copy_u8_16(g_nn.peers[slot].local_ufrag, g_nn.ice_ufrag);
        nn_copy_u8_32(g_nn.peers[slot].local_pwd, g_nn.ice_pwd);

        var safe_net_id: u8[>..] = [];
        nn_append_log_safe(safe_net_id, net_id_buf, 64);
        var safe_mid: u8[>..] = [];
        nn_append_log_safe(safe_mid, offer_mid, 32);
        var plog: u8[>..] = [];
        format(
            plog,
            "NetherNet SDP offer received from networkId=", safe_net_id,
            " (", clen, " bytes, mid=", safe_mid, ", cand=", cand_ip, ":", s.port, ")",
        );
        logging::info("bedrock", plog);

        nn_queue_http_response(conn, "200 OK", "application/sdp", sdp_ans);
        return;
    }
    var safe_method: u8[>..] = [];
    nn_append_log_safe(safe_method, method, 16);
    var safe_path: u8[>..] = [];
    nn_append_log_safe(safe_path, raw_path, 96);
    var nlog: u8[>..] = [];
    format(nlog, "NetherNet HTTP 404: ", safe_method, " ", safe_path);
    logging::warn("bedrock", nlog);
    nn_queue_http_response(conn, "404 Not Found", "text/plain", "not found");
}

var g_nn_active_http_conns: i32     = 0;
var g_nnsh_conn_start_ns:   i64[16] = [0; 16];

fn nn_close_http_conn(slot: i64) {
    let fd = g_nn.conns[slot].fd;
    if fd >= 0 {
        net::close(fd);
        g_nn.conns[slot].fd = -1;
        if g_nn_active_http_conns > 0 {
            g_nn_active_http_conns--;
        }
    }
    g_nn.conns[slot].rx_buf.clear();
    g_nn.conns[slot].tx_buf.clear();
    g_nn.conns[slot].tx_off = 0;
    g_nn.conns[slot].closing = false;
    g_nn.conns[slot].last_active_ns = 0;
    g_nnsh_conn_start_ns[slot] = 0;
}

fn nethernet_poll_http(s: Server&, pmgr: player::Manager&) {
    if g_nn.tcp_fd < 0 {
        g_nn_active_http_conns = 0;
        return;
    }

    // Accept new non-blocking HTTP signaling connections
    var accepted = 0;
    while accepted < 8 {
        let cfd = net::tcp_accept(g_nn.tcp_fd);
        if cfd < 0 { break; }
        var slot: i64 = -1;
        for i in NN_MAX_HTTP_CONNS {
            if g_nn.conns[i].fd < 0 {
                slot = i;
                break;
            }
        }
        if slot >= 0 {
            let accept_ns = time_ns();
            g_nn.conns[slot].fd = cfd;
            g_nn.conns[slot].rx_buf.clear();
            g_nn.conns[slot].tx_buf.clear();
            g_nn.conns[slot].tx_off = 0;
            g_nn.conns[slot].closing = false;
            g_nn.conns[slot].last_active_ns = accept_ns;
            g_nnsh_conn_start_ns[slot] = accept_ns;
            g_nn_active_http_conns++;
        } else {
            net::close(cfd);
        }
        accepted++;
    }

    if g_nn_active_http_conns <= 0 {
        g_nn_active_http_conns = 0;
        return;
    }

    let now_ns = time_ns();
    var online:          i32 = -1;
    var remaining_conns: i32 = 0;
    for i in NN_MAX_HTTP_CONNS {
        let fd = g_nn.conns[i].fd;
        if fd < 0 { continue; }

        if !g_nn.conns[i].closing {
            var reads = 0;
            var got_any = false;
            var closed_fd = false;
            while reads < 4 && g_nn.conns[i].rx_buf.len < NN_HTTP_RX_CAP {
                var tmp: u8[>..] = [];
                let n = net::tcp_recv(fd, tmp, 4096);
                if n < 0 {
                    nn_close_http_conn(i);
                    closed_fd = true;
                    break;
                }
                if n == 0 { break; }
                got_any = true;
                g_nn.conns[i].last_active_ns = now_ns;
                for b in tmp {
                    if g_nn.conns[i].rx_buf.len < NN_HTTP_RX_CAP {
                        g_nn.conns[i].rx_buf.push(b);
                    }
                }
                reads++;
            }
            if closed_fd { continue; }
            if got_any {
                // Immediately reject TLS ClientHello (0x16) when running plain HTTP signaling
                // so Bedrock 26.66 (Protocol 2225) clients fall back from HTTPS -> HTTP in <5ms instead of hanging.
                if g_nn.conns[i].rx_buf.len > 0 && g_nn.conns[i].rx_buf[0] == 0x16 {
                    nn_close_http_conn(i);
                    continue;
                }
                if online < 0 {
                    online = player::online_count(pmgr);
                }
                nn_handle_http_request(s, g_nn.conns[i], online);
                if !g_nn.conns[i].closing && g_nn.conns[i].rx_buf.len >= NN_HTTP_RX_CAP {
                    if nn_find_crlfcrlf(g_nn.conns[i].rx_buf) < 0 {
                        nn_queue_http_response(g_nn.conns[i], "431 Request Header Fields Too Large", "text/plain", "headers too large");
                    } else {
                        nn_queue_http_response(g_nn.conns[i], "413 Payload Too Large", "text/plain", "payload too large");
                    }
                }
            }
        }

        if g_nn.conns[i].tx_off < g_nn.conns[i].tx_buf.len {
            let sent = net::tcp_send(fd, g_nn.conns[i].tx_buf[g_nn.conns[i].tx_off..]);
            if sent < 0 {
                nn_close_http_conn(i);
                continue;
            }
            if sent > 0 {
                g_nn.conns[i].tx_off += sent;
                g_nn.conns[i].last_active_ns = now_ns;
            }
        }

        let idle_expired = g_nn.conns[i].last_active_ns > 0 && (now_ns - g_nn.conns[i].last_active_ns) > NN_HTTP_IDLE_TIMEOUT_NS;
        let lifetime_expired = g_nnsh_conn_start_ns[i] > 0 && (now_ns - g_nnsh_conn_start_ns[i]) > NNSH_HTTP_MAX_LIFETIME_NS;
        if (g_nn.conns[i].closing && g_nn.conns[i].tx_off >= g_nn.conns[i].tx_buf.len) || idle_expired || lifetime_expired {
            nn_close_http_conn(i);
            continue;
        }
        remaining_conns++;
    }
    g_nn_active_http_conns = remaining_conns;
}
