// Unit tests for Bedrock 26.66 NetherNet SCTP outbound retransmission ring,
// RFC 4960 SACK / Gap ACK block processing, Fast Retransmit, T3-rtx RTO backoff,
// and 32-bit TSN wrap-around handling.
namespace test_sctp_retx;

import std;
import binary;
import lw.protocol.bedrock;

fn build_sack_packet(
    vtag:       u32,
    cum_tsn:    u32,
    gap_starts: const u16[:],
    gap_ends:   const u16[:],
    out:        u8[>..]&,
) {
    out.clear();
    bedrock_proto::sctp_ensure_header(out, 5000, 5000, vtag);
    let num_gaps = if gap_starts.len < gap_ends.len { gap_starts.len } else { gap_ends.len };
    let chunk_len = bedrock_proto::SCTP_SACK_LEN + num_gaps * 4;
    out.push(bedrock_proto::SCTP_CHUNK_SACK);
    out.push(0);
    binary::write_u16be(out, chunk_len as u16);
    binary::write_u32be(out, cum_tsn);
    binary::write_u32be(out, bedrock_proto::SCTP_A_RWND);
    binary::write_u16be(out, num_gaps as u16);
    binary::write_u16be(out, 0);
    for i in num_gaps {
        binary::write_u16be(out, gap_starts[i]);
        binary::write_u16be(out, gap_ends[i]);
    }
    bedrock_proto::sctp_finalize_packet(out);
}

fn test_sctp_retx_record_and_cum_ack() {
    var assoc = bedrock_proto::SctpAssoc {
        established: true,
        local_tag:   0x11112222,
        remote_tag:  0x33334444,
        local_tsn:   100,
    };
    var ring = bedrock_proto::SctpRetxRing {};
    let t0: i64 = 1000000000;

    // Empty and oversized packets must be rejected.
    var empty_pkt: u8[>..] = [];
    assert(!bedrock_proto::sctp_retx_record(ring, assoc, 100, empty_pkt, t0));
    var huge_pkt: u8[>..] = [];
    for _ in (bedrock_proto::SCTP_RETX_PKT_CAP + 1) { huge_pkt.push(0xAA); }
    assert(!bedrock_proto::sctp_retx_record(ring, assoc, 100, huge_pkt, t0));
    assert(assoc.unacked_count == 0);

    // Build & record 4 reliable DATA packets (TSNs 100..103).
    var pkt: u8[>..] = [];
    for i in 4 {
        let tsn = assoc.local_tsn;
        let msg: u8[4] = [0x10, 0x20, 0x30, i as u8];
        assert(bedrock_proto::sctp_build_data_packet(assoc, 5000, 5000, true, 0, msg, pkt));
        assert(bedrock_proto::sctp_retx_record(ring, assoc, tsn, pkt, t0 + i * 1000));
    }
    assert(assoc.local_tsn == 104);
    assert(assoc.unacked_count == 4);

    // Simulate backed-off RTO; advancing cumulative ACK must reset RTO to SCTP_RTO_INIT_NS.
    assoc.rto_ns = bedrock_proto::SCTP_RTO_INIT_NS * 4;
    var sack: u8[>..] = [];
    let no_gaps: u16[0] = [];
    build_sack_packet(assoc.local_tag, 101, no_gaps, no_gaps, sack);
    let fast1 = bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 50000);
    assert(fast1 == 0);
    assert(assoc.has_cum_acked && assoc.cum_tsn_acked == 101);
    assert(assoc.unacked_count == 2);
    assert(assoc.rto_ns == bedrock_proto::SCTP_RTO_INIT_NS);

    // Stale cumulative ACK (100 < 101) must not regress cum_tsn_acked or reset RTO.
    assoc.rto_ns = bedrock_proto::SCTP_RTO_INIT_NS * 2;
    build_sack_packet(assoc.local_tag, 100, no_gaps, no_gaps, sack);
    let _ = bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 60000);
    assert(assoc.cum_tsn_acked == 101);
    assert(assoc.rto_ns == bedrock_proto::SCTP_RTO_INIT_NS * 2);
    assert(assoc.unacked_count == 2);

    // Cumulative ACK through 103 retires remaining packets.
    build_sack_packet(assoc.local_tag, 103, no_gaps, no_gaps, sack);
    let _ = bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 70000);
    assert(assoc.cum_tsn_acked == 103);
    assert(assoc.unacked_count == 0);
    assert(assoc.rto_ns == bedrock_proto::SCTP_RTO_INIT_NS);
}

