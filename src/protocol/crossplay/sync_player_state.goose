// Cross-edition player push physics, status effect diff sync, locator bar waypoints,
// and advancement notifications (Java deltas, Bedrock toasts, XP rewards, chat announcements).
namespace crossplay;

import math;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.crossplay.common;
import protocol.crossplay.sync_world;
import entity.player;
import gameplay.experience;
import command.advancement;
import command.advancement_data;
import command.cmd_player_meta;
import command.gamerule;

const GAMEMODE_SPECTATOR:        u8  = 3;
const PLAYER_PUSH_RADIUS:        f64 = 0.9;
const PLAYER_PUSH_VERT_RANGE:    f64 = 1.8;
const PLAYER_PUSH_STRENGTH:      f64 = 0.14;
const PLAYER_PUSH_MAX_SPEED:     f64 = 0.15;
const PLAYER_PUSH_DIST_SQ_EPS:   f64 = 0.000001;
const TICKS_PER_SECOND:          i32 = 20;
const NS_PER_MS:                 i64 = 1000000;
const BEDROCK_EFFECT_ACT_ADD:    u8  = 1;
const BEDROCK_EFFECT_ACT_REMOVE: u8  = 3;

var g_sync_recipe_advs: command::RecipeAdvEvent[>..] = [];

// Server-authoritative cross-edition player-vs-player horizontal push
// (20Hz, radius=0.9, vertical=1.8, strength=0.14, max=0.15, grounded players only).
fn tick_player_push(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    tick: u64,
) {
    let n = pmgr.players.len;
    if n < 2 { return; }
    var active_cnt: i32 = 0;
    for i in n {
        if pmgr.players[i].online && pmgr.players[i].alive && pmgr.players[i].gamemode != GAMEMODE_SPECTATOR {
            active_cnt++;
            if active_cnt >= 2 { break; }
        }
    }
    if active_cnt < 2 { return; }
    let push_rad_sq: f64 = PLAYER_PUSH_RADIUS * PLAYER_PUSH_RADIUS;
    for i in n {
        if !pmgr.players[i].online || !pmgr.players[i].alive || pmgr.players[i].gamemode == GAMEMODE_SPECTATOR { continue; }
        let pi_ground = pmgr.players[i].on_ground;
        var j = i + 1;
        while j < n {
            if !pmgr.players[j].online || !pmgr.players[j].alive || pmgr.players[j].gamemode == GAMEMODE_SPECTATOR {
                j++;
                continue;
            }
            if !pi_ground && !pmgr.players[j].on_ground {
                j++;
                continue;
            }
            let dy = abs(pmgr.players[j].y - pmgr.players[i].y);
            if dy < PLAYER_PUSH_VERT_RANGE {
                let dx = pmgr.players[j].x - pmgr.players[i].x;
                let dz = pmgr.players[j].z - pmgr.players[i].z;
                if abs(dx) < PLAYER_PUSH_RADIUS && abs(dz) < PLAYER_PUSH_RADIUS {
                    let dsq = dx * dx + dz * dz;
                    if dsq < push_rad_sq && dsq >= PLAYER_PUSH_DIST_SQ_EPS {
                        let dist = sqrt(dsq);
                        let f = PLAYER_PUSH_STRENGTH * (1.0 - dist / PLAYER_PUSH_RADIUS);
                        if f > 0.0 {
                            var vx = (dx / dist) * f;
                            var vz = (dz / dist) * f;
                            if vx > PLAYER_PUSH_MAX_SPEED { vx = PLAYER_PUSH_MAX_SPEED; } else if vx < -PLAYER_PUSH_MAX_SPEED { vx = -PLAYER_PUSH_MAX_SPEED; }
                            if vz > PLAYER_PUSH_MAX_SPEED { vz = PLAYER_PUSH_MAX_SPEED; } else if vz < -PLAYER_PUSH_MAX_SPEED { vz = -PLAYER_PUSH_MAX_SPEED; }
                            if pi_ground {
                                match pmgr.players[i].edition {
                                    Java => { java_proto::send_player_motion(jsrv, pmgr.players[i].entity_id, -vx, 0.0, -vz); },
                                    Bedrock => { bedrock_proto::send_player_motion(bsrv, pmgr.players[i].entity_id, (-vx) as f32, 0.0, (-vz) as f32, tick); },
                                }
                            }
                            if pmgr.players[j].on_ground {
                                match pmgr.players[j].edition {
                                    Java => { java_proto::send_player_motion(jsrv, pmgr.players[j].entity_id, vx, 0.0, vz); },
                                    Bedrock => { bedrock_proto::send_player_motion(bsrv, pmgr.players[j].entity_id, vx as f32, 0.0, vz as f32, tick); },
                                }
                            }
                        }
                    }
                }
            }
            j++;
        }
    }
}

