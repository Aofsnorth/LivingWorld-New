// Bedrock Edition Protocol 2225 resource pack negotiation and chunk transfer handlers.
//
// Invariants:
// - Rejects out-of-order `RP_RESP_SEND_PACKS` after `rp_stack_sent`, unknown pack IDs, invalid
//   chunk counts (`0` or `> 1024`), and > 32 concurrent pack downloads before mutating peer state.
// - `mark_pack_chunk_sent` deduplicates chunk indices via a 1024-bit bitmap so `download.sent`
//   never exceeds `download.count`.
namespace bedrock_proto;

import std;
import os;
import core.logging;
import gameplay.combat;
import world.world;
import entity.player;
import protocol.resourcepack;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session_spawn;

const RP_RESP_REFUSED:        u8 = 0;
const RP_RESP_SEND_PACKS:     u8 = 1;
const RP_RESP_HAVE_ALL_PACKS: u8 = 2;
const RP_RESP_COMPLETED:      u8 = 3;

const PACK_MAX_DOWNLOADS:     i64 = 32;
const PACK_QUEUE_CAP:         i64 = 128;
const PACK_RETRY_MULT:        u32 = 4;
const PACK_RETRY_CAP_MIN:     u32 = 16;
const PACK_RETRY_CAP_MAX:     u32 = 1024;
const PACK_LOG_INTERVAL:      u32 = 32;
const PACK_RAK_SEND_THRESH:   i32 = 150;     // keeps ~2 131 KiB chunks (~200 frames) in flight (<< RETX_SLOTS 2048)
const PACK_NN_SEND_THRESH:    i32 = 160;     // keeps ~2 131 KiB chunks (~240 SCTP segs) in flight (< SCTP_RETX_SLOTS 512)
const PACK_PUMP_MAX_PER_POLL: i32 = 2;       // cap chunks dispatched per poll() slice to avoid SO_RCVBUF overflow
const PACK_PUMP_BUDGET_NS:    i64 = 6000000; // 6ms cap per poll() slice

struct PackReqId {
    text: u8[..128] = "",
}

// Per-peer resource pack retry counters and bounded FIFO chunk queue (allocated lazily; 0 B when idle).
struct PeerPackState {
    retry_counts:   u32[32]       = [0; 32],
    req_ids:        PackReqId[32] = [PackReqId {}; 32],
    q_pack_idx:     i64[128]      = [-1; 128],
    q_transfer_idx: i64[128]      = [-1; 128],
    q_chunk_idx:    u32[128]      = [0; 128],
    q_is_retry:     bool[128]     = [false; 128],
    q_retry_num:    u32[128]      = [0; 128],
    q_head:         i64           = 0,
    q_tail:         i64           = 0,
    q_count:        i64           = 0,
}

var g_pack_state:      PeerPackState[>..] = [];
var g_pack_state_zero: PeerPackState      = PeerPackState {};
var g_pack_chunk_buf:  u8[>..]            = [];
var g_pack_pkt_buf:    u8[>..]            = [];
var g_pack_id_buf:     u8[>..]            = [];
var g_pack_log_buf:    u8[>..]            = [];

fn ensure_pack_state(peer_idx: i64) -> bool {
    if peer_idx < 0 || peer_idx >= RAKNET_MAX_PEERS { return false; }
    while g_pack_state.len <= peer_idx {
        g_pack_state.push(g_pack_state_zero);
    }
    return true;
}

fn reset_peer_pack_state(peer_idx: i64) {
    if peer_idx < 0 || peer_idx >= g_pack_state.len { return; }
    for i in PACK_MAX_DOWNLOADS {
        g_pack_state[peer_idx].retry_counts[i] = 0;
        g_pack_state[peer_idx].req_ids[i].text.clear();
    }
    g_pack_state[peer_idx].q_head = 0;
    g_pack_state[peer_idx].q_tail = 0;
    g_pack_state[peer_idx].q_count = 0;
}

fn store_pack_req_id(peer_idx: i64, transfer_idx: i64, pack_id: const u8[:]) {
    if transfer_idx < 0 || transfer_idx >= PACK_MAX_DOWNLOADS { return; }
    if !ensure_pack_state(peer_idx) { return; }
    g_pack_state[peer_idx].req_ids[transfer_idx].text.clear();
    let n = if pack_id.len < 128 { pack_id.len } else { 128 };
    for i in n {
        g_pack_state[peer_idx].req_ids[transfer_idx].text.push(pack_id[i]);
    }
}