fn test_sctp_retx_gap_ack_and_fast_retx() {
    var assoc = bedrock_proto::SctpAssoc {
        established: true,
        local_tag:   0x22223333,
        remote_tag:  0x44445555,
        local_tsn:   200,
    };
    var ring = bedrock_proto::SctpRetxRing {};
    let t0: i64 = 2000000000;

    // Record TSNs 200..204 and save TSN 201 bytes for exact retransmission comparison.
    var pkt201: u8[>..] = [];
    var pkt:    u8[>..] = [];
    for i in 5 {
        let tsn = assoc.local_tsn;
        let msg: u8[4] = [0xAA, 0xBB, i as u8, 0xCC];
        assert(bedrock_proto::sctp_build_data_packet(assoc, 5000, 5000, true, 0, msg, pkt));
        if tsn == 201 {
            for k in pkt.len { pkt201.push(pkt[k]); }
        }
        assert(bedrock_proto::sctp_retx_record(ring, assoc, tsn, pkt, t0));
    }
    assert(assoc.unacked_count == 5);

    // SACK #1: cum=200, gap [2..3] -> ACKs 202, 203; 201 miss_cnt=1; 204 above highest_gap_tsn so miss_cnt=0.
    var sack: u8[>..] = [];
    let gs1: u16[1] = [2];
    let ge1: u16[1] = [3];
    build_sack_packet(assoc.local_tag, 200, gs1, ge1, sack);
    assert(bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 10000) == 0);
    assert(assoc.unacked_count == 4);
    let slot201 = (201 & bedrock_proto::SCTP_RETX_MASK) as i64;
    let slot202 = (202 & bedrock_proto::SCTP_RETX_MASK) as i64;
    let slot204 = (204 & bedrock_proto::SCTP_RETX_MASK) as i64;
    assert(ring.entries[slot201].miss_cnt == 1 && !ring.entries[slot201].fast_retx);
    assert(ring.entries[slot202].acked);
    assert(ring.entries[slot204].miss_cnt == 0);

    // SACK #2: cum=200, gap [2..4] -> ACKs 202..204; 201 miss_cnt=2 (still below threshold 3).
    let gs2: u16[1] = [2];
    let ge2: u16[1] = [4];
    build_sack_packet(assoc.local_tag, 200, gs2, ge2, sack);
    assert(bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 20000) == 0);
    assert(ring.entries[slot201].miss_cnt == 2 && !ring.entries[slot201].fast_retx);
    var popped: u8[>..] = [];
    assert(!bedrock_proto::sctp_pop_fast_retx(ring, assoc, t0 + 20000, popped));

    // SACK #3: cum=200, gap [2..4] -> 201 miss_cnt=3 >= SCTP_FAST_RETX_THRESH -> fast_retx ready!
    assert(bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 30000) == 1);
    assert(ring.entries[slot201].fast_retx);

    // Pop fast retransmission and verify exact packet bytes + counters.
    assert(bedrock_proto::sctp_pop_fast_retx(ring, assoc, t0 + 30000, popped));
    assert(popped == pkt201);
    assert(assoc.fast_retx_cnt == 1 && assoc.retx_sent == 1);
    assert(ring.entries[slot201].retries == 1 && ring.entries[slot201].miss_cnt == 0);
    assert(!ring.entries[slot201].fast_retx);
    assert(!bedrock_proto::sctp_pop_fast_retx(ring, assoc, t0 + 30000, popped));

    // Final cumulative ACK through 204 retires all entries.
    let no_gaps: u16[0] = [];
    build_sack_packet(assoc.local_tag, 204, no_gaps, no_gaps, sack);
    let _ = bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 40000);
    assert(assoc.unacked_count == 0);
}

