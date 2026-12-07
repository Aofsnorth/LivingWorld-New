// Pure-Goose RFC 4960 / RFC 9260 SCTP Congestion Control and RTT/RTO Estimator
// for Bedrock 26.66 (Protocol 2225) NetherNet DataChannel transport.
// Fixed-size, zero-allocation state machine designed for direct embedding in SctpAssoc.
namespace bedrock_proto;

import std;

// --- RFC 4960 / RFC 9260 Congestion Control & Timer Constants ---

const SCTP_CC_DEFAULT_MTU:   i64 = 1200;
const SCTP_CC_MIN_MTU:       i64 = 512;
const SCTP_CC_MAX_MTU:       i64 = 65535;
const SCTP_CC_DEFAULT_RWND:  i64 = 262144;
const SCTP_CC_INIT_CWND_CAP: i64 = 4380;

const SCTP_CC_RTO_INITIAL_MS: i64 = 1000;
const SCTP_CC_RTO_MIN_MS:     i64 = 1000;
const SCTP_CC_RTO_MAX_MS:     i64 = 60000;

const SCTP_CC_MAX_BURST:       i64 = 4;
const SCTP_CC_FAST_RTX_THRESH: i64 = 3;
const SCTP_CC_MAX_RETRANS:     i64 = 10;

// Congestion control phase tags
const SCTP_CC_PHASE_SLOW_START:    u8 = 0;
const SCTP_CC_PHASE_CONG_AVOID:    u8 = 1;
const SCTP_CC_PHASE_FAST_RECOVERY: u8 = 2;

// Fixed-size per-association congestion control and RTT/RTO state.
struct SctpCcState {
    mtu:                 i64 = SCTP_CC_DEFAULT_MTU,
    cwnd:                i64 = SCTP_CC_INIT_CWND_CAP,
    ssthresh:            i64 = SCTP_CC_DEFAULT_RWND,
    partial_bytes_acked: i64 = 0,
    flight_size:         i64 = 0,
    peer_rwnd:           i64 = SCTP_CC_DEFAULT_RWND,

    in_fast_recovery:   bool = false,
    fast_recovery_exit: u32  = 0,
    highest_tsn_sent:   u32  = 0,
    has_sent_tsn:       bool = false,

    has_rtt_sample: bool = false,
    srtt_ms:        i64  = 0,
    rttvar_ms:      i64  = 0,
    rto_ms:         i64  = SCTP_CC_RTO_INITIAL_MS,
    rto_min_ms:     i64  = SCTP_CC_RTO_MIN_MS,
    rto_max_ms:     i64  = SCTP_CC_RTO_MAX_MS,

    rto_backoff_count: i64  = 0,
    last_send_ms:      i64  = 0,
    has_last_send:     bool = false,

    total_bytes_acked: i64 = 0,
    fast_retransmits:  i64 = 0,
    timeouts:          i64 = 0,
}

// --- Wrap-Safe RFC 1982 Serial TSN Arithmetic ---

fn sctp_cc_tsn_after(a: u32, b: u32) -> bool {
    if a == b { return false; }
    if a > b { return (a - b) < 0x80000000; }
    return (b - a) > 0x80000000;
}

fn sctp_cc_tsn_ge(a: u32, b: u32) -> bool {
    return a == b || sctp_cc_tsn_after(a, b);
}

// --- Initialization & Configuration ---

fn sctp_cc_clamp_mtu(mtu: i64) -> i64 {
    if mtu < SCTP_CC_MIN_MTU { return SCTP_CC_MIN_MTU; }
    if mtu > SCTP_CC_MAX_MTU { return SCTP_CC_MAX_MTU; }
    return mtu;
}

// RFC 4960 s7.2.1 / RFC 9260 s7.2.1:
// Initial cwnd = min(4 * MTU, max(2 * MTU, 4380))
fn sctp_cc_initial_cwnd(mtu: i64) -> i64 {
    let m = sctp_cc_clamp_mtu(mtu);
    let upper = 4 * m;
    let lower = max(2 * m, SCTP_CC_INIT_CWND_CAP);
    return min(upper, lower);
}

fn sctp_cc_init(cc: SctpCcState&, mtu: i64, peer_rwnd: i64) {
    let m = sctp_cc_clamp_mtu(mtu);
    let min_thresh = 4 * m;
    let actual_rwnd = if peer_rwnd > 0 { peer_rwnd } else { SCTP_CC_DEFAULT_RWND };
    cc.mtu = m;
    cc.cwnd = sctp_cc_initial_cwnd(m);
    cc.ssthresh = max(actual_rwnd, min_thresh);
    cc.partial_bytes_acked = 0;
    cc.flight_size = 0;
    cc.peer_rwnd = actual_rwnd;

    cc.in_fast_recovery = false;
    cc.fast_recovery_exit = 0;
    cc.highest_tsn_sent = 0;
    cc.has_sent_tsn = false;

    cc.has_rtt_sample = false;
    cc.srtt_ms = 0;
    cc.rttvar_ms = 0;
    cc.rto_ms = SCTP_CC_RTO_INITIAL_MS;
    cc.rto_min_ms = SCTP_CC_RTO_MIN_MS;
    cc.rto_max_ms = SCTP_CC_RTO_MAX_MS;

    cc.rto_backoff_count = 0;
    cc.last_send_ms = 0;
    cc.has_last_send = false;

    cc.total_bytes_acked = 0;
    cc.fast_retransmits = 0;
    cc.timeouts = 0;
}

