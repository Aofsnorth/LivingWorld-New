// Cross-edition player visibility, 20Hz positions, skins, equipment, and PvP combat relay.
namespace crossplay;

import std;
import core.logging;
import core.version;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.skinbridge;
import entity.player;

fn armor_sig(p: player::Player&) -> u64 {
    let b: u64 = p.inventory[36].item_id;
    let l: u64 = p.inventory[37].item_id;
    let c: u64 = p.inventory[38].item_id;
    let h: u64 = p.inventory[39].item_id;
    return b | (l << 16) | (c << 32) | (h << 48);
}

// Translate canonical player posture booleans to Java 26.3 (Protocol 777) EntityPose ID.
fn translate_player_pose_java(sneaking: bool, swimming: bool) -> i32 {
    if swimming { return java_packets::POSE_SWIMMING; }
    if sneaking { return java_packets::POSE_CROUCHING; }
    return java_packets::POSE_STANDING;
}

// Translate canonical player posture booleans to Bedrock 26.66 (Protocol 2225) BoundingBoxHeight.
fn translate_player_height_bedrock(sneaking: bool, swimming: bool) -> f32 {
    if swimming { return 0.6; }
    if sneaking { return 1.5; }
    return 1.8;
}

// Encode symmetric Java SetEntityData + Bedrock SetActorData (0x27) metadata & pose packets.
fn encode_player_metadata_crossplay(
    jout: u8[>..]&,
    bout: u8[>..]&,
    p:    player::Player&,
    tick: u64,
) {
    java_packets::encode_player_metadata(jout, p);
    bedrock_packets::encode_set_actor_data_player(
        bout,
        p.entity_id as! u64,
        p.air_supply,
        p.breathing,
        p.sneaking,
        p.sprinting,
        p.swimming,
        p.on_fire,
        tick,
    );
}

// Encode symmetric combat feedback (HurtAnimation/ActorEvent=HURT, Death=3, CriticalHit=4) for both editions.
fn encode_combat_feedback_crossplay(
    jout:      u8[>..]&,
    bout:      u8[>..]&,
    entity_id: i32,
    hurt_yaw:  f32,
    is_crit:   bool,
    is_death:  bool,
) {
    java_packets::encode_hurt_animation(jout, entity_id, hurt_yaw);
    bedrock_packets::encode_actor_event(bout, entity_id as! u64, 2, 0);
    if is_death {
        java_packets::encode_entity_event(jout, entity_id, 3);
        bedrock_packets::encode_actor_event(bout, entity_id as! u64, 3, 0);
    }
    if is_crit {
        java_packets::encode_animate_effect(jout, entity_id, 4);
        bedrock_packets::encode_animate(bout, 4, entity_id as! u64, "");
    }
}

// Synchronize cross-edition player visibility (join/leave), smooth 20Hz positions,
// and pose/metadata flags (sneaking, sprinting, swimming, on_fire):
// Java clients see Bedrock players, Bedrock clients see Java players.
fn has_java_viewer(jsrv: java_proto::Server&) -> bool {
    for c in jsrv.conns {
        if c.fd >= 0 && c.state == java_proto::ConnState.Play { return true; }
    }
    return false;
}

