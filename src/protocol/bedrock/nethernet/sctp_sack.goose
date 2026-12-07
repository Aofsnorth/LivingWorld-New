// Pure-Goose RFC 4960/9260 SCTP Out-of-Order SACK Gap Ack Block & Duplicate TSN Tracker.
// Isolated helper module for Bedrock 26.66 (Protocol 2225) NetherNet SCTP transport.
namespace bedrock_proto;

import std;
import binary;
import protocol.bedrock.nethernet.sctp_chunks;

// Fixed-capacity inline limits (zero heap allocation, cache-friendly struct layout).
const SCTP_SACK_MAX_GAPS:       i64 = 32;
const SCTP_SACK_MAX_DUPS:       i64 = 32;
const SCTP_SACK_MAX_GAP_OFFSET: u32 = 65535;

// Classification returned by sctp_sack_record_tsn.
const SCTP_SACK_STATUS_IN_ORDER:      u8 = 0;
const SCTP_SACK_STATUS_OUT_OF_ORDER:  u8 = 1;
const SCTP_SACK_STATUS_DUPLICATE:     u8 = 2;
const SCTP_SACK_STATUS_OUT_OF_WINDOW: u8 = 3;

// Inclusive received TSN range [start, end] stored in absolute TSN space.
struct SctpGapRange {
    start: u32 = 0,
    end:   u32 = 0,
}

// RFC 4960/9260 Section 3.3.4 wire-format Gap Ack Block (relative u16 offsets from Cum TSN Ack).
struct SctpGapBlock {
    start_offset: u16 = 0,
    end_offset:   u16 = 0,
}

// Per-association out-of-order SACK gap and duplicate TSN tracker.
struct SctpSackTracker {
    initialized:  bool             = false,
    cum_tsn_ack:  u32              = 0,
    gap_count:    i64              = 0,
    gaps:         SctpGapRange[32] = [SctpGapRange {}; 32],
    dup_count:    i64              = 0,
    dups:         u32[32]          = [0; 32],
    dropped_ooo:  u32              = 0,
    dropped_dups: u32              = 0,
}

// Decoded view of an incoming or encoded SCTP SACK chunk.
struct SctpSackChunk {
    cum_tsn_ack: u32              = 0,
    a_rwnd:      u32              = 0,
    gap_count:   i64              = 0,
    gaps:        SctpGapBlock[32] = [SctpGapBlock {}; 32],
    dup_count:   i64              = 0,
    dups:        u32[32]          = [0; 32],
    truncated:   bool             = false,
}

// --- RFC 1982 / RFC 4960 / RFC 9260 Serial-Number Arithmetic (u32 wraparound) ---

fn sctp_tsn_dec(v: u32) -> u32 {
    if v == 0 { return 0xFFFFFFFF; }
    return v - 1;
}

fn sctp_tsn_sub(a: u32, b: u32) -> u32 {
    if a >= b { return a - b; }
    let diff: u64 = ((0xFFFFFFFF - b) as u64) + a + 1;
    return (diff & 0xFFFFFFFF) as u32;
}

fn sctp_tsn_lt(a: u32, b: u32) -> bool {
    return sctp_tsn_after(b, a);
}

fn sctp_tsn_le(a: u32, b: u32) -> bool {
    return a == b || sctp_tsn_after(b, a);
}

fn sctp_tsn_gt(a: u32, b: u32) -> bool {
    return sctp_tsn_after(a, b);
}

fn sctp_tsn_ge(a: u32, b: u32) -> bool {
    return a == b || sctp_tsn_after(a, b);
}

fn sctp_tsn_in_range(tsn: u32, start: u32, end: u32) -> bool {
    if !sctp_tsn_le(start, end) { return false; }
    return sctp_tsn_sub(tsn, start) <= sctp_tsn_sub(end, start);
}

fn nnsk_clamp_count(n: i64, max_val: i64) -> i64 {
    if n < 0 { return 0; }
    if n > max_val { return max_val; }
    return n;
}