fn test_sctp_retx_rto_backoff_and_max_retries() {
    var assoc = bedrock_proto::SctpAssoc {
        established: true,
        local_tag:   0x55556666,
        remote_tag:  0x77778888,
        local_tsn:   300,
    };
    var ring = bedrock_proto::SctpRetxRing {};
    let t0: i64 = 5000000000;

    // Build TSNs 300, 301, 302 but record 302 before 300 to verify oldest-TSN selection.
    var pkt300: u8[>..] = [];
    var pkt301: u8[>..] = [];
    var pkt302: u8[>..] = [];
    let m0: u8[3] = [1, 0, 0];
    let m1: u8[3] = [1, 1, 1];
    let m2: u8[3] = [1, 2, 2];
    assert(bedrock_proto::sctp_build_data_packet(assoc, 5000, 5000, true, 0, m0, pkt300));
    assert(bedrock_proto::sctp_build_data_packet(assoc, 5000, 5000, true, 0, m1, pkt301));
    assert(bedrock_proto::sctp_build_data_packet(assoc, 5000, 5000, true, 0, m2, pkt302));

    assert(bedrock_proto::sctp_retx_record(ring, assoc, 302, pkt302, t0));
    assert(bedrock_proto::sctp_retx_record(ring, assoc, 300, pkt300, t0));
    assert(bedrock_proto::sctp_retx_record(ring, assoc, 301, pkt301, t0));
    assert(assoc.unacked_count == 3);

    // Mark TSN 301 as gap-ACKed so RTO must skip it.
    let slot301 = (301 & bedrock_proto::SCTP_RETX_MASK) as i64;
    ring.entries[slot301].acked = true;

    // Before RTO expiry: nothing to retransmit.
    var out: u8[>..] = [];
    assert(!bedrock_proto::sctp_pop_rto_retx(ring, assoc, t0 + bedrock_proto::SCTP_RTO_INIT_NS - 1, out));

    // At T3-rtx expiry: oldest unacked TSN (300) must be popped first and RTO doubles.
    let t1 = t0 + bedrock_proto::SCTP_RTO_INIT_NS;
    assert(bedrock_proto::sctp_pop_rto_retx(ring, assoc, t1, out));
    assert(out == pkt300);
    assert(assoc.rto_retx_cnt == 1 && assoc.retx_sent == 1);
    assert(assoc.rto_ns == bedrock_proto::SCTP_RTO_INIT_NS * 2);

    // Next timeout at t0 + new_rto pops TSN 302 (skipping recently-retx 300 and gap-ACKed 301) and doubles RTO again.
    let t2 = t0 + assoc.rto_ns;
    assert(bedrock_proto::sctp_pop_rto_retx(ring, assoc, t2, out));
    assert(out == pkt302);
    assert(assoc.rto_retx_cnt == 2);
    assert(assoc.rto_ns == bedrock_proto::SCTP_RTO_INIT_NS * 4);

    // Verify RTO clamps at SCTP_RTO_MAX_NS and entry is dropped after SCTP_MAX_RETRIES.
    bedrock_proto::sctp_retx_reset(ring, assoc);
    assert(bedrock_proto::sctp_retx_record(ring, assoc, 400, pkt300, t0));
    var now = t0;
    for r in (bedrock_proto::SCTP_MAX_RETRIES as i64) {
        now += assoc.rto_ns;
        assert(bedrock_proto::sctp_pop_rto_retx(ring, assoc, now, out));
        assert(out == pkt300);
        assert(assoc.rto_ns <= bedrock_proto::SCTP_RTO_MAX_NS);
        let _ = r;
    }
    assert(assoc.rto_ns == bedrock_proto::SCTP_RTO_MAX_NS);
    assert(assoc.unacked_count == 1);

    // One more timeout exceeds SCTP_MAX_RETRIES -> entry is invalidated & unacked_count drops to 0.
    now += assoc.rto_ns;
    assert(!bedrock_proto::sctp_pop_rto_retx(ring, assoc, now, out));
    assert(assoc.unacked_count == 0);
}