fn sync_player_positions(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    tick: u64,
) {
    let keepalive_sync = (tick % 20) == 0;
    let java_present = has_java_viewer(jsrv);
    for &p in pmgr.players {
        match p.edition {
            Bedrock => {
                if p.online {
                    let skip_mineskin = jsrv.skin_source == "none"
                        || (!jsrv.online_mode && jsrv.skin_source == "auto" && jsrv.port != 25565);
                    if p.skin_java_pending && skip_mineskin {
                        p.skin_java_pending = false;
                    }
                    if p.skin_java_pending && tick >= p.skin_java_next_tick && p.skin_rgba.len > 0 && p.skin_width > 0 && p.skin_height > 0 && java_present {
                        var tval: u8[>..] = [];
                        var tsig: u8[>..] = [];
                        if skinbridge::upload_mineskin_png(
                            skinbridge::g_cache,
                            p.skin_rgba,
                            p.skin_width as i32,
                            p.skin_height as i32,
                            p.skin_slim,
                            jsrv.mineskin_api_key,
                            tval,
                            tsig,
                        ) && tval.len > 0 && tval.len <= 1024 && tsig.len <= 1024 {
                            p.skin_java_pending = false;
                            p.skin_java_retries = 0;
                            p.skin_tex_val.clear();
                            for i in tval.len { p.skin_tex_val.push(tval[i]); }
                            p.skin_tex_sig.clear();
                            for i in tsig.len { p.skin_tex_sig.push(tsig[i]); }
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
                                let hs_r = if p.selected_slot < 9 { p.selected_slot } else { 0 };
                                java_packets::encode_set_equipment(jref, p.entity_id, 0, p.inventory[hs_r]);
                                java_packets::encode_set_equipment(jref, p.entity_id, 1, player::offhand_item(p));
                                java_packets::encode_set_equipment(jref, p.entity_id, 2, p.inventory[36]);
                                java_packets::encode_set_equipment(jref, p.entity_id, 3, p.inventory[37]);
                                java_packets::encode_set_equipment(jref, p.entity_id, 4, p.inventory[38]);
                                java_packets::encode_set_equipment(jref, p.entity_id, 5, p.inventory[39]);
                                java_proto::broadcast_play(jsrv, jref);
                            }
                        } else {
                            p.skin_java_retries++;
                            if p.skin_java_retries >= 3 {
                                p.skin_java_pending = false;
                                var skerr: u8[>..] = [];
                                format(skerr, "SkinBridge MineSkin upload failed for ", p.username, " after 3 attempts");
                                logging::warn("crossplay", skerr);
                            } else {
                                p.skin_java_next_tick = tick + 120;
                            }
                        }
                    }
                    if !p.java_spawned {
                        var jjoin: u8[>..] = [];
                        java_packets::encode_player_info_add(jjoin, p);
                        java_packets::encode_spawn_player_entity(jjoin, p);
                        java_packets::encode_player_metadata(jjoin, p);
                        let hs0 = if p.selected_slot < 9 { p.selected_slot } else { 0 };
                        let hst0 = p.inventory[hs0];
                        let off0 = player::offhand_item(p);
                        java_packets::encode_set_equipment(jjoin, p.entity_id, 0, hst0);
                        java_packets::encode_set_equipment(jjoin, p.entity_id, 1, off0);
                        java_packets::encode_set_equipment(jjoin, p.entity_id, 2, p.inventory[36]);
                        java_packets::encode_set_equipment(jjoin, p.entity_id, 3, p.inventory[37]);
                        java_packets::encode_set_equipment(jjoin, p.entity_id, 4, p.inventory[38]);
                        java_packets::encode_set_equipment(jjoin, p.entity_id, 5, p.inventory[39]);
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
                        let hsb = if p.selected_slot < 9 { p.selected_slot } else { 0 };
                        let hstb = p.inventory[hsb];
                        if hstb.item_id != p.last_sync_held_id || hstb.count != p.last_sync_held_cnt {
                            var jeq: u8[>..] = [];
                            java_packets::encode_set_equipment(jeq, p.entity_id, 0, hstb);
                            java_proto::broadcast_play(jsrv, jeq);
                            p.last_sync_held_id = hstb.item_id;
                            p.last_sync_held_cnt = hstb.count;
                        }
                        let offb = player::offhand_item(p);
                        if offb.item_id != p.last_sync_off_id || offb.count != p.last_sync_off_cnt {
                            var joff: u8[>..] = [];
                            java_packets::encode_set_equipment(joff, p.entity_id, 1, offb);
                            java_proto::broadcast_play(jsrv, joff);
                            p.last_sync_off_id = offb.item_id;
                            p.last_sync_off_cnt = offb.count;
                        }
                        let asig_b = armor_sig(p);
                        if asig_b != p.last_sync_armor_sig {
                            var jarm: u8[>..] = [];
                            java_packets::encode_set_equipment(jarm, p.entity_id, 2, p.inventory[36]);
                            java_packets::encode_set_equipment(jarm, p.entity_id, 3, p.inventory[37]);
                            java_packets::encode_set_equipment(jarm, p.entity_id, 4, p.inventory[38]);
                            java_packets::encode_set_equipment(jarm, p.entity_id, 5, p.inventory[39]);
                            java_proto::broadcast_play(jsrv, jarm);
                            p.last_sync_armor_sig = asig_b;
                        }
                        if p.pending_swing {
                            var jsw: u8[>..] = [];
                            java_packets::encode_entity_animation(jsw, p.entity_id, 0);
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
                    if !p.bedrock_spawned {
                        var bpl: u8[>..] = [];
                        bedrock_packets::encode_player_list_add_full(
                            bpl,
                            p.uuid,
                            p.entity_id,
                            p.username,
                            p.xuid,
                            p.playfab_id,
                            p.skin_rgba,
                            p.skin_width,
                            p.skin_height,
                            p.skin_slim,
                            p.cape_rgba,
                            p.cape_width,
                            p.cape_height,
                            p.cape_id,
                        );
                        bedrock_proto::broadcast_game_packet(bsrv, bpl);
                        var bap: u8[>..] = [];
                        bedrock_packets::encode_add_player(bap, p.uuid, p.username, p.entity_id, p.x as f32, p.y as f32, p.z as f32, p.pitch, p.yaw, p.gamemode);
                        bedrock_proto::broadcast_game_packet(bsrv, bap);
                        if p.skin_rgba.len > 0 && p.skin_width > 0 && p.skin_height > 0 {
                            var bsk: u8[>..] = [];
                            bedrock_packets::encode_player_skin_full(
                                bsk,
                                p.uuid,
                                p.entity_id,
                                p.skin_rgba,
                                p.skin_width,
                                p.skin_height,
                                p.skin_slim,
                                p.cape_rgba,
                                p.cape_width,
                                p.cape_height,
                                p.cape_id,
                            );
                            if bsk.len > 0 {
                                bedrock_proto::broadcast_game_packet(bsrv, bsk);
                            }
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
                        let hsj0 = if p.selected_slot < 9 { p.selected_slot } else { 0 };
                        let hstj0 = p.inventory[hsj0];
                        let offj0 = player::offhand_item(p);
                        var beq0: u8[>..] = [];
                        let hdmg0: i32 = if hstj0.durability > 0 { hstj0.durability } else { 0 };
                        bedrock_packets::encode_mob_equipment_damaged(beq0, p.entity_id as! u64, hstj0.item_id, hstj0.count, hdmg0, hsj0, hsj0, 0);
                        bedrock_proto::broadcast_game_packet(bsrv, beq0);
                        var boff0: u8[>..] = [];
                        let odmg0: i32 = if offj0.durability > 0 { offj0.durability } else { 0 };
                        bedrock_packets::encode_mob_equipment_damaged(boff0, p.entity_id as! u64, offj0.item_id, offj0.count, odmg0, 0, 0, 119);
                        bedrock_proto::broadcast_game_packet(bsrv, boff0);
                        var barm0: u8[>..] = [];
                        bedrock_packets::encode_mob_armour_equipment(
                            barm0,
                            p.entity_id as! u64,
                            p.inventory[39].item_id,
                            p.inventory[38].item_id,
                            p.inventory[37].item_id,
                            p.inventory[36].item_id,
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
                                (p.y + 1.62) as f32,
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
                        let hsj = if p.selected_slot < 9 { p.selected_slot } else { 0 };
                        let hstj = p.inventory[hsj];
                        if hstj.item_id != p.last_sync_held_id || hstj.count != p.last_sync_held_cnt {
                            var beq: u8[>..] = [];
                            let hdmg: i32 = if hstj.durability > 0 { hstj.durability } else { 0 };
                            bedrock_packets::encode_mob_equipment_damaged(beq, p.entity_id as! u64, hstj.item_id, hstj.count, hdmg, hsj, hsj, 0);
                            bedrock_proto::broadcast_game_packet(bsrv, beq);
                            p.last_sync_held_id = hstj.item_id;
                            p.last_sync_held_cnt = hstj.count;
                        }
                        let offj = player::offhand_item(p);
                        if offj.item_id != p.last_sync_off_id || offj.count != p.last_sync_off_cnt {
                            var boff: u8[>..] = [];
                            let odmg: i32 = if offj.durability > 0 { offj.durability } else { 0 };
                            bedrock_packets::encode_mob_equipment_damaged(boff, p.entity_id as! u64, offj.item_id, offj.count, odmg, 0, 0, 119);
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
                                p.inventory[39].item_id,
                                p.inventory[38].item_id,
                                p.inventory[37].item_id,
                                p.inventory[36].item_id,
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
                    var brem: u8[>..] = [];
                    bedrock_packets::encode_remove_actor(brem, p.entity_id);
                    bedrock_proto::broadcast_game_packet(bsrv, brem);
                    var bplr: u8[>..] = [];
                    bedrock_packets::encode_player_list_remove(bplr, p.uuid);
                    bedrock_proto::broadcast_game_packet(bsrv, bplr);
                    var blmsg: u8[>..] = [];
                    format(blmsg, "§e", p.username, " left the game");
                    var btxt: u8[>..] = [];
                    bedrock_packets::encode_text(btxt, 0, "", blmsg);
                    bedrock_proto::broadcast_game_packet(bsrv, btxt);
                    p.bedrock_spawned = false;
                }
            },
        }
    }
}

// Consume a nonlethal contact hit once. The shared simulation supplies the
// accepted damage; each adapter publishes its own feedback.
fn sync_player_contact_damage(
    jsrv:  java_proto::Server&,
    bsrv:  bedrock_proto::Server&,
    pmgr:  player::Manager&,
    idx:   i64,
    tick:  u64,
    cause: const u8[:],
) {
    java_proto::sync_player_contact_damage(jsrv, pmgr, idx, cause);
    let p .= pmgr.players[idx];
    var bhurt: u8[>..] = [];
    bedrock_packets::encode_actor_event(bhurt, p.entity_id as! u64, 2, 0);
    bedrock_proto::broadcast_game_packet(bsrv, bhurt);
    if p.edition == version::Edition.Bedrock {
        bedrock_proto::sync_player_vitals(bsrv, p, tick, false, true);
    }
    p.pending_hurt = false;
}

// Relay pending PvP hurt animations, knockback velocity, and updated health across both Java and Bedrock.
fn sync_player_combat(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    tick: u64,
) {
    for &p in pmgr.players {
        if !p.online { continue; }
        if !p.pending_kb && !p.pending_hurt && !p.pending_crit && !p.pending_shield_block { continue; }
        if p.pending_hurt {
            var jhurt: u8[>..] = [];
            java_packets::encode_hurt_animation(jhurt, p.entity_id, p.pending_hurt_yaw);
            java_proto::broadcast_play(jsrv, jhurt);
            var bhurt: u8[>..] = [];
            bedrock_packets::encode_actor_event(bhurt, p.entity_id as! u64, 2, 0);
            bedrock_proto::broadcast_game_packet(bsrv, bhurt);
            if !p.alive || p.health <= 0.0 {
                var jdie: u8[>..] = [];
                java_packets::encode_entity_event(jdie, p.entity_id, 3);
                java_proto::broadcast_play(jsrv, jdie);
                var bdie: u8[>..] = [];
                bedrock_packets::encode_actor_event(bdie, p.entity_id as! u64, 3, 0);
                bedrock_proto::broadcast_game_packet(bsrv, bdie);
            }
        }
        if p.pending_crit {
            var jcrit: u8[>..] = [];
            java_packets::encode_animate_effect(jcrit, p.entity_id, 4);
            java_proto::broadcast_play(jsrv, jcrit);
            var bcrit: u8[>..] = [];
            bedrock_packets::encode_animate(bcrit, 4, p.entity_id as! u64, "");
            bedrock_proto::broadcast_game_packet(bsrv, bcrit);
        }
        if p.pending_shield_block {
            var jblk: u8[>..] = [];
            java_packets::encode_entity_event(jblk, p.entity_id, 29);
            java_proto::broadcast_play(jsrv, jblk);
            var bblk: u8[>..] = [];
            bedrock_packets::encode_play_sound(bblk, "item.shield.block", p.x as f32, p.y as f32, p.z as f32, 1.0, 1.0);
            bedrock_proto::broadcast_game_packet(bsrv, bblk);
        }
        if p.pending_kb {
            var jkb: u8[>..] = [];
            java_packets::encode_set_entity_motion(jkb, p.entity_id, p.pending_kb_x, p.pending_kb_y, p.pending_kb_z);
            java_proto::broadcast_play(jsrv, jkb);
            var bkb: u8[>..] = [];
            bedrock_packets::encode_set_actor_motion(
                bkb,
                p.entity_id as! u64,
                p.pending_kb_x as f32,
                p.pending_kb_y as f32,
                p.pending_kb_z as f32,
                tick,
            );
            bedrock_proto::broadcast_game_packet(bsrv, bkb);
        }
        if p.pending_hurt {
            match p.edition {
                Java => {
                    java_proto::sync_player_health(jsrv, p.entity_id, p);
                },
                Bedrock => {
                    bedrock_proto::sync_player_vitals(bsrv, p, tick, false, true);
                },
            }
        }
        p.pending_kb = false;
        p.pending_hurt = false;
        p.pending_crit = false;
        p.pending_shield_block = false;
    }
}