// Diff active status effects per player and send UpdateMobEffect/RemoveMobEffect (Java)
// or MobEffect (Bedrock) whenever effects are added or expire.
fn sync_player_effects(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    tick: u64,
) {
    for &p in pmgr.players {
        if !p.online { continue; }
        if p.effects.len == 0 && p.synced_effect_mask == 0
            && p.absorption == p.synced_absorption && p.max_absorption == p.synced_max_absorption {
            continue;
        }
        var cur_mask: u64 = 0;
        for eff in p.effects {
            if eff.effect_id >= 1 && eff.effect_id <= player::EFFECT_MAX && (eff.infinite || eff.duration_ticks > 0) {
                let bit: u64 = (1 as u64) << eff.effect_id;
                cur_mask = cur_mask | bit;
                if (p.synced_effect_mask & bit) == 0 {
                    let wire_dur = if eff.infinite { player::EFFECT_DURATION_INFINITE } else { eff.duration_ticks };
                    let java_flags: u8 = if eff.show_particles { 0x06 } else { 0x04 };
                    match p.edition {
                        Java => {
                            if eff.effect_id == player::EFFECT_ABSORPTION {
                                let abs_flags: u8 = if eff.show_particles { java_packets::COMMAND_EFFECT_FLAGS } else { java_packets::COMMAND_EFFECT_FLAGS & (~0x02 as u8) };
                                java_proto::send_absorption_mob_effect_flags(jsrv, p.entity_id, eff.amplifier, wire_dur, false, abs_flags);
                                java_proto::send_absorption_grant_sync(jsrv, p);
                            } else {
                                let proto_id = player::effect_protocol_id(eff.effect_id);
                                if proto_id >= 0 {
                                    java_proto::send_mob_effect_flags(jsrv, p.entity_id, proto_id, eff.amplifier, wire_dur, false, java_flags);
                                }
                            }
                        },
                        Bedrock => {
                            var dur_sec = if eff.infinite { -1 } else { eff.duration_ticks / TICKS_PER_SECOND };
                            if !eff.infinite && dur_sec < 1 { dur_sec = 1; }
                            bedrock_proto::send_mob_effect_opts(bsrv, p.entity_id, BEDROCK_EFFECT_ACT_ADD, eff.effect_id, eff.amplifier, eff.show_particles, dur_sec, tick);
                        },
                    }
                } else if eff.effect_id == player::EFFECT_ABSORPTION {
                    match p.edition {
                        Java => {
                            if p.absorption != p.synced_absorption {
                                java_proto::send_absorption_metadata(jsrv, p);
                            }
                            if p.max_absorption != p.synced_max_absorption {
                                java_proto::send_absorption_attribute_update(jsrv, p);
                            }
                        },
                        Bedrock => {},
                    }
                }
            }
        }
        let removed = p.synced_effect_mask & (~cur_mask);
        if removed != 0 {
            var eid: u64 = 1;
            while eid <= player::EFFECT_MAX {
                if (removed & ((1 as u64) << eid)) != 0 {
                    match p.edition {
                        Java => {
                            if (eid as u8) == player::EFFECT_ABSORPTION {
                                java_proto::send_absorption_mob_effect(jsrv, p.entity_id, 0, 0, true);
                                java_proto::send_absorption_clear_sync(jsrv, p);
                            } else {
                                let proto_id = player::effect_protocol_id(eid as u8);
                                if proto_id >= 0 {
                                    java_proto::send_mob_effect(jsrv, p.entity_id, proto_id, 0, 0, true);
                                }
                            }
                        },
                        Bedrock => {
                            bedrock_proto::send_mob_effect(bsrv, p.entity_id, BEDROCK_EFFECT_ACT_REMOVE, eid as i32, 0, 0, tick);
                        },
                    }
                }
                eid++;
            }
        }
        p.synced_effect_mask = cur_mask;
        match p.edition {
            Java => {
                if p.absorption != p.synced_absorption {
                    java_proto::send_absorption_metadata(jsrv, p);
                }
                if p.max_absorption != p.synced_max_absorption {
                    java_proto::send_absorption_attribute_update(jsrv, p);
                }
            },
            Bedrock => {},
        }
    }
}

