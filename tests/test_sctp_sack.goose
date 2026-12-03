// Unit tests for RFC 4960/9260 SCTP out-of-order SACK gap tracking helper (W13-BS03).
namespace test_sctp_sack;

import std;
import binary;
import lw.protocol.bedrock.nethernet.sctp_chunks;
import lw.protocol.bedrock.nethernet.sctp_sack;

fn run_all() {
    test_tsn_serial_arithmetic_and_wraparound();
    test_in_order_delivery_and_init();
    test_out_of_order_gaps_and_coalescing();
    test_duplicate_tsn_tracking_and_clearing();
    test_u32_wraparound_gap_and_cum_ack();
    test_forward_tsn_advancement();
    test_capacity_bounds_and_window_limit();
    test_sack_wire_encode_decode_roundtrip();
    print("[PASS] test_sctp_sack");
}

fn test_tsn_serial_arithmetic_and_wraparound() {
    assert(bedrock_proto::sctp_tsn_dec(0) == 0xFFFFFFFF);
    assert(bedrock_proto::sctp_tsn_dec(10) == 9);
    assert(bedrock_proto::sctp_tsn_add(0xFFFFFFFF, 1) == 0);
    assert(bedrock_proto::sctp_tsn_add(0xFFFFFFFE, 5) == 3);
    assert(bedrock_proto::sctp_tsn_sub(10, 4) == 6);
    assert(bedrock_proto::sctp_tsn_sub(0, 0xFFFFFFFF) == 1);
    assert(bedrock_proto::sctp_tsn_sub(3, 0xFFFFFFFE) == 5);

    // Comparisons across u32 wraparound boundary
    assert(bedrock_proto::sctp_tsn_lt(0xFFFFFFFF, 0));
    assert(bedrock_proto::sctp_tsn_gt(0, 0xFFFFFFFF));
    assert(bedrock_proto::sctp_tsn_le(0xFFFFFFFF, 0xFFFFFFFF));
    assert(bedrock_proto::sctp_tsn_ge(0, 0));
    assert(!bedrock_proto::sctp_tsn_lt(0, 0xFFFFFFFF));
    assert(bedrock_proto::sctp_tsn_in_range(0, 0xFFFFFFFE, 2));
    assert(bedrock_proto::sctp_tsn_in_range(0xFFFFFFFF, 0xFFFFFFFE, 2));
    assert(!bedrock_proto::sctp_tsn_in_range(3, 0xFFFFFFFE, 2));

    // Exact half-space boundary (2^31) is neither less nor greater per RFC 1982
    assert(!bedrock_proto::sctp_tsn_lt(0, 0x80000000));
    assert(!bedrock_proto::sctp_tsn_gt(0, 0x80000000));
}

fn test_in_order_delivery_and_init() {
    var t = bedrock_proto::SctpSackTracker {};
    bedrock_proto::sctp_sack_init(t, 100);
    assert(t.initialized && t.cum_tsn_ack == 99);
    assert(!bedrock_proto::sctp_sack_has_gaps(t));
    assert(!bedrock_proto::sctp_sack_has_dups(t));

    assert(bedrock_proto::sctp_sack_record_tsn(t, 100) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(t.cum_tsn_ack == 100 && t.gap_count == 0);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 101) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 102) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(t.cum_tsn_ack == 102 && t.gap_count == 0 && t.dup_count == 0);

    // Lazy initialization without explicit sctp_sack_init
    var t2 = bedrock_proto::SctpSackTracker {};
    assert(bedrock_proto::sctp_sack_record_tsn(t2, 500) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(t2.initialized && t2.cum_tsn_ack == 500);
    assert(bedrock_proto::sctp_sack_record_tsn(t2, 501) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(t2.cum_tsn_ack == 501);
}

fn test_out_of_order_gaps_and_coalescing() {
    var t = bedrock_proto::SctpSackTracker {};
    bedrock_proto::sctp_sack_init(t, 10); // cum_tsn_ack = 9

    // Receive 10 (in-order), then 12, 14, 16 (three separate gaps)
    assert(bedrock_proto::sctp_sack_record_tsn(t, 10) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 12) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 16) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 14) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(t.cum_tsn_ack == 10 && t.gap_count == 3);
    assert(t.gaps[0].start == 12 && t.gaps[0].end == 12);
    assert(t.gaps[1].start == 14 && t.gaps[1].end == 14);
    assert(t.gaps[2].start == 16 && t.gaps[2].end == 16);

    // Receive 13 -> coalesces [12,12] and [14,14] into [12,14]
    assert(bedrock_proto::sctp_sack_record_tsn(t, 13) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(t.gap_count == 2);
    assert(t.gaps[0].start == 12 && t.gaps[0].end == 14);
    assert(t.gaps[1].start == 16 && t.gaps[1].end == 16);

    // Extend right edge of gap 1 (17) and left edge of gap 1 (15) -> merges into [12,17]
    assert(bedrock_proto::sctp_sack_record_tsn(t, 17) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(t.gap_count == 2 && t.gaps[1].start == 16 && t.gaps[1].end == 17);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 15) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(t.gap_count == 1 && t.gaps[0].start == 12 && t.gaps[0].end == 17);

    // Verify relative gap block offsets before filling missing TSN 11
    let blk, ok = bedrock_proto::sctp_sack_get_gap_block(t, 0);
    assert(ok && blk.start_offset == 2 && blk.end_offset == 7);

    // Receive missing TSN 11 -> advances cum_tsn_ack all the way to 17 and clears gaps
    assert(bedrock_proto::sctp_sack_record_tsn(t, 11) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(t.cum_tsn_ack == 17 && t.gap_count == 0);
}

fn test_duplicate_tsn_tracking_and_clearing() {
    var t = bedrock_proto::SctpSackTracker {};
    bedrock_proto::sctp_sack_init(t, 1); // cum = 0

    assert(bedrock_proto::sctp_sack_record_tsn(t, 1) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 3) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 4) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);

    // Duplicate of cum_tsn_ack, older TSN, and TSN inside an existing gap block
    assert(bedrock_proto::sctp_sack_record_tsn(t, 1) == bedrock_proto::SCTP_SACK_STATUS_DUPLICATE);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 0) == bedrock_proto::SCTP_SACK_STATUS_DUPLICATE);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 3) == bedrock_proto::SCTP_SACK_STATUS_DUPLICATE);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 4) == bedrock_proto::SCTP_SACK_STATUS_DUPLICATE);

    assert(t.dup_count == 4);
    assert(t.dups[0] == 1 && t.dups[1] == 0 && t.dups[2] == 3 && t.dups[3] == 4);
    assert(t.cum_tsn_ack == 1 && t.gap_count == 1);

    bedrock_proto::sctp_sack_clear_dups(t);
    assert(t.dup_count == 0 && !bedrock_proto::sctp_sack_has_dups(t));
}

