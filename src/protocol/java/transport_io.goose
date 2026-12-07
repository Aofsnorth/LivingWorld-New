// Java Edition TCP framing, zlib compression, non-blocking tx/rx, and recipient routing.
//
// Invariants:
// - `tx_buf` is bounded by `TX_BUF_MAX_BYTES` (128 KiB); `tx_head <= tx_buf.len` always holds,
//   compacting once `tx_head >= TX_COMPACT_THRESHOLD` (64 KiB) or clearing when fully drained.
// - `frame_compressed_into` applies Java 26.3 zlib framing only when `plen >= threshold`, falling
//   back to uncompressed (`DataLength = 0`) if payload is below threshold or compression fails.
// - Module-level scratch buffers (`g_tx_zbuf`, `g_bcast_framed`, etc.) keep framing allocation-free.
namespace java_proto;

import std;
import core.net;
import core.auth;
import entity.player;
import protocol.codec;
import protocol.java.types;
import protocol.java.damage_trace;

const TX_FLUSH_MAX_RETRIES:   i32 = 16;
const TX_COMPACT_THRESHOLD:   i64 = 65536;
const TX_BUF_MAX_BYTES:       i64 = 131072;
const JAVA_TX_COMPRESS_LEVEL: i32 = 3;
const SOUND_RADIUS_SQ:        f64 = 16.0 * 16.0;
const TX_CIPHER_HASH_MULT:    u64 = 7046029254386353131;

// Module-level reusable scratch buffers to keep Java packet framing/broadcasting allocation-free.
var g_tx_zbuf:           u8[>..]  = [];
var g_tx_hdr:            u8[>..]  = [];
var g_tx_compact_tmp:    u8[>..]  = [];
var g_bcast_framed:      u8[>..]  = [];
var g_transport_pkt:     u8[>..]  = [];
var g_transport_str:     u8[>..]  = [];
var g_any_tx_pending:    bool     = false;
var g_move_batch_active: bool     = false;
var g_move_batch_thresh: i32      = -2;
var g_move_batch_wire:   u8[>..]  = [];
var g_move_batch_fds:    i64[>..] = [];
var g_move_batch_starts: i64[>..] = [];
var g_move_batch_ends:   i64[>..] = [];

// Per-connection online-mode AES-128-CFB8 outbound TX cipher state (keyed by socket fd).
// Zero overhead in offline mode (`g_tx_ciphers.len == 0` fast path in `tx_append`).
struct JavaTxCipher {
    fd:  i64    = -1,
    key: u8[16] = [0; 16],
    iv:  u8[16] = [0; 16],
}

var g_tx_ciphers:   JavaTxCipher[>..] = [];
var g_tx_cipher_ht: i32[>..]          = [];
var g_tx_enc_buf:   u8[>..]           = [];

fn tx_cipher_hash(fd: i64, mask: u64) -> i64 {
    var h = (fd as! u64) * TX_CIPHER_HASH_MULT;
    h = h ^ (h >> 32);
    return (h & mask) as! i64;
}

fn tx_rebuild_cipher_ht() {
    g_tx_cipher_ht.clear();
    let n = g_tx_ciphers.len;
    if n == 0 { return; }
    var cap: i64 = 64;
    while cap < n * 2 {
        cap = cap * 2;
    }
    var k: i64 = 0;
    while k < cap {
        g_tx_cipher_ht.push(-1);
        k++;
    }
    let mask = (cap - 1) as! u64;
    for i in n {
        let fd = g_tx_ciphers[i].fd;
        var slot = tx_cipher_hash(fd, mask);
        var step: i64 = 0;
        while step < cap {
            if g_tx_cipher_ht[slot] < 0 {
                g_tx_cipher_ht[slot] = i as i32;
                break;
            }
            slot = ((slot as! u64 + 1) & mask) as! i64;
            step++;
        }
    }
}

fn tx_find_cipher(fd: i64) -> i64 {
    if fd < 0 || g_tx_ciphers.len == 0 { return -1; }
    let cap = g_tx_cipher_ht.len;
    if cap > 0 {
        let mask = (cap - 1) as! u64;
        var slot = tx_cipher_hash(fd, mask);
        var step: i64 = 0;
        while step < cap {
            let idx = g_tx_cipher_ht[slot] as i64;
            if idx < 0 { return -1; }
            if idx < g_tx_ciphers.len && g_tx_ciphers[idx].fd == fd {
                return idx;
            }
            slot = ((slot as! u64 + 1) & mask) as! i64;
            step++;
        }
        return -1;
    }
    for i in g_tx_ciphers.len {
        if g_tx_ciphers[i].fd == fd { return i; }
    }
    return -1;
}