fn sctp_cc_set_rto_bounds(cc: SctpCcState&, min_ms: i64, max_ms: i64) -> bool {
    if min_ms < 1 || max_ms < min_ms { return false; }
    cc.rto_min_ms = min_ms;
    cc.rto_max_ms = max_ms;
    if cc.rto_ms < min_ms {
        cc.rto_ms = min_ms;
    } else if cc.rto_ms > max_ms {
        cc.rto_ms = max_ms;
    }
    return true;
}

// --- State Inspection & Window Queries ---

fn sctp_cc_phase(cc: SctpCcState&) -> u8 {
    if cc.in_fast_recovery { return SCTP_CC_PHASE_FAST_RECOVERY; }
    if cc.cwnd <= cc.ssthresh { return SCTP_CC_PHASE_SLOW_START; }
    return SCTP_CC_PHASE_CONG_AVOID;
}

fn sctp_cc_effective_window(cc: SctpCcState&) -> i64 {
    let w = min(cc.cwnd, cc.peer_rwnd);
    if w < 0 { return 0; }
    return w;
}

fn sctp_cc_available_window(cc: SctpCcState&) -> i64 {
    let eff = sctp_cc_effective_window(cc);
    if eff <= cc.flight_size { return 0; }
    return eff - cc.flight_size;
}

// RFC 4960 s6.1(A): When nothing is in flight and peer_rwnd > 0, allow one packet
// to prevent deadlock when cwnd == MTU; otherwise enforce flight + bytes <= min(cwnd, peer_rwnd).
fn sctp_cc_can_send(cc: SctpCcState&, bytes: i64) -> bool {
    if bytes <= 0 || cc.peer_rwnd <= 0 { return false; }
    if cc.flight_size == 0 { return true; }
    let eff = sctp_cc_effective_window(cc);
    return cc.flight_size <= eff && bytes <= eff - cc.flight_size;
}

// RFC 4960 s7.2.4 / RFC 9260 s7.2.4 Max.Burst cap before transmitting a burst.
fn sctp_cc_apply_max_burst(cc: SctpCcState&) {
    let burst_limit = cc.flight_size + SCTP_CC_MAX_BURST * cc.mtu;
    if burst_limit < cc.cwnd {
        cc.cwnd = burst_limit;
    }
}

fn sctp_cc_is_max_retrans_exceeded(cc: SctpCcState&) -> bool {
    return cc.rto_backoff_count >= SCTP_CC_MAX_RETRANS;
}

// --- Idle Decay & Outbound Accounting ---

// RFC 4960 s7.2.1 / RFC 9260 s7.2.1: If no data is in flight and the path has been
// idle for at least one RTO, decay cwnd by half down to 4 * MTU.
fn sctp_cc_on_idle(cc: SctpCcState&, now_ms: i64) -> bool {
    if cc.flight_size != 0 || !cc.has_last_send { return false; }
    if now_ms <= cc.last_send_ms { return false; }
    if (now_ms - cc.last_send_ms) < cc.rto_ms { return false; }

    let floor = 4 * cc.mtu;
    let next_cwnd = max(cc.cwnd / 2, floor);
    cc.last_send_ms = now_ms;
    if next_cwnd < cc.cwnd {
        cc.cwnd = next_cwnd;
        return true;
    }
    return false;
}

fn sctp_cc_on_send(cc: SctpCcState&, tsn: u32, bytes: i64, now_ms: i64) {
    if bytes <= 0 { return; }
    sctp_cc_on_idle(cc, now_ms);
    cc.flight_size += bytes;
    if !cc.has_sent_tsn || sctp_cc_tsn_after(tsn, cc.highest_tsn_sent) {
        cc.highest_tsn_sent = tsn;
        cc.has_sent_tsn = true;
    }
    cc.last_send_ms = now_ms;
    cc.has_last_send = true;
}

// --- RTT / SRTT / RTTVAR / RTO Estimator (RFC 4960 s6.3.1 / RFC 9260 s6.3.1) ---

fn sctp_cc_clamp_rto(cc: SctpCcState&, raw_ms: i64) -> i64 {
    if raw_ms < cc.rto_min_ms { return cc.rto_min_ms; }
    if raw_ms > cc.rto_max_ms { return cc.rto_max_ms; }
    return raw_ms;
}

const NNCC_MAX_RTT_SAMPLE_MS: i64 = 1000000000;

