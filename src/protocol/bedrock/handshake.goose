// Bedrock Edition Protocol 2225 handshake, login, sub-chunk, and chunk radius handlers.
//
// Invariants:
// - `handle_request_network_settings` and `handle_login` strictly require Bedrock 26.66
//   (`BEDROCK_PROTOCOL_VERSION == 2225`), disconnecting mismatched clients immediately.
// - Pre-compression responses use `encode_disconnect_raw`; `compression_enabled` flips to `true`
//   only after `NetworkSettings` (Flate, threshold 256) is transmitted.
namespace bedrock_proto;

import std;
import binary;
import json;
import core.version;
import core.config;
import core.access;
import core.logging;
import core.auth;
import gameplay.blocks;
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
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.session_spawn;

const SUBCHUNK_RESULT_SUCCESS:         u8  = 1;
const SUBCHUNK_RESULT_MISSING_CHUNK:   u8  = 2;
const SUBCHUNK_RESULT_WRONG_DIMENSION: u8  = 3;
const SUBCHUNK_RESULT_OUT_OF_BOUNDS:   u8  = 5;
const SUBCHUNK_RESULT_ALL_AIR:         u8  = 6;
const MIN_CHUNK_RADIUS:                i32 = 2;
const DEFAULT_CHUNK_RADIUS:            i32 = 4;
const PLAY_STATUS_LOGIN_FAILED_CLIENT: i32 = 1;
const PLAY_STATUS_LOGIN_FAILED_SERVER: i32 = 2;
// Official Mojang / Xbox Live Bedrock Edition root P-384 X.509 SPKI public key (Base64).
const MOJANG_ROOT_SPKI_B64 = "MHYwEAYHKoZIzj0CAQYFK4EEACIDYgAE8ELkixyLcwlZryUQcu1TvPOmI2B7vX83ndnWRUaXm74wFfa5f/lwQNTfrLVHa2PmenpGI6JhIMUJaWZrjmMj90NoKNFSNBuKdm8rYiXsfaz3K36x/1U26HpG0ZxK/V1V";

// Module-level non-aliasing reusable scratch buffers for Bedrock handshake, login, and sub-chunk hot paths.
var g_bhs_pkt:       u8[>..] = [];
var g_bhs_log:       u8[>..] = [];
var g_bhs_chain_buf: u8[>..] = [];
var g_bhs_json_dec:  u8[>..] = [];
var g_bhs_leaf_pub:  u8[>..] = [];
var g_bhs_cert_buf:  u8[>..] = [];
var g_bhs_cert_dec:  u8[>..] = [];
var g_bhs_cap_skin:  u8[>..] = [];
var g_bhs_cap_cape:  u8[>..] = [];
var g_bhs_skin_rgba: u8[>..] = [];
var g_bhs_cape_rgba: u8[>..] = [];
var g_bhs_norm64:    u8[>..] = [];
var g_bhs_pdata_dir: u8[>..] = [];
var g_bhs_sc_dxs:    i8[>..] = [];
var g_bhs_sc_dys:    i8[>..] = [];
var g_bhs_sc_dzs:    i8[>..] = [];
var g_bhs_sc_raw:    u8[>..] = [];
var g_bhs_sc_body:   u8[>..] = [];
var g_bhs_sc_pkt:    u8[>..] = [];

fn is_valid_bedrock_username(name: const u8[:]) -> bool {
    if name.len == 0 || name.len > 32 { return false; }
    if name[0] == ' ' || name[name.len - 1] == ' ' { return false; }
    var prev_space = false;
    for i in name.len {
        let ch = name[i];
        if ch < 0x20 || ch > 0x7E { return false; }
        if ch == ' ' {
            if prev_space { return false; }
            prev_space = true;
        } else {
            prev_space = false;
        }
    }
    return true;
}

