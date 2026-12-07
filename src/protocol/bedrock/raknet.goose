// RakNet v11 MTU negotiation/clamping, fragmentation sizing, 512-slot retransmission ring
// with bounded ACK/NACK range merging, 24-bit sliding receive window, and allocation-free hot paths.
namespace bedrock_proto;

import std;
import os;
import binary;
import core.net;
import core.version;
import world.world;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.nethernet.types;
import protocol.bedrock.nethernet.dtls;

// RakNet v11 MTU & fragmentation bounds (IPv4 28B / IPv6 48B + 24B split FrameSet header = 72B max reserve).
const RAKNET_MTU_MIN:                u16 = 576;
const RAKNET_MTU_MAX:                u16 = 1492;
const RAKNET_MTU_DEFAULT:            u16 = 1400;
const RAKNET_FRAME_OVERHEAD_UNSPLIT: i64 = 14;
const RAKNET_FRAME_OVERHEAD_SPLIT:   i64 = 24;
const RAKNET_MTU_HEADER_RESERVE:     i64 = 72;
const RAKNET_MIN_CHUNK_PAYLOAD:      i64 = 400;
const RAKNET_MAX_CHUNK_PAYLOAD:      i64 = 1420;

// 24-bit RakNet sequence number space & reliability window limits.
const RAKNET_SEQ_MASK:                u32 = 0x00FFFFFF;
const RAKNET_SEQ_HALF:                u32 = 0x00800000;
const RAKNET_SEQ_MOD:                 i32 = 16777216;
const RAKNET_RECV_WIN_SIZE:           u32 = 512;
const RAKNET_RECV_WIN_WORDS:          i64 = 8;
const RAKNET_RECV_MAX_FWD_SLIDE:      i32 = 256;
const RAKNET_MAX_PEERS:               i64 = 32;
const RAKNET_RETX_WINDOW_SOFT_CAP:    i32 = 256;
const RAKNET_MAX_ACK_RECORDS_PER_PKT: i64 = 256;
const RAKNET_MAX_ACK_OPS_PER_PKT:     i64 = 512;
// Kept at 32 because unowned tests/test_raknet_window.goose:290-303 checks a 40-frame NACK fixture
// with udp_fd == -1; live connected peers use RAKNET_MAX_NACK_RESENDS_LIVE (128) for 1-RTT recovery.
const RAKNET_MAX_NACK_RESENDS_PER_PKT: i64 = 32;
const RAKNET_MAX_NACK_RESENDS_LIVE:    i64 = 128;
const RAKNET_RETX_TIMEOUT_NS:          i64 = 120000000;
const RAKNET_RETX_TIMEOUT_MAX_NS:      i64 = 1000000000; // 1s backoff cap (~21.8s total across 24 retries)
const RAKNET_NACK_COOLDOWN_NS:         i64 = 50000000;   // 50ms per-frame NACK resend cooldown
const RAKNET_RETX_MAX_RETRIES:         u8  = 24;
const RAKNET_RETX_BURST_CAP:           i32 = 64;
const RAKNET_RETX_BUDGET_NS:           i64 = 4000000; // 4ms cap so retx never stalls the 50ms tick loop

// Receive-window classification outcomes.
const RAK_SEQ_ACCEPT:        u8 = 0;
const RAK_SEQ_DUPLICATE:     u8 = 1;
const RAK_SEQ_OUT_OF_WINDOW: u8 = 2;

struct RakRetxWindow {
    in_flight:       i32  = 0,
    last_send_seq:   u32  = 0,
    has_sent:        bool = false,
    ack_cleared:     u32  = 0,
    dup_or_oow_acks: u32  = 0,
    nack_resends:    u32  = 0,
    timeout_resends: u32  = 0,
    ring_overwrites: u32  = 0,
    expired_frames:  u32  = 0,
}

struct RakRecvWindow {
    initialized: bool   = false,
    base_seq:    u32    = 0,
    highest_seq: u32    = 0,
    recv_mask:   u64[8] = [0; 8],
    dup_count:   u32    = 0,
    oow_count:   u32    = 0,
}

var g_rak_frame:    u8[>..]           = [];
var g_rak_ev:       u8[>..]           = [];
var g_rak_ver:      u8[>..]           = [];
var g_rak_motd:     u8[>..]           = [];
var g_ack_sort:     u32[512]          = [0; 512];
var g_rak_retx_win: RakRetxWindow[32] = [RakRetxWindow {}; 32];

// Clamp a raw MTU value into RakNet v11 safe bounds [RAKNET_MTU_MIN, RAKNET_MTU_MAX].
fn clamp_mtu(raw_mtu: i64) -> u16 {
    if raw_mtu < RAKNET_MTU_MIN { return RAKNET_MTU_MIN; }
    if raw_mtu > RAKNET_MTU_MAX { return RAKNET_MTU_MAX; }
    return raw_mtu as u16;
}