// Include both editions as targets for Java locator bar receivers.
fn sync_locator_bar(jsrv: java_proto::Server&, pmgr: player::Manager&, enabled: bool) -> i32 {
    if !enabled || !has_active_java(jsrv) { return 0; }
    return java_proto::sync_player_waypoints(jsrv, pmgr);
}

// Drain pending per-player advancements, update persisted Player bitmasks, send Java delta
// packets / Bedrock ToastRequest popups, award XP rewards, and broadcast colored chat announcements.
fn flush_advancement_notifications(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
) {
    let has_std = command::has_pending_notifications(command::g_advancements);
    let has_rev = command::has_pending_revokes(command::g_advancements);
    let has_recipe = command::has_pending_recipe_advancements();
    if !has_std && !has_rev && !has_recipe { return; }
    let j_active = has_active_java(jsrv);
    let b_active = has_active_bedrock(bsrv);
    let now_ms = clock_ns() / NS_PER_MS;

    if has_recipe {
        for &p in pmgr.players {
            if !p.online || p.username.len == 0 { continue; }
            command::take_pending_recipe_advancements(p.username, g_sync_recipe_advs);
            if g_sync_recipe_advs.len == 0 { continue; }
            match p.edition {
                Java => {
                    for &c in jsrv.conns {
                        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.entity_id == p.entity_id {
                            g_sync_jpkt.clear();
                            for ev in g_sync_recipe_advs {
                                java_packets::encode_update_advancements_recipe(g_sync_jpkt, ev.adv_id, ev.granted, now_ms);
                            }
                            if g_sync_jpkt.len > 0 {
                                java_proto::send_conn(c, g_sync_jpkt);
                            }
                            break;
                        }
                    }
                },
                Bedrock => {},
            }
            g_sync_recipe_advs.clear();
        }
    }

    if has_rev {
        for &p in pmgr.players {
            if !p.online || p.username.len == 0 { continue; }
            let rev_lo, rev_hi = command::adv_take_pending_revokes(command::g_advancements, p.username);
            if rev_lo == 0 && rev_hi == 0 { continue; }
            let cur_lo, cur_hi = command::adv_get_masks(command::g_advancements, p.username);
            p.adv_mask_lo = cur_lo;
            p.adv_mask_hi = cur_hi;
            match p.edition {
                Java => {
                    g_sync_jpkt.clear();
                    java_packets::encode_update_advancements_revoke(g_sync_jpkt, rev_lo, rev_hi);
                    if g_sync_jpkt.len > 0 {
                        for &c in jsrv.conns {
                            if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.entity_id == p.entity_id {
                                java_proto::send_conn(c, g_sync_jpkt);
                                break;
                            }
                        }
                    }
                },
                Bedrock => {},
            }
        }
    }

    if !has_std { return; }

    for &p in pmgr.players {
        if !p.online || p.username.len == 0 { continue; }
        let pend_lo, pend_hi = command::adv_take_pending(command::g_advancements, p.username);
        if pend_lo == 0 && pend_hi == 0 { continue; }

        let cur_lo, cur_hi = command::adv_get_masks(command::g_advancements, p.username);
        p.adv_mask_lo = cur_lo;
        p.adv_mask_hi = cur_hi;

        var any_toast = false;
        var total_xp: i32 = 0;
        for ai in command::ADV_COUNT {
            if !command::adv_has_bit(pend_lo, pend_hi, ai) { continue; }
            let sp = command::advancement_spec_at(ai);
            if sp.show_toast { any_toast = true; }
            if sp.xp_reward > 0 { total_xp += sp.xp_reward; }
        }

        // Send incremental Java UpdateAdvancements delta to the unlocking Java player.
        match p.edition {
            Java => {
                g_sync_jpkt.clear();
                java_packets::encode_update_advancements_delta(g_sync_jpkt, pend_lo, pend_hi, now_ms, any_toast);
                for &c in jsrv.conns {
                    if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.entity_id == p.entity_id {
                        java_proto::send_conn(c, g_sync_jpkt);
                        break;
                    }
                }
            },
            Bedrock => {},
        }

        // Per-advancement Bedrock ToastRequest + cross-edition colored chat announcements.
        for ai in command::ADV_COUNT {
            if !command::adv_has_bit(pend_lo, pend_hi, ai) { continue; }
            let sp = command::advancement_spec_at(ai);

            if sp.show_toast {
                match p.edition {
                    Bedrock => {
                        let toast_hdr: const u8[:] = if sp.frame_type == command::ADV_FRAME_CHALLENGE {
                            "Challenge Complete!"
                        } else if sp.frame_type == command::ADV_FRAME_GOAL {
                            "Goal Reached!"
                        } else {
                            "Advancement Made!"
                        };
                        g_sync_bpkt.clear();
                        bedrock_packets::encode_toast_request(g_sync_bpkt, toast_hdr, sp.title);
                        for bi in bsrv.peers.len {
                            if bsrv.peers[bi].active && bsrv.peers[bi].spawned && bsrv.peers[bi].entity_id == p.entity_id {
                                bedrock_proto::send_reliable(bsrv, bi, g_sync_bpkt);
                                break;
                            }
                        }
                    },
                    Java => {},
                }
            }

            if command::g_gamerules.announce_advancements && sp.announce_to_chat {
                let verb: const u8[:] = if sp.frame_type == command::ADV_FRAME_CHALLENGE {
                    " has completed the challenge "
                } else if sp.frame_type == command::ADV_FRAME_GOAL {
                    " has reached the goal "
                } else {
                    " has made the advancement "
                };
                if j_active {
                    let jcolor: const u8[:] = if sp.frame_type == command::ADV_FRAME_CHALLENGE {
                        "dark_purple"
                    } else {
                        "green"
                    };
                    var jmsg: u8[>..] = [];
                    format(jmsg, p.username, verb, "[", sp.title, "]");
                    g_sync_jpkt.clear();
                    java_packets::encode_system_chat_colored(g_sync_jpkt, jmsg, jcolor, false);
                    java_proto::broadcast_play(jsrv, g_sync_jpkt);
                }
                if b_active {
                    let bcolor: const u8[:] = if sp.frame_type == command::ADV_FRAME_CHALLENGE {
                        "§5"
                    } else {
                        "§a"
                    };
                    var bmsg: u8[>..] = [];
                    format(bmsg, p.username, verb, bcolor, "[", sp.title, "]§r");
                    g_sync_bpkt.clear();
                    bedrock_packets::encode_text(g_sync_bpkt, bedrock_packets::TEXT_MESSAGE_ONLY, "", bmsg);
                    bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
                }
            }
        }

        // Award challenge XP rewards and sync updated experience bar.
        if total_xp > 0 {
            p.xp_state = experience::add_points(p.xp_state, total_xp);
            match p.edition {
                Java => {
                    g_sync_jpkt.clear();
                    java_packets::encode_set_experience(g_sync_jpkt, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
                    for &c in jsrv.conns {
                        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.entity_id == p.entity_id {
                            java_proto::send_conn(c, g_sync_jpkt);
                            break;
                        }
                    }
                },
                Bedrock => {
                    g_sync_bpkt.clear();
                    bedrock_packets::encode_update_xp_attributes(g_sync_bpkt, p.entity_id as! u64, p.xp_state.level, p.xp_state.progress, 0);
                    for bi in bsrv.peers.len {
                        if bsrv.peers[bi].active && bsrv.peers[bi].spawned && bsrv.peers[bi].entity_id == p.entity_id {
                            bedrock_proto::send_reliable(bsrv, bi, g_sync_bpkt);
                            break;
                        }
                    }
                },
            }
        }
    }
}
