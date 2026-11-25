// Native Minecraft: Bedrock Edition UDP / RakNet Server (Protocols 1001 & 2193).
// Handles RakNet Unconnected Ping/Pong MOTD, OpenConnection 1/2, FrameSet ACK,
// ConnectedPing/Pong, ConnectionRequest/Accepted, NewIncomingConnection, and full
// GamePacket (0xFE) Login -> ResourcePacks -> StartGame -> LevelChunk -> Play loop.
namespace bedrock_proto;

import std;
import os;
import binary;
import math;
import core.net;
import core.auth;
import core.version;
import core.config;
import core.logging;
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import gameplay.loot;
import gameplay.drops;
import gameplay.permission;
import gameplay.command;
import world.world;
import world.redstone;
import world.crack;
import protocol.codec;
import protocol.bedrock_packets;
import entity.player;
import entity.mob;
import entity.combat_sim;

const RAKNET_MAGIC: u8[16] = [
    0x00, 0xFF, 0xFF, 0x00, 0xFE, 0xFE, 0xFE, 0xFE,
    0xFD, 0xFD, 0xFD, 0xFD, 0x12, 0x34, 0x56, 0x78,
];

const ID_UNCONNECTED_PING:      u8 = 0x01;
const ID_UNCONNECTED_PING_OPEN: u8 = 0x02;
const ID_OPEN_CONN_REQ_1:       u8 = 0x05;
const ID_OPEN_CONN_REPLY_1:     u8 = 0x06;
const ID_OPEN_CONN_REQ_2:       u8 = 0x07;
const ID_OPEN_CONN_REPLY_2:     u8 = 0x08;
const ID_UNCONNECTED_PONG:      u8 = 0x1C;

const MAX_SPLIT_PARTS: i64 = 256;
const SPLIT_PART_CAP:  i64 = 1500;
const RETX_SLOTS:      i64 = 64;

struct RetxEntry {
    valid: bool     = false,
    seq:   u32      = 0,
    len:   u16      = 0,
    data:  u8[1500] = [0; 1500],
}

struct PeerRetx {
    entries: RetxEntry[64] = [RetxEntry {}; 64],
}

struct SplitReassembly {
    active:    bool       = false,
    split_id:  u16        = 0,
    count:     u32        = 0,
    received:  u32        = 0,
    got_mask:  u64[4]     = [0; 4],
    part_lens: u16[256]   = [0; 256],
    part_bufs: u8[384000] = [0; 384000], // 256 * 1500
}

struct BedrockPeer {
    host:       u8[..32] = "",
    port:       i32      = 0,
    mtu:        u16      = 1400,
    send_seq:   u32      = 0,
    msg_idx:    u32      = 0,
    order_idx:  u32      = 0,
    next_split: u16      = 0,
    last_cx:    i32      = 0,
    last_cz:    i32      = 0,
    view_dist:  i32      = 4,
    connected:  bool     = false,
    logged_in:  bool     = false,
    spawned:    bool     = false,
    player_idx: i64      = -1,
    active:     bool     = true,
}

struct BedrockBlockRelay {
    x:     i32 = 0,
    y:     i32 = 0,
    z:     i32 = 0,
    state: u16 = 0,
}

struct BedrockChatRelay {
    text: u8[..160] = "",
}

struct Server {
    udp_fd:           i64                     = -1,
    port:             i32                     = 19132,
    server_guid:      u64                     = 0x4C57474F4F534501,
    motd:             u8[..128]               = "LivingWorld Server (Goose)",
    world_name:       u8[..64]                = "LivingWorld",
    max_p:            i32                     = 20,
    view_dist:        i32                     = 8,
    default_gamemode: i32                     = 0,
    peers:            BedrockPeer[..32]       = [],
    pending_blocks:   BedrockBlockRelay[..32] = [],
    pending_chats:    BedrockChatRelay[..16]  = [],
}

var g_reasm: SplitReassembly[32] = [SplitReassembly {}; 32];
var g_retx:  PeerRetx[32]        = [PeerRetx {}; 32];

fn start(s: Server&, cfg: config::Config) -> bool {
    s.port = cfg.bedrock.port;
    s.max_p = cfg.bedrock.max_players;
    s.view_dist = cfg.bedrock.view_distance;
    s.default_gamemode = cfg.default_gamemode;
    s.motd.clear();
    for i in cfg.motd.len {
        if i < 128 { s.motd.push(cfg.motd[i]); }
    }
    s.udp_fd = net::udp_bind(cfg.bedrock.bind, cfg.bedrock.port);
    if s.udp_fd < 0 {
        logging::err("bedrock", "failed to bind Bedrock UDP listener");
        return false;
    }
    var msg: u8[>..] = [];
    format(msg, "Bedrock Edition UDP/RakNet listening on ", cfg.bedrock.bind, ":", cfg.bedrock.port);
    logging::info("bedrock", msg);
    return true;
}

fn stop(s: Server&) {
    s.peers.clear();
    for i in 32 {
        g_reasm[i].active = false;
        for j in 64 { g_retx[i].entries[j].valid = false; }
    }
    if s.udp_fd >= 0 {
        net::close(s.udp_fd);
        s.udp_fd = -1;
    }
}