// Activates outbound AES-128-CFB8 TX encryption for `fd` using 16-byte shared secret (key == initial IV).
fn tx_enable_encryption(fd: i64, key: const u8[:]) -> bool {
    if fd < 0 || key.len != 16 { return false; }
    let idx = tx_find_cipher(fd);
    if idx >= 0 {
        for i in 16 {
            g_tx_ciphers[idx].key[i] = key[i];
            g_tx_ciphers[idx].iv[i] = key[i];
        }
        return true;
    }
    var entry = JavaTxCipher { fd: fd };
    for i in 16 {
        entry.key[i] = key[i];
        entry.iv[i] = key[i];
    }
    g_tx_ciphers.push(entry);
    let new_idx = g_tx_ciphers.len - 1;
    if g_tx_cipher_ht.len == 0 || g_tx_ciphers.len * 2 > g_tx_cipher_ht.len {
        tx_rebuild_cipher_ht();
    } else {
        let cap = g_tx_cipher_ht.len;
        let mask = (cap - 1) as! u64;
        var slot = tx_cipher_hash(fd, mask);
        var step: i64 = 0;
        while step < cap {
            if g_tx_cipher_ht[slot] < 0 {
                g_tx_cipher_ht[slot] = new_idx as i32;
                break;
            }
            slot = ((slot as! u64 + 1) & mask) as! i64;
            step++;
        }
    }
    return true;
}

// Wipes and removes outbound AES-128-CFB8 TX cipher state for `fd` on disconnect.
fn tx_clear_encryption(fd: i64) {
    if fd < 0 || g_tx_ciphers.len == 0 { return; }
    let idx = tx_find_cipher(fd);
    if idx < 0 { return; }
    for k in 16 {
        g_tx_ciphers[idx].key[k] = 0;
        g_tx_ciphers[idx].iv[k] = 0;
    }
    let last = g_tx_ciphers.len - 1;
    if idx != last {
        g_tx_ciphers[idx] = g_tx_ciphers[last];
    }
    let _ = g_tx_ciphers.pop();
    tx_rebuild_cipher_ht();
}

// Encrypts `buf` in place with rolling AES-128-CFB8 TX IV; O(1) no-op when no encrypted sessions exist.
fn tx_encrypt_in_place(fd: i64, buf: u8[>..]&) -> bool {
    if g_tx_ciphers.len == 0 || buf.len == 0 { return true; }
    let cidx = tx_find_cipher(fd);
    if cidx < 0 { return true; }
    g_tx_enc_buf.clear();
    if !auth::aes128_cfb8_encrypt(g_tx_ciphers[cidx].key, g_tx_ciphers[cidx].iv, buf, g_tx_enc_buf)
        || g_tx_enc_buf.len != buf.len {
        g_tx_enc_buf.clear();
        return false;
    }
    let clen = g_tx_enc_buf.len;
    if clen >= 16 {
        let base = clen - 16;
        for i in 16 {
            g_tx_ciphers[cidx].iv[i] = g_tx_enc_buf[base + i];
        }
    } else {
        let keep = 16 - clen;
        for i in keep {
            g_tx_ciphers[cidx].iv[i] = g_tx_ciphers[cidx].iv[i + clen];
        }
        for i in clen {
            g_tx_ciphers[cidx].iv[keep + i] = g_tx_enc_buf[i];
        }
    }
    for i in clen {
        buf[i] = g_tx_enc_buf[i];
    }
    g_tx_enc_buf.clear();
    return true;
}

fn begin_move_batch(s: Server&) {
    g_move_batch_active = false;
    g_move_batch_wire.clear();
    g_move_batch_fds.clear();
    g_move_batch_starts.clear();
    g_move_batch_ends.clear();
    if g_damage_trace_enabled || s.conns.len < 2 { return; }
    var play_cnt:      i32 = 0;
    var shared_thresh: i32 = -2;
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play {
            if play_cnt == 0 {
                shared_thresh = c.compression_threshold;
            } else if c.compression_threshold != shared_thresh {
                return;
            }
            play_cnt++;
        }
    }
    if play_cnt >= 2 {
        g_move_batch_active = true;
        g_move_batch_thresh = shared_thresh;
    }
}

