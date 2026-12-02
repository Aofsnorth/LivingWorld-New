// Unit Tests for RFC 4960 / RFC 9260 SCTP Congestion Control & RTT/RTO Estimator (sctp_cc.goose).
namespace test_sctp_cc;

import std;
import lw.protocol.bedrock.nethernet.sctp_cc;

fn run_all() {
    test_initial_cwnd_and_init();
    test_slow_start_and_app_limited();
    test_congestion_avoidance_and_partial_bytes();
    test_fast_recovery_and_tsn_wrap();
    test_timeout_and_rto_backoff();
    test_rtt_srtt_rttvar_rto();
    test_send_window_max_burst_and_idle_decay();
    print("[PASS] test_sctp_cc");
}

fn test_initial_cwnd_and_init() {
    // RFC 4960 s7.2.1: min(4 * MTU, max(2 * MTU, 4380))
    assert(bedrock_proto::sctp_cc_initial_cwnd(1200) == 4380);
    assert(bedrock_proto::sctp_cc_initial_cwnd(1500) == 4380);
    assert(bedrock_proto::sctp_cc_initial_cwnd(1000) == 4000);
    assert(bedrock_proto::sctp_cc_initial_cwnd(2500) == 5000);
    // Clamping below min MTU (512 -> 4*512 = 2048)
    assert(bedrock_proto::sctp_cc_initial_cwnd(100) == 2048);

    var cc = bedrock_proto::SctpCcState {};
    bedrock_proto::sctp_cc_init(cc, 1200, 65536);
    assert(cc.mtu == 1200);
    assert(cc.cwnd == 4380);
    assert(cc.ssthresh == 65536);
    assert(cc.peer_rwnd == 65536);
    assert(cc.flight_size == 0);
    assert(cc.rto_ms == bedrock_proto::SCTP_CC_RTO_INITIAL_MS);
    assert(!cc.in_fast_recovery);
    assert(bedrock_proto::sctp_cc_phase(cc) == bedrock_proto::SCTP_CC_PHASE_SLOW_START);
}

fn test_slow_start_and_app_limited() {
    var cc = bedrock_proto::SctpCcState {};
    bedrock_proto::sctp_cc_init(cc, 1200, 65536);

    // Application-limited send: flight (1200) < cwnd (4380) -> cwnd must NOT grow
    bedrock_proto::sctp_cc_on_send(cc, 1, 1200, 100);
    assert(cc.flight_size == 1200);
    bedrock_proto::sctp_cc_on_sack(cc, 1, true, 1200, 65536);
    assert(cc.flight_size == 0);
    assert(cc.cwnd == 4380);

    // Fully utilize cwnd: 4 * 1200 = 4800 >= 4380
    bedrock_proto::sctp_cc_on_send(cc, 2, 1200, 200);
    bedrock_proto::sctp_cc_on_send(cc, 3, 1200, 200);
    bedrock_proto::sctp_cc_on_send(cc, 4, 1200, 200);
    bedrock_proto::sctp_cc_on_send(cc, 5, 1200, 200);
    assert(cc.flight_size == 4800);

    // Duplicate SACK (cum_tsn_advanced = false) must NOT grow cwnd
    bedrock_proto::sctp_cc_on_sack(cc, 1, false, 0, 65536);
    assert(cc.cwnd == 4380);

    // Cumulative SACK acking 2400 bytes -> capped at 1 * MTU (1200) per SACK in Slow Start
    bedrock_proto::sctp_cc_on_sack(cc, 3, true, 2400, 65536);
    assert(cc.flight_size == 2400);
    assert(cc.cwnd == 4380 + 1200);
    assert(cc.total_bytes_acked == 3600);
}

fn test_congestion_avoidance_and_partial_bytes() {
    var cc = bedrock_proto::SctpCcState {};
    bedrock_proto::sctp_cc_init(cc, 1200, 65536);
    cc.ssthresh = 4800;
    cc.cwnd = 6000;
    assert(bedrock_proto::sctp_cc_phase(cc) == bedrock_proto::SCTP_CC_PHASE_CONG_AVOID);

    // Fill window: 6000 bytes in flight
    bedrock_proto::sctp_cc_on_send(cc, 10, 3000, 100);
    bedrock_proto::sctp_cc_on_send(cc, 11, 3000, 100);
    assert(cc.flight_size == 6000);

    // Ack 3000 -> partial_bytes_acked = 3000 < 6000 -> no cwnd growth yet
    bedrock_proto::sctp_cc_on_sack(cc, 10, true, 3000, 65536);
    assert(cc.cwnd == 6000);
    assert(cc.partial_bytes_acked == 3000);

    // Refill window to 6000 so flight_before >= cwnd on next SACK
    bedrock_proto::sctp_cc_on_send(cc, 12, 3000, 120);
    assert(cc.flight_size == 6000);

    // Ack 3000 -> partial_bytes_acked = 6000 >= cwnd (6000) -> cwnd += 1200, partial = 0
    bedrock_proto::sctp_cc_on_sack(cc, 11, true, 3000, 65536);
    assert(cc.cwnd == 7200);
    assert(cc.partial_bytes_acked == 0);

    // Ack remaining 3000 -> flight_size == 0 resets partial_bytes_acked to 0
    bedrock_proto::sctp_cc_on_sack(cc, 12, true, 3000, 65536);
    assert(cc.flight_size == 0);
    assert(cc.partial_bytes_acked == 0);
}

