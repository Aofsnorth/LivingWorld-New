// Bedrock Edition Protocol 2225 handshake, login, resource pack, and chunk request handlers.
namespace bedrock_proto;

import std;
import binary;
import core.version;
import core.access;
import core.logging;
import core.auth;
import gameplay.permission;
import plugin.plugin;
import command.command;
import world.world;
import world.chunk;
import entity.player;
import entity.player.persistence;
import entity.mob;
import entity.drops;
import protocol.codec;
import protocol.skinbridge;
import protocol.resourcepack;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;

fn handle_request_network_settings(s: Server&, peer_idx: i64, body: const u8[:]) {
    if !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect || s.peers[peer_idx].logged_in || s.peers[peer_idx].compression_enabled { return; }
    let cli_proto, ok_p = binary::read_i32be(body, 0);
    if !ok_p || body.len != 4 || cli_proto != bedrock_packets::BEDROCK_PROTOCOL_VERSION {
        var rlog: u8[>..] = [];
        format(rlog, "Rejecting Bedrock client from ", s.peers[peer_idx].host, ":", s.peers[peer_idx].port, " (proto=", cli_proto, ", expected=", bedrock_packets::BEDROCK_PROTOCOL_VERSION, ")");
        logging::warn("bedrock", rlog);
        var disc: u8[>..] = [];
        bedrock_packets::encode_disconnect_raw(disc, "Unsupported Bedrock protocol version (requires 26.66 / protocol 2225)");
        send_reliable(s, peer_idx, disc);
        s.peers[peer_idx].active = false;
        return;
    }
    var log_buf: u8[>..] = [];
    format(log_buf, "RequestNetworkSettings (proto=", cli_proto, ") -> sending NetworkSettings (Flate, threshold=256)");
    logging::info("bedrock", log_buf);
    var ns: u8[>..] = [];
    bedrock_packets::encode_network_settings(ns, 256, 0x0000); // Flate (0x00), threshold=256
    send_reliable(s, peer_idx, ns);
    s.peers[peer_idx].compression_enabled = true;
}