fn flush_move_batch(s: Server&) {
    let wlen = g_move_batch_wire.len;
    if wlen == 0 { return; }
    let nbatch = g_move_batch_fds.len;
    assert(g_move_batch_starts.len == nbatch && g_move_batch_ends.len == nbatch);
    var next_k: i64 = 0;
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play { continue; }
        var self_k: i64 = -1;
        if next_k < nbatch && g_move_batch_fds[next_k] == c.fd {
            self_k = next_k;
            next_k++;
        } else {
            for k in nbatch {
                if g_move_batch_fds[k] == c.fd {
                    self_k = k;
                    if k >= next_k { next_k = k + 1; }
                    break;
                }
            }
        }
        let cidx = if g_tx_ciphers.len > 0 { tx_find_cipher(c.fd) } else { -1 };
        if self_k < 0 {
            tx_append_with_cipher(c, cidx, g_move_batch_wire);
        } else {
            let s0 = g_move_batch_starts[self_k];
            let e0 = g_move_batch_ends[self_k];
            if cidx >= 0 && s0 > 0 && s0 <= wlen && e0 >= 0 && e0 < wlen {
                g_tx_hdr.clear();
                g_tx_hdr.append(g_move_batch_wire[0..s0]);
                g_tx_hdr.append(g_move_batch_wire[e0..wlen]);
                tx_append_with_cipher(c, cidx, g_tx_hdr);
            } else {
                if s0 > 0 && s0 <= wlen {
                    tx_append_with_cipher(c, cidx, g_move_batch_wire[0..s0]);
                }
                if e0 >= 0 && e0 < wlen {
                    tx_append_with_cipher(c, cidx, g_move_batch_wire[e0..wlen]);
                }
            }
        }
    }
    g_move_batch_wire.clear();
    g_move_batch_fds.clear();
    g_move_batch_starts.clear();
    g_move_batch_ends.clear();
}

fn end_move_batch(s: Server&) {
    if g_move_batch_wire.len > 0 {
        flush_move_batch(s);
    }
    g_move_batch_active = false;
}

fn tx_pending_len(c: const JavaConn&) -> i64 {
    return if c.tx_buf.len > c.tx_head { c.tx_buf.len - c.tx_head } else { 0 };
}

fn compact_tx_buf(c: JavaConn&) {
    if c.tx_head <= 0 { return; }
    if c.tx_head >= c.tx_buf.len {
        c.tx_buf.clear();
        c.tx_head = 0;
        return;
    }
    // Bulk slice copy via reusable scratch buffer avoids scalar byte-by-byte shifting
    // and overlapping-memory aliasing hazards on `c.tx_buf`.
    g_tx_compact_tmp.clear();
    g_tx_compact_tmp.append(c.tx_buf[c.tx_head..c.tx_buf.len]);
    c.tx_buf.clear();
    c.tx_buf.append(g_tx_compact_tmp);
    c.tx_head = 0;
}

fn frame_compressed_into(out: u8[>..]&, raw_frames: const u8[:], threshold: i32) {
    out.clear();
    var pos: i64 = 0;
    while pos < raw_frames.len {
        let b0 = raw_frames[pos];
        if b0 < 0x80 {
            let plen: i32 = b0;
            let start = pos + 1;
            let end = start + plen;
            if plen <= 0 || end > raw_frames.len { break; }
            if plen < threshold && plen < 127 {
                out.push((1 + plen) as u8);
                out.push(0);
                out.append(raw_frames[start..end]);
                pos = end;
                continue;
            }
        }
        let plen, vn, ok = codec::read_i32(raw_frames, pos);
        if !ok || plen <= 0 || vn <= 0 { break; }
        let start = pos + vn;
        let end = start + plen;
        if start < 0 || end < start || end > raw_frames.len { break; }
        let body = raw_frames[start..end];
        if plen >= threshold {
            g_tx_zbuf.clear();
            if net::zlib_compress_level(body, JAVA_TX_COMPRESS_LEVEL, g_tx_zbuf) && g_tx_zbuf.len > 0 {
                let dlen = codec::varint_len_u32(plen as! u32);
                codec::write_i32(out, (dlen + g_tx_zbuf.len) as i32);
                codec::write_i32(out, plen);
                out.append(g_tx_zbuf);
            } else {
                codec::write_i32(out, (1 + body.len) as i32);
                out.push(0);
                out.append(body);
            }
        } else {
            codec::write_i32(out, (1 + body.len) as i32);
            out.push(0);
            out.append(body);
        }
        pos = end;
    }
}