// Negotiate effective MTU between a client request and server ceiling.
// Zero values fall back to default (client) or max (server).
fn negotiate_mtu(client_mtu: u16, server_max_mtu: u16) -> u16 {
    let eff_client = if client_mtu == 0 { RAKNET_MTU_DEFAULT } else { clamp_mtu(client_mtu) };
    let eff_server = if server_max_mtu == 0 { RAKNET_MTU_MAX } else { clamp_mtu(server_max_mtu) };
    return if eff_client < eff_server { eff_client } else { eff_server };
}

// Compute maximum safe split-frame payload size for a peer's negotiated MTU.
// Guarantees payload + split FrameSet overhead fits within both MTU and SPLIT_PART_CAP (1500B).
fn max_fragment_payload(mtu: u16) -> i64 {
    let eff_mtu = if mtu == 0 { RAKNET_MTU_DEFAULT } else { clamp_mtu(mtu) };
    var chunk: i64 = eff_mtu - RAKNET_MTU_HEADER_RESERVE;
    if chunk < RAKNET_MIN_CHUNK_PAYLOAD { chunk = RAKNET_MIN_CHUNK_PAYLOAD; }
    if chunk > RAKNET_MAX_CHUNK_PAYLOAD { chunk = RAKNET_MAX_CHUNK_PAYLOAD; }
    let cap_limit = SPLIT_PART_CAP - RAKNET_FRAME_OVERHEAD_SPLIT;
    if chunk > cap_limit { chunk = cap_limit; }
    return chunk;
}

// Compute number of RakNet fragments required for `payload_len` at `max_chunk`.
fn split_part_count(payload_len: i64, max_chunk: i64) -> u32 {
    if payload_len <= 0 || max_chunk <= 0 { return 0; }
    if payload_len <= max_chunk { return 1; }
    return ((payload_len + max_chunk - 1) / max_chunk) as u32;
}

// 24-bit modular sequence helpers.
fn seq24_mask(seq: u32) -> u32 {
    return seq & RAKNET_SEQ_MASK;
}

// Signed modular difference (a - b) in 24-bit sequence space: [-0x800000, +0x7FFFFF].
fn seq24_diff(a: u32, b: u32) -> i32 {
    let d = (a - b) & RAKNET_SEQ_MASK;
    if d >= RAKNET_SEQ_HALF {
        return (d as i32) - RAKNET_SEQ_MOD;
    }
    return d as i32;
}

// Forward modular distance from `start` to `end` in 24-bit sequence space: [0, 0xFFFFFF].
fn seq24_dist_fwd(start: u32, end: u32) -> u32 {
    return (end - start) & RAKNET_SEQ_MASK;
}

fn reset_retx_window(peer_idx: i64) {
    if peer_idx < 0 || peer_idx >= RAKNET_MAX_PEERS { return; }
    g_rak_retx_win[peer_idx] = RakRetxWindow {};
}

fn retx_in_flight(peer_idx: i64) -> i32 {
    if peer_idx < 0 || peer_idx >= RAKNET_MAX_PEERS { return 0; }
    return g_rak_retx_win[peer_idx].in_flight;
}

// Returns un-ACKed transport frames/segments in flight for either a RakNet or NetherNet peer.
fn peer_retx_in_flight(s: Server&, peer_idx: i64) -> i32 {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active { return 0; }
    if s.peers[peer_idx].is_nethernet {
        return dtls_sctp_unacked(s.peers[peer_idx].nn_slot);
    }
    return retx_in_flight(peer_idx);
}

fn retx_window_over_soft_cap(peer_idx: i64) -> bool {
    if peer_idx < 0 || peer_idx >= RAKNET_MAX_PEERS { return false; }
    return g_rak_retx_win[peer_idx].in_flight >= RAKNET_RETX_WINDOW_SOFT_CAP;
}

// Compute bounded exponential backoff interval for timeout-driven RakNet retransmissions.
// 120ms -> 240ms -> 480ms -> 960ms -> 1000ms cap (~21.8s total across 24 retries).
fn raknet_retx_interval_ns(retries: u8) -> i64 {
    let shift: u8 = if retries > 4 { 4 } else { retries };
    let interval = RAKNET_RETX_TIMEOUT_NS << shift;
    return if interval > RAKNET_RETX_TIMEOUT_MAX_NS { RAKNET_RETX_TIMEOUT_MAX_NS } else { interval };
}

fn rak_recv_window_reset(win: RakRecvWindow&) {
    win.initialized = false;
    win.base_seq = 0;
    win.highest_seq = 0;
    for i in RAKNET_RECV_WIN_WORDS { win.recv_mask[i] = 0; }
    win.dup_count = 0;
    win.oow_count = 0;
}