fn ensure_peer(s: Server&, host: const u8[:], port: i32) -> i64 {
    var free_idx: i64 = -1;
    for i in s.peers.len {
        if s.peers[i].active && s.peers[i].port == port && s.peers[i].host == host {
            return i;
        }
        if !s.peers[i].active && free_idx < 0 {
            free_idx = i;
        }
    }
    var peer = BedrockPeer { host: "", port: port, active: true };
    let n = if host.len < 32 { host.len } else { 32 };
    for i in n { peer.host.push(host[i]); }
    if free_idx >= 0 {
        s.peers[free_idx] = peer;
        g_reasm[free_idx].active = false;
        return free_idx;
    }
    if s.peers.len < 32 {
        let idx = s.peers.len;
        s.peers.push(peer);
        g_reasm[idx].active = false;
        return idx;
    }
    return -1;
}

fn retx_store(peer_idx: i64, seq: u32, frame: const u8[:]) {
    if peer_idx < 0 || peer_idx >= 32 || frame.len > 1500 { return; }
    let slot = (seq & 63) as i64;
    g_retx[peer_idx].entries[slot].valid = true;
    g_retx[peer_idx].entries[slot].seq = seq;
    g_retx[peer_idx].entries[slot].len = frame.len as u16;
    for i in frame.len { g_retx[peer_idx].entries[slot].data[i] = frame[i]; }
}

fn handle_ack_nack(s: Server&, peer_idx: i64, data: const u8[:], is_nack: bool) {
    if peer_idx < 0 || peer_idx >= 32 || data.len < 3 { return; }
    let rec_cnt, ok_c = binary::read_u16be(data, 1);
    if !ok_c { return; }
    var off: i64 = 3;
    for _ in rec_cnt {
        if off + 4 > data.len { break; }
        let single = data[off] != 0;
        off++;
        let start_seq, ok1 = bedrock_packets::read_u24le(data, off);
        if !ok1 { break; }
        off += 3;
        var end_seq = start_seq;
        if !single {
            let es, ok2 = bedrock_packets::read_u24le(data, off);
            if !ok2 { break; }
            off += 3;
            end_seq = es;
        }
        var seq = start_seq;
        var lim = 0;
        while seq <= end_seq && lim < 64 {
            let slot = (seq & 63) as i64;
            if g_retx[peer_idx].entries[slot].valid && g_retx[peer_idx].entries[slot].seq == seq {
                if is_nack {
                    let flen = g_retx[peer_idx].entries[slot].len as i64;
                    let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, g_retx[peer_idx].entries[slot].data[..flen]);
                } else {
                    g_retx[peer_idx].entries[slot].valid = false;
                }
            }
            seq++;
            lim++;
        }
    }
}

fn send_reliable(s: Server&, peer_idx: i64, payload: const u8[:]) {
    if s.udp_fd < 0 || peer_idx < 0 || peer_idx >= s.peers.len { return; }
    if !s.peers[peer_idx].active || s.peers[peer_idx].port <= 0 { return; }
    var max_chunk: i64 = (s.peers[peer_idx].mtu as i64) - 64;
    if max_chunk < 400 { max_chunk = 400; }
    if max_chunk > 1350 { max_chunk = 1350; }
    if payload.len <= max_chunk {
        let seq = s.peers[peer_idx].send_seq;
        var frame: u8[>..] = [];
        bedrock_packets::encode_frameset_reliable_ordered(
            frame,
            seq,
            s.peers[peer_idx].msg_idx,
            s.peers[peer_idx].order_idx,
            payload,
        );
        s.peers[peer_idx].send_seq++;
        s.peers[peer_idx].msg_idx++;
        s.peers[peer_idx].order_idx++;
        retx_store(peer_idx, seq, frame);
        let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, frame);
        return;
    }
    // Split oversized payloads into MTU-safe RakNet fragments
    let parts = ((payload.len + max_chunk - 1) / max_chunk) as u32;
    let sid = s.peers[peer_idx].next_split;
    s.peers[peer_idx].next_split++;
    let oidx = s.peers[peer_idx].order_idx;
    s.peers[peer_idx].order_idx++;
    var pi: u32 = 0;
    while pi < parts {
        let start = pi * max_chunk;
        let end = if start + max_chunk < payload.len { start + max_chunk } else { payload.len };
        let seq = s.peers[peer_idx].send_seq;
        var frame: u8[>..] = [];
        bedrock_packets::encode_frameset_reliable_ordered_split(
            frame,
            seq,
            s.peers[peer_idx].msg_idx,
            oidx,
            parts,
            sid,
            pi,
            payload[start..end],
        );
        s.peers[peer_idx].send_seq++;
        s.peers[peer_idx].msg_idx++;
        retx_store(peer_idx, seq, frame);
        let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, frame);
        pi++;
    }
}

fn broadcast_weather(s: Server&, raining: bool, thundering: bool) {
    var ev: u8[>..] = [];
    bedrock_packets::encode_level_event(ev, if raining { 3001 } else { 3003 }, 0.0, 0.0, 0.0, if raining { 65535 } else { 0 });
    broadcast_game_packet(s, ev);
    var tev: u8[>..] = [];
    bedrock_packets::encode_level_event(tev, if raining && thundering { 3002 } else { 3004 }, 0.0, 0.0, 0.0, if raining && thundering { 65535 } else { 0 });
    broadcast_game_packet(s, tev);
}

fn broadcast_game_packet(s: Server&, batch_payload: const u8[:]) {
    if s.udp_fd < 0 { return; }
    for i in s.peers.len {
        if s.peers[i].active && s.peers[i].spawned && s.peers[i].port > 0 {
            send_reliable(s, i, batch_payload);
        }
    }
}