fn flush_tx(c: JavaConn&) {
    if c.fd < 0 { return; }
    if c.tx_head < 0 { c.tx_head = 0; }
    if c.tx_head >= c.tx_buf.len {
        if c.tx_buf.len > 0 { c.tx_buf.clear(); }
        c.tx_head = 0;
        return;
    }
    var tries = 0;
    while c.tx_head >= 0 && c.tx_head < c.tx_buf.len && tries < TX_FLUSH_MAX_RETRIES {
        let n = net::tcp_send(c.fd, c.tx_buf[c.tx_head..]);
        if n < 0 {
            c.tx_error = true;
            c.tx_buf.clear();
            c.tx_head = 0;
            return;
        }
        if n == 0 {
            // Socket send buffer is full (WSAEWOULDBLOCK/EAGAIN); defer remaining bytes to next flush.
            break;
        }
        c.tx_head += n;
        tries++;
    }
    if c.tx_head >= c.tx_buf.len {
        c.tx_buf.clear();
        c.tx_head = 0;
    } else if c.tx_head >= TX_COMPACT_THRESHOLD {
        compact_tx_buf(c);
    }
}

fn tx_append_raw(c: JavaConn&, data: const u8[:]) {
    if c.tx_error || data.len <= 0 { return; }
    g_any_tx_pending = true;
    if c.tx_buf.len + data.len <= TX_BUF_MAX_BYTES {
        c.tx_buf.append(data);
        return;
    }
    var pos: i64 = 0;
    while pos < data.len {
        if c.tx_buf.len >= TX_BUF_MAX_BYTES {
            if c.tx_head > 0 {
                compact_tx_buf(c);
            }
            if c.tx_buf.len >= TX_BUF_MAX_BYTES {
                flush_tx(c);
                if c.tx_error { return; }
                if c.tx_head > 0 && c.tx_buf.len >= TX_BUF_MAX_BYTES {
                    compact_tx_buf(c);
                }
                if c.tx_buf.len >= TX_BUF_MAX_BYTES {
                    if c.fd < 0 {
                        c.tx_error = true;
                        return;
                    }
                    if c.tx_head < 0 { c.tx_head = 0; }
                    if c.tx_head >= c.tx_buf.len {
                        c.tx_buf.clear();
                        c.tx_head = 0;
                    } else {
                        let n = net::tcp_send(c.fd, c.tx_buf[c.tx_head..]);
                        if n > 0 {
                            c.tx_head += n;
                            compact_tx_buf(c);
                        } else {
                            c.tx_error = true;
                            return;
                        }
                    }
                }
            }
        }
        let avail = TX_BUF_MAX_BYTES - c.tx_buf.len;
        if avail <= 0 {
            c.tx_error = true;
            return;
        }
        let rem_len = data.len - pos;
        let take = if rem_len < avail { rem_len } else { avail };
        let end = pos + take;
        if end > data.len { return; }
        c.tx_buf.append(data[pos..end]);
        pos = end;
    }
}

fn tx_append_with_cipher(c: JavaConn&, cidx: i64, data: const u8[:]) {
    if c.tx_error || data.len <= 0 { return; }
    if cidx >= 0 && cidx < g_tx_ciphers.len {
        g_tx_enc_buf.clear();
        if !auth::aes128_cfb8_encrypt(g_tx_ciphers[cidx].key, g_tx_ciphers[cidx].iv, data, g_tx_enc_buf)
            || g_tx_enc_buf.len != data.len {
            g_tx_enc_buf.clear();
            c.tx_error = true;
            return;
        }
        let clen = g_tx_enc_buf.len;
        if clen >= 16 {
            let base = clen - 16;
            for i in 16 {
                g_tx_ciphers[cidx].iv[i] = g_tx_enc_buf[base + i];
            }
        } else {
            let keep = 16 - clen;
            for i in keep {
                g_tx_ciphers[cidx].iv[i] = g_tx_ciphers[cidx].iv[i + clen];
            }
            for i in clen {
                g_tx_ciphers[cidx].iv[keep + i] = g_tx_enc_buf[i];
            }
        }
        tx_append_raw(c, g_tx_enc_buf);
        return;
    }
    tx_append_raw(c, data);
}

fn tx_append(c: JavaConn&, data: const u8[:]) {
    if c.tx_error || data.len <= 0 { return; }
    let cidx = if g_tx_ciphers.len > 0 { tx_find_cipher(c.fd) } else { -1 };
    tx_append_with_cipher(c, cidx, data);
}