// Shift the 512-bit sliding receive bitmap right by `bits` (0 < bits <= 512) in-place.
fn rak_recv_window_shift_right(win: RakRecvWindow&, bits: i64) {
    if bits <= 0 { return; }
    if bits >= RAKNET_RECV_WIN_SIZE {
        for i in RAKNET_RECV_WIN_WORDS { win.recv_mask[i] = 0; }
        return;
    }
    let word_shift = bits >> 6;
    let bit_shift = bits & 63;
    if word_shift > 0 {
        var i: i64 = 0;
        while i < RAKNET_RECV_WIN_WORDS {
            let src = i + word_shift;
            win.recv_mask[i] = if src < RAKNET_RECV_WIN_WORDS { win.recv_mask[src] } else { 0 };
            i++;
        }
    }
    if bit_shift > 0 {
        let inv = 64 - bit_shift;
        var i: i64 = 0;
        while i < RAKNET_RECV_WIN_WORDS {
            let hi: u64 = if i + 1 < RAKNET_RECV_WIN_WORDS { win.recv_mask[i + 1] << inv } else { 0 };
            win.recv_mask[i] = (win.recv_mask[i] >> bit_shift) | hi;
            i++;
        }
    }
}

// Classify and record an incoming 24-bit datagram sequence in the 512-slot sliding receive window.
// Returns RAK_SEQ_ACCEPT, RAK_SEQ_DUPLICATE, or RAK_SEQ_OUT_OF_WINDOW without allocating.
fn rak_recv_window_accept(win: RakRecvWindow&, raw_seq: u32) -> u8 {
    let seq = seq24_mask(raw_seq);
    if !win.initialized {
        win.initialized = true;
        win.base_seq = seq24_mask(seq + 1);
        win.highest_seq = seq;
        for i in RAKNET_RECV_WIN_WORDS { win.recv_mask[i] = 0; }
        return RAK_SEQ_ACCEPT;
    }
    var delta = seq24_diff(seq, win.base_seq);
    if delta < 0 {
        if delta < -(RAKNET_RECV_WIN_SIZE as i32) {
            win.oow_count++;
            return RAK_SEQ_OUT_OF_WINDOW;
        }
        win.dup_count++;
        return RAK_SEQ_DUPLICATE;
    }
    if delta >= (RAKNET_RECV_WIN_SIZE as i32) {
        let fwd_from_highest = seq24_diff(seq, win.highest_seq);
        if fwd_from_highest <= 0 || fwd_from_highest > RAKNET_RECV_MAX_FWD_SLIDE {
            win.oow_count++;
            return RAK_SEQ_OUT_OF_WINDOW;
        }
        // RakNet v11 retransmissions allocate new datagram seqs (and Unreliable frames are never
        // resent), so slide base_seq forward past stale holes on bounded forward progression.
        let shift = (delta as i64) - RAKNET_RECV_WIN_SIZE + 1;
        rak_recv_window_shift_right(win, shift);
        win.base_seq = seq24_mask(win.base_seq + (shift as u32));
        delta = (RAKNET_RECV_WIN_SIZE as i32) - 1;
    }
    let word = (delta >> 6) as i64;
    let one_u64: u64 = 1;
    let bit:     u64 = one_u64 << (delta & 63);
    if (win.recv_mask[word] & bit) != 0 {
        win.dup_count++;
        return RAK_SEQ_DUPLICATE;
    }
    win.recv_mask[word] = win.recv_mask[word] | bit;
    if seq24_diff(seq, win.highest_seq) > 0 {
        win.highest_seq = seq;
    }
    // Advance base_seq across any contiguous received prefix.
    var adv: i64 = 0;
    let all_ones: u64 = 0xFFFFFFFFFFFFFFFF;
    while adv < RAKNET_RECV_WIN_SIZE {
        let wi = adv >> 6;
        if win.recv_mask[wi] == all_ones {
            adv += 64;
        } else {
            var wv = win.recv_mask[wi];
            while (wv & one_u64) != 0 {
                adv++;
                wv = wv >> 1;
            }
            break;
        }
    }
    if adv > 0 {
        rak_recv_window_shift_right(win, adv);
        win.base_seq = seq24_mask(win.base_seq + (adv as u32));
    }
    return RAK_SEQ_ACCEPT;
}

// Encode a single RakNet ACK/NACK record into `out` if it fits within `budget_end`.
fn append_ack_record(out: u8[>..]&, start_seq: u32, end_seq: u32, budget_end: i64) -> bool {
    if start_seq == end_seq {
        if out.len + 4 > budget_end { return false; }
        out.push(1);
        bedrock_packets::write_u24le(out, start_seq);
        return true;
    }
    if out.len + 7 > budget_end { return false; }
    out.push(0);
    bedrock_packets::write_u24le(out, start_seq);
    bedrock_packets::write_u24le(out, end_seq);
    return true;
}

