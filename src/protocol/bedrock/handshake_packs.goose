// Bedrock Edition Protocol 2225 resource pack negotiation and chunk transfer handlers.
//
// Invariants:
// - Rejects out-of-order `RP_RESP_SEND_PACKS` after `rp_stack_sent`, unknown pack IDs, invalid
//   chunk counts (`0` or `> 1024`), and > 32 concurrent pack downloads before mutating peer state.
// - `mark_pack_chunk_sent` deduplicates chunk indices via a 1024-bit bitmap so `download.sent`
//   never exceeds `download.count`.
namespace bedrock_proto;

import std;
import core.logging;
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

fn disconnect_resource_pack_peer(s: Server&, peer_idx: i64, reason: const u8[:]) {
    var disc: u8[>..] = [];
    bedrock_packets::encode_disconnect(disc, reason);
    send_reliable(s, peer_idx, disc);
    s.peers[peer_idx].pack_downloads.clear();
    s.peers[peer_idx].pending_disconnect = true;
}

fn handle_resource_pack_client_resp(s: Server&, peer_idx: i64, body: const u8[:], w: world::World&, pmgr: player::Manager&) {
    if !s.peers[peer_idx].active || !s.peers[peer_idx].logged_in || s.peers[peer_idx].start_game_sent || s.peers[peer_idx].pending_disconnect { return; }
    let status, ok_s = bedrock_packets::decode_resource_pack_client_response(body);
    if !ok_s {
        logging::warn("bedrock", "Failed to decode ResourcePackClientResponse");
        disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack response");
        return;
    }
    if status == RP_RESP_REFUSED {
        // Cancel / Refused: disconnect cleanly
        disconnect_resource_pack_peer(s, peer_idx, "Resource pack download cancelled");
    } else if status == RP_RESP_SEND_PACKS {
        if s.peers[peer_idx].rp_stack_sent || s.peers[peer_idx].pack_downloads.len > 0 {
            logging::warn("bedrock", "Out-of-order or repeated ResourcePackClientResponse status 1");
            disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack state");
            return;
        }
        // Downloading (SendPacks): send ResourcePackDataInfo (0x52) once per unique requested pack
        var req_ids: u8[..64][>..] = [];
        if !bedrock_packets::decode_resource_pack_downloading_ids(body, req_ids) || req_ids.len == 0 {
            logging::warn("bedrock", "Failed to decode ResourcePackClientResponse downloading pack list");
            disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack request");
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
                disconnect_resource_pack_peer(s, peer_idx, "Unknown resource pack requested");
                return;
            }
            let pk .= resourcepack::g_packs.packs[idx];
            let count = resourcepack::chunk_count(pk.data_len, resourcepack::PACK_CHUNK_SIZE);
            if pk.data_len <= 0 || count == 0 || count > 1024 {
                var clog: u8[>..] = [];
                format(clog, "ResourcePackClientResponse invalid chunk count ", count, " for ", req_ids[i]);
                logging::warn("bedrock", clog);
                disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack chunk count");
                return;
            }
            if find_pack_download(s.peers[peer_idx], idx) >= 0 { continue; }
            var duplicate = false;
            for prior in new_indices { if prior == idx { duplicate = true; } }
            if !duplicate {
                if new_indices.len >= 32 {
                    logging::warn("bedrock", "ResourcePackClientResponse exceeded max pack downloads");
                    disconnect_resource_pack_peer(s, peer_idx, "Too many resource packs requested");
                    return;
                }
                new_indices.push(idx);
                new_req_pos.push(i);
            }
        }
        if s.peers[peer_idx].pack_downloads.len + new_indices.len > 32 {
            logging::warn("bedrock", "ResourcePackClientResponse exceeded max pack downloads");
            disconnect_resource_pack_peer(s, peer_idx, "Too many resource packs requested");
            return;
        }
        for ni in new_indices.len {
            let idx = new_indices[ni];
            let req_id = req_ids[new_req_pos[ni]];
            let pk = resourcepack::g_packs.packs[idx];
            let cnt = resourcepack::chunk_count(pk.data_len, resourcepack::PACK_CHUNK_SIZE);
            s.peers[peer_idx].pack_downloads.push(PackDownload { pack_idx: idx, count: cnt });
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
            disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack state");
            return;
        }
        if !pack_downloads_complete(s.peers[peer_idx]) {
            logging::warn("bedrock", "ResourcePackClientResponse status 2 before pack downloads completed");
            disconnect_resource_pack_peer(s, peer_idx, "Resource pack download incomplete");
            return;
        }
        s.peers[peer_idx].pack_downloads.clear();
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
            disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack state");
            return;
        }
        s.peers[peer_idx].start_game_sent = true;
        s.peers[peer_idx].cooldown_hud_enabled = resourcepack::has_boss_cooldown_pack(resourcepack::g_packs);
        s.peers[peer_idx].cooldown_hud_active = false;
        s.peers[peer_idx].cooldown_hud_step = -1;
        logging::info("bedrock", "ResourcePackClientResponse resourcepackstackfinished -> sending StartGame sequence");
        send_start_game_sequence(s, peer_idx, w, pmgr);
    } else {
        logging::warn("bedrock", "Unknown ResourcePackClientResponse status");
        disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack response");
    }
}

fn handle_resource_pack_chunk_request(s: Server&, peer_idx: i64, body: const u8[:]) {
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
    if transfer_idx < 0 || chunk_idx >= s.peers[peer_idx].pack_downloads[transfer_idx].count || chunk_idx >= 1024 { return; }
    if is_pack_chunk_sent(s.peers[peer_idx].pack_downloads[transfer_idx], chunk_idx) {
        var rlog: u8[>..] = [];
        format(rlog, "Ignoring duplicate ResourcePackChunkRequest for ", pack_id, " chunk=", chunk_idx);
        logging::warn("bedrock", rlog);
        return;
    }
    var chunk_bytes: u8[>..] = [];
    let byte_off, ok_c = resourcepack::slice_chunk(
        resourcepack::g_packs,
        idx,
        chunk_idx,
        resourcepack::PACK_CHUNK_SIZE,
        chunk_bytes,
    );
    if !ok_c { return; }
    var pkt: u8[>..] = [];
    bedrock_packets::encode_resource_pack_chunk_data(pkt, pack_id, chunk_idx, byte_off, chunk_bytes);
    send_reliable(s, peer_idx, pkt);
    mark_pack_chunk_sent(s.peers[peer_idx].pack_downloads[transfer_idx], chunk_idx);
    var clog: u8[>..] = [];
    format(clog, "Sent ResourcePackChunkData for ", pack_id, " chunk=", chunk_idx, " (", chunk_bytes.len, " bytes)");
    logging::info("bedrock", clog);
}