fn send_conn(c: JavaConn&, raw_frames: const u8[:]) {
    if c.fd < 0 || c.tx_error || raw_frames.len == 0 { return; }
    if g_damage_trace_enabled { damage_trace_frames(c, raw_frames); }
    let cidx = if g_tx_ciphers.len > 0 { tx_find_cipher(c.fd) } else { -1 };
    if c.compression_threshold < 0 {
        tx_append_with_cipher(c, cidx, raw_frames);
        flush_tx(c);
        return;
    }
    // Re-frame each uncompressed [VarInt(len)][body] packet directly into tx_buf without g_tx_inner double-copy:
    // [VarInt(pkt_len)][VarInt(data_len)][payload]
    var pos: i64 = 0;
    while pos < raw_frames.len && !c.tx_error {
        let b0 = raw_frames[pos];
        if b0 < 0x80 {
            let plen: i32 = b0;
            let start = pos + 1;
            let end = start + plen;
            if plen <= 0 || end > raw_frames.len { break; }
            if plen < c.compression_threshold && plen < 127 {
                g_tx_hdr.clear();
                g_tx_hdr.push((1 + plen) as u8);
                g_tx_hdr.push(0);
                if cidx >= 0 {
                    g_tx_hdr.append(raw_frames[start..end]);
                    tx_append_with_cipher(c, cidx, g_tx_hdr);
                } else {
                    tx_append_raw(c, g_tx_hdr);
                    tx_append_raw(c, raw_frames[start..end]);
                }
                pos = end;
                continue;
            }
        }
        let plen, vn, ok = codec::read_i32(raw_frames, pos);
        if !ok || plen <= 0 || vn <= 0 { break; }
        let start = pos + vn;
        let end = start + plen;
        if start < 0 || end < start || end > raw_frames.len { break; }
        let body = raw_frames[start..end];
        g_tx_hdr.clear();
        if plen >= c.compression_threshold {
            g_tx_zbuf.clear();
            if net::zlib_compress_level(body, JAVA_TX_COMPRESS_LEVEL, g_tx_zbuf) && g_tx_zbuf.len > 0 {
                let dlen = codec::varint_len_u32(plen as! u32);
                codec::write_i32(g_tx_hdr, (dlen + g_tx_zbuf.len) as i32);
                codec::write_i32(g_tx_hdr, plen);
                if cidx >= 0 {
                    g_tx_hdr.append(g_tx_zbuf);
                    tx_append_with_cipher(c, cidx, g_tx_hdr);
                } else {
                    tx_append_raw(c, g_tx_hdr);
                    tx_append_raw(c, g_tx_zbuf);
                }
            } else {
                codec::write_i32(g_tx_hdr, (1 + body.len) as i32);
                g_tx_hdr.push(0);
                if cidx >= 0 {
                    g_tx_hdr.append(body);
                    tx_append_with_cipher(c, cidx, g_tx_hdr);
                } else {
                    tx_append_raw(c, g_tx_hdr);
                    tx_append_raw(c, body);
                }
            }
        } else {
            codec::write_i32(g_tx_hdr, (1 + body.len) as i32);
            g_tx_hdr.push(0);
            if cidx >= 0 {
                g_tx_hdr.append(body);
                tx_append_with_cipher(c, cidx, g_tx_hdr);
            } else {
                tx_append_raw(c, g_tx_hdr);
                tx_append_raw(c, body);
            }
        }
        pos = end;
    }
    if !c.tx_error { flush_tx(c); }
}

fn broadcast_play_except(s: Server&, exclude_fd: i64, pkt: const u8[:]) {
    if pkt.len == 0 { return; }
    if g_move_batch_wire.len > 0 { flush_move_batch(s); }
    // Single-pass lazy framing: avoids striding ~176 KiB JavaConn slots twice while
    // preserving immediate flush_tx semantics for single-recipient broadcasts.
    var sent_cnt:      i32  = 0;
    var single_idx:    i64  = -1;
    var framed_ready:  bool = false;
    var shared_thresh: i32  = -2;
    let trace_on = g_damage_trace_enabled;
    for i in s.conns.len {
        let c .= s.conns[i];
        if c.fd < 0 || c.fd == exclude_fd || c.state != ConnState.Play { continue; }
        if !framed_ready {
            shared_thresh = c.compression_threshold;
            if shared_thresh >= 0 {
                frame_compressed_into(g_bcast_framed, pkt, shared_thresh);
            }
            framed_ready = true;
        }
        if c.compression_threshold == shared_thresh {
            if trace_on { damage_trace_frames(c, pkt); }
            if shared_thresh >= 0 {
                tx_append(c, g_bcast_framed);
            } else {
                tx_append(c, pkt);
            }
            if sent_cnt == 0 { single_idx = i; }
            sent_cnt++;
        } else {
            send_conn(c, pkt);
            sent_cnt += 2;
        }
    }
    if sent_cnt == 1 && single_idx >= 0 && single_idx < s.conns.len {
        flush_tx(s.conns[single_idx]);
    }
}

fn broadcast_play(s: Server&, pkt: const u8[:]) {
    broadcast_play_except(s, -1, pkt);
}

