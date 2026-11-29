// Java Edition Play-state chat, commands, combat, item use, respawn, and action dispatcher.
namespace java_proto;

import std;
import math;
import binary;
import core.net;
import core.logging;
import gameplay.item;
import gameplay.combat;
import gameplay.loot;
import entity.drops;
import gameplay.permission;
import command.command;
import gameplay.container;
import gameplay.experience;
import gameplay.anticheat;
import plugin.plugin;
import world.world;
import world.hunger;
import world.weather;
import entity.player;
import entity.mob;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.play_world_place;
import protocol.java.play_actions_slots;
import protocol.java.play_actions_containers;

fn handle_play_actions(
    s:          Server&,
    c:          JavaConn&,
    pid:        i32,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if pid == java_packets::SB_PLAY_CONTAINER_CLOSE {
        handle_container_close(c, pmgr, drop_store);
    } else if pid == java_packets::SB_PLAY_CONTAINER_BTN_CLICK {
        handle_container_btn_click(c, payload, w, pmgr);
    } else if pid == java_packets::SB_PLAY_CONTAINER_CLICK {
        handle_container_click(c, payload, w, pmgr, drop_store, containers);
    } else if pid == java_packets::SB_PLAY_SET_CREATIVE_SLOT {
        handle_set_creative_slot(c, payload, pmgr, drop_store);
    } else if pid == java_packets::SB_PLAY_CHAT_MSG {
        let msg, _, ok = codec::read_string(payload, 0, 256);
        if ok && msg.len > 0 {
            if !plugin::emit_message(plugin::EventKind.Chat, c.username, msg) { return; }
            var line: u8[>..] = [];
            format(line, "<", c.username, "> ", msg);
            logging::info("chat", line);
            broadcast_system_chat(s, line);
            if s.pending_chats.len < 16 {
                var relay = JavaChatRelay {};
                let n = if line.len < 160 { line.len } else { 160 };
                for i in n { relay.text.push(line[i]); }
                s.pending_chats.push(relay);
            }
        }
    } else if pid == java_packets::SB_PLAY_CHAT_CMD || pid == java_packets::SB_PLAY_CHAT_CMD_SIGNED {
        let cmd_str, _, ok = codec::read_string(payload, 0, 256);
        if ok && cmd_str.len > 0 {
            if !plugin::emit_message(plugin::EventKind.PlayerCommand, c.username, cmd_str) { return; }
            var cl: u8[>..] = [];
            format(cl, c.username, " issued command: /", cmd_str);
            logging::info("java", cl);
            let prev_gm = pmgr.players[c.player_idx].gamemode;
            let prev_x = pmgr.players[c.player_idx].x;
            let prev_y = pmgr.players[c.player_idx].y;
            let prev_z = pmgr.players[c.player_idx].z;
            let prev_time = w.daytime;
            let prev_rain = w.weather_state.rain_level;
            let res = command::dispatch(c.username, false, cmd_str, w, pmgr, perms);
            if res.output.len > 0 {
                var reply: u8[>..] = [];
                java_packets::encode_system_chat(reply, res.output, false);
                send_conn(c, reply);
            }
            if cmd_str.len >= 4 && cmd_str[..4] == "give" {
                sync_hotbar(c, pmgr.players[c.player_idx]);
            }
            // Sync live gamemode, teleport, time, and weather changes to clients
            if pmgr.players[c.player_idx].gamemode != prev_gm {
                let ngm = pmgr.players[c.player_idx].gamemode;
                var gm_pkt: u8[>..] = [];
                java_packets::encode_game_event(gm_pkt, 3, ngm);
                java_packets::encode_player_abilities(gm_pkt, ngm);
                send_conn(c, gm_pkt);
            }
            if pmgr.players[c.player_idx].x != prev_x || pmgr.players[c.player_idx].y != prev_y || pmgr.players[c.player_idx].z != prev_z {
                let p = pmgr.players[c.player_idx];
                player::mark_server_teleport(pmgr.players[c.player_idx], p.x, p.y, p.z, 1000000000);
                var tp_pkt: u8[>..] = [];
                java_packets::encode_sync_player_pos(tp_pkt, p.x, p.y, p.z, p.yaw, p.pitch, 2);
                send_conn(c, tp_pkt);
                let ncx = world::floor_div16(floor(p.x) as i32);
                let ncz = world::floor_div16(floor(p.z) as i32);
                c.last_cx = ncx;
                c.last_cz = ncz;
                update_chunk_window(s, c, ncx, ncz);
                pump_chunk_queue(c, w, 9);
            }
            if w.daytime != prev_time {
                var tpkt: u8[>..] = [];
                java_packets::encode_update_time(tpkt, w.age, w.daytime, w.day_night_cycle && !w.always_day);
                broadcast_play(s, tpkt);
            }
            if w.weather_state.rain_level != prev_rain || cmd_str.len >= 7 && cmd_str[..7] == "weather" {
                let raining = w.weather_state.phase != weather::Phase.Clear;
                let thund = w.weather_state.phase == weather::Phase.Thunder;
                broadcast_weather(s, raining, thund);
                w.weather_changed = true;
            }
            if res.ok {
                match res.action {
                    SummonMob => {
                        let _ = mob::spawn_by_name(mobs, res.target_name, res.fx, res.fy, res.fz);
                    },
                    SetBlock => {
                        if w.block_changes.len > 0 {
                            for bc in w.block_changes {
                                if bc.dim == world::DIM_OVERWORLD {
                                    broadcast_block_update(s, bc.x, bc.y, bc.z, bc.new_state);
                                }
                            }
                            w.block_changes.clear();
                        } else {
                            broadcast_block_update(s, res.x1, res.y1, res.z1, res.block_id);
                        }
                        trigger_redstone_and_tnt(s, w, pmgr, res.x1, res.y1, res.z1);
                    },
                    FillRegion => {
                        for bc in w.block_changes {
                            if bc.dim == world::DIM_OVERWORLD {
                                broadcast_block_update(s, bc.x, bc.y, bc.z, bc.new_state);
                            }
                        }
                        w.block_changes.clear();
                    },
                    BroadcastChat => {
                        broadcast_system_chat(s, res.extra_text);
                        if s.pending_chats.len < 16 {
                            var relay = JavaChatRelay {};
                            let n = if res.extra_text.len < 160 { res.extra_text.len } else { 160 };
                            for i in n { relay.text.push(res.extra_text[i]); }
                            s.pending_chats.push(relay);
                        }
                    },
                    PrivateMessage => {
                        let tidx = player::find_by_name(pmgr, res.target_name);
                        if tidx >= 0 && pmgr.players[tidx].online {
                            let tp = pmgr.players[tidx];
                            match tp.edition {
                                Java => {
                                    var pm_pkt: u8[>..] = [];
                                    java_packets::encode_system_chat(pm_pkt, res.extra_text, false);
                                    for &tc in s.conns {
                                        if tc.fd >= 0 && tc.entity_id == tp.entity_id {
                                            send_conn(tc, pm_pkt);
                                            break;
                                        }
                                    }
                                },
                                Bedrock => {
                                    if s.pending_chats.len < 16 {
                                        var relay = JavaChatRelay { target_entity_id: tp.entity_id };
                                        let n = if res.extra_text.len < 160 { res.extra_text.len } else { 160 };
                                        for i in n { relay.text.push(res.extra_text[i]); }
                                        s.pending_chats.push(relay);
                                    }
                                },
                            }
                        }
                    },
                    XpChange => {
                        let xp_p = pmgr.players[c.player_idx];
                        var xp_pkt: u8[>..] = [];
                        java_packets::encode_set_experience(xp_pkt, xp_p.xp_state.progress, xp_p.xp_state.level, xp_p.xp_state.total_xp);
                        send_conn(c, xp_pkt);
                    },
                    KickPlayer => {
                        let _ = kick_player(s, pmgr, res.target_name, res.extra_text);
                    },
                    TickChange => {
                        var tick_pkt: u8[>..] = [];
                        java_packets::encode_ticking_state(tick_pkt, w.tick_rate, w.tick_frozen);
                        java_packets::encode_ticking_step(tick_pkt, w.tick_step_remaining);
                        java_packets::encode_update_time(tick_pkt, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
                        broadcast_play(s, tick_pkt);
                        w.tick_state_dirty = false;
                    },
                    _ => {},
                }
            }
            if res.request_stop {
                net::request_stop();
            }
        }
    } else if pid == java_packets::SB_PLAY_ATTACK {
        let target_id, _, ok = codec::read_i32(payload, 0);
        if ok {
            let p_atk = pmgr.players[c.player_idx];
            if p_atk.health <= 0.0 || p_atk.gamemode == 3 { return; }
            let atk_slot = p_atk.selected_slot as i64;
            let held = p_atk.inventory[atk_slot];
            let held_id = if !item::is_empty(held) { held.item_id } else { item::ITEM_AIR };
            let base_dmg = combat::weapon_damage(held_id);
            let is_crit = combat::is_critical_hit(
                p_atk.fall_distance > 0.0,
                p_atk.on_ground,
                p_atk.sprinting,
                false,
            );
            let final_dmg = if is_crit { combat::critical(base_dmg) } else { base_dmg };
            let kb = combat::knockback_vector(p_atk.yaw, p_atk.sprinting, 0);
            let atk_exempt = p_atk.gamemode == 1 || p_atk.ac_profile.exempt;

            let midx = mob::find_by_entity_id(mobs, target_id);
            if midx >= 0 {
                let m = mobs.mobs[midx];
                if !anticheat::check_player_attack(p_atk.username, p_atk.x, p_atk.y, p_atk.z, p_atk.yaw, p_atk.pitch, m.x, m.y + 0.9, m.z, atk_exempt) {
                    return;
                }
                if !plugin::emit_attack(p_atk.username, "mob", final_dmg as f32) {
                    return;
                }
                if pmgr.players[c.player_idx].gamemode != 1 {
                    hunger::exhaust_attack(pmgr.players[c.player_idx].hunger_state);
                }
                if pmgr.players[c.player_idx].sprinting {
                    pmgr.players[c.player_idx].sprinting = false;
                    pmgr.players[c.player_idx].meta_dirty = true;
                }
                let _, dealt, killed = mob::damage_mob_by_attacker(mobs, midx, p_atk.entity_id, final_dmg as f32, kb.x, kb.z);
                if dealt {
                    var hurt: u8[>..] = [];
                    java_packets::encode_hurt_animation(hurt, target_id, 0.0);
                    if is_crit {
                        java_packets::encode_animate_effect(hurt, target_id, 4);
                    }
                    broadcast_play(s, hurt);
                    if killed {
                        var mdrops: item::ItemStack[>..] = [];
                        let xp = loot::eval_mob_loot_all(mob::kind_to_id(mobs.mobs[midx].kind), w.rng_state, mdrops);
                        for ds in mdrops {
                            if !item::is_empty(ds) {
                                let _ = drops::spawn(drop_store, mobs.mobs[midx].x, mobs.mobs[midx].y + 0.5, mobs.mobs[midx].z, ds);
                            }
                        }
                        if xp > 0 {
                            pmgr.players[c.player_idx].xp_state = experience::add_points(pmgr.players[c.player_idx].xp_state, xp);
                            let xs = pmgr.players[c.player_idx].xp_state;
                            var xpkt: u8[>..] = [];
                            java_packets::encode_set_experience(xpkt, xs.progress, xs.level, xs.total_xp);
                            send_conn(c, xpkt);
                        }
                    }
                    if combat::is_sword_item(held_id) {
                        let sw_dmg = combat::sweep_damage(base_dmg);
                        if sw_dmg > 0.0 {
                            let cx = m.x;
                            let cy = m.y;
                            let cz = m.z;
                            for si in mobs.mobs.len {
                                if si == midx || !mobs.mobs[si].alive { continue; }
                                let dy = mobs.mobs[si].y - cy;
                                if dy > 1.0 || dy < -1.0 { continue; }
                                let sdx = mobs.mobs[si].x - cx;
                                let sdz = mobs.mobs[si].z - cz;
                                if sdx * sdx + sdz * sdz > 1.0 { continue; }
                                let _, sdealt, skilled = mob::damage_mob_by_attacker(mobs, si, p_atk.entity_id, sw_dmg as f32, 0.0, 0.0);
                                if sdealt {
                                    var shurt: u8[>..] = [];
                                    java_packets::encode_hurt_animation(shurt, mobs.mobs[si].entity_id, 0.0);
                                    broadcast_play(s, shurt);
                                    if skilled {
                                        var sdrops: item::ItemStack[>..] = [];
                                        let sxp = loot::eval_mob_loot_all(mob::kind_to_id(mobs.mobs[si].kind), w.rng_state, sdrops);
                                        for ds in sdrops {
                                            if !item::is_empty(ds) {
                                                let _ = drops::spawn(drop_store, mobs.mobs[si].x, mobs.mobs[si].y + 0.5, mobs.mobs[si].z, ds);
                                            }
                                        }
                                        if sxp > 0 {
                                            pmgr.players[c.player_idx].xp_state = experience::add_points(pmgr.players[c.player_idx].xp_state, sxp);
                                            let xs = pmgr.players[c.player_idx].xp_state;
                                            var xpkt: u8[>..] = [];
                                            java_packets::encode_set_experience(xpkt, xs.progress, xs.level, xs.total_xp);
                                            send_conn(c, xpkt);
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                // PvP against another online player (Java or Bedrock) with vanilla knockback
                for ti in pmgr.players.len {
                    if ti != c.player_idx && pmgr.players[ti].online && pmgr.players[ti].entity_id == target_id {
                        let vt = pmgr.players[ti];
                        if !anticheat::check_player_attack(p_atk.username, p_atk.x, p_atk.y, p_atk.z, p_atk.yaw, p_atk.pitch, vt.x, vt.y + 1.0, vt.z, atk_exempt) {
                            break;
                        }
                        if !plugin::emit_attack(p_atk.username, vt.username, final_dmg as f32) {
                            break;
                        }
                        if pmgr.players[c.player_idx].gamemode != 1 {
                            hunger::exhaust_attack(pmgr.players[c.player_idx].hunger_state);
                        }
                        if pmgr.players[c.player_idx].sprinting {
                            pmgr.players[c.player_idx].sprinting = false;
                            pmgr.players[c.player_idx].meta_dirty = true;
                        }
                        player::record_damage_cause(pmgr.players[ti], "player", p_atk.username);
                        let dealt, _ = player::apply_melee_damage(pmgr.players[ti], base_dmg, is_crit, held_id);
                        if dealt > 0.0 {
                            pmgr.players[ti].pending_kb = true;
                            pmgr.players[ti].pending_kb_x = kb.x;
                            pmgr.players[ti].pending_kb_y = kb.y;
                            pmgr.players[ti].pending_kb_z = kb.z;
                            pmgr.players[ti].pending_hurt = true;
                            pmgr.players[ti].pending_hurt_yaw = pmgr.players[c.player_idx].yaw;
                            if is_crit { pmgr.players[ti].pending_crit = true; }
                            sync_player_health(s, target_id, pmgr.players[ti]);
                        }
                        break;
                    }
                }
            }
        }
    } else if pid == java_packets::SB_PLAY_USE_ITEM {
        let slot = pmgr.players[c.player_idx].selected_slot as i64;
        if try_use_java_bucket(s, c, slot, false, 0, 0, 0, 1, w, pmgr, drop_store) {
            return;
        }
        let held = pmgr.players[c.player_idx].inventory[slot];
        if !item::is_empty(held) {
            let pr = item::props(held.item_id);
            let always = item::always_edible(held.item_id);
            if pr.food_points > 0 && (pmgr.players[c.player_idx].hunger_state.food < 20 || always || pmgr.players[c.player_idx].gamemode == 1) {
                hunger::eat(pmgr.players[c.player_idx].hunger_state, pr.food_points, pr.food_saturation);
                if held.item_id == item::id_by_name("golden_apple") || held.item_id == item::id_by_name("enchanted_golden_apple") {
                    let _ = player::apply_effect(pmgr.players[c.player_idx], player::EFFECT_REGENERATION, 1, 100);
                }
                if pmgr.players[c.player_idx].gamemode != 1 {
                    if pmgr.players[c.player_idx].inventory[slot].count <= 1 {
                        pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
                    } else {
                        pmgr.players[c.player_idx].inventory[slot].count--;
                    }
                    sync_hotbar(c, pmgr.players[c.player_idx]);
                }
                var hpkt: u8[>..] = [];
                let p = pmgr.players[c.player_idx];
                java_packets::encode_set_health(hpkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
                send_conn(c, hpkt);
            }
        }
    } else if pid == java_packets::SB_PLAY_PUNCH {
        pmgr.players[c.player_idx].pending_swing = true;
        var anim: u8[>..] = [];
        java_packets::encode_entity_animation(anim, pmgr.players[c.player_idx].entity_id, 0);
        broadcast_play_except(s, c.fd, anim);
    } else if pid == java_packets::SB_PLAY_CLIENT_CMD {
        let action, _, ok = codec::read_i32(payload, 0);
        if ok && action == 0 && !pmgr.players[c.player_idx].alive {
            let sx, sy, sz = world::find_safe_spawn(w);
            player::respawn_at_spawn_or_bed(pmgr.players[c.player_idx], sx + 0.5, sy, sz + 0.5);
            let p = pmgr.players[c.player_idx];
            let scx = world::floor_div16(floor(p.x) as i32);
            let scz = world::floor_div16(floor(p.z) as i32);
            c.last_cx = scx;
            c.last_cz = scz;
            c.loaded_chunks.clear();
            var rpkt: u8[>..] = [];
            java_packets::encode_respawn(rpkt, w.seed, p.gamemode as u8, 0);
            java_packets::encode_player_abilities(rpkt, p.gamemode);
            java_packets::encode_sync_player_pos(rpkt, p.x, p.y, p.z, p.yaw, p.pitch, 3);
            java_packets::encode_set_health(rpkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
            java_packets::encode_set_experience(rpkt, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
            send_conn(c, rpkt);
            update_chunk_window(s, c, scx, scz);
            pump_chunk_queue(c, w, 9);
        }
    } else if pid == java_packets::SB_PLAY_SET_HELD {
        let slot, ok = binary::read_i16be(payload, 0);
        if ok && slot >= 0 && slot < 9 {
            pmgr.players[c.player_idx].selected_slot = slot as u8;
            var eq: u8[>..] = [];
            java_packets::encode_set_equipment(eq, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[slot as i64]);
            broadcast_play_except(s, c.fd, eq);
        }
    } else if pid == java_packets::SB_PLAY_KEEP_ALIVE {
        c.keep_alive_tick = s.tick_count;
    }
}
