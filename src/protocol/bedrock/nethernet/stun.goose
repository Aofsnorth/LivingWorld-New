// Pure-Goose SHA-1 / HMAC-SHA1 (RFC 3174 / RFC 2104) and RFC 5389 STUN Binding responder.
//
// Invariants:
// - `nn_is_stun_packet` verifies `data.len >= 20`, top two bits zero (`(data[0] & 0xC0) == 0`),
//   and RFC 5389 magic cookie `0x2112A442` at bytes 4..8 before any attribute parsing.
// - All STUN Binding responses append `MESSAGE-INTEGRITY` (HMAC-SHA1) and `FINGERPRINT`
//   (CRC-32 XOR `0x5354554E`) per RFC 5389.
namespace bedrock_proto;

import std;
import binary;
import core.net;

const STUN_MAGIC_COOKIE:    u32 = 0x2112A442;
const STUN_FINGERPRINT_XOR: u32 = 0x5354554E;

fn nn_rotl32(v: u32, n: u32) -> u32 {
    return (v << n) | (v >> (32 - n));
}

fn nn_sha1(data: const u8[:], out: u8[20]&) {
    var h0: u32 = 0x67452301;
    var h1: u32 = 0xEFCDAB89;
    var h2: u32 = 0x98BADCFE;
    var h3: u32 = 0x10325476;
    var h4: u32 = 0xC3D2E1F0;

    let orig_len = data.len;
    let rem = orig_len % 64;
    let pad_len = if rem < 56 { 56 - rem } else { 120 - rem };
    let total_len = orig_len + pad_len + 8;

    var buf: u8[>..] = [];
    buf.append(data);
    buf.push(0x80);
    for _ in 1..pad_len { buf.push(0); }
    let bit_len = (orig_len as! u64) * 8;
    binary::write_u64be(buf, bit_len);

    var w:   u32[80] = [0; 80];
    var off: i64     = 0;
    while off < total_len {
        for i in 16 {
            let p = off + i * 4;
            w[i] = ((buf[p] as u32) << 24)
                | ((buf[p + 1] as u32) << 16)
                | ((buf[p + 2] as u32) << 8)
                | buf[p + 3];
        }
        for i in 16..80 {
            w[i] = nn_rotl32(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
        }
        var a = h0;
        var b = h1;
        var c = h2;
        var d = h3;
        var e = h4;
        for i in 80 {
            var f: u32 = 0;
            var k: u32 = 0;
            if i < 20 {
                f = (b & c) | ((~b) & d);
                k = 0x5A827999;
            } else if i < 40 {
                f = b ^ c ^ d;
                k = 0x6ED9EBA1;
            } else if i < 60 {
                f = (b & c) | (b & d) | (c & d);
                k = 0x8F1BBCDC;
            } else {
                f = b ^ c ^ d;
                k = 0xCA62C1D6;
            }
            let tmp = nn_rotl32(a, 5) + f + e + k + w[i];
            e = d;
            d = c;
            c = nn_rotl32(b, 30);
            b = a;
            a = tmp;
        }
        h0 += a;
        h1 += b;
        h2 += c;
        h3 += d;
        h4 += e;
        off += 64;
    }

    let hs: u32[5] = [h0, h1, h2, h3, h4];
    for i in 5 {
        out[i * 4] = ((hs[i] >> 24) & 0xFF) as u8;
        out[i * 4 + 1] = ((hs[i] >> 16) & 0xFF) as u8;
        out[i * 4 + 2] = ((hs[i] >> 8) & 0xFF) as u8;
        out[i * 4 + 3] = (hs[i] & 0xFF) as u8;
    }
}

fn nn_hmac_sha1(key: const u8[:], msg: const u8[:], out: u8[20]&) {
    var kblock: u8[64] = [0; 64];
    if key.len > 64 {
        var kh: u8[20] = [0; 20];
        nn_sha1(key, kh);
        for i in 20 { kblock[i] = kh[i]; }
    } else {
        for i in key.len { kblock[i] = key[i]; }
    }
    var inner: u8[>..] = [];
    for i in 64 { inner.push(kblock[i] ^ 0x36); }
    inner.append(msg);
    var ih: u8[20] = [0; 20];
    nn_sha1(inner, ih);

    var outer: u8[>..] = [];
    for i in 64 { outer.push(kblock[i] ^ 0x5C); }
    for i in 20 { outer.push(ih[i]); }
    nn_sha1(outer, out);
}

fn nn_is_stun_packet(data: const u8[:]) -> bool {
    if data.len < 20 { return false; }
    return (data[0] & 0xC0) == 0
        && data[4] == 0x21
        && data[5] == 0x12
        && data[6] == 0xA4
        && data[7] == 0x42;
}

fn nn_is_stun_binding_request(data: const u8[:]) -> bool {
    if !nn_is_stun_packet(data) { return false; }
    return data[0] == 0x00 && data[1] == 0x01;
}

fn nn_is_stun_binding_response(data: const u8[:]) -> bool {
    if !nn_is_stun_packet(data) { return false; }
    return data[0] == 0x01 && data[1] == 0x01;
}

struct StunBindingRequest {
    has_username:          bool     = false,
    local_ufrag:           u8[..32] = "",
    remote_ufrag:          u8[..32] = "",
    use_candidate:         bool     = false,
    ice_controlling:       bool     = false,
    ice_controlled:        bool     = false,
    has_message_integrity: bool     = false,
    has_fingerprint:       bool     = false,
}

// Verifies RFC 5389 s15.5 trailing FINGERPRINT attribute (0x8028, CRC-32 ^ 0x5354554E).
fn nn_verify_stun_fingerprint(data: const u8[:]) -> bool {
    if !nn_is_stun_packet(data) || data.len < 28 { return false; }
    let msg_len_u16, ok_ml = binary::read_u16be(data, 2);
    if !ok_ml || (msg_len_u16 % 4) != 0 { return false; }
    if 20 + (msg_len_u16 as i64) != data.len { return false; }
    let fp_off = data.len - 8;
    let atype, ok_at = binary::read_u16be(data, fp_off);
    let alen, ok_al = binary::read_u16be(data, fp_off + 2);
    let stored, ok_fp = binary::read_u32be(data, fp_off + 4);
    if !ok_at || !ok_al || !ok_fp || atype != 0x8028 || alen != 4 { return false; }
    return (net::crc32(data[..fp_off]) ^ STUN_FINGERPRINT_XOR) == stored;
}

// Parses a STUN Binding Request, extracting <local_ufrag>:<remote_ufrag> from USERNAME (0x0006),
// USE-CANDIDATE (0x0025), ICE role attributes (0x802A / 0x8029), and validating FINGERPRINT (0x8028)
// and MESSAGE-INTEGRITY (0x0008) framing when present.
fn nn_parse_stun_binding_request(data: const u8[:]) -> StunBindingRequest, bool {
    var res = StunBindingRequest {};
    if !nn_is_stun_binding_request(data) { return res, false; }
    let msg_len_u16, ok_ml = binary::read_u16be(data, 2);
    if !ok_ml || (msg_len_u16 % 4) != 0 { return res, false; }
    let end = 20 + (msg_len_u16 as i64);
    if end != data.len { return res, false; }
    let lim = end;
    var off: i64 = 20;
    while off + 4 <= lim {
        let atype, ok_at = binary::read_u16be(data, off);
        let alen_u16, ok_al = binary::read_u16be(data, off + 2);
        if !ok_at || !ok_al { return res, false; }
        let alen = alen_u16 as i64;
        let attr_hdr_off = off;
        off += 4;
        if off + alen > lim { return res, false; }
        // RFC 5389 s15.4: only FINGERPRINT (0x8028) may appear after MESSAGE-INTEGRITY (0x0008).
        if res.has_message_integrity && atype != 0x8028 { return res, false; }
        if atype == 0x0006 {
            if res.has_username { return res, false; }
            let val = data[off..off + alen];
            var colon: i64 = -1;
            for i in val.len {
                let c = val[i];
                if c < 0x20 || c >= 0x7F { return res, false; }
                if c == ':' {
                    if colon >= 0 { return res, false; }
                    colon = i;
                }
            }
            if colon <= 0 || colon + 1 >= val.len { return res, false; }
            res.local_ufrag.clear();
            let loc = val[..colon];
            let n_loc = if loc.len < 32 { loc.len } else { 32 };
            for j in n_loc { res.local_ufrag.push(loc[j]); }
            res.remote_ufrag.clear();
            let rem = val[colon + 1..];
            let n_rem = if rem.len < 32 { rem.len } else { 32 };
            for j in n_rem { res.remote_ufrag.push(rem[j]); }
            res.has_username = true;
        } else if atype == 0x0025 {
            if alen != 0 { return res, false; }
            res.use_candidate = true;
        } else if atype == 0x802A {
            if alen != 8 { return res, false; }
            res.ice_controlling = true;
        } else if atype == 0x8029 {
            if alen != 8 { return res, false; }
            res.ice_controlled = true;
        } else if atype == 0x0008 {
            if alen != 20 || res.has_message_integrity { return res, false; }
            res.has_message_integrity = true;
        } else if atype == 0x8028 {
            if alen != 4 || off + 4 != lim { return res, false; }
            let stored_fp, ok_fp = binary::read_u32be(data, off);
            if !ok_fp || (net::crc32(data[..attr_hdr_off]) ^ STUN_FINGERPRINT_XOR) != stored_fp {
                return res, false;
            }
            res.has_fingerprint = true;
        }
        let padded = ((alen + 3) / 4) * 4;
        if off + padded > lim { return res, false; }
        off += padded;
    }
    if off != lim { return res, false; }
    if res.ice_controlling && res.ice_controlled { return res, false; }
    return res, true;
}

// Extracts <remote_ufrag> from STUN USERNAME attribute (0x0006, "<local>:<remote>").
fn nn_parse_stun_username_remote(data: const u8[:], out: u8[>..]&) -> bool {
    if !nn_is_stun_packet(data) { return false; }
    let msg_len_u16, ok_ml = binary::read_u16be(data, 2);
    if !ok_ml || (msg_len_u16 % 4) != 0 { return false; }
    let end = 20 + (msg_len_u16 as i64);
    if end != data.len { return false; }
    let lim = end;
    var off: i64 = 20;
    while off + 4 <= lim {
        let atype, ok_at = binary::read_u16be(data, off);
        let alen_u16, ok_al = binary::read_u16be(data, off + 2);
        if !ok_at || !ok_al { return false; }
        let alen = alen_u16 as i64;
        off += 4;
        if off + alen > lim { return false; }
        // RFC 5389 s15.4: reject USERNAME attributes placed after MESSAGE-INTEGRITY (0x0008).
        if atype == 0x0008 { return false; }
        if atype == 0x0006 {
            let val = data[off..off + alen];
            var colon: i64 = -1;
            for i in val.len {
                let c = val[i];
                if c < 0x20 || c >= 0x7F { return false; }
                if c == ':' {
                    if colon >= 0 { return false; }
                    colon = i;
                }
            }
            if colon <= 0 || colon + 1 >= val.len { return false; }
            out.append(val[colon + 1..]);
            return true;
        }
        let padded = ((alen + 3) / 4) * 4;
        if off + padded > lim { return false; }
        off += padded;
    }
    return false;
}

fn nn_parse_ipv4_octets(host: const u8[:], oct: u8[4]&) -> bool {
    var src = host;
    // Strip IPv4-mapped IPv6 prefix "::ffff:" (case-insensitive) for dual-stack UDP sockets.
    if src.len > 7 && src[0] == ':' && src[1] == ':' && src[6] == ':' {
        let c2 = if src[2] >= 'A' && src[2] <= 'Z' { src[2] + 32 } else { src[2] };
        let c3 = if src[3] >= 'A' && src[3] <= 'Z' { src[3] + 32 } else { src[3] };
        let c4 = if src[4] >= 'A' && src[4] <= 'Z' { src[4] + 32 } else { src[4] };
        let c5 = if src[5] >= 'A' && src[5] <= 'Z' { src[5] + 32 } else { src[5] };
        if c2 == 'f' && c3 == 'f' && c4 == 'f' && c5 == 'f' {
            src = src[7..];
        }
    }
    var idx:    i64 = 0;
    var val:    i32 = 0;
    var digits: i32 = 0;
    for i in src.len {
        let c = src[i];
        if c == '.' {
            if digits == 0 || val > 255 || idx >= 3 { return false; }
            oct[idx] = val as u8;
            idx++;
            val = 0;
            digits = 0;
        } else if c >= '0' && c <= '9' {
            if digits > 0 && val == 0 { return false; }
            val = val * 10 + (c - '0');
            if val > 255 { return false; }
            digits++;
        } else {
            return false;
        }
    }
    if idx != 3 || digits == 0 || val > 255 { return false; }
    oct[3] = val as u8;
    return true;
}

// Parses an IPv6 literal (supporting "::" compression and optional "%scope") into 16 big-endian bytes.
fn nn_parse_ipv6_bytes(host: const u8[:], out: u8[16]&) -> bool {
    var src = host;
    for i in src.len {
        if src[i] == '%' {
            src = src[..i];
            break;
        }
    }
    if src.len < 2 { return false; }
    var has_colon = false;
    for i in src.len { if src[i] == ':' { has_colon = true; break; } }
    if !has_colon { return false; }

    var groups:   u16[8] = [0; 8];
    var head:     i64    = 0;
    var tail:     u16[8] = [0; 8];
    var tail_len: i64    = 0;
    var seen_dc = false;
    var pos: i64 = 0;

    while pos < src.len {
        if pos + 1 < src.len && src[pos] == ':' && src[pos + 1] == ':' {
            if seen_dc { return false; }
            seen_dc = true;
            pos += 2;
            if pos >= src.len { break; }
            if src[pos] == ':' { return false; }
            continue;
        }
        if src[pos] == ':' {
            if pos == 0 { return false; }
            pos++;
            if pos >= src.len || src[pos] == ':' { return false; }
        }
        var val: u32 = 0;
        var digits = 0;
        while pos < src.len && src[pos] != ':' {
            let c = src[pos];
            var nib: u32 = 0;
            if c >= '0' && c <= '9' { nib = c - '0'; }
            else if c >= 'a' && c <= 'f' { nib = 10 + (c - 'a'); }
            else if c >= 'A' && c <= 'F' { nib = 10 + (c - 'A'); }
            else { return false; }
            val = (val << 4) | nib;
            digits++;
            if digits > 4 { return false; }
            pos++;
        }
        if digits == 0 { return false; }
        if !seen_dc {
            if head >= 8 { return false; }
            groups[head] = val as u16;
            head++;
        } else {
            if tail_len >= 8 { return false; }
            tail[tail_len] = val as u16;
            tail_len++;
        }
    }

    if !seen_dc {
        if head != 8 { return false; }
    } else {
        if head + tail_len > 7 { return false; }
        let gap = 8 - head - tail_len;
        for k in tail_len {
            groups[head + gap + k] = tail[k];
        }
    }
    for i in 8 {
        out[i * 2] = ((groups[i] >> 8) & 0xFF) as u8;
        out[i * 2 + 1] = (groups[i] & 0xFF) as u8;
    }
    return true;
}

// Encodes an RFC 5389 STUN Binding Success Response (0x0101) with XOR-MAPPED-ADDRESS (IPv4 or IPv6),
// MESSAGE-INTEGRITY (HMAC-SHA1 with ice_pwd), and FINGERPRINT (CRC-32 ^ 0x5354554E).
fn build_stun_binding_response(
    tx_id:   const u8[:],
    host:    const u8[:],
    port:    i32,
    ice_pwd: const u8[:],
    out:     u8[>..]&,
) -> bool {
    out.clear();
    if tx_id.len != 12 || port < 1 || port > 65535 { return false; }
    var oct: u8[4]  = [0, 0, 0, 0];
    var v6:  u8[16] = [0; 16];
    let is_v4 = nn_parse_ipv4_octets(host, oct);
    let is_v6 = !is_v4 && nn_parse_ipv6_bytes(host, v6);
    if !is_v4 && !is_v6 { return false; }

    let len_for_mi:  u16 = if is_v6 { 48 } else { 36 };
    let len_with_fp: u16 = len_for_mi + 8;

    out.push(0x01); out.push(0x01); // Binding Success Response
    binary::write_u16be(out, len_for_mi);
    binary::write_u32be(out, STUN_MAGIC_COOKIE);
    for i in 12 { out.push(tx_id[i]); }

    // Attr 0x0020: XOR-MAPPED-ADDRESS (IPv4 or IPv6)
    let xport = ((port as u16) ^ 0x2112);
    if is_v6 {
        binary::write_u16be(out, 0x0020);
        binary::write_u16be(out, 20);
        out.push(0x00);
        out.push(0x02); // Family = IPv6
        binary::write_u16be(out, xport);
        let mc: u8[4] = [0x21, 0x12, 0xA4, 0x42];
        for i in 4 { out.push(v6[i] ^ mc[i]); }
        for i in 12 { out.push(v6[4 + i] ^ tx_id[i]); }
    } else {
        binary::write_u16be(out, 0x0020);
        binary::write_u16be(out, 8);
        out.push(0x00);
        out.push(0x01); // Family = IPv4
        binary::write_u16be(out, xport);
        out.push(oct[0] ^ 0x21);
        out.push(oct[1] ^ 0x12);
        out.push(oct[2] ^ 0xA4);
        out.push(oct[3] ^ 0x42);
    }

    // Attr 0x0008: MESSAGE-INTEGRITY (HMAC-SHA1 over header + attributes up to here)
    var mac: u8[20] = [0; 20];
    nn_hmac_sha1(ice_pwd, out, mac);
    binary::write_u16be(out, 0x0008);
    binary::write_u16be(out, 20);
    for i in 20 { out.push(mac[i]); }

    // Update header length to include FINGERPRINT (+8)
    out[2] = ((len_with_fp >> 8) & 0xFF) as u8;
    out[3] = (len_with_fp & 0xFF) as u8;

    // Attr 0x8028: FINGERPRINT = CRC32(packet so far) ^ 0x5354554E
    let fp = net::crc32(out) ^ STUN_FINGERPRINT_XOR;
    binary::write_u16be(out, 0x8028);
    binary::write_u16be(out, 4);
    binary::write_u32be(out, fp);
    return true;
}

// Encodes an RFC 5389 / RFC 8445 server-initiated STUN Binding Request (0x0001)
// with USERNAME (<remote_ufrag>:<local_ufrag>), PRIORITY, ICE-CONTROLLED,
// MESSAGE-INTEGRITY (HMAC-SHA1 keyed with remote_pwd), and FINGERPRINT.
fn build_stun_binding_request(
    tx_id:        const u8[:],
    remote_ufrag: const u8[:],
    local_ufrag:  const u8[:],
    remote_pwd:   const u8[:],
    out:          u8[>..]&,
) -> bool {
    out.clear();
    if tx_id.len != 12 || remote_ufrag.len == 0 || local_ufrag.len == 0 || remote_pwd.len == 0 {
        return false;
    }
    if remote_ufrag.len + 1 + local_ufrag.len > 512 {
        return false;
    }

    var uname: u8[>..] = [];
    uname.append(remote_ufrag);
    uname.push(':');
    uname.append(local_ufrag);
    let uname_pad = ((uname.len + 3) / 4) * 4;

    // Attributes before MESSAGE-INTEGRITY:
    //   USERNAME (4 + uname_pad) + PRIORITY (8) + ICE-CONTROLLED (12)
    // Length for MESSAGE-INTEGRITY includes MESSAGE-INTEGRITY itself (+24).
    let len_for_mi = (4 + uname_pad + 8 + 12 + 24) as u16;

    out.push(0x00); out.push(0x01); // Binding Request
    binary::write_u16be(out, len_for_mi);
    binary::write_u32be(out, STUN_MAGIC_COOKIE);
    for i in 12 { out.push(tx_id[i]); }

    // Attr 0x0006: USERNAME
    binary::write_u16be(out, 0x0006);
    binary::write_u16be(out, uname.len as u16);
    out.append(uname);
    for _ in uname.len..uname_pad { out.push(0); }

    // Attr 0x0024: PRIORITY (peer-reflexive / host candidate priority)
    binary::write_u16be(out, 0x0024);
    binary::write_u16be(out, 4);
    binary::write_u32be(out, 1853824767);

    // Attr 0x8029: ICE-CONTROLLED (8-byte tie-breaker)
    binary::write_u16be(out, 0x8029);
    binary::write_u16be(out, 8);
    binary::write_u64be(out, 0x4C574E4E26660001);

    // Attr 0x0008: MESSAGE-INTEGRITY (HMAC-SHA1 keyed with remote_pwd)
    var mac: u8[20] = [0; 20];
    nn_hmac_sha1(remote_pwd, out, mac);
    binary::write_u16be(out, 0x0008);
    binary::write_u16be(out, 20);
    for i in 20 { out.push(mac[i]); }

    // Update header length to include FINGERPRINT (+8)
    let len_with_fp = len_for_mi + 8;
    out[2] = ((len_with_fp >> 8) & 0xFF) as u8;
    out[3] = (len_with_fp & 0xFF) as u8;

    // Attr 0x8028: FINGERPRINT = CRC32(packet so far) ^ 0x5354554E
    let fp = net::crc32(out) ^ STUN_FINGERPRINT_XOR;
    binary::write_u16be(out, 0x8028);
    binary::write_u16be(out, 4);
    binary::write_u32be(out, fp);
    return true;
}
