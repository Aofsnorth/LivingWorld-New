// Java Edition Protocol 777 Handshake, Status, Login, Configuration, and Play handlers.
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

fn send_initial_play(
    s:          Server&,
    c:          JavaConn&,
    w:          world::World&,
    pmgr:       player::Manager&,
    mobs:       mob::Store&,
    drop_store: drops::Store&,
) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    let p = pmgr.players[c.player_idx];
    let scx = world::floor_div16(floor(p.x) as i32);
    let scz = world::floor_div16(floor(p.z) as i32);
    c.last_cx = scx;
    c.last_cz = scz;

    var wire: u8[>..] = [];
    java_packets::encode_login_play(wire, p.entity_id, s.max_p, s.view_dist, s.sim_dist, p.gamemode as u8, w.seed, s.online_mode);
    java_packets::encode_change_difficulty(wire, s.difficulty, false);
    java_packets::encode_player_abilities(wire, p.gamemode);
    java_packets::encode_set_chunk_cache_radius(wire, s.view_dist);
    java_packets::encode_set_simulation_distance(wire, s.sim_dist);
    java_packets::encode_game_event(wire, 13, 0.0); // start waiting for level chunks
    java_packets::encode_set_default_spawn(wire, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32, 0.0);
    java_packets::encode_update_time(wire, w.age, w.daytime, w.day_night_cycle && !w.always_day);
    let raining = w.weather_state.phase != weather::Phase.Clear;
    let thundering = w.weather_state.phase == weather::Phase.Thunder;
    java_packets::encode_weather(wire, raining, thundering);
    java_packets::encode_sync_player_pos(wire, p.x, p.y, p.z, p.yaw, p.pitch, 1);
    java_packets::encode_set_health(wire, p.health, p.hunger_state.food, p.hunger_state.saturation);
    java_packets::encode_set_experience(wire, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
    java_packets::encode_set_container_content_player(wire, c.state_id, pmgr.players[c.player_idx], c.cursor);
    java_packets::encode_commands_basic(wire);
    java_packets::encode_player_info_add(wire, pmgr.players[c.player_idx]);
    send_conn(c, wire);

    // Queue full viewDistance nearest-first and send the immediate spawn batch (3x3 = 9 chunks)
    update_chunk_window(s, c, scx, scz);
    pump_chunk_queue(c, w, 9);

    // Introduce existing online players to the newcomer, and broadcast newcomer to others
    var join_bcast: u8[>..] = [];
    java_packets::encode_player_info_add(join_bcast, pmgr.players[c.player_idx]);
    java_packets::encode_spawn_player_entity(join_bcast, pmgr.players[c.player_idx]);
    java_packets::encode_player_metadata(join_bcast, pmgr.players[c.player_idx]);
    broadcast_play_except(s, c.fd, join_bcast);

    var existing_wire: u8[>..] = [];
    for i in pmgr.players.len {
        if i != c.player_idx && pmgr.players[i].online {
            java_packets::encode_player_info_add(existing_wire, pmgr.players[i]);
            java_packets::encode_spawn_player_entity(existing_wire, pmgr.players[i]);
            java_packets::encode_player_metadata(existing_wire, pmgr.players[i]);
        }
    }
    if existing_wire.len > 0 {
        send_conn(c, existing_wire);
    }

    // Spawn all currently alive mobs and dropped items for the joining player
    var ent_wire: u8[>..] = [];
    for &m in mobs.mobs {
        if m.alive {
            java_packets::encode_spawn_mob(ent_wire, m);
        }
    }
    for d in drop_store.items {
        if d.alive {
            java_packets::encode_spawn_item_entity(ent_wire, d.id as i32, d.x, d.y, d.z, d.stack);
        }
    }
    if ent_wire.len > 0 {
        send_conn(c, ent_wire);
    }
}