fn disconnect_bedrock_login(s: Server&, peer_idx: i64, reason: const u8[:]) {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect { return; }
    g_bhs_pkt.clear();
    if s.peers[peer_idx].compression_enabled {
        bedrock_packets::encode_disconnect(g_bhs_pkt, reason);
    } else {
        bedrock_packets::encode_disconnect_raw(g_bhs_pkt, reason);
    }
    send_reliable(s, peer_idx, g_bhs_pkt);
    s.peers[peer_idx].logged_in = false;
    s.peers[peer_idx].spawned = false;
    s.peers[peer_idx].rp_stack_sent = false;
    s.peers[peer_idx].start_game_sent = false;
    s.peers[peer_idx].initial_radius_sent = false;
    s.peers[peer_idx].pack_downloads.clear();
    if s.peers[peer_idx].is_nethernet || (s.udp_fd >= 0 && s.peers[peer_idx].port > 0) {
        // Retain slot in pending_disconnect so RakNet/NetherNet can flush/retransmit
        // the reliable Disconnect packet and run full slot teardown in poll().
        s.peers[peer_idx].pending_disconnect = true;
    } else {
        // Offline/socketless unit-test fixtures (udp_fd < 0): send_reliable is a no-op,
        // so deactivate immediately to preserve deterministic test assertions.
        s.peers[peer_idx].pending_disconnect = false;
        s.peers[peer_idx].active = false;
    }
}

// Fail-closed ES384 cryptographic verification of a Bedrock Login ConnectionRequest:
//   LE32(chain_json_len) + chain_json + LE32(raw_token_len) + raw_token (ClientData JWT).
// Verifies the certificate chain against `trusted_root_spki_b64` and verifies the ClientData JWT
// against the verified leaf `identityPublicKey`.
fn verify_bedrock_login_auth_es384_with_root(conn_req: const u8[:], trusted_root_spki_b64: const u8[:]) -> bool {
    if trusted_root_spki_b64.len == 0 { return false; }
    let chain_len_i, ok1 = binary::read_i32le(conn_req, 0);
    if !ok1 || chain_len_i <= 0 { return false; }
    let chain_len = chain_len_i as i64;
    if chain_len > auth::MAX_LOGIN_CHAIN_BYTES || 4 + chain_len > conn_req.len { return false; }

    g_bhs_chain_buf.clear();
    g_bhs_json_dec.clear();
    g_bhs_leaf_pub.clear();
    g_bhs_cert_buf.clear();
    g_bhs_cert_dec.clear();
    g_bhs_chain_buf.append(conn_req[4..4 + chain_len]);
    var doc: json::Node[>..] = [];
    let root, _ = json::parse(g_bhs_chain_buf, doc, g_bhs_json_dec);
    guard root else { return false; }

    let atype_node = json::member(root, "AuthenticationType");
    if atype_node {
        let atype, ok_at = json::as_i64(json::member(root, "AuthenticationType"));
        if !ok_at || (atype != 0 && atype != 2) { return false; } // Reject Guest (1) or unknown AuthenticationType
    }
    // Fail closed if an unverified OIDC Token is present (no RS256 signature verification yet),
    // preventing Token claims from overriding the ES384-verified Certificate chain identity.
    let tok_s, ok_tok = json::as_string(json::member(root, "Token"));
    if ok_tok && tok_s.len > 0 { return false; }

    var chain_ok = false;
    let cert_str, ok_cert_str = json::as_string(json::member(root, "Certificate"));
    if ok_cert_str && cert_str.len > 0 {
        g_bhs_cert_buf.append(cert_str);
        var cdoc: json::Node[>..] = [];
        let croot, _ = json::parse(g_bhs_cert_buf, cdoc, g_bhs_cert_dec);
        if croot {
            let chain_arr = json::member(croot, "chain");
            chain_ok = auth::verify_bedrock_certificate_chain_es384(chain_arr, trusted_root_spki_b64, g_bhs_leaf_pub);
        }
    } else {
        let cert_obj = json::member(root, "Certificate");
        let chain_arr = if cert_obj { json::member(cert_obj, "chain") } else { json::member(root, "chain") };
        chain_ok = auth::verify_bedrock_certificate_chain_es384(chain_arr, trusted_root_spki_b64, g_bhs_leaf_pub);
    }
    if !chain_ok || g_bhs_leaf_pub.len == 0 { return false; }

    let raw_off = 4 + chain_len;
    if raw_off + 4 > conn_req.len { return false; }
    let raw_len_i, ok2 = binary::read_i32le(conn_req, raw_off);
    if !ok2 || raw_len_i <= 0 { return false; }
    let raw_len = raw_len_i as i64;
    if raw_len > auth::MAX_LOGIN_RAW_TOKEN_BYTES || raw_off + 4 + raw_len != conn_req.len { return false; }
    return auth::verify_bedrock_client_data_es384(conn_req[raw_off + 4..raw_off + 4 + raw_len], g_bhs_leaf_pub);
}