fn test_fast_recovery_and_tsn_wrap() {
    var cc = bedrock_proto::SctpCcState {};
    bedrock_proto::sctp_cc_init(cc, 1200, 65536);
    cc.cwnd = 12000;
    cc.ssthresh = 65536;

    // Send TSNs wrapping across 32-bit boundary: 0xFFFFFFFE, 0xFFFFFFFF, 0, 1
    bedrock_proto::sctp_cc_on_send(cc, 0xFFFFFFFE, 1200, 100);
    bedrock_proto::sctp_cc_on_send(cc, 0xFFFFFFFF, 1200, 100);
    bedrock_proto::sctp_cc_on_send(cc, 0, 1200, 100);
    bedrock_proto::sctp_cc_on_send(cc, 1, 1200, 100);
    assert(cc.highest_tsn_sent == 1);

    // First fast retransmit enters fast recovery and halves cwnd (12000 / 2 = 6000 >= 4*1200)
    assert(bedrock_proto::sctp_cc_on_fast_retransmit(cc, 1200));
    assert(cc.in_fast_recovery);
    assert(cc.fast_recovery_exit == 1);
    assert(cc.ssthresh == 6000);
    assert(cc.cwnd == 6000);
    assert(cc.flight_size == 3600);
    assert(cc.fast_retransmits == 1);
    assert(bedrock_proto::sctp_cc_phase(cc) == bedrock_proto::SCTP_CC_PHASE_FAST_RECOVERY);

    // Second fast retransmit during same recovery window MUST NOT halve cwnd again
    assert(!bedrock_proto::sctp_cc_on_fast_retransmit(cc, 1200));
    assert(cc.cwnd == 6000);
    assert(cc.ssthresh == 6000);
    assert(cc.fast_retransmits == 1);

    // SACK up to 0 (still before fast_recovery_exit = 1) keeps fast recovery active
    bedrock_proto::sctp_cc_on_sack(cc, 0, true, 1200, 65536);
    assert(cc.in_fast_recovery);
    assert(cc.cwnd == 6000);

    // SACK reaching fast_recovery_exit = 1 exits fast recovery
    bedrock_proto::sctp_cc_on_sack(cc, 1, true, 1200, 65536);
    assert(!cc.in_fast_recovery);
    assert(bedrock_proto::sctp_cc_phase(cc) == bedrock_proto::SCTP_CC_PHASE_SLOW_START);

    // Explicit serial arithmetic wrap checks
    assert(bedrock_proto::sctp_cc_tsn_after(0, 0xFFFFFFFF));
    assert(bedrock_proto::sctp_cc_tsn_after(1, 0xFFFFFFFE));
    assert(!bedrock_proto::sctp_cc_tsn_after(0xFFFFFFFF, 0));
    assert(bedrock_proto::sctp_cc_tsn_ge(1, 1));
    assert(bedrock_proto::sctp_cc_tsn_ge(2, 0xFFFFFFFF));
}

fn test_timeout_and_rto_backoff() {
    var cc = bedrock_proto::SctpCcState {};
    bedrock_proto::sctp_cc_init(cc, 1200, 65536);
    cc.cwnd = 14400;
    bedrock_proto::sctp_cc_on_send(cc, 50, 2400, 500);
    assert(bedrock_proto::sctp_cc_on_fast_retransmit(cc, 1200));
    assert(cc.in_fast_recovery);

    // T3-rtx timeout clears fast recovery, sets ssthresh = max(cwnd/2, 4*mtu), cwnd = mtu, doubles RTO
    // cwnd was 7200 after fast_retransmit -> 7200/2 = 3600 < 4800 -> ssthresh = 4800
    bedrock_proto::sctp_cc_on_timeout(cc, 1200);
    assert(!cc.in_fast_recovery);
    assert(cc.ssthresh == 4800);
    assert(cc.cwnd == 1200);
    assert(cc.flight_size == 0);
    assert(cc.rto_ms == 2000);
    assert(cc.rto_backoff_count == 1);
    assert(cc.timeouts == 1);
    assert(!bedrock_proto::sctp_cc_is_max_retrans_exceeded(cc));

    // Repeated timeouts double RTO up to 60000 ms cap and trip max_retrans at 10
    for _ in 9 {
        bedrock_proto::sctp_cc_on_timeout(cc, 0);
    }
    assert(cc.rto_ms == bedrock_proto::SCTP_CC_RTO_MAX_MS);
    assert(cc.rto_backoff_count == bedrock_proto::SCTP_CC_MAX_RETRANS);
    assert(bedrock_proto::sctp_cc_is_max_retrans_exceeded(cc));
}