fn broadcast_game_packet_except(s: Server&, exclude_idx: i64, batch_payload: const u8[:]) {
    if s.udp_fd < 0 { return; }
    for i in s.peers.len {
        if i != exclude_idx && s.peers[i].active && s.peers[i].spawned && s.peers[i].port > 0 {
            send_reliable(s, i, batch_payload);
        }
    }
}

fn has_magic(data: const u8[:], at: i64) -> bool {
    if at + 16 > data.len { return false; }
    for i in 16 {
        if data[at + i] != RAKNET_MAGIC[i] { return false; }
    }
    return true;
}

fn split_peer(peer: const u8[:]) -> const u8[:], i32 {
    var colon: i64 = -1;
    for i in peer.len {
        if peer[i] == ':' { colon = i; }
    }
    if colon < 0 { return peer, 0; }
    let host = peer[..colon];
    let port_str = peer[colon + 1..];
    var port: i32 = 0;
    for i in port_str.len {
        let c = port_str[i];
        if c >= '0' && c <= '9' {
            port = port * 10 + (c - '0');
        }
    }
    return host, port;
}

fn build_unconnected_pong(s: Server&, ping_time: i64, online: i32, out: u8[>..]&) {
    let cur = version::current();
    var motd_str: u8[>..] = [];
    format(motd_str, "MCPE;", s.motd, ";", cur.bedrock_protocol, ";1.26.50;", online, ";", s.max_p, ";", s.server_guid, ";", s.world_name, ";Survival;0;", s.port, ";", s.port, ";0;0;");

    out.push(ID_UNCONNECTED_PONG);
    binary::write_i64be(out, ping_time);
    binary::write_u64be(out, s.server_guid);
    for b in RAKNET_MAGIC { out.push(b); }
    binary::write_u16be(out, motd_str.len as u16);
    out.append(motd_str);
}

fn send_start_game_sequence(s: Server&, peer_idx: i64, w: world::World&, pmgr: player::Manager&) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p = pmgr.players[pidx];
    let scx = world::floor_div16(floor(p.x) as i32);
    let scz = world::floor_div16(floor(p.z) as i32);
    s.peers[peer_idx].last_cx = scx;
    s.peers[peer_idx].last_cz = scz;
    let eye_y: f32 = (p.y + 1.62) as f32;

    // Exact gophertunnel v1.62.0 (1.26.50 / Protocol 2193) startGame sequence
    var jig: u8[>..] = [];
    bedrock_packets::encode_jigsaw_structure_data(jig);
    send_reliable(s, peer_idx, jig);

    var vox: u8[>..] = [];
    bedrock_packets::encode_voxel_shapes(vox);
    send_reliable(s, peer_idx, vox);

    var sg: u8[>..] = [];
    bedrock_packets::encode_start_game(sg, p.entity_id, p.gamemode, p.x as f32, eye_y, p.z as f32, w.seed, s.world_name);
    send_reliable(s, peer_idx, sg);

    var ireg: u8[>..] = [];
    bedrock_packets::encode_item_registry(ireg);
    send_reliable(s, peer_idx, ireg);

    var cc: u8[>..] = [];
    bedrock_packets::encode_creative_content_empty(cc);
    send_reliable(s, peer_idx, cc);

    var ce: u8[>..] = [];
    bedrock_packets::encode_set_commands_enabled(ce, true);
    send_reliable(s, peer_idx, ce);

    var st: u8[>..] = [];
    bedrock_packets::encode_set_time(st, w.daytime as i32);
    send_reliable(s, peer_idx, st);

    var pub: u8[>..] = [];
    let pub_r = ((s.peers[peer_idx].view_dist + 4) * 16) as u32;
    bedrock_packets::encode_network_chunk_publisher_update(pub, scx * 16 + 8, floor(p.y) as i32, scz * 16 + 8, if pub_r < 96 { 96 } else { pub_r });
    send_reliable(s, peer_idx, pub);

    // Send 3x3 spawn chunks in SubChunk-request mode (client pulls SubChunk v9 on demand)
    var dz: i32 = -1;
    while dz <= 1 {
        var dx: i32 = -1;
        while dx <= 1 {
            let cidx = world::ensure_chunk(w, scx + dx, scz + dz);
            var lc: u8[>..] = [];
            bedrock_packets::encode_level_chunk_subchunk_mode(lc, w.chunks[cidx]);
            send_reliable(s, peer_idx, lc);
            dx++;
        }
        dz++;
    }

    // Teleport + gamemode + abilities + attributes + actor data (air=300) + 4 inventory windows
    var tp: u8[>..] = [];
    bedrock_packets::encode_move_player_teleport(tp, p.entity_id as! u64, p.x as f32, eye_y, p.z as f32, p.pitch, p.yaw);
    send_reliable(s, peer_idx, tp);

    var gm: u8[>..] = [];
    bedrock_packets::encode_set_player_game_type(gm, p.gamemode);
    send_reliable(s, peer_idx, gm);

    var ab: u8[>..] = [];
    bedrock_packets::encode_update_abilities(ab, p.entity_id, p.gamemode, true);
    send_reliable(s, peer_idx, ab);

    var attrs: u8[>..] = [];
    bedrock_packets::encode_update_attributes(
        attrs,
        p.entity_id as! u64,
        p.health,
        p.max_health,
        p.hunger_state.food,
        p.hunger_state.saturation,
        w.age as! u64,
    );
    send_reliable(s, peer_idx, attrs);

    var ad: u8[>..] = [];
    bedrock_packets::encode_set_actor_data_local(ad, p.entity_id as! u64, w.age as! u64);
    send_reliable(s, peer_idx, ad);

    var inv0: u8[>..] = [];
    bedrock_packets::encode_inventory_content_empty(inv0, 0, 36);
    send_reliable(s, peer_idx, inv0);
    var inv_arm: u8[>..] = [];
    bedrock_packets::encode_inventory_content_empty(inv_arm, 120, 4);
    send_reliable(s, peer_idx, inv_arm);
    var inv_off: u8[>..] = [];
    bedrock_packets::encode_inventory_content_empty(inv_off, 119, 1);
    send_reliable(s, peer_idx, inv_off);
    var inv_ui: u8[>..] = [];
    bedrock_packets::encode_inventory_content_empty(inv_ui, 124, 54);
    send_reliable(s, peer_idx, inv_ui);

    var ps: u8[>..] = [];
    bedrock_packets::encode_play_status(ps, bedrock_packets::PLAY_STATUS_PLAYER_SPAWN);
    send_reliable(s, peer_idx, ps);

    var init_pkt: u8[>..] = [];
    bedrock_packets::encode_set_local_player_init(init_pkt, p.entity_id as! u64);
    send_reliable(s, peer_idx, init_pkt);

    s.peers[peer_idx].spawned = true;
    logging::info("bedrock", "Sent StartGame + ItemRegistry + SubChunk LevelChunks + PlayerSpawn");
}

