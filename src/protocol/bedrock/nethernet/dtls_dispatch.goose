// Pure-Goose DTLS 1.2 Finished Handler & Datagram Dispatch (RFC 6347 + RFC 5246).
namespace bedrock_proto;

import std;
import binary;
import core.auth;
import core.logging;
import protocol.bedrock.nethernet.types;
import protocol.bedrock.nethernet.dtls;
import protocol.bedrock.nethernet.dtls_handshake;

fn dtls_handle_client_finished(
    sess:      DtlsSession&,
    msg_seq:   u16,
    body:      const u8[:],
    reply_out: u8[>..]&,
) -> bool {
    // RFC 6347 s4.2.4: If our Server CCS+Finished flight was lost over UDP and the client
    // retransmits ClientFinished after we reached ESTABLISHED, re-emit with fresh monotonically
    // increasing record sequence numbers (falling back to legacy cached bytes if vd was not saved).
    if sess.state == DTLS_STATE_ESTABLISHED && body.len == DTLS_VERIFY_DATA_LEN {
        if sess.server_fin_vd_set {
            // Re-emit CCS on epoch 0 with fresh epoch0_tx_seq
            let saved_epoch = sess.epoch;
            let saved_tx = sess.tx_seq;
            sess.epoch = 0;
            sess.tx_seq = sess.epoch0_tx_seq;
            let ccs: u8[1] = [DTLS_CCS_VALUE];
            dtls_append_plain_record(sess, DTLS_CT_CCS, ccs, reply_out);
            sess.epoch0_tx_seq = sess.tx_seq;
            // Re-emit Finished on epoch 1 with fresh tx_seq
            sess.epoch = saved_epoch;
            sess.tx_seq = saved_tx;
            var fin_hs: u8[>..] = [];
            fin_hs.push(DTLS_HS_FINISHED);
            dtls_write_u24be(fin_hs, DTLS_VERIFY_DATA_LEN);
            binary::write_u16be(fin_hs, sess.server_fin_msg_seq);
            dtls_write_u24be(fin_hs, 0);
            dtls_write_u24be(fin_hs, DTLS_VERIFY_DATA_LEN);
            for i in DTLS_VERIFY_DATA_LEN { fin_hs.push(sess.server_fin_vd[i]); }
            return dtls_encrypt_record(sess, DTLS_CT_HANDSHAKE, fin_hs, reply_out);
        }
        if sess.server_fin_flight.len > 0 {
            for b in sess.server_fin_flight {
                reply_out.push(b);
            }
            return true;
        }
    }
    if sess.state != DTLS_STATE_CCS_RX || !sess.keys_derived || body.len != DTLS_VERIFY_DATA_LEN {
        logging::warn("bedrock", "NetherNet DTLS ClientFinished invalid state or length");
        return false;
    }

    var chash: u8[>..] = [];
    auth::sha256_raw(sess.handshake_transcript, chash);
    if chash.len != 32 { return false; }

    var expected: u8[>..] = [];
    auth::tls12_prf_sha256(sess.master_secret, "client finished", chash, DTLS_VERIFY_DATA_LEN, expected);
    if expected.len != DTLS_VERIFY_DATA_LEN || body != expected {
        logging::warn("bedrock", "NetherNet DTLS ClientFinished verify_data mismatch");
        return false;
    }

    dtls_append_transcript(sess, DTLS_HS_FINISHED, msg_seq, body);

    var shash: u8[>..] = [];
    auth::sha256_raw(sess.handshake_transcript, shash);
    if shash.len != 32 { return false; }

    var server_vd: u8[>..] = [];
    auth::tls12_prf_sha256(sess.master_secret, "server finished", shash, DTLS_VERIFY_DATA_LEN, server_vd);
    if server_vd.len != DTLS_VERIFY_DATA_LEN { return false; }

    var flight: u8[>..] = [];
    // 1. ChangeCipherSpec (epoch 0)
    let ccs: u8[1] = [DTLS_CCS_VALUE];
    dtls_append_plain_record(sess, DTLS_CT_CCS, ccs, flight);
    sess.epoch0_tx_seq = sess.tx_seq;

    // 2. Advance to epoch 1, tx_seq 0, and send AES-128-GCM encrypted Finished
    sess.epoch = 1;
    sess.tx_seq = 0;

    let mseq = sess.msg_seq_tx;
    sess.msg_seq_tx++;
    sess.server_fin_msg_seq = mseq;
    for i in DTLS_VERIFY_DATA_LEN { sess.server_fin_vd[i] = server_vd[i]; }
    sess.server_fin_vd_set = true;

    var fin_hs: u8[>..] = [];
    fin_hs.push(DTLS_HS_FINISHED);
    dtls_write_u24be(fin_hs, DTLS_VERIFY_DATA_LEN);
    binary::write_u16be(fin_hs, mseq);
    dtls_write_u24be(fin_hs, 0);
    dtls_write_u24be(fin_hs, DTLS_VERIFY_DATA_LEN);
    fin_hs.append(server_vd);

    if !dtls_encrypt_record(sess, DTLS_CT_HANDSHAKE, fin_hs, flight) {
        return false;
    }

    sess.server_fin_flight.clear();
    if flight.len <= 128 {
        for b in flight { sess.server_fin_flight.push(b); }
    }
    reply_out.append(flight);

    sess.state = DTLS_STATE_ESTABLISHED;
    return true;
}