fn pack_retry_limit(count: u32) -> u32 {
    if count >= PACK_RETRY_CAP_MAX / PACK_RETRY_MULT { return PACK_RETRY_CAP_MAX; }
    let scaled = count * PACK_RETRY_MULT;
    if scaled < PACK_RETRY_CAP_MIN { return PACK_RETRY_CAP_MIN; }
    return scaled;
}

fn can_send_pack_chunk_now(s: Server&, peer_idx: i64) -> bool {
    if s.udp_fd < 0 { return true; }
    let in_flight = peer_retx_in_flight(s, peer_idx);
    let thresh = if s.peers[peer_idx].is_nethernet { PACK_NN_SEND_THRESH } else { PACK_RAK_SEND_THRESH };
    return in_flight < thresh;
}

fn pack_queue_contains(peer_idx: i64, pack_idx: i64, chunk_idx: u32) -> bool {
    if peer_idx < 0 || peer_idx >= g_pack_state.len { return false; }
    let cnt = g_pack_state[peer_idx].q_count;
    var pos = g_pack_state[peer_idx].q_head;
    for _ in cnt {
        if g_pack_state[peer_idx].q_pack_idx[pos] == pack_idx
            && g_pack_state[peer_idx].q_chunk_idx[pos] == chunk_idx {
            return true;
        }
        pos++;
        if pos >= PACK_QUEUE_CAP { pos = 0; }
    }
    return false;
}

fn enqueue_pack_chunk(
    peer_idx:     i64,
    pack_idx:     i64,
    transfer_idx: i64,
    chunk_idx:    u32,
    is_retry:     bool,
    retry_num:    u32,
) -> bool {
    if !ensure_pack_state(peer_idx) { return false; }
    if g_pack_state[peer_idx].q_count >= PACK_QUEUE_CAP { return false; }
    let tail = g_pack_state[peer_idx].q_tail;
    g_pack_state[peer_idx].q_pack_idx[tail] = pack_idx;
    g_pack_state[peer_idx].q_transfer_idx[tail] = transfer_idx;
    g_pack_state[peer_idx].q_chunk_idx[tail] = chunk_idx;
    g_pack_state[peer_idx].q_is_retry[tail] = is_retry;
    g_pack_state[peer_idx].q_retry_num[tail] = retry_num;
    let next_tail = tail + 1;
    g_pack_state[peer_idx].q_tail = if next_tail >= PACK_QUEUE_CAP { 0 } else { next_tail };
    g_pack_state[peer_idx].q_count++;
    return true;
}

fn send_pack_chunk_now(
    s:            Server&,
    peer_idx:     i64,
    pack_idx:     i64,
    transfer_idx: i64,
    chunk_idx:    u32,
    pack_id:      const u8[:],
    is_retry:     bool,
    retry_num:    u32,
) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len || transfer_idx < 0 || transfer_idx >= s.peers[peer_idx].pack_downloads.len {
        return false;
    }
    if s.peers[peer_idx].pack_downloads[transfer_idx].pack_idx != pack_idx { return false; }
    let count = s.peers[peer_idx].pack_downloads[transfer_idx].count;
    if chunk_idx >= count || chunk_idx >= 1024 { return false; }

    g_pack_chunk_buf.clear();
    let byte_off, ok_c = resourcepack::slice_chunk(
        resourcepack::g_packs,
        pack_idx,
        chunk_idx,
        resourcepack::PACK_CHUNK_SIZE,
        g_pack_chunk_buf,
    );
    if !ok_c { return false; }
    g_pack_pkt_buf.clear();
    bedrock_packets::encode_resource_pack_chunk_data(g_pack_pkt_buf, pack_id, chunk_idx, byte_off, g_pack_chunk_buf);
    send_reliable(s, peer_idx, g_pack_pkt_buf);
    mark_pack_chunk_sent(s.peers[peer_idx].pack_downloads[transfer_idx], chunk_idx);

    if is_retry {
        g_pack_log_buf.clear();
        format(g_pack_log_buf, "Resent ResourcePackChunkData for ", pack_id, " chunk=", chunk_idx, "/", count, " (retry #", retry_num, ", ", g_pack_chunk_buf.len, " bytes)");
        logging::warn("bedrock", g_pack_log_buf);
    } else if chunk_idx == 0 || chunk_idx + 1 == count || (chunk_idx % PACK_LOG_INTERVAL) == 0 {
        g_pack_log_buf.clear();
        format(g_pack_log_buf, "Sent ResourcePackChunkData for ", pack_id, " chunk=", chunk_idx, "/", count, " (", g_pack_chunk_buf.len, " bytes)");
        logging::info("bedrock", g_pack_log_buf);
    }
    return true;
}

