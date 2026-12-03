// Unit tests for RakNet v11 MTU negotiation/clamping, fragmentation sizing,
// 24-bit modular sequence window, ACK/NACK range merging, and bounded retx ring.
namespace test_raknet_window;

import std;
import binary;
import lw.protocol.bedrock;
import lw.protocol.bedrock_packets;

fn test_mtu_clamping_and_negotiation() {
    // Clamping bounds: [576, 1492]
    assert(bedrock_proto::clamp_mtu(-100) == bedrock_proto::RAKNET_MTU_MIN);
    assert(bedrock_proto::clamp_mtu(0) == bedrock_proto::RAKNET_MTU_MIN);
    assert(bedrock_proto::clamp_mtu(400) == bedrock_proto::RAKNET_MTU_MIN);
    assert(bedrock_proto::clamp_mtu(575) == bedrock_proto::RAKNET_MTU_MIN);
    assert(bedrock_proto::clamp_mtu(576) == 576);
    assert(bedrock_proto::clamp_mtu(1200) == 1200);
    assert(bedrock_proto::clamp_mtu(1400) == 1400);
    assert(bedrock_proto::clamp_mtu(1492) == 1492);
    assert(bedrock_proto::clamp_mtu(1493) == bedrock_proto::RAKNET_MTU_MAX);
    assert(bedrock_proto::clamp_mtu(9000) == bedrock_proto::RAKNET_MTU_MAX);

    // Negotiation takes min(clamped_client, clamped_server) with zero defaults
    assert(bedrock_proto::negotiate_mtu(1200, 1492) == 1200);
    assert(bedrock_proto::negotiate_mtu(1492, 1200) == 1200);
    assert(bedrock_proto::negotiate_mtu(0, 1492) == bedrock_proto::RAKNET_MTU_DEFAULT);
    assert(bedrock_proto::negotiate_mtu(1450, 0) == 1450);
    assert(bedrock_proto::negotiate_mtu(0, 0) == bedrock_proto::RAKNET_MTU_DEFAULT);
    assert(bedrock_proto::negotiate_mtu(300, 1492) == bedrock_proto::RAKNET_MTU_MIN);
    assert(bedrock_proto::negotiate_mtu(9000, 1400) == 1400);
    assert(bedrock_proto::negotiate_mtu(9000, 9000) == bedrock_proto::RAKNET_MTU_MAX);
}

fn test_fragmentation_payload_sizing() {
    let c_min = bedrock_proto::max_fragment_payload(bedrock_proto::RAKNET_MTU_MIN);
    let c_def = bedrock_proto::max_fragment_payload(bedrock_proto::RAKNET_MTU_DEFAULT);
    let c_max = bedrock_proto::max_fragment_payload(bedrock_proto::RAKNET_MTU_MAX);
    let c_zero = bedrock_proto::max_fragment_payload(0);
    let c_low = bedrock_proto::max_fragment_payload(128);
    let c_jumbo = bedrock_proto::max_fragment_payload(9000);

    assert(c_min == 504);
    assert(c_def == 1328);
    assert(c_max == 1420);
    assert(c_zero == c_def);
    assert(c_low == c_min);
    assert(c_jumbo == c_max);

    // Wire-safety invariants: payload + header reserve <= effective MTU and + split header <= 1500
    assert(c_min + bedrock_proto::RAKNET_MTU_HEADER_RESERVE <= bedrock_proto::RAKNET_MTU_MIN);
    assert(c_def + bedrock_proto::RAKNET_MTU_HEADER_RESERVE <= bedrock_proto::RAKNET_MTU_DEFAULT);
    assert(c_max + bedrock_proto::RAKNET_MTU_HEADER_RESERVE <= bedrock_proto::RAKNET_MTU_MAX);
    assert(c_max + bedrock_proto::RAKNET_FRAME_OVERHEAD_SPLIT <= bedrock_proto::SPLIT_PART_CAP);

    // Split part count edge cases
    assert(bedrock_proto::split_part_count(0, c_def) == 0);
    assert(bedrock_proto::split_part_count(-5, c_def) == 0);
    assert(bedrock_proto::split_part_count(100, 0) == 0);
    assert(bedrock_proto::split_part_count(1, c_def) == 1);
    assert(bedrock_proto::split_part_count(c_def, c_def) == 1);
    assert(bedrock_proto::split_part_count(c_def + 1, c_def) == 2);
    assert(bedrock_proto::split_part_count(c_def * 3, c_def) == 3);
    assert(bedrock_proto::split_part_count(c_def * 3 + 1, c_def) == 4);
}