fn dtls_dispatch_handshake_msg(
    sess:      DtlsSession&,
    msg_type:  u8,
    msg_seq:   u16,
    hbody:     const u8[:],
    reply_out: u8[>..]&,
) {
    if msg_type == DTLS_HS_CLIENT_HELLO {
        let _ = dtls_handle_client_hello(sess, msg_seq, hbody, reply_out);
        return;
    }
    // Deduplicate Flight 5 handshake messages (Certificate, ClientKeyExchange, CertificateVerify)
    // by msg_seq so retransmits never double-append to handshake_transcript.
    if msg_seq < 64 {
        let bit: u64 = (1 as u64) << msg_seq;
        if (sess.rx_msg_seq_mask & bit) != 0 {
            return;
        }
        sess.rx_msg_seq_mask |= bit;
    }
    if msg_type == DTLS_HS_CLIENT_KEY_EXCHANGE {
        let _ = dtls_handle_client_key_exchange(sess, msg_seq, hbody);
    } else if msg_type == DTLS_HS_CERTIFICATE || msg_type == DTLS_HS_CERTIFICATE_VERIFY {
        dtls_append_transcript(sess, msg_type, msg_seq, hbody);
    }
}

// --- Public DTLS 1.2 Datagram Processing ---

fn dtls_handle_datagram(
    sess:         DtlsSession&,
    data:         const u8[:],
    reply_out:    u8[>..]&,
    app_data_out: u8[>..]&,
) -> bool {
    reply_out.clear();
    app_data_out.clear();
    if data.len < DTLS_RECORD_HDR_LEN { return false; }

    var rec_off: i64  = 0;
    var handled: bool = false;
    while rec_off + DTLS_RECORD_HDR_LEN <= data.len {
        let ct = data[rec_off];
        let ver_maj = data[rec_off + 1];
        let ver_min = data[rec_off + 2];
        if ver_maj != DTLS_VER_MAJOR || (ver_min != DTLS_VER_MINOR && ver_min != DTLS_VER10_MINOR) {
            return handled;
        }
        let rec_epoch, ok_ep = binary::read_u16be(data, rec_off + 3);
        let rec_seq, ok_sq = dtls_read_u48be(data, rec_off + 5);
        let rec_len_u16, ok_rl = binary::read_u16be(data, rec_off + 11);
        if !ok_ep || !ok_sq || !ok_rl { return handled; }
        let rec_len = rec_len_u16 as i64;
        if rec_off + DTLS_RECORD_HDR_LEN + rec_len > data.len { return handled; }

        let frag = data[rec_off + DTLS_RECORD_HDR_LEN..rec_off + DTLS_RECORD_HDR_LEN + rec_len];
        rec_off += DTLS_RECORD_HDR_LEN + rec_len;
        handled = true;

        if rec_epoch == 0 {
            if ct == DTLS_CT_ALERT {
                if frag.len >= 2 {
                    let level = frag[0];
                    let desc = frag[1];
                    var alog: u8[>..] = [];
                    format(alog, "NetherNet DTLS Alert (epoch 0): level=", level as i32, ", desc=", desc as i32);
                    logging::warn("bedrock", alog);
                    if desc == DTLS_ALERT_CLOSE_NOTIFY || level == DTLS_ALERT_LEVEL_FATAL {
                        sess.close_requested = true;
                    }
                }
            } else if ct == DTLS_CT_CCS {
                if frag.len >= 1 && frag[0] == DTLS_CCS_VALUE && sess.state == DTLS_STATE_HELLO_SENT && sess.keys_derived {
                    sess.state = DTLS_STATE_CCS_RX;
                    sess.rx_seq = 0;
                }
            } else if ct == DTLS_CT_HANDSHAKE {
                var hoff: i64 = 0;
                while hoff + DTLS_HS_HDR_LEN <= frag.len {
                    let msg_type = frag[hoff];
                    let body_len, ok_bl = dtls_read_u24be(frag, hoff + 1);
                    let msg_seq, ok_ms = binary::read_u16be(frag, hoff + 4);
                    let frag_off, ok_fo = dtls_read_u24be(frag, hoff + 6);
                    let frag_len, ok_fl = dtls_read_u24be(frag, hoff + 9);
                    if !ok_bl || !ok_ms || !ok_fo || !ok_fl { break; }
                    if hoff + DTLS_HS_HDR_LEN + frag_len > frag.len { break; }
                    let hbody = frag[hoff + DTLS_HS_HDR_LEN..hoff + DTLS_HS_HDR_LEN + frag_len];
                    hoff += DTLS_HS_HDR_LEN + frag_len;

                    if frag_off != 0 || frag_len != body_len {
                        // Reassemble fragmented DTLS handshake messages (e.g. ClientHello or Client Certificate).
                        if body_len <= 0 || body_len > DTLS_REASM_CAP || frag_off < 0 || frag_len <= 0 || frag_off + frag_len > body_len {
                            continue;
                        }
                        if !sess.reasm_active || sess.reasm_type != msg_type || sess.reasm_seq != msg_seq || sess.reasm_total != body_len {
                            sess.reasm_active = true;
                            sess.reasm_type = msg_type;
                            sess.reasm_seq = msg_seq;
                            sess.reasm_total = body_len;
                            sess.reasm_got = 0;
                            sess.reasm_buf.clear();
                            for _ in body_len { sess.reasm_buf.push(0); }
                        }
                        if frag_off == sess.reasm_got {
                            for fi in frag_len {
                                sess.reasm_buf[frag_off + fi] = hbody[fi];
                            }
                            sess.reasm_got = frag_off + frag_len;
                        }
                        if sess.reasm_got >= sess.reasm_total {
                            var full_hs: u8[>..] = [];
                            for fi in sess.reasm_total { full_hs.push(sess.reasm_buf[fi]); }
                            let rtype = sess.reasm_type;
                            let rseq = sess.reasm_seq;
                            sess.reasm_active = false;
                            sess.reasm_buf.clear();
                            dtls_dispatch_handshake_msg(sess, rtype, rseq, full_hs, reply_out);
                        }
                        continue;
                    }
                    dtls_dispatch_handshake_msg(sess, msg_type, msg_seq, hbody, reply_out);
                }
            }
        } else {
            if rec_epoch != 1 || !sess.keys_derived || sess.state < DTLS_STATE_CCS_RX {
                continue;
            }
            var plain: u8[>..] = [];
            if !dtls_decrypt_record(sess, ct, ver_maj, ver_min, rec_epoch, rec_seq, frag, plain) {
                var dlog: u8[>..] = [];
                format(dlog, "NetherNet DTLS decrypt failed: ct=", ct as i32, ", epoch=", rec_epoch, ", seq=", rec_seq, ", len=", frag.len);
                logging::warn("bedrock", dlog);
                continue;
            }
            sess.rx_seq = rec_seq + 1;
            if ct == DTLS_CT_ALERT {
                if plain.len >= 2 {
                    let level = plain[0];
                    let desc = plain[1];
                    var alog: u8[>..] = [];
                    format(alog, "NetherNet DTLS Alert (epoch ", rec_epoch, "): level=", level as i32, ", desc=", desc as i32);
                    logging::warn("bedrock", alog);
                    if desc == DTLS_ALERT_CLOSE_NOTIFY || level == DTLS_ALERT_LEVEL_FATAL {
                        sess.close_requested = true;
                    }
                }
            } else if ct == DTLS_CT_HANDSHAKE {
                if plain.len >= DTLS_HS_HDR_LEN {
                    let msg_type = plain[0];
                    let body_len, ok_bl = dtls_read_u24be(plain, 1);
                    let msg_seq, ok_ms = binary::read_u16be(plain, 4);
                    let frag_off, ok_fo = dtls_read_u24be(plain, 6);
                    let frag_len, ok_fl = dtls_read_u24be(plain, 9);
                    if ok_bl && ok_ms && ok_fo && ok_fl && frag_off == 0 && frag_len == body_len && DTLS_HS_HDR_LEN + frag_len <= plain.len {
                        if msg_type == DTLS_HS_FINISHED {
                            let _ = dtls_handle_client_finished(sess, msg_seq, plain[DTLS_HS_HDR_LEN..DTLS_HS_HDR_LEN + frag_len], reply_out);
                        }
                    }
                }
            } else if ct == DTLS_CT_APP_DATA {
                app_data_out.append(plain);
            }
        }
    }
    return handled;
}