// Drains queued ResourcePackChunkRequest items under transport in-flight backpressure and a 6ms budget.
fn pump_pack_chunks(s: Server&) {
    if s.udp_fd < 0 || g_pack_state.len == 0 { return; }
    let t0 = clock_ns();
    for pi in s.peers.len {
        if pi >= g_pack_state.len { break; }
        if g_pack_state[pi].q_count <= 0 { continue; }
        if !s.peers[pi].active || !s.peers[pi].logged_in || s.peers[pi].rp_stack_sent
            || s.peers[pi].start_game_sent || s.peers[pi].pending_disconnect {
            reset_peer_pack_state(pi);
            continue;
        }
        var sent_this_peer: i32 = 0;
        while sent_this_peer < PACK_PUMP_MAX_PER_POLL && g_pack_state[pi].q_count > 0 && can_send_pack_chunk_now(s, pi) {
            let head = g_pack_state[pi].q_head;
            let p_idx = g_pack_state[pi].q_pack_idx[head];
            let t_idx = g_pack_state[pi].q_transfer_idx[head];
            let c_idx = g_pack_state[pi].q_chunk_idx[head];
            let is_ret = g_pack_state[pi].q_is_retry[head];
            let r_num = g_pack_state[pi].q_retry_num[head];
            let next_head = head + 1;
            g_pack_state[pi].q_head = if next_head >= PACK_QUEUE_CAP { 0 } else { next_head };
            g_pack_state[pi].q_count--;
            if t_idx >= 0 && t_idx < PACK_MAX_DOWNLOADS {
                g_pack_id_buf.clear();
                let id_len = g_pack_state[pi].req_ids[t_idx].text.len;
                for k in id_len {
                    g_pack_id_buf.push(g_pack_state[pi].req_ids[t_idx].text[k]);
                }
                if send_pack_chunk_now(s, pi, p_idx, t_idx, c_idx, g_pack_id_buf, is_ret, r_num) {
                    sent_this_peer++;
                }
            }
            if (clock_ns() - t0) >= PACK_PUMP_BUDGET_NS { return; }
        }
    }
}

fn find_pack_download(peer: BedrockPeer&, pack_idx: i64) -> i64 {
    for i in peer.pack_downloads.len {
        if peer.pack_downloads[i].pack_idx == pack_idx { return i; }
    }
    return -1;
}

fn pack_downloads_complete(peer: BedrockPeer&) -> bool {
    for &download in peer.pack_downloads {
        if download.sent != download.count { return false; }
    }
    return true;
}

fn is_pack_chunk_sent(download: PackDownload&, chunk: u32) -> bool {
    if chunk >= download.count || chunk >= 1024 { return true; }
    let word = chunk / 64;
    let bit = (1 as u64) << (chunk % 64);
    return (download.mask[word] & bit) != 0;
}

fn mark_pack_chunk_sent(download: PackDownload&, chunk: u32) {
    if chunk >= download.count || chunk >= 1024 { return; }
    let word = chunk / 64;
    let bit = (1 as u64) << (chunk % 64);
    if (download.mask[word] & bit) == 0 {
        download.mask[word] |= bit;
        download.sent++;
    }
}