fn test_u32_wraparound_gap_and_cum_ack() {
    var t = bedrock_proto::SctpSackTracker {};
    bedrock_proto::sctp_sack_init(t, 0xFFFFFFFE); // cum = 0xFFFFFFFD

    // In-order 0xFFFFFFFE, then OOO 0, 1, 3 (crossing 0xFFFFFFFF -> 0 boundary)
    assert(bedrock_proto::sctp_sack_record_tsn(t, 0xFFFFFFFE) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(t.cum_tsn_ack == 0xFFFFFFFE);

    assert(bedrock_proto::sctp_sack_record_tsn(t, 0) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 1) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 3) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(t.gap_count == 2);
    assert(t.gaps[0].start == 0 && t.gaps[0].end == 1);
    assert(t.gaps[1].start == 3 && t.gaps[1].end == 3);

    let b0, ok0 = bedrock_proto::sctp_sack_get_gap_block(t, 0);
    let b1, ok1 = bedrock_proto::sctp_sack_get_gap_block(t, 1);
    assert(ok0 && b0.start_offset == 2 && b0.end_offset == 3);
    assert(ok1 && b1.start_offset == 5 && b1.end_offset == 5);

    // Duplicate across wraparound
    assert(bedrock_proto::sctp_sack_record_tsn(t, 0xFFFFFFFD) == bedrock_proto::SCTP_SACK_STATUS_DUPLICATE);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 0) == bedrock_proto::SCTP_SACK_STATUS_DUPLICATE);
    assert(t.dup_count == 2);

    // Fill 0xFFFFFFFF -> cum_tsn_ack jumps to 1, leaving only [3,3]
    assert(bedrock_proto::sctp_sack_record_tsn(t, 0xFFFFFFFF) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(t.cum_tsn_ack == 1 && t.gap_count == 1);
    let b_rem, ok_rem = bedrock_proto::sctp_sack_get_gap_block(t, 0);
    assert(ok_rem && b_rem.start_offset == 2 && b_rem.end_offset == 2);

    // Fill 2 -> cum_tsn_ack jumps to 3, zero gaps
    assert(bedrock_proto::sctp_sack_record_tsn(t, 2) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(t.cum_tsn_ack == 3 && t.gap_count == 0);
}

fn test_forward_tsn_advancement() {
    var t = bedrock_proto::SctpSackTracker {};
    bedrock_proto::sctp_sack_init(t, 100); // cum = 99
    assert(bedrock_proto::sctp_sack_record_tsn(t, 100) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 102) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 103) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 105) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 106) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 109) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);

    // Backward or equal FORWARD-TSN is ignored
    assert(!bedrock_proto::sctp_sack_advance_cum_tsn(t, 100));
    assert(!bedrock_proto::sctp_sack_advance_cum_tsn(t, 95));

    // FORWARD-TSN to 104 drops [102,103] and absorbs [105,106], landing cum_tsn_ack at 106 with gap [109,109]
    assert(bedrock_proto::sctp_sack_advance_cum_tsn(t, 104));
    assert(t.cum_tsn_ack == 106 && t.gap_count == 1);
    assert(t.gaps[0].start == 109 && t.gaps[0].end == 109);
}

