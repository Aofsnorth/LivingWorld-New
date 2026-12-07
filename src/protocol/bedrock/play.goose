// Bedrock Edition Protocol 2225 in-game play packet and batch dispatcher.
namespace bedrock_proto;

import std;
import binary;
import core.logging;
import gameplay.item;
import entity.drops;
import gameplay.container;
import gameplay.permission;
import world.world;
import entity.player;
import entity.mob;
import entity.boat;
import entity.vehicle.minecart;
import protocol.codec;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.handshake;
import protocol.bedrock.handshake_packs;
import protocol.bedrock.play_inventory;
import protocol.bedrock.play_inventory_requests;
import protocol.bedrock.play_break;
import protocol.bedrock.play_movement;
import protocol.bedrock.play_movement_world;
import protocol.bedrock.play_combat;
import protocol.bedrock.play_commands;
import protocol.bedrock.play_dimension;

// Bedrock Edition GameType wire IDs (Protocol 2225 / v1.26.66).
const BEDROCK_GM_SURVIVAL:  i32 = 0;
const BEDROCK_GM_CREATIVE:  i32 = 1;
const BEDROCK_GM_ADVENTURE: i32 = 2;
const BEDROCK_GM_DEFAULT:   i32 = 5;
const BEDROCK_GM_SPECTATOR: i32 = 6;

// Internal Player.gamemode IDs (canonical order across entity.player).
const INTERNAL_GM_SURVIVAL:  i32 = 0;
const INTERNAL_GM_CREATIVE:  i32 = 1;
const INTERNAL_GM_ADVENTURE: i32 = 2;
const INTERNAL_GM_SPECTATOR: i32 = 3;

// Reusable module-level scratch buffers for gamemode packets (distinct for Goose §5.1 alias safety).
var g_bplay_gm_body: u8[>..] = [];
var g_bplay_gm_pkt:  u8[>..] = [];

// Local once-only guard for PK_SET_LOCAL_PLAYER_INIT keyed by peer_idx + session token
// (avoids modifying BedrockPeer in types.goose).
struct LocalPlayerInitToken {
    initialized: bool = false,
    entity_id:   i32  = 0,
    player_idx:  i64  = -1,
    peer_port:   i32  = 0,
    server_port: i32  = 0,
}

var g_bplay_init_tokens: LocalPlayerInitToken[>..] = [];

fn reset_local_player_init_token(peer_idx: i64) {
    if peer_idx >= 0 && peer_idx < g_bplay_init_tokens.len {
        g_bplay_init_tokens[peer_idx].initialized = false;
    }
}

fn is_local_player_initialized(s: Server&, peer_idx: i64) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len { return false; }
    if peer_idx >= g_bplay_init_tokens.len { return false; }
    let tok = g_bplay_init_tokens[peer_idx];
    return tok.initialized
        && tok.entity_id == s.peers[peer_idx].entity_id
        && tok.player_idx == s.peers[peer_idx].player_idx
        && tok.peer_port == s.peers[peer_idx].port
        && tok.server_port == s.port;
}

fn claim_local_player_init_once(s: Server&, peer_idx: i64) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len { return false; }
    while g_bplay_init_tokens.len <= peer_idx {
        g_bplay_init_tokens.push(LocalPlayerInitToken {});
    }
    let eid = s.peers[peer_idx].entity_id;
    let pidx = s.peers[peer_idx].player_idx;
    let pport = s.peers[peer_idx].port;
    let sport = s.port;
    let tok = g_bplay_init_tokens[peer_idx];
    if tok.initialized && tok.entity_id == eid && tok.player_idx == pidx && tok.peer_port == pport && tok.server_port == sport {
        return false;
    }
    g_bplay_init_tokens[peer_idx] = LocalPlayerInitToken {
        initialized: true,
        entity_id:   eid,
        player_idx:  pidx,
        peer_port:   pport,
        server_port: sport,
    };
    return true;
}

fn is_peer_play_ready(s: Server&, peer_idx: i64) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len { return false; }
    if !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect { return false; }
    if s.peers[peer_idx].spawned { return s.peers[peer_idx].player_idx >= 0; }
    // Preserve compatibility with unit-test fixtures that construct post-bootstrap peers
    // with start_game_sent && initial_radius_sent without setting spawned explicitly.
    return s.peers[peer_idx].start_game_sent && s.peers[peer_idx].initial_radius_sent && s.peers[peer_idx].player_idx >= 0;
}