fn test_seq24_modular_arithmetic() {
    assert(bedrock_proto::seq24_mask(0x01000005) == 5);
    assert(bedrock_proto::seq24_mask(0xFFFFFFFF) == bedrock_proto::RAKNET_SEQ_MASK);

    assert(bedrock_proto::seq24_diff(10, 10) == 0);
    assert(bedrock_proto::seq24_diff(15, 10) == 5);
    assert(bedrock_proto::seq24_diff(10, 15) == -5);

    // Wraparound across 0xFFFFFF -> 0x000000
    assert(bedrock_proto::seq24_diff(0, 0x00FFFFFF) == 1);
    assert(bedrock_proto::seq24_diff(0x00FFFFFF, 0) == -1);
    assert(bedrock_proto::seq24_diff(2, 0x00FFFFFE) == 4);
    assert(bedrock_proto::seq24_diff(0x00FFFFFE, 2) == -4);

    assert(bedrock_proto::seq24_dist_fwd(0x00FFFFFE, 2) == 4);
    assert(bedrock_proto::seq24_dist_fwd(100, 50) >= bedrock_proto::RAKNET_SEQ_HALF);
}

fn test_recv_window_ordering_dups_oow_and_wrap() {
    var win = bedrock_proto::RakRecvWindow {};

    // In-order start at 0
    assert(bedrock_proto::rak_recv_window_accept(win, 0) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(win.initialized && win.base_seq == 1 && win.highest_seq == 0);

    // Out-of-order arrivals leave gap at 1 and 4
    assert(bedrock_proto::rak_recv_window_accept(win, 2) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(bedrock_proto::rak_recv_window_accept(win, 3) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(bedrock_proto::rak_recv_window_accept(win, 5) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(win.base_seq == 1 && win.highest_seq == 5);

    // Duplicate inside bitmap and behind base_seq
    assert(bedrock_proto::rak_recv_window_accept(win, 2) == bedrock_proto::RAK_SEQ_DUPLICATE);
    assert(bedrock_proto::rak_recv_window_accept(win, 0) == bedrock_proto::RAK_SEQ_DUPLICATE);
    assert(win.dup_count == 2);

    // Out-of-window ahead (>= base + 512) and stale behind (< base - 512)
    assert(bedrock_proto::rak_recv_window_accept(win, 1 + 512) == bedrock_proto::RAK_SEQ_OUT_OF_WINDOW);
    assert(bedrock_proto::rak_recv_window_accept(win, 50000) == bedrock_proto::RAK_SEQ_OUT_OF_WINDOW);
    assert(bedrock_proto::rak_recv_window_accept(win, bedrock_proto::seq24_mask(0x00FFFFFF - 600)) == bedrock_proto::RAK_SEQ_OUT_OF_WINDOW);
    assert(win.oow_count == 3);

    // Exact upper window edge (base + 511) is accepted
    assert(bedrock_proto::rak_recv_window_accept(win, 1 + 511) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(bedrock_proto::rak_recv_window_accept(win, 1 + 511) == bedrock_proto::RAK_SEQ_DUPLICATE);

    // Closing gaps advances base_seq across contiguous runs
    assert(bedrock_proto::rak_recv_window_accept(win, 1) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(win.base_seq == 4);
    assert(bedrock_proto::rak_recv_window_accept(win, 4) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(win.base_seq == 6);

    // Multi-word (>64 bits) contiguous shift
    bedrock_proto::rak_recv_window_reset(win);
    assert(bedrock_proto::rak_recv_window_accept(win, 100) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(win.base_seq == 101);
    var s: u32 = 102;
    while s <= 171 {
        assert(bedrock_proto::rak_recv_window_accept(win, s) == bedrock_proto::RAK_SEQ_ACCEPT);
        s++;
    }
    assert(win.base_seq == 101);
    assert(bedrock_proto::rak_recv_window_accept(win, 101) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(win.base_seq == 172);

    // 24-bit wraparound across 0xFFFFFF -> 0x000000
    bedrock_proto::rak_recv_window_reset(win);
    assert(bedrock_proto::rak_recv_window_accept(win, 0x00FFFFFD) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(bedrock_proto::rak_recv_window_accept(win, 0x00FFFFFF) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(bedrock_proto::rak_recv_window_accept(win, 0x00000000) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(bedrock_proto::rak_recv_window_accept(win, 0x00000001) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(win.base_seq == 0x00FFFFFE);
    assert(bedrock_proto::rak_recv_window_accept(win, 0x00FFFFFE) == bedrock_proto::RAK_SEQ_ACCEPT);
    assert(win.base_seq == 0x00000002);
}

fn test_ack_nack_range_merging_and_budget() {
    var pkt: u8[>..] = [];

    // Unsorted + duplicate sequences merge into two compact ranges: [2..5] and [10..12]
    let seqs: u32[8] = [5, 2, 3, 4, 2, 10, 12, 11];
    let rc = bedrock_proto::encode_ack_nack_merged(pkt, false, seqs, 1400);
    assert(rc == 2);
    assert(pkt[0] == bedrock_packets::RAK_ACK);
    let hdr_cnt, ok_h = binary::read_u16be(pkt, 1);
    assert(ok_h && hdr_cnt == 2);
    // Record 0: range [2..5]
    assert(pkt[3] == 0);
    let r0s, ok0s = bedrock_packets::read_u24le(pkt, 4);
    let r0e, ok0e = bedrock_packets::read_u24le(pkt, 7);
    assert(ok0s && ok0e && r0s == 2 && r0e == 5);
    // Record 1: range [10..12]
    assert(pkt[10] == 0);
    let r1s, ok1s = bedrock_packets::read_u24le(pkt, 11);
    let r1e, ok1e = bedrock_packets::read_u24le(pkt, 14);
    assert(ok1s && ok1e && r1s == 10 && r1e == 12);
    assert(pkt.len == 17);

    // 24-bit wraparound splits cleanly into [0xFFFFFE..0xFFFFFF] and [0..1]
    pkt.clear();
    let wrap_seqs: u32[4] = [1, 0x00FFFFFE, 0, 0x00FFFFFF];
    let wrc = bedrock_proto::encode_ack_nack_merged(pkt, true, wrap_seqs, 1400);
    assert(wrc == 2);
    assert(pkt[0] == bedrock_packets::RAK_NACK);
    let ws0, _ = bedrock_packets::read_u24le(pkt, 4);
    let we0, _ = bedrock_packets::read_u24le(pkt, 7);
    let ws1, _ = bedrock_packets::read_u24le(pkt, 11);
    let we1, _ = bedrock_packets::read_u24le(pkt, 14);
    assert(ws0 == 0x00FFFFFE && we0 == 0x00FFFFFF);
    assert(ws1 == 0 && we1 == 1);

    // MTU budget cap: max_bytes = 12 allows header (3B) + 1 range (7B) = 10B, not 2nd range
    pkt.clear();
    let brc = bedrock_proto::encode_ack_nack_merged(pkt, false, seqs, 12);
    assert(brc == 1 && pkt.len == 10);

    // NACK gap extraction from RakRecvWindow (normal + wraparound)
    var win = bedrock_proto::RakRecvWindow {};
    let _ = bedrock_proto::rak_recv_window_accept(win, 0);
    let _ = bedrock_proto::rak_recv_window_accept(win, 3);
    let _ = bedrock_proto::rak_recv_window_accept(win, 4);
    let _ = bedrock_proto::rak_recv_window_accept(win, 7);
    pkt.clear();
    let nrc = bedrock_proto::rak_recv_window_encode_nacks(win, pkt, 1400);
    assert(nrc == 2);
    assert(pkt[0] == bedrock_packets::RAK_NACK);
    let ns0, _ = bedrock_packets::read_u24le(pkt, 4);
    let ne0, _ = bedrock_packets::read_u24le(pkt, 7);
    let ns1, _ = bedrock_packets::read_u24le(pkt, 11);
    let ne1, _ = bedrock_packets::read_u24le(pkt, 14);
    assert(ns0 == 1 && ne0 == 2);
    assert(ns1 == 5 && ne1 == 6);

    // Wraparound NACK gap extraction: recv 0xFFFFFD and 0x000002 -> gaps [0xFFFFFE..0xFFFFFF] & [0..1]
    bedrock_proto::rak_recv_window_reset(win);
    let _ = bedrock_proto::rak_recv_window_accept(win, 0x00FFFFFD);
    let _ = bedrock_proto::rak_recv_window_accept(win, 0x00000002);
    pkt.clear();
    let wnrc = bedrock_proto::rak_recv_window_encode_nacks(win, pkt, 1400);
    assert(wnrc == 2);
    let wns0, _ = bedrock_packets::read_u24le(pkt, 4);
    let wne0, _ = bedrock_packets::read_u24le(pkt, 7);
    let wns1, _ = bedrock_packets::read_u24le(pkt, 11);
    let wne1, _ = bedrock_packets::read_u24le(pkt, 14);
    assert(wns0 == 0x00FFFFFE && wne0 == 0x00FFFFFF);
    assert(wns1 == 0 && wne1 == 1);
}

fn test_retx_window_ack_nack_and_bounds() {
    var srv = bedrock_proto::Server {};
    let pidx = bedrock_proto::ensure_peer(srv, "127.0.0.1", 21400);
    assert(pidx == 0);
    bedrock_proto::reset_peer_retx(pidx);
    bedrock_proto::reset_retx_window(pidx);

    let dummy_frame: u8[8] = [0x84, 0, 0, 0, 0x60, 0, 8, 0xFE];

    // Store 10 frames [0..9]
    var seq: u32 = 0;
    while seq < 10 {
        bedrock_proto::retx_store(pidx, seq, dummy_frame);
        seq++;
    }
    assert(bedrock_proto::retx_in_flight(pidx) == 10);

    // Merged ACK for [0..4] and [7..9] leaves only 5 and 6 in flight
    var ack_pkt: u8[>..] = [];
    let ack_seqs: u32[8] = [0, 1, 2, 3, 4, 7, 8, 9];
    assert(bedrock_proto::encode_ack_nack_merged(ack_pkt, false, ack_seqs, 1400) == 2);
    bedrock_proto::handle_ack_nack(srv, pidx, ack_pkt, false);
    assert(bedrock_proto::retx_in_flight(pidx) == 2);
    assert(bedrock_proto::g_rak_retx_win[pidx].ack_cleared == 8);
    assert(bedrock_proto::g_retx[pidx].entries[5].valid && bedrock_proto::g_retx[pidx].entries[6].valid);
    assert(!bedrock_proto::g_retx[pidx].entries[0].valid && !bedrock_proto::g_retx[pidx].entries[9].valid);

    // Duplicate ACK does not underflow in_flight and increments dup_or_oow_acks
    let prev_dup = bedrock_proto::g_rak_retx_win[pidx].dup_or_oow_acks;
    bedrock_proto::handle_ack_nack(srv, pidx, ack_pkt, false);
    assert(bedrock_proto::retx_in_flight(pidx) == 2);
    assert(bedrock_proto::g_rak_retx_win[pidx].dup_or_oow_acks == prev_dup + 8);

    // Inverted malformed ACK range (start=100, end=50) is rejected in O(1)
    var bad_ack: u8[>..] = [];
    bad_ack.push(bedrock_packets::RAK_ACK);
    binary::write_u16be(bad_ack, 1);
    bad_ack.push(0);
    bedrock_packets::write_u24le(bad_ack, 100);
    bedrock_packets::write_u24le(bad_ack, 50);
    let prev_dup2 = bedrock_proto::g_rak_retx_win[pidx].dup_or_oow_acks;
    bedrock_proto::handle_ack_nack(srv, pidx, bad_ack, false);
    assert(bedrock_proto::retx_in_flight(pidx) == 2);
    assert(bedrock_proto::g_rak_retx_win[pidx].dup_or_oow_acks == prev_dup2 + 1);

    // NACK increments retries; hitting max retries expires frame
    var nack_pkt: u8[>..] = [];
    let nack_seqs: u32[2] = [5, 6];
    assert(bedrock_proto::encode_ack_nack_merged(nack_pkt, true, nack_seqs, 1400) == 1);
    bedrock_proto::handle_ack_nack(srv, pidx, nack_pkt, true);
    assert(bedrock_proto::g_retx[pidx].entries[5].retries == 1);
    assert(bedrock_proto::g_retx[pidx].entries[6].retries == 1);
    assert(bedrock_proto::g_rak_retx_win[pidx].nack_resends == 2);

    bedrock_proto::g_retx[pidx].entries[5].retries = bedrock_proto::RAKNET_RETX_MAX_RETRIES;
    bedrock_proto::handle_ack_nack(srv, pidx, nack_pkt, true);
    assert(!bedrock_proto::g_retx[pidx].entries[5].valid);
    assert(bedrock_proto::retx_in_flight(pidx) == 1);
    assert(bedrock_proto::g_rak_retx_win[pidx].expired_frames == 1);

    // 24-bit wraparound store & ACK
    bedrock_proto::reset_peer_retx(pidx);
    bedrock_proto::reset_retx_window(pidx);
    bedrock_proto::retx_store(pidx, 0x00FFFFFE, dummy_frame);
    bedrock_proto::retx_store(pidx, 0x00FFFFFF, dummy_frame);
    bedrock_proto::retx_store(pidx, 0x01000000, dummy_frame); // masks to 0
    bedrock_proto::retx_store(pidx, 0x01000001, dummy_frame); // masks to 1
    assert(bedrock_proto::retx_in_flight(pidx) == 4);
    ack_pkt.clear();
    let wrap_ack_seqs: u32[4] = [0x00FFFFFE, 0x00FFFFFF, 0, 1];
    assert(bedrock_proto::encode_ack_nack_merged(ack_pkt, false, wrap_ack_seqs, 1400) == 2);
    bedrock_proto::handle_ack_nack(srv, pidx, ack_pkt, false);
    assert(bedrock_proto::retx_in_flight(pidx) == 0);

    // NACK burst cap per packet (<= 32 resends even for 40-frame NACK range)
    bedrock_proto::reset_peer_retx(pidx);
    bedrock_proto::reset_retx_window(pidx);
    var i: u32 = 0;
    while i < 40 {
        bedrock_proto::retx_store(pidx, i, dummy_frame);
        i++;
    }
    var big_nack: u8[>..] = [];
    big_nack.push(bedrock_packets::RAK_NACK);
    binary::write_u16be(big_nack, 1);
    big_nack.push(0);
    bedrock_packets::write_u24le(big_nack, 0);
    bedrock_packets::write_u24le(big_nack, 39);
    bedrock_proto::handle_ack_nack(srv, pidx, big_nack, true);
    assert(bedrock_proto::g_rak_retx_win[pidx].nack_resends == (bedrock_proto::RAKNET_MAX_NACK_RESENDS_PER_PKT as u32));

    // Soft-cap indicator at RETX_SLOTS / 2 (256)
    bedrock_proto::reset_peer_retx(pidx);
    bedrock_proto::reset_retx_window(pidx);
    var k: u32 = 0;
    while k < 256 {
        bedrock_proto::retx_store(pidx, k, dummy_frame);
        k++;
    }
    assert(bedrock_proto::retx_window_over_soft_cap(pidx));
    var one_ack: u8[>..] = [];
    bedrock_packets::encode_ack_single(one_ack, false, 0);
    bedrock_proto::handle_ack_nack(srv, pidx, one_ack, false);
    assert(!bedrock_proto::retx_window_over_soft_cap(pidx));

    // Clean up global peer buffers
    bedrock_proto::reset_peer_retx(pidx);
    bedrock_proto::reset_retx_window(pidx);
}

fn run_all() {
    test_mtu_clamping_and_negotiation();
    test_fragmentation_payload_sizing();
    test_seq24_modular_arithmetic();
    test_recv_window_ordering_dups_oow_and_wrap();
    test_ack_nack_range_merging_and_budget();
    test_retx_window_ack_nack_and_bounds();
    print("[PASS] test_raknet_window");
}
