// Java Edition Protocol 777 Handshake, Status, Login, Configuration, and Play handlers.
//
// Invariants:
// - Strictly enforces Java 26.3 (Protocol 777) during Handshake/Login and sends the full 32-registry
//   Configuration sequence before transitioning to `ConnState.Play`.
// - `send_initial_play` requires `c.player_idx` in `[0, pmgr.players.len)`, emits the initial Play
//   bootstrap sequence before streaming the 3x3 spawn chunk batch, and synchronizes existing players.
namespace java_proto;

import std;
import os;
import math;
import binary;
import core.net;
import core.version;
import core.config;
import core.access;
import core.logging;
import core.auth;
import gameplay.combat;
import gameplay.item;
import gameplay.anticheat;
import entity.drops;
import command.command;
import command.state.advancement;
import plugin.plugin;
import world.world;
import world.weather;
import entity.player;
import entity.player.persistence;
import entity.mob;
import entity.boat;
import protocol.codec;
import protocol.nbt;
import protocol.skinbridge;
import protocol.resourcepack;
import protocol.java_packets;
import protocol.java_registries;
import protocol.resourcepack_http;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.respawn;
import protocol.java.play_world;
import protocol.java.play_actions_containers;

const JHS_CB_PLAY_DISCONNECT: i32 = 32;  // MC 26.3 play/clientbound/minecraft:disconnect
const JHS_RSA1024_PRIV_LEN:   i64 = 448; // lw_rsa1024_keygen private key blob size
const JHS_RSA1024_CIPHER_LEN: i32 = 128; // RSA-1024 PKCS#1 v1.5 ciphertext length in bytes

// Hoisted non-aliasing module-level scratch buffers for transient Java handshake/login/config/join packets.
var g_jhs_skin_tval:   u8[>..] = [];
var g_jhs_skin_tsig:   u8[>..] = [];
var g_jhs_skin_srgba:  u8[>..] = [];
var g_jhs_skin_crgba:  u8[>..] = [];
var g_jhs_skin_norm:   u8[>..] = [];
var g_jhs_skin_log:    u8[>..] = [];
var g_jhs_play_wire:   u8[>..] = [];
var g_jhs_cfg_wire:    u8[>..] = [];
var g_jhs_disc_pkt:    u8[>..] = [];
var g_jhs_disc_reason: u8[>..] = [];
var g_jhs_json_buf:    u8[>..] = [];
var g_jhs_body_buf:    u8[>..] = [];
var g_jhs_pkt_buf:     u8[>..] = [];
var g_jhs_text_buf:    u8[>..] = [];
var g_jhs_session_id:  u8[>..] = [];
var g_jhs_rsa_priv:    u8[>..] = [];
var g_jhs_rsa_pub_der: u8[>..] = [];
var g_jhs_rsa_ready:   bool    = false;
var g_jhs_tok_tmp:     u8[>..] = [];
var g_jhs_sec_dec:     u8[>..] = [];
var g_jhs_tok_dec:     u8[>..] = [];
var g_jhs_srv_hash:    u8[>..] = [];
var g_jhs_mj_id:       u8[>..] = [];
var g_jhs_mj_name:     u8[>..] = [];
var g_jhs_mj_tval:     u8[>..] = [];
var g_jhs_mj_tsig:     u8[>..] = [];
var g_jhs_rx_plain:    u8[>..] = [];

struct OnlineLoginAuth {
    fd:           i64    = -1,
    awaiting_key: bool   = false,
    rx_encrypted: bool   = false,
    verify_token: u8[4]  = [0; 4],
    rx_key:       u8[16] = [0; 16],
    rx_iv:        u8[16] = [0; 16],
}

var g_jhs_online_auth: OnlineLoginAuth[>..] = [];

fn jhs_wipe_online_auth_slot(st: OnlineLoginAuth&) {
    for k in 16 {
        st.rx_key[k] = 0;
        st.rx_iv[k] = 0;
    }
    for k in 4 {
        st.verify_token[k] = 0;
    }
    st.fd = -1;
    st.awaiting_key = false;
    st.rx_encrypted = false;
}

fn jhs_wipe_temp_secret_scratch() {
    auth::crypto_wipe_and_clear(g_jhs_tok_tmp);
    auth::crypto_wipe_and_clear(g_jhs_sec_dec);
    auth::crypto_wipe_and_clear(g_jhs_tok_dec);
    auth::crypto_wipe_and_clear(g_jhs_srv_hash);
    auth::crypto_wipe_and_clear(g_jhs_rx_plain);
    auth::crypto_wipe_and_clear(g_jhs_session_id);
}

fn jhs_ensure_rsa_keypair() -> bool {
    if g_jhs_rsa_ready && g_jhs_rsa_priv.len == JHS_RSA1024_PRIV_LEN && g_jhs_rsa_pub_der.len > 0 {
        return true;
    }
    auth::crypto_wipe_and_clear(g_jhs_rsa_priv);
    g_jhs_rsa_pub_der.clear();
    if auth::rsa1024_keygen(g_jhs_rsa_priv, g_jhs_rsa_pub_der)
        && g_jhs_rsa_priv.len == JHS_RSA1024_PRIV_LEN && g_jhs_rsa_pub_der.len > 0 {
        g_jhs_rsa_ready = true;
        return true;
    }
    auth::crypto_wipe_and_clear(g_jhs_rsa_priv);
    g_jhs_rsa_pub_der.clear();
    g_jhs_rsa_ready = false;
    return false;
}

fn jhs_find_online_auth(fd: i64) -> i64 {
    if fd < 0 { return -1; }
    for i in g_jhs_online_auth.len {
        if g_jhs_online_auth[i].fd == fd { return i; }
    }
    return -1;
}

fn jhs_clear_online_auth(fd: i64) {
    jhs_wipe_temp_secret_scratch();
    if fd < 0 { return; }
    tx_clear_encryption(fd);
    var i: i64 = 0;
    while i < g_jhs_online_auth.len {
        if g_jhs_online_auth[i].fd == fd {
            jhs_wipe_online_auth_slot(g_jhs_online_auth[i]);
            let last = g_jhs_online_auth.len - 1;
            if i != last {
                g_jhs_online_auth[i] = g_jhs_online_auth[last];
                jhs_wipe_online_auth_slot(g_jhs_online_auth[last]);
            }
            let _ = g_jhs_online_auth.pop();
        } else {
            i++;
        }
    }
}

fn jhs_decrypt_rx_in_place(fd: i64, buf: u8[>..]&) -> bool {
    if g_jhs_online_auth.len == 0 || buf.len == 0 { return true; }
    let idx = jhs_find_online_auth(fd);
    if idx < 0 || !g_jhs_online_auth[idx].rx_encrypted { return true; }
    auth::crypto_wipe_and_clear(g_jhs_rx_plain);
    if !auth::aes128_cfb8_decrypt(g_jhs_online_auth[idx].rx_key, g_jhs_online_auth[idx].rx_iv, buf, g_jhs_rx_plain)
        || g_jhs_rx_plain.len != buf.len {
        auth::crypto_wipe_and_clear(g_jhs_rx_plain);
        return false;
    }
    // Advance CFB8 IV: last 16 ciphertext bytes of (old_iv || cipher).
    let clen = buf.len;
    if clen >= 16 {
        let base = clen - 16;
        for i in 16 {
            g_jhs_online_auth[idx].rx_iv[i] = buf[base + i];
        }
    } else {
        let keep = 16 - clen;
        for i in keep {
            g_jhs_online_auth[idx].rx_iv[i] = g_jhs_online_auth[idx].rx_iv[i + clen];
        }
        for i in clen {
            g_jhs_online_auth[idx].rx_iv[keep + i] = buf[i];
        }
    }
    for i in clen {
        buf[i] = g_jhs_rx_plain[i];
    }
    auth::crypto_wipe_and_clear(g_jhs_rx_plain);
    return true;
}