fn brpl_append_sanitized_log(out: u8[>..]&, src: const u8[:]) {
    for i in src.len {
        let ch = src[i];
        if ch < 0x20 || ch == 0x7F {
            out.push(' ');
        } else {
            out.push(ch);
        }
    }
}

// Protocol 2225 RespawnPacket (0x2D): Vec3(12B finite f32le) + State(u8) + RuntimeID(VarUInt64) + exact EOF.
fn brpl_decode_respawn_state(body: const u8[:]) -> u8, bool {
    if body.len < 14 { return 0, false; }
    let rx, ok_x = binary::read_f32le(body, 0);
    let ry, ok_y = binary::read_f32le(body, 4);
    let rz, ok_z = binary::read_f32le(body, 8);
    if !ok_x || !ok_y || !ok_z || !is_finite(rx) || !is_finite(ry) || !is_finite(rz) {
        return 0, false;
    }
    let _, n_rid, ok_rid = codec::read_i64(body, 13);
    if !ok_rid || n_rid <= 0 || 13 + n_rid != body.len {
        return 0, false;
    }
    return body[12], true;
}

// Enforce compression_enabled around bedrock_packets::decompress_game_batch (2-arg API in raknet.goose).
fn decompress_raknet_game_batch(batch: const u8[:], compression_enabled: bool, auth_disabled: bool, out_inner: u8[>..]&) -> bool {
    if batch.len < 2 || batch[0] != bedrock_packets::RAK_GAME_BATCH { return false; }
    let alg = batch[1];
    if compression_enabled {
        if alg != 0x00 && alg != 0xFF { return false; }
        return bedrock_packets::decompress_game_batch(batch, out_inner);
    }
    // Pre-NetworkSettings: reject Flate (0x00) batches to block pre-auth decompression bombs.
    if alg == 0x00 { return false; }
    // In authenticated mode, reject post-settings 0xFF header before NetworkSettings completes;
    // preserve 0xFF uncompressed framing for offline (auth_disabled=true) headless UDP tests.
    if alg == 0xFF && !auth_disabled { return false; }
    return bedrock_packets::decompress_game_batch(batch, out_inner);
}

fn bedrock_wire_gamemode(internal_gm: i32) -> i32 {
    if internal_gm == INTERNAL_GM_SPECTATOR { return BEDROCK_GM_SPECTATOR; }
    if internal_gm >= INTERNAL_GM_SURVIVAL && internal_gm <= INTERNAL_GM_ADVENTURE { return internal_gm; }
    return BEDROCK_GM_SURVIVAL;
}

// Maps a Bedrock GameType wire value (0, 1, 2, 5=default, 6=spectator) to internal Player.gamemode (0..3).
fn map_bedrock_player_gamemode(raw_gm: i32, default_gm: i32) -> i32, bool {
    if raw_gm == BEDROCK_GM_SURVIVAL { return INTERNAL_GM_SURVIVAL, true; }
    if raw_gm == BEDROCK_GM_CREATIVE { return INTERNAL_GM_CREATIVE, true; }
    if raw_gm == BEDROCK_GM_ADVENTURE { return INTERNAL_GM_ADVENTURE, true; }
    if raw_gm == BEDROCK_GM_SPECTATOR { return INTERNAL_GM_SPECTATOR, true; }
    if raw_gm == BEDROCK_GM_DEFAULT {
        if default_gm >= INTERNAL_GM_SURVIVAL && default_gm <= INTERNAL_GM_SPECTATOR {
            return default_gm, true;
        }
        return INTERNAL_GM_SURVIVAL, true;
    }
    return -1, false;
}

// Encodes SetDefaultGameTypePacket (0x69): single ZigZag32 GameType wrapped in a game batch.
fn encode_set_default_game_type_batch(out: u8[>..]&, gamemode: i32) {
    g_bplay_gm_body.clear();
    codec::write_zigzag32(g_bplay_gm_body, gamemode);
    bedrock_packets::wrap_game_batch(out, bedrock_packets::PK_SET_DEFAULT_GAME_TYPE, g_bplay_gm_body);
}