fn nnsk_reset_sack_chunk(out: SctpSackChunk&) {
    out.cum_tsn_ack = 0;
    out.a_rwnd = 0;
    out.gap_count = 0;
    for i in SCTP_SACK_MAX_GAPS {
        out.gaps[i] = SctpGapBlock {};
    }
    out.dup_count = 0;
    for i in SCTP_SACK_MAX_DUPS {
        out.dups[i] = 0;
    }
    out.truncated = false;
}

// --- Tracker Lifecycle & Internal Helpers ---

fn sctp_sack_reset(t: SctpSackTracker&) {
    t.initialized = false;
    t.cum_tsn_ack = 0;
    t.gap_count = 0;
    for i in SCTP_SACK_MAX_GAPS {
        t.gaps[i] = SctpGapRange {};
    }
    t.dup_count = 0;
    for i in SCTP_SACK_MAX_DUPS {
        t.dups[i] = 0;
    }
    t.dropped_ooo = 0;
    t.dropped_dups = 0;
}

// Initialize tracker from peer's INIT Initial TSN (cum_tsn_ack starts at initial_peer_tsn - 1).
fn sctp_sack_init(t: SctpSackTracker&, initial_peer_tsn: u32) {
    sctp_sack_reset(t);
    t.initialized = true;
    t.cum_tsn_ack = sctp_tsn_dec(initial_peer_tsn);
}

fn sctp_sack_clear_dups(t: SctpSackTracker&) {
    let limit = nnsk_clamp_count(t.dup_count, SCTP_SACK_MAX_DUPS);
    for i in limit {
        t.dups[i] = 0;
    }
    t.dup_count = 0;
}

fn sctp_sack_record_dup(t: SctpSackTracker&, tsn: u32) {
    if t.dup_count < SCTP_SACK_MAX_DUPS {
        t.dups[t.dup_count] = tsn;
        t.dup_count += 1;
    } else if t.dropped_dups < 0xFFFFFFFF {
        t.dropped_dups += 1;
    }
}

fn sctp_sack_shift_gaps_left(t: SctpSackTracker&, start_idx: i64) {
    if start_idx < 0 || start_idx >= t.gap_count { return; }
    var i = start_idx;
    while i + 1 < t.gap_count {
        t.gaps[i] = t.gaps[i + 1];
        i += 1;
    }
    t.gap_count -= 1;
    t.gaps[t.gap_count] = SctpGapRange {};
}

// Advance cum_tsn_ack across any leading gap blocks that are now contiguous with cum_tsn_ack.
fn sctp_sack_absorb_leading_gaps(t: SctpSackTracker&) {
    while t.gap_count > 0 {
        let next_expected = sctp_inc_u32(t.cum_tsn_ack);
        if sctp_tsn_gt(t.gaps[0].start, next_expected) {
            break;
        }
        if sctp_tsn_after(t.gaps[0].end, t.cum_tsn_ack) {
            t.cum_tsn_ack = t.gaps[0].end;
        }
        sctp_sack_shift_gaps_left(t, 0);
    }
}

// Advance cum_tsn_ack directly (e.g. RFC 3758 FORWARD-TSN), pruning or trimming covered gap blocks.
fn sctp_sack_advance_cum_tsn(t: SctpSackTracker&, new_cum_tsn: u32) -> bool {
    if !t.initialized {
        t.initialized = true;
        t.cum_tsn_ack = new_cum_tsn;
        return true;
    }
    if !sctp_tsn_after(new_cum_tsn, t.cum_tsn_ack) {
        return false;
    }
    t.cum_tsn_ack = new_cum_tsn;

    var write_idx: i64 = 0;
    for i in t.gap_count {
        let g = t.gaps[i];
        if sctp_tsn_le(g.end, new_cum_tsn) {
            continue;
        }
        var adjusted = g;
        if sctp_tsn_le(adjusted.start, new_cum_tsn) {
            adjusted.start = sctp_inc_u32(new_cum_tsn);
        }
        t.gaps[write_idx] = adjusted;
        write_idx += 1;
    }
    for i in write_idx..t.gap_count {
        t.gaps[i] = SctpGapRange {};
    }
    t.gap_count = write_idx;
    sctp_sack_absorb_leading_gaps(t);
    return true;
}