fn broadcast_play_dim(s: Server&, pmgr: player::Manager&, dim: i32, pkt: const u8[:]) {
    if pkt.len == 0 { return; }
    if g_move_batch_wire.len > 0 { flush_move_batch(s); }
    var sent_cnt:      i32  = 0;
    var single_idx:    i64  = -1;
    var framed_ready:  bool = false;
    var shared_thresh: i32  = -2;
    let trace_on = g_damage_trace_enabled;
    for i in s.conns.len {
        let c .= s.conns[i];
        if c.fd < 0 || c.state != ConnState.Play
            || c.player_idx < 0 || c.player_idx >= pmgr.players.len
            || pmgr.players[c.player_idx].dim != dim { continue; }
        if !framed_ready {
            shared_thresh = c.compression_threshold;
            if shared_thresh >= 0 {
                frame_compressed_into(g_bcast_framed, pkt, shared_thresh);
            }
            framed_ready = true;
        }
        if c.compression_threshold == shared_thresh {
            if trace_on { damage_trace_frames(c, pkt); }
            if shared_thresh >= 0 {
                tx_append(c, g_bcast_framed);
            } else {
                tx_append(c, pkt);
            }
            if sent_cnt == 0 { single_idx = i; }
            sent_cnt++;
        } else {
            send_conn(c, pkt);
            sent_cnt += 2;
        }
    }
    if sent_cnt == 1 && single_idx >= 0 && single_idx < s.conns.len {
        flush_tx(s.conns[single_idx]);
    }
}

fn broadcast_play_except_dim(s: Server&, pmgr: player::Manager&, dim: i32, exclude_fd: i64, pkt: const u8[:]) {
    if pkt.len == 0 { return; }
    if g_move_batch_wire.len > 0 { flush_move_batch(s); }
    var sent_cnt:      i32  = 0;
    var single_idx:    i64  = -1;
    var framed_ready:  bool = false;
    var shared_thresh: i32  = -2;
    let trace_on = g_damage_trace_enabled;
    for i in s.conns.len {
        let c .= s.conns[i];
        if c.fd < 0 || c.fd == exclude_fd || c.state != ConnState.Play
            || c.player_idx < 0 || c.player_idx >= pmgr.players.len
            || pmgr.players[c.player_idx].dim != dim { continue; }
        if !framed_ready {
            shared_thresh = c.compression_threshold;
            if shared_thresh >= 0 {
                frame_compressed_into(g_bcast_framed, pkt, shared_thresh);
            }
            framed_ready = true;
        }
        if c.compression_threshold == shared_thresh {
            if trace_on { damage_trace_frames(c, pkt); }
            if shared_thresh >= 0 {
                tx_append(c, g_bcast_framed);
            } else {
                tx_append(c, pkt);
            }
            if sent_cnt == 0 { single_idx = i; }
            sent_cnt++;
        } else {
            send_conn(c, pkt);
            sent_cnt += 2;
        }
    }
    if sent_cnt == 1 && single_idx >= 0 && single_idx < s.conns.len {
        flush_tx(s.conns[single_idx]);
    }
}

// Use the existing global Java player tracking model, with recipient order
// preserved for each individual packet rather than batching per recipient.
fn send_observers_then_owner(s: Server&, entity_id: i32, pkt: const u8[:]) {
    if pkt.len == 0 { return; }
    if g_move_batch_wire.len > 0 { flush_move_batch(s); }
    var owner_idx:     i64 = -1;
    var obs_cnt:       i32 = 0;
    var shared_thresh: i32 = -1;
    for i in s.conns.len {
        if s.conns[i].fd >= 0 && s.conns[i].state == ConnState.Play {
            if s.conns[i].entity_id == entity_id {
                owner_idx = i;
            } else {
                if obs_cnt == 0 {
                    shared_thresh = s.conns[i].compression_threshold;
                }
                obs_cnt++;
            }
        }
    }
    if obs_cnt >= 2 && shared_thresh >= 0 {
        frame_compressed_into(g_bcast_framed, pkt, shared_thresh);
        for i in s.conns.len {
            if i == owner_idx { continue; }
            let c .= s.conns[i];
            if c.fd >= 0 && c.state == ConnState.Play {
                if c.compression_threshold == shared_thresh {
                    if g_damage_trace_enabled { damage_trace_frames(c, pkt); }
                    tx_append(c, g_bcast_framed);
                } else {
                    send_conn(c, pkt);
                }
            }
        }
        if owner_idx >= 0 && owner_idx < s.conns.len {
            let oc .= s.conns[owner_idx];
            if oc.compression_threshold == shared_thresh {
                if g_damage_trace_enabled { damage_trace_frames(oc, pkt); }
                tx_append(oc, g_bcast_framed);
            } else {
                send_conn(oc, pkt);
            }
        }
        return;
    }
    if obs_cnt >= 2 && shared_thresh < 0 {
        for i in s.conns.len {
            if i == owner_idx { continue; }
            let c .= s.conns[i];
            if c.fd >= 0 && c.state == ConnState.Play {
                if c.compression_threshold < 0 {
                    if g_damage_trace_enabled { damage_trace_frames(c, pkt); }
                    tx_append(c, pkt);
                } else {
                    send_conn(c, pkt);
                }
            }
        }
        if owner_idx >= 0 && owner_idx < s.conns.len {
            let oc .= s.conns[owner_idx];
            if oc.compression_threshold < 0 {
                if g_damage_trace_enabled { damage_trace_frames(oc, pkt); }
                tx_append(oc, pkt);
            } else {
                send_conn(oc, pkt);
            }
        }
        return;
    }
    if obs_cnt > 0 {
        for i in s.conns.len {
            if i == owner_idx { continue; }
            let c .= s.conns[i];
            if c.fd >= 0 && c.state == ConnState.Play {
                send_conn(c, pkt);
            }
        }
    }
    if owner_idx >= 0 && owner_idx < s.conns.len {
        send_conn(s.conns[owner_idx], pkt);
    }
}