fn emit_block_change(s: Server&, x: i32, y: i32, z: i32, state: u16) {
    var ub: u8[>..] = [];
    bedrock_packets::encode_update_block(ub, x, y, z, state);
    broadcast_game_packet(s, ub);
    if s.pending_blocks.len < 32 {
        s.pending_blocks.push(BedrockBlockRelay { x: x, y: y, z: z, state: state });
    }
}

fn trigger_redstone_and_tnt(s: Server&, w: world::World&, pmgr: player::Manager&, x: i32, y: i32, z: i32) {
    var changed:  redstone::ChangedBlock[>..] = [];
    var tnt_hits: redstone::ChangedBlock[>..] = [];
    let _ = redstone::propagate_collect(w, x, y, z, changed, tnt_hits);
    for ch in changed {
        emit_block_change(s, ch.x, ch.y, ch.z, ch.state);
    }
    for tnt in tnt_hits {
        world::set_block(w, tnt.x, tnt.y, tnt.z, blocks::AIR);
        emit_block_change(s, tnt.x, tnt.y, tnt.z, blocks::AIR);
        let _ = combat_sim::explode(w, pmgr, tnt.x + 0.5, tnt.y + 0.5, tnt.z + 0.5, 3.0);
        var dz: i32 = -2;
        while dz <= 2 {
            var dy: i32 = -2;
            while dy <= 2 {
                var dx: i32 = -2;
                while dx <= 2 {
                    let bx = tnt.x + dx;
                    let by = tnt.y + dy;
                    let bz = tnt.z + dz;
                    if world::get_block(w, bx, by, bz) == blocks::AIR {
                        emit_block_change(s, bx, by, bz, blocks::AIR);
                    }
                    dx++;
                }
                dy++;
            }
            dz++;
        }
    }
}