fn test_sctp_retx_tsn_wraparound_and_reset() {
    var assoc = bedrock_proto::SctpAssoc {
        established: true,
        local_tag:   0x9999AAAA,
        remote_tag:  0xBBBBCCCC,
        local_tsn:   0xFFFFFFFE,
    };
    var ring = bedrock_proto::SctpRetxRing {};
    let t0: i64 = 9000000000;

    // Record 4 packets spanning 32-bit wrap: 0xFFFFFFFE, 0xFFFFFFFF, 0x00000000, 0x00000001.
    var pkt_ff: u8[>..] = [];
    var pkt:    u8[>..] = [];
    for i in 4 {
        let tsn = assoc.local_tsn;
        let msg: u8[2] = [0xEE, i as u8];
        assert(bedrock_proto::sctp_build_data_packet(assoc, 5000, 5000, true, 0, msg, pkt));
        if tsn == 0xFFFFFFFF {
            for k in pkt.len { pkt_ff.push(pkt[k]); }
        }
        assert(bedrock_proto::sctp_retx_record(ring, assoc, tsn, pkt, t0));
    }
    assert(assoc.local_tsn == 2);
    assert(assoc.unacked_count == 4);

    // SACK cum=0xFFFFFFFE with gap [2..3] (0x00000000 and 0x00000001) leaves 0xFFFFFFFF missing.
    var sack: u8[>..] = [];
    let gs: u16[1] = [2];
    let ge: u16[1] = [3];
    build_sack_packet(assoc.local_tag, 0xFFFFFFFE, gs, ge, sack);
    assert(bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 1000) == 0);
    assert(bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 2000) == 0);
    assert(bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 3000) == 1);

    var out: u8[>..] = [];
    assert(bedrock_proto::sctp_pop_fast_retx(ring, assoc, t0 + 3000, out));
    assert(out == pkt_ff);

    // Cumulative ACK through 0x00000001 retires all wrapped TSNs.
    let no_gaps: u16[0] = [];
    build_sack_packet(assoc.local_tag, 1, no_gaps, no_gaps, sack);
    let _ = bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 4000);
    assert(assoc.unacked_count == 0);

    // Verify sctp_retx_reset clears active state cleanly.
    assert(bedrock_proto::sctp_retx_record(ring, assoc, 2, pkt_ff, t0 + 5000));
    assoc.rto_ns = bedrock_proto::SCTP_RTO_MAX_NS;
    bedrock_proto::sctp_retx_reset(ring, assoc);
    assert(assoc.unacked_count == 0);
    assert(!assoc.has_cum_acked);
    assert(assoc.rto_ns == bedrock_proto::SCTP_RTO_INIT_NS);

    // Verify DTLS slot lifecycle allocates and resets g_sctp_retx in lockstep.
    assert(bedrock_proto::dtls_ensure_slot(0));
    bedrock_proto::dtls_reset_slot(0);
}

fn build_init_packet(init_tag: u32, a_rwnd: u32, init_tsn: u32, out: u8[>..]&) {
    out.clear();
    bedrock_proto::sctp_ensure_header(out, 5000, 5000, 0);
    out.push(bedrock_proto::SCTP_CHUNK_INIT);
    out.push(0);
    binary::write_u16be(out, bedrock_proto::SCTP_INIT_MIN_LEN as u16);
    binary::write_u32be(out, init_tag);
    binary::write_u32be(out, a_rwnd);
    binary::write_u16be(out, bedrock_proto::SCTP_NUM_STREAMS);
    binary::write_u16be(out, bedrock_proto::SCTP_NUM_STREAMS);
    binary::write_u32be(out, init_tsn);
    bedrock_proto::sctp_finalize_packet(out);
}

fn build_unrel_data_packet(vtag: u32, tsn: u32, payload_byte: u8, out: u8[>..]&) {
    out.clear();
    bedrock_proto::sctp_ensure_header(out, 5000, 5000, vtag);
    let body: u8[2] = [0x00, payload_byte];
    bedrock_proto::sctp_append_data_chunk(
        out,
        bedrock_proto::SCTP_DATA_FLAG_UBE,
        tsn,
        1,
        0,
        bedrock_proto::SCTP_PPID_BINARY,
        body,
    );
    bedrock_proto::sctp_finalize_packet(out);
}