fn disconnect_resource_pack_peer(s: Server&, peer_idx: i64, reason: const u8[:], pmgr: player::Manager&) {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect { return; }
    g_pack_pkt_buf.clear();
    if s.peers[peer_idx].compression_enabled {
        bedrock_packets::encode_disconnect(g_pack_pkt_buf, reason);
    } else {
        bedrock_packets::encode_disconnect_raw(g_pack_pkt_buf, reason);
    }
    send_reliable(s, peer_idx, g_pack_pkt_buf);
    s.peers[peer_idx].logged_in = false;
    s.peers[peer_idx].spawned = false;
    s.peers[peer_idx].rp_stack_sent = false;
    s.peers[peer_idx].start_game_sent = false;
    s.peers[peer_idx].initial_radius_sent = false;
    s.peers[peer_idx].pack_downloads.clear();
    reset_peer_pack_state(peer_idx);
    if s.peers[peer_idx].is_nethernet || (s.udp_fd >= 0 && s.peers[peer_idx].port > 0) {
        s.peers[peer_idx].pending_disconnect = true;
    } else {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx >= 0 && pidx < pmgr.players.len {
            pmgr.players[pidx].online = false;
            player::release_skin_slot(pmgr, pidx);
        }
        s.peers[peer_idx].pending_disconnect = false;
        s.peers[peer_idx].active = false;
        s.peers[peer_idx].connected = false;
        s.peers[peer_idx].compression_enabled = false;
        s.peers[peer_idx].player_idx = -1;
    }
}

fn append_hex_preview(out: u8[>..]&, data: const u8[:], max_bytes: i64) {
    let hex = "0123456789abcdef";
    let n = if data.len < max_bytes { data.len } else { max_bytes };
    for i in n {
        if i > 0 { out.push(' '); }
        let b = data[i];
        out.push(hex[(b >> 4) & 15]);
        out.push(hex[b & 15]);
    }
    if data.len > max_bytes { out.append(" ..."); }
}