fn handle_single_game_packet(
    s:          Server&,
    peer_idx:   i64,
    pk_id:      i32,
    body:       const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
) {
    if pk_id == bedrock_packets::PK_REQUEST_NETWORK_SETTINGS {
        logging::info("bedrock", "Received RequestNetworkSettings -> sending NetworkSettings (Flate, threshold=256)");
        var ns: u8[>..] = [];
        bedrock_packets::encode_network_settings(ns, 256, 0x0000); // Flate (0x00), threshold=256
        send_reliable(s, peer_idx, ns);
    } else if pk_id == bedrock_packets::PK_LOGIN {
        var uname: u8[..32] = "BedrockPlayer";
        // Try real 1.26.50 OIDC/legacy Login payload ([i32be proto][VarUInt len][conn_req])
        var parsed_real = false;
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
        let sx, sy, sz = world::find_safe_spawn(w);
        let pidx = player::spawn_player(pmgr, uname, version::Edition.Bedrock, sx + 0.5, sy, sz + 0.5, s.default_gamemode);
        s.peers[peer_idx].player_idx = pidx;
        s.peers[peer_idx].logged_in = true;
        var jlog: u8[>..] = [];
        format(jlog, "Player ", uname, " joined (Bedrock from ", s.peers[peer_idx].host, ":", s.peers[peer_idx].port, ")");
        logging::info("bedrock", jlog);

        var ps: u8[>..] = [];
        bedrock_packets::encode_play_status(ps, bedrock_packets::PLAY_STATUS_LOGIN_SUCCESS);
        send_reliable(s, peer_idx, ps);

        var rpi: u8[>..] = [];
        bedrock_packets::encode_resource_packs_info(rpi);
        send_reliable(s, peer_idx, rpi);
    } else if pk_id == bedrock_packets::PK_CLIENT_TO_SERVER_HANDSHAKE || pk_id == bedrock_packets::PK_CLIENT_CACHE_STATUS {
        // Accepted cleanly
    } else if pk_id == bedrock_packets::PK_RESOURCE_PACK_CLIENT_RESP {
        let status, ok_s = bedrock_packets::decode_resource_pack_client_response(body);
        if ok_s {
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
    } else if pk_id == bedrock_packets::PK_SUB_CHUNK_REQUEST {
        var dxs: i8[>..] = [];
        var dys: i8[>..] = [];
        var dzs: i8[>..] = [];
        let dim, cx, cy, cz, ok_sc = bedrock_packets::decode_subchunk_request_header(body, dxs, dys, dzs);
        if ok_sc && dxs.len > 0 {
            var sc_body: u8[>..] = [];
            sc_body.push(0); // CacheEnabled = false
            codec::write_zigzag32(sc_body, dim);
            codec::write_zigzag32(sc_body, cx);
            codec::write_zigzag32(sc_body, cy);
            codec::write_zigzag32(sc_body, cz);
            codec::write_u32(sc_body, dxs.len as u32);
            for i in dxs.len {
                let abs_x = cx + dxs[i];
                let abs_y = cy + dys[i];
                let abs_z = cz + dzs[i];
                let sec_idx = abs_y + 4; // Overworld MIN_Y=-64 -> sec 0 = subchunk Y -4
                if sec_idx < 0 || sec_idx >= 24 {
                    var empty_raw: u8[>..] = [];
                    bedrock_packets::encode_subchunk_entry_into(sc_body, dxs[i], dys[i], dzs[i], 2, empty_raw);
                } else {
                    let cidx = world::ensure_chunk(w, abs_x, abs_z);
                    var raw_sc: u8[>..] = [];
                    bedrock_packets::encode_subchunk_v9(raw_sc, w.chunks[cidx], sec_idx);
                    bedrock_packets::encode_subchunk_entry_into(sc_body, dxs[i], dys[i], dzs[i], 1, raw_sc);
                }
            }
            var sc_pkt: u8[>..] = [];
            bedrock_packets::wrap_game_batch(sc_pkt, bedrock_packets::PK_SUB_CHUNK, sc_body);
            send_reliable(s, peer_idx, sc_pkt);
        }
    } else if pk_id == bedrock_packets::PK_REQUEST_CHUNK_RADIUS {
        let req_r, _, ok_r = codec::read_zigzag32(body, 0);
        let radius = if ok_r && req_r >= 2 && req_r <= s.view_dist { req_r } else if s.view_dist < 4 { s.view_dist } else { 4 };
        s.peers[peer_idx].view_dist = radius;
        var cru: u8[>..] = [];
        bedrock_packets::encode_chunk_radius_updated(cru, radius);
        send_reliable(s, peer_idx, cru);
        let pidx = s.peers[peer_idx].player_idx;
        if pidx >= 0 && pidx < pmgr.players.len {
            let p = pmgr.players[pidx];
            var pub: u8[>..] = [];
            bedrock_packets::encode_network_chunk_publisher_update(pub, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32, ((radius + 4) * 16) as u32);
            send_reliable(s, peer_idx, pub);
        }
    } else if pk_id == bedrock_packets::PK_SET_LOCAL_PLAYER_INIT {
        logging::info("bedrock", "Bedrock client finished spawn initialization");
    } else if pk_id == bedrock_packets::PK_PLAYER_AUTH_INPUT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let ai, ok_ai = bedrock_packets::decode_player_auth_input(body);
        if ok_ai {
            // Bedrock PlayerAuthInput.Position.Y is eye height (+1.62); convert to canonical feet Y.
            let feet_y = (ai.y as f64) - 1.62;
            pmgr.players[pidx].yaw = ai.yaw;
            pmgr.players[pidx].pitch = ai.pitch;
            let _ = player::update_movement(pmgr.players[pidx], ai.x, feet_y, ai.z, true);
            let ncx = world::floor_div16(floor(ai.x as f64) as i32);
            let ncz = world::floor_div16(floor(ai.z as f64) as i32);
            if ncx != s.peers[peer_idx].last_cx || ncz != s.peers[peer_idx].last_cz {
                let old_cx = s.peers[peer_idx].last_cx;
                let old_cz = s.peers[peer_idx].last_cz;
                s.peers[peer_idx].last_cx = ncx;
                s.peers[peer_idx].last_cz = ncz;
                let r = if s.peers[peer_idx].view_dist > 4 { 4 } else { s.peers[peer_idx].view_dist };
                var pub: u8[>..] = [];
                bedrock_packets::encode_network_chunk_publisher_update(pub, ncx * 16 + 8, floor(feet_y) as i32, ncz * 16 + 8, ((r + 4) * 16) as u32);
                send_reliable(s, peer_idx, pub);
                var dz = -r;
                while dz <= r {
                    var dx = -r;
                    while dx <= r {
                        let cx = ncx + dx;
                        let cz = ncz + dz;
                        if cx < old_cx - r || cx > old_cx + r || cz < old_cz - r || cz > old_cz + r {
                            let cidx = world::ensure_chunk(w, cx, cz);
                            var lc: u8[>..] = [];
                            bedrock_packets::encode_level_chunk_subchunk_mode(lc, w.chunks[cidx]);
                            send_reliable(s, peer_idx, lc);
                        }
                        dx++;
                    }
                    dz++;
                }
            }
            var mv: u8[>..] = [];
            bedrock_packets::encode_move_player(mv, pmgr.players[pidx].entity_id as! u64, ai.x, ai.y, ai.z, ai.pitch, ai.yaw, true);
            broadcast_game_packet_except(s, peer_idx, mv);
        }
    } else if pk_id == bedrock_packets::PK_TEXT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len || body.len < 3 { return; }
        let msg, ok_m = bedrock_packets::decode_text(body);
        if ok_m && msg.len > 0 {
            var line: u8[>..] = [];
            format(line, "<", pmgr.players[pidx].username, "> ", msg);
            logging::info("chat", line);
            var txt: u8[>..] = [];
            bedrock_packets::encode_text(txt, 0, "", line);
            broadcast_game_packet(s, txt);
            if s.pending_chats.len < 16 {
                var relay = BedrockChatRelay {};
                let n = if line.len < 160 { line.len } else { 160 };
                for i in n { relay.text.push(line[i]); }
                s.pending_chats.push(relay);
            }
        }
    } else if pk_id == bedrock_packets::PK_COMMAND_REQUEST {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let cmd_str, _, ok_c = codec::read_string(body, 0, 256);
        if ok_c && cmd_str.len > 0 {
            let res = command::dispatch(pmgr.players[pidx].username, false, cmd_str, w, pmgr, perms);
            if res.output.len > 0 {
                var txt: u8[>..] = [];
                bedrock_packets::encode_text(txt, 5, "", res.output);
                send_reliable(s, peer_idx, txt);
            }
            if res.request_stop {
                net::request_stop();
            }
        }
    } else if pk_id == bedrock_packets::PK_INVENTORY_TRANSACTION {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let tx, ok_tx = bedrock_packets::decode_inventory_transaction(body);
        if !ok_tx { return; }
        if tx.tx_type == 2 {
            if tx.action_type == 2 {
                // Break block
                let cur_blk = world::get_block(w, tx.bx, tx.by, tx.bz);
                if cur_blk != blocks::AIR && (pmgr.players[pidx].gamemode == 1 || cur_blk != blocks::BEDROCK) {
                    world::set_block(w, tx.bx, tx.by, tx.bz, blocks::AIR);
                    emit_block_change(s, tx.bx, tx.by, tx.bz, blocks::AIR);
                    let popped = crack::cascade_support_break(w, tx.bx, tx.by, tx.bz);
                    for pi in popped {
                        emit_block_change(s, tx.bx, tx.by + 1 + pi, tx.bz, blocks::AIR);
                    }
                    if redstone::is_redstone_block(cur_blk) {
                        trigger_redstone_and_tnt(s, w, pmgr, tx.bx, tx.by, tx.bz);
                    }
                    if pmgr.players[pidx].gamemode != 1 {
                        let ld = loot::eval_block_loot(cur_blk, false, 0, w.rng_state);
                        if !item::is_empty(ld.stack) {
                            if !player::give_item(pmgr.players[pidx], ld.stack) {
                                let _ = drops::spawn(drop_store, tx.bx + 0.5, tx.by + 0.5, tx.bz + 0.5, ld.stack);
                            }
                        }
                    }
                }
            } else if tx.action_type == 0 {
                // Place block on adjacent face
                var px = tx.bx;
                var py = tx.by;
                var pz = tx.bz;
                if tx.face == 0 { py--; }
                else if tx.face == 1 { py++; }
                else if tx.face == 2 { pz--; }
                else if tx.face == 3 { pz++; }
                else if tx.face == 4 { px--; }
                else if tx.face == 5 { px++; }
                let hslot: i64 = if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 { tx.hotbar_slot } else { pmgr.players[pidx].selected_slot };
                let held = pmgr.players[pidx].inventory[hslot];
                let place_id = if !item::is_empty(held) { item::props(held.item_id).places_block } else { blocks::AIR };
                if place_id != blocks::AIR && world::get_block(w, px, py, pz) == blocks::AIR {
                    world::set_block(w, px, py, pz, place_id);
                    emit_block_change(s, px, py, pz, place_id);
                    if redstone::is_redstone_block(place_id) {
                        trigger_redstone_and_tnt(s, w, pmgr, px, py, pz);
                    }
                    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
                        pmgr.players[pidx].inventory[hslot].count--;
                        if pmgr.players[pidx].inventory[hslot].count == 0 {
                            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                        }
                    }
                }
            }
        } else if tx.tx_type == 3 && tx.action_type == 1 {
            // Attack mob or player
            let hslot: i64 = if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 { tx.hotbar_slot } else { pmgr.players[pidx].selected_slot };
            let held = pmgr.players[pidx].inventory[hslot];
            let base_dmg = if !item::is_empty(held) { item::props(held.item_id).attack_damage } else { 1.0 };
            let kb = combat::knockback_vector(pmgr.players[pidx].yaw, pmgr.players[pidx].sprinting, 0);
            let target_id = tx.target_runtime as i32;
            let midx = mob::find_by_entity_id(mobs, target_id);
            if midx >= 0 {
                let _, dealt, killed = mob::damage_mob_with_kb(mobs, midx, base_dmg as f32, kb.x, kb.z);
                if dealt && killed {
                    let ld = loot::eval_mob_loot(mob::kind_to_id(mobs.mobs[midx].kind), w.rng_state);
                    if !item::is_empty(ld.stack) {
                        let _ = drops::spawn(drop_store, mobs.mobs[midx].x, mobs.mobs[midx].y + 0.5, mobs.mobs[midx].z, ld.stack);
                    }
                }
            } else {
                for ti in pmgr.players.len {
                    if ti != pidx && pmgr.players[ti].online && pmgr.players[ti].entity_id == target_id {
                        let _ = player::apply_damage(pmgr.players[ti], base_dmg, false, false);
                        break;
                    }
                }
            }
        }
    } else if pk_id == bedrock_packets::PK_RESPAWN {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        if body.len >= 13 && body[12] == bedrock_packets::RESPAWN_CLIENT_READY {
            let sy = world::surface_y(w, 0, 0) + 1.0;
            player::respawn(pmgr.players[pidx], 0.5, sy, 0.5);
            var rsp: u8[>..] = [];
            bedrock_packets::encode_respawn(rsp, 0.5, sy as f32, 0.5, bedrock_packets::RESPAWN_READY, pmgr.players[pidx].entity_id as! u64);
            send_reliable(s, peer_idx, rsp);
            var attrs: u8[>..] = [];
            let rp = pmgr.players[pidx];
            bedrock_packets::encode_update_attributes(attrs, rp.entity_id as! u64, rp.health, rp.max_health, rp.hunger_state.food, rp.hunger_state.saturation, w.age as! u64);
            send_reliable(s, peer_idx, attrs);
        }
    }
}