fn handle_login(s: Server&, peer_idx: i64, body: const u8[:], w: world::World&, pmgr: player::Manager&) {
    if !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect || s.peers[peer_idx].logged_in { return; }
    let cli_proto, ok_p = binary::read_i32be(body, 0);
    if !ok_p || cli_proto != bedrock_packets::BEDROCK_PROTOCOL_VERSION {
        var disc: u8[>..] = [];
        if s.peers[peer_idx].compression_enabled {
            bedrock_packets::encode_disconnect(disc, "Unsupported Bedrock protocol version (requires 26.66 / protocol 2225)");
        } else {
            bedrock_packets::encode_disconnect_raw(disc, "Unsupported Bedrock protocol version (requires 26.66 / protocol 2225)");
        }
        send_reliable(s, peer_idx, disc);
        s.peers[peer_idx].active = false;
        return;
    }
    var uname: u8[..32] = "BedrockPlayer";
    var parsed_real = false;
    var captured_skin:    u8[>..]  = [];
    var captured_sw:      u32      = 0;
    var captured_sh:      u32      = 0;
    var captured_slim:    bool     = false;
    var captured_cape:    u8[>..]  = [];
    var captured_cw:      u32      = 0;
    var captured_ch:      u32      = 0;
    var captured_cape_id: u8[..64] = "";
    var captured_xuid:    u8[..32] = "";
    var captured_playfab: u8[..32] = "";
    var captured_uuid:    u8[16]   = [0; 16];
    var has_cap_uuid:     bool     = false;
    if body.len > 8 {
        let req_len, n1, ok1 = codec::read_i32(body, 4);
        if ok1 && req_len > 8 && 4 + n1 + req_len <= body.len {
            var bid = auth::BedrockIdentityData {};
            var bcd = auth::BedrockClientData {};
            var skin_rgba: u8[>..] = [];
            var cape_rgba: u8[>..] = [];
            if auth::parse_bedrock_login_payload_with_cape(body[4 + n1..4 + n1 + req_len], bid, bcd, skin_rgba, cape_rgba) && bid.display_name.len > 0 {
                uname.clear();
                for i in bid.display_name.len {
                    if i < 32 { uname.push(bid.display_name[i]); }
                }
                if bcd.arm_size == "slim" {
                    captured_slim = true;
                }
                for i in bid.xuid.len {
                    if i < 32 { captured_xuid.push(bid.xuid[i]); }
                }
                let pf_src: const u8[:] = if bid.playfab_id.len > 0 { bid.playfab_id } else { bcd.playfab_id };
                for i in pf_src.len {
                    if i < 32 { captured_playfab.push(pf_src[i]); }
                }
                for i in bcd.cape_id.len {
                    if i < 64 { captured_cape_id.push(bcd.cape_id[i]); }
                }
                if bid.identity_uuid.len >= 32 {
                    var ub: i64 = 0;
                    var hi: i32 = -1;
                    for ci in bid.identity_uuid.len {
                        let ch = bid.identity_uuid[ci];
                        if ch == '-' { continue; }
                        var nib: i32 = -1;
                        if ch >= '0' && ch <= '9' { nib = ch - '0'; }
                        else if ch >= 'a' && ch <= 'f' { nib = 10 + (ch - 'a'); }
                        else if ch >= 'A' && ch <= 'F' { nib = 10 + (ch - 'A'); }
                        if nib < 0 { break; }
                        if hi < 0 {
                            hi = nib;
                        } else if ub < 16 {
                            captured_uuid[ub] = ((hi << 4) | nib) as u8;
                            ub++;
                            hi = -1;
                        }
                    }
                    if ub == 16 { has_cap_uuid = true; }
                }
                if bcd.skin_width > 0 && bcd.skin_height > 0 && skin_rgba.len == (bcd.skin_width as i64) * bcd.skin_height * 4 {
                    captured_skin.append(skin_rgba);
                    captured_sw = bcd.skin_width as u32;
                    captured_sh = bcd.skin_height as u32;
                }
                if bcd.cape_width > 0 && bcd.cape_height > 0 && cape_rgba.len == (bcd.cape_width as i64) * bcd.cape_height * 4 && cape_rgba.len <= 8192 {
                    captured_cape.append(cape_rgba);
                    captured_cw = bcd.cape_width as u32;
                    captured_ch = bcd.cape_height as u32;
                }
                parsed_real = true;
            }
        }
    }
    if !parsed_real && body.len > 6 {
        let s_in, _, s_ok = codec::read_string(body, 4, 32);
        if s_ok && s_in.len > 0 && s_in[0] >= ' ' && s_in[0] <= '~' {
            uname.clear();
            for i in s_in.len {
                if i < 32 { uname.push(s_in[i]); }
            }
        }
    }
    if !access::allowed(access::g_whitelist, uname) {
        var disc: u8[>..] = [];
        bedrock_packets::encode_disconnect(disc, "You are not whitelisted on this server");
        send_reliable(s, peer_idx, disc);
        s.peers[peer_idx].active = false;
        return;
    }
    let sx, sy, sz = world::find_safe_spawn(w);
    let pidx = player::spawn_player(pmgr, uname, version::Edition.Bedrock, sx + 0.5, sy, sz + 0.5, s.default_gamemode);
    if w.persistence_on {
        var pdata_dir: u8[>..] = [];
        format(pdata_dir, w.save_dir, "/playerdata");
        if player_persistence::load_player_by_uuid(pdata_dir, pmgr.players[pidx]) {
            if pmgr.players[pidx].adv_mask_lo != 0 || pmgr.players[pidx].adv_mask_hi != 0 {
                command::adv_set_masks(
                    command::g_advancements,
                    pmgr.players[pidx].username,
                    pmgr.players[pidx].adv_mask_lo,
                    pmgr.players[pidx].adv_mask_hi,
                );
            }
        }
    }
    if captured_skin.len > 0 && captured_skin.len <= 16384 {
        for i in captured_skin.len { pmgr.players[pidx].skin_rgba.push(captured_skin[i]); }
        pmgr.players[pidx].skin_width = captured_sw;
        pmgr.players[pidx].skin_height = captured_sh;
        pmgr.players[pidx].skin_slim = captured_slim;
        pmgr.players[pidx].skin_java_pending = true;
    } else if captured_skin.len > 16384 && captured_sw > 0 && captured_sh > 0 {
        // Normalize HD Bedrock skins (128x128 / 256x256) to 64x64 RGBA via SkinBridge box filter
        var norm64: u8[>..] = [];
        if skinbridge::compress_bedrock_skin_rgba(captured_skin, captured_sw as i32, captured_sh as i32, norm64) && norm64.len == 16384 {
            for i in norm64.len { pmgr.players[pidx].skin_rgba.push(norm64[i]); }
            pmgr.players[pidx].skin_width = 64;
            pmgr.players[pidx].skin_height = 64;
            pmgr.players[pidx].skin_slim = captured_slim;
            pmgr.players[pidx].skin_java_pending = true;
        }
    }
    if captured_cape.len > 0 && captured_cape.len <= 8192 {
        pmgr.players[pidx].cape_rgba.clear();
        for i in captured_cape.len { pmgr.players[pidx].cape_rgba.push(captured_cape[i]); }
        pmgr.players[pidx].cape_width = captured_cw;
        pmgr.players[pidx].cape_height = captured_ch;
    }
    pmgr.players[pidx].cape_id.clear();
    for i in captured_cape_id.len { pmgr.players[pidx].cape_id.push(captured_cape_id[i]); }
    pmgr.players[pidx].xuid.clear();
    for i in captured_xuid.len { pmgr.players[pidx].xuid.push(captured_xuid[i]); }
    pmgr.players[pidx].playfab_id.clear();
    for i in captured_playfab.len { pmgr.players[pidx].playfab_id.push(captured_playfab[i]); }
    if has_cap_uuid {
        for i in 16 { s.peers[peer_idx].client_uuid[i] = captured_uuid[i]; }
        s.peers[peer_idx].has_client_uuid = true;
    } else {
        s.peers[peer_idx].has_client_uuid = false;
    }
    // Bedrock clients already supply their own RGBA skin in the Login JWT; never block
    // the RakNet UDP loop with synchronous Mojang/Ely.by HTTP requests during login.
    s.peers[peer_idx].player_idx = pidx;
    s.peers[peer_idx].entity_id = pmgr.players[pidx].entity_id;
    s.peers[peer_idx].logged_in = true;
    var jlog: u8[>..] = [];
    format(jlog, "Player ", uname, " joined (Bedrock from ", s.peers[peer_idx].host, ":", s.peers[peer_idx].port, ", skin=", pmgr.players[pidx].skin_width, "x", pmgr.players[pidx].skin_height, ")");
    logging::info("bedrock", jlog);
    let _ = plugin::emit_actor(plugin::EventKind.PlayerJoin, uname);

    var ps: u8[>..] = [];
    bedrock_packets::encode_play_status(ps, bedrock_packets::PLAY_STATUS_LOGIN_SUCCESS);
    send_reliable(s, peer_idx, ps);

    var rpi: u8[>..] = [];
    bedrock_packets::encode_resource_packs_info(rpi);
    send_reliable(s, peer_idx, rpi);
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
    if !s.peers[peer_idx].logged_in || s.peers[peer_idx].start_game_sent || s.peers[peer_idx].pending_disconnect { return; }
    let status, ok_s = bedrock_packets::decode_resource_pack_client_response(body);
    if !ok_s {
        logging::warn("bedrock", "Failed to decode ResourcePackClientResponse");
        disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack response");
        return;
    }
    if status == 0 {
        // Cancel / Refused: disconnect cleanly
        disconnect_resource_pack_peer(s, peer_idx, "Resource pack download cancelled");
    } else if status == 1 {
        if s.peers[peer_idx].rp_stack_sent {
            logging::warn("bedrock", "Out-of-order ResourcePackClientResponse status 1 after ResourcePackStack");
            disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack state");
            return;
        }
        // Downloading (SendPacks): send ResourcePackDataInfo (0x52) for each requested pack
        var req_ids: u8[..64][>..] = [];
        if !bedrock_packets::decode_resource_pack_downloading_ids(body, req_ids) {
            logging::warn("bedrock", "Failed to decode ResourcePackClientResponse downloading pack list");
            disconnect_resource_pack_peer(s, peer_idx, "Invalid resource pack request");
            return;
        }
        // Validate the entire request before mutating per-peer state.
        var new_indices: i64[..32] = [];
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
            if count == 0 || count > 1024 {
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
            }
        }
        if s.peers[peer_idx].pack_downloads.len + new_indices.len > 32 {
            logging::warn("bedrock", "ResourcePackClientResponse exceeded max pack downloads");
            disconnect_resource_pack_peer(s, peer_idx, "Too many resource packs requested");
            return;
        }
        for idx in new_indices {
            let count = resourcepack::chunk_count(resourcepack::g_packs.packs[idx].data_len, resourcepack::PACK_CHUNK_SIZE);
            s.peers[peer_idx].pack_downloads.push(PackDownload { pack_idx: idx, count: count });
        }
        for i in req_ids.len {
            let idx = resourcepack::find_by_pack_id(resourcepack::g_packs, req_ids[i]);
            if idx >= 0 {
                let pk = resourcepack::g_packs.packs[idx];
                let cnt = resourcepack::chunk_count(pk.size, resourcepack::PACK_CHUNK_SIZE);
                var info_pkt: u8[>..] = [];
                bedrock_packets::encode_resource_pack_data_info(
                    info_pkt,
                    req_ids[i],
                    resourcepack::PACK_CHUNK_SIZE,
                    cnt,
                    pk.size as u64,
                    pk.sha256_raw,
                );
                send_reliable(s, peer_idx, info_pkt);
                var plog: u8[>..] = [];
                format(plog, "Sent ResourcePackDataInfo for ", req_ids[i], " (", pk.size, " bytes, ", cnt, " chunks)");
                logging::info("bedrock", plog);
            }
        }
    } else if status == 2 {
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
    } else if status == 3 {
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
    if !s.peers[peer_idx].logged_in || s.peers[peer_idx].rp_stack_sent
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
    if transfer_idx < 0 || chunk_idx >= s.peers[peer_idx].pack_downloads[transfer_idx].count { return; }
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

fn handle_sub_chunk_request(s: Server&, peer_idx: i64, body: const u8[:], w: world::World&) {
    var dxs: i8[>..] = [];
    var dys: i8[>..] = [];
    var dzs: i8[>..] = [];
    let dim, cx, cy, cz, ok_sc = bedrock_packets::decode_subchunk_request_header(body, dxs, dys, dzs);
    if !ok_sc || dxs.len == 0 { return; }
    var sc_body: u8[>..] = [];
    sc_body.push(0); // CacheEnabled = false
    codec::write_zigzag32(sc_body, dim);
    // Protocol 2225 SubChunkPos is 3x fixed little-endian int32 (12 bytes).
    binary::write_i32le(sc_body, cx);
    binary::write_i32le(sc_body, cy);
    binary::write_i32le(sc_body, cz);
    codec::write_u32(sc_body, dxs.len as u32);
    for i in dxs.len {
        let abs_x = cx + dxs[i];
        let abs_y = cy + dys[i];
        let abs_z = cz + dzs[i];
        let sec_idx = abs_y + 4; // Overworld MIN_Y=-64 -> sec 0 = subchunk Y -4
        if sec_idx < 0 || sec_idx >= 24 {
            var empty_raw: u8[>..] = [];
            bedrock_packets::encode_subchunk_entry_into(sc_body, dxs[i], dys[i], dzs[i], 5, empty_raw);
        } else {
            let cidx = world::ensure_chunk(w, abs_x, abs_z);
            let is_uni, uni_blk = chunk::is_section_uniform_block(w.chunks[cidx], sec_idx);
            if is_uni && uni_blk == 0 {
                var empty_raw: u8[>..] = [];
                bedrock_packets::encode_subchunk_entry_with_heightmap(sc_body, dxs[i], dys[i], dzs[i], w.chunks[cidx], sec_idx, 6, empty_raw);
            } else {
                var raw_sc: u8[>..] = [];
                bedrock_packets::encode_subchunk_v9(raw_sc, w.chunks[cidx], sec_idx);
                bedrock_packets::encode_subchunk_entry_with_heightmap(sc_body, dxs[i], dys[i], dzs[i], w.chunks[cidx], sec_idx, 1, raw_sc);
            }
        }
    }
    var sc_pkt: u8[>..] = [];
    bedrock_packets::wrap_game_batch(sc_pkt, bedrock_packets::PK_SUB_CHUNK, sc_body);
    send_reliable(s, peer_idx, sc_pkt);
}

fn handle_request_chunk_radius(s: Server&, peer_idx: i64, body: const u8[:], w: world::World&, pmgr: player::Manager&, perms: permission::Engine&, drop_store: drops::Store&, mobs: mob::Store&) {
    if !s.peers[peer_idx].start_game_sent { return; }
    let req_r, _, ok_r = codec::read_zigzag32(body, 0);
    let radius = if ok_r && req_r >= 2 && req_r <= s.view_dist { req_r } else if s.view_dist < 4 { s.view_dist } else { 4 };
    s.peers[peer_idx].view_dist = radius;
    var cru: u8[>..] = [];
    bedrock_packets::encode_chunk_radius_updated(cru, radius);
    send_reliable(s, peer_idx, cru);

    let pidx = s.peers[peer_idx].player_idx;
    if pidx >= 0 && pidx < pmgr.players.len {
        let p = pmgr.players[pidx];
        let scx = world::floor_div16(floor(p.x) as i32);
        let scz = world::floor_div16(floor(p.z) as i32);
        let send_r = if radius > 10 { 10 } else { radius };
        var pub: u8[>..] = [];
        let pub_r = ((send_r + 4) * 16) as u32;
        bedrock_packets::encode_network_chunk_publisher_update(pub, scx * 16 + 8, floor(p.y) as i32, scz * 16 + 8, if pub_r < 96 { 96 } else { pub_r });
        send_reliable(s, peer_idx, pub);

        // Queue chunks in concentric rings (center-outward) up to viewDistance (max 10)
        // and pace delivery at 8 chunks/tick to avoid UDP buffer bursts.
        s.peers[peer_idx].chunk_q_cx.clear();
        s.peers[peer_idx].chunk_q_cz.clear();
        s.peers[peer_idx].chunk_q_head = 0;
        enqueue_peer_chunk(s, peer_idx, scx, scz);
        var ring: i32 = 1;
        while ring <= send_r {
            var dz: i32 = -ring;
            while dz <= ring {
                var dx: i32 = -ring;
                while dx <= ring {
                    if dx == -ring || dx == ring || dz == -ring || dz == ring {
                        enqueue_peer_chunk(s, peer_idx, scx + dx, scz + dz);
                    }
                    dx++;
                }
                dz++;
            }
            ring++;
        }
        if !s.peers[peer_idx].initial_radius_sent {
            s.peers[peer_idx].initial_radius_sent = true;
            let is_op = permission::is_op(perms, p.username);
            send_spawn_bootstrap(s, peer_idx, w, pmgr, drop_store, mobs, is_op);
        } else {
            pump_peer_chunks(s, peer_idx, w, 8);
        }
    }
}