// Record a received DATA chunk TSN, updating cumulative ack, coalesced gap blocks, or duplicates.
fn sctp_sack_record_tsn(t: SctpSackTracker&, tsn: u32) -> u8 {
    if !t.initialized {
        t.initialized = true;
        t.cum_tsn_ack = tsn;
        return SCTP_SACK_STATUS_IN_ORDER;
    }

    if sctp_tsn_le(tsn, t.cum_tsn_ack) {
        sctp_sack_record_dup(t, tsn);
        return SCTP_SACK_STATUS_DUPLICATE;
    }

    let dist = sctp_tsn_sub(tsn, t.cum_tsn_ack);
    if dist == 1 {
        t.cum_tsn_ack = tsn;
        sctp_sack_absorb_leading_gaps(t);
        return SCTP_SACK_STATUS_IN_ORDER;
    }

    if dist > SCTP_SACK_MAX_GAP_OFFSET {
        if t.dropped_ooo < 0xFFFFFFFF {
            t.dropped_ooo += 1;
        }
        return SCTP_SACK_STATUS_OUT_OF_WINDOW;
    }

    // Check for duplicate inside existing gap blocks and locate sorted insertion position.
    var ins: i64 = t.gap_count;
    for i in t.gap_count {
        if sctp_tsn_in_range(tsn, t.gaps[i].start, t.gaps[i].end) {
            sctp_sack_record_dup(t, tsn);
            return SCTP_SACK_STATUS_DUPLICATE;
        }
        if ins == t.gap_count && sctp_tsn_lt(tsn, t.gaps[i].start) {
            ins = i;
        }
    }

    let adj_prev = ins > 0 && tsn == sctp_inc_u32(t.gaps[ins - 1].end);
    let adj_next = ins < t.gap_count && sctp_inc_u32(tsn) == t.gaps[ins].start;

    if adj_prev && adj_next {
        // Coalesce two neighboring gap blocks into one.
        t.gaps[ins - 1].end = t.gaps[ins].end;
        sctp_sack_shift_gaps_left(t, ins);
        return SCTP_SACK_STATUS_OUT_OF_ORDER;
    }
    if adj_prev {
        t.gaps[ins - 1].end = tsn;
        return SCTP_SACK_STATUS_OUT_OF_ORDER;
    }
    if adj_next {
        t.gaps[ins].start = tsn;
        return SCTP_SACK_STATUS_OUT_OF_ORDER;
    }

    if t.gap_count >= SCTP_SACK_MAX_GAPS {
        if t.dropped_ooo < 0xFFFFFFFF {
            t.dropped_ooo += 1;
        }
        return SCTP_SACK_STATUS_OUT_OF_WINDOW;
    }

    var j = t.gap_count;
    while j > ins {
        t.gaps[j] = t.gaps[j - 1];
        j -= 1;
    }
    t.gaps[ins] = SctpGapRange { start: tsn, end: tsn };
    t.gap_count += 1;
    return SCTP_SACK_STATUS_OUT_OF_ORDER;
}

fn sctp_sack_has_gaps(t: SctpSackTracker&) -> bool {
    return t.gap_count > 0;
}

fn sctp_sack_has_dups(t: SctpSackTracker&) -> bool {
    return t.dup_count > 0;
}

fn sctp_sack_get_gap_block(t: SctpSackTracker&, idx: i64) -> SctpGapBlock, bool {
    if !t.initialized || idx < 0 || idx >= t.gap_count {
        return SctpGapBlock {}, false;
    }
    let start_dist = sctp_tsn_sub(t.gaps[idx].start, t.cum_tsn_ack);
    let end_dist = sctp_tsn_sub(t.gaps[idx].end, t.cum_tsn_ack);
    if start_dist < 2 || start_dist > SCTP_SACK_MAX_GAP_OFFSET || end_dist > SCTP_SACK_MAX_GAP_OFFSET || end_dist < start_dist {
        return SctpGapBlock {}, false;
    }
    return SctpGapBlock { start_offset: start_dist as u16, end_offset: end_dist as u16 }, true;
}

