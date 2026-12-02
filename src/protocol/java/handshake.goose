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
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import gameplay.loot;
import entity.drops;
import gameplay.permission;
import command.command;
import command.advancement;
import gameplay.crafting;
import gameplay.container;
import plugin.plugin;
import world.world;
import world.crack;
import world.weather;
import world.redstone;
import entity.player;
import entity.player.persistence;
import entity.mob;
import entity.boat;
import entity.combat_sim;
import protocol.codec;
import protocol.skinbridge;
import protocol.resourcepack;
import protocol.java_packets;
import protocol.java_registries;
import protocol.resourcepack_http;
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
    let wsx, wsy, wsz = world::find_safe_spawn(w);
    java_packets::encode_set_default_spawn(wire, wsx, floor(wsy) as i32, wsz, 0.0);
    java_packets::encode_update_time(wire, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
    java_packets::encode_ticking_state(wire, w.tick_rate, w.tick_frozen);
    if w.tick_step_remaining > 0 {
        java_packets::encode_ticking_step(wire, w.tick_step_remaining);
    }
    let raining = w.weather_state.phase != weather::Phase.Clear;
    java_packets::encode_weather(wire, raining, w.weather_state.rain_level, w.weather_state.thunder_level);
    java_packets::encode_sync_player_pos(wire, p.x, p.y, p.z, p.yaw, p.pitch, 1);
    pmgr.players[c.player_idx].last_move_ns = clock_ns();
    java_packets::encode_set_health(wire, p.health, p.hunger_state.food, p.hunger_state.saturation);
    java_packets::encode_set_experience(wire, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
    java_packets::encode_set_container_content_player(wire, c.state_id, pmgr.players[c.player_idx], c.cursor);
    let is_op = access::is_op(access::g_ops, p.username);
    let op_level: u8 = if is_op { 4 } else { 0 };
    java_packets::encode_entity_event(wire, p.entity_id, 24 + op_level);
    java_packets::encode_commands_for_level(wire, op_level);
    java_packets::encode_update_recipes(wire);
    java_packets::encode_recipe_book_settings(wire, false, false);
    java_packets::encode_recipe_book_add_initial(wire);
    let cur_adv_lo, cur_adv_hi = command::adv_get_masks(command::g_advancements, p.username);
    let merged_adv_lo = cur_adv_lo | p.adv_mask_lo;
    let merged_adv_hi = cur_adv_hi | p.adv_mask_hi;
    command::adv_set_masks(command::g_advancements, p.username, merged_adv_lo, merged_adv_hi);
    pmgr.players[c.player_idx].adv_mask_lo = merged_adv_lo;
    pmgr.players[c.player_idx].adv_mask_hi = merged_adv_hi;
    java_packets::encode_update_advancements_initial(wire, merged_adv_lo, merged_adv_hi, clock_ns() / 1000000);
    java_packets::encode_player_info_add(wire, pmgr.players[c.player_idx]);
    java_packets::encode_player_metadata(wire, pmgr.players[c.player_idx]);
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
            if m.species == mob::MOB_WOLF && mob::is_mob_angry(m) {
                java_packets::encode_wolf_anger_metadata(ent_wire, m.entity_id, true);
            }
        }
    }
    for d in drop_store.items {
        if d.alive {
            java_packets::encode_spawn_item_entity(ent_wire, d.id as i32, d.x, d.y, d.z, d.stack);
        }
    }
    for b in boat::g_boats {
        if b.alive {
            var bname: u8[>..] = [];
            item::append_name(b.item_id, bname);
            let etype = java_packets::java_boat_entity_type(bname);
            java_packets::encode_spawn_java_boat(ent_wire, b.entity_id, etype, b.x, b.y, b.z, b.yaw);
            if b.passenger_id > 0 {
                java_packets::encode_set_passengers(ent_wire, b.entity_id, b.passenger_id);
            }
        }
    }
    if ent_wire.len > 0 {
        send_conn(c, ent_wire);
    }
}

