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
    var tval:  u8[>..] = [];
    var tsig:  u8[>..] = [];
    var srgba: u8[>..] = [];
    var crgba: u8[>..] = [];
    let sw, sh, slim, cw, ch, ok = auth::lookup_cached_skin_and_cape(
        jsrv.skin_source, pmgr.players[pidx].username, tval, tsig, srgba, crgba,
    );
    if !ok { return; }
    if tval.len <= SKIN_TEX_MAX_BYTES && tsig.len <= SKIN_TEX_MAX_BYTES {
        let _ = player::set_skin_textures(pmgr, pidx, tval, tsig);
    } else if tval.len <= SKIN_TEX_MAX_BYTES {
        let _ = player::set_skin_textures(pmgr, pidx, tval, "");
    } else if tsig.len <= SKIN_TEX_MAX_BYTES {
        let _ = player::set_skin_textures(pmgr, pidx, "", tsig);
    }
    var applied_rgba = false;
    if srgba.len > 0 && sw > 0 && sh > 0 {
        var norm_rgba: u8[>..] = [];
        if skinbridge::normalize_java_skin_rgba(srgba, sw as i32, sh as i32, norm_rgba) && norm_rgba.len == skinbridge::JAVA_SKIN_BYTES {
            applied_rgba = player::set_skin_rgba(pmgr, pidx, norm_rgba, 64, 64, slim) >= 0;
        }
    }
    if crgba.len > 0 && crgba.len <= 8192 && cw > 0 && ch > 0 {
        let _ = player::set_cape_rgba(pmgr, pidx, crgba, cw, ch, "");
    }
    let sslot = player::ensure_skin_slot(pmgr, pidx);
    if sslot >= 0 && sslot < pmgr.skins.len {
        pmgr.skins[sslot].skin_slim = slim;
    }
    if !applied_rgba { return; }
    var sklog: u8[>..] = [];
    format(sklog, "SkinBridge applied async Java skin for ", pmgr.players[pidx].username, " -> Bedrock (rgba=", sw, "x", sh, ", cape=", cw, "x", ch, ")");
    logging::info("crossplay", sklog);
    if pmgr.players[pidx].bedrock_spawned && sslot >= 0 && sslot < pmgr.skins.len {
        let p .= pmgr.players[pidx];
        let sk .= pmgr.skins[sslot];
        var bpl: u8[>..] = [];
        bedrock_packets::encode_player_list_add_full(
            bpl, p.uuid, p.entity_id, p.username, p.xuid, p.playfab_id,
            sk.skin_rgba, sk.skin_width, sk.skin_height, sk.skin_slim,
            sk.cape_rgba, sk.cape_width, sk.cape_height, sk.cape_id,
        );
        bedrock_proto::broadcast_game_packet(bsrv, bpl);
        var bsk: u8[>..] = [];
        bedrock_packets::encode_player_skin_full(
            bsk, p.uuid, p.entity_id,
            sk.skin_rgba, sk.skin_width, sk.skin_height, sk.skin_slim,
            sk.cape_rgba, sk.cape_width, sk.cape_height, sk.cape_id,
        );
        if bsk.len > 0 { bedrock_proto::broadcast_game_packet(bsrv, bsk); }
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
                            var tval:    u8[>..] = [];
                            var tsig:    u8[>..] = [];
                            var got_tex: bool    = false;
                            var failed:  bool    = false;
                            if pmgr.skins[sslot].skin_java_job_id > 0 {
                                let pst = skinbridge::poll_mineskin_png_async(
                                    skinbridge::g_cache,
                                    pmgr.skins[sslot].skin_java_job_id,
                                    pmgr.skins[sslot].skin_java_sha,
                                    tval,
                                    tsig,
                                );
                                if pst == skinbridge::MINESKIN_ASYNC_OK {
                                    pmgr.skins[sslot].skin_java_job_id = 0;
                                    got_tex = tval.len > 0 && tval.len <= SKIN_TEX_MAX_BYTES && tsig.len <= SKIN_TEX_MAX_BYTES;
                                    if !got_tex { failed = true; }
                                } else if pst == skinbridge::MINESKIN_ASYNC_ERR {
                                    pmgr.skins[sslot].skin_java_job_id = 0;
                                    failed = true;
                                }
                            } else if tick >= pmgr.skins[sslot].skin_java_next_tick && pmgr.skins[sslot].skin_rgba.len > 0 && pmgr.skins[sslot].skin_width > 0 && pmgr.skins[sslot].skin_height > 0 {
                                var sha_buf: u8[>..] = [];
                                let cached, jid = skinbridge::start_mineskin_png_async(
                                    skinbridge::g_cache,
                                    pmgr.skins[sslot].skin_rgba,
                                    pmgr.skins[sslot].skin_width as i32,
                                    pmgr.skins[sslot].skin_height as i32,
                                    pmgr.skins[sslot].skin_slim,
                                    jsrv.mineskin_api_key,
                                    sha_buf,
                                    tval,
                                    tsig,
                                );
                                if cached && tval.len > 0 && tval.len <= SKIN_TEX_MAX_BYTES && tsig.len <= SKIN_TEX_MAX_BYTES {
                                    got_tex = true;
                                } else if jid > 0 {
                                    pmgr.skins[sslot].skin_java_job_id = jid;
                                    pmgr.skins[sslot].skin_java_sha.clear();
                                    let slen = if sha_buf.len < 64 { sha_buf.len } else { 64 };
                                    for si in slen { pmgr.skins[sslot].skin_java_sha.push(sha_buf[si]); }
                                } else {
                                    failed = true;
                                }
                            }
                            if got_tex {
                                pmgr.skins[sslot].skin_java_pending = false;
                                pmgr.skins[sslot].skin_java_retries = 0;
                                pmgr.skins[sslot].skin_tex_val.clear();
                                for i in tval.len { pmgr.skins[sslot].skin_tex_val.push(tval[i]); }
                                pmgr.skins[sslot].skin_tex_sig.clear();
                                for i in tsig.len { pmgr.skins[sslot].skin_tex_sig.push(tsig[i]); }
                                var sklog: u8[>..] = [];
                                format(sklog, "SkinBridge uploaded Bedrock skin for ", p.username, " -> Java (val=", tval.len, ", sig=", tsig.len, ")");
                                logging::info("crossplay", sklog);
                                if p.java_spawned {
                                    var jref: u8[>..] = [];
                                    java_packets::encode_remove_entity(jref, p.entity_id);
                                    java_packets::encode_player_info_remove(jref, p.uuid);
                                    java_packets::encode_player_info_add(jref, p);
                                    java_packets::encode_spawn_player_entity(jref, p);
                                    java_packets::encode_player_metadata(jref, p);
                                    java_packets::encode_rotate_head(jref, p.entity_id, p.yaw);
                                    encode_java_player_equipment(jref, p);
                                    java_proto::broadcast_play(jsrv, jref);
                                }
                            } else if failed {
                                pmgr.skins[sslot].skin_java_retries++;
                                if pmgr.skins[sslot].skin_java_retries >= SKIN_UPLOAD_MAX_RETRIES {
                                    pmgr.skins[sslot].skin_java_pending = false;
                                    var skerr: u8[>..] = [];
                                    format(skerr, "SkinBridge MineSkin upload failed for ", p.username, " after 3 attempts");
                                    logging::warn("crossplay", skerr);
                                } else {
                                    pmgr.skins[sslot].skin_java_next_tick = tick + SKIN_UPLOAD_RETRY_TICKS;
                                }
                            }
                        }
                    }
                    if !p.java_spawned {
                        var jjoin: u8[>..] = [];
                        java_packets::encode_player_info_add(jjoin, p);
                        java_packets::encode_spawn_player_entity(jjoin, p);
                        java_packets::encode_player_metadata(jjoin, p);
                        let hs0 = if p.selected_slot < HOTBAR_SLOTS { p.selected_slot } else { 0 };
                        let hst0 = p.inventory[hs0];
                        let off0 = player::offhand_item(p);
                        encode_java_player_equipment(jjoin, p);
                        java_proto::broadcast_play(jsrv, jjoin);
                        var jmsg: u8[>..] = [];
                        format(jmsg, p.username, " joined the game");
                        java_proto::broadcast_system_chat_colored(jsrv, jmsg, "yellow");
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
                        let moved = p.x != p.last_sync_x || p.y != p.last_sync_y || p.z != p.last_sync_z;
                        let rotated = p.yaw != p.last_sync_yaw || p.pitch != p.last_sync_pitch || p.on_ground != p.last_sync_ground;
                        if moved || keepalive_sync {
                            var jmv: u8[>..] = [];
                            java_packets::encode_entity_position_sync(jmv, p.entity_id, p.x, p.y, p.z, p.yaw, p.pitch, p.on_ground);
                            java_packets::encode_rotate_head(jmv, p.entity_id, p.yaw);
                            java_proto::broadcast_play(jsrv, jmv);
                        } else if rotated {
                            var jrot: u8[>..] = [];
                            java_packets::encode_move_entity_rot(jrot, p.entity_id, p.yaw, p.pitch, p.on_ground);
                            java_packets::encode_rotate_head(jrot, p.entity_id, p.yaw);
                            java_proto::broadcast_play(jsrv, jrot);
                        }
                        if moved || rotated {
                            p.last_sync_x = p.x;
                            p.last_sync_y = p.y;
                            p.last_sync_z = p.z;
                            p.last_sync_yaw = p.yaw;
                            p.last_sync_pitch = p.pitch;
                            p.last_sync_ground = p.on_ground;
                        }
                        if p.meta_dirty {
                            var jmeta: u8[>..] = [];
                            java_packets::encode_player_metadata(jmeta, p);
                            java_proto::broadcast_play(jsrv, jmeta);
                            p.meta_dirty = false;
                        }
                        let hsb = if p.selected_slot < HOTBAR_SLOTS { p.selected_slot } else { 0 };
                        let hstb = p.inventory[hsb];
                        if hstb.item_id != p.last_sync_held_id || hstb.count != p.last_sync_held_cnt {
                            var jeq: u8[>..] = [];
                            java_packets::encode_set_equipment(jeq, p.entity_id, JAVA_EQUIP_MAINHAND, hstb);
                            java_proto::broadcast_play(jsrv, jeq);
                            p.last_sync_held_id = hstb.item_id;
                            p.last_sync_held_cnt = hstb.count;
                        }
                        let offb = player::offhand_item(p);
                        if offb.item_id != p.last_sync_off_id || offb.count != p.last_sync_off_cnt {
                            var joff: u8[>..] = [];
                            java_packets::encode_set_equipment(joff, p.entity_id, JAVA_EQUIP_OFFHAND, offb);
                            java_proto::broadcast_play(jsrv, joff);
                            p.last_sync_off_id = offb.item_id;
                            p.last_sync_off_cnt = offb.count;
                        }
                        let asig_b = armor_sig(p);
                        if asig_b != p.last_sync_armor_sig {
                            var jarm: u8[>..] = [];
                            java_packets::encode_set_equipment(jarm, p.entity_id, JAVA_EQUIP_BOOTS, p.inventory[ARMOR_SLOT_BOOTS]);
                            java_packets::encode_set_equipment(jarm, p.entity_id, JAVA_EQUIP_LEGGINGS, p.inventory[ARMOR_SLOT_LEGGINGS]);
                            java_packets::encode_set_equipment(jarm, p.entity_id, JAVA_EQUIP_CHESTPLATE, p.inventory[ARMOR_SLOT_CHESTPLATE]);
                            java_packets::encode_set_equipment(jarm, p.entity_id, JAVA_EQUIP_HELMET, p.inventory[ARMOR_SLOT_HELMET]);
                            java_proto::broadcast_play(jsrv, jarm);
                            p.last_sync_armor_sig = asig_b;
                        }
                        if p.pending_swing {
                            var jsw: u8[>..] = [];
                            java_packets::encode_entity_animation(jsw, p.entity_id, JAVA_ANIMATE_SWING_MAIN);
                            java_proto::broadcast_play(jsrv, jsw);
                            p.pending_swing = false;
                        }
                    }
                } else if p.java_spawned {
                    var jrem: u8[>..] = [];
                    java_packets::encode_remove_entity(jrem, p.entity_id);
                    java_packets::encode_player_info_remove(jrem, p.uuid);
                    java_proto::broadcast_play(jsrv, jrem);
                    var lmsg: u8[>..] = [];
                    format(lmsg, p.username, " left the game");
                    java_proto::broadcast_system_chat_colored(jsrv, lmsg, "yellow");
                    p.java_spawned = false;
                }
            },
            Java => {
                if p.online {
                    if !bedrock_present { continue; }
                    if !p.bedrock_spawned {
                        let sslot = p.skin_slot;
                        var bpl: u8[>..] = [];
                        if sslot >= 0 && sslot < pmgr.skins.len {
                            bedrock_packets::encode_player_list_add_full(bpl, p.uuid, p.entity_id, p.username, p.xuid, p.playfab_id, pmgr.skins[sslot].skin_rgba, pmgr.skins[sslot].skin_width, pmgr.skins[sslot].skin_height, pmgr.skins[sslot].skin_slim, pmgr.skins[sslot].cape_rgba, pmgr.skins[sslot].cape_width, pmgr.skins[sslot].cape_height, pmgr.skins[sslot].cape_id);
                        } else {
                            bedrock_packets::encode_player_list_add_full(bpl, p.uuid, p.entity_id, p.username, p.xuid, p.playfab_id, "", 0, 0, false, "", 0, 0, "");
                        }
                        bedrock_proto::broadcast_game_packet(bsrv, bpl);
                        var bap: u8[>..] = [];
                        bedrock_packets::encode_add_player(bap, p.uuid, p.username, p.entity_id, p.x as f32, p.y as f32, p.z as f32, p.pitch, p.yaw, p.gamemode);
                        bedrock_proto::broadcast_game_packet(bsrv, bap);
                        if sslot >= 0 && sslot < pmgr.skins.len && pmgr.skins[sslot].skin_rgba.len > 0 && pmgr.skins[sslot].skin_width > 0 && pmgr.skins[sslot].skin_height > 0 {
                            var bsk: u8[>..] = [];
                            bedrock_packets::encode_player_skin_full(bsk, p.uuid, p.entity_id, pmgr.skins[sslot].skin_rgba, pmgr.skins[sslot].skin_width, pmgr.skins[sslot].skin_height, pmgr.skins[sslot].skin_slim, pmgr.skins[sslot].cape_rgba, pmgr.skins[sslot].cape_width, pmgr.skins[sslot].cape_height, pmgr.skins[sslot].cape_id);
                            if bsk.len > 0 { bedrock_proto::broadcast_game_packet(bsrv, bsk); }
                        }
                        var bad: u8[>..] = [];
                        bedrock_packets::encode_set_actor_data_player(
                            bad,
                            p.entity_id as! u64,
                            p.air_supply,
                            p.breathing,
                            p.sneaking,
                            p.sprinting,
                            p.swimming,
                            p.on_fire,
                            tick,
                        );
                        bedrock_proto::broadcast_game_packet(bsrv, bad);
                        let hsj0 = if p.selected_slot < HOTBAR_SLOTS { p.selected_slot } else { 0 };
                        let hstj0 = p.inventory[hsj0];
                        let offj0 = player::offhand_item(p);
                        var beq0: u8[>..] = [];
                        let hdmg0: i32 = if hstj0.durability > 0 { hstj0.durability } else { 0 };
                        bedrock_packets::encode_mob_equipment_damaged(beq0, p.entity_id as! u64, hstj0.item_id, hstj0.count, hdmg0, hsj0, hsj0, BEDROCK_WINDOW_MAINHAND);
                        bedrock_proto::broadcast_game_packet(bsrv, beq0);
                        var boff0: u8[>..] = [];
                        let odmg0: i32 = if offj0.durability > 0 { offj0.durability } else { 0 };
                        bedrock_packets::encode_mob_equipment_damaged(boff0, p.entity_id as! u64, offj0.item_id, offj0.count, odmg0, 0, 0, BEDROCK_WINDOW_OFFHAND);
                        bedrock_proto::broadcast_game_packet(bsrv, boff0);
                        var barm0: u8[>..] = [];
                        bedrock_packets::encode_mob_armour_equipment(
                            barm0,
                            p.entity_id as! u64,
                            p.inventory[ARMOR_SLOT_HELMET].item_id,
                            p.inventory[ARMOR_SLOT_CHESTPLATE].item_id,
                            p.inventory[ARMOR_SLOT_LEGGINGS].item_id,
                            p.inventory[ARMOR_SLOT_BOOTS].item_id,
                        );
                        bedrock_proto::broadcast_game_packet(bsrv, barm0);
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
                        let changed = p.x != p.last_sync_x
                            || p.y != p.last_sync_y
                            || p.z != p.last_sync_z
                            || p.yaw != p.last_sync_yaw
                            || p.pitch != p.last_sync_pitch
                            || p.on_ground != p.last_sync_ground;
                        if changed || keepalive_sync {
                            var bmv: u8[>..] = [];
                            bedrock_packets::encode_move_player_tick(
                                bmv,
                                p.entity_id as! u64,
                                p.x as f32,
                                (p.y + BEDROCK_EYE_HEIGHT) as f32,
                                p.z as f32,
                                p.pitch,
                                p.yaw,
                                p.on_ground,
                                tick,
                            );
                            bedrock_proto::broadcast_game_packet(bsrv, bmv);
                            p.last_sync_x = p.x;
                            p.last_sync_y = p.y;
                            p.last_sync_z = p.z;
                            p.last_sync_yaw = p.yaw;
                            p.last_sync_pitch = p.pitch;
                            p.last_sync_ground = p.on_ground;
                        }
                        if p.meta_dirty {
                            var bad: u8[>..] = [];
                            bedrock_packets::encode_set_actor_data_player(
                                bad,
                                p.entity_id as! u64,
                                p.air_supply,
                                p.breathing,
                                p.sneaking,
                                p.sprinting,
                                p.swimming,
                                p.on_fire,
                                tick,
                            );
                            bedrock_proto::broadcast_game_packet(bsrv, bad);
                            p.meta_dirty = false;
                        }
                        let hsj = if p.selected_slot < HOTBAR_SLOTS { p.selected_slot } else { 0 };
                        let hstj = p.inventory[hsj];
                        if hstj.item_id != p.last_sync_held_id || hstj.count != p.last_sync_held_cnt {
                            var beq: u8[>..] = [];
                            let hdmg: i32 = if hstj.durability > 0 { hstj.durability } else { 0 };
                            bedrock_packets::encode_mob_equipment_damaged(beq, p.entity_id as! u64, hstj.item_id, hstj.count, hdmg, hsj, hsj, BEDROCK_WINDOW_MAINHAND);
                            bedrock_proto::broadcast_game_packet(bsrv, beq);
                            p.last_sync_held_id = hstj.item_id;
                            p.last_sync_held_cnt = hstj.count;
                        }
                        let offj = player::offhand_item(p);
                        if offj.item_id != p.last_sync_off_id || offj.count != p.last_sync_off_cnt {
                            var boff: u8[>..] = [];
                            let odmg: i32 = if offj.durability > 0 { offj.durability } else { 0 };
                            bedrock_packets::encode_mob_equipment_damaged(boff, p.entity_id as! u64, offj.item_id, offj.count, odmg, 0, 0, BEDROCK_WINDOW_OFFHAND);
                            bedrock_proto::broadcast_game_packet(bsrv, boff);
                            p.last_sync_off_id = offj.item_id;
                            p.last_sync_off_cnt = offj.count;
                        }
                        let asig_j = armor_sig(p);
                        if asig_j != p.last_sync_armor_sig {
                            var barm: u8[>..] = [];
                            bedrock_packets::encode_mob_armour_equipment(
                                barm,
                                p.entity_id as! u64,
                                p.inventory[ARMOR_SLOT_HELMET].item_id,
                                p.inventory[ARMOR_SLOT_CHESTPLATE].item_id,
                                p.inventory[ARMOR_SLOT_LEGGINGS].item_id,
                                p.inventory[ARMOR_SLOT_BOOTS].item_id,
                            );
                            bedrock_proto::broadcast_game_packet(bsrv, barm);
                            p.last_sync_armor_sig = asig_j;
                        }
                        if p.pending_swing {
                            var bsw: u8[>..] = [];
                            bedrock_packets::encode_animate(bsw, bedrock_packets::ANIMATE_SWING_ARM, p.entity_id as! u64, "attack");
                            bedrock_proto::broadcast_game_packet(bsrv, bsw);
                            p.pending_swing = false;
                        }
                    }
                } else if p.bedrock_spawned {
                    if bedrock_present {
                        var brem: u8[>..] = [];
                        bedrock_packets::encode_remove_actor(brem, p.entity_id);
                        bedrock_proto::broadcast_game_packet(bsrv, brem);
                        var bplr: u8[>..] = [];
                        bedrock_packets::encode_player_list_remove(bplr, p.uuid);
                        bedrock_proto::broadcast_game_packet(bsrv, bplr);
                        var blmsg: u8[>..] = [];
                        format(blmsg, "§e", p.username, " left the game");
                        var btxt: u8[>..] = [];
                        bedrock_packets::encode_text(btxt, bedrock_packets::TEXT_MESSAGE_ONLY, "", blmsg);
                        bedrock_proto::broadcast_game_packet(bsrv, btxt);
                    }
                    p.bedrock_spawned = false;
                }
            },
        }
    }
}