fn test_sctp_inbound_ooo_sack_and_forward_tsn() {
    var assoc = bedrock_proto::SctpAssoc {};
    var pkt: u8[>..] = [];
    var rep: u8[>..] = [];
    var msg: u8[>..] = [];

    // 1. INIT -> INIT-ACK initializes sack_tracker and CC peer_rwnd.
    build_init_packet(0x11223344, 131072, 500, pkt);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt, rep, msg));
    assert(assoc.cc.peer_rwnd == 131072);
    assert(assoc.sack_tracker.initialized && assoc.sack_tracker.cum_tsn_ack == 499);

    // 2. COOKIE-ECHO -> COOKIE-ACK establishes association.
    pkt.clear();
    bedrock_proto::sctp_ensure_header(pkt, 5000, 5000, assoc.local_tag);
    bedrock_proto::sctp_append_simple_chunk(pkt, bedrock_proto::SCTP_CHUNK_COOKIE_ECHO);
    bedrock_proto::sctp_finalize_packet(pkt);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt, rep, msg));
    assert(assoc.established);

    // 3. In-order TSN 500 delivers payload and emits clean SACK (cum=500, 0 gaps, 0 dups).
    build_unrel_data_packet(assoc.local_tag, 500, 0xA0, pkt);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt, rep, msg));
    assert(msg.len == 1 && msg[0] == 0xA0);
    var sack = bedrock_proto::SctpSackChunk {};
    assert(bedrock_proto::sctp_sack_decode_chunk(rep[bedrock_proto::SCTP_HEADER_LEN..], sack));
    assert(sack.cum_tsn_ack == 500 && sack.gap_count == 0 && sack.dup_count == 0);

    // 4. Out-of-order TSN 502 and 503 (501 missing) produce coalesced Gap Ack Block [2..3].
    build_unrel_data_packet(assoc.local_tag, 502, 0xA2, pkt);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt, rep, msg));
    assert(msg.len == 1 && msg[0] == 0xA2);
    build_unrel_data_packet(assoc.local_tag, 503, 0xA3, pkt);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt, rep, msg));
    assert(msg.len == 1 && msg[0] == 0xA3);
    assert(bedrock_proto::sctp_sack_decode_chunk(rep[bedrock_proto::SCTP_HEADER_LEN..], sack));
    assert(sack.cum_tsn_ack == 500 && sack.gap_count == 1 && sack.dup_count == 0);
    assert(sack.gaps[0].start_offset == 2 && sack.gaps[0].end_offset == 3);

    // 5. Duplicate TSN 502 inside gap suppresses delivery and reports dup_tsn=502 in SACK.
    build_unrel_data_packet(assoc.local_tag, 502, 0xA2, pkt);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt, rep, msg));
    assert(msg.len == 0);
    assert(bedrock_proto::sctp_sack_decode_chunk(rep[bedrock_proto::SCTP_HEADER_LEN..], sack));
    assert(sack.cum_tsn_ack == 500 && sack.gap_count == 1 && sack.dup_count == 1);
    assert(sack.dups[0] == 502);

    // 6. Missing TSN 501 fills hole -> cum_tsn_ack jumps to 503, gaps=0, dups cleared.
    build_unrel_data_packet(assoc.local_tag, 501, 0xA1, pkt);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt, rep, msg));
    assert(msg.len == 1 && msg[0] == 0xA1);
    assert(bedrock_proto::sctp_sack_decode_chunk(rep[bedrock_proto::SCTP_HEADER_LEN..], sack));
    assert(sack.cum_tsn_ack == 503 && sack.gap_count == 0 && sack.dup_count == 0);
    assert(assoc.remote_tsn == 503);

    // 7. Out-of-order TSN 506 followed by FORWARD-TSN(505) absorbs leading gap -> cum=506.
    build_unrel_data_packet(assoc.local_tag, 506, 0xA6, pkt);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt, rep, msg));
    pkt.clear();
    bedrock_proto::sctp_ensure_header(pkt, 5000, 5000, assoc.local_tag);
    pkt.push(bedrock_proto::SCTP_CHUNK_FORWARD_TSN);
    pkt.push(0);
    binary::write_u16be(pkt, 8);
    binary::write_u32be(pkt, 505);
    bedrock_proto::sctp_finalize_packet(pkt);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt, rep, msg));
    assert(bedrock_proto::sctp_sack_decode_chunk(rep[bedrock_proto::SCTP_HEADER_LEN..], sack));
    assert(sack.cum_tsn_ack == 506 && sack.gap_count == 0);
    assert(assoc.remote_tsn == 506);

    // 8. SHUTDOWN resets sack_tracker cleanly.
    pkt.clear();
    bedrock_proto::sctp_ensure_header(pkt, 5000, 5000, assoc.local_tag);
    bedrock_proto::sctp_append_simple_chunk(pkt, bedrock_proto::SCTP_CHUNK_SHUTDOWN);
    bedrock_proto::sctp_finalize_packet(pkt);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt, rep, msg));
    assert(!assoc.established && !assoc.sack_tracker.initialized && assoc.sack_tracker.gap_count == 0);
}