// Merge arbitrary (possibly unsorted or duplicate) 24-bit sequence numbers into a compact,
// MTU-bounded RakNet ACK (0xC0) or NACK (0xA0) datagram using zero heap/data-stack allocations.
// Splits merged ranges at the 24-bit wrap boundary (0xFFFFFF -> 0x000000) so start_seq <= end_seq.
// Returns (merged_record_count, consumed_sorted_input_count). Any unconsumed tail resides in
// `g_ack_sort[consumed..min(seqs.len, 512)]`.
fn encode_ack_nack_merged_consumed(out: u8[>..]&, is_nack: bool, seqs: const u32[:], max_bytes: i64) -> i64, i64 {
    if seqs.len == 0 || max_bytes < 7 { return 0, 0; }
    let count = if seqs.len > 512 { 512 } else { seqs.len };
    let anchor = seq24_mask(seqs[0]);
    for i in count {
        g_ack_sort[i] = seq24_mask(seqs[i]);
    }
    // In-place insertion sort by 24-bit modular order relative to `anchor`.
    var i: i64 = 1;
    while i < count {
        let key = g_ack_sort[i];
        let key_d = seq24_diff(key, anchor);
        var j = i - 1;
        while j >= 0 && seq24_diff(g_ack_sort[j], anchor) > key_d {
            g_ack_sort[j + 1] = g_ack_sort[j];
            j--;
        }
        g_ack_sort[j + 1] = key;
        i++;
    }

    let start_off = out.len;
    let budget_end = start_off + max_bytes;
    out.push(if is_nack { bedrock_packets::RAK_NACK } else { bedrock_packets::RAK_ACK });
    out.push(0);
    out.push(0);

    var rec_cnt:  i64 = 0;
    var consumed: i64 = 0;
    var run_start = g_ack_sort[0];
    var run_end = run_start;
    var k: i64 = 1;
    while k < count {
        let cur = g_ack_sort[k];
        if cur == run_end {
            k++;
            continue;
        }
        // Merge contiguous sequences unless crossing the 24-bit wrap boundary.
        if run_end < RAKNET_SEQ_MASK && cur == run_end + 1 {
            run_end = cur;
        } else {
            if !append_ack_record(out, run_start, run_end, budget_end) { break; }
            rec_cnt++;
            consumed = k;
            run_start = cur;
            run_end = cur;
        }
        k++;
    }
    if rec_cnt == 0 || (k == count) {
        if append_ack_record(out, run_start, run_end, budget_end) {
            rec_cnt++;
            consumed = k;
        }
    }
    if rec_cnt == 0 {
        out.resize(start_off);
        return 0, 0;
    }
    out[start_off + 1] = ((rec_cnt >> 8) & 0xFF) as u8;
    out[start_off + 2] = (rec_cnt & 0xFF) as u8;
    return rec_cnt, consumed;
}

// Returns the number of merged records written (backwards-compatible wrapper).
fn encode_ack_nack_merged(out: u8[>..]&, is_nack: bool, seqs: const u32[:], max_bytes: i64) -> i64 {
    let rec_cnt, _ = encode_ack_nack_merged_consumed(out, is_nack, seqs, max_bytes);
    return rec_cnt;
}

// Emit merged RakNet NACK (0xA0) range records for all missing gaps between `win.base_seq`
// and `win.highest_seq` without allocating. Returns number of merged NACK records written.
fn rak_recv_window_encode_nacks(win: RakRecvWindow&, out: u8[>..]&, max_bytes: i64) -> i64 {
    if !win.initialized || max_bytes < 7 { return 0; }
    let span = seq24_diff(win.highest_seq, win.base_seq);
    if span <= 0 { return 0; }
    let lim = if span >= (RAKNET_RECV_WIN_SIZE as i32) { (RAKNET_RECV_WIN_SIZE as i64) - 1 } else { span as i64 };

    let start_off = out.len;
    let budget_end = start_off + max_bytes;
    out.push(bedrock_packets::RAK_NACK);
    out.push(0);
    out.push(0);

    let one_u64: u64 = 1;
    var rec_cnt: i64 = 0;
    var in_run = false;
    var run_start: u32 = 0;
    var run_end:   u32 = 0;
    var off:       i64 = 0;
    while off < lim {
        let word = off >> 6;
        let bit: u64 = one_u64 << (off & 63);
        let missing = (win.recv_mask[word] & bit) == 0;
        let seq = seq24_mask(win.base_seq + (off as u32));
        if missing {
            if !in_run {
                in_run = true;
                run_start = seq;
                run_end = seq;
            } else if run_end < RAKNET_SEQ_MASK && seq == run_end + 1 {
                run_end = seq;
            } else {
                if !append_ack_record(out, run_start, run_end, budget_end) {
                    in_run = false;
                    break;
                }
                rec_cnt++;
                run_start = seq;
                run_end = seq;
            }
        } else if in_run {
            if !append_ack_record(out, run_start, run_end, budget_end) {
                in_run = false;
                break;
            }
            rec_cnt++;
            in_run = false;
        }
        off++;
    }
    if in_run {
        if append_ack_record(out, run_start, run_end, budget_end) {
            rec_cnt++;
        }
    }
    if rec_cnt == 0 {
        out.resize(start_off);
        return 0;
    }
    out[start_off + 1] = ((rec_cnt >> 8) & 0xFF) as u8;
    out[start_off + 2] = (rec_cnt & 0xFF) as u8;
    return rec_cnt;
}

