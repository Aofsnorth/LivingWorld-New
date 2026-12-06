// Cross-edition player visibility, 20Hz positions, skins, and equipment relay.
//
// Invariants:
// - Relays Bedrock players to Java clients (`p.java_spawned`) and Java players to Bedrock clients,
//   bounding MineSkin uploads to `SKIN_UPLOAD_MAX_RETRIES` (3) and `SKIN_TEX_MAX_BYTES`.
// - `encode_java_player_equipment` clamps `selected_slot` to `[0, HOTBAR_SLOTS)` before indexing.
namespace crossplay;

import std;
import core.auth;
import core.logging;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.skinbridge;
import protocol.crossplay.common;
import protocol.crossplay.players_combat;
import entity.player;

// Module-level non-aliasing scratch buffers for crossplay player sync and skin relay.
var g_cp_plr_skin_tval: u8[>..] = [];
var g_cp_plr_skin_tsig: u8[>..] = [];
var g_cp_plr_skin_rgba: u8[>..] = [];
var g_cp_plr_cape_rgba: u8[>..] = [];
var g_cp_plr_skin_norm: u8[>..] = [];
var g_cp_plr_skin_sha:  u8[>..] = [];
var g_cp_plr_skin_pkt:  u8[>..] = [];
var g_cp_plr_java_pkt:  u8[>..] = [];
var g_cp_plr_bedr_pkt:  u8[>..] = [];
var g_cp_plr_msg_buf:   u8[>..] = [];

fn encode_java_player_equipment(out: u8[>..]&, p: player::Player&) {
    let hs = if p.selected_slot < HOTBAR_SLOTS { p.selected_slot } else { 0 };
    java_packets::encode_set_equipment(out, p.entity_id, JAVA_EQUIP_MAINHAND, p.inventory[hs]);
    java_packets::encode_set_equipment(out, p.entity_id, JAVA_EQUIP_OFFHAND, player::offhand_item(p));
    java_packets::encode_set_equipment(out, p.entity_id, JAVA_EQUIP_BOOTS, p.inventory[ARMOR_SLOT_BOOTS]);
    java_packets::encode_set_equipment(out, p.entity_id, JAVA_EQUIP_LEGGINGS, p.inventory[ARMOR_SLOT_LEGGINGS]);
    java_packets::encode_set_equipment(out, p.entity_id, JAVA_EQUIP_CHESTPLATE, p.inventory[ARMOR_SLOT_CHESTPLATE]);
    java_packets::encode_set_equipment(out, p.entity_id, JAVA_EQUIP_HELMET, p.inventory[ARMOR_SLOT_HELMET]);
}