fn test_rtt_srtt_rttvar_rto() {
    var cc = bedrock_proto::SctpCcState {};
    bedrock_proto::sctp_cc_init(cc, 1200, 65536);

    // Negative sample is ignored
    bedrock_proto::sctp_cc_update_rtt(cc, -50);
    assert(!cc.has_rtt_sample);

    // First sample: R = 400ms -> SRTT = 400, RTTVAR = 200, raw RTO = 400 + 800 = 1200ms
    bedrock_proto::sctp_cc_update_rtt(cc, 400);
    assert(cc.has_rtt_sample);
    assert(cc.srtt_ms == 400);
    assert(cc.rttvar_ms == 200);
    assert(cc.rto_ms == 1200);

    // Second sample: R' = 480ms -> diff = 80
    // RTTVAR = (3*200 + 80)/4 = 170
    // SRTT   = (7*400 + 480)/8 = 410
    // RTO    = 410 + 4*170 = 1090ms
    bedrock_proto::sctp_cc_update_rtt(cc, 480);
    assert(cc.rttvar_ms == 170);
    assert(cc.srtt_ms == 410);
    assert(cc.rto_ms == 1090);

    // Low RTT clamps to rto_min_ms (1000ms default)
    var cc_low = bedrock_proto::SctpCcState {};
    bedrock_proto::sctp_cc_init(cc_low, 1200, 65536);
    bedrock_proto::sctp_cc_update_rtt(cc_low, 20);
    assert(cc_low.srtt_ms == 20);
    assert(cc_low.rttvar_ms == 10);
    assert(cc_low.rto_ms == 1000);

    // Custom low-latency RTO bounds clamp live RTO immediately
    assert(!bedrock_proto::sctp_cc_set_rto_bounds(cc_low, 0, 5000));
    assert(!bedrock_proto::sctp_cc_set_rto_bounds(cc_low, 500, 200));
    assert(bedrock_proto::sctp_cc_set_rto_bounds(cc_low, 200, 10000));
    bedrock_proto::sctp_cc_update_rtt(cc_low, 20);
    assert(cc_low.rto_ms == 200);

    // Huge RTT clamps to rto_max_ms
    bedrock_proto::sctp_cc_update_rtt(cc_low, 50000);
    assert(cc_low.rto_ms == 10000);
}

fn test_send_window_max_burst_and_idle_decay() {
    var cc = bedrock_proto::SctpCcState {};
    bedrock_proto::sctp_cc_init(cc, 1200, 4800);

    // Zero bytes or zero peer_rwnd cannot send
    assert(!bedrock_proto::sctp_cc_can_send(cc, 0));
    assert(!bedrock_proto::sctp_cc_can_send(cc, -10));
    assert(bedrock_proto::sctp_cc_effective_window(cc) == 4380);
    assert(bedrock_proto::sctp_cc_available_window(cc) == 4380);

    // When flight_size == 0 and peer_rwnd > 0, one packet is always allowed
    assert(bedrock_proto::sctp_cc_can_send(cc, 1200));
    bedrock_proto::sctp_cc_on_send(cc, 1, 3600, 1000);
    assert(bedrock_proto::sctp_cc_available_window(cc) == 780);
    assert(bedrock_proto::sctp_cc_can_send(cc, 780));
    assert(!bedrock_proto::sctp_cc_can_send(cc, 781));

    // Peer advertises zero window -> blocks sending
    bedrock_proto::sctp_cc_on_sack(cc, 1, true, 3600, 0);
    assert(cc.flight_size == 0);
    assert(cc.peer_rwnd == 0);
    assert(!bedrock_proto::sctp_cc_can_send(cc, 100));

    // Max.Burst caps cwnd to flight_size + 4 * MTU
    cc.peer_rwnd = 65536;
    cc.cwnd = 24000;
    cc.flight_size = 1200;
    bedrock_proto::sctp_cc_apply_max_burst(cc);
    assert(cc.cwnd == 1200 + 4 * 1200);

    // Idle decay: when flight == 0 and elapsed >= rto_ms, cwnd halves down to 4 * MTU floor
    cc.flight_size = 0;
    cc.cwnd = 16000;
    cc.last_send_ms = 1000;
    cc.has_last_send = true;
    cc.rto_ms = 1000;
    assert(!bedrock_proto::sctp_cc_on_idle(cc, 1500));
    assert(cc.cwnd == 16000);
    assert(bedrock_proto::sctp_cc_on_idle(cc, 2000));
    assert(cc.cwnd == 8000);
    assert(bedrock_proto::sctp_cc_on_idle(cc, 3000));
    assert(cc.cwnd == 4800);
    // Already at 4 * MTU floor -> returns false
    assert(!bedrock_proto::sctp_cc_on_idle(cc, 5000));
    assert(cc.cwnd == 4800);
}