// Updates SRTT, RTTVAR, and RTO from a measured RTT sample (ms) for an
// unambiguous (non-retransmitted) DATA chunk per Karn's algorithm.
fn sctp_cc_update_rtt(cc: SctpCcState&, rtt_ms: i64) {
    if rtt_ms < 0 { return; }
    let sample = if rtt_ms > NNCC_MAX_RTT_SAMPLE_MS { NNCC_MAX_RTT_SAMPLE_MS } else { rtt_ms };
    if !cc.has_rtt_sample {
        cc.srtt_ms = sample;
        cc.rttvar_ms = sample / 2;
        cc.has_rtt_sample = true;
    } else {
        let diff = if cc.srtt_ms >= sample {
            cc.srtt_ms - sample
        } else {
            sample - cc.srtt_ms
        };
        // beta = 1/4, alpha = 1/8
        cc.rttvar_ms = (3 * cc.rttvar_ms + diff) / 4;
        cc.srtt_ms = (7 * cc.srtt_ms + sample) / 8;
    }
    let raw_rto = cc.srtt_ms + 4 * cc.rttvar_ms;
    cc.rto_ms = sctp_cc_clamp_rto(cc, raw_rto);
    cc.rto_backoff_count = 0;
}

// --- SACK Processing, Fast Recovery, and T3-rtx Timeout ---

// Processes an inbound SACK chunk: updates peer_rwnd, flight_size, fast recovery exit,
// and applies Slow Start (s7.2.1) or Congestion Avoidance (s7.2.2) cwnd growth.
fn sctp_cc_on_sack(
    cc:               SctpCcState&,
    cum_tsn_ack:      u32,
    cum_tsn_advanced: bool,
    bytes_acked:      i64,
    new_peer_rwnd:    i64,
) {
    cc.peer_rwnd = if new_peer_rwnd > 0 { new_peer_rwnd } else { 0 };
    let flight_before = cc.flight_size;

    if bytes_acked > 0 {
        if bytes_acked >= cc.flight_size {
            cc.flight_size = 0;
        } else {
            cc.flight_size -= bytes_acked;
        }
        cc.total_bytes_acked += bytes_acked;
        cc.rto_backoff_count = 0;
    }

    let was_in_fast_recovery = cc.in_fast_recovery;
    if cc.in_fast_recovery && cum_tsn_advanced && sctp_cc_tsn_ge(cum_tsn_ack, cc.fast_recovery_exit) {
        cc.in_fast_recovery = false;
    }

    if cum_tsn_advanced && bytes_acked > 0 && !was_in_fast_recovery && !cc.in_fast_recovery {
        if cc.cwnd <= cc.ssthresh {
            // RFC 4960 s7.2.1 Slow Start: advance cwnd only when window was fully utilized.
            if flight_before >= cc.cwnd {
                cc.cwnd += min(bytes_acked, cc.mtu);
            }
        } else {
            // RFC 4960 s7.2.2 Congestion Avoidance: accumulate partial_bytes_acked.
            cc.partial_bytes_acked += bytes_acked;
            if cc.partial_bytes_acked >= cc.cwnd && flight_before >= cc.cwnd {
                cc.partial_bytes_acked -= cc.cwnd;
                cc.cwnd += cc.mtu;
            }
        }
    }

    // RFC 4960 s7.2.2: Reset partial_bytes_acked when all outstanding data is acknowledged.
    if cc.flight_size == 0 {
        cc.partial_bytes_acked = 0;
    }
}

// RFC 4960 s7.2.4 / RFC 9260 s7.2.4 Fast Retransmit / Fast Recovery entry.
// Returns true if this event entered fast recovery and halved cwnd; returns false
// if already in fast recovery (cwnd must not be reduced again in the same window).
fn sctp_cc_on_fast_retransmit(cc: SctpCcState&, bytes_marked_lost: i64) -> bool {
    if bytes_marked_lost > 0 {
        if bytes_marked_lost >= cc.flight_size {
            cc.flight_size = 0;
        } else {
            cc.flight_size -= bytes_marked_lost;
        }
    }

    if cc.in_fast_recovery { return false; }

    let reduced = max(cc.cwnd / 2, 4 * cc.mtu);
    cc.ssthresh = reduced;
    cc.cwnd = reduced;
    cc.partial_bytes_acked = 0;
    cc.in_fast_recovery = true;
    cc.fast_recovery_exit = cc.highest_tsn_sent;
    cc.fast_retransmits += 1;
    return true;
}

// RFC 4960 s7.2.3 & s6.3.3 / RFC 9260 s7.2.3 & s6.3.3 T3-rtx timer expiration.
fn sctp_cc_on_timeout(cc: SctpCcState&, bytes_marked_lost: i64) {
    if bytes_marked_lost > 0 {
        if bytes_marked_lost >= cc.flight_size {
            cc.flight_size = 0;
        } else {
            cc.flight_size -= bytes_marked_lost;
        }
    }

    cc.ssthresh = max(cc.cwnd / 2, 4 * cc.mtu);
    cc.cwnd = cc.mtu;
    cc.partial_bytes_acked = 0;
    cc.in_fast_recovery = false;

    if cc.rto_ms >= cc.rto_max_ms - cc.rto_ms {
        cc.rto_ms = cc.rto_max_ms;
    } else {
        cc.rto_ms = cc.rto_ms * 2;
    }
    cc.rto_backoff_count += 1;
    cc.timeouts += 1;
}