// Encrypts outbound bytes in place with rolling AES-128-CFB8 TX IV (O(1) no-op when unencrypted).
fn jhs_encrypt_tx_in_place(fd: i64, buf: u8[>..]&) -> bool {
    return tx_encrypt_in_place(fd, buf);
}

fn jhs_hex_nibble(ch: u8) -> i32 {
    if ch >= '0' && ch <= '9' { return ch - '0'; }
    if ch >= 'a' && ch <= 'f' { return 10 + (ch - 'a'); }
    if ch >= 'A' && ch <= 'F' { return 10 + (ch - 'A'); }
    return -1;
}

fn jhs_parse_uuid_hex32(hex32: const u8[:], out: u8[16]&) -> bool {
    if hex32.len != 32 { return false; }
    for i in 16 {
        let hi = jhs_hex_nibble(hex32[i * 2]);
        let lo = jhs_hex_nibble(hex32[i * 2 + 1]);
        if hi < 0 || lo < 0 { return false; }
        out[i] = ((hi << 4) | lo) as u8;
    }
    return true;
}

fn jhs_write_csprng_session_id(out: u8[>..]&, fallback_uuid: const u8[16]) {
    auth::crypto_wipe_and_clear(g_jhs_session_id);
    auth::random_bytes(16, g_jhs_session_id);
    if g_jhs_session_id.len == 16 {
        // RFC 4122 v4 UUID version (0x40) and variant (0x80) bits.
        g_jhs_session_id[6] = (g_jhs_session_id[6] & 0x0F) | 0x40;
        g_jhs_session_id[8] = (g_jhs_session_id[8] & 0x3F) | 0x80;
        out.append(g_jhs_session_id);
        auth::crypto_wipe_and_clear(g_jhs_session_id);
        return;
    }
    auth::crypto_wipe_and_clear(g_jhs_session_id);
    for i in 16 { out.push(fallback_uuid[i] ^ 0xA5); }
}

fn jhs_return_or_drop_item(p: player::Player&, drop_store: drops::Store&, stack: item::ItemStack) {
    if item::is_empty(stack) { return; }
    let rem = player::give_item_remainder(p, stack);
    if rem > 0 {
        let dstack = item::ItemStack {
            item_id:    stack.item_id,
            count:      rem,
            durability: stack.durability,
            potion_id:  stack.potion_id,
        };
        let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, dstack);
    }
}

// Fully tear down an evicted duplicate connection in place (without resizing `s.conns`),
// matching `disconnect_java_conn` semantics after sending `multiplayer.disconnect.duplicate_login`.
fn jhs_evict_single_conn(
    s:          Server&,
    other:      JavaConn&,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    let was_play = other.state == ConnState.Play || (other.state == ConnState.Closed && other.tx_error);
    if other.fd >= 0 && !other.tx_error {
        g_jhs_disc_pkt.clear();
        match other.state {
            Play => {
                g_jhs_body_buf.clear();
                nbt::begin_network_compound(g_jhs_body_buf);
                nbt::write_string(g_jhs_body_buf, "translate", "multiplayer.disconnect.duplicate_login");
                nbt::end_compound(g_jhs_body_buf);
                codec::frame_java_packet(g_jhs_disc_pkt, JHS_CB_PLAY_DISCONNECT, g_jhs_body_buf);
            },
            Configuration => {
                g_jhs_body_buf.clear();
                nbt::begin_network_compound(g_jhs_body_buf);
                nbt::write_string(g_jhs_body_buf, "translate", "multiplayer.disconnect.duplicate_login");
                nbt::end_compound(g_jhs_body_buf);
                codec::frame_java_packet(g_jhs_disc_pkt, java_packets::CB_CFG_DISCONNECT, g_jhs_body_buf);
            },
            Login => {
                java_packets::encode_login_disconnect(
                    g_jhs_disc_pkt,
                    "{\"translate\":\"multiplayer.disconnect.duplicate_login\"}",
                );
            },
            _ => {},
        }
        if g_jhs_disc_pkt.len > 0 {
            send_conn(other, g_jhs_disc_pkt);
        }
    }
    if other.fd >= 0 {
        jhs_clear_pending_mandatory_packs(other.fd);
        jhs_clear_online_auth(other.fd);
        net::close(other.fd);
    }
    other.fd = -1;
    other.state = ConnState.Closed;
    other.compression_threshold = -1;
    other.login_finished_sent = false;
    close_open_barrel_for_conn(s, other, w, pmgr);
    other.open_window_id = 0;
    other.open_window_type = 0;
    other.open_is_ender_chest = false;
    other.tx_error = false;
    other.tx_buf.clear();
    other.tx_head = 0;
    other.rx_buf.clear();
    other.rx_head = 0;
    other.chunk_queue.clear();
    other.chunk_q_head = 0;
    if other.player_idx >= 0 && other.player_idx < pmgr.players.len {
        let pidx = other.player_idx;
        let dc_dim = pmgr.players[pidx].dim;
        if !item::is_empty(other.cursor) {
            jhs_return_or_drop_item(pmgr.players[pidx], drop_store, other.cursor);
            other.cursor = item::empty_stack();
        }
        for gi in 9 {
            if !item::is_empty(other.craft_grid[gi]) {
                jhs_return_or_drop_item(pmgr.players[pidx], drop_store, other.craft_grid[gi]);
                other.craft_grid[gi] = item::empty_stack();
            }
        }
        for ei in 2 {
            if !item::is_empty(other.enchant_slots[ei]) {
                jhs_return_or_drop_item(pmgr.players[pidx], drop_store, other.enchant_slots[ei]);
                other.enchant_slots[ei] = item::empty_stack();
            }
        }
        if w.persistence_on && was_play {
            g_jhs_text_buf.clear();
            format(g_jhs_text_buf, w.save_dir, "/playerdata");
            let _ = player_persistence::save_player_by_uuid(g_jhs_text_buf, pmgr.players[pidx]);
        }
        pmgr.players[pidx].online = false;
        player::release_skin_slot(pmgr, pidx);
        if pmgr.players[pidx].username.len > 0 {
            command::clear_online_peer_ip(pmgr.players[pidx].username);
        }
        let dc_boat = boat::dismount_player(pmgr.players[pidx].entity_id, boat::ORIGIN_JAVA);
        if dc_boat > 0 {
            pmgr.players[pidx].riding_entity_id = -1;
            g_jhs_play_wire.clear();
            java_packets::encode_set_passengers(g_jhs_play_wire, dc_boat, 0);
            broadcast_play_dim(s, pmgr, dc_dim, g_jhs_play_wire);
        }
        if was_play {
            g_jhs_text_buf.clear();
            format(g_jhs_text_buf, "Player ", other.username, " disconnected (Java: duplicate login)");
            logging::info("java", g_jhs_text_buf);
            g_jhs_play_wire.clear();
            java_packets::encode_player_info_remove(g_jhs_play_wire, pmgr.players[pidx].uuid);
            broadcast_play(s, g_jhs_play_wire);
            g_jhs_play_wire.clear();
            java_packets::encode_remove_entity(g_jhs_play_wire, pmgr.players[pidx].entity_id);
            broadcast_play_dim(s, pmgr, dc_dim, g_jhs_play_wire);
            g_jhs_text_buf.clear();
            format(g_jhs_text_buf, other.username, " left the game");
            broadcast_system_chat_colored(s, g_jhs_text_buf, "yellow");
            let _ = plugin::emit_actor(plugin::EventKind.PlayerLeave, other.username);
        }
        anticheat::forget(anticheat::g_engine, other.username);
        other.player_idx = -1;
        other.entity_id = 0;
    }
}