fn send_configuration_registries(c: JavaConn&) {
    if c.cfg_registries_sent { return; }
    c.cfg_registries_sent = true;
    var cfg_wire: u8[>..] = [];
    java_registries::encode_all_registries(cfg_wire);
    java_registries::encode_update_tags(cfg_wire);
    for pi in resourcepack::g_packs.packs.len {
        let pk = resourcepack::g_packs.packs[pi];
        if pk.java_only && pk.url.len > 0 && (pk.data_len == 0 || resourcepack::pack_http_running()) {
            java_packets::encode_config_resource_pack_push(
                cfg_wire,
                pk.uuid_bytes,
                pk.url,
                pk.sha256,
                pk.mandatory,
                pk.prompt,
            );
        }
    }
    java_packets::encode_finish_configuration(cfg_wire);
    send_conn(c, cfg_wire);
}

fn close_pre_play_conn(c: JavaConn&) {
    if c.fd >= 0 {
        net::close(c.fd);
    }
    c.fd = -1;
    c.state = ConnState.Closed;
}

fn send_login_disconnect_and_close(c: JavaConn&, reason_json: const u8[:]) {
    var pkt: u8[>..] = [];
    java_packets::encode_login_disconnect(pkt, reason_json);
    send_conn(c, pkt);
    close_pre_play_conn(c);
}