fn send_player_gamemode_sync(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, is_op: bool) {
    let gm = pmgr.players[pidx].gamemode;
    let eid = pmgr.players[pidx].entity_id;
    g_bplay_gm_pkt.clear();
    bedrock_packets::encode_set_player_game_type(g_bplay_gm_pkt, bedrock_wire_gamemode(gm));
    send_reliable(s, peer_idx, g_bplay_gm_pkt);
    g_bplay_gm_pkt.clear();
    bedrock_packets::encode_update_abilities(g_bplay_gm_pkt, eid, gm, is_op);
    send_reliable(s, peer_idx, g_bplay_gm_pkt);
    let adv_no_pvm = gm == INTERNAL_GM_SPECTATOR;
    let adv_no_mvp = gm == INTERNAL_GM_CREATIVE || gm == INTERNAL_GM_SPECTATOR;
    let adv_immutable = gm == INTERNAL_GM_SPECTATOR || (gm == INTERNAL_GM_ADVENTURE && !is_op);
    g_bplay_gm_pkt.clear();
    bedrock_packets::encode_update_adventure_settings(g_bplay_gm_pkt, adv_no_pvm, adv_no_mvp, adv_immutable, true, true);
    send_reliable(s, peer_idx, g_bplay_gm_pkt);
}

fn handle_bedrock_set_player_game_type(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    body:     const u8[:],
    pmgr:     player::Manager&,
    perms:    permission::Engine&,
) {
    if !permission::is_op(perms, pmgr.players[pidx].username) {
        send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
        return;
    }
    let raw_gm, n_gm, ok_gm = codec::read_zigzag32(body, 0);
    if !ok_gm || n_gm != body.len {
        send_player_gamemode_sync(s, peer_idx, pmgr, pidx, true);
        return;
    }
    let new_gm, ok_map = map_bedrock_player_gamemode(raw_gm, s.default_gamemode);
    if !ok_map {
        send_player_gamemode_sync(s, peer_idx, pmgr, pidx, true);
        return;
    }
    let old_gm = pmgr.players[pidx].gamemode;
    if old_gm != new_gm {
        pmgr.players[pidx].previous_gamemode = old_gm;
        pmgr.players[pidx].gamemode = new_gm;
        pmgr.players[pidx].meta_dirty = true;
    }
    if new_gm == INTERNAL_GM_SURVIVAL || new_gm == INTERNAL_GM_ADVENTURE {
        pmgr.players[pidx].flying = false;
    } else if new_gm == INTERNAL_GM_CREATIVE {
        pmgr.players[pidx].fall_distance = 0.0;
    } else if new_gm == INTERNAL_GM_SPECTATOR {
        pmgr.players[pidx].flying = true;
        pmgr.players[pidx].elytra_flying = false;
        pmgr.players[pidx].fall_distance = 0.0;
    }
    send_player_gamemode_sync(s, peer_idx, pmgr, pidx, true);
}