fn try_apply_pending_java_skin(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    pidx: i64,
) {
    let sslot0 = pmgr.players[pidx].skin_slot;
    if sslot0 >= 0 && sslot0 < pmgr.skins.len && pmgr.skins[sslot0].skin_rgba.len > 0 { return; }
    g_cp_plr_skin_tval.clear();
    g_cp_plr_skin_tsig.clear();
    g_cp_plr_skin_rgba.clear();
    g_cp_plr_cape_rgba.clear();
    let sw, sh, slim, cw, ch, ok = auth::lookup_cached_skin_and_cape(
        jsrv.skin_source, pmgr.players[pidx].username, g_cp_plr_skin_tval, g_cp_plr_skin_tsig, g_cp_plr_skin_rgba, g_cp_plr_cape_rgba,
    );
    if !ok { return; }
    if g_cp_plr_skin_tval.len <= SKIN_TEX_MAX_BYTES && g_cp_plr_skin_tsig.len <= SKIN_TEX_MAX_BYTES {
        let _ = player::set_skin_textures(pmgr, pidx, g_cp_plr_skin_tval, g_cp_plr_skin_tsig);
    } else if g_cp_plr_skin_tval.len <= SKIN_TEX_MAX_BYTES {
        let _ = player::set_skin_textures(pmgr, pidx, g_cp_plr_skin_tval, "");
    } else if g_cp_plr_skin_tsig.len <= SKIN_TEX_MAX_BYTES {
        let _ = player::set_skin_textures(pmgr, pidx, "", g_cp_plr_skin_tsig);
    }
    var applied_rgba = false;
    if g_cp_plr_skin_rgba.len > 0 && sw > 0 && sh > 0 {
        g_cp_plr_skin_norm.clear();
        if skinbridge::normalize_java_skin_rgba(g_cp_plr_skin_rgba, sw as i32, sh as i32, g_cp_plr_skin_norm) && g_cp_plr_skin_norm.len == skinbridge::JAVA_SKIN_BYTES {
            applied_rgba = player::set_skin_rgba(pmgr, pidx, g_cp_plr_skin_norm, 64, 64, slim) >= 0;
        }
    }
    if g_cp_plr_cape_rgba.len > 0 && g_cp_plr_cape_rgba.len <= 8192 && cw > 0 && ch > 0 {
        let _ = player::set_cape_rgba(pmgr, pidx, g_cp_plr_cape_rgba, cw, ch, "");
    }
    let sslot = player::ensure_skin_slot(pmgr, pidx);
    if sslot >= 0 && sslot < pmgr.skins.len {
        pmgr.skins[sslot].skin_slim = slim;
    }
    if !applied_rgba { return; }
    g_cp_plr_msg_buf.clear();
    format(g_cp_plr_msg_buf, "SkinBridge applied async Java skin for ", pmgr.players[pidx].username, " -> Bedrock (rgba=", sw, "x", sh, ", cape=", cw, "x", ch, ")");
    logging::info("crossplay", g_cp_plr_msg_buf);
    if pmgr.players[pidx].bedrock_spawned && sslot >= 0 && sslot < pmgr.skins.len {
        let p .= pmgr.players[pidx];
        let sk .= pmgr.skins[sslot];
        g_cp_plr_skin_pkt.clear();
        bedrock_packets::encode_player_list_add_full(
            g_cp_plr_skin_pkt, p.uuid, p.entity_id, p.username, p.xuid, p.playfab_id,
            sk.skin_rgba, sk.skin_width, sk.skin_height, sk.skin_slim,
            sk.cape_rgba, sk.cape_width, sk.cape_height, sk.cape_id,
        );
        bedrock_proto::broadcast_game_packet(bsrv, g_cp_plr_skin_pkt);
        g_cp_plr_skin_pkt.clear();
        bedrock_packets::encode_player_skin_full(
            g_cp_plr_skin_pkt, p.uuid, p.entity_id,
            sk.skin_rgba, sk.skin_width, sk.skin_height, sk.skin_slim,
            sk.cape_rgba, sk.cape_width, sk.cape_height, sk.cape_id,
        );
        if g_cp_plr_skin_pkt.len > 0 { bedrock_proto::broadcast_game_packet(bsrv, g_cp_plr_skin_pkt); }
    }
}