fn handle_request_network_settings(s: Server&, peer_idx: i64, body: const u8[:]) {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect || s.peers[peer_idx].logged_in || s.peers[peer_idx].compression_enabled { return; }
    let cli_proto, ok_p = binary::read_i32be(body, 0);
    if !ok_p || body.len != 4 || cli_proto != bedrock_packets::BEDROCK_PROTOCOL_VERSION {
        g_bhs_log.clear();
        format(g_bhs_log, "Rejecting Bedrock client from ", s.peers[peer_idx].host, ":", s.peers[peer_idx].port, " (proto=", cli_proto, ", expected=", bedrock_packets::BEDROCK_PROTOCOL_VERSION, ")");
        logging::warn("bedrock", g_bhs_log);
        disconnect_bedrock_login(s, peer_idx, "Unsupported Bedrock protocol version (requires 26.66 / protocol 2225)");
        return;
    }
    g_bhs_log.clear();
    format(g_bhs_log, "RequestNetworkSettings (proto=", cli_proto, ") -> sending NetworkSettings (Flate, threshold=256)");
    logging::info("bedrock", g_bhs_log);
    g_bhs_pkt.clear();
    bedrock_packets::encode_network_settings(g_bhs_pkt, 256, 0x0000); // Flate (0x00), threshold=256
    send_reliable(s, peer_idx, g_bhs_pkt);
    s.peers[peer_idx].compression_enabled = true;
}