fn send_observers_then_owner_dim(s: Server&, pmgr: player::Manager&, dim: i32, entity_id: i32, pkt: const u8[:]) {
    if pkt.len == 0 { return; }
    if g_move_batch_wire.len > 0 { flush_move_batch(s); }
    var owner_idx:     i64  = -1;
    var obs_cnt:       i32  = 0;
    var single_idx:    i64  = -1;
    var framed_ready:  bool = false;
    var shared_thresh: i32  = -2;
    let trace_on = g_damage_trace_enabled;
    for i in s.conns.len {
        let c .= s.conns[i];
        if c.fd < 0 || c.state != ConnState.Play { continue; }
        if c.entity_id == entity_id {
            owner_idx = i;
            continue;
        }
        if c.player_idx < 0 || c.player_idx >= pmgr.players.len
            || pmgr.players[c.player_idx].dim != dim { continue; }
        if !framed_ready {
            shared_thresh = c.compression_threshold;
            if shared_thresh >= 0 {
                frame_compressed_into(g_bcast_framed, pkt, shared_thresh);
            }
            framed_ready = true;
        }
        if c.compression_threshold == shared_thresh {
            if trace_on { damage_trace_frames(c, pkt); }
            if shared_thresh >= 0 {
                tx_append(c, g_bcast_framed);
            } else {
                tx_append(c, pkt);
            }
            if obs_cnt == 0 { single_idx = i; }
            obs_cnt++;
        } else {
            send_conn(c, pkt);
            obs_cnt += 2;
        }
    }
    if obs_cnt == 1 && single_idx >= 0 && single_idx < s.conns.len {
        flush_tx(s.conns[single_idx]);
    }
    if owner_idx >= 0 && owner_idx < s.conns.len {
        let oc .= s.conns[owner_idx];
        if framed_ready && oc.compression_threshold == shared_thresh {
            if trace_on { damage_trace_frames(oc, pkt); }
            if shared_thresh >= 0 {
                tx_append(oc, g_bcast_framed);
            } else {
                tx_append(oc, pkt);
            }
            flush_tx(oc);
        } else {
            send_conn(oc, pkt);
        }
    }
}

// Broadcast a pre-encoded packet to all Play players within radius_sq of (x, y, z),
// optionally excluding exclude_entity_id (< 0 to include all). Pre-frames once when
// >= 2 nearby recipients share a compression threshold to avoid O(N) re-encoding.
fn broadcast_play_nearby(
    s:                 Server&,
    pmgr:              player::Manager&,
    exclude_entity_id: i32,
    x:                 f64,
    y:                 f64,
    z:                 f64,
    radius_sq:         f64,
    pkt:               const u8[:],
) {
    if pkt.len == 0 || !is_finite(x) || !is_finite(y) || !is_finite(z) || !is_finite(radius_sq) || radius_sq <= 0.0 { return; }
    var sent_cnt:      i32  = 0;
    var single_idx:    i64  = -1;
    var framed_ready:  bool = false;
    var shared_thresh: i32  = -2;
    let trace_on = g_damage_trace_enabled;
    for i in s.conns.len {
        let c .= s.conns[i];
        if c.fd < 0 || c.state != ConnState.Play
            || (exclude_entity_id >= 0 && c.entity_id == exclude_entity_id)
            || c.player_idx < 0 || c.player_idx >= pmgr.players.len { continue; }
        let viewer .= pmgr.players[c.player_idx];
        if !is_finite(viewer.x) || !is_finite(viewer.y) || !is_finite(viewer.z) { continue; }
        let dx = viewer.x - x;
        let dy = viewer.y - y;
        let dz = viewer.z - z;
        if !(dx * dx + dy * dy + dz * dz < radius_sq) { continue; }
        if !framed_ready {
            shared_thresh = c.compression_threshold;
            if shared_thresh >= 0 {
                frame_compressed_into(g_bcast_framed, pkt, shared_thresh);
            }
            framed_ready = true;
        }
        if c.compression_threshold == shared_thresh {
            if trace_on { damage_trace_frames(c, pkt); }
            if shared_thresh >= 0 {
                tx_append(c, g_bcast_framed);
            } else {
                tx_append(c, pkt);
            }
            if sent_cnt == 0 { single_idx = i; }
            sent_cnt++;
        } else {
            send_conn(c, pkt);
            sent_cnt += 2;
        }
    }
    if sent_cnt == 1 && single_idx >= 0 && single_idx < s.conns.len {
        flush_tx(s.conns[single_idx]);
    }
}

