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
import entity.boat;
import entity.vehicle.minecart;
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
        handle_container_click(s, c, payload, w, pmgr, drop_store, containers);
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
            var prev_gms: i32[..64] = [];
            let gm_snap_n = if pmgr.players.len < 64 { pmgr.players.len } else { 64 };
            for pi in gm_snap_n {
                prev_gms.push(pmgr.players[pi].gamemode);
            }
            let prev_x = pmgr.players[c.player_idx].x;
            let prev_y = pmgr.players[c.player_idx].y;
            let prev_z = pmgr.players[c.player_idx].z;
            let prev_time = w.daytime;
            let prev_rain = w.weather_state.rain_level;
            let trace_command = g_damage_trace_enabled && cmd_str.len >= 7
                && (cmd_str[..7] == "effect " || cmd_str[..7] == "damage ");
            if trace_command { damage_trace_command(c.username, cmd_str, true, pmgr); }
            let res = command::dispatch(c.username, false, cmd_str, w, pmgr, perms);
            if trace_command { damage_trace_command(c.username, cmd_str, false, pmgr); }
            if res.output.len > 0 {
                var reply: u8[>..] = [];
                java_packets::encode_system_chat(reply, res.output, false);
                send_conn(c, reply);
            }
            if cmd_str.len >= 4 && cmd_str[..4] == "give" {
                sync_hotbar(c, pmgr.players[c.player_idx]);
            }
            // Sync live gamemode changes (self and any target player) + broadcast PlayerInfoUpdate (0x04)
            for pi in prev_gms.len {
                if pi < pmgr.players.len && pmgr.players[pi].gamemode != prev_gms[pi] {
                    let ngm = pmgr.players[pi].gamemode;
                    var gm_pkt: u8[>..] = [];
                    java_packets::encode_game_event(gm_pkt, 3, ngm);
                    java_packets::encode_player_abilities(gm_pkt, ngm);
                    if pi == c.player_idx {
                        send_conn(c, gm_pkt);
                    } else {
                        for &tc in s.conns {
                            if tc.fd >= 0 && tc.state == ConnState.Play && tc.player_idx == pi {
                                send_conn(tc, gm_pkt);
                                break;
                            }
                        }
                    }
                    var pi_gm: u8[>..] = [];
                    java_packets::encode_player_info_gamemode(pi_gm, pmgr.players[pi].uuid, ngm);
                    broadcast_play(s, pi_gm);
                }
            }
            let _ = prev_gm;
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
                java_packets::encode_update_time(tpkt, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
                broadcast_play(s, tpkt);
            }
            if (res.ok && res.action == command::CommandActionKind.SetWeather) || w.weather_state.rain_level != prev_rain {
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
                    OpChange => {
                        let tidx = player::find_by_name(pmgr, res.target_name);
                        if tidx >= 0 && pmgr.players[tidx].online {
                            let tp = pmgr.players[tidx];
                            let lvl: u8 = if res.arg_i32 < 0 { 0 } else if res.arg_i32 > 4 { 4 } else { res.arg_i32 as u8 };
                            let is_op = lvl > 0;
                            let msg: const u8[:] = if res.extra_text.len > 0 {
                                res.extra_text
                            } else if is_op {
                                "You are now a server operator"
                            } else {
                                "You are no longer a server operator"
                            };
                            match tp.edition {
                                Java => {
                                    var op_pkt: u8[>..] = [];
                                    java_packets::encode_system_chat_colored(op_pkt, msg, if is_op { "yellow" } else { "gray" }, false);
                                    java_packets::encode_entity_event(op_pkt, tp.entity_id, 24 + lvl);
                                    java_packets::encode_commands_for_level(op_pkt, lvl);
                                    for &tc in s.conns {
                                        if tc.fd >= 0 && tc.entity_id == tp.entity_id {
                                            send_conn(tc, op_pkt);
                                            break;
                                        }
                                    }
                                },
                                Bedrock => {
                                    if s.pending_chats.len < 16 {
                                        var relay = JavaChatRelay { target_entity_id: tp.entity_id };
                                        let n = if msg.len < 160 { msg.len } else { 160 };
                                        for i in n { relay.text.push(msg[i]); }
                                        s.pending_chats.push(relay);
                                    }
                                },
                            }
                        }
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
            let cd_strength = player::attack_cooldown_strength(pmgr.players[c.player_idx]);
            let cd_mult = player::consume_attack_cooldown(pmgr.players[c.player_idx]);
            let scaled_dmg = base_dmg * cd_mult;
            let is_crit = (combat::is_bedrock_mechanics() || cd_strength > combat::ATTACK_COOLDOWN_CRIT_THRESHOLD) && combat::is_critical_hit(
                p_atk.fall_distance > 0.0,
                p_atk.on_ground,
                p_atk.sprinting,
                false,
            );
            let final_dmg = if is_crit { combat::critical(scaled_dmg) } else { scaled_dmg };
            let kb = combat::knockback_vector(p_atk.yaw, p_atk.sprinting, 0);
            let atk_exempt = p_atk.gamemode == 1 || p_atk.ac_profile.exempt;

            let mc_hit, mc_broken = minecart::attack_minecart(
                minecart::g_minecarts,
                target_id,
                final_dmg as f32,
                p_atk.gamemode == 1,
                drop_store,
                pmgr,
            );
            if mc_hit {
                if !mc_broken {
                    var hurt: u8[>..] = [];
                    java_packets::encode_hurt_animation(hurt, target_id, 0.0);
                    broadcast_play(s, hurt);
                }
                return;
            }

            let bidx = boat::find_by_entity_id(target_id);
            if bidx >= 0 {
                let bt = boat::g_boats[bidx];
                let bdx = bt.x - p_atk.x;
                let bdy = bt.y - p_atk.y;
                let bdz = bt.z - p_atk.z;
                if !atk_exempt && (bdx * bdx + bdy * bdy + bdz * bdz) > 42.25 {
                    return;
                }
                let broken, old_rider, drop_item, bx, by, bz = boat::damage_boat(
                    bidx,
                    final_dmg as f32,
                    p_atk.gamemode == 1,
                    boat::ORIGIN_JAVA,
                );
                var bpkt: u8[>..] = [];
                if broken {
                    if old_rider > 0 {
                        for ri in pmgr.players.len {
                            if pmgr.players[ri].entity_id == old_rider && pmgr.players[ri].riding_entity_id == target_id {
                                pmgr.players[ri].riding_entity_id = -1;
                                break;
                            }
                        }
                        java_packets::encode_set_passengers(bpkt, target_id, 0);
                    }
                    java_packets::encode_remove_entity(bpkt, target_id);
                    java_packets::encode_sound(bpkt, "minecraft:block.wood.break", 7, bx, by, bz, 0.8, 1.0, 0);
                    broadcast_play(s, bpkt);
                    if p_atk.gamemode != 1 && drop_item != item::ITEM_AIR {
                        let _ = drops::spawn(drop_store, bx, by + 0.3, bz, item::ItemStack { item_id: drop_item, count: 1 });
                    }
                } else {
                    java_packets::encode_hurt_animation(bpkt, target_id, 0.0);
                    java_packets::encode_sound(bpkt, "minecraft:block.wood.hit", 7, bx, by, bz, 0.8, 1.0, 0);
                    broadcast_play(s, bpkt);
                }
                return;
            }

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
                    if combat::is_sweep_attack(held_id, cd_strength, p_atk.on_ground, is_crit, p_atk.sprinting) {
                        let sw_dmg = combat::vanilla_sweep_damage(base_dmg, 0);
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
                        let dealt, _ = player::apply_melee_damage(pmgr.players[ti], scaled_dmg, is_crit, held_id);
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
        if ok && action == 0 && (!pmgr.players[c.player_idx].alive || pmgr.players[c.player_idx].health <= 0.0) {
            let sx, sy, sz = world::find_safe_spawn(w);
            player::respawn_at_spawn_or_bed(pmgr.players[c.player_idx], sx + 0.5, sy, sz + 0.5);
            c.death_sent = false;
            pmgr.players[c.player_idx].meta_dirty = true;
            pmgr.players[c.player_idx].bedrock_spawned = false;
            let p = pmgr.players[c.player_idx];
            let scx = world::floor_div16(floor(p.x) as i32);
            let scz = world::floor_div16(floor(p.z) as i32);
            c.last_cx = scx;
            c.last_cz = scz;
            c.loaded_chunks.clear();
            var rpkt: u8[>..] = [];
            java_packets::encode_respawn(rpkt, w.seed, p.gamemode as u8, 0);
            java_packets::encode_change_difficulty(rpkt, s.difficulty, false);
            java_packets::encode_player_abilities(rpkt, p.gamemode);
            let r_op = permission::op_level_of(perms, p.username);
            java_packets::encode_entity_event(rpkt, p.entity_id, 24 + r_op);
            java_packets::encode_game_event(rpkt, 13, 0.0); // start waiting for level chunks
            java_packets::encode_set_default_spawn(rpkt, sx, floor(sy) as i32, sz, 0.0);
            java_packets::encode_update_time(rpkt, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
            java_packets::encode_sync_player_pos(rpkt, p.x, p.y, p.z, p.yaw, p.pitch, 3);
            java_packets::encode_set_health(rpkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
            java_packets::encode_set_experience(rpkt, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
            java_packets::encode_player_metadata(rpkt, pmgr.players[c.player_idx]);
            java_packets::encode_set_container_content_player(rpkt, c.state_id, pmgr.players[c.player_idx], c.cursor);
            send_conn(c, rpkt);
            update_chunk_window(s, c, scx, scz);
            pump_chunk_queue(c, w, 9);

            // Re-spawn existing online players, mobs, and drops in the client's fresh ClientLevel
            var world_ents: u8[>..] = [];
            for i in pmgr.players.len {
                if i != c.player_idx && pmgr.players[i].online {
                    java_packets::encode_player_info_add(world_ents, pmgr.players[i]);
                    java_packets::encode_spawn_player_bundle(world_ents, pmgr.players[i]);
                }
            }
            for &m in mobs.mobs {
                if m.alive {
                    java_packets::encode_spawn_mob(world_ents, m);
                }
            }
            for d in drop_store.items {
                if d.alive {
                    java_packets::encode_spawn_item_entity(world_ents, d.id as i32, d.x, d.y, d.z, d.stack);
                }
            }
            if world_ents.len > 0 {
                send_conn(c, world_ents);
            }

            // Broadcast respawned player re-appearance to other Java players (atomic bundle)
            var rebcast: u8[>..] = [];
            java_packets::encode_remove_entity(rebcast, p.entity_id);
            let hs = if p.selected_slot < 9 { p.selected_slot } else { 0 };
            java_packets::encode_spawn_player_equip_bundle(rebcast, pmgr.players[c.player_idx], pmgr.players[c.player_idx].inventory[hs]);
            broadcast_play_except(s, c.fd, rebcast);
        }
    } else if pid == java_packets::SB_PLAY_SET_HELD {
        let slot, ok = binary::read_i16be(payload, 0);
        if ok && slot >= 0 && slot < 9 {
            if pmgr.players[c.player_idx].selected_slot != slot as u8 {
                pmgr.players[c.player_idx].attack_ticks = 0;
            }
            pmgr.players[c.player_idx].selected_slot = slot as u8;
            var eq: u8[>..] = [];
            java_packets::encode_set_equipment(eq, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[slot as i64]);
            broadcast_play_except(s, c.fd, eq);
        }
    } else if pid == java_packets::SB_PLAY_INTERACT {
        let target_id, _, ok_int = codec::read_i32(payload, 0);
        if ok_int {
            let bidx = boat::find_by_entity_id(target_id);
            if bidx >= 0 {
                let p_int = pmgr.players[c.player_idx];
                if p_int.alive && p_int.health > 0.0 && p_int.gamemode != 3 {
                    let bt = boat::g_boats[bidx];
                    let bdx = bt.x - p_int.x;
                    let bdy = bt.y - p_int.y;
                    let bdz = bt.z - p_int.z;
                    if (bdx * bdx + bdy * bdy + bdz * bdz) <= 42.25 && bt.passenger_id <= 0 {
                        if p_int.riding_entity_id > 0 && p_int.riding_entity_id != target_id {
                            let old_vid = boat::dismount_player(p_int.entity_id, boat::ORIGIN_JAVA);
                            if old_vid > 0 {
                                var usp: u8[>..] = [];
                                java_packets::encode_set_passengers(usp, old_vid, 0);
                                broadcast_play(s, usp);
                            }
                        }
                        if boat::mount(bidx, p_int.entity_id, boat::ORIGIN_JAVA) {
                            pmgr.players[c.player_idx].riding_entity_id = target_id;
                            pmgr.players[c.player_idx].x = bt.x;
                            pmgr.players[c.player_idx].y = bt.y;
                            pmgr.players[c.player_idx].z = bt.z;
                            var sp: u8[>..] = [];
                            java_packets::encode_set_passengers(sp, target_id, p_int.entity_id);
                            broadcast_play(s, sp);
                        }
                    }
                }
            } else if minecart::mount_player(minecart::g_minecarts, target_id, pmgr.players[c.player_idx]) {
                var sp: u8[>..] = [];
                java_packets::encode_set_passengers(sp, target_id, pmgr.players[c.player_idx].entity_id);
                broadcast_play(s, sp);
            } else {
                let midx = mob::find_by_entity_id(mobs, target_id);
                if midx >= 0
                    && mobs.mobs[midx].alive
                    && mobs.mobs[midx].species == mob::MOB_HORSE
                    && !mobs.mobs[midx].baby
                    && mobs.mobs[midx].rider_entity_id <= 0 {
                    pmgr.players[c.player_idx].riding_entity_id = target_id;
                    mobs.mobs[midx].rider_entity_id = pmgr.players[c.player_idx].entity_id;
                    mobs.mobs[midx].tamed = true;
                    var sp: u8[>..] = [];
                    java_packets::encode_set_passengers(sp, target_id, pmgr.players[c.player_idx].entity_id);
                    broadcast_play(s, sp);
                }
            }
        }
    } else if pid == java_packets::SB_PLAY_MOVE_VEHICLE {
        let vid = pmgr.players[c.player_idx].riding_entity_id;
        if vid > 0 && payload.len >= 32 {
            let vx, ok1 = binary::read_f64be(payload, 0);
            let vy, ok2 = binary::read_f64be(payload, 8);
            let vz, ok3 = binary::read_f64be(payload, 16);
            let vyaw, ok4 = binary::read_f32be(payload, 24);
            let vpitch, ok5 = binary::read_f32be(payload, 28);
            if ok1 && ok2 && ok3 && ok4 && ok5 {
                let bidx = boat::find_by_entity_id(vid);
                if bidx >= 0 {
                    boat::move_to(bidx, vx, vy, vz, vyaw, boat::ORIGIN_JAVA);
                    var bmv: u8[>..] = [];
                    java_packets::encode_entity_teleport(bmv, vid, vx, vy, vz, vyaw, 0.0, true);
                    broadcast_play_except(s, c.fd, bmv);
                } else {
                    let midx = mob::find_by_entity_id(mobs, vid);
                    if midx >= 0 {
                        mobs.mobs[midx].x = vx;
                        mobs.mobs[midx].y = vy;
                        mobs.mobs[midx].z = vz;
                        mobs.mobs[midx].yaw = vyaw;
                        mobs.mobs[midx].head_yaw = vyaw;
                    }
                }
                pmgr.players[c.player_idx].x = vx;
                pmgr.players[c.player_idx].y = vy;
                pmgr.players[c.player_idx].z = vz;
                pmgr.players[c.player_idx].yaw = vyaw;
                pmgr.players[c.player_idx].pitch = vpitch;
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_INPUT {
        if payload.len >= 1 && pmgr.players[c.player_idx].riding_entity_id > 0 {
            let flags = payload[0];
            if (flags & 0x20) != 0 {
                let dismounted_boat = boat::dismount_player(pmgr.players[c.player_idx].entity_id, boat::ORIGIN_JAVA);
                if dismounted_boat > 0 {
                    pmgr.players[c.player_idx].riding_entity_id = -1;
                    pmgr.players[c.player_idx].y += 0.6;
                    var sp: u8[>..] = [];
                    java_packets::encode_set_passengers(sp, dismounted_boat, 0);
                    broadcast_play(s, sp);
                } else {
                    let dismounted_mc = minecart::dismount_player(minecart::g_minecarts, pmgr.players[c.player_idx]);
                    if dismounted_mc > 0 {
                        var sp: u8[>..] = [];
                        java_packets::encode_set_passengers(sp, dismounted_mc, 0);
                        broadcast_play(s, sp);
                    } else {
                        let vid = pmgr.players[c.player_idx].riding_entity_id;
                        pmgr.players[c.player_idx].riding_entity_id = -1;
                        let midx = mob::find_by_entity_id(mobs, vid);
                        if midx >= 0 {
                            mobs.mobs[midx].rider_entity_id = -1;
                        }
                        var sp: u8[>..] = [];
                        java_packets::encode_set_passengers(sp, vid, 0);
                        broadcast_play(s, sp);
                    }
                }
            } else {
                let fwd = (flags & 0x01) != 0;
                let bwd = (flags & 0x02) != 0;
                if fwd || bwd {
                    minecart::nudge_from_rider(
                        minecart::g_minecarts,
                        pmgr.players[c.player_idx].riding_entity_id,
                        pmgr.players[c.player_idx].yaw,
                        fwd,
                        bwd,
                    );
                }
            }
        }
    } else if pid == java_packets::SB_PLAY_KEEP_ALIVE {
        c.keep_alive_tick = s.tick_count;
    }
}