fn handle_game_packet(
    s:          Server&,
    peer_idx:   i64,
    batch:      const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
) {
    var inner: u8[>..] = [];
    if !bedrock_packets::decompress_game_batch(batch, inner) { return; }
    var off: i64 = 0;
    var n_pkts = 0;
    while off < inner.len && n_pkts < 64 {
        let pk_id, boff, blen, next_off, ok = bedrock_packets::unwrap_game_batch_at(inner, off);
        if !ok { break; }
        handle_single_game_packet(s, peer_idx, pk_id, inner[boff..boff + blen], w, pmgr, perms, drop_store, mobs);
        if next_off <= off { break; }
        off = next_off;
        n_pkts++;
    }
}

fn handle_connected_payload(
    s:          Server&,
    peer_idx:   i64,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
) {
    if payload.len == 0 { return; }
    let pid = payload[0];
    if pid == bedrock_packets::RAK_CONN_REQUEST && payload.len >= 17 {
        let req_time, ok_t = binary::read_i64be(payload, 9);
        if ok_t {
            var acc: u8[>..] = [];
            bedrock_packets::encode_conn_request_accepted_host(acc, s.peers[peer_idx].host, s.peers[peer_idx].port as u16, req_time, time_ns() / 1000000);
            send_reliable(s, peer_idx, acc);
        }
    } else if pid == bedrock_packets::RAK_NEW_INCOMING_CONN {
        s.peers[peer_idx].connected = true;
        var clog: u8[>..] = [];
        format(clog, "RakNet session established with ", s.peers[peer_idx].host, ":", s.peers[peer_idx].port);
        logging::info("bedrock", clog);
    } else if pid == bedrock_packets::RAK_CONNECTED_PING && payload.len >= 9 {
        let ptime, ok_p = binary::read_i64be(payload, 1);
        if ok_p {
            var pong: u8[>..] = [];
            bedrock_packets::encode_connected_pong(pong, ptime, time_ns() / 1000000);
            send_reliable(s, peer_idx, pong);
        }
    } else if pid == bedrock_packets::RAK_DISCONNECT {
        s.peers[peer_idx].active = false;
        let pidx = s.peers[peer_idx].player_idx;
        if pidx >= 0 && pidx < pmgr.players.len {
            pmgr.players[pidx].online = false;
            var dlog: u8[>..] = [];
            format(dlog, "Player ", pmgr.players[pidx].username, " disconnected (Bedrock)");
            logging::info("bedrock", dlog);
            var rem: u8[>..] = [];
            bedrock_packets::encode_remove_actor(rem, pmgr.players[pidx].entity_id);
            broadcast_game_packet(s, rem);
        }
    } else if pid == bedrock_packets::RAK_GAME_BATCH {
        handle_game_packet(s, peer_idx, payload, w, pmgr, perms, drop_store, mobs);
    }
}