// Broadcast a pre-encoded packet to all Play players in `dim` within radius_sq of (x, y, z),
// optionally excluding exclude_entity_id (< 0 to include all). Pre-frames once when
// >= 2 nearby recipients share a compression threshold to avoid O(N) re-encoding.
fn broadcast_play_nearby_dim(
    s:                 Server&,
    pmgr:              player::Manager&,
    dim:               i32,
    exclude_entity_id: i32,
    x:                 f64,
    y:                 f64,
    z:                 f64,
    radius_sq:         f64,
    pkt:               const u8[:],
) {
    if pkt.len == 0 || !is_finite(x) || !is_finite(y) || !is_finite(z) || !is_finite(radius_sq) || radius_sq <= 0.0 { return; }
    var sent_cnt:      i32  = 0;
    var single_idx:    i64  = -1;
    var framed_ready:  bool = false;
    var shared_thresh: i32  = -2;
    let trace_on = g_damage_trace_enabled;
    for i in s.conns.len {
        let c .= s.conns[i];
        if c.fd < 0 || c.state != ConnState.Play
            || (exclude_entity_id >= 0 && c.entity_id == exclude_entity_id)
            || c.player_idx < 0 || c.player_idx >= pmgr.players.len { continue; }
        let viewer .= pmgr.players[c.player_idx];
        if viewer.dim != dim { continue; }
        if !is_finite(viewer.x) || !is_finite(viewer.y) || !is_finite(viewer.z) { continue; }
        let dx = viewer.x - x;
        let dy = viewer.y - y;
        let dz = viewer.z - z;
        if !(dx * dx + dy * dy + dz * dz < radius_sq) { continue; }
        if !framed_ready {
            shared_thresh = c.compression_threshold;
            if shared_thresh >= 0 {
                frame_compressed_into(g_bcast_framed, pkt, shared_thresh);
            }
            framed_ready = true;
        }
        if c.compression_threshold == shared_thresh {
            if trace_on { damage_trace_frames(c, pkt); }
            if shared_thresh >= 0 {
                tx_append(c, g_bcast_framed);
            } else {
                tx_append(c, pkt);
            }
            if sent_cnt == 0 { single_idx = i; }
            sent_cnt++;
        } else {
            send_conn(c, pkt);
            sent_cnt += 2;
        }
    }
    if sent_cnt == 1 && single_idx >= 0 && single_idx < s.conns.len {
        flush_tx(s.conns[single_idx]);
    }
}

fn send_owner(s: Server&, entity_id: i32, pkt: const u8[:]) {
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play && c.entity_id == entity_id {
            send_conn(c, pkt);
            return;
        }
    }
}

fn send_observers_only(s: Server&, entity_id: i32, pkt: const u8[:]) {
    var owner_fd: i64 = -1;
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play && c.entity_id == entity_id {
            owner_fd = c.fd;
            break;
        }
    }
    if owner_fd >= 0 { broadcast_play_except(s, owner_fd, pkt); }
    else { broadcast_play(s, pkt); }
}

fn send_observers_only_dim(s: Server&, pmgr: player::Manager&, dim: i32, entity_id: i32, pkt: const u8[:]) {
    var owner_fd: i64 = -1;
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play && c.entity_id == entity_id {
            owner_fd = c.fd;
            break;
        }
    }
    if owner_fd >= 0 { broadcast_play_except_dim(s, pmgr, dim, owner_fd, pkt); }
    else { broadcast_play_dim(s, pmgr, dim, pkt); }
}
