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

fn run_all() {
    test_sctp_retx_record_and_cum_ack();
    test_sctp_retx_gap_ack_and_fast_retx();
    test_sctp_retx_rto_backoff_and_max_retries();
    test_sctp_retx_tsn_wraparound_and_reset();
    print("[PASS] test_sctp_retx");
}