fn feed_split_fragment(
    s:           Server&,
    peer_idx:    i64,
    split_count: u32,
    split_id:    u16,
    split_index: u32,
    frag:        const u8[:],
    w:           world::World&,
    pmgr:        player::Manager&,
    perms:       permission::Engine&,
    drop_store:  drops::Store&,
    mobs:        mob::Store&,
) {
    if peer_idx < 0 || peer_idx >= 32 { return; }
    if split_count == 0 || split_count > (MAX_SPLIT_PARTS as u32) || split_index >= split_count { return; }
    if frag.len > SPLIT_PART_CAP { return; }

    if !g_reasm[peer_idx].active || g_reasm[peer_idx].split_id != split_id || g_reasm[peer_idx].count != split_count {
        g_reasm[peer_idx].active = true;
        g_reasm[peer_idx].split_id = split_id;
        g_reasm[peer_idx].count = split_count;
        g_reasm[peer_idx].received = 0;
        for wi in 4 { g_reasm[peer_idx].got_mask[wi] = 0; }
    }

    let word_idx = (split_index >> 6) as i64;
    let one_u64: u64 = 1;
    let bit:     u64 = one_u64 << (split_index & 63);
    var already_got = false;
    if (g_reasm[peer_idx].got_mask[word_idx] & bit) != 0 {
        already_got = true;
    } else {
        g_reasm[peer_idx].got_mask[word_idx] = g_reasm[peer_idx].got_mask[word_idx] | bit;
    }
    if !already_got {
        g_reasm[peer_idx].received++;
        g_reasm[peer_idx].part_lens[split_index] = frag.len as u16;
        let base = split_index * SPLIT_PART_CAP;
        for i in frag.len {
            g_reasm[peer_idx].part_bufs[base + i] = frag[i];
        }
    }

    if g_reasm[peer_idx].received == g_reasm[peer_idx].count {
        var full: u8[>..] = [];
        var pi:   u32     = 0;
        while pi < g_reasm[peer_idx].count {
            let base = pi * SPLIT_PART_CAP;
            let plen = g_reasm[peer_idx].part_lens[pi] as i64;
            for i in plen {
                full.push(g_reasm[peer_idx].part_bufs[base + i]);
            }
            pi++;
        }
        g_reasm[peer_idx].active = false;
        handle_connected_payload(s, peer_idx, full, w, pmgr, perms, drop_store, mobs);
    }
}