fn test_sctp_cc_rtt_fast_recovery_and_timeout_wiring() {
    var assoc = bedrock_proto::SctpAssoc {
        established: true,
        local_tag:   0x12345678,
        remote_tag:  0x87654321,
        local_tsn:   1000,
    };
    var ring = bedrock_proto::SctpRetxRing {};
    bedrock_proto::sctp_init_cc(assoc, 65536);
    assert(bedrock_proto::sctp_can_send_data(assoc, 100));

    let t0: i64 = 10000000000;
    var pkt:         u8[>..] = [];
    var total_bytes: i64     = 0;
    for i in 5 {
        let tsn = assoc.local_tsn;
        let msg: u8[16] = [
            0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, i as u8,
        ];
        assert(bedrock_proto::sctp_build_data_packet(assoc, 5000, 5000, true, 0, msg, pkt));
        assert(bedrock_proto::sctp_retx_record(ring, assoc, tsn, pkt, t0));
        total_bytes += pkt.len;
    }
    assert(assoc.cc.flight_size == total_bytes);
    assert(assoc.cc.highest_tsn_sent == 1004);

    // SACK #1 (80 ms RTT): cum=1000, gap [2..4] -> RTT measured (srtt=80ms), flight reduced to TSN 1001.
    var sack: u8[>..] = [];
    let gs: u16[1] = [2];
    let ge: u16[1] = [4];
    build_sack_packet(assoc.local_tag, 1000, gs, ge, sack);
    assert(bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 80000000) == 0);
    assert(assoc.cc.has_rtt_sample && assoc.cc.srtt_ms == 80);
    assert(assoc.cc.flight_size == pkt.len);

    // SACK #2 and #3 trigger Fast Retransmit & Fast Recovery on TSN 1001.
    assert(bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 90000000) == 0);
    assert(bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 100000000) == 1);
    assert(assoc.cc.in_fast_recovery && assoc.cc.fast_retransmits == 1);
    assert(assoc.cc.fast_recovery_exit == 1004);
    assert(assoc.cc.flight_size == 0);

    // Popping fast retx re-adds flight bytes.
    var out: u8[>..] = [];
    assert(bedrock_proto::sctp_pop_fast_retx(ring, assoc, t0 + 100000000, out));
    assert(assoc.cc.flight_size == pkt.len);

    // Cum ACK 1004 exits fast recovery and drains flight_size to 0 (Karn skips RTT on retx TSN 1001).
    let no_gaps: u16[0] = [];
    build_sack_packet(assoc.local_tag, 1004, no_gaps, no_gaps, sack);
    let _ = bedrock_proto::sctp_process_packet_sacks(assoc, ring, sack, t0 + 300000000);
    assert(!assoc.cc.in_fast_recovery);
    assert(assoc.cc.flight_size == 0);
    assert(assoc.cc.srtt_ms == 80);

    // Verify timeout reduces cwnd to MTU and doubles RTO via sctp_cc_on_timeout.
    let tsn_to = assoc.local_tsn;
    let m_to: u8[8] = [1, 2, 3, 4, 5, 6, 7, 8];
    assert(bedrock_proto::sctp_build_data_packet(assoc, 5000, 5000, true, 0, m_to, pkt));
    assert(bedrock_proto::sctp_retx_record(ring, assoc, tsn_to, pkt, t0 + 400000000));
    let rto_before = assoc.rto_ns;
    assert(bedrock_proto::sctp_pop_rto_retx(ring, assoc, t0 + 400000000 + rto_before, out));
    assert(assoc.cc.cwnd == assoc.cc.mtu);
    assert(assoc.cc.timeouts == 1);
    assert(assoc.rto_ns == assoc.cc.rto_ms * bedrock_proto::SCTP_NS_PER_MS);
    assert(assoc.rto_ns == rto_before * 2);
    bedrock_proto::sctp_prepare_burst(assoc);
}

fn run_all() {
    test_sctp_retx_record_and_cum_ack();
    test_sctp_retx_gap_ack_and_fast_retx();
    test_sctp_retx_rto_backoff_and_max_retries();
    test_sctp_retx_tsn_wraparound_and_reset();
    test_sctp_inbound_ooo_sack_and_forward_tsn();
    test_sctp_cc_rtt_fast_recovery_and_timeout_wiring();
    print("[PASS] test_sctp_retx");
}
