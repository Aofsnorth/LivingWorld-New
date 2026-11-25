// Java Edition Play-state containers, chat, commands, combat, respawn, and keep-alive handlers.
namespace java_proto;

import std;
import math;
import binary;
import core.net;
import core.version;
import core.config;
import core.logging;
import core.auth;
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import gameplay.loot;
import gameplay.drops;
import gameplay.permission;
import gameplay.command;
import gameplay.crafting;
import gameplay.container;
import world.world;
import world.crack;
import world.weather;
import world.redstone;
import entity.player;
import entity.mob;
import entity.combat_sim;
import protocol.codec;
import protocol.java_packets;
import protocol.java_registries;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;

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
        // Return any held cursor or crafting grid items back to player inventory
        if !item::is_empty(c.cursor) {
            let _ = player::give_item(pmgr.players[c.player_idx], c.cursor);
            c.cursor = item::empty_stack();
        }
        for i in 9 {
            if !item::is_empty(c.craft_grid[i]) {
                let _ = player::give_item(pmgr.players[c.player_idx], c.craft_grid[i]);
                c.craft_grid[i] = item::empty_stack();
            }
        }
        c.open_window_id = 0;
        c.open_window_type = 0;
        sync_hotbar(c, pmgr.players[c.player_idx]);
    } else if pid == java_packets::SB_PLAY_CONTAINER_CLICK {
        let win_id, _, slot, _, _, ok = java_packets::decode_container_click(payload);
        if ok && slot >= 0 {
            c.state_id++;
            let is_table = win_id == 1 && c.open_window_id == 1 && c.open_window_type == 12;
            let is_chest = win_id == 1 && c.open_window_id == 1 && c.open_window_type == 2;
            let is_furnace = win_id == 1 && c.open_window_id == 1 && c.open_window_type == 14;
            let is_player_win = win_id == 0;
            if is_chest {
                let cidx = container::ensure_chest(containers, c.open_bx, c.open_by, c.open_bz);
                if slot < 27 {
                    let tmp = containers.chests[cidx].slots[slot];
                    containers.chests[cidx].slots[slot] = c.cursor;
                    c.cursor = tmp;
                    containers.dirty = true;
                    let cur_st = containers.chests[cidx].slots[slot];
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, cur_st.item_id, cur_st.count);
                    java_packets::encode_set_container_slot(spkt, -1, c.state_id, -1, c.cursor.item_id, c.cursor.count);
                    send_conn(c, spkt);
                } else if slot >= 27 && slot <= 62 {
                    let inv_idx: i64 = if slot >= 54 { slot - 54 } else { slot - 18 };
                    let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
                    pmgr.players[c.player_idx].inventory[inv_idx] = c.cursor;
                    c.cursor = tmp;
                    let cur_st = pmgr.players[c.player_idx].inventory[inv_idx];
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, cur_st.item_id, cur_st.count);
                    java_packets::encode_set_container_slot(spkt, -1, c.state_id, -1, c.cursor.item_id, c.cursor.count);
                    send_conn(c, spkt);
                }
            } else if is_furnace {
                let fidx = container::ensure_furnace(containers, c.open_bx, c.open_by, c.open_bz);
                if slot == 0 {
                    let tmp = containers.furnaces[fidx].input;
                    containers.furnaces[fidx].input = c.cursor;
                    c.cursor = tmp;
                    containers.dirty = true;
                    let st = containers.furnaces[fidx].input;
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, st.item_id, st.count);
                    java_packets::encode_set_container_slot(spkt, -1, c.state_id, -1, c.cursor.item_id, c.cursor.count);
                    send_conn(c, spkt);
                } else if slot == 1 {
                    let tmp = containers.furnaces[fidx].fuel;
                    containers.furnaces[fidx].fuel = c.cursor;
                    c.cursor = tmp;
                    containers.dirty = true;
                    let st = containers.furnaces[fidx].fuel;
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 1, st.item_id, st.count);
                    java_packets::encode_set_container_slot(spkt, -1, c.state_id, -1, c.cursor.item_id, c.cursor.count);
                    send_conn(c, spkt);
                } else if slot == 2 {
                    // Furnace output is take-only
                    if !item::is_empty(containers.furnaces[fidx].output) && item::is_empty(c.cursor) {
                        c.cursor = containers.furnaces[fidx].output;
                        containers.furnaces[fidx].output = item::empty_stack();
                        containers.dirty = true;
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 2, 0, 0);
                        java_packets::encode_set_container_slot(spkt, -1, c.state_id, -1, c.cursor.item_id, c.cursor.count);
                        send_conn(c, spkt);
                    }
                } else if slot >= 3 && slot <= 38 {
                    let inv_idx: i64 = if slot >= 30 { slot - 30 } else { slot + 6 };
                    let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
                    pmgr.players[c.player_idx].inventory[inv_idx] = c.cursor;
                    c.cursor = tmp;
                    let cur_st = pmgr.players[c.player_idx].inventory[inv_idx];
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, cur_st.item_id, cur_st.count);
                    java_packets::encode_set_container_slot(spkt, -1, c.state_id, -1, c.cursor.item_id, c.cursor.count);
                    send_conn(c, spkt);
                }
            } else if is_player_win || is_table {
                let grid_w:   i32 = if is_table { 3 } else { 2 };
                let grid_h:   i32 = if is_table { 3 } else { 2 };
                let grid_cnt: i16 = if is_table { 9 } else { 4 };
                if slot == 0 {
                    // Crafting output slot: craft once if cursor empty or stackable
                    let crafted, crafted_ok = crafting::craft_once(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                    if crafted_ok {
                        if item::is_empty(c.cursor) {
                            c.cursor = crafted;
                        } else {
                            let _ = player::give_item(pmgr.players[c.player_idx], crafted);
                        }
                        let next_out = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, next_out.item_id, next_out.count);
                        java_packets::encode_set_container_slot(spkt, -1, c.state_id, -1, c.cursor.item_id, c.cursor.count);
                        for gi in grid_cnt {
                            let st = c.craft_grid[gi as i64];
                            java_packets::encode_set_container_slot(spkt, win_id, c.state_id, gi + 1, st.item_id, st.count);
                        }
                        send_conn(c, spkt);
                    }
                } else if slot >= 1 && slot <= grid_cnt {
                    // Swap cursor with crafting grid slot & update output preview
                    let gidx = (slot - 1) as i64;
                    let tmp = c.craft_grid[gidx];
                    c.craft_grid[gidx] = c.cursor;
                    c.cursor = tmp;
                    let preview = crafting::preview_stacks(c.craft_grid[..grid_cnt as i64], grid_w, grid_h);
                    var spkt: u8[>..] = [];
                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, c.craft_grid[gidx].item_id, c.craft_grid[gidx].count);
                    java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, preview.item_id, preview.count);
                    java_packets::encode_set_container_slot(spkt, -1, c.state_id, -1, c.cursor.item_id, c.cursor.count);
                    send_conn(c, spkt);
                } else {
                    // Map container slot index to player.inventory[0..40]
                    var inv_idx: i64 = -1;
                    if is_player_win {
                        if slot >= 36 && slot <= 44 { inv_idx = slot - 36; }
                        else if slot >= 9 && slot <= 35 { inv_idx = slot; }
                        else if slot >= 5 && slot <= 8 { inv_idx = 36 + (slot - 5); }
                        else if slot == 45 { inv_idx = 40; }
                    } else {
                        if slot >= 37 && slot <= 45 { inv_idx = slot - 37; }
                        else if slot >= 10 && slot <= 36 { inv_idx = slot - 1; }
                    }
                    if inv_idx >= 0 && inv_idx < 41 {
                        let tmp = pmgr.players[c.player_idx].inventory[inv_idx];
                        pmgr.players[c.player_idx].inventory[inv_idx] = c.cursor;
                        c.cursor = tmp;
                        let cur_st = pmgr.players[c.player_idx].inventory[inv_idx];
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, slot, cur_st.item_id, cur_st.count);
                        java_packets::encode_set_container_slot(spkt, -1, c.state_id, -1, c.cursor.item_id, c.cursor.count);
                        send_conn(c, spkt);
                    }
                }
            }
        }
    } else if pid == java_packets::SB_PLAY_SET_CREATIVE_SLOT {
        if pmgr.players[c.player_idx].gamemode == 1 {
            let wslot, iid, cnt, ok = java_packets::decode_set_creative_slot(payload);
            if ok && wslot >= 36 && wslot <= 44 {
                let idx = (wslot - 36) as i64;
                if iid > 0 && cnt > 0 {
                    pmgr.players[c.player_idx].inventory[idx] = item::ItemStack { item_id: iid as u16, count: cnt as u8 };
                } else {
                    pmgr.players[c.player_idx].inventory[idx] = item::empty_stack();
                }
            }
        }
    } else if pid == java_packets::SB_PLAY_CHAT_MSG {
        let msg, _, ok = codec::read_string(payload, 0, 256);
        if ok && msg.len > 0 {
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
            }
            if res.request_stop {
                net::request_stop();
            }
        }
    } else if pid == java_packets::SB_PLAY_ATTACK {
        let target_id, _, ok = codec::read_i32(payload, 0);
        if ok {
            let atk_slot = pmgr.players[c.player_idx].selected_slot as i64;
            let held = pmgr.players[c.player_idx].inventory[atk_slot];
            let base_dmg = if !item::is_empty(held) { item::props(held.item_id).attack_damage } else { 1.0 };
            let is_crit = combat::is_critical_hit(
                pmgr.players[c.player_idx].fall_distance > 0.0,
                pmgr.players[c.player_idx].on_ground,
                pmgr.players[c.player_idx].sprinting,
                false,
            );
            let final_dmg = if is_crit { combat::critical(base_dmg) } else { base_dmg };
            let kb = combat::knockback_vector(pmgr.players[c.player_idx].yaw, pmgr.players[c.player_idx].sprinting, 0);

            let midx = mob::find_by_entity_id(mobs, target_id);
            if midx >= 0 {
                let _, dealt, killed = mob::damage_mob_with_kb(mobs, midx, final_dmg as f32, kb.x, kb.z);
                if dealt {
                    var hurt: u8[>..] = [];
                    java_packets::encode_hurt_animation(hurt, target_id, 0.0);
                    broadcast_play(s, hurt);
                    if killed {
                        let ld = loot::eval_mob_loot(mob::kind_to_id(mobs.mobs[midx].kind), w.rng_state);
                        if !item::is_empty(ld.stack) {
                            let _ = drops::spawn(drop_store, mobs.mobs[midx].x, mobs.mobs[midx].y + 0.5, mobs.mobs[midx].z, ld.stack);
                        }
                        if ld.xp > 0 {
                            pmgr.players[c.player_idx].xp_state = experience::add_points(pmgr.players[c.player_idx].xp_state, ld.xp);
                            let xs = pmgr.players[c.player_idx].xp_state;
                            var xpkt: u8[>..] = [];
                            java_packets::encode_set_experience(xpkt, xs.progress, xs.level, xs.total_xp);
                            send_conn(c, xpkt);
                        }
                    }
                }
            } else {
                // PvP against another online player
                for ti in pmgr.players.len {
                    if ti != c.player_idx && pmgr.players[ti].online && pmgr.players[ti].entity_id == target_id {
                        let dealt = player::apply_damage(pmgr.players[ti], base_dmg, is_crit, false);
                        if dealt > 0.0 {
                            var hurt: u8[>..] = [];
                            java_packets::encode_hurt_animation(hurt, target_id, 0.0);
                            broadcast_play(s, hurt);
                            sync_player_health(s, target_id, pmgr.players[ti]);
                        }
                        break;
                    }
                }
            }
        }
    } else if pid == java_packets::SB_PLAY_USE_ITEM {
        let slot = pmgr.players[c.player_idx].selected_slot as i64;
        let held = pmgr.players[c.player_idx].inventory[slot];
        if !item::is_empty(held) {
            let pr = item::props(held.item_id);
            if pr.food_points > 0 && (pmgr.players[c.player_idx].hunger_state.food < 20 || pmgr.players[c.player_idx].gamemode == 1) {
                hunger::eat(pmgr.players[c.player_idx].hunger_state, pr.food_points, pr.food_saturation);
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
        var anim: u8[>..] = [];
        java_packets::encode_entity_animation(anim, pmgr.players[c.player_idx].entity_id, 0);
        broadcast_play_except(s, c.fd, anim);
    } else if pid == java_packets::SB_PLAY_CLIENT_CMD {
        let action, _, ok = codec::read_i32(payload, 0);
        if ok && action == 0 && !pmgr.players[c.player_idx].alive {
            let sx, sy, sz = world::find_safe_spawn(w);
            player::respawn(pmgr.players[c.player_idx], sx + 0.5, sy, sz + 0.5);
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
