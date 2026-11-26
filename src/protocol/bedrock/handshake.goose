// Bedrock Edition Protocol 2193 handshake, login, resource pack, and chunk request handlers.
namespace bedrock_proto;

import std;
import binary;
import core.version;
import core.access;
import core.logging;
import core.auth;
import plugin.plugin;
import world.world;
import world.chunk;
import entity.player;
import protocol.codec;
import protocol.skinbridge;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;

fn handle_request_network_settings(s: Server&, peer_idx: i64, body: const u8[:]) {
    let cli_proto, ok_p = binary::read_i32be(body, 0);
    if ok_p {
        let _, ver_ok = version::resolve(version::Edition.Bedrock, cli_proto);
        if !ver_ok {
            var disc: u8[>..] = [];
            bedrock_packets::encode_disconnect(disc, "Unsupported Bedrock protocol version (requires 26.52 / protocol 2193)");
            send_reliable(s, peer_idx, disc);
            s.peers[peer_idx].active = false;
            return;
        }
    }
    var log_buf: u8[>..] = [];
    if ok_p {
        format(log_buf, "RequestNetworkSettings (proto=", cli_proto, ") -> sending NetworkSettings (Flate, threshold=256)");
    } else {
        format(log_buf, "RequestNetworkSettings -> sending NetworkSettings (Flate, threshold=256)");
    }
    logging::info("bedrock", log_buf);
    var ns: u8[>..] = [];
    bedrock_packets::encode_network_settings(ns, 256, 0x0000); // Flate (0x00), threshold=256
    send_reliable(s, peer_idx, ns);
}

fn handle_login(s: Server&, peer_idx: i64, body: const u8[:], w: world::World&, pmgr: player::Manager&) {
    var uname: u8[..32] = "BedrockPlayer";
    var parsed_real = false;
    var captured_skin: u8[>..] = [];
    var captured_sw:   u32     = 0;
    var captured_sh:   u32     = 0;
    if body.len > 8 {
        let req_len, n1, ok1 = codec::read_i32(body, 4);
        if ok1 && req_len > 8 && 4 + n1 + req_len <= body.len {
            var bid = auth::BedrockIdentityData {};
            var bcd = auth::BedrockClientData {};
            var skin_rgba: u8[>..] = [];
            if auth::parse_bedrock_login_payload(body[4 + n1..4 + n1 + req_len], bid, bcd, skin_rgba) && bid.display_name.len > 0 {
                uname.clear();
                for i in bid.display_name.len {
                    if i < 32 { uname.push(bid.display_name[i]); }
                }
                if bcd.skin_width > 0 && bcd.skin_height > 0 && skin_rgba.len == (bcd.skin_width as i64) * bcd.skin_height * 4 {
                    captured_skin.append(skin_rgba);
                    captured_sw = bcd.skin_width as u32;
                    captured_sh = bcd.skin_height as u32;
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
    if captured_skin.len > 0 && captured_skin.len <= 16384 {
        for i in captured_skin.len { pmgr.players[pidx].skin_rgba.push(captured_skin[i]); }
        pmgr.players[pidx].skin_width = captured_sw;
        pmgr.players[pidx].skin_height = captured_sh;
    } else if captured_skin.len > 16384 && captured_sw > 0 && captured_sh > 0 {
        // Normalize HD Bedrock skins (128x128 / 256x256) to 64x64 RGBA via SkinBridge box filter
        var norm64: u8[>..] = [];
        if skinbridge::compress_bedrock_skin_rgba(captured_skin, captured_sw as i32, captured_sh as i32, norm64) && norm64.len == 16384 {
            for i in norm64.len { pmgr.players[pidx].skin_rgba.push(norm64[i]); }
            pmgr.players[pidx].skin_width = 64;
            pmgr.players[pidx].skin_height = 64;
        }
    }
    // Best-effort skin lookup (Mojang / Ely.by per skinSource config) so Java players see a matching skin.
    if s.port != 39132 && s.port != 39332 {
        var tval:        u8[>..] = [];
        var tsig:        u8[>..] = [];
        var unused_rgba: u8[>..] = [];
        let sw, sh, slim, ok_m = auth::fetch_skin_by_source(s.skin_source, uname, tval, tsig, unused_rgba);
        if ok_m {
            if tval.len <= 1024 {
                for i in tval.len { pmgr.players[pidx].skin_tex_val.push(tval[i]); }
            }
            if tsig.len <= 1024 {
                for i in tsig.len { pmgr.players[pidx].skin_tex_sig.push(tsig[i]); }
            }
            if pmgr.players[pidx].skin_rgba.len == 0 && unused_rgba.len > 0 && unused_rgba.len <= 16384 {
                for i in unused_rgba.len { pmgr.players[pidx].skin_rgba.push(unused_rgba[i]); }
                pmgr.players[pidx].skin_width = sw;
                pmgr.players[pidx].skin_height = sh;
                pmgr.players[pidx].skin_slim = slim;
            }
        }
    }
    s.peers[peer_idx].player_idx = pidx;
    s.peers[peer_idx].entity_id = pmgr.players[pidx].entity_id;
    s.peers[peer_idx].logged_in = true;
    var jlog: u8[>..] = [];
    format(jlog, "Player ", uname, " joined (Bedrock from ", s.peers[peer_idx].host, ":", s.peers[peer_idx].port, ")");
    logging::info("bedrock", jlog);
    let _ = plugin::emit_actor(plugin::EventKind.PlayerJoin, uname);

    var ps: u8[>..] = [];
    bedrock_packets::encode_play_status(ps, bedrock_packets::PLAY_STATUS_LOGIN_SUCCESS);
    send_reliable(s, peer_idx, ps);

    var rpi: u8[>..] = [];
    bedrock_packets::encode_resource_packs_info(rpi);
    send_reliable(s, peer_idx, rpi);
}

fn handle_resource_pack_client_resp(s: Server&, peer_idx: i64, body: const u8[:], w: world::World&, pmgr: player::Manager&) {
    let status, ok_s = bedrock_packets::decode_resource_pack_client_response(body);
    if !ok_s { return; }
    if status == 2 {
        logging::info("bedrock", "ResourcePackClientResponse downloadingfinished -> sending ResourcePackStack");
        var stack: u8[>..] = [];
        bedrock_packets::encode_resource_pack_stack(stack);
        send_reliable(s, peer_idx, stack);
    } else if status == 3 {
        logging::info("bedrock", "ResourcePackClientResponse resourcepackstackfinished -> sending StartGame sequence");
        send_start_game_sequence(s, peer_idx, w, pmgr);
    }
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
    // Protocol 2193 SubChunkPos is 3x fixed little-endian int32 (12 bytes).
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

fn handle_request_chunk_radius(s: Server&, peer_idx: i64, body: const u8[:], w: world::World&, pmgr: player::Manager&) {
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
        bedrock_packets::encode_network_chunk_publisher_update(pub, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32, ((send_r + 2) * 16) as u32);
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
        pump_peer_chunks(s, peer_idx, w, 8);
        if !s.peers[peer_idx].initial_radius_sent {
            s.peers[peer_idx].initial_radius_sent = true;
            var ps: u8[>..] = [];
            bedrock_packets::encode_play_status(ps, bedrock_packets::PLAY_STATUS_PLAYER_SPAWN);
            send_reliable(s, peer_idx, ps);
            var init_pkt: u8[>..] = [];
            bedrock_packets::encode_set_local_player_init(init_pkt, p.entity_id as! u64);
            send_reliable(s, peer_idx, init_pkt);
        }
    }
}