// --- RFC 4960/9260 Section 3.3.4 SACK Chunk Wire Encoder & Decoder ---

fn sctp_sack_append_chunk(
    out:              u8[>..]&,
    t:                SctpSackTracker&,
    a_rwnd:           u32  = SCTP_A_RWND,
    clear_dups_after: bool = true,
) {
    let gap_limit = nnsk_clamp_count(t.gap_count, SCTP_SACK_MAX_GAPS);
    var valid_gaps: i64 = 0;
    for i in gap_limit {
        let _, ok = sctp_sack_get_gap_block(t, i);
        if ok { valid_gaps += 1; }
    }
    let num_dups = nnsk_clamp_count(t.dup_count, SCTP_SACK_MAX_DUPS);
    let chunk_len = SCTP_SACK_LEN + valid_gaps * 4 + num_dups * 4;

    out.push(SCTP_CHUNK_SACK);
    out.push(0);
    binary::write_u16be(out, chunk_len as u16);
    binary::write_u32be(out, t.cum_tsn_ack);
    binary::write_u32be(out, a_rwnd);
    binary::write_u16be(out, valid_gaps as u16);
    binary::write_u16be(out, num_dups as u16);

    for i in gap_limit {
        let blk, ok = sctp_sack_get_gap_block(t, i);
        if ok {
            binary::write_u16be(out, blk.start_offset);
            binary::write_u16be(out, blk.end_offset);
        }
    }
    for i in num_dups {
        binary::write_u32be(out, t.dups[i]);
    }
    if clear_dups_after {
        sctp_sack_clear_dups(t);
    }
}

fn sctp_sack_decode_chunk(chunk: const u8[:], out: SctpSackChunk&) -> bool {
    nnsk_reset_sack_chunk(out);

    if chunk.len < SCTP_SACK_LEN { return false; }
    if chunk[0] != SCTP_CHUNK_SACK { return false; }

    let clen_u16, ok_cl = binary::read_u16be(chunk, 2);
    let cum_tsn, ok_cum = binary::read_u32be(chunk, 4);
    let a_rwnd, ok_rwnd = binary::read_u32be(chunk, 8);
    let num_gaps_u16, ok_ng = binary::read_u16be(chunk, 12);
    let num_dups_u16, ok_nd = binary::read_u16be(chunk, 14);
    if !ok_cl || !ok_cum || !ok_rwnd || !ok_ng || !ok_nd { return false; }

    let chunk_len = clen_u16 as i64;
    let num_gaps = num_gaps_u16 as i64;
    let num_dups = num_dups_u16 as i64;
    let expected_len = SCTP_SACK_LEN + num_gaps * 4 + num_dups * 4;
    if chunk_len != expected_len || chunk_len > chunk.len { return false; }

    var off:      i64 = SCTP_SACK_LEN;
    var prev_end: u16 = 0;
    for i in num_gaps {
        let s_off, ok_s = binary::read_u16be(chunk, off);
        let e_off, ok_e = binary::read_u16be(chunk, off + 2);
        // RFC 4960 s3.3.4 / RFC 9260 s3.3.4: start_offset >= 2, end >= start, strictly ascending non-overlapping blocks.
        if !ok_s || !ok_e || s_off < 2 || e_off < s_off || (i > 0 && s_off <= prev_end) {
            nnsk_reset_sack_chunk(out);
            return false;
        }
        prev_end = e_off;
        if i < SCTP_SACK_MAX_GAPS {
            out.gaps[out.gap_count] = SctpGapBlock { start_offset: s_off, end_offset: e_off };
            out.gap_count += 1;
        } else {
            out.truncated = true;
        }
        off += 4;
    }

    for i in num_dups {
        let d_tsn, ok_d = binary::read_u32be(chunk, off);
        if !ok_d {
            nnsk_reset_sack_chunk(out);
            return false;
        }
        if i < SCTP_SACK_MAX_DUPS {
            out.dups[out.dup_count] = d_tsn;
            out.dup_count += 1;
        } else {
            out.truncated = true;
        }
        off += 4;
    }

    out.cum_tsn_ack = cum_tsn;
    out.a_rwnd = a_rwnd;
    return true;
}