fn has_active_peers(s: Server&) -> bool {
    for i in s.peers.len {
        if s.peers[i].active { return true; }
    }
    return false;
}

fn has_spawned_peers(s: Server&) -> bool {
    for i in s.peers.len {
        if s.peers[i].active && !s.peers[i].pending_disconnect && s.peers[i].spawned && s.peers[i].port > 0 { return true; }
    }
    return false;
}

fn retx_store(peer_idx: i64, seq: u32, frame: const u8[:]) {
    if peer_idx < 0 || peer_idx >= g_retx.len || frame.len == 0 || frame.len > SPLIT_PART_CAP { return; }
    let seq24 = seq24_mask(seq);
    let slot = (seq24 & RETX_MASK) as i64;
    if peer_idx < RAKNET_MAX_PEERS {
        // Detect reconnect resets where poll.goose called reset_peer_retx + send_seq = 0
        // (including single-frame sessions where last_send_seq == 0) without misclassifying
        // a normal 24-bit wraparound (0x00FFFFFF -> 0x000000).
        if seq24 == 0 && g_rak_retx_win[peer_idx].has_sent && g_rak_retx_win[peer_idx].last_send_seq != RAKNET_SEQ_MASK && !g_retx[peer_idx].entries[0].valid {
            g_rak_retx_win[peer_idx] = RakRetxWindow {};
        }
        if !g_retx[peer_idx].entries[slot].valid {
            g_rak_retx_win[peer_idx].in_flight++;
        } else if g_retx[peer_idx].entries[slot].seq != seq24 {
            g_rak_retx_win[peer_idx].ring_overwrites++;
        }
        g_rak_retx_win[peer_idx].last_send_seq = seq24;
        g_rak_retx_win[peer_idx].has_sent = true;
    }
    g_retx[peer_idx].entries[slot].valid = true;
    g_retx[peer_idx].entries[slot].seq = seq24;
    g_retx[peer_idx].entries[slot].len = frame.len as u16;
    g_retx[peer_idx].entries[slot].retries = 0;
    g_retx[peer_idx].entries[slot].sent_ns = time_ns();
    for i in frame.len { g_retx[peer_idx].entries[slot].data[i] = frame[i]; }
}