fn jhs_evict_duplicate_conns(
    s:           Server&,
    cur_fd:      i64,
    target_name: const u8[:],
    has_mj_uuid: bool,
    mj_uuid:     const u8[16],
    w:           world::World&,
    pmgr:        player::Manager&,
    drop_store:  drops::Store&,
) {
    if target_name.len == 0 && !has_mj_uuid { return; }
    for &other in s.conns {
        if other.fd < 0 || other.fd == cur_fd { continue; }
        let name_match = target_name.len > 0 && other.username.len > 0 && config::eq_ignore_case(other.username, target_name);
        let uuid_match = has_mj_uuid && other.player_idx >= 0 && other.player_idx < pmgr.players.len
            && jhs_uuid_eq(pmgr.players[other.player_idx].uuid, mj_uuid);
        if name_match || uuid_match {
            jhs_evict_single_conn(s, other, w, pmgr, drop_store);
        }
    }
}

fn jhs_complete_login_spawn_and_finish(
    s:           Server&,
    c:           JavaConn&,
    w:           world::World&,
    pmgr:        player::Manager&,
    drop_store:  drops::Store&,
    has_mj_uuid: bool,
    mj_uuid:     const u8[16],
    mj_tex_val:  const u8[:],
    mj_tex_sig:  const u8[:],
) {
    // Evict any prior session holding the same username (or online UUID) only after authentication
    // and all ban/whitelist checks have succeeded, preserving `&c` in `s.conns` via in-place teardown.
    let cur_fd = c.fd;
    var target_name: u8[..32] = "";
    for i in c.username.len {
        if i < 32 { target_name.push(c.username[i]); }
    }
    jhs_evict_duplicate_conns(s, cur_fd, target_name, has_mj_uuid, mj_uuid, w, pmgr, drop_store);

    let sx, sy, sz = world::find_safe_spawn(w);
    let pidx = player::spawn_player(pmgr, c.username, version::Edition.Java, sx + 0.5, sy, sz + 0.5, s.default_gamemode);
    if has_mj_uuid {
        pmgr.players[pidx].uuid = mj_uuid;
    }
    if w.persistence_on {
        g_jhs_text_buf.clear();
        format(g_jhs_text_buf, w.save_dir, "/playerdata");
        let _ = player_persistence::load_player_by_uuid(g_jhs_text_buf, pmgr.players[pidx]);
    }
    c.player_idx = pidx;
    c.entity_id = pmgr.players[pidx].entity_id;

    if mj_tex_val.len > 0 && mj_tex_val.len <= 1024 {
        let sig_slice: const u8[:] = if mj_tex_sig.len <= 1024 { mj_tex_sig } else { "" };
        let _ = player::set_skin_textures(pmgr, pidx, mj_tex_val, sig_slice);
    } else {
        // Non-blocking skin & cape lookup; on cache miss, prefetch asynchronously off the 20Hz tick thread.
        let skip_external_skin = !s.online_mode && s.skin_source == "auto" && s.port != 25565;
        if !skip_external_skin && s.port != 39255 && s.port != 39355 {
            if !try_apply_cached_java_skin(s, pmgr, pidx, c.username) {
                let _ = auth::prefetch_skin_async_start(s.skin_source, c.username);
            }
        }
    }

    // Negotiate zlib packet compression (threshold = 256) before LoginSuccess
    if s.enable_compression {
        g_jhs_pkt_buf.clear();
        java_packets::encode_login_compression(g_jhs_pkt_buf, 256);
        send_conn(c, g_jhs_pkt_buf);
        c.compression_threshold = 256;
    }

    // Login Success / login_finished (0x02, Java 26.3 / Protocol 777):
    // UUID (16) + Username + Properties (optional signed textures) + 16-byte CSPRNG v4 sessionId UUID
    g_jhs_body_buf.clear();
    for i in 16 { g_jhs_body_buf.push(pmgr.players[pidx].uuid[i]); }
    codec::write_string(g_jhs_body_buf, c.username);
    if player::has_skin_slot(pmgr, pidx) && pmgr.skins[pmgr.players[pidx].skin_slot].skin_tex_val.len > 0 {
        let sslot = pmgr.players[pidx].skin_slot;
        codec::write_i32(g_jhs_body_buf, 1);
        codec::write_string(g_jhs_body_buf, "textures");
        codec::write_string(g_jhs_body_buf, pmgr.skins[sslot].skin_tex_val);
        if pmgr.skins[sslot].skin_tex_sig.len > 0 {
            g_jhs_body_buf.push(1);
            codec::write_string(g_jhs_body_buf, pmgr.skins[sslot].skin_tex_sig);
        } else {
            g_jhs_body_buf.push(0);
        }
    } else {
        codec::write_i32(g_jhs_body_buf, 0);
    }
    jhs_write_csprng_session_id(g_jhs_body_buf, pmgr.players[pidx].uuid);
    g_jhs_pkt_buf.clear();
    codec::frame_java_packet(g_jhs_pkt_buf, java_packets::CB_LOGIN_FINISHED, g_jhs_body_buf);
    send_conn(c, g_jhs_pkt_buf);
    c.login_finished_sent = true;
}

struct PendingMandatoryPack {
    fd:   i64    = -1,
    uuid: u8[16] = [0; 16],
}

// Per-connection mandatory Java resource pack UUIDs awaiting RP_STATUS_SUCCESSFULLY_LOADED before CB_CFG_FINISH.
var g_jhs_pending_mandatory_packs: PendingMandatoryPack[>..] = [];