fn test_capacity_bounds_and_window_limit() {
    var t = bedrock_proto::SctpSackTracker {};
    bedrock_proto::sctp_sack_init(t, 1); // cum = 0

    // Distance > 65535 must be rejected as OUT_OF_WINDOW without panicking
    assert(bedrock_proto::sctp_sack_record_tsn(t, 65536) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_WINDOW);
    assert(t.dropped_ooo == 1 && t.gap_count == 0);

    // Fill all 32 disjoint gap slots: TSNs 2, 4, 6, ..., 64
    for i in bedrock_proto::SCTP_SACK_MAX_GAPS {
        let tsn: u32 = ((i + 1) * 2) as u32;
        assert(bedrock_proto::sctp_sack_record_tsn(t, tsn) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    }
    assert(t.gap_count == bedrock_proto::SCTP_SACK_MAX_GAPS);

    // 33rd disjoint gap (TSN 66) must fail cleanly with OUT_OF_WINDOW
    assert(bedrock_proto::sctp_sack_record_tsn(t, 66) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_WINDOW);
    assert(t.gap_count == bedrock_proto::SCTP_SACK_MAX_GAPS);
    assert(t.dropped_ooo == 2);

    // Extending or coalescing existing gaps MUST still succeed even when at max capacity!
    assert(bedrock_proto::sctp_sack_record_tsn(t, 3) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(t.gap_count == bedrock_proto::SCTP_SACK_MAX_GAPS - 1);
    assert(t.gaps[0].start == 2 && t.gaps[0].end == 4);

    // Duplicate overflow capacity bound (32 stored, 33rd increments dropped_dups)
    for _ in bedrock_proto::SCTP_SACK_MAX_DUPS {
        assert(bedrock_proto::sctp_sack_record_tsn(t, 0) == bedrock_proto::SCTP_SACK_STATUS_DUPLICATE);
    }
    assert(t.dup_count == bedrock_proto::SCTP_SACK_MAX_DUPS && t.dropped_dups == 0);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 0) == bedrock_proto::SCTP_SACK_STATUS_DUPLICATE);
    assert(t.dup_count == bedrock_proto::SCTP_SACK_MAX_DUPS && t.dropped_dups == 1);
}

fn test_sack_wire_encode_decode_roundtrip() {
    var t = bedrock_proto::SctpSackTracker {};
    bedrock_proto::sctp_sack_init(t, 0xFFFFFFFE); // cum = 0xFFFFFFFD

    assert(bedrock_proto::sctp_sack_record_tsn(t, 0xFFFFFFFE) == bedrock_proto::SCTP_SACK_STATUS_IN_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 0) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 1) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 4) == bedrock_proto::SCTP_SACK_STATUS_OUT_OF_ORDER);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 0xFFFFFFFE) == bedrock_proto::SCTP_SACK_STATUS_DUPLICATE);
    assert(bedrock_proto::sctp_sack_record_tsn(t, 1) == bedrock_proto::SCTP_SACK_STATUS_DUPLICATE);

    var wire: u8[>..] = [];
    bedrock_proto::sctp_sack_append_chunk(wire, t, 131072, true);
    // 16-byte header + 2 gap blocks (8 bytes) + 2 dup TSNs (8 bytes) = 32 bytes
    assert(wire.len == 32);
    // Dups cleared after emitting SACK
    assert(t.dup_count == 0);

    var decoded = bedrock_proto::SctpSackChunk {};
    assert(bedrock_proto::sctp_sack_decode_chunk(wire, decoded));
    assert(decoded.cum_tsn_ack == 0xFFFFFFFE);
    assert(decoded.a_rwnd == 131072);
    assert(decoded.gap_count == 2 && decoded.dup_count == 2 && !decoded.truncated);
    assert(decoded.gaps[0].start_offset == 2 && decoded.gaps[0].end_offset == 3);
    assert(decoded.gaps[1].start_offset == 6 && decoded.gaps[1].end_offset == 6);
    assert(decoded.dups[0] == 0xFFFFFFFE && decoded.dups[1] == 1);

    // Malformed SACK checks: truncated buffer, wrong chunk type, invalid gap offset (end < start)
    assert(!bedrock_proto::sctp_sack_decode_chunk(wire[..10], decoded));
    var bad_type: u8[>..] = [];
    bad_type.append(wire);
    bad_type[0] = bedrock_proto::SCTP_CHUNK_DATA;
    assert(!bedrock_proto::sctp_sack_decode_chunk(bad_type, decoded));

    var bad_gap: u8[>..] = [];
    bad_gap.append(wire);
    // Overwrite first gap block with start=5, end=3 (invalid)
    bad_gap[16] = 0;
    bad_gap[17] = 5;
    bad_gap[18] = 0;
    bad_gap[19] = 3;
    assert(!bedrock_proto::sctp_sack_decode_chunk(bad_gap, decoded));
}