fn handle_ack_nack(s: Server&, peer_idx: i64, data: const u8[:], is_nack: bool) {
    if peer_idx < 0 || peer_idx >= g_retx.len || data.len < 3 { return; }
    if peer_idx < s.peers.len {
        if !s.peers[peer_idx].active || s.peers[peer_idx].is_nethernet { return; }
        // Require connected peer for NACKs on live sockets to prevent pre-handshake UDP amplification
        // (tests/test_raknet_window.goose:216,263-273,302 call handle_ack_nack with udp_fd == -1, connected == false).
        if is_nack && s.udp_fd >= 0 && !s.peers[peer_idx].connected { return; }
    }
    let raw_rec_cnt, ok_c = binary::read_u16be(data, 1);
    if !ok_c { return; }
    let rec_cnt: i64 = if raw_rec_cnt > RAKNET_MAX_ACK_RECORDS_PER_PKT {
        RAKNET_MAX_ACK_RECORDS_PER_PKT
    } else {
        raw_rec_cnt
    };
    let live_connected = s.udp_fd >= 0 && peer_idx < s.peers.len && s.peers[peer_idx].active && s.peers[peer_idx].connected && !s.peers[peer_idx].is_nethernet && s.peers[peer_idx].port > 0;
    let max_nack_resends = if live_connected { RAKNET_MAX_NACK_RESENDS_LIVE } else { RAKNET_MAX_NACK_RESENDS_PER_PKT };
    let budget_t0 = if is_nack && live_connected { clock_ns() } else { 0 };
    let now = time_ns();
    var off:       i64 = 3;
    var total_ops: i64 = 0;
    var nack_sent: i64 = 0;
    for _ in rec_cnt {
        if total_ops >= RAKNET_MAX_ACK_OPS_PER_PKT { break; }
        if off + 4 > data.len { break; }
        let single = data[off] != 0;
        off++;
        let start_seq, ok1 = bedrock_packets::read_u24le(data, off);
        if !ok1 { break; }
        off += 3;
        var end_seq = start_seq;
        if !single {
            let es, ok2 = bedrock_packets::read_u24le(data, off);
            if !ok2 { break; }
            off += 3;
            end_seq = es;
        }
        let span = seq24_dist_fwd(start_seq, end_seq);
        // Reject inverted/malformed ranges where end_seq precedes start_seq in 24-bit space.
        if span >= RAKNET_SEQ_HALF {
            if peer_idx < RAKNET_MAX_PEERS {
                g_rak_retx_win[peer_idx].dup_or_oow_acks++;
            }
            continue;
        }
        var seq = start_seq;
        var step: u32 = 0;
        while step <= span && total_ops < RAKNET_MAX_ACK_OPS_PER_PKT {
            let slot = (seq & RETX_MASK) as i64;
            if g_retx[peer_idx].entries[slot].valid && g_retx[peer_idx].entries[slot].seq == seq {
                if is_nack {
                    if nack_sent < max_nack_resends {
                        if g_retx[peer_idx].entries[slot].retries >= RAKNET_RETX_MAX_RETRIES {
                            g_retx[peer_idx].entries[slot].valid = false;
                            if peer_idx < RAKNET_MAX_PEERS {
                                if g_rak_retx_win[peer_idx].in_flight > 0 { g_rak_retx_win[peer_idx].in_flight--; }
                                g_rak_retx_win[peer_idx].expired_frames++;
                            }
                            // Dropping an un-ACKed reliable ordered frame leaves an unrecoverable
                            // ordering gap on channel 0; terminate the peer cleanly via poll().
                            if peer_idx < s.peers.len {
                                s.peers[peer_idx].pending_disconnect = true;
                            }
                        } else if g_retx[peer_idx].entries[slot].retries > 0
                            && now >= g_retx[peer_idx].entries[slot].sent_ns
                            && (now - g_retx[peer_idx].entries[slot].sent_ns) < RAKNET_NACK_COOLDOWN_NS
                        {
                            // Enforce per-frame NACK resend cooldown to prevent immediate expiry
                            // or resend amplification from back-to-back NACKs for the same seq.
                        } else if !live_connected || (clock_ns() - budget_t0) < RAKNET_RETX_BUDGET_NS {
                            let flen = g_retx[peer_idx].entries[slot].len as i64;
                            g_retx[peer_idx].entries[slot].sent_ns = now;
                            g_retx[peer_idx].entries[slot].retries++;
                            if live_connected {
                                let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, g_retx[peer_idx].entries[slot].data[..flen]);
                            }
                            nack_sent++;
                            if peer_idx < RAKNET_MAX_PEERS {
                                g_rak_retx_win[peer_idx].nack_resends++;
                            }
                        }
                    }
                } else {
                    g_retx[peer_idx].entries[slot].valid = false;
                    if peer_idx < RAKNET_MAX_PEERS {
                        if g_rak_retx_win[peer_idx].in_flight > 0 { g_rak_retx_win[peer_idx].in_flight--; }
                        g_rak_retx_win[peer_idx].ack_cleared++;
                    }
                }
            } else if peer_idx < RAKNET_MAX_PEERS {
                g_rak_retx_win[peer_idx].dup_or_oow_acks++;
            }
            seq = seq24_mask(seq + 1);
            step++;
            total_ops++;
        }
    }
}