fn handle_bedrock_set_default_game_type(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    body:     const u8[:],
    pmgr:     player::Manager&,
    perms:    permission::Engine&,
) {
    if !permission::is_op(perms, pmgr.players[pidx].username) {
        g_bplay_gm_pkt.clear();
        encode_set_default_game_type_batch(g_bplay_gm_pkt, bedrock_wire_gamemode(s.default_gamemode));
        send_reliable(s, peer_idx, g_bplay_gm_pkt);
        send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
        return;
    }
    let raw_gm, n_gm, ok_gm = codec::read_zigzag32(body, 0);
    if !ok_gm || n_gm != body.len || raw_gm < BEDROCK_GM_SURVIVAL || raw_gm > BEDROCK_GM_ADVENTURE {
        g_bplay_gm_pkt.clear();
        encode_set_default_game_type_batch(g_bplay_gm_pkt, bedrock_wire_gamemode(s.default_gamemode));
        send_reliable(s, peer_idx, g_bplay_gm_pkt);
        return;
    }
    s.default_gamemode = raw_gm;
    g_bplay_gm_pkt.clear();
    encode_set_default_game_type_batch(g_bplay_gm_pkt, raw_gm);
    broadcast_game_packet(s, g_bplay_gm_pkt);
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
    containers: container::Store&,
) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    if !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect {
        reset_local_player_init_token(peer_idx);
        return;
    }
    if pk_id == bedrock_packets::PK_REQUEST_NETWORK_SETTINGS {
        handle_request_network_settings(s, peer_idx, body);
        return;
    } else if pk_id == bedrock_packets::PK_LOGIN {
        if !s.peers[peer_idx].logged_in {
            reset_local_player_init_token(peer_idx);
            handle_login(s, peer_idx, body, w, pmgr);
        }
        return;
    } else if pk_id == bedrock_packets::PK_CLIENT_TO_SERVER_HANDSHAKE || pk_id == bedrock_packets::PK_CLIENT_CACHE_STATUS {
        // Accepted cleanly
        return;
    } else if pk_id == bedrock_packets::PK_RESOURCE_PACK_CLIENT_RESP {
        handle_resource_pack_client_resp(s, peer_idx, body, w, pmgr);
        return;
    } else if pk_id == bedrock_packets::PK_RESOURCE_PACK_CHUNK_REQUEST {
        handle_resource_pack_chunk_request(s, peer_idx, body);
        return;
    } else if pk_id == bedrock_packets::PK_REQUEST_CHUNK_RADIUS {
        handle_request_chunk_radius(s, peer_idx, body, w, pmgr, perms, drop_store, mobs);
        return;
    } else if pk_id == bedrock_packets::PK_PACKET_VIOLATION_WARNING {
        let vtype, n1, ok1 = codec::read_zigzag32(body, 0);
        let sev, n2, ok2 = codec::read_zigzag32(body, n1);
        let bad_id, n3, ok3 = codec::read_zigzag32(body, n1 + n2);
        let vmsg, n4, ok4 = codec::read_string(body, n1 + n2 + n3, 256);
        var vlog: u8[>..] = [];
        if ok1 && ok2 && ok3 && ok4 && n1 + n2 + n3 + n4 == body.len {
            format(vlog, "Packet violation: type=", vtype, " severity=", sev, " packet_id=", bad_id, " msg=");
            brpl_append_sanitized_log(vlog, vmsg);
        } else {
            format(vlog, "Packet violation warning received (len=", body.len, ")");
        }
        if s.peers[peer_idx].logged_in {
            logging::warn("bedrock", vlog);
        } else {
            logging::debug("bedrock", vlog);
        }
        return;
    } else if pk_id >= bedrock_packets::PK_MATCHMAKING_STATE && pk_id <= bedrock_packets::PK_SB_REGISTER_AUDIO_CONTENT {
        // Optional Bedrock 26.66 (Protocol 2225) packets (353..360): ignore gracefully without disconnect.
        return;
    }
    if !is_peer_play_ready(s, peer_idx) {
        var ulog: u8[>..] = [];
        format(ulog, "Unhandled pre-spawn Bedrock packet id=", pk_id, " len=", body.len);
        logging::debug("bedrock", ulog);
        return;
    }
    if pk_id == bedrock_packets::PK_SUB_CHUNK_REQUEST {
        handle_sub_chunk_request(s, peer_idx, body, w);
    } else if pk_id == bedrock_packets::PK_SET_LOCAL_PLAYER_INIT {
        let init_rid, n_init, ok_init = codec::read_i64(body, 0);
        if !ok_init || n_init != body.len { return; }
        if s.peers[peer_idx].entity_id > 0 && init_rid != s.peers[peer_idx].entity_id { return; }
        if !claim_local_player_init_once(s, peer_idx) { return; }
        logging::info("bedrock", "Bedrock client finished spawn initialization");
        let pidx = s.peers[peer_idx].player_idx;
        if pidx >= 0 && pidx < pmgr.players.len {
            let p_init = pmgr.players[pidx];
            let send_r = bmv_clamp_view_dist(s.peers[peer_idx].view_dist);
            let pub_r = ((send_r + 4) * 16) as u32;
            var pub_pkt: u8[>..] = [];
            bedrock_packets::encode_network_chunk_publisher_update(
                pub_pkt,
                s.peers[peer_idx].last_cx * 16 + 8,
                floor(p_init.y) as i32,
                s.peers[peer_idx].last_cz * 16 + 8,
                if pub_r < 96 { 96 } else { pub_r },
            );
            send_reliable(s, peer_idx, pub_pkt);
            var sk_pkt: u8[>..] = [];
            for oi in pmgr.players.len {
                if oi == pidx || !pmgr.players[oi].online { continue; }
                if !player::has_skin_slot(pmgr, oi) { continue; }
                let oslot = pmgr.players[oi].skin_slot;
                if pmgr.skins[oslot].skin_rgba.len < 16384 || pmgr.skins[oslot].skin_width == 0 || pmgr.skins[oslot].skin_height == 0 {
                    continue;
                }
                let op = pmgr.players[oi];
                var op_uuid = op.uuid;
                for pi_o in s.peers.len {
                    if s.peers[pi_o].active && s.peers[pi_o].player_idx == oi && s.peers[pi_o].has_client_uuid {
                        op_uuid = s.peers[pi_o].client_uuid;
                        break;
                    }
                }
                sk_pkt.clear();
                bedrock_packets::encode_player_skin_full(
                    sk_pkt,
                    op_uuid,
                    op.entity_id,
                    pmgr.skins[oslot].skin_rgba,
                    pmgr.skins[oslot].skin_width,
                    pmgr.skins[oslot].skin_height,
                    pmgr.skins[oslot].skin_slim,
                    pmgr.skins[oslot].cape_rgba,
                    pmgr.skins[oslot].cape_width,
                    pmgr.skins[oslot].cape_height,
                    pmgr.skins[oslot].cape_id,
                );
                if sk_pkt.len > 0 {
                    send_reliable(s, peer_idx, sk_pkt);
                }
            }
        }
    } else if pk_id == bedrock_packets::PK_PLAYER_AUTH_INPUT {
        handle_player_auth_input(s, peer_idx, body, w, pmgr, perms, drop_store, mobs, containers);
    } else if pk_id == bedrock_packets::PK_TEXT {
        handle_bedrock_text_packet(s, peer_idx, body, pmgr);
    } else if pk_id == bedrock_packets::PK_COMMAND_REQUEST {
        handle_bedrock_command_request(s, peer_idx, body, w, pmgr, perms, mobs);
    } else if pk_id == bedrock_packets::PK_INVENTORY_TRANSACTION {
        handle_inventory_transaction(s, peer_idx, body, w, pmgr, drop_store, mobs, containers);
    } else if pk_id == bedrock_packets::PK_INTERACT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let act, ok_i = bedrock_packets::decode_interact_action(body);
        if ok_i && act == bedrock_packets::INTERACT_LEAVE_VEHICLE && pmgr.players[pidx].riding_entity_id > 0 {
            let vid = pmgr.players[pidx].riding_entity_id;
            let pdim = pmgr.players[pidx].dim;
            var vx = pmgr.players[pidx].x;
            var vy = pmgr.players[pidx].y;
            var vz = pmgr.players[pidx].z;
            let bidx = boat::find_by_entity_id_dim(pdim, vid);
            if bidx >= 0 {
                vx = boat::g_boats[bidx].x;
                vy = boat::g_boats[bidx].y;
                vz = boat::g_boats[bidx].z;
                let _ = boat::dismount(bidx, pmgr.players[pidx].entity_id, boat::ORIGIN_BEDROCK);
                send_bedrock_dismount_sync(s, peer_idx, pmgr, pidx, vid, vx, vy, vz, w);
            } else {
                let dismounted_boat = boat::dismount_player(pmgr.players[pidx].entity_id, boat::ORIGIN_BEDROCK);
                if dismounted_boat > 0 {
                    send_bedrock_dismount_sync(s, peer_idx, pmgr, pidx, dismounted_boat, vx, vy, vz, w);
                } else {
                    let mc_idx = minecart::find_by_id_dim(minecart::g_minecarts, pdim, vid);
                    if mc_idx >= 0 {
                        vx = minecart::g_minecarts.items[mc_idx].x;
                        vy = minecart::g_minecarts.items[mc_idx].y;
                        vz = minecart::g_minecarts.items[mc_idx].z;
                    }
                    let dismounted_mc = minecart::dismount_player(minecart::g_minecarts, pmgr.players[pidx]);
                    if dismounted_mc > 0 {
                        send_bedrock_dismount_sync(s, peer_idx, pmgr, pidx, dismounted_mc, vx, vy, vz, w);
                    } else {
                        let midx = mob::find_by_entity_id(mobs, vid);
                        if midx >= 0 {
                            vx = mobs.mobs[midx].x;
                            vy = mobs.mobs[midx].y;
                            vz = mobs.mobs[midx].z;
                            mobs.mobs[midx].rider_entity_id = -1;
                            mobs.mobs[midx].jump_charge = 0.0;
                        }
                        send_bedrock_dismount_sync(s, peer_idx, pmgr, pidx, vid, vx, vy, vz, w);
                    }
                }
            }
        } else if ok_i && act == bedrock_packets::INTERACT_OPEN_INVENTORY && !s.peers[peer_idx].inv_opened && pmgr.players[pidx].alive {
            s.peers[peer_idx].inv_opened = true;
            let p = pmgr.players[pidx];
            var cop: u8[>..] = [];
            bedrock_packets::encode_container_open(cop, WINDOW_ID_INVENTORY, CONTAINER_TYPE_INVENTORY, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32, -1);
            send_reliable(s, peer_idx, cop);
        }
    } else if pk_id == bedrock_packets::PK_CONTAINER_CLOSE {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let wid, ctype, ok_cc = bedrock_packets::decode_container_close(body);
        if ok_cc && body.len == 3 {
            s.peers[peer_idx].inv_opened = false;
            if wid == s.peers[peer_idx].open_window_id {
                s.peers[peer_idx].open_window_id = 0;
                s.peers[peer_idx].open_container_type = 0;
                s.peers[peer_idx].open_is_ender_chest = false;
                s.peers[peer_idx].open_partner_checked = false;
                s.peers[peer_idx].open_has_partner = false;
            }
            var returned_items = false;
            if !item::is_empty(s.peers[peer_idx].cursor_item) {
                let cur = s.peers[peer_idx].cursor_item;
                s.peers[peer_idx].cursor_item = item::empty_stack();
                let rem = player::give_item_remainder(pmgr.players[pidx], cur);
                if rem > 0 {
                    let p = pmgr.players[pidx];
                    let dstack = item::ItemStack { item_id: cur.item_id, count: rem, durability: cur.durability, potion_id: cur.potion_id };
                    let _ = drops::spawn_dim(drop_store, p.dim, p.x, p.y + 1.3, p.z, dstack);
                }
                returned_items = true;
            }
            for gi in 9 {
                if !item::is_empty(s.peers[peer_idx].craft_grid[gi]) {
                    let gst = s.peers[peer_idx].craft_grid[gi];
                    s.peers[peer_idx].craft_grid[gi] = item::empty_stack();
                    let rem = player::give_item_remainder(pmgr.players[pidx], gst);
                    if rem > 0 {
                        let p = pmgr.players[pidx];
                        let dstack = item::ItemStack { item_id: gst.item_id, count: rem, durability: gst.durability, potion_id: gst.potion_id };
                        let _ = drops::spawn_dim(drop_store, p.dim, p.x, p.y + 1.3, p.z, dstack);
                    }
                    returned_items = true;
                }
            }
            s.peers[peer_idx].created_output = item::empty_stack();
            var ccl: u8[>..] = [];
            bedrock_packets::encode_container_close(ccl, wid, ctype, false);
            send_reliable(s, peer_idx, ccl);
            if returned_items {
                sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
            }
        }
    } else if pk_id == bedrock_packets::PK_ITEM_STACK_REQUEST {
        handle_item_stack_request(s, peer_idx, body, w, pmgr, drop_store, containers);
    } else if pk_id == bedrock_packets::PK_MOB_EQUIPMENT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let hslot, wid, ok_me = bedrock_packets::decode_mob_equipment_slot(body);
        if ok_me && wid == WINDOW_ID_INVENTORY && hslot < 9 {
            let slot_changed = pmgr.players[pidx].selected_slot != hslot;
            if slot_changed {
                pmgr.players[pidx].attack_ticks = 0;
            }
            pmgr.players[pidx].selected_slot = hslot;
            if slot_changed {
                refresh_peer_crack_on_tool_change(s, peer_idx, pidx, w, pmgr);
            }
            let st = pmgr.players[pidx].inventory[hslot];
            var eq_pkt: u8[>..] = [];
            bedrock_packets::encode_mob_equipment(eq_pkt, pmgr.players[pidx].entity_id as! u64, st.item_id, st.count, hslot, hslot, WINDOW_ID_INVENTORY);
            let dim = s.peers[peer_idx].current_dim;
            broadcast_game_packet_except_dim(s, dim, peer_idx, eq_pkt);
        }
    } else if pk_id == bedrock_packets::PK_ANIMATE {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let act, ok_an = bedrock_packets::decode_animate_action(body);
        if ok_an && act == bedrock_packets::ANIMATE_SWING_ARM {
            pmgr.players[pidx].pending_swing = true;
            if pmgr.players[pidx].alive && pmgr.players[pidx].gamemode != 3 {
                if pmgr.players[pidx].attack_ticks > 1 {
                    pmgr.players[pidx].swing_saved_attack_ticks = pmgr.players[pidx].attack_ticks;
                    pmgr.players[pidx].swing_saved_tick = w.age;
                }
                pmgr.players[pidx].attack_ticks = 0;
            }
            var an_pkt: u8[>..] = [];
            bedrock_packets::encode_animate(an_pkt, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "attack");
            let dim = s.peers[peer_idx].current_dim;
            broadcast_game_packet_except_dim(s, dim, peer_idx, an_pkt);
        }
    } else if pk_id == bedrock_packets::PK_PLAYER_ACTION {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let pa, ok_pa = bedrock_packets::decode_player_action_full(body);
        if !ok_pa { return; }
        let act = pa.action;
        if act == bedrock_packets::PLAYER_ACTION_RESPAWN {
            handle_bedrock_respawn(s, peer_idx, pidx, w, pmgr, perms);
        } else if act == bedrock_packets::PLAYER_ACTION_CHANGE_DIMENSION_ACK {
            let _ = handle_bedrock_dimension_change_ack(s, peer_idx, pidx, w, pmgr, perms);
        } else if act == bedrock_packets::PLAYER_ACTION_START_SNEAK || act == bedrock_packets::PLAYER_ACTION_STOP_SNEAK
            || act == bedrock_packets::PLAYER_ACTION_START_SPRINT || act == bedrock_packets::PLAYER_ACTION_STOP_SPRINT
            || act == bedrock_packets::PLAYER_ACTION_START_SWIM || act == bedrock_packets::PLAYER_ACTION_STOP_SWIM {
            if !pmgr.players[pidx].alive || pmgr.players[pidx].gamemode == INTERNAL_GM_SPECTATOR {
                return;
            }
            if act == bedrock_packets::PLAYER_ACTION_START_SNEAK { pmgr.players[pidx].sneaking = true; }
            else if act == bedrock_packets::PLAYER_ACTION_STOP_SNEAK { pmgr.players[pidx].sneaking = false; }
            else if act == bedrock_packets::PLAYER_ACTION_START_SPRINT { pmgr.players[pidx].sprinting = true; }
            else if act == bedrock_packets::PLAYER_ACTION_STOP_SPRINT { pmgr.players[pidx].sprinting = false; }
            else if act == bedrock_packets::PLAYER_ACTION_START_SWIM {
                let p_sw = pmgr.players[pidx];
                if !player::is_player_in_water_dim(w, p_sw.dim, p_sw.x, p_sw.y, p_sw.z) {
                    return;
                }
                pmgr.players[pidx].swimming = true;
            } else if act == bedrock_packets::PLAYER_ACTION_STOP_SWIM {
                pmgr.players[pidx].swimming = false;
            }
            pmgr.players[pidx].meta_dirty = true;
            let p = pmgr.players[pidx];
            var ad: u8[>..] = [];
            bedrock_packets::encode_set_actor_data_player(ad, p.entity_id as! u64, p.air_supply, p.breathing, p.sneaking, p.sprinting, p.swimming, p.on_fire, w.age as! u64);
            let dim = s.peers[peer_idx].current_dim;
            broadcast_game_packet_except_dim(s, dim, peer_idx, ad);
        } else {
            handle_bedrock_break_action(s, peer_idx, pidx, act, pa.bx, pa.by, pa.bz, pa.face, w, pmgr, perms, drop_store, containers);
        }
    } else if pk_id == bedrock_packets::PK_REQUEST_ABILITY {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        if !permission::is_op(perms, pmgr.players[pidx].username) {
            send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
        }
    } else if pk_id == bedrock_packets::PK_SET_PLAYER_GAME_TYPE {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        handle_bedrock_set_player_game_type(s, peer_idx, pidx, body, pmgr, perms);
    } else if pk_id == bedrock_packets::PK_SET_DEFAULT_GAME_TYPE {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        handle_bedrock_set_default_game_type(s, peer_idx, pidx, body, pmgr, perms);
    } else if pk_id == bedrock_packets::PK_REQUEST_PERMISSIONS {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        if !permission::is_op(perms, pmgr.players[pidx].username) {
            send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
            return;
        }
        let req, ok_rp = bedrock_packets::decode_request_permissions(body);
        if !ok_rp || req.perm_level < bedrock_packets::PERM_LEVEL_VISITOR || req.perm_level > bedrock_packets::PERM_LEVEL_CUSTOM {
            return;
        }
        var target_pidx: i64 = -1;
        for ti in pmgr.players.len {
            if pmgr.players[ti].online && pmgr.players[ti].entity_id == req.target_player_raw_id {
                target_pidx = ti;
                break;
            }
        }
        if target_pidx < 0 { return; }
        let grant_op = req.perm_level == bedrock_packets::PERM_LEVEL_OPERATOR
            || (req.perm_level == bedrock_packets::PERM_LEVEL_CUSTOM && (req.custom_flags & 0x0080) != 0);
        permission::set_op(perms, pmgr.players[target_pidx].username, grant_op);
        for tpi in s.peers.len {
            if s.peers[tpi].active && s.peers[tpi].spawned && s.peers[tpi].player_idx == target_pidx {
                send_authoritative_gamemode(s, tpi, pmgr, target_pidx, perms);
                break;
            }
        }
    } else if pk_id == bedrock_packets::PK_PLAYER_SKIN {
        handle_bedrock_player_skin(s, peer_idx, body, pmgr);
    } else if pk_id == bedrock_packets::PK_BLOCK_PICK_REQUEST {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        handle_bedrock_block_pick_request(s, peer_idx, pidx, body, w, pmgr);
    } else if pk_id == bedrock_packets::PK_RESPAWN {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let rstate, ok_rs = brpl_decode_respawn_state(body);
        if !ok_rs { return; }
        if rstate == bedrock_packets::RESPAWN_SEARCHING {
            if pmgr.players[pidx].alive { return; }
            let p_r = pmgr.players[pidx];
            var rx: f64 = 0.0;
            var ry: f64 = 64.0;
            var rz: f64 = 0.0;
            if p_r.has_respawn_point {
                rx = p_r.respawn_x;
                ry = p_r.respawn_y;
                rz = p_r.respawn_z;
            } else {
                let sx, sy, sz = world::find_safe_spawn(w);
                rx = sx + 0.5;
                ry = sy;
                rz = sz + 0.5;
            }
            let target_dim = player::respawn_target_dim(pmgr.players[pidx]);
            if target_dim == s.peers[peer_idx].current_dim {
                let ncx = world::floor_div16(floor(rx) as i32);
                let ncz = world::floor_div16(floor(rz) as i32);
                enqueue_peer_chunk(s, peer_idx, ncx, ncz);
                pump_peer_chunks(s, peer_idx, w, 4);
            }
            var rsp: u8[>..] = [];
            bedrock_packets::encode_respawn(rsp, rx as f32, (ry + 1.62) as f32, rz as f32, bedrock_packets::RESPAWN_READY, pmgr.players[pidx].entity_id as! u64);
            send_reliable(s, peer_idx, rsp);
        } else if rstate == bedrock_packets::RESPAWN_CLIENT_READY {
            handle_bedrock_respawn(s, peer_idx, pidx, w, pmgr, perms);
        }
    } else if pk_id == bedrock_packets::PK_SERVERBOUND_LOADING_SCREEN {
        let _ = handle_bedrock_serverbound_loading_screen(s, peer_idx, body);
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
    containers: container::Store&,
) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    if !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect {
        reset_local_player_init_token(peer_idx);
        return;
    }
    var inner: u8[>..] = [];
    let ok_batch = if s.peers[peer_idx].is_nethernet {
        bedrock_packets::decompress_nethernet_batch(batch, s.peers[peer_idx].compression_enabled, inner)
    } else {
        decompress_raknet_game_batch(batch, s.peers[peer_idx].compression_enabled, s.auth_disabled, inner)
    };
    if !ok_batch {
        var elog: u8[>..] = [];
        format(
            elog,
            "Failed to decompress batch (nn=", if s.peers[peer_idx].is_nethernet { "true" } else { "false" },
            ", len=", batch.len,
            ", b0=", if batch.len > 0 { batch[0] as i32 } else { -1 },
            ", b1=", if batch.len > 1 { batch[1] as i32 } else { -1 },
            ")",
        );
        logging::warn("bedrock", elog);
        return;
    }
    var off: i64 = 0;
    var n_pkts = 0;
    while off < inner.len && n_pkts < 64 {
        if !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect { break; }
        let pk_id, boff, blen, next_off, ok = bedrock_packets::unwrap_game_batch_at(inner, off);
        if !ok || boff < 0 || blen < 0 || boff > inner.len || blen > inner.len - boff { break; }
        let was_compressed = s.peers[peer_idx].compression_enabled;
        handle_single_game_packet(s, peer_idx, pk_id, inner[boff..boff + blen], w, pmgr, perms, drop_store, mobs, containers);
        if !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect { break; }
        if !was_compressed && s.peers[peer_idx].compression_enabled { break; }
        if next_off <= off { break; }
        off = next_off;
        n_pkts++;
    }
}