fn handle_resource_pack_client_resp(s: Server&, peer_idx: i64, body: const u8[:], w: world::World&, pmgr: player::Manager&) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    if !s.peers[peer_idx].active || !s.peers[peer_idx].logged_in || s.peers[peer_idx].start_game_sent || s.peers[peer_idx].pending_disconnect { return; }
    let status, ok_s = bedrock_packets::decode_resource_pack_client_response(body);
    if !ok_s {
        g_pack_log_buf.clear();
        format(g_pack_log_buf, "Failed to decode ResourcePackClientResponse (len=", body.len, " hex=");
        append_hex_preview(g_pack_log_buf, body, 64);
        g_pack_log_buf.push(')');
        logging::warn("bedrock", g_pack_log_buf);
        disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack response", pmgr);
        return;
    }
    if status == RP_RESP_REFUSED {
        // Cancel / Refused: disconnect cleanly
        disconnect_resource_pack_peer(s, peer_idx, "Resource pack download cancelled", pmgr);
    } else if status == RP_RESP_SEND_PACKS {
        if s.peers[peer_idx].rp_stack_sent {
            logging::warn("bedrock", "Out-of-order ResourcePackClientResponse status 1 after ResourcePackStack");
            disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack state", pmgr);
            return;
        }
        // Downloading (SendPacks): send ResourcePackDataInfo (0x52) once per unique requested pack.
        // An empty list (0 IDs) is valid when all missing packs are being downloaded via HTTP CDN URLs;
        // wait cleanly for either `downloadingfinished` (2) or a legacy fallback `downloading` (1).
        var req_ids: u8[..64][>..] = [];
        if !bedrock_packets::decode_resource_pack_downloading_ids(body, req_ids) {
            g_pack_log_buf.clear();
            format(g_pack_log_buf, "Failed to decode ResourcePackClientResponse downloading pack list (len=", body.len, " hex=");
            append_hex_preview(g_pack_log_buf, body, 64);
            g_pack_log_buf.push(')');
            logging::warn("bedrock", g_pack_log_buf);
            disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack request", pmgr);
            return;
        }
        if req_ids.len == 0 {
            logging::info("bedrock", "ResourcePackClientResponse downloading (0 legacy packs; awaiting CDN or fallback)");
            return;
        }
        // Validate and deduplicate the entire request before mutating per-peer state.
        var new_indices: i64[..32] = [];
        var new_req_pos: i64[..32] = [];
        for i in req_ids.len {
            let idx = resourcepack::find_by_pack_id(resourcepack::g_packs, req_ids[i]);
            if idx < 0 {
                var wlog: u8[>..] = [];
                format(wlog, "ResourcePackClientResponse requested unknown pack: ", req_ids[i]);
                logging::warn("bedrock", wlog);
                disconnect_resource_pack_peer(s, peer_idx, "Unknown resource pack requested", pmgr);
                return;
            }
            let pk .= resourcepack::g_packs.packs[idx];
            let count = resourcepack::chunk_count(pk.data_len, resourcepack::PACK_CHUNK_SIZE);
            if pk.data_len <= 0 || count == 0 || count > 1024 {
                var clog: u8[>..] = [];
                format(clog, "ResourcePackClientResponse invalid chunk count ", count, " for ", req_ids[i]);
                logging::warn("bedrock", clog);
                disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack chunk count", pmgr);
                return;
            }
            if find_pack_download(s.peers[peer_idx], idx) >= 0 { continue; }
            var duplicate = false;
            for prior in new_indices { if prior == idx { duplicate = true; } }
            if !duplicate {
                if new_indices.len >= 32 {
                    logging::warn("bedrock", "ResourcePackClientResponse exceeded max pack downloads");
                    disconnect_resource_pack_peer(s, peer_idx, "Too many resource packs requested", pmgr);
                    return;
                }
                new_indices.push(idx);
                new_req_pos.push(i);
            }
        }
        if new_indices.len == 0 && s.peers[peer_idx].pack_downloads.len > 0 {
            logging::warn("bedrock", "Repeated ResourcePackClientResponse status 1 for already-active packs");
            disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack state", pmgr);
            return;
        }
        if s.peers[peer_idx].pack_downloads.len + new_indices.len > 32 {
            logging::warn("bedrock", "ResourcePackClientResponse exceeded max pack downloads");
            disconnect_resource_pack_peer(s, peer_idx, "Too many resource packs requested", pmgr);
            return;
        }
        if s.peers[peer_idx].pack_downloads.len == 0 {
            reset_peer_pack_state(peer_idx);
        }
        for ni in new_indices.len {
            let idx = new_indices[ni];
            let req_id = req_ids[new_req_pos[ni]];
            let pk = resourcepack::g_packs.packs[idx];
            let cnt = resourcepack::chunk_count(pk.data_len, resourcepack::PACK_CHUNK_SIZE);
            let t_idx = s.peers[peer_idx].pack_downloads.len;
            s.peers[peer_idx].pack_downloads.push(PackDownload { pack_idx: idx, count: cnt });
            if ensure_pack_state(peer_idx) && t_idx < PACK_MAX_DOWNLOADS {
                g_pack_state[peer_idx].retry_counts[t_idx] = 0;
            }
            store_pack_req_id(peer_idx, t_idx, req_id);
            var info_pkt: u8[>..] = [];
            bedrock_packets::encode_resource_pack_data_info(
                info_pkt,
                req_id,
                resourcepack::PACK_CHUNK_SIZE,
                cnt,
                pk.data_len as u64,
                pk.sha256_raw,
            );
            send_reliable(s, peer_idx, info_pkt);
            var plog: u8[>..] = [];
            format(plog, "Sent ResourcePackDataInfo for ", req_id, " (", pk.data_len, " bytes, ", cnt, " chunks)");
            logging::info("bedrock", plog);
        }
    } else if status == RP_RESP_HAVE_ALL_PACKS {
        if s.peers[peer_idx].rp_stack_sent || s.peers[peer_idx].start_game_sent {
            logging::warn("bedrock", "Out-of-order ResourcePackClientResponse status 2");
            disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack state", pmgr);
            return;
        }
        if !pack_downloads_complete(s.peers[peer_idx]) {
            logging::warn("bedrock", "ResourcePackClientResponse status 2 before pack downloads completed");
            disconnect_resource_pack_peer(s, peer_idx, "Resource pack download incomplete", pmgr);
            return;
        }
        s.peers[peer_idx].pack_downloads.clear();
        reset_peer_pack_state(peer_idx);
        s.peers[peer_idx].rp_stack_sent = true;
        logging::info("bedrock", "ResourcePackClientResponse downloadingfinished -> sending ResourcePackStack");
        var stack: u8[>..] = [];
        bedrock_packets::encode_resource_pack_stack(stack);
        send_reliable(s, peer_idx, stack);
    } else if status == RP_RESP_COMPLETED {
        if s.peers[peer_idx].start_game_sent { return; }
        // A cached pack still has to acknowledge the advertised stack.
        if !s.peers[peer_idx].rp_stack_sent {
            logging::warn("bedrock", "Out-of-order ResourcePackClientResponse status 3 before ResourcePackStack");
            disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack state", pmgr);
            return;
        }
        s.peers[peer_idx].start_game_sent = true;
        s.peers[peer_idx].cooldown_hud_enabled = !combat::is_bedrock_mechanics() && resourcepack::has_boss_cooldown_pack(resourcepack::g_packs);
        s.peers[peer_idx].cooldown_hud_active = false;
        s.peers[peer_idx].cooldown_hud_step = -1;
        logging::info("bedrock", "ResourcePackClientResponse resourcepackstackfinished -> sending StartGame sequence");
        send_start_game_sequence(s, peer_idx, w, pmgr);
    } else {
        logging::warn("bedrock", "Unknown ResourcePackClientResponse status");
        disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack response", pmgr);
    }
}