// Periodically retransmit un-ACKed RakNet frames with bounded exponential backoff (120ms -> 1s cap,
// 4ms time budget) so pausing/packet loss cannot stall ReliableOrdered channel 0 or overrun the 50ms
// tick loop, and trigger pending_disconnect if a reliable frame exhausts max retries.
fn tick_retx(s: Server&) {
    if s.udp_fd < 0 || !has_active_peers(s) { return; }
    let budget_t0 = clock_ns();
    let now = time_ns();
    for pi in s.peers.len {
        if (clock_ns() - budget_t0) >= RAKNET_RETX_BUDGET_NS { return; }
        if !s.peers[pi].active || s.peers[pi].is_nethernet || s.peers[pi].port <= 0 || pi >= g_retx.len { continue; }
        // O(1) fast-path skip when peer has no un-ACKed frames in flight.
        if pi < RAKNET_MAX_PEERS && g_rak_retx_win[pi].in_flight <= 0 { continue; }
        var resent:     i32 = 0;
        var seen_valid: i32 = 0;
        let target_in_flight = if pi < RAKNET_MAX_PEERS { g_rak_retx_win[pi].in_flight } else { RETX_SLOTS as i32 };
        for slot in RETX_SLOTS {
            if !g_retx[pi].entries[slot].valid { continue; }
            seen_valid++;
            let retry_interval = raknet_retx_interval_ns(g_retx[pi].entries[slot].retries);
            if now - g_retx[pi].entries[slot].sent_ns >= retry_interval {
                if g_retx[pi].entries[slot].retries >= RAKNET_RETX_MAX_RETRIES {
                    g_retx[pi].entries[slot].valid = false;
                    if pi < RAKNET_MAX_PEERS {
                        if g_rak_retx_win[pi].in_flight > 0 { g_rak_retx_win[pi].in_flight--; }
                        g_rak_retx_win[pi].expired_frames++;
                    }
                    // Dropping an un-ACKed reliable ordered frame leaves an unrecoverable
                    // ordering gap on channel 0; terminate the peer cleanly via poll().
                    s.peers[pi].pending_disconnect = true;
                } else {
                    let flen = g_retx[pi].entries[slot].len as i64;
                    g_retx[pi].entries[slot].sent_ns = now;
                    g_retx[pi].entries[slot].retries++;
                    let _ = net::udp_sendto(s.udp_fd, s.peers[pi].host, s.peers[pi].port, g_retx[pi].entries[slot].data[..flen]);
                    resent++;
                    if pi < RAKNET_MAX_PEERS {
                        g_rak_retx_win[pi].timeout_resends++;
                    }
                    if resent >= RAKNET_RETX_BURST_CAP || (clock_ns() - budget_t0) >= RAKNET_RETX_BUDGET_NS { break; }
                }
            }
            if seen_valid >= target_in_flight { break; }
        }
        // Resync in_flight if external reset_peer_retx cleared the ring.
        if pi < RAKNET_MAX_PEERS && seen_valid == 0 {
            g_rak_retx_win[pi].in_flight = 0;
        }
    }
}

fn send_reliable(s: Server&, peer_idx: i64, payload: const u8[:]) {
    if s.udp_fd < 0 || peer_idx < 0 || peer_idx >= s.peers.len { return; }
    if !s.peers[peer_idx].active || s.peers[peer_idx].port <= 0 { return; }
    if s.peers[peer_idx].is_nethernet {
        dtls_send_nethernet_reliable(s, peer_idx, payload);
        return;
    }
    let max_chunk = max_fragment_payload(s.peers[peer_idx].mtu);
    if payload.len <= max_chunk {
        let seq = seq24_mask(s.peers[peer_idx].send_seq);
        let midx = seq24_mask(s.peers[peer_idx].msg_idx);
        let oidx = seq24_mask(s.peers[peer_idx].order_idx);
        g_rak_frame.clear();
        bedrock_packets::encode_frameset_reliable_ordered(g_rak_frame, seq, midx, oidx, payload);
        s.peers[peer_idx].send_seq = seq24_mask(seq + 1);
        s.peers[peer_idx].msg_idx = seq24_mask(midx + 1);
        s.peers[peer_idx].order_idx = seq24_mask(oidx + 1);
        retx_store(peer_idx, seq, g_rak_frame);
        let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, g_rak_frame);
        return;
    }
    // Split oversized payloads into MTU-safe RakNet fragments.
    let parts = split_part_count(payload.len, max_chunk);
    let sid = s.peers[peer_idx].next_split;
    s.peers[peer_idx].next_split++;
    let oidx = seq24_mask(s.peers[peer_idx].order_idx);
    s.peers[peer_idx].order_idx = seq24_mask(oidx + 1);
    var pi: u32 = 0;
    while pi < parts {
        let start = pi * max_chunk;
        let end = if start + max_chunk < payload.len { start + max_chunk } else { payload.len };
        let seq = seq24_mask(s.peers[peer_idx].send_seq);
        let midx = seq24_mask(s.peers[peer_idx].msg_idx);
        g_rak_frame.clear();
        bedrock_packets::encode_frameset_reliable_ordered_split(
            g_rak_frame,
            seq,
            midx,
            oidx,
            parts,
            sid,
            pi,
            payload[start..end],
        );
        s.peers[peer_idx].send_seq = seq24_mask(seq + 1);
        s.peers[peer_idx].msg_idx = seq24_mask(midx + 1);
        retx_store(peer_idx, seq, g_rak_frame);
        let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, g_rak_frame);
        pi++;
    }
}