fn jhs_uuid_eq(a: const u8[16], b: const u8[16]) -> bool {
    for i in 16 {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn jhs_clear_pending_mandatory_packs(fd: i64) {
    if fd < 0 { return; }
    var i: i64 = 0;
    while i < g_jhs_pending_mandatory_packs.len {
        if g_jhs_pending_mandatory_packs[i].fd == fd {
            let last = g_jhs_pending_mandatory_packs.len - 1;
            if i != last {
                g_jhs_pending_mandatory_packs[i] = g_jhs_pending_mandatory_packs[last];
            }
            let _ = g_jhs_pending_mandatory_packs.pop();
        } else {
            i++;
        }
    }
}

fn jhs_prune_stale_mandatory_packs(s: Server&) {
    var i: i64 = 0;
    while i < g_jhs_pending_mandatory_packs.len {
        let pfd = g_jhs_pending_mandatory_packs[i].fd;
        var active = false;
        for ci in s.conns.len {
            if s.conns[ci].fd == pfd && s.conns[ci].state == ConnState.Configuration {
                active = true;
                break;
            }
        }
        if !active {
            let last = g_jhs_pending_mandatory_packs.len - 1;
            if i != last {
                g_jhs_pending_mandatory_packs[i] = g_jhs_pending_mandatory_packs[last];
            }
            let _ = g_jhs_pending_mandatory_packs.pop();
        } else {
            i++;
        }
    }
}

fn jhs_add_pending_mandatory_pack(fd: i64, uuid: const u8[16]) {
    if fd < 0 { return; }
    for i in g_jhs_pending_mandatory_packs.len {
        if g_jhs_pending_mandatory_packs[i].fd == fd && jhs_uuid_eq(g_jhs_pending_mandatory_packs[i].uuid, uuid) {
            return;
        }
    }
    g_jhs_pending_mandatory_packs.push(PendingMandatoryPack { fd: fd, uuid: uuid });
}

fn jhs_has_pending_mandatory_packs(fd: i64) -> bool {
    if fd < 0 { return false; }
    for i in g_jhs_pending_mandatory_packs.len {
        if g_jhs_pending_mandatory_packs[i].fd == fd { return true; }
    }
    return false;
}

fn jhs_is_pending_mandatory_pack(fd: i64, uuid: const u8[16]) -> bool {
    if fd < 0 { return false; }
    for i in g_jhs_pending_mandatory_packs.len {
        if g_jhs_pending_mandatory_packs[i].fd == fd && jhs_uuid_eq(g_jhs_pending_mandatory_packs[i].uuid, uuid) {
            return true;
        }
    }
    return false;
}

fn jhs_resolve_pending_mandatory_pack(fd: i64, uuid: const u8[16]) -> bool {
    if fd < 0 { return false; }
    for i in g_jhs_pending_mandatory_packs.len {
        if g_jhs_pending_mandatory_packs[i].fd == fd && jhs_uuid_eq(g_jhs_pending_mandatory_packs[i].uuid, uuid) {
            let last = g_jhs_pending_mandatory_packs.len - 1;
            if i != last {
                g_jhs_pending_mandatory_packs[i] = g_jhs_pending_mandatory_packs[last];
            }
            let _ = g_jhs_pending_mandatory_packs.pop();
            return true;
        }
    }
    return false;
}

fn try_apply_cached_java_skin(s: Server&, pmgr: player::Manager&, pidx: i64, uname: const u8[:]) -> bool {
    g_jhs_skin_tval.clear();
    g_jhs_skin_tsig.clear();
    g_jhs_skin_srgba.clear();
    g_jhs_skin_crgba.clear();
    let sw, sh, slim, cw, ch, skin_ok = auth::lookup_cached_skin_and_cape(s.skin_source, uname, g_jhs_skin_tval, g_jhs_skin_tsig, g_jhs_skin_srgba, g_jhs_skin_crgba);
    if !skin_ok { return false; }
    if g_jhs_skin_tval.len <= 1024 && g_jhs_skin_tsig.len <= 1024 { let _ = player::set_skin_textures(pmgr, pidx, g_jhs_skin_tval, g_jhs_skin_tsig); }
    else if g_jhs_skin_tval.len <= 1024 { let _ = player::set_skin_textures(pmgr, pidx, g_jhs_skin_tval, ""); }
    else if g_jhs_skin_tsig.len <= 1024 { let _ = player::set_skin_textures(pmgr, pidx, "", g_jhs_skin_tsig); }
    if g_jhs_skin_srgba.len > 0 && sw > 0 && sh > 0 {
        g_jhs_skin_norm.clear();
        if skinbridge::normalize_java_skin_rgba(g_jhs_skin_srgba, sw as i32, sh as i32, g_jhs_skin_norm) && g_jhs_skin_norm.len == 16384 {
            let _ = player::set_skin_rgba(pmgr, pidx, g_jhs_skin_norm, 64, 64, slim);
        }
    }
    if g_jhs_skin_crgba.len > 0 && g_jhs_skin_crgba.len <= 8192 && cw > 0 && ch > 0 {
        let _ = player::set_cape_rgba(pmgr, pidx, g_jhs_skin_crgba, cw, ch, "");
    }
    let slim_slot = player::ensure_skin_slot(pmgr, pidx);
    if slim_slot >= 0 { pmgr.skins[slim_slot].skin_slim = slim; }
    g_jhs_skin_log.clear();
    format(g_jhs_skin_log, "Loaded Java skin for ", uname, " (val=", g_jhs_skin_tval.len, ", sig=", g_jhs_skin_tsig.len, ", rgba=", sw, "x", sh, ", cape=", cw, "x", ch, ")");
    logging::info("java", g_jhs_skin_log);
    return true;
}

fn send_initial_play(
    s:          Server&,
    c:          JavaConn&,
    w:          world::World&,
    pmgr:       player::Manager&,
    mobs:       mob::Store&,
    drop_store: drops::Store&,
) {
    let _ = auth::poll_skin_async_jobs();
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    let skip_external_skin = !s.online_mode && s.skin_source == "auto" && s.port != 25565;
    if !skip_external_skin && s.port != 39255 && s.port != 39355 {
        let _ = try_apply_cached_java_skin(s, pmgr, c.player_idx, c.username);
    }
    let p .= pmgr.players[c.player_idx];
    let pdim = p.dim;
    let scx = world::floor_div16(floor(p.x) as i32);
    let scz = world::floor_div16(floor(p.z) as i32);
    c.last_cx = scx;
    c.last_cz = scz;

    g_jhs_play_wire.clear();
    let hashed_seed = respawn_seed_hash(w.seed);
    java_packets::encode_login_play_dim_opts(g_jhs_play_wire, p.entity_id, s.max_p, s.view_dist, s.sim_dist, p.gamemode as u8, hashed_seed, s.online_mode, pdim, !command::g_gamerules.immediate_respawn);
    java_packets::encode_change_difficulty(g_jhs_play_wire, s.difficulty, false);
    java_packets::encode_player_abilities(g_jhs_play_wire, p.gamemode);
    java_packets::encode_set_chunk_cache_radius(g_jhs_play_wire, s.view_dist);
    java_packets::encode_set_simulation_distance(g_jhs_play_wire, s.sim_dist);
    java_packets::encode_game_event(g_jhs_play_wire, 13, 0.0); // start waiting for level chunks
    let wsx, wsy, wsz = world::find_safe_spawn(w);
    java_packets::encode_set_default_spawn_dim(g_jhs_play_wire, wsx, floor(wsy) as i32, wsz, 0.0, world::DIM_OVERWORLD);
    let wb = command::g_worldborder;
    if wb.diameter > 0.0 {
        java_packets::encode_initialize_border(g_jhs_play_wire, wb.center_x, wb.center_z, wb.diameter, wb.warning_dist, wb.warning_time);
    } else {
        java_packets::encode_default_border(g_jhs_play_wire);
    }
    java_packets::encode_update_time(g_jhs_play_wire, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
    java_packets::encode_ticking_state(g_jhs_play_wire, w.tick_rate, w.tick_frozen);
    if w.tick_step_remaining > 0 {
        java_packets::encode_ticking_step(g_jhs_play_wire, w.tick_step_remaining);
    }
    if pdim == world::DIM_OVERWORLD {
        let raining = w.weather_state.phase != weather::Phase.Clear;
        java_packets::encode_weather(g_jhs_play_wire, raining, w.weather_state.rain_level, w.weather_state.thunder_level);
    }
    java_packets::encode_sync_player_pos(g_jhs_play_wire, p.x, p.y, p.z, p.yaw, p.pitch, 1);
    c.pending_teleport_id = 1;
    pmgr.players[c.player_idx].last_move_ns = clock_ns();
    java_packets::encode_set_health(g_jhs_play_wire, p.health, p.hunger_state.food, p.hunger_state.saturation);
    java_packets::encode_set_experience(g_jhs_play_wire, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
    java_packets::encode_set_container_content_player(g_jhs_play_wire, c.state_id, pmgr.players[c.player_idx], c.cursor);
    let is_op = access::is_op(access::g_ops, p.username);
    let op_level: u8 = if is_op { 4 } else { 0 };
    java_packets::encode_entity_event(g_jhs_play_wire, p.entity_id, 24 + op_level);
    java_packets::encode_commands_for_level(g_jhs_play_wire, op_level);
    java_packets::encode_update_recipes(g_jhs_play_wire);
    java_packets::encode_recipe_book_settings(g_jhs_play_wire, false, false);
    java_packets::encode_recipe_book_add_initial(g_jhs_play_wire);
    let cur_adv_lo, cur_adv_hi = command::adv_get_masks(command::g_advancements, p.username);
    let merged_adv_lo = cur_adv_lo | p.adv_mask_lo;
    let merged_adv_hi = cur_adv_hi | p.adv_mask_hi;
    command::adv_set_masks(command::g_advancements, p.username, merged_adv_lo, merged_adv_hi);
    pmgr.players[c.player_idx].adv_mask_lo = merged_adv_lo;
    pmgr.players[c.player_idx].adv_mask_hi = merged_adv_hi;
    java_packets::encode_update_advancements_initial(g_jhs_play_wire, merged_adv_lo, merged_adv_hi, clock_ns() / 1000000);
    java_packets::encode_player_info_add_pooled(g_jhs_play_wire, pmgr, c.player_idx);
    java_packets::encode_player_metadata(g_jhs_play_wire, pmgr.players[c.player_idx]);
    if combat::is_bedrock_mechanics() {
        java_packets::encode_player_attack_speed_attribute(g_jhs_play_wire, p.entity_id, 1024.0);
    }
    send_conn(c, g_jhs_play_wire);

    // Queue full viewDistance nearest-first and send the immediate spawn batch (3x3 = 9 chunks)
    update_chunk_window(s, c, scx, scz);
    pump_chunk_queue_dim(c, w, pdim, 9);

    // Introduce existing online players to the newcomer, and broadcast newcomer to others
    // Tab list update is global; entity spawn + metadata are scoped to the newcomer's dimension.
    g_jhs_play_wire.clear();
    java_packets::encode_player_info_add_pooled(g_jhs_play_wire, pmgr, c.player_idx);
    broadcast_play_except(s, c.fd, g_jhs_play_wire);
    g_jhs_play_wire.clear();
    java_packets::encode_spawn_player_entity(g_jhs_play_wire, pmgr.players[c.player_idx]);
    java_packets::encode_player_metadata(g_jhs_play_wire, pmgr.players[c.player_idx]);
    broadcast_play_except_dim(s, pmgr, pdim, c.fd, g_jhs_play_wire);

    g_jhs_play_wire.clear();
    for i in pmgr.players.len {
        if i != c.player_idx && pmgr.players[i].online {
            java_packets::encode_player_info_add_pooled(g_jhs_play_wire, pmgr, i);
            if pmgr.players[i].dim == pdim {
                java_packets::encode_spawn_player_entity(g_jhs_play_wire, pmgr.players[i]);
                java_packets::encode_player_metadata(g_jhs_play_wire, pmgr.players[i]);
            }
        }
    }
    if g_jhs_play_wire.len > 0 {
        send_conn(c, g_jhs_play_wire);
    }

    // Spawn all currently alive mobs, dropped items, and boats in the joining player's dimension
    g_jhs_play_wire.clear();
    for &m in mobs.mobs {
        if m.alive && m.dim == pdim {
            java_packets::encode_spawn_mob(g_jhs_play_wire, m);
            java_packets::encode_mob_metadata(g_jhs_play_wire, m);
            if m.species == mob::MOB_WOLF && mob::is_mob_angry(m) {
                java_packets::encode_wolf_anger_metadata(g_jhs_play_wire, m.entity_id, true);
            }
        }
    }
    for d in drop_store.items {
        if d.alive && d.dim == pdim {
            java_packets::encode_spawn_item_entity(g_jhs_play_wire, d.id as i32, d.x, d.y, d.z, d.stack);
        }
    }
    for b in boat::g_boats {
        if b.alive && b.dim == pdim {
            g_jhs_text_buf.clear();
            item::append_name(b.item_id, g_jhs_text_buf);
            let etype = java_packets::java_boat_entity_type(g_jhs_text_buf);
            java_packets::encode_spawn_java_boat(g_jhs_play_wire, b.entity_id, etype, b.x, b.y, b.z, b.yaw);
            if b.passenger_id > 0 {
                java_packets::encode_set_passengers(g_jhs_play_wire, b.entity_id, b.passenger_id);
            }
        }
    }
    if g_jhs_play_wire.len > 0 {
        send_conn(c, g_jhs_play_wire);
    }
}

fn send_configuration_registries(c: JavaConn&) {
    let _ = auth::poll_skin_async_jobs();
    if c.cfg_registries_sent { return; }
    c.cfg_registries_sent = true;
    jhs_clear_pending_mandatory_packs(c.fd);
    g_jhs_cfg_wire.clear();
    java_registries::encode_all_registries(g_jhs_cfg_wire);
    java_registries::encode_update_tags(g_jhs_cfg_wire);
    for pi in resourcepack::g_packs.packs.len {
        let pk = resourcepack::g_packs.packs[pi];
        if pk.java_only && pk.url.len > 0 && (pk.data_len == 0 || resourcepack::pack_http_running()) {
            java_packets::encode_config_resource_pack_push(
                g_jhs_cfg_wire,
                pk.uuid_bytes,
                pk.url,
                pk.sha256,
                pk.mandatory,
                pk.prompt,
            );
            if pk.mandatory && c.fd >= 0 {
                jhs_add_pending_mandatory_pack(c.fd, pk.uuid_bytes);
            }
        }
    }
    // Defer CB_CFG_FINISH until every pushed mandatory pack reports RP_STATUS_SUCCESSFULLY_LOADED.
    if !jhs_has_pending_mandatory_packs(c.fd) {
        java_packets::encode_finish_configuration(g_jhs_cfg_wire);
    }
    send_conn(c, g_jhs_cfg_wire);
}

fn close_pre_play_conn(c: JavaConn&, pmgr: player::Manager&) {
    if c.fd >= 0 {
        jhs_clear_pending_mandatory_packs(c.fd);
        jhs_clear_online_auth(c.fd);
        net::close(c.fd);
    }
    c.fd = -1;
    c.state = ConnState.Closed;
    c.compression_threshold = -1;
    c.login_finished_sent = false;
    c.tx_error = false;
    c.tx_buf.clear();
    c.tx_head = 0;
    c.rx_buf.clear();
    c.rx_head = 0;
    c.chunk_queue.clear();
    c.chunk_q_head = 0;
    if c.player_idx >= 0 && c.player_idx < pmgr.players.len {
        let pidx = c.player_idx;
        pmgr.players[pidx].online = false;
        player::release_skin_slot(pmgr, pidx);
        if pmgr.players[pidx].username.len > 0 {
            command::clear_online_peer_ip(pmgr.players[pidx].username);
        }
    }
    c.player_idx = -1;
    c.entity_id = 0;
}

fn send_login_disconnect_and_close(c: JavaConn&, pmgr: player::Manager&, reason_json: const u8[:]) {
    g_jhs_disc_pkt.clear();
    java_packets::encode_login_disconnect(g_jhs_disc_pkt, reason_json);
    send_conn(c, g_jhs_disc_pkt);
    close_pre_play_conn(c, pmgr);
}

fn send_incompatible_protocol_disconnect(c: JavaConn&, pmgr: player::Manager&) {
    let cur = version::current();
    g_jhs_disc_reason.clear();
    format(g_jhs_disc_reason, "{\"translate\":\"multiplayer.disconnect.incompatible\",\"with\":[\"", cur.java_builds, "\"]}");
    send_login_disconnect_and_close(c, pmgr, g_jhs_disc_reason);
}

fn jhs_clear_mj_scratch() {
    g_jhs_mj_id.clear();
    g_jhs_mj_name.clear();
    g_jhs_mj_tval.clear();
    g_jhs_mj_tsig.clear();
}

fn send_ban_disconnect(c: JavaConn&, pmgr: player::Manager&, key: const u8[:], reason: const u8[:]) {
    g_jhs_disc_reason.clear();
    if reason.len > 0 {
        g_jhs_text_buf.clear();
        append_slp_json_escaped(reason, g_jhs_text_buf);
        format(g_jhs_disc_reason, "{\"translate\":\"", key, ".reason\",\"with\":[\"", g_jhs_text_buf, "\"]}");
    } else {
        format(g_jhs_disc_reason, "{\"translate\":\"", key, "\"}");
    }
    send_login_disconnect_and_close(c, pmgr, g_jhs_disc_reason);
}

fn send_banned_login_disconnect(c: JavaConn&, pmgr: player::Manager&, uname: const u8[:]) {
    let bidx = command::find_ban_index(command::g_bans, uname);
    let reason: const u8[:] = if bidx >= 0 && bidx < command::g_bans.entries.len { command::g_bans.entries[bidx].reason } else { "" };
    send_ban_disconnect(c, pmgr, "multiplayer.disconnect.banned", reason);
}

fn send_ip_banned_login_disconnect(c: JavaConn&, pmgr: player::Manager&) {
    let bidx = command::find_ip_ban_index(command::g_ip_bans, c.peer_ip);
    let reason: const u8[:] = if bidx >= 0 && bidx < command::g_ip_bans.entries.len { command::g_ip_bans.entries[bidx].reason } else { "" };
    send_ban_disconnect(c, pmgr, "multiplayer.disconnect.banned_ip", reason);
}

fn handle_pre_play(
    s:          Server&,
    c:          JavaConn&,
    pid:        i32,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
) {
    let _ = auth::poll_skin_async_jobs();
    match c.state {
        Handshake => {
            if pid != java_packets::SB_HS_INTENTION {
                close_pre_play_conn(c, pmgr);
                return;
            }
            let proto, next_state, ok = java_packets::decode_handshake_intention(payload);
            if !ok {
                close_pre_play_conn(c, pmgr);
                return;
            }
            c.protocol_version = proto;
            if next_state == java_packets::HS_INTENT_STATUS {
                c.state = ConnState.Status;
            } else if next_state == java_packets::HS_INTENT_LOGIN {
                let _, ver_ok = version::resolve(version::Edition.Java, proto);
                if !ver_ok {
                    send_incompatible_protocol_disconnect(c, pmgr);
                    return;
                }
                c.state = ConnState.Login;
            } else if next_state == java_packets::HS_INTENT_TRANSFER {
                send_login_disconnect_and_close(c, pmgr, "{\"translate\":\"multiplayer.disconnect.transfers_disabled\"}");
            } else {
                close_pre_play_conn(c, pmgr);
            }
        },
        Status => {
            if pid == java_packets::SB_STATUS_REQUEST {
                if payload.len != 0 {
                    close_pre_play_conn(c, pmgr);
                    return;
                }
                g_jhs_json_buf.clear();
                build_slp_json(s, player::online_count(pmgr), g_jhs_json_buf);
                g_jhs_body_buf.clear();
                codec::write_string(g_jhs_body_buf, g_jhs_json_buf);
                g_jhs_pkt_buf.clear();
                codec::frame_java_packet(g_jhs_pkt_buf, java_packets::CB_STATUS_RESPONSE, g_jhs_body_buf);
                send_conn(c, g_jhs_pkt_buf);
            } else if pid == java_packets::SB_STATUS_PING {
                if payload.len != 8 {
                    close_pre_play_conn(c, pmgr);
                    return;
                }
                let ts, ok = binary::read_i64be(payload, 0);
                if ok {
                    g_jhs_body_buf.clear();
                    binary::write_i64be(g_jhs_body_buf, ts);
                    g_jhs_pkt_buf.clear();
                    codec::frame_java_packet(g_jhs_pkt_buf, java_packets::CB_STATUS_PONG, g_jhs_body_buf);
                    send_conn(c, g_jhs_pkt_buf);
                } else {
                    close_pre_play_conn(c, pmgr);
                }
            } else {
                close_pre_play_conn(c, pmgr);
            }
        },
        Login => {
            if pid == java_packets::SB_LOGIN_HELLO {
                if c.login_finished_sent || jhs_find_online_auth(c.fd) >= 0 || c.username.len > 0 {
                    close_pre_play_conn(c, pmgr);
                    return;
                }
                let uname, n1, ok = codec::read_string(payload, 0, 16);
                let tail_ok = payload.len == n1 || payload.len == n1 + 16;
                if !ok || n1 <= 0 || !tail_ok || !java_packets::is_valid_java_username(uname) {
                    send_login_disconnect_and_close(c, pmgr, "{\"text\":\"Invalid username\"}");
                    return;
                }
                if c.protocol_version != version::current().java_protocol {
                    send_incompatible_protocol_disconnect(c, pmgr);
                    return;
                }
                if command::is_banned(uname) {
                    send_banned_login_disconnect(c, pmgr, uname);
                    return;
                }
                if command::is_ip_banned(c.peer_ip) {
                    send_ip_banned_login_disconnect(c, pmgr);
                    return;
                }
                if !access::allowed(access::g_whitelist, uname) {
                    send_login_disconnect_and_close(c, pmgr, "{\"translate\":\"multiplayer.disconnect.not_whitelisted\"}");
                    return;
                }
                let cur_fd = c.fd;
                if s.max_p > 0 && !access::is_op(access::g_ops, uname) {
                    var active_others: i32 = 0;
                    for &other in s.conns {
                        if other.fd >= 0 && other.fd != cur_fd
                            && (other.state == ConnState.Play || other.state == ConnState.Configuration || other.login_finished_sent)
                            && !config::eq_ignore_case(other.username, uname) {
                            active_others++;
                        }
                    }
                    if active_others >= s.max_p {
                        send_login_disconnect_and_close(c, pmgr, "{\"translate\":\"multiplayer.disconnect.server_full\"}");
                        return;
                    }
                }
                c.username.clear();
                for i in uname.len {
                    if i < 32 { c.username.push(uname[i]); }
                }

                if s.online_mode {
                    if !jhs_ensure_rsa_keypair() {
                        send_login_disconnect_and_close(c, pmgr, "{\"text\":\"Authentication unavailable\"}");
                        return;
                    }
                    jhs_clear_online_auth(c.fd);
                    auth::random_bytes(4, g_jhs_tok_tmp);
                    if g_jhs_tok_tmp.len != 4 {
                        auth::crypto_wipe_and_clear(g_jhs_tok_tmp);
                        send_login_disconnect_and_close(c, pmgr, "{\"text\":\"Authentication unavailable\"}");
                        return;
                    }
                    var auth_st = OnlineLoginAuth { fd: c.fd, awaiting_key: true };
                    for i in 4 { auth_st.verify_token[i] = g_jhs_tok_tmp[i]; }
                    g_jhs_online_auth.push(auth_st);
                    jhs_wipe_online_auth_slot(auth_st);
                    // CB_LOGIN_HELLO (0x01, Encryption Request): server_id="", pubkey_der, verify_token(4), should_authenticate=true
                    g_jhs_body_buf.clear();
                    codec::write_string(g_jhs_body_buf, "");
                    codec::write_i32(g_jhs_body_buf, g_jhs_rsa_pub_der.len as i32);
                    g_jhs_body_buf.append(g_jhs_rsa_pub_der);
                    codec::write_i32(g_jhs_body_buf, 4);
                    g_jhs_body_buf.append(g_jhs_tok_tmp);
                    g_jhs_body_buf.push(1);
                    auth::crypto_wipe_and_clear(g_jhs_tok_tmp);
                    g_jhs_pkt_buf.clear();
                    codec::frame_java_packet(g_jhs_pkt_buf, java_packets::CB_LOGIN_HELLO, g_jhs_body_buf);
                    send_conn(c, g_jhs_pkt_buf);
                    return;
                }

                var empty_uuid: u8[16] = [0; 16];
                jhs_complete_login_spawn_and_finish(s, c, w, pmgr, drop_store, false, empty_uuid, "", "");
            } else if pid == java_packets::SB_LOGIN_KEY {
                if !s.online_mode || c.login_finished_sent || c.username.len == 0 {
                    close_pre_play_conn(c, pmgr);
                    return;
                }
                let aidx = jhs_find_online_auth(c.fd);
                if aidx < 0 || !g_jhs_online_auth[aidx].awaiting_key || !g_jhs_rsa_ready
                    || g_jhs_rsa_priv.len != JHS_RSA1024_PRIV_LEN || g_jhs_rsa_pub_der.len == 0 {
                    close_pre_play_conn(c, pmgr);
                    return;
                }
                let slen, sn, sok = codec::read_i32(payload, 0);
                if !sok || slen != JHS_RSA1024_CIPHER_LEN || sn <= 0 || sn + slen > payload.len {
                    send_login_disconnect_and_close(c, pmgr, "{\"text\":\"Invalid encryption response\"}");
                    return;
                }
                let sec_enc = payload[sn..sn + slen];
                let tpos = sn + slen;
                let tlen, tn, tok = codec::read_i32(payload, tpos);
                if !tok || tlen != JHS_RSA1024_CIPHER_LEN || tn <= 0 || tpos + tn + tlen != payload.len {
                    send_login_disconnect_and_close(c, pmgr, "{\"text\":\"Invalid encryption response\"}");
                    return;
                }
                let tok_enc = payload[tpos + tn..tpos + tn + tlen];

                auth::crypto_wipe_and_clear(g_jhs_sec_dec);
                auth::crypto_wipe_and_clear(g_jhs_tok_dec);
                let dec_sec_ok = auth::rsa1024_pkcs1_decrypt(g_jhs_rsa_priv, sec_enc, g_jhs_sec_dec);
                let dec_tok_ok = auth::rsa1024_pkcs1_decrypt(g_jhs_rsa_priv, tok_enc, g_jhs_tok_dec);
                var tok_diff: u8 = 0;
                if dec_tok_ok && g_jhs_tok_dec.len == 4 {
                    for i in 4 {
                        tok_diff = tok_diff | (g_jhs_tok_dec[i] ^ g_jhs_online_auth[aidx].verify_token[i]);
                    }
                } else {
                    tok_diff = 1;
                }
                for i in 4 {
                    g_jhs_online_auth[aidx].verify_token[i] = 0;
                }
                auth::crypto_wipe_and_clear(g_jhs_tok_dec);
                if !dec_sec_ok || g_jhs_sec_dec.len != 16 || tok_diff != 0 {
                    auth::crypto_wipe_and_clear(g_jhs_sec_dec);
                    send_login_disconnect_and_close(c, pmgr, "{\"text\":\"Failed to verify encryption key\"}");
                    return;
                }

                auth::crypto_wipe_and_clear(g_jhs_srv_hash);
                auth::mc_server_hash("", g_jhs_sec_dec, g_jhs_rsa_pub_der, g_jhs_srv_hash);

                // Java 26.3 clients enable AES-128-CFB8 immediately upon sending SB_LOGIN_KEY;
                // activate bidirectional RX + TX encryption before Mojang verification so any
                // disconnect response (including unverified_username) is transmitted encrypted.
                g_jhs_online_auth[aidx].awaiting_key = false;
                g_jhs_online_auth[aidx].rx_encrypted = true;
                for i in 16 {
                    g_jhs_online_auth[aidx].rx_key[i] = g_jhs_sec_dec[i];
                    g_jhs_online_auth[aidx].rx_iv[i] = g_jhs_sec_dec[i];
                }
                if !tx_enable_encryption(c.fd, g_jhs_sec_dec) {
                    auth::crypto_wipe_and_clear(g_jhs_sec_dec);
                    auth::crypto_wipe_and_clear(g_jhs_srv_hash);
                    close_pre_play_conn(c, pmgr);
                    return;
                }
                auth::crypto_wipe_and_clear(g_jhs_sec_dec);

                jhs_clear_mj_scratch();
                let verified = auth::verify_mojang_has_joined(c.username, g_jhs_srv_hash, g_jhs_mj_id, g_jhs_mj_name, g_jhs_mj_tval, g_jhs_mj_tsig);
                auth::crypto_wipe_and_clear(g_jhs_srv_hash);
                var mj_uuid: u8[16] = [0; 16];
                let uuid_ok = verified && jhs_parse_uuid_hex32(g_jhs_mj_id, mj_uuid);
                if !uuid_ok || !java_packets::is_valid_java_username(g_jhs_mj_name) {
                    jhs_clear_mj_scratch();
                    send_login_disconnect_and_close(c, pmgr, "{\"translate\":\"multiplayer.disconnect.unverified_username\"}");
                    return;
                }

                c.username.clear();
                for i in g_jhs_mj_name.len {
                    if i < 32 { c.username.push(g_jhs_mj_name[i]); }
                }
                if command::is_banned(c.username) {
                    jhs_clear_mj_scratch();
                    send_banned_login_disconnect(c, pmgr, c.username);
                    return;
                }
                if command::is_ip_banned(c.peer_ip) {
                    jhs_clear_mj_scratch();
                    send_ip_banned_login_disconnect(c, pmgr);
                    return;
                }
                if !access::allowed(access::g_whitelist, c.username) {
                    jhs_clear_mj_scratch();
                    send_login_disconnect_and_close(c, pmgr, "{\"translate\":\"multiplayer.disconnect.not_whitelisted\"}");
                    return;
                }
                jhs_complete_login_spawn_and_finish(s, c, w, pmgr, drop_store, true, mj_uuid, g_jhs_mj_tval, g_jhs_mj_tsig);
                jhs_clear_mj_scratch();
            } else if pid == java_packets::SB_LOGIN_ACK {
                if !c.login_finished_sent || payload.len != 0 {
                    close_pre_play_conn(c, pmgr);
                    return;
                }
                // Login Acknowledged -> Configuration: match Vanilla 26.3 exact intro sequence:
                // 1) CB_CFG_CUSTOM_PAYLOAD (minecraft:brand), 2) CB_CFG_UPDATE_ENABLED_FEATURES, 3) CB_CFG_KNOWN_PACKS
                c.state = ConnState.Configuration;
                c.last_keep_alive_id = -1;
                c.cfg_known_packs_ack = false;
                c.cfg_registries_sent = false;
                c.cfg_wait_polls = 0;
                jhs_clear_pending_mandatory_packs(c.fd);
                jhs_prune_stale_mandatory_packs(s);
                g_jhs_cfg_wire.clear();
                java_packets::encode_config_brand(g_jhs_cfg_wire, "LivingWorld");
                java_packets::encode_config_feature_flags(g_jhs_cfg_wire);
                java_packets::encode_known_packs(g_jhs_cfg_wire);
                send_conn(c, g_jhs_cfg_wire);
            } else {
                close_pre_play_conn(c, pmgr);
            }
        },
        Configuration => {
            if pid == java_packets::SB_CFG_FINISH {
                if payload.len != 0 {
                    close_pre_play_conn(c, pmgr);
                    return;
                }
                if !c.cfg_registries_sent {
                    g_jhs_disc_pkt.clear();
                    java_packets::encode_config_disconnect(g_jhs_disc_pkt, "Unexpected finish_configuration before registries");
                    send_conn(c, g_jhs_disc_pkt);
                    close_pre_play_conn(c, pmgr);
                    return;
                }
                if jhs_has_pending_mandatory_packs(c.fd) {
                    g_jhs_disc_pkt.clear();
                    java_packets::encode_config_disconnect(g_jhs_disc_pkt, "Mandatory server resource pack must finish loading before finish_configuration");
                    send_conn(c, g_jhs_disc_pkt);
                    close_pre_play_conn(c, pmgr);
                    return;
                }
                c.state = ConnState.Play;
                c.keep_alive_tick = s.tick_count;
                c.death_sent = false;
                c.pending_death_health = false;
                send_initial_play(s, c, w, pmgr, mobs, drop_store);
                g_jhs_text_buf.clear();
                format(g_jhs_text_buf, "Player ", c.username, " joined (Java protocol ", c.protocol_version, ")");
                logging::info("java", g_jhs_text_buf);
                g_jhs_text_buf.clear();
                format(g_jhs_text_buf, c.username, " joined the game");
                broadcast_system_chat_colored_except(s, c.fd, g_jhs_text_buf, "yellow");
                let _ = plugin::emit_actor(plugin::EventKind.PlayerJoin, c.username);
            } else if pid == java_packets::SB_CFG_KNOWN_PACKS {
                let _, ok = java_packets::decode_known_packs(payload);
                if ok {
                    c.cfg_known_packs_ack = true;
                    send_configuration_registries(c);
                }
            } else if pid == java_packets::SB_CFG_CUSTOM_PAYLOAD {
                let _, _ = java_packets::decode_config_custom_payload(payload);
            } else if pid == java_packets::SB_CFG_KEEP_ALIVE {
                let ka_id, ok = binary::read_i64be(payload, 0);
                if ok && payload.len == 8 && c.last_keep_alive_id >= 0 && ka_id == c.last_keep_alive_id {
                    c.keep_alive_tick = s.tick_count;
                    c.last_keep_alive_id = -1;
                } else {
                    g_jhs_disc_pkt.clear();
                    java_packets::encode_config_disconnect(g_jhs_disc_pkt, "disconnect.timeout");
                    send_conn(c, g_jhs_disc_pkt);
                    close_pre_play_conn(c, pmgr);
                }
            } else if pid == java_packets::SB_CFG_RESOURCE_PACK {
                let rp_uuid, rp_status, ok_rp = java_packets::decode_config_resource_pack_response(payload);
                if ok_rp {
                    let pidx_rp = resourcepack::find_by_uuid_bytes(resourcepack::g_packs, rp_uuid);
                    let is_mandatory = jhs_is_pending_mandatory_pack(c.fd, rp_uuid)
                        || (pidx_rp >= 0 && resourcepack::g_packs.packs[pidx_rp].mandatory);
                    let failed = rp_status == java_packets::RP_STATUS_DECLINED
                        || rp_status == java_packets::RP_STATUS_FAILED_DOWNLOAD
                        || rp_status == java_packets::RP_STATUS_INVALID_URL
                        || rp_status == java_packets::RP_STATUS_FAILED_RELOAD
                        || rp_status == java_packets::RP_STATUS_DISCARDED;
                    if failed && is_mandatory {
                        g_jhs_disc_pkt.clear();
                        java_packets::encode_config_disconnect(g_jhs_disc_pkt, "Mandatory server resource pack was declined or failed to load");
                        send_conn(c, g_jhs_disc_pkt);
                        close_pre_play_conn(c, pmgr);
                    } else if rp_status == java_packets::RP_STATUS_SUCCESSFULLY_LOADED {
                        if jhs_resolve_pending_mandatory_pack(c.fd, rp_uuid)
                            && c.cfg_registries_sent
                            && !jhs_has_pending_mandatory_packs(c.fd)
                        {
                            g_jhs_cfg_wire.clear();
                            java_packets::encode_finish_configuration(g_jhs_cfg_wire);
                            send_conn(c, g_jhs_cfg_wire);
                        }
                    }
                }
            } else if pid == java_packets::SB_CFG_PONG {
                let _, _ = binary::read_i32be(payload, 0);
            } else if pid == java_packets::SB_CFG_CLIENT_INFO {
                let _, n1, ok1 = codec::read_string(payload, 0, 32);
                if ok1 && n1 >= 0 && n1 < payload.len {
                    let vd = payload[n1] as i32;
                    if vd > 0 {
                        var max_vd = s.view_dist;
                        if max_vd < 1 { max_vd = 1; }
                        if max_vd > MAX_SERVER_VIEW_DIST { max_vd = MAX_SERVER_VIEW_DIST; }
                        c.client_view_dist = if vd > max_vd { max_vd } else { vd };
                    }
                    let _, n2, ok2 = codec::read_i32(payload, n1 + 1);
                    if ok2 {
                        let sp_off = n1 + 1 + n2 + 1;
                        if sp_off < payload.len && c.player_idx >= 0 && c.player_idx < pmgr.players.len {
                            pmgr.players[c.player_idx].skin_parts = payload[sp_off];
                            let mh, _, ok_mh = codec::read_i32(payload, sp_off + 1);
                            if ok_mh {
                                pmgr.players[c.player_idx].main_hand = if mh == 0 { 0 } else { 1 };
                            }
                        }
                    }
                }
            } else {
                close_pre_play_conn(c, pmgr);
            }
        },
        _ => {},
    }
}