fn handle_resource_pack_chunk_request(s: Server&, peer_idx: i64, body: const u8[:]) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    if !s.peers[peer_idx].active || !s.peers[peer_idx].logged_in || s.peers[peer_idx].rp_stack_sent
        || s.peers[peer_idx].start_game_sent || s.peers[peer_idx].pending_disconnect { return; }
    var pack_id: u8[>..] = [];
    let chunk_idx, ok = bedrock_packets::decode_resource_pack_chunk_request(body, pack_id);
    if !ok {
        logging::warn("bedrock", "Failed to decode ResourcePackChunkRequest");
        return;
    }
    let idx = resourcepack::find_by_pack_id(resourcepack::g_packs, pack_id);
    if idx < 0 {
        var wlog: u8[>..] = [];
        format(wlog, "ResourcePackChunkRequest for unknown pack: ", pack_id);
        logging::warn("bedrock", wlog);
        return;
    }
    let transfer_idx = find_pack_download(s.peers[peer_idx], idx);
    if transfer_idx < 0 || transfer_idx >= PACK_MAX_DOWNLOADS { return; }
    let dl_count = s.peers[peer_idx].pack_downloads[transfer_idx].count;
    if chunk_idx >= dl_count || chunk_idx >= 1024 { return; }
    if pack_queue_contains(peer_idx, idx, chunk_idx) { return; }

    var is_retry = false;
    var retry_num: u32 = 0;
    if is_pack_chunk_sent(s.peers[peer_idx].pack_downloads[transfer_idx], chunk_idx) {
        if !ensure_pack_state(peer_idx) { return; }
        let limit = pack_retry_limit(dl_count);
        if g_pack_state[peer_idx].retry_counts[transfer_idx] >= limit {
            g_pack_log_buf.clear();
            format(g_pack_log_buf, "Retry limit (", limit, ") reached for ", pack_id, " chunk=", chunk_idx);
            logging::warn("bedrock", g_pack_log_buf);
            return;
        }
        is_retry = true;
        retry_num = g_pack_state[peer_idx].retry_counts[transfer_idx] + 1;
    }

    store_pack_req_id(peer_idx, transfer_idx, pack_id);
    let has_queued = peer_idx >= 0 && peer_idx < g_pack_state.len && g_pack_state[peer_idx].q_count > 0;
    var accepted = false;
    if !has_queued && can_send_pack_chunk_now(s, peer_idx) {
        accepted = send_pack_chunk_now(s, peer_idx, idx, transfer_idx, chunk_idx, pack_id, is_retry, retry_num);
    } else {
        accepted = enqueue_pack_chunk(peer_idx, idx, transfer_idx, chunk_idx, is_retry, retry_num);
        if !accepted {
            g_pack_log_buf.clear();
            format(g_pack_log_buf, "ResourcePackChunkRequest queue full (cap=", PACK_QUEUE_CAP, ") for ", pack_id, " chunk=", chunk_idx);
            logging::warn("bedrock", g_pack_log_buf);
        }
    }
    if accepted && is_retry && ensure_pack_state(peer_idx) {
        g_pack_state[peer_idx].retry_counts[transfer_idx] = retry_num;
    }
}