// Synchronize cross-edition player visibility (join/leave), smooth 20Hz positions,
// and pose/metadata flags (sneaking, sprinting, swimming, on_fire):
// Java clients see Bedrock players, Bedrock clients see Java players.
fn sync_player_positions(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    tick: u64,
) {
    let keepalive_sync = (tick % POSITION_KEEPALIVE_TICKS) == 0;
    let java_present = has_active_java(jsrv);
    let bedrock_present = has_active_bedrock(bsrv);
    let skip_java_skin = jsrv.skin_source == "none" || jsrv.skin_source == "off"
        || (!jsrv.online_mode && jsrv.skin_source == "auto" && jsrv.port != JAVA_DEFAULT_PORT);
    if !skip_java_skin {
        var polled_java_skins = false;
        for pi in pmgr.players.len {
            if !pmgr.players[pi].online { continue; }
            match pmgr.players[pi].edition {
                Java => {
                    if !polled_java_skins {
                        let _ = auth::poll_skin_async_jobs();
                        polled_java_skins = true;
                    }
                    try_apply_pending_java_skin(jsrv, bsrv, pmgr, pi);
                },
                _ => {},
            }
        }
    }
    for &p in pmgr.players {
        let pdim = p.dim;
        match p.edition {
            Bedrock => {
                if p.online {
                    let sslot = p.skin_slot;
                    if sslot >= 0 && sslot < pmgr.skins.len {
                        let skip_mineskin = jsrv.skin_source == "none" || jsrv.skin_source == "off"
                            || (!jsrv.online_mode && jsrv.skin_source == "auto" && jsrv.port != JAVA_DEFAULT_PORT);
                        if pmgr.skins[sslot].skin_java_pending && skip_mineskin {
                            pmgr.skins[sslot].skin_java_pending = false;
                            pmgr.skins[sslot].skin_java_job_id = 0;
                        }
                        if pmgr.skins[sslot].skin_java_pending && java_present {
                            g_cp_plr_skin_tval.clear();
                            g_cp_plr_skin_tsig.clear();
                            var got_tex: bool = false;
                            var failed:  bool = false;
                            if pmgr.skins[sslot].skin_java_job_id > 0 {
                                let pst = skinbridge::poll_mineskin_png_async(
                                    skinbridge::g_cache,
                                    pmgr.skins[sslot].skin_java_job_id,
                                    pmgr.skins[sslot].skin_java_sha,
                                    g_cp_plr_skin_tval,
                                    g_cp_plr_skin_tsig,
                                );
                                if pst == skinbridge::MINESKIN_ASYNC_OK {
                                    pmgr.skins[sslot].skin_java_job_id = 0;
                                    got_tex = g_cp_plr_skin_tval.len > 0 && g_cp_plr_skin_tval.len <= SKIN_TEX_MAX_BYTES && g_cp_plr_skin_tsig.len <= SKIN_TEX_MAX_BYTES;
                                    if !got_tex { failed = true; }
                                } else if pst == skinbridge::MINESKIN_ASYNC_ERR {
                                    pmgr.skins[sslot].skin_java_job_id = 0;
                                    failed = true;
                                }
                            } else if tick >= pmgr.skins[sslot].skin_java_next_tick && pmgr.skins[sslot].skin_rgba.len > 0 && pmgr.skins[sslot].skin_width > 0 && pmgr.skins[sslot].skin_height > 0 {
                                g_cp_plr_skin_sha.clear();
                                let cached, jid = skinbridge::start_mineskin_png_async(
                                    skinbridge::g_cache,
                                    pmgr.skins[sslot].skin_rgba,
                                    pmgr.skins[sslot].skin_width as i32,
                                    pmgr.skins[sslot].skin_height as i32,
                                    pmgr.skins[sslot].skin_slim,
                                    jsrv.mineskin_api_key,
                                    g_cp_plr_skin_sha,
                                    g_cp_plr_skin_tval,
                                    g_cp_plr_skin_tsig,
                                );
                                if cached && g_cp_plr_skin_tval.len > 0 && g_cp_plr_skin_tval.len <= SKIN_TEX_MAX_BYTES && g_cp_plr_skin_tsig.len <= SKIN_TEX_MAX_BYTES {
                                    got_tex = true;
                                } else if jid > 0 {
                                    pmgr.skins[sslot].skin_java_job_id = jid;
                                    pmgr.skins[sslot].skin_java_sha.clear();
                                    let slen = if g_cp_plr_skin_sha.len < 64 { g_cp_plr_skin_sha.len } else { 64 };
                                    for si in slen { pmgr.skins[sslot].skin_java_sha.push(g_cp_plr_skin_sha[si]); }
                                } else {
                                    failed = true;
                                }
                            }
                            if got_tex {
                                pmgr.skins[sslot].skin_java_pending = false;
                                pmgr.skins[sslot].skin_java_retries = 0;
                                pmgr.skins[sslot].skin_tex_val.clear();
                                for i in g_cp_plr_skin_tval.len { pmgr.skins[sslot].skin_tex_val.push(g_cp_plr_skin_tval[i]); }
                                pmgr.skins[sslot].skin_tex_sig.clear();
                                for i in g_cp_plr_skin_tsig.len { pmgr.skins[sslot].skin_tex_sig.push(g_cp_plr_skin_tsig[i]); }
                                g_cp_plr_msg_buf.clear();
                                format(g_cp_plr_msg_buf, "SkinBridge uploaded Bedrock skin for ", p.username, " -> Java (val=", g_cp_plr_skin_tval.len, ", sig=", g_cp_plr_skin_tsig.len, ")");
                                logging::info("crossplay", g_cp_plr_msg_buf);
                                if p.java_spawned {
                                    g_cp_plr_java_pkt.clear();
                                    java_packets::encode_remove_entity(g_cp_plr_java_pkt, p.entity_id);
                                    java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_cp_plr_java_pkt);
                                    g_cp_plr_java_pkt.clear();
                                    java_packets::encode_player_info_remove(g_cp_plr_java_pkt, p.uuid);
                                    java_packets::encode_player_info_add_with_skin(
                                        g_cp_plr_java_pkt,
                                        p,
                                        pmgr.skins[sslot].skin_tex_val,
                                        pmgr.skins[sslot].skin_tex_sig,
                                    );
                                    java_proto::broadcast_play(jsrv, g_cp_plr_java_pkt);
                                    g_cp_plr_java_pkt.clear();
                                    java_packets::encode_spawn_player_entity(g_cp_plr_java_pkt, p);
                                    java_packets::encode_player_metadata(g_cp_plr_java_pkt, p);
                                    java_packets::encode_rotate_head(g_cp_plr_java_pkt, p.entity_id, p.yaw);
                                    encode_java_player_equipment(g_cp_plr_java_pkt, p);
                                    java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_cp_plr_java_pkt);
                                }
                            } else if failed {
                                pmgr.skins[sslot].skin_java_retries++;
                                if pmgr.skins[sslot].skin_java_retries >= SKIN_UPLOAD_MAX_RETRIES {
                                    pmgr.skins[sslot].skin_java_pending = false;
                                    g_cp_plr_msg_buf.clear();
                                    format(g_cp_plr_msg_buf, "SkinBridge MineSkin upload failed for ", p.username, " after 3 attempts");
                                    logging::warn("crossplay", g_cp_plr_msg_buf);
                                } else {
                                    pmgr.skins[sslot].skin_java_next_tick = tick + SKIN_UPLOAD_RETRY_TICKS;
                                }
                            }
                        }
                    }
                    if !p.java_spawned {
                        if !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) || !is_finite(p.yaw) || !is_finite(p.pitch) {
                            continue;
                        }
                        g_cp_plr_java_pkt.clear();
                        if sslot >= 0 && sslot < pmgr.skins.len {
                            java_packets::encode_player_info_add_with_skin(
                                g_cp_plr_java_pkt,
                                p,
                                pmgr.skins[sslot].skin_tex_val,
                                pmgr.skins[sslot].skin_tex_sig,
                            );
                        } else {
                            java_packets::encode_player_info_add(g_cp_plr_java_pkt, p);
                        }
                        java_proto::broadcast_play(jsrv, g_cp_plr_java_pkt);
                        g_cp_plr_java_pkt.clear();
                        java_packets::encode_spawn_player_entity(g_cp_plr_java_pkt, p);
                        java_packets::encode_player_metadata(g_cp_plr_java_pkt, p);
                        let hs0 = if p.selected_slot < HOTBAR_SLOTS { p.selected_slot } else { 0 };
                        let hst0 = p.inventory[hs0];
                        let off0 = player::offhand_item(p);
                        encode_java_player_equipment(g_cp_plr_java_pkt, p);
                        java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_cp_plr_java_pkt);
                        g_cp_plr_msg_buf.clear();
                        format(g_cp_plr_msg_buf, p.username, " joined the game");
                        java_proto::broadcast_system_chat_colored(jsrv, g_cp_plr_msg_buf, "yellow");
                        p.java_spawned = true;
                        p.meta_dirty = false;
                        p.last_sync_held_id = hst0.item_id;
                        p.last_sync_held_cnt = hst0.count;
                        p.last_sync_off_id = off0.item_id;
                        p.last_sync_off_cnt = off0.count;
                        p.last_sync_armor_sig = armor_sig(p);
                        p.last_sync_x = p.x;
                        p.last_sync_y = p.y;
                        p.last_sync_z = p.z;
                        p.last_sync_yaw = p.yaw;
                        p.last_sync_pitch = p.pitch;
                        p.last_sync_ground = p.on_ground;
                    } else {
                        if is_finite(p.x) && is_finite(p.y) && is_finite(p.z) && is_finite(p.yaw) && is_finite(p.pitch) {
                            let moved = p.x != p.last_sync_x || p.y != p.last_sync_y || p.z != p.last_sync_z;
                            let rotated = p.yaw != p.last_sync_yaw || p.pitch != p.last_sync_pitch || p.on_ground != p.last_sync_ground;
                            if moved || keepalive_sync {
                                g_cp_plr_java_pkt.clear();
                                java_packets::encode_entity_position_sync(g_cp_plr_java_pkt, p.entity_id, p.x, p.y, p.z, p.yaw, p.pitch, p.on_ground);
                                java_packets::encode_rotate_head(g_cp_plr_java_pkt, p.entity_id, p.yaw);
                                java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_cp_plr_java_pkt);
                            } else if rotated {
                                g_cp_plr_java_pkt.clear();
                                java_packets::encode_move_entity_rot(g_cp_plr_java_pkt, p.entity_id, p.yaw, p.pitch, p.on_ground);
                                java_packets::encode_rotate_head(g_cp_plr_java_pkt, p.entity_id, p.yaw);
                                java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_cp_plr_java_pkt);
                            }
                            if moved || rotated {
                                p.last_sync_x = p.x;
                                p.last_sync_y = p.y;
                                p.last_sync_z = p.z;
                                p.last_sync_yaw = p.yaw;
                                p.last_sync_pitch = p.pitch;
                                p.last_sync_ground = p.on_ground;
                            }
                        }
                        if p.meta_dirty {
                            g_cp_plr_java_pkt.clear();
                            java_packets::encode_player_metadata(g_cp_plr_java_pkt, p);
                            java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_cp_plr_java_pkt);
                            p.meta_dirty = false;
                        }
                        let hsb = if p.selected_slot < HOTBAR_SLOTS { p.selected_slot } else { 0 };
                        let hstb = p.inventory[hsb];
                        if hstb.item_id != p.last_sync_held_id || hstb.count != p.last_sync_held_cnt {
                            g_cp_plr_java_pkt.clear();
                            java_packets::encode_set_equipment(g_cp_plr_java_pkt, p.entity_id, JAVA_EQUIP_MAINHAND, hstb);
                            java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_cp_plr_java_pkt);
                            p.last_sync_held_id = hstb.item_id;
                            p.last_sync_held_cnt = hstb.count;
                        }
                        let offb = player::offhand_item(p);
                        if offb.item_id != p.last_sync_off_id || offb.count != p.last_sync_off_cnt {
                            g_cp_plr_java_pkt.clear();
                            java_packets::encode_set_equipment(g_cp_plr_java_pkt, p.entity_id, JAVA_EQUIP_OFFHAND, offb);
                            java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_cp_plr_java_pkt);
                            p.last_sync_off_id = offb.item_id;
                            p.last_sync_off_cnt = offb.count;
                        }
                        let asig_b = armor_sig(p);
                        if asig_b != p.last_sync_armor_sig {
                            g_cp_plr_java_pkt.clear();
                            java_packets::encode_set_equipment(g_cp_plr_java_pkt, p.entity_id, JAVA_EQUIP_BOOTS, p.inventory[ARMOR_SLOT_BOOTS]);
                            java_packets::encode_set_equipment(g_cp_plr_java_pkt, p.entity_id, JAVA_EQUIP_LEGGINGS, p.inventory[ARMOR_SLOT_LEGGINGS]);
                            java_packets::encode_set_equipment(g_cp_plr_java_pkt, p.entity_id, JAVA_EQUIP_CHESTPLATE, p.inventory[ARMOR_SLOT_CHESTPLATE]);
                            java_packets::encode_set_equipment(g_cp_plr_java_pkt, p.entity_id, JAVA_EQUIP_HELMET, p.inventory[ARMOR_SLOT_HELMET]);
                            java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_cp_plr_java_pkt);
                            p.last_sync_armor_sig = asig_b;
                        }
                        if p.pending_swing {
                            g_cp_plr_java_pkt.clear();
                            java_packets::encode_entity_animation(g_cp_plr_java_pkt, p.entity_id, JAVA_ANIMATE_SWING_MAIN);
                            java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_cp_plr_java_pkt);
                            p.pending_swing = false;
                        }
                    }
                } else if p.java_spawned {
                    g_cp_plr_java_pkt.clear();
                    java_packets::encode_remove_entity(g_cp_plr_java_pkt, p.entity_id);
                    java_proto::broadcast_play_dim(jsrv, pmgr, pdim, g_cp_plr_java_pkt);
                    g_cp_plr_java_pkt.clear();
                    java_packets::encode_player_info_remove(g_cp_plr_java_pkt, p.uuid);
                    java_proto::broadcast_play(jsrv, g_cp_plr_java_pkt);
                    g_cp_plr_msg_buf.clear();
                    format(g_cp_plr_msg_buf, p.username, " left the game");
                    java_proto::broadcast_system_chat_colored(jsrv, g_cp_plr_msg_buf, "yellow");
                    p.java_spawned = false;
                }
            },
            Java => {
                if p.online {
                    if !bedrock_present { continue; }
                    if !p.bedrock_spawned {
                        if !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) || !is_finite(p.yaw) || !is_finite(p.pitch) {
                            continue;
                        }
                        let sslot = p.skin_slot;
                        g_cp_plr_skin_pkt.clear();
                        if sslot >= 0 && sslot < pmgr.skins.len {
                            bedrock_packets::encode_player_list_add_full(g_cp_plr_skin_pkt, p.uuid, p.entity_id, p.username, p.xuid, p.playfab_id, pmgr.skins[sslot].skin_rgba, pmgr.skins[sslot].skin_width, pmgr.skins[sslot].skin_height, pmgr.skins[sslot].skin_slim, pmgr.skins[sslot].cape_rgba, pmgr.skins[sslot].cape_width, pmgr.skins[sslot].cape_height, pmgr.skins[sslot].cape_id);
                        } else {
                            bedrock_packets::encode_player_list_add_full(g_cp_plr_skin_pkt, p.uuid, p.entity_id, p.username, p.xuid, p.playfab_id, "", 0, 0, false, "", 0, 0, "");
                        }
                        bedrock_proto::broadcast_game_packet(bsrv, g_cp_plr_skin_pkt);
                        g_cp_plr_bedr_pkt.clear();
                        bedrock_packets::encode_add_player(g_cp_plr_bedr_pkt, p.uuid, p.username, p.entity_id, p.x as f32, p.y as f32, p.z as f32, p.pitch, p.yaw, p.gamemode);
                        bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_cp_plr_bedr_pkt);
                        if sslot >= 0 && sslot < pmgr.skins.len && pmgr.skins[sslot].skin_rgba.len > 0 && pmgr.skins[sslot].skin_width > 0 && pmgr.skins[sslot].skin_height > 0 {
                            g_cp_plr_skin_pkt.clear();
                            bedrock_packets::encode_player_skin_full(g_cp_plr_skin_pkt, p.uuid, p.entity_id, pmgr.skins[sslot].skin_rgba, pmgr.skins[sslot].skin_width, pmgr.skins[sslot].skin_height, pmgr.skins[sslot].skin_slim, pmgr.skins[sslot].cape_rgba, pmgr.skins[sslot].cape_width, pmgr.skins[sslot].cape_height, pmgr.skins[sslot].cape_id);
                            if g_cp_plr_skin_pkt.len > 0 { bedrock_proto::broadcast_game_packet(bsrv, g_cp_plr_skin_pkt); }
                        }
                        g_cp_plr_bedr_pkt.clear();
                        bedrock_packets::encode_set_actor_data_player(
                            g_cp_plr_bedr_pkt,
                            p.entity_id as! u64,
                            p.air_supply,
                            p.breathing,
                            p.sneaking,
                            p.sprinting,
                            p.swimming,
                            p.on_fire,
                            tick,
                        );
                        bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_cp_plr_bedr_pkt);
                        let hsj0 = if p.selected_slot < HOTBAR_SLOTS { p.selected_slot } else { 0 };
                        let hstj0 = p.inventory[hsj0];
                        let offj0 = player::offhand_item(p);
                        g_cp_plr_bedr_pkt.clear();
                        let hdmg0: i32 = if hstj0.durability > 0 { hstj0.durability } else { 0 };
                        bedrock_packets::encode_mob_equipment_damaged(g_cp_plr_bedr_pkt, p.entity_id as! u64, hstj0.item_id, hstj0.count, hdmg0, hsj0, hsj0, BEDROCK_WINDOW_MAINHAND);
                        bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_cp_plr_bedr_pkt);
                        g_cp_plr_bedr_pkt.clear();
                        let odmg0: i32 = if offj0.durability > 0 { offj0.durability } else { 0 };
                        bedrock_packets::encode_mob_equipment_damaged(g_cp_plr_bedr_pkt, p.entity_id as! u64, offj0.item_id, offj0.count, odmg0, 0, 0, BEDROCK_WINDOW_OFFHAND);
                        bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_cp_plr_bedr_pkt);
                        g_cp_plr_bedr_pkt.clear();
                        bedrock_packets::encode_mob_armour_equipment(
                            g_cp_plr_bedr_pkt,
                            p.entity_id as! u64,
                            p.inventory[ARMOR_SLOT_HELMET].item_id,
                            p.inventory[ARMOR_SLOT_CHESTPLATE].item_id,
                            p.inventory[ARMOR_SLOT_LEGGINGS].item_id,
                            p.inventory[ARMOR_SLOT_BOOTS].item_id,
                        );
                        bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_cp_plr_bedr_pkt);
                        g_cp_plr_msg_buf.clear();
                        format(g_cp_plr_msg_buf, "§e", p.username, " joined the game");
                        g_cp_plr_bedr_pkt.clear();
                        bedrock_packets::encode_text(g_cp_plr_bedr_pkt, bedrock_packets::TEXT_MESSAGE_ONLY, "", g_cp_plr_msg_buf);
                        bedrock_proto::broadcast_game_packet(bsrv, g_cp_plr_bedr_pkt);
                        p.bedrock_spawned = true;
                        p.meta_dirty = false;
                        p.last_sync_held_id = hstj0.item_id;
                        p.last_sync_held_cnt = hstj0.count;
                        p.last_sync_off_id = offj0.item_id;
                        p.last_sync_off_cnt = offj0.count;
                        p.last_sync_armor_sig = armor_sig(p);
                        p.last_sync_x = p.x;
                        p.last_sync_y = p.y;
                        p.last_sync_z = p.z;
                        p.last_sync_yaw = p.yaw;
                        p.last_sync_pitch = p.pitch;
                        p.last_sync_ground = p.on_ground;
                    } else {
                        if is_finite(p.x) && is_finite(p.y) && is_finite(p.z) && is_finite(p.yaw) && is_finite(p.pitch) {
                            let changed = p.x != p.last_sync_x
                                || p.y != p.last_sync_y
                                || p.z != p.last_sync_z
                                || p.yaw != p.last_sync_yaw
                                || p.pitch != p.last_sync_pitch
                                || p.on_ground != p.last_sync_ground;
                            if changed || keepalive_sync {
                                g_cp_plr_bedr_pkt.clear();
                                bedrock_packets::encode_move_player_tick(
                                    g_cp_plr_bedr_pkt,
                                    p.entity_id as! u64,
                                    p.x as f32,
                                    (p.y + BEDROCK_EYE_HEIGHT) as f32,
                                    p.z as f32,
                                    p.pitch,
                                    p.yaw,
                                    p.on_ground,
                                    tick,
                                );
                                bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_cp_plr_bedr_pkt);
                                p.last_sync_x = p.x;
                                p.last_sync_y = p.y;
                                p.last_sync_z = p.z;
                                p.last_sync_yaw = p.yaw;
                                p.last_sync_pitch = p.pitch;
                                p.last_sync_ground = p.on_ground;
                            }
                        }
                        if p.meta_dirty {
                            g_cp_plr_bedr_pkt.clear();
                            bedrock_packets::encode_set_actor_data_player(
                                g_cp_plr_bedr_pkt,
                                p.entity_id as! u64,
                                p.air_supply,
                                p.breathing,
                                p.sneaking,
                                p.sprinting,
                                p.swimming,
                                p.on_fire,
                                tick,
                            );
                            bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_cp_plr_bedr_pkt);
                            p.meta_dirty = false;
                        }
                        let hsj = if p.selected_slot < HOTBAR_SLOTS { p.selected_slot } else { 0 };
                        let hstj = p.inventory[hsj];
                        if hstj.item_id != p.last_sync_held_id || hstj.count != p.last_sync_held_cnt {
                            g_cp_plr_bedr_pkt.clear();
                            let hdmg: i32 = if hstj.durability > 0 { hstj.durability } else { 0 };
                            bedrock_packets::encode_mob_equipment_damaged(g_cp_plr_bedr_pkt, p.entity_id as! u64, hstj.item_id, hstj.count, hdmg, hsj, hsj, BEDROCK_WINDOW_MAINHAND);
                            bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_cp_plr_bedr_pkt);
                            p.last_sync_held_id = hstj.item_id;
                            p.last_sync_held_cnt = hstj.count;
                        }
                        let offj = player::offhand_item(p);
                        if offj.item_id != p.last_sync_off_id || offj.count != p.last_sync_off_cnt {
                            g_cp_plr_bedr_pkt.clear();
                            let odmg: i32 = if offj.durability > 0 { offj.durability } else { 0 };
                            bedrock_packets::encode_mob_equipment_damaged(g_cp_plr_bedr_pkt, p.entity_id as! u64, offj.item_id, offj.count, odmg, 0, 0, BEDROCK_WINDOW_OFFHAND);
                            bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_cp_plr_bedr_pkt);
                            p.last_sync_off_id = offj.item_id;
                            p.last_sync_off_cnt = offj.count;
                        }
                        let asig_j = armor_sig(p);
                        if asig_j != p.last_sync_armor_sig {
                            g_cp_plr_bedr_pkt.clear();
                            bedrock_packets::encode_mob_armour_equipment(
                                g_cp_plr_bedr_pkt,
                                p.entity_id as! u64,
                                p.inventory[ARMOR_SLOT_HELMET].item_id,
                                p.inventory[ARMOR_SLOT_CHESTPLATE].item_id,
                                p.inventory[ARMOR_SLOT_LEGGINGS].item_id,
                                p.inventory[ARMOR_SLOT_BOOTS].item_id,
                            );
                            bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_cp_plr_bedr_pkt);
                            p.last_sync_armor_sig = asig_j;
                        }
                        if p.pending_swing {
                            g_cp_plr_bedr_pkt.clear();
                            bedrock_packets::encode_animate(g_cp_plr_bedr_pkt, bedrock_packets::ANIMATE_SWING_ARM, p.entity_id as! u64, "attack");
                            bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_cp_plr_bedr_pkt);
                            p.pending_swing = false;
                        }
                    }
                } else if p.bedrock_spawned {
                    if bedrock_present {
                        g_cp_plr_bedr_pkt.clear();
                        bedrock_packets::encode_remove_actor(g_cp_plr_bedr_pkt, p.entity_id);
                        bedrock_proto::broadcast_game_packet_dim(bsrv, pdim, g_cp_plr_bedr_pkt);
                        g_cp_plr_bedr_pkt.clear();
                        bedrock_packets::encode_player_list_remove(g_cp_plr_bedr_pkt, p.uuid);
                        bedrock_proto::broadcast_game_packet(bsrv, g_cp_plr_bedr_pkt);
                        g_cp_plr_msg_buf.clear();
                        format(g_cp_plr_msg_buf, "§e", p.username, " left the game");
                        g_cp_plr_bedr_pkt.clear();
                        bedrock_packets::encode_text(g_cp_plr_bedr_pkt, bedrock_packets::TEXT_MESSAGE_ONLY, "", g_cp_plr_msg_buf);
                        bedrock_proto::broadcast_game_packet(bsrv, g_cp_plr_bedr_pkt);
                    }
                    p.bedrock_spawned = false;
                }
            },
        }
    }
}