fn send_incompatible_protocol_disconnect(c: JavaConn&) {
    let cur = version::current();
    var reason: u8[>..] = [];
    format(reason, "{\"translate\":\"multiplayer.disconnect.incompatible\",\"with\":[\"", cur.java_builds, "\"]}");
    send_login_disconnect_and_close(c, reason);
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
    match c.state {
        Handshake => {
            if pid != java_packets::SB_HS_INTENTION {
                close_pre_play_conn(c);
                return;
            }
            let proto, next_state, ok = java_packets::decode_handshake_intention(payload);
            if !ok {
                close_pre_play_conn(c);
                return;
            }
            c.protocol_version = proto;
            if next_state == java_packets::HS_INTENT_STATUS {
                c.state = ConnState.Status;
            } else if next_state == java_packets::HS_INTENT_LOGIN {
                let _, ver_ok = version::resolve(version::Edition.Java, proto);
                if !ver_ok {
                    send_incompatible_protocol_disconnect(c);
                    return;
                }
                c.state = ConnState.Login;
            } else if next_state == java_packets::HS_INTENT_TRANSFER {
                send_login_disconnect_and_close(c, "{\"translate\":\"multiplayer.disconnect.transfers_disabled\"}");
            } else {
                close_pre_play_conn(c);
            }
        },
        Status => {
            if pid == java_packets::SB_STATUS_REQUEST {
                var json_buf: u8[>..] = [];
                build_slp_json(s, player::online_count(pmgr), json_buf);
                var body: u8[>..] = [];
                codec::write_string(body, json_buf);
                var pkt: u8[>..] = [];
                codec::frame_java_packet(pkt, java_packets::CB_STATUS_RESPONSE, body);
                send_conn(c, pkt);
            } else if pid == java_packets::SB_STATUS_PING {
                if payload.len != 8 {
                    close_pre_play_conn(c);
                    return;
                }
                let ts, ok = binary::read_i64be(payload, 0);
                if ok {
                    var body: u8[>..] = [];
                    binary::write_i64be(body, ts);
                    var pkt: u8[>..] = [];
                    codec::frame_java_packet(pkt, java_packets::CB_STATUS_PONG, body);
                    send_conn(c, pkt);
                } else {
                    close_pre_play_conn(c);
                }
            } else {
                close_pre_play_conn(c);
            }
        },
        Login => {
            if pid == java_packets::SB_LOGIN_HELLO {
                let uname, n1, ok = codec::read_string(payload, 0, 16);
                let tail_ok = payload.len == n1 || payload.len == n1 + 16;
                if !ok || !tail_ok || !java_packets::is_valid_java_username(uname) {
                    send_login_disconnect_and_close(c, "{\"text\":\"Invalid username\"}");
                    return;
                }
                if c.protocol_version != version::current().java_protocol {
                    send_incompatible_protocol_disconnect(c);
                    return;
                }
                if !access::allowed(access::g_whitelist, uname) {
                    send_login_disconnect_and_close(c, "{\"translate\":\"multiplayer.disconnect.not_whitelisted\"}");
                    return;
                }
                // Evict any stale connection holding the same username (rapid-reconnect safety)
                let cur_fd = c.fd;
                for &other in s.conns {
                    if other.fd >= 0 && other.fd != cur_fd && config::eq_ignore_case(other.username, uname) {
                        net::close(other.fd);
                        other.fd = -1;
                        other.state = ConnState.Closed;
                        other.tx_buf.clear();
                        other.tx_head = 0;
                        other.rx_buf.clear();
                        other.rx_head = 0;
                        other.chunk_queue.clear();
                        other.chunk_q_head = 0;
                    }
                }
                c.username.clear();
                for i in uname.len {
                    if i < 32 { c.username.push(uname[i]); }
                }
                let sx, sy, sz = world::find_safe_spawn(w);
                let pidx = player::spawn_player(pmgr, uname, version::Edition.Java, sx + 0.5, sy, sz + 0.5, s.default_gamemode);
                if w.persistence_on {
                    var pdata_dir: u8[>..] = [];
                    format(pdata_dir, w.save_dir, "/playerdata");
                    let _ = player_persistence::load_player_by_uuid(pdata_dir, pmgr.players[pidx]);
                }
                c.player_idx = pidx;
                c.entity_id = pmgr.players[pidx].entity_id;

                // Fetch real Mojang/Ely.by skin & cape (skip blocking HTTPS on offline ephemeral/test ports)
                let skip_external_skin = !s.online_mode && s.skin_source == "auto" && s.port != 25565;
                if !skip_external_skin && s.port != 39255 && s.port != 39355 {
                    var tval:  u8[>..] = [];
                    var tsig:  u8[>..] = [];
                    var srgba: u8[>..] = [];
                    var crgba: u8[>..] = [];
                    let sw, sh, slim, cw, ch, skin_ok = auth::fetch_skin_and_cape_by_source(
                        s.skin_source, uname, tval, tsig, srgba, crgba,
                    );
                    if skin_ok {
                        if tval.len <= 1024 && tsig.len <= 1024 {
                            let _ = player::set_skin_textures(pmgr, pidx, tval, tsig);
                        } else if tval.len <= 1024 {
                            let _ = player::set_skin_textures(pmgr, pidx, tval, "");
                        } else if tsig.len <= 1024 {
                            let _ = player::set_skin_textures(pmgr, pidx, "", tsig);
                        }
                        if srgba.len > 0 && sw > 0 && sh > 0 {
                            var norm_rgba: u8[>..] = [];
                            if skinbridge::normalize_java_skin_rgba(srgba, sw as i32, sh as i32, norm_rgba) && norm_rgba.len == 16384 {
                                let _ = player::set_skin_rgba(pmgr, pidx, norm_rgba, 64, 64, slim);
                            }
                        }
                        if crgba.len > 0 && crgba.len <= 8192 && cw > 0 && ch > 0 {
                            let _ = player::set_cape_rgba(pmgr, pidx, crgba, cw, ch, "");
                        }
                        let slim_slot = player::ensure_skin_slot(pmgr, pidx);
                        if slim_slot >= 0 {
                            pmgr.skins[slim_slot].skin_slim = slim;
                        }
                        var sklog: u8[>..] = [];
                        format(sklog, "Loaded Java skin for ", uname, " (val=", tval.len, ", sig=", tsig.len, ", rgba=", sw, "x", sh, ", cape=", cw, "x", ch, ")");
                        logging::info("java", sklog);
                    } else {
                        var skwarn: u8[>..] = [];
                        format(skwarn, "No external skin fetched for ", uname, " (source=", s.skin_source, ")");
                        logging::warn("java", skwarn);
                    }
                }

                // Negotiate zlib packet compression (threshold = 256) before LoginSuccess
                if s.enable_compression {
                    var cpkt: u8[>..] = [];
                    java_packets::encode_login_compression(cpkt, 256);
                    send_conn(c, cpkt);
                    c.compression_threshold = 256;
                }

                // Login Success / login_finished (0x02, Java 26.3 / Protocol 777):
                // UUID (16) + Username + Properties (optional signed textures) + 16-byte sessionId UUID
                var body: u8[>..] = [];
                for i in 16 { body.push(pmgr.players[pidx].uuid[i]); }
                codec::write_string(body, uname);
                if player::has_skin_slot(pmgr, pidx) && pmgr.skins[pmgr.players[pidx].skin_slot].skin_tex_val.len > 0 {
                    let sslot = pmgr.players[pidx].skin_slot;
                    codec::write_i32(body, 1);
                    codec::write_string(body, "textures");
                    codec::write_string(body, pmgr.skins[sslot].skin_tex_val);
                    if pmgr.skins[sslot].skin_tex_sig.len > 0 {
                        body.push(1);
                        codec::write_string(body, pmgr.skins[sslot].skin_tex_sig);
                    } else {
                        body.push(0);
                    }
                } else {
                    codec::write_i32(body, 0);
                }
                for i in 16 { body.push(pmgr.players[pidx].uuid[i] ^ 0xA5); }
                var pkt: u8[>..] = [];
                codec::frame_java_packet(pkt, java_packets::CB_LOGIN_FINISHED, body);
                send_conn(c, pkt);
                c.login_finished_sent = true;
            } else if pid == java_packets::SB_LOGIN_ACK {
                if !c.login_finished_sent {
                    close_pre_play_conn(c);
                    return;
                }
                // Login Acknowledged -> Configuration: match Vanilla 26.3 exact intro sequence:
                // 1) CB_CFG_CUSTOM_PAYLOAD (minecraft:brand), 2) CB_CFG_UPDATE_ENABLED_FEATURES, 3) CB_CFG_KNOWN_PACKS
                c.state = ConnState.Configuration;
                c.cfg_known_packs_ack = false;
                c.cfg_registries_sent = false;
                c.cfg_wait_polls = 0;
                var cfg_wire: u8[>..] = [];
                java_packets::encode_config_brand(cfg_wire, "LivingWorld");
                java_packets::encode_config_feature_flags(cfg_wire);
                java_packets::encode_known_packs(cfg_wire);
                send_conn(c, cfg_wire);
            } else {
                close_pre_play_conn(c);
            }
        },
        Configuration => {
            if pid == java_packets::SB_CFG_FINISH {
                if !c.cfg_registries_sent {
                    var disc_pkt: u8[>..] = [];
                    java_packets::encode_config_disconnect(disc_pkt, "Unexpected finish_configuration before registries");
                    send_conn(c, disc_pkt);
                    close_pre_play_conn(c);
                    return;
                }
                c.state = ConnState.Play;
                c.keep_alive_tick = s.tick_count;
                c.death_sent = false;
                c.pending_death_health = false;
                send_initial_play(s, c, w, pmgr, mobs, drop_store);
                var log_msg: u8[>..] = [];
                format(log_msg, "Player ", c.username, " joined (Java protocol ", c.protocol_version, ")");
                logging::info("java", log_msg);
                var join_msg: u8[>..] = [];
                format(join_msg, c.username, " joined the game");
                broadcast_system_chat_colored(s, join_msg, "yellow");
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
                if ok {
                    c.keep_alive_tick = s.tick_count;
                    if ka_id != c.last_keep_alive_id {
                        c.last_keep_alive_id = ka_id;
                        var ka_reply: u8[>..] = [];
                        java_packets::encode_config_keep_alive(ka_reply, ka_id);
                        send_conn(c, ka_reply);
                    }
                }
            } else if pid == java_packets::SB_CFG_RESOURCE_PACK {
                let rp_uuid, rp_status, ok_rp = java_packets::decode_config_resource_pack_response(payload);
                if ok_rp {
                    let pidx_rp = resourcepack::find_by_uuid_bytes(resourcepack::g_packs, rp_uuid);
                    let failed = rp_status == java_packets::RP_STATUS_DECLINED || rp_status == java_packets::RP_STATUS_FAILED_DOWNLOAD || rp_status == java_packets::RP_STATUS_INVALID_URL || rp_status == java_packets::RP_STATUS_FAILED_RELOAD;
                    if failed && pidx_rp >= 0 && resourcepack::g_packs.packs[pidx_rp].mandatory {
                        var disc_pkt: u8[>..] = [];
                        java_packets::encode_config_disconnect(disc_pkt, "Mandatory server resource pack was declined or failed to load");
                        send_conn(c, disc_pkt);
                        close_pre_play_conn(c);
                    }
                }
            } else if pid == java_packets::SB_CFG_PONG {
                let _, _ = binary::read_i32be(payload, 0);
            } else if pid == java_packets::SB_CFG_CLIENT_INFO {
                let _, n1, ok1 = codec::read_string(payload, 0, 32);
                if ok1 && n1 < payload.len {
                    let vd = payload[n1] as i32;
                    if vd > 0 { c.client_view_dist = vd; }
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
            }
        },
        _ => {},
    }
}