fn handle_packet(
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
    match c.state {
        Handshake => {
            if pid != 0x00 { return; }
            let proto, n1, ok1 = codec::read_i32(payload, 0);
            if !ok1 { return; }
            let _, n2, ok2 = codec::read_string(payload, n1, 255);
            if !ok2 { return; }
            let _, ok3 = binary::read_u16be(payload, n1 + n2);
            if !ok3 { return; }
            let next_state, _, ok4 = codec::read_i32(payload, n1 + n2 + 2);
            if !ok4 { return; }
            c.protocol_version = proto;
            if next_state == 1 {
                c.state = ConnState.Status;
            } else if next_state == 2 {
                c.state = ConnState.Login;
            }
        },
        Status => {
            if pid == 0x00 {
                var json_buf: u8[>..] = [];
                build_slp_json(s, player::online_count(pmgr), json_buf);
                var body: u8[>..] = [];
                codec::write_string(body, json_buf);
                var pkt: u8[>..] = [];
                codec::frame_java_packet(pkt, 0x00, body);
                send_conn(c, pkt);
            } else if pid == 0x01 {
                let ts, ok = binary::read_i64be(payload, 0);
                if ok {
                    var body: u8[>..] = [];
                    binary::write_i64be(body, ts);
                    var pkt: u8[>..] = [];
                    codec::frame_java_packet(pkt, 0x01, body);
                    send_conn(c, pkt);
                }
            }
        },
        Login => {
            if pid == 0x00 {
                let uname, _, ok = codec::read_string(payload, 0, 16);
                if !ok { return; }
                let _, ver_ok = version::resolve(version::Edition.Java, c.protocol_version);
                if !ver_ok {
                    var body: u8[>..] = [];
                    codec::write_string(body, "{\"text\":\"Unsupported Java protocol version\"}");
                    var pkt: u8[>..] = [];
                    codec::frame_java_packet(pkt, 0x00, body);
                    send_conn(c, pkt);
                    net::close(c.fd);
                    c.fd = -1;
                    c.state = ConnState.Closed;
                    return;
                }
                c.username.clear();
                for i in uname.len {
                    if i < 32 { c.username.push(uname[i]); }
                }
                let sx, sy, sz = world::find_safe_spawn(w);
                let pidx = player::spawn_player(pmgr, uname, version::Edition.Java, sx + 0.5, sy, sz + 0.5, s.default_gamemode);
                c.player_idx = pidx;
                c.entity_id = pmgr.players[pidx].entity_id;

                // Negotiate zlib packet compression (threshold = 256) before LoginSuccess
                if s.enable_compression {
                    var cpkt: u8[>..] = [];
                    java_packets::encode_login_compression(cpkt, 256);
                    send_conn(c, cpkt);
                    c.compression_threshold = 256;
                }

                // Login Success / login_finished (0x02):
                // UUID (16) + Username + Properties count (0) +
                //   protocol >= 777 (26.3): 16-byte sessionId UUID
                //   protocol <= 776 (26.1-26.2): 1-byte strictErrorHandling bool (false)
                var body: u8[>..] = [];
                for i in 16 { body.push(pmgr.players[pidx].uuid[i]); }
                codec::write_string(body, uname);
                codec::write_i32(body, 0);
                if c.protocol_version >= 777 {
                    for i in 16 { body.push(pmgr.players[pidx].uuid[i] ^ 0xA5); }
                } else {
                    body.push(0);
                }
                var pkt: u8[>..] = [];
                codec::frame_java_packet(pkt, 0x02, body);
                send_conn(c, pkt);
            } else if pid == 0x03 {
                // Login Acknowledged -> Configuration: KnownPacks + 32 Vanilla 26.3 Registries + Tags + Finish
                c.state = ConnState.Configuration;
                var cfg_wire: u8[>..] = [];
                java_packets::encode_known_packs(cfg_wire);
                java_registries::encode_all_registries(cfg_wire);
                java_registries::encode_update_tags(cfg_wire);
                java_packets::encode_finish_configuration(cfg_wire);
                send_conn(c, cfg_wire);
            }
        },
        Configuration => {
            if pid == java_packets::SB_CFG_FINISH {
                c.state = ConnState.Play;
                send_initial_play(s, c, w, pmgr, mobs, drop_store);
                var log_msg: u8[>..] = [];
                format(log_msg, "Player ", c.username, " joined (Java protocol ", c.protocol_version, ")");
                logging::info("java", log_msg);
                var join_msg: u8[>..] = [];
                format(join_msg, c.username, " joined the game");
                broadcast_system_chat(s, join_msg);
            } else if pid == java_packets::SB_CFG_KEEP_ALIVE {
                let ka_id, _, ok = codec::read_i64(payload, 0);
                if ok {
                    var pong: u8[>..] = [];
                    java_packets::encode_config_ping(pong, ka_id as i32);
                    send_conn(c, pong);
                }
            } else if pid == java_packets::SB_CFG_CLIENT_INFO {
                let _, n1, ok1 = codec::read_string(payload, 0, 32);
                if ok1 && n1 < payload.len {
                    let vd = payload[n1] as i32;
                    if vd > 0 { c.client_view_dist = vd; }
                }
            }
        },
        Play => {
            if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
            if pid == java_packets::SB_PLAY_MOVE_POS {
                let nx, ny, nz, on_ground, ok = java_packets::decode_move_pos(payload);
                if ok {
                    let fdmg = player::update_movement(pmgr.players[c.player_idx], nx, ny, nz, on_ground);
                    if fdmg > 0.0 {
                        var hpkt: u8[>..] = [];
                        let p = pmgr.players[c.player_idx];
                        java_packets::encode_set_health(hpkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
                        send_conn(c, hpkt);
                        var hurt: u8[>..] = [];
                        java_packets::encode_hurt_animation(hurt, p.entity_id, 0.0);
                        broadcast_play(s, hurt);
                    }
                    let ncx = world::floor_div16(floor(nx) as i32);
                    let ncz = world::floor_div16(floor(nz) as i32);
                    if ncx != c.last_cx || ncz != c.last_cz {
                        c.last_cx = ncx;
                        c.last_cz = ncz;
                        update_chunk_window(s, c, ncx, ncz);
                        pump_chunk_queue(c, w, 4);
                    }
                    var tp: u8[>..] = [];
                    java_packets::encode_entity_teleport(tp, pmgr.players[c.player_idx].entity_id, nx, ny, nz, pmgr.players[c.player_idx].yaw, pmgr.players[c.player_idx].pitch, on_ground);
                    broadcast_play_except(s, c.fd, tp);
                }
            } else if pid == java_packets::SB_PLAY_MOVE_POS_ROT {
                let nx, ny, nz, yaw, pitch, on_ground, ok = java_packets::decode_move_pos_rot(payload);
                if ok {
                    pmgr.players[c.player_idx].yaw = yaw;
                    pmgr.players[c.player_idx].pitch = pitch;
                    let fdmg = player::update_movement(pmgr.players[c.player_idx], nx, ny, nz, on_ground);
                    if fdmg > 0.0 {
                        var hpkt: u8[>..] = [];
                        let p = pmgr.players[c.player_idx];
                        java_packets::encode_set_health(hpkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
                        send_conn(c, hpkt);
                        var hurt: u8[>..] = [];
                        java_packets::encode_hurt_animation(hurt, p.entity_id, 0.0);
                        broadcast_play(s, hurt);
                    }
                    let ncx = world::floor_div16(floor(nx) as i32);
                    let ncz = world::floor_div16(floor(nz) as i32);
                    if ncx != c.last_cx || ncz != c.last_cz {
                        c.last_cx = ncx;
                        c.last_cz = ncz;
                        update_chunk_window(s, c, ncx, ncz);
                        pump_chunk_queue(c, w, 4);
                    }
                    var tp: u8[>..] = [];
                    java_packets::encode_entity_teleport(tp, pmgr.players[c.player_idx].entity_id, nx, ny, nz, yaw, pitch, on_ground);
                    java_packets::encode_rotate_head(tp, pmgr.players[c.player_idx].entity_id, yaw);
                    broadcast_play_except(s, c.fd, tp);
                }
            } else if pid == java_packets::SB_PLAY_MOVE_ROT {
                let yaw, pitch, on_ground, ok = java_packets::decode_move_rot(payload);
                if ok {
                    pmgr.players[c.player_idx].yaw = yaw;
                    pmgr.players[c.player_idx].pitch = pitch;
                    pmgr.players[c.player_idx].on_ground = on_ground;
                    var rot: u8[>..] = [];
                    java_packets::encode_rotate_head(rot, pmgr.players[c.player_idx].entity_id, yaw);
                    broadcast_play_except(s, c.fd, rot);
                }
            } else if pid == java_packets::SB_PLAY_MOVE_STATUS {
                let og, ok = java_packets::decode_move_status(payload);
                if ok {
                    pmgr.players[c.player_idx].on_ground = og;
                }
            } else if pid == java_packets::SB_PLAY_PLAYER_COMMAND {
                let _, action, _, ok = java_packets::decode_player_command(payload);
                if ok {
                    var changed = false;
                    if action == 0 && !pmgr.players[c.player_idx].sneaking {
                        pmgr.players[c.player_idx].sneaking = true;
                        changed = true;
                    } else if action == 1 && pmgr.players[c.player_idx].sneaking {
                        pmgr.players[c.player_idx].sneaking = false;
                        changed = true;
                    } else if action == 3 && !pmgr.players[c.player_idx].sprinting {
                        pmgr.players[c.player_idx].sprinting = true;
                        changed = true;
                    } else if action == 4 && pmgr.players[c.player_idx].sprinting {
                        pmgr.players[c.player_idx].sprinting = false;
                        changed = true;
                    }
                    if changed {
                        var mp: u8[>..] = [];
                        java_packets::encode_player_metadata(mp, pmgr.players[c.player_idx]);
                        broadcast_play_except(s, c.fd, mp);
                    }
                }
            } else if pid == java_packets::SB_PLAY_PLAYER_INPUT {
                let flags, ok = java_packets::decode_player_input(payload);
                if ok {
                    let sneaking = (flags & 0x20) != 0;
                    var changed = false;
                    if pmgr.players[c.player_idx].sneaking != sneaking {
                        pmgr.players[c.player_idx].sneaking = sneaking;
                        changed = true;
                    }
                    if (flags & 0x40) != 0 && (flags & 0x01) != 0 && !sneaking && !pmgr.players[c.player_idx].sprinting {
                        pmgr.players[c.player_idx].sprinting = true;
                        changed = true;
                    }
                    if changed {
                        var mp: u8[>..] = [];
                        java_packets::encode_player_metadata(mp, pmgr.players[c.player_idx]);
                        broadcast_play_except(s, c.fd, mp);
                    }
                }
            } else if pid == java_packets::SB_PLAY_CLIENT_INFO {
                let _, n1, ok1 = codec::read_string(payload, 0, 32);
                if ok1 && n1 < payload.len {
                    let vd = payload[n1] as i32;
                    if vd > 0 { c.client_view_dist = vd; }
                }
            } else if pid == java_packets::SB_PLAY_PLAYER_ACTION {
                let status, bx, by, bz, _, seq, ok = java_packets::decode_player_action(payload);
                if ok {
                    // Exact 26.3 ordinals: 0=START_DESTROY, 1=CHANGE_DESTROY_DIR, 2=ABORT_DESTROY, 3=STOP_DESTROY,
                    // 4=DROP_ALL, 5=DROP_ITEM, 6=RELEASE_USE, 7=SWAP_OFFHAND, 8=STAB
                    if status >= 0 && status <= 3 {
                        var ack: u8[>..] = [];
                        java_packets::encode_block_changed_ack(ack, seq);
                        send_conn(c, ack);
                    }
                    let cur_blk = world::get_block(w, bx, by, bz);
                    let instant_zero = !blocks::is_air_like(cur_blk) && blocks::hardness(cur_blk) == 0.0;
                    if status == 3 || (status == 0 && (pmgr.players[c.player_idx].gamemode == 1 || instant_zero)) {
                        if !blocks::is_air_like(cur_blk) && (pmgr.players[c.player_idx].gamemode == 1 || cur_blk != blocks::BEDROCK) {
                            world::set_block(w, bx, by, bz, blocks::AIR);
                            broadcast_block_update(s, bx, by, bz, blocks::AIR);
                            let popped = crack::cascade_support_break(w, bx, by, bz);
                            for pi in popped {
                                broadcast_block_update(s, bx, by + 1 + pi, bz, blocks::AIR);
                            }
                            if redstone::is_redstone_block(cur_blk) {
                                trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
                            }
                            if cur_blk == blocks::CHEST {
                                let cidx = container::find_chest(containers, bx, by, bz);
                                if cidx >= 0 {
                                    for si in 27 {
                                        let st = containers.chests[cidx].slots[si];
                                        if !item::is_empty(st) {
                                            let did = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, st);
                                            var dpkt: u8[>..] = [];
                                            java_packets::encode_spawn_item_entity(dpkt, did as i32, bx + 0.5, by + 0.5, bz + 0.5, st);
                                            broadcast_play(s, dpkt);
                                        }
                                    }
                                    let _ = container::remove_chest(containers, bx, by, bz);
                                }
                            } else if cur_blk == blocks::FURNACE || cur_blk == blocks::FURNACE_LIT {
                                let fidx = container::find_furnace(containers, bx, by, bz);
                                if fidx >= 0 {
                                    if !item::is_empty(containers.furnaces[fidx].input) {
                                        let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, containers.furnaces[fidx].input);
                                    }
                                    if !item::is_empty(containers.furnaces[fidx].fuel) {
                                        let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, containers.furnaces[fidx].fuel);
                                    }
                                    if !item::is_empty(containers.furnaces[fidx].output) {
                                        let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, containers.furnaces[fidx].output);
                                    }
                                    let _ = container::remove_furnace(containers, bx, by, bz);
                                }
                            }
                            if pmgr.players[c.player_idx].gamemode != 1 {
                                let ld = loot::eval_block_loot(cur_blk, false, 0, w.rng_state);
                                if !item::is_empty(ld.stack) {
                                    let did = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, ld.stack);
                                    var dpkt: u8[>..] = [];
                                    java_packets::encode_spawn_item_entity(dpkt, did as i32, bx + 0.5, by + 0.5, bz + 0.5, ld.stack);
                                    broadcast_play(s, dpkt);
                                }
                            }
                        }
                    } else if status == 4 || status == 5 {
                        // 4 = DROP_ALL_ITEMS (Ctrl+Q), 5 = DROP_ITEM (Q)
                        let slot = pmgr.players[c.player_idx].selected_slot as i64;
                        let held = pmgr.players[c.player_idx].inventory[slot];
                        if !item::is_empty(held) {
                            let drop_cnt: u8 = if status == 4 { held.count } else { 1 };
                            let rad = (pmgr.players[c.player_idx].yaw as f64) * 3.141592653589793 / 180.0;
                            let vx = -sin(rad) * 0.3;
                            let vz = cos(rad) * 0.3;
                            let dstack = item::ItemStack { item_id: held.item_id, count: drop_cnt, durability: held.durability };
                            let did = drops::spawn_with_vel(
                                drop_store,
                                pmgr.players[c.player_idx].x,
                                pmgr.players[c.player_idx].y + 1.3,
                                pmgr.players[c.player_idx].z,
                                vx,
                                0.15,
                                vz,
                                dstack,
                                40,
                            );
                            var dpkt: u8[>..] = [];
                            java_packets::encode_spawn_item_entity(dpkt, did as i32, pmgr.players[c.player_idx].x, pmgr.players[c.player_idx].y + 1.3, pmgr.players[c.player_idx].z, dstack);
                            broadcast_play(s, dpkt);
                            if drop_cnt >= held.count {
                                pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
                            } else {
                                pmgr.players[c.player_idx].inventory[slot].count -= drop_cnt;
                            }
                            sync_hotbar(c, pmgr.players[c.player_idx]);
                        }
                    } else if status == 7 {
                        // 7 = SWAP_ITEM_WITH_OFFHAND (F)
                        let slot = pmgr.players[c.player_idx].selected_slot as i64;
                        let tmp = pmgr.players[c.player_idx].inventory[slot];
                        pmgr.players[c.player_idx].inventory[slot] = pmgr.players[c.player_idx].inventory[40];
                        pmgr.players[c.player_idx].inventory[40] = tmp;
                        sync_hotbar(c, pmgr.players[c.player_idx]);
                    } else if status == 8 {
                        // 8 = STAB
                        var anim: u8[>..] = [];
                        java_packets::encode_entity_animation(anim, pmgr.players[c.player_idx].entity_id, 0);
                        broadcast_play_except(s, c.fd, anim);
                    }
                }
            } else if pid == java_packets::SB_PLAY_USE_ITEM_ON {
                let _, bx, by, bz, face, cy, seq, ok = java_packets::decode_use_item_on_full(payload);
                if ok {
                    var ack: u8[>..] = [];
                    java_packets::encode_block_changed_ack(ack, seq);
                    send_conn(c, ack);
                    let target_blk = world::get_block(w, bx, by, bz);
                    let sneaking = pmgr.players[c.player_idx].sneaking;
                    if !sneaking {
                        if target_blk == blocks::CRAFTING_TABLE {
                            c.open_window_id = 1;
                            c.open_window_type = 12; // Crafting 3x3
                            for i in 9 { c.craft_grid[i] = item::empty_stack(); }
                            var open_pkt: u8[>..] = [];
                            java_packets::encode_open_screen(open_pkt, 1, 12, "Crafting");
                            send_conn(c, open_pkt);
                            return;
                        }
                        if target_blk == blocks::CHEST {
                            c.open_window_id = 1;
                            c.open_window_type = 2; // Generic 9x3 chest
                            c.open_bx = bx;
                            c.open_by = by;
                            c.open_bz = bz;
                            let cidx = container::ensure_chest(containers, bx, by, bz);
                            var open_pkt: u8[>..] = [];
                            java_packets::encode_open_screen(open_pkt, 1, 2, "Chest");
                            for si in 27 {
                                let st = containers.chests[cidx].slots[si];
                                java_packets::encode_set_container_slot(open_pkt, 1, c.state_id, si as i16, st.item_id, st.count);
                            }
                            send_conn(c, open_pkt);
                            return;
                        }
                        if target_blk == blocks::FURNACE || target_blk == blocks::FURNACE_LIT {
                            c.open_window_id = 1;
                            c.open_window_type = 14; // Furnace
                            c.open_bx = bx;
                            c.open_by = by;
                            c.open_bz = bz;
                            let fidx = container::ensure_furnace(containers, bx, by, bz);
                            let f = containers.furnaces[fidx];
                            var open_pkt: u8[>..] = [];
                            java_packets::encode_open_screen(open_pkt, 1, 14, "Furnace");
                            java_packets::encode_set_container_slot(open_pkt, 1, c.state_id, 0, f.input.item_id, f.input.count);
                            java_packets::encode_set_container_slot(open_pkt, 1, c.state_id, 1, f.fuel.item_id, f.fuel.count);
                            java_packets::encode_set_container_slot(open_pkt, 1, c.state_id, 2, f.output.item_id, f.output.count);
                            java_packets::encode_set_container_data(open_pkt, 1, 0, f.burn_ticks as i16);
                            java_packets::encode_set_container_data(open_pkt, 1, 1, f.burn_max as i16);
                            java_packets::encode_set_container_data(open_pkt, 1, 2, f.cook_ticks as i16);
                            java_packets::encode_set_container_data(open_pkt, 1, 3, container::FURNACE_COOK_TIME as i16);
                            send_conn(c, open_pkt);
                            return;
                        }
                        if redstone::interact_block(w, bx, by, bz) {
                            let new_st = world::get_block(w, bx, by, bz);
                            broadcast_block_update(s, bx, by, bz, new_st);
                            trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
                            return;
                        }
                    }
                    let slot = pmgr.players[c.player_idx].selected_slot as i64;
                    let held = pmgr.players[c.player_idx].inventory[slot];
                    let base_place = if !item::is_empty(held) { item::props(held.item_id).places_block } else { blocks::AIR };
                    if base_place != blocks::AIR {
                        var bname: u8[>..] = [];
                        blocks::append_name(base_place, bname);
                        // 1. Try double-slab merge on clicked block first
                        let merged = blocks::try_merge_double_slab(target_blk, bname, face, cy);
                        if merged >= 0 {
                            world::set_block(w, bx, by, bz, merged as u16);
                            broadcast_block_update(s, bx, by, bz, merged as u16);
                            if pmgr.players[c.player_idx].gamemode != 1 && pmgr.players[c.player_idx].inventory[slot].count > 0 {
                                pmgr.players[c.player_idx].inventory[slot].count--;
                                if pmgr.players[c.player_idx].inventory[slot].count == 0 {
                                    pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
                                }
                                sync_hotbar(c, pmgr.players[c.player_idx]);
                            }
                            return;
                        }
                        // 2. Resolve target cell (replace clicked block if replaceable, else offset by face)
                        var px = bx;
                        var py = by;
                        var pz = bz;
                        if !blocks::is_replaceable(target_blk) {
                            if face == 0 { py--; }
                            else if face == 1 { py++; }
                            else if face == 2 { pz--; }
                            else if face == 3 { pz++; }
                            else if face == 4 { px--; }
                            else if face == 5 { px++; }
                        }
                        let existing = world::get_block(w, px, py, pz);
                        if blocks::is_replaceable(existing) {
                            let resolved = blocks::resolve_placement_state(
                                bname,
                                pmgr.players[c.player_idx].yaw,
                                pmgr.players[c.player_idx].pitch,
                                face,
                                0.5,
                                cy,
                                0.5,
                            );
                            let final_id = if resolved != blocks::AIR { resolved } else { base_place };
                            world::set_block(w, px, py, pz, final_id);
                            broadcast_block_update(s, px, py, pz, final_id);
                            if redstone::is_redstone_block(final_id) {
                                trigger_redstone_and_tnt(s, w, pmgr, px, py, pz);
                            }
                            if pmgr.players[c.player_idx].gamemode != 1 && pmgr.players[c.player_idx].inventory[slot].count > 0 {
                                pmgr.players[c.player_idx].inventory[slot].count--;
                                if pmgr.players[c.player_idx].inventory[slot].count == 0 {
                                    pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
                                }
                                sync_hotbar(c, pmgr.players[c.player_idx]);
                            }
                        } else {
                            // Rollback client prediction
                            var rb: u8[>..] = [];
                            java_packets::encode_block_update(rb, px, py, pz, existing);
                            send_conn(c, rb);
                        }
                    }
                }
            } else if pid == java_packets::SB_PLAY_CONTAINER_CLOSE {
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
        },
        Closed => {},
    }
}