fn handle_login(s: Server&, peer_idx: i64, body: const u8[:], w: world::World&, pmgr: player::Manager&) {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect || s.peers[peer_idx].logged_in { return; }
    if command::is_ip_banned(s.peers[peer_idx].host) {
        disconnect_bedrock_login(s, peer_idx, "Your IP address is banned from this server");
        return;
    }
    let cli_proto, ok_p = binary::read_i32be(body, 0);
    if !ok_p || cli_proto != bedrock_packets::BEDROCK_PROTOCOL_VERSION {
        if ok_p && s.peers[peer_idx].compression_enabled {
            let ps_code = if cli_proto < bedrock_packets::BEDROCK_PROTOCOL_VERSION {
                PLAY_STATUS_LOGIN_FAILED_CLIENT
            } else {
                PLAY_STATUS_LOGIN_FAILED_SERVER
            };
            g_bhs_pkt.clear();
            bedrock_packets::encode_play_status(g_bhs_pkt, ps_code);
            send_reliable(s, peer_idx, g_bhs_pkt);
        }
        disconnect_bedrock_login(s, peer_idx, "Unsupported Bedrock protocol version (requires 26.66 / protocol 2225)");
        return;
    }
    // Enforce RequestNetworkSettings -> NetworkSettings negotiation in authenticated mode;
    // offline headless UDP tests (auth_disabled=true) may send Login directly.
    if !s.auth_disabled && !s.peers[peer_idx].compression_enabled {
        disconnect_bedrock_login(s, peer_idx, "Network settings negotiation required before login");
        return;
    }
    var uname: u8[..32] = "BedrockPlayer";
    var parsed_real = false;
    g_bhs_cap_skin.clear();
    g_bhs_cap_cape.clear();
    g_bhs_skin_rgba.clear();
    g_bhs_cape_rgba.clear();
    g_bhs_norm64.clear();
    var captured_sw:      u32      = 0;
    var captured_sh:      u32      = 0;
    var captured_slim:    bool     = false;
    var captured_cw:      u32      = 0;
    var captured_ch:      u32      = 0;
    var captured_cape_id: u8[..64] = "";
    var captured_xuid:    u8[..32] = "";
    var captured_playfab: u8[..32] = "";
    var captured_uuid:    u8[16]   = [0; 16];
    var has_cap_uuid:     bool     = false;
    if body.len > 8 {
        let req_len, n1, ok1 = codec::read_i32(body, 4);
        if ok1 && req_len > 8 && 4 + n1 + req_len <= body.len && (s.auth_disabled || 4 + n1 + req_len == body.len) {
            let conn_req = body[4 + n1..4 + n1 + req_len];
            if !s.auth_disabled && !verify_bedrock_login_auth_es384_with_root(conn_req, MOJANG_ROOT_SPKI_B64) {
                logging::warn("bedrock", "Rejecting Bedrock login: ES384 certificate chain or ClientData verification failed");
                disconnect_bedrock_login(s, peer_idx, "Bedrock authentication failed: invalid or untrusted ES384 login token");
                return;
            }
            var bid = auth::BedrockIdentityData {};
            var bcd = auth::BedrockClientData {};
            if auth::parse_bedrock_login_payload_with_cape(conn_req, bid, bcd, g_bhs_skin_rgba, g_bhs_cape_rgba) && bid.display_name.len > 0 {
                if !s.auth_disabled && bid.is_oidc {
                    logging::warn("bedrock", "Rejecting Bedrock login: unverified OIDC identity token");
                    disconnect_bedrock_login(s, peer_idx, "Bedrock authentication failed: OIDC token verification unsupported");
                    return;
                }
                if !is_valid_bedrock_username(bid.display_name) {
                    disconnect_bedrock_login(s, peer_idx, "Invalid Bedrock username");
                    return;
                }
                uname.clear();
                for i in bid.display_name.len {
                    uname.push(bid.display_name[i]);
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
                if bid.identity_uuid.len == 32 || bid.identity_uuid.len == 36 {
                    let hyphenated = bid.identity_uuid.len == 36;
                    var ub: i64 = 0;
                    var hi: i32 = -1;
                    var uuid_ok = true;
                    for ci in bid.identity_uuid.len {
                        let ch = bid.identity_uuid[ci];
                        if hyphenated && (ci == 8 || ci == 13 || ci == 18 || ci == 23) {
                            if ch != '-' {
                                uuid_ok = false;
                                break;
                            }
                            continue;
                        }
                        var nib: i32 = -1;
                        if ch >= '0' && ch <= '9' { nib = ch - '0'; }
                        else if ch >= 'a' && ch <= 'f' { nib = 10 + (ch - 'a'); }
                        else if ch >= 'A' && ch <= 'F' { nib = 10 + (ch - 'A'); }
                        if nib < 0 {
                            uuid_ok = false;
                            break;
                        }
                        if hi < 0 {
                            hi = nib;
                        } else if ub < 16 {
                            captured_uuid[ub] = ((hi << 4) | nib) as u8;
                            ub++;
                            hi = -1;
                        } else {
                            uuid_ok = false;
                            break;
                        }
                    }
                    if uuid_ok && ub == 16 && hi < 0 { has_cap_uuid = true; }
                }
                if bcd.skin_width > 0 && bcd.skin_width <= 256 && bcd.skin_height > 0 && bcd.skin_height <= 256
                    && g_bhs_skin_rgba.len == (bcd.skin_width as i64) * bcd.skin_height * 4 {
                    g_bhs_cap_skin.append(g_bhs_skin_rgba);
                    captured_sw = bcd.skin_width as u32;
                    captured_sh = bcd.skin_height as u32;
                }
                if bcd.cape_width > 0 && bcd.cape_width <= 64 && bcd.cape_height > 0 && bcd.cape_height <= 32
                    && g_bhs_cape_rgba.len == (bcd.cape_width as i64) * bcd.cape_height * 4 && g_bhs_cape_rgba.len <= 8192 {
                    g_bhs_cap_cape.append(g_bhs_cape_rgba);
                    captured_cw = bcd.cape_width as u32;
                    captured_ch = bcd.cape_height as u32;
                }
                parsed_real = true;
            }
        }
    }
    if !s.auth_disabled {
        if !parsed_real {
            logging::warn("bedrock", "Rejecting Bedrock login: missing or malformed authenticated Login payload");
            disconnect_bedrock_login(s, peer_idx, "Bedrock authentication required: invalid login payload");
            return;
        }
    } else if !parsed_real && body.len > 6 {
        let s_in, _, s_ok = codec::read_string(body, 4, 32);
        if s_ok && is_valid_bedrock_username(s_in) {
            uname.clear();
            for i in s_in.len {
                uname.push(s_in[i]);
            }
        }
    }
    if command::is_banned(uname) {
        disconnect_bedrock_login(s, peer_idx, "You are banned from this server");
        return;
    }
    if !access::allowed(access::g_whitelist, uname) {
        disconnect_bedrock_login(s, peer_idx, "You are not whitelisted on this server");
        return;
    }
    for i in pmgr.players.len {
        if pmgr.players[i].online && config::eq_ignore_case(pmgr.players[i].username, uname) {
            disconnect_bedrock_login(s, peer_idx, "That username is already connected to this server");
            return;
        }
    }
    if s.max_p > 0 && !access::is_op(access::g_ops, uname) {
        var active_others: i32 = 0;
        for pi in s.peers.len {
            if pi != peer_idx && s.peers[pi].active && !s.peers[pi].pending_disconnect && s.peers[pi].logged_in {
                active_others++;
            }
        }
        if active_others >= s.max_p {
            disconnect_bedrock_login(s, peer_idx, "Server is full");
            return;
        }
    }
    let sx, sy, sz = world::find_safe_spawn(w);
    let pidx = player::spawn_player(pmgr, uname, version::Edition.Bedrock, sx + 0.5, sy, sz + 0.5, s.default_gamemode);
    if !s.auth_disabled && has_cap_uuid {
        for i in 16 { pmgr.players[pidx].uuid[i] = captured_uuid[i]; }
    }
    if w.persistence_on {
        g_bhs_pdata_dir.clear();
        format(g_bhs_pdata_dir, w.save_dir, "/playerdata");
        if player_persistence::load_player_by_uuid(g_bhs_pdata_dir, pmgr.players[pidx]) {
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
    if g_bhs_cap_skin.len > 0 && g_bhs_cap_skin.len <= 16384 {
        let sslot = player::set_skin_rgba(pmgr, pidx, g_bhs_cap_skin, captured_sw, captured_sh, captured_slim);
        if sslot >= 0 {
            pmgr.skins[sslot].skin_java_pending = true;
        }
    } else if g_bhs_cap_skin.len > 16384 && captured_sw > 0 && captured_sh > 0 {
        // Normalize HD Bedrock skins (128x128 / 256x256) to 64x64 RGBA via SkinBridge box filter
        if skinbridge::compress_bedrock_skin_rgba(g_bhs_cap_skin, captured_sw as i32, captured_sh as i32, g_bhs_norm64) && g_bhs_norm64.len == 16384 {
            let sslot = player::set_skin_rgba(pmgr, pidx, g_bhs_norm64, 64, 64, captured_slim);
            if sslot >= 0 {
                pmgr.skins[sslot].skin_java_pending = true;
            }
        }
    }
    if g_bhs_cap_cape.len > 0 && g_bhs_cap_cape.len <= 8192 {
        let _ = player::set_cape_rgba(pmgr, pidx, g_bhs_cap_cape, captured_cw, captured_ch, captured_cape_id);
    } else if captured_cape_id.len > 0 {
        let sslot = player::ensure_skin_slot(pmgr, pidx);
        if sslot >= 0 {
            pmgr.skins[sslot].cape_id.clear();
            for i in captured_cape_id.len { pmgr.skins[sslot].cape_id.push(captured_cape_id[i]); }
        }
    }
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
    var log_sw: u32 = 0;
    var log_sh: u32 = 0;
    if player::has_skin_slot(pmgr, pidx) {
        let sslot = pmgr.players[pidx].skin_slot;
        log_sw = pmgr.skins[sslot].skin_width;
        log_sh = pmgr.skins[sslot].skin_height;
    }
    g_bhs_log.clear();
    format(g_bhs_log, "Player ", uname, " joined (Bedrock from ", s.peers[peer_idx].host, ":", s.peers[peer_idx].port, ", skin=", log_sw, "x", log_sh, ")");
    logging::info("bedrock", g_bhs_log);
    let _ = plugin::emit_actor(plugin::EventKind.PlayerJoin, uname);

    g_bhs_pkt.clear();
    bedrock_packets::encode_play_status(g_bhs_pkt, bedrock_packets::PLAY_STATUS_LOGIN_SUCCESS);
    send_reliable(s, peer_idx, g_bhs_pkt);

    g_bhs_pkt.clear();
    bedrock_packets::encode_resource_packs_info(g_bhs_pkt);
    send_reliable(s, peer_idx, g_bhs_pkt);
}

const SUBCHUNK_BATCH_MAX: i64 = 32;

fn subchunk_wire_dim_to_world_dim(wire_dim: i32) -> i32, bool {
    if wire_dim == bedrock_packets::BEDROCK_DIM_OVERWORLD { return world::DIM_OVERWORLD, true; }
    if wire_dim == bedrock_packets::BEDROCK_DIM_NETHER { return world::DIM_NETHER, true; }
    if wire_dim == bedrock_packets::BEDROCK_DIM_END { return world::DIM_END, true; }
    return world::DIM_OVERWORLD, false;
}

// Returns valid [min_sec, max_sec) indices in LivingWorld's MIN_Y=-64 (24-section) chunk layout.
fn subchunk_section_bounds(world_dim: i32) -> i64, i64 {
    let y0_sec = -(chunk::MIN_Y / 16) as i64;
    if world_dim == world::DIM_NETHER { return y0_sec, y0_sec + 8; }  // 0..127
    if world_dim == world::DIM_END { return y0_sec, y0_sec + 16; }    // 0..255
    return 0, chunk::SECTIONS;                                 // -64..319
}

fn handle_sub_chunk_request(s: Server&, peer_idx: i64, body: const u8[:], w: world::World&) {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect || !s.peers[peer_idx].spawned { return; }
    g_bhs_sc_dxs.clear();
    g_bhs_sc_dys.clear();
    g_bhs_sc_dzs.clear();
    let dim, cx, cy, cz, ok_sc = bedrock_packets::decode_subchunk_request_header(body, g_bhs_sc_dxs, g_bhs_sc_dys, g_bhs_sc_dzs);
    if !ok_sc || g_bhs_sc_dxs.len == 0 { return; }
    let world_dim, ok_dim = subchunk_wire_dim_to_world_dim(dim);
    let dim_ok = ok_dim && world_dim == s.peers[peer_idx].current_dim;
    let min_sec, max_sec = subchunk_section_bounds(world_dim);
    let pcx = s.peers[peer_idx].last_cx as i64;
    let pcz = s.peers[peer_idx].last_cz as i64;
    let peer_r = if s.peers[peer_idx].view_dist > 10 { 10 } else { s.peers[peer_idx].view_dist };
    let max_r = (peer_r + 3) as i64;
    var hm:      i16[256] = [0; 256];
    var hm_cidx: i64      = -1;
    var start:   i64      = 0;
    let sc_t0: i64 = clock_ns();
    var sc_sync_gen: i32 = 0;
    while start < g_bhs_sc_dxs.len {
        let end = if start + SUBCHUNK_BATCH_MAX < g_bhs_sc_dxs.len { start + SUBCHUNK_BATCH_MAX } else { g_bhs_sc_dxs.len };
        g_bhs_sc_body.clear();
        g_bhs_sc_body.push(0); // CacheEnabled = false
        codec::write_zigzag32(g_bhs_sc_body, dim);
        binary::write_i32le(g_bhs_sc_body, cx);
        binary::write_i32le(g_bhs_sc_body, cy);
        binary::write_i32le(g_bhs_sc_body, cz);
        codec::write_u32(g_bhs_sc_body, (end - start) as u32);
        var i = start;
        while i < end {
            let dx = g_bhs_sc_dxs[i];
            let dy = g_bhs_sc_dys[i];
            let dz = g_bhs_sc_dzs[i];
            g_bhs_sc_raw.clear();
            if !dim_ok {
                bedrock_packets::encode_subchunk_entry_into(g_bhs_sc_body, dx, dy, dz, SUBCHUNK_RESULT_WRONG_DIMENSION, g_bhs_sc_raw);
                i++;
                continue;
            }
            let abs_x = (cx as i64) + dx;
            let abs_z = (cz as i64) + dz;
            let section = (cy as i64) + dy - (chunk::MIN_Y / 16);
            if section < min_sec || section >= max_sec {
                bedrock_packets::encode_subchunk_entry_into(g_bhs_sc_body, dx, dy, dz, SUBCHUNK_RESULT_OUT_OF_BOUNDS, g_bhs_sc_raw);
                i++;
                continue;
            }
            if abs_x < pcx - max_r || abs_x > pcx + max_r || abs_z < pcz - max_r || abs_z > pcz + max_r {
                bedrock_packets::encode_subchunk_entry_into(g_bhs_sc_body, dx, dy, dz, SUBCHUNK_RESULT_MISSING_CHUNK, g_bhs_sc_raw);
                i++;
                continue;
            }
            var cidx = world::find_chunk_dim(w, world_dim, abs_x as! i32, abs_z as! i32);
            if cidx < 0 || w.chunks[cidx].cx != abs_x || w.chunks[cidx].cz != abs_z {
                let can_sync_gen = w.is_superflat || (sc_sync_gen < 1 && (clock_ns() - sc_t0) < 8000000);
                if world_dim == world::DIM_OVERWORLD && !w.is_superflat {
                    let prio = sess_chebyshev_dist(abs_x as! i32, abs_z as! i32, pcx as! i32, pcz as! i32);
                    let st = world::request_chunk_dim_async(w, world_dim, abs_x as! i32, abs_z as! i32, prio);
                    if st == world::CHUNK_ASYNC_SYNC_FALLBACK && can_sync_gen {
                        cidx = world::ensure_chunk_dim(w, world_dim, abs_x as! i32, abs_z as! i32);
                        sc_sync_gen++;
                    }
                } else if can_sync_gen {
                    cidx = world::ensure_chunk_dim(w, world_dim, abs_x as! i32, abs_z as! i32);
                    sc_sync_gen++;
                }
            }
            if cidx < 0 || w.chunks[cidx].cx != abs_x || w.chunks[cidx].cz != abs_z {
                bedrock_packets::encode_subchunk_entry_into(g_bhs_sc_body, dx, dy, dz, SUBCHUNK_RESULT_MISSING_CHUNK, g_bhs_sc_raw);
                i++;
                continue;
            }
            if cidx != hm_cidx {
                bedrock_packets::compute_bedrock_heightmap(w.chunks[cidx], hm);
                hm_cidx = cidx;
            }
            let sec_idx = section as i32;
            let is_uni, uni_blk = chunk::is_section_uniform_block(w.chunks[cidx], sec_idx);
            let all_air = is_uni && uni_blk == blocks::AIR;
            if !all_air { bedrock_packets::encode_subchunk_v9(g_bhs_sc_raw, w.chunks[cidx], sec_idx); }
            let result = if all_air { SUBCHUNK_RESULT_ALL_AIR } else { SUBCHUNK_RESULT_SUCCESS };
            bedrock_packets::encode_subchunk_entry_from_heightmap(g_bhs_sc_body, dx, dy, dz, hm, sec_idx, result, g_bhs_sc_raw);
            i++;
        }
        g_bhs_sc_pkt.clear();
        bedrock_packets::wrap_game_batch(g_bhs_sc_pkt, bedrock_packets::PK_SUB_CHUNK, g_bhs_sc_body);
        if g_bhs_sc_pkt.len > 0 { send_reliable(s, peer_idx, g_bhs_sc_pkt); }
        start = end;
    }
}

fn encode_sub_chunk_response(w: world::World&, request: const u8[:], out: u8[>..]&) {
    g_bhs_sc_dxs.clear();
    g_bhs_sc_dys.clear();
    g_bhs_sc_dzs.clear();
    let dim, cx, cy, cz, ok_sc = bedrock_packets::decode_subchunk_request_header(request, g_bhs_sc_dxs, g_bhs_sc_dys, g_bhs_sc_dzs);
    if !ok_sc || g_bhs_sc_dxs.len == 0 { return; }
    let world_dim, ok_dim = subchunk_wire_dim_to_world_dim(dim);
    let min_sec, max_sec = subchunk_section_bounds(world_dim);
    var hm:      i16[256] = [0; 256];
    var hm_cidx: i64      = -1;
    g_bhs_sc_body.clear();
    g_bhs_sc_body.push(0); // CacheEnabled = false
    codec::write_zigzag32(g_bhs_sc_body, dim);
    // Protocol 2225 SubChunkPos is 3x fixed little-endian int32 (12 bytes).
    binary::write_i32le(g_bhs_sc_body, cx);
    binary::write_i32le(g_bhs_sc_body, cy);
    binary::write_i32le(g_bhs_sc_body, cz);
    codec::write_u32(g_bhs_sc_body, g_bhs_sc_dxs.len as u32);
    for i in g_bhs_sc_dxs.len {
        let dx = g_bhs_sc_dxs[i];
        let dy = g_bhs_sc_dys[i];
        let dz = g_bhs_sc_dzs[i];
        g_bhs_sc_raw.clear();
        if !ok_dim {
            bedrock_packets::encode_subchunk_entry_into(g_bhs_sc_body, dx, dy, dz, SUBCHUNK_RESULT_WRONG_DIMENSION, g_bhs_sc_raw);
            continue;
        }
        let abs_x = (cx as i64) + dx;
        let abs_z = (cz as i64) + dz;
        let section = (cy as i64) + dy - (chunk::MIN_Y / 16);
        if section < min_sec || section >= max_sec {
            bedrock_packets::encode_subchunk_entry_into(g_bhs_sc_body, dx, dy, dz, SUBCHUNK_RESULT_OUT_OF_BOUNDS, g_bhs_sc_raw);
            continue;
        }
        let cidx = world::find_chunk_dim(w, world_dim, abs_x as! i32, abs_z as! i32);
        // LevelChunk advertises columns after the paced chunk pump loads them.
        if cidx < 0 || w.chunks[cidx].cx != abs_x || w.chunks[cidx].cz != abs_z {
            bedrock_packets::encode_subchunk_entry_into(g_bhs_sc_body, dx, dy, dz, SUBCHUNK_RESULT_MISSING_CHUNK, g_bhs_sc_raw);
            continue;
        }
        if cidx != hm_cidx {
            bedrock_packets::compute_bedrock_heightmap(w.chunks[cidx], hm);
            hm_cidx = cidx;
        }
        let sec_idx = section as i32;
        let is_uni, uni_blk = chunk::is_section_uniform_block(w.chunks[cidx], sec_idx);
        let all_air = is_uni && uni_blk == blocks::AIR;
        if !all_air { bedrock_packets::encode_subchunk_v9(g_bhs_sc_raw, w.chunks[cidx], sec_idx); }
        let result = if all_air { SUBCHUNK_RESULT_ALL_AIR } else { SUBCHUNK_RESULT_SUCCESS };
        bedrock_packets::encode_subchunk_entry_from_heightmap(g_bhs_sc_body, dx, dy, dz, hm, sec_idx, result, g_bhs_sc_raw);
    }
    bedrock_packets::wrap_game_batch(out, bedrock_packets::PK_SUB_CHUNK, g_bhs_sc_body);
}

fn handle_request_chunk_radius(s: Server&, peer_idx: i64, body: const u8[:], w: world::World&, pmgr: player::Manager&, perms: permission::Engine&, drop_store: drops::Store&, mobs: mob::Store&) {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect || !s.peers[peer_idx].start_game_sent { return; }
    let req_r, n_r, ok_r = codec::read_zigzag32(body, 0);
    if !ok_r { return; }
    // Protocol 2225 RequestChunkRadius: #0 ChunkRadius (ZigZag32) + #1 MaxChunkRadius (u8) + exact EOF.
    // Retain compact single-field fallback (n_r == body.len) for legacy unit tests/bots.
    var max_r: i32 = if s.view_dist > 0 { s.view_dist } else { DEFAULT_CHUNK_RADIUS };
    if body.len == n_r + 1 {
        let cli_max = body[n_r] as i32;
        if cli_max >= MIN_CHUNK_RADIUS && cli_max < max_r {
            max_r = cli_max;
        }
    } else if body.len != n_r {
        return;
    }
    let fallback_r = min(s.view_dist, DEFAULT_CHUNK_RADIUS);
    let raw_r = if req_r >= MIN_CHUNK_RADIUS && req_r <= max_r { req_r } else { min(fallback_r, max_r) };
    let radius = max(raw_r, min(MIN_CHUNK_RADIUS, max_r));
    let unchanged_post_spawn = s.peers[peer_idx].initial_radius_sent && radius == s.peers[peer_idx].view_dist;
    s.peers[peer_idx].view_dist = radius;
    g_bhs_pkt.clear();
    bedrock_packets::encode_chunk_radius_updated(g_bhs_pkt, radius);
    send_reliable(s, peer_idx, g_bhs_pkt);
    if unchanged_post_spawn {
        return;
    }

    let pidx = s.peers[peer_idx].player_idx;
    if pidx >= 0 && pidx < pmgr.players.len {
        let p = pmgr.players[pidx];
        let scx = world::floor_div16(floor(p.x) as i32);
        let scz = world::floor_div16(floor(p.z) as i32);
        let send_r = if radius > 10 { 10 } else { radius };
        g_bhs_pkt.clear();
        let pub_r = ((send_r + 4) * 16) as u32;
        bedrock_packets::encode_network_chunk_publisher_update(g_bhs_pkt, scx * 16 + 8, floor(p.y) as i32, scz * 16 + 8, if pub_r < 96 { 96 } else { pub_r });
        send_reliable(s, peer_idx, g_bhs_pkt);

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
        }
    }
}