fn poll(
    s:          Server&,
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
) {
    if s.udp_fd < 0 { return; }
    var count = 0;
    while count < 128 {
        var peer: u8[>..] = [];
        var data: u8[>..] = [];
        let n = net::udp_recvfrom(s.udp_fd, peer, data);
        if n <= 0 { break; }
        count++;

        let host, rport = split_peer(peer);
        if rport <= 0 { continue; }
        let pkt_id = data[0];

        if (pkt_id == ID_UNCONNECTED_PING || pkt_id == ID_UNCONNECTED_PING_OPEN) && data.len >= 25 && has_magic(data, 9) {
            let ping_time, ok = binary::read_i64be(data, 1);
            if ok {
                var resp: u8[>..] = [];
                build_unconnected_pong(s, ping_time, player::online_count(pmgr), resp);
                let _ = net::udp_sendto(s.udp_fd, host, rport, resp);
            }
        } else if pkt_id == ID_OPEN_CONN_REQ_1 && data.len >= 18 && has_magic(data, 1) {
            let rak_ver = data[17];
            if rak_ver != 11 {
                var inc: u8[>..] = [];
                inc.push(bedrock_packets::RAK_INCOMPATIBLE_PROTO);
                inc.push(11);
                for b in RAKNET_MAGIC { inc.push(b); }
                binary::write_u64be(inc, s.server_guid);
                let _ = net::udp_sendto(s.udp_fd, host, rport, inc);
                continue;
            }
            var resp: u8[>..] = [];
            resp.push(ID_OPEN_CONN_REPLY_1);
            for b in RAKNET_MAGIC { resp.push(b); }
            binary::write_u64be(resp, s.server_guid);
            resp.push(0);
            let raw_mtu = data.len + 28;
            let mtu: u16 = if raw_mtu < 576 { 576 } else if raw_mtu > 1492 { 1492 } else { raw_mtu as u16 };
            binary::write_u16be(resp, mtu);
            let _ = net::udp_sendto(s.udp_fd, host, rport, resp);
        } else if pkt_id == bedrock_packets::RAK_ACK || pkt_id == bedrock_packets::RAK_NACK {
            let peer_idx = ensure_peer(s, host, rport);
            if peer_idx >= 0 {
                handle_ack_nack(s, peer_idx, data, pkt_id == bedrock_packets::RAK_NACK);
            }
        } else if pkt_id == ID_OPEN_CONN_REQ_2 && data.len >= 26 && has_magic(data, 1) {
            let pidx = ensure_peer(s, host, rport);
            let addr_len: i64 = if data[17] == 6 { 29 } else { 7 };
            let req_mtu, ok_m = binary::read_u16be(data, 17 + addr_len);
            let mtu: u16 = if ok_m && req_mtu >= 576 && req_mtu <= 1492 { req_mtu } else { 1400 };
            if pidx >= 0 {
                s.peers[pidx].mtu = mtu;
                s.peers[pidx].send_seq = 0;
                s.peers[pidx].msg_idx = 0;
                s.peers[pidx].order_idx = 0;
                s.peers[pidx].next_split = 0;
                s.peers[pidx].connected = false;
                s.peers[pidx].logged_in = false;
                s.peers[pidx].spawned = false;
                s.peers[pidx].player_idx = -1;
                g_reasm[pidx].active = false;
            }
            var resp: u8[>..] = [];
            resp.push(ID_OPEN_CONN_REPLY_2);
            for b in RAKNET_MAGIC { resp.push(b); }
            binary::write_u64be(resp, s.server_guid);
            bedrock_packets::write_raknet_ipv4_host(resp, host, rport as u16);
            binary::write_u16be(resp, mtu);
            resp.push(0);
            let _ = net::udp_sendto(s.udp_fd, host, rport, resp);
        } else if pkt_id >= 0x80 && pkt_id <= 0x8F && data.len >= 4 {
            let peer_idx = ensure_peer(s, host, rport);
            let seq, ok_seq = bedrock_packets::read_u24le(data, 1);
            if ok_seq {
                var ack: u8[>..] = [];
                bedrock_packets::encode_ack_single(ack, false, seq);
                let _ = net::udp_sendto(s.udp_fd, host, rport, ack);
            }
            if peer_idx >= 0 {
                var foff: i64 = 4;
                while foff < data.len {
                    let pf = bedrock_packets::parse_frameset_frame(data, foff);
                    if !pf.ok { break; }
                    if pf.payload_len > 0 {
                        let frag = data[pf.payload_start..pf.payload_start + pf.payload_len];
                        if pf.is_split {
                            feed_split_fragment(s, peer_idx, pf.split_count, pf.split_id, pf.split_index, frag, w, pmgr, perms, drop_store, mobs);
                        } else {
                            handle_connected_payload(s, peer_idx, frag, w, pmgr, perms, drop_store, mobs);
                        }
                    }
                    foff = pf.next_off;
                }
            }
        }
    }
}