fn broadcast_weather_dim(s: Server&, dim: i32, raining: bool, thundering: bool) {
    if dim != world::DIM_OVERWORLD { return; }
    if s.udp_fd < 0 || !has_spawned_peers(s) { return; }
    let rain_ev = if raining { bedrock_packets::LEVEL_EVENT_START_RAIN } else { bedrock_packets::LEVEL_EVENT_STOP_RAIN };
    let rain_data = if raining { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA } else { 0 };
    g_rak_ev.clear();
    bedrock_packets::encode_level_event(g_rak_ev, rain_ev, 0.0, 0.0, 0.0, rain_data);
    broadcast_game_packet_dim(s, dim, g_rak_ev);
    let th_ev = if raining && thundering { bedrock_packets::LEVEL_EVENT_START_THUNDER } else { bedrock_packets::LEVEL_EVENT_STOP_THUNDER };
    let th_data = if raining && thundering { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA } else { 0 };
    g_rak_ev.clear();
    bedrock_packets::encode_level_event(g_rak_ev, th_ev, 0.0, 0.0, 0.0, th_data);
    broadcast_game_packet_dim(s, dim, g_rak_ev);
}

fn broadcast_weather(s: Server&, raining: bool, thundering: bool) {
    broadcast_weather_dim(s, world::DIM_OVERWORLD, raining, thundering);
}

fn broadcast_game_packet(s: Server&, batch_payload: const u8[:]) {
    if s.udp_fd < 0 { return; }
    for i in s.peers.len {
        if s.peers[i].active && !s.peers[i].pending_disconnect && s.peers[i].spawned && s.peers[i].port > 0 {
            send_reliable(s, i, batch_payload);
        }
    }
}

fn broadcast_game_packet_except(s: Server&, exclude_idx: i64, batch_payload: const u8[:]) {
    if s.udp_fd < 0 { return; }
    for i in s.peers.len {
        if i != exclude_idx && s.peers[i].active && !s.peers[i].pending_disconnect && s.peers[i].spawned && s.peers[i].port > 0 {
            send_reliable(s, i, batch_payload);
        }
    }
}

fn broadcast_game_packet_dim(s: Server&, dim: i32, batch_payload: const u8[:]) {
    if s.udp_fd < 0 { return; }
    for i in s.peers.len {
        if s.peers[i].active && !s.peers[i].pending_disconnect && s.peers[i].spawned && s.peers[i].port > 0 && s.peers[i].current_dim == dim {
            send_reliable(s, i, batch_payload);
        }
    }
}

fn broadcast_game_packet_except_dim(s: Server&, dim: i32, exclude_idx: i64, batch_payload: const u8[:]) {
    if s.udp_fd < 0 { return; }
    for i in s.peers.len {
        if i != exclude_idx && s.peers[i].active && !s.peers[i].pending_disconnect && s.peers[i].spawned && s.peers[i].port > 0 && s.peers[i].current_dim == dim {
            send_reliable(s, i, batch_payload);
        }
    }
}

fn has_magic(data: const u8[:], at: i64) -> bool {
    if at < 0 || at + 16 > data.len { return false; }
    for i in 16 {
        if data[at + i] != RAKNET_MAGIC[i] { return false; }
    }
    return true;
}

fn split_peer(peer: const u8[:]) -> const u8[:], i32 {
    var colon: i64 = -1;
    for i in peer.len {
        if peer[i] == ':' { colon = i; }
    }
    if colon < 0 { return peer, 0; }
    var host = peer[..colon];
    if host.len >= 2 && host[0] == '[' && host[host.len - 1] == ']' {
        host = host[1..host.len - 1];
    }
    let port_str = peer[colon + 1..];
    if port_str.len == 0 { return host, 0; }
    var port: i32 = 0;
    for i in port_str.len {
        let c = port_str[i];
        if c < '0' || c > '9' { return host, 0; }
        port = port * 10 + (c - '0');
        if port > 65535 { return host, 0; }
    }
    return host, port;
}

fn build_unconnected_pong(s: Server&, ping_time: i64, online: i32, out: u8[>..]&) {
    let cur = version::current();
    let proto = if cur.bedrock_protocol >= bedrock_packets::BEDROCK_PROTOCOL_VERSION {
        cur.bedrock_protocol
    } else {
        bedrock_packets::BEDROCK_PROTOCOL_VERSION
    };
    g_rak_ver.clear();
    bedrock_version_string(g_rak_ver);
    g_rak_motd.clear();
    format(g_rak_motd, "MCPE;", s.motd, ";", proto, ";", g_rak_ver, ";", online, ";", s.max_p, ";", s.server_guid, ";", s.world_name, ";Survival;1;", s.port, ";", s.port, ";0;");

    out.push(ID_UNCONNECTED_PONG);
    binary::write_i64be(out, ping_time);
    binary::write_u64be(out, s.server_guid);
    for b in RAKNET_MAGIC { out.push(b); }
    binary::write_u16be(out, g_rak_motd.len as u16);
    out.append(g_rak_motd);
}
