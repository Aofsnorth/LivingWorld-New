// Java Edition Play-state movement, digging, block placement, and block-use handlers.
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
import gameplay.experience;
import gameplay.loot;
import entity.drops;
import gameplay.permission;
import command.command;
import gameplay.crafting;
import gameplay.container;
import gameplay.anticheat;
import plugin.plugin;
import world.world;
import world.crack;
import world.hunger;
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

fn handle_play_world(
    s:          Server&,
    c:          JavaConn&,
    pid:        i32,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) -> bool {
    if pid == java_packets::SB_PLAY_MOVE_POS {
        let nx, ny, nz, on_ground, ok = java_packets::decode_move_pos(payload);
        if ok {
            let p0 = pmgr.players[c.player_idx];
            let ac_exempt = p0.gamemode == 1 || p0.gamemode == 3 || p0.ac_profile.exempt;
            if !anticheat::check_player_move(p0.username, p0.x, p0.y, p0.z, nx, ny, nz, p0.yaw, p0.pitch, p0.sprinting, on_ground, ac_exempt) {
                var sb: u8[>..] = [];
                java_packets::encode_sync_player_pos(sb, p0.x, p0.y, p0.z, p0.yaw, p0.pitch, 999);
                send_conn(c, sb);
                return true;
            }
            let fdmg = player::update_movement_in_world(pmgr.players[c.player_idx], w, nx, ny, nz, on_ground);
            if fdmg > 0.0 {
                var hpkt: u8[>..] = [];
                let p = pmgr.players[c.player_idx];
                java_packets::encode_set_health(hpkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
                send_conn(c, hpkt);
                var hurt: u8[>..] = [];
                java_packets::encode_hurt_animation(hurt, p.entity_id, 0.0);
                let fall_snd: const u8[:] = if fdmg > 4.0 { "minecraft:entity.player.big_fall" } else { "minecraft:entity.player.small_fall" };
                java_packets::encode_sound(hurt, fall_snd, 7, p.x, p.y, p.z, 1.0, 1.0, 0);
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
            var mv: u8[>..] = [];
            java_packets::encode_entity_position_sync(mv, pmgr.players[c.player_idx].entity_id, nx, ny, nz, pmgr.players[c.player_idx].yaw, pmgr.players[c.player_idx].pitch, on_ground);
            broadcast_play_except(s, c.fd, mv);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_POS_ROT {
        let nx, ny, nz, yaw, pitch, on_ground, ok = java_packets::decode_move_pos_rot(payload);
        if ok {
            let p0 = pmgr.players[c.player_idx];
            let ac_exempt = p0.gamemode == 1 || p0.gamemode == 3 || p0.ac_profile.exempt;
            if !anticheat::check_player_move(p0.username, p0.x, p0.y, p0.z, nx, ny, nz, yaw, pitch, p0.sprinting, on_ground, ac_exempt) {
                var sb: u8[>..] = [];
                java_packets::encode_sync_player_pos(sb, p0.x, p0.y, p0.z, p0.yaw, p0.pitch, 999);
                send_conn(c, sb);
                return true;
            }
            pmgr.players[c.player_idx].yaw = yaw;
            pmgr.players[c.player_idx].pitch = pitch;
            let fdmg = player::update_movement_in_world(pmgr.players[c.player_idx], w, nx, ny, nz, on_ground);
            if fdmg > 0.0 {
                var hpkt: u8[>..] = [];
                let p = pmgr.players[c.player_idx];
                java_packets::encode_set_health(hpkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
                send_conn(c, hpkt);
                var hurt: u8[>..] = [];
                java_packets::encode_hurt_animation(hurt, p.entity_id, 0.0);
                let fall_snd: const u8[:] = if fdmg > 4.0 { "minecraft:entity.player.big_fall" } else { "minecraft:entity.player.small_fall" };
                java_packets::encode_sound(hurt, fall_snd, 7, p.x, p.y, p.z, 1.0, 1.0, 0);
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
            var mv: u8[>..] = [];
            java_packets::encode_entity_position_sync(mv, pmgr.players[c.player_idx].entity_id, nx, ny, nz, yaw, pitch, on_ground);
            java_packets::encode_rotate_head(mv, pmgr.players[c.player_idx].entity_id, yaw);
            broadcast_play_except(s, c.fd, mv);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_ROT {
        let yaw, pitch, on_ground, ok = java_packets::decode_move_rot(payload);
        if ok {
            pmgr.players[c.player_idx].yaw = yaw;
            pmgr.players[c.player_idx].pitch = pitch;
            pmgr.players[c.player_idx].on_ground = on_ground;
            var rot: u8[>..] = [];
            java_packets::encode_move_entity_rot(rot, pmgr.players[c.player_idx].entity_id, yaw, pitch, on_ground);
            java_packets::encode_rotate_head(rot, pmgr.players[c.player_idx].entity_id, yaw);
            broadcast_play_except(s, c.fd, rot);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_STATUS {
        let og, ok = java_packets::decode_move_status(payload);
        if ok {
            pmgr.players[c.player_idx].on_ground = og;
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_COMMAND {
        // Exact Java 26.3 ServerboundPlayerCommandPacket.Action ordinals:
        // 0=STOP_SLEEPING, 1=START_SPRINTING, 2=STOP_SPRINTING, 3=START_RIDING_JUMP, 4=STOP_RIDING_JUMP, 5=OPEN_INVENTORY, 6=START_FALL_FLYING
        let _, action, _, ok = java_packets::decode_player_command(payload);
        if ok {
            var changed = false;
            if action == 1 && !pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = true;
                changed = true;
            } else if action == 2 && pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = false;
                changed = true;
            }
            if changed {
                pmgr.players[c.player_idx].meta_dirty = true;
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
            if sneaking && pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = false;
                changed = true;
            } else if (flags & 0x40) != 0 && (flags & 0x01) != 0 && !sneaking && !pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = true;
                changed = true;
            } else if (flags & 0x01) == 0 && pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = false;
                changed = true;
            }
            if changed {
                pmgr.players[c.player_idx].meta_dirty = true;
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
                    let reach_ok = anticheat::check_player_block_reach(
                        pmgr.players[c.player_idx].x,
                        pmgr.players[c.player_idx].y,
                        pmgr.players[c.player_idx].z,
                        bx,
                        by,
                        bz,
                        pmgr.players[c.player_idx].gamemode == 1,
                        pmgr.players[c.player_idx].ac_profile,
                    );
                    if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockBreak, pmgr.players[c.player_idx].username, bx, by, bz, cur_blk) {
                        var rb: u8[>..] = [];
                        java_packets::encode_block_update(rb, bx, by, bz, cur_blk);
                        send_conn(c, rb);
                        return true;
                    }
                    world::set_block(w, bx, by, bz, blocks::AIR);
                    broadcast_block_update(s, bx, by, bz, blocks::AIR);
                    if s.pending_effects.len < 32 {
                        s.pending_effects.push(JavaEffectRelay { kind: 1, entity_id: c.entity_id, x: bx, y: by, z: bz, data: 10 });
                    }
                    if s.pending_effects.len < 32 {
                        s.pending_effects.push(JavaEffectRelay { kind: 2, entity_id: c.entity_id, x: bx, y: by, z: bz, data: cur_blk });
                    }
                    // Clear paired upper/lower half of 2-block-tall plants (matches Bedrock break_block_bedrock).
                    if blocks::is_double_plant(cur_blk) {
                        var cur_name: u8[>..] = [];
                        blocks::append_name(cur_blk, cur_name);
                        let dys: i32[2] = [1, -1];
                        for di in 2 {
                            let oy = by + dys[di];
                            if oy < -64 || oy > 319 { continue; }
                            let ob = world::get_block(w, bx, oy, bz);
                            if ob == blocks::AIR { continue; }
                            var oname: u8[>..] = [];
                            blocks::append_name(ob, oname);
                            if oname == cur_name {
                                world::set_block(w, bx, oy, bz, blocks::AIR);
                                broadcast_block_update(s, bx, oy, bz, blocks::AIR);
                                if s.pending_effects.len < 32 {
                                    s.pending_effects.push(JavaEffectRelay { kind: 2, entity_id: c.entity_id, x: bx, y: oy, z: bz, data: ob });
                                }
                            }
                        }
                    }
                    var popped_list: crack::PoppedBlock[>..] = [];
                    let _ = crack::cascade_support_break_collect(w, bx, by, bz, popped_list);
                    for pb in popped_list {
                        broadcast_block_update(s, pb.x, pb.y, pb.z, blocks::AIR);
                        if pb.drop_loot {
                            let pld = loot::eval_block_loot(pb.old_state, false, 0, w.rng_state);
                            if !item::is_empty(pld.stack) {
                                let _ = drops::spawn(drop_store, pb.x + 0.5, pb.y + 0.5, pb.z + 0.5, pld.stack);
                            }
                        }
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
                                    let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, st);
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
                        hunger::exhaust_break_block(pmgr.players[c.player_idx].hunger_state);
                        let held = pmgr.players[c.player_idx].inventory[pmgr.players[c.player_idx].selected_slot];
                        var tk = blocks::ToolKind.None;
                        var tier: u8 = 0;
                        var with_shears = false;
                        if !item::is_empty(held) {
                            let ip = item::props(held.item_id);
                            tk = ip.tool_kind;
                            tier = ip.tool_tier;
                            with_shears = match tk { Shears => true, _ => false };
                        }
                        if blocks::can_harvest(cur_blk, tk, tier) {
                            var out_drops: item::ItemStack[>..] = [];
                            let xp = loot::eval_block_loot_with_tool(cur_blk, with_shears, false, 0, w.rng_state, out_drops);
                            for ds in out_drops {
                                if !item::is_empty(ds) {
                                    let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, ds);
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
                    }
                }
            } else if status == 4 || status == 5 {
                // 4 = DROP_ALL_ITEMS (Ctrl+Q), 5 = DROP_ITEM (Q)
                let slot = pmgr.players[c.player_idx].selected_slot as i64;
                let held = pmgr.players[c.player_idx].inventory[slot];
                if !item::is_empty(held) {
                    let drop_cnt: u8 = if status == 4 { held.count } else { 1 };
                    let dstack = item::ItemStack { item_id: held.item_id, count: drop_cnt, durability: held.durability };
                    let p = pmgr.players[c.player_idx];
                    let _ = drops::spawn_from_player(
                        drop_store,
                        p.x,
                        p.y + 1.32,
                        p.z,
                        p.pitch,
                        p.yaw,
                        dstack,
                    );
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
                var eq: u8[>..] = [];
                java_packets::encode_set_equipment(eq, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[slot]);
                java_packets::encode_set_equipment(eq, pmgr.players[c.player_idx].entity_id, 1, pmgr.players[c.player_idx].inventory[40]);
                broadcast_play_except(s, c.fd, eq);
            } else if status == 8 {
                // 8 = STAB
                pmgr.players[c.player_idx].pending_swing = true;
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
                var tname: u8[>..] = [];
                blocks::append_name(target_blk, tname);
                if target_blk == blocks::CRAFTING_TABLE || tname == "minecraft:crafting_table" {
                    c.open_window_id = 1;
                    c.open_window_type = 12; // Crafting 3x3
                    for i in 9 { c.craft_grid[i] = item::empty_stack(); }
                    var open_pkt: u8[>..] = [];
                    java_packets::encode_open_screen(open_pkt, 1, 12, "Crafting");
                    send_conn(c, open_pkt);
                    return true;
                }
                let is_shulker = tname.len >= 11 && tname[tname.len - 11..] == "shulker_box";
                if target_blk == blocks::CHEST || tname == "minecraft:chest" || tname == "minecraft:trapped_chest" || tname == "minecraft:barrel" || tname == "minecraft:ender_chest" || is_shulker {
                    let wtype: i32 = if is_shulker { 20 } else { 2 };
                    let title: const u8[:] = if tname == "minecraft:barrel" {
                        "Barrel"
                    } else if tname == "minecraft:ender_chest" {
                        "Ender Chest"
                    } else if is_shulker {
                        "Shulker Box"
                    } else {
                        "Chest"
                    };
                    c.open_window_id = 1;
                    c.open_window_type = wtype;
                    c.open_bx = bx;
                    c.open_by = by;
                    c.open_bz = bz;
                    let cidx = container::ensure_chest(containers, bx, by, bz);
                    var open_pkt: u8[>..] = [];
                    java_packets::encode_open_screen(open_pkt, 1, wtype, title);
                    for si in 27 {
                        let st = containers.chests[cidx].slots[si];
                        java_packets::encode_set_container_slot(open_pkt, 1, c.state_id, si as i16, st.item_id, st.count);
                    }
                    send_conn(c, open_pkt);
                    return true;
                }
                if target_blk == blocks::FURNACE || target_blk == blocks::FURNACE_LIT || tname == "minecraft:furnace" || tname == "minecraft:blast_furnace" || tname == "minecraft:smoker" {
                    let wtype: i32 = if tname == "minecraft:blast_furnace" {
                        10
                    } else if tname == "minecraft:smoker" {
                        22
                    } else {
                        14
                    };
                    let title: const u8[:] = if wtype == 10 {
                        "Blast Furnace"
                    } else if wtype == 22 {
                        "Smoker"
                    } else {
                        "Furnace"
                    };
                    let fkind = if wtype == 10 {
                        container::FurnaceKind.BlastFurnace
                    } else if wtype == 22 {
                        container::FurnaceKind.Smoker
                    } else {
                        container::FurnaceKind.Regular
                    };
                    c.open_window_id = 1;
                    c.open_window_type = wtype;
                    c.open_bx = bx;
                    c.open_by = by;
                    c.open_bz = bz;
                    let fidx = container::ensure_furnace_kind(containers, bx, by, bz, fkind);
                    let f = containers.furnaces[fidx];
                    var open_pkt: u8[>..] = [];
                    java_packets::encode_open_screen(open_pkt, 1, wtype, title);
                    java_packets::encode_set_container_slot(open_pkt, 1, c.state_id, 0, f.input.item_id, f.input.count);
                    java_packets::encode_set_container_slot(open_pkt, 1, c.state_id, 1, f.fuel.item_id, f.fuel.count);
                    java_packets::encode_set_container_slot(open_pkt, 1, c.state_id, 2, f.output.item_id, f.output.count);
                    java_packets::encode_set_container_data(open_pkt, 1, 0, f.burn_ticks as i16);
                    java_packets::encode_set_container_data(open_pkt, 1, 1, f.burn_max as i16);
                    java_packets::encode_set_container_data(open_pkt, 1, 2, f.cook_ticks as i16);
                    java_packets::encode_set_container_data(open_pkt, 1, 3, container::cook_time_for(f.kind) as i16);
                    send_conn(c, open_pkt);
                    return true;
                }
                if tname == "minecraft:enchanting_table" {
                    c.open_window_id = 1;
                    c.open_window_type = 13; // Enchanting Table
                    c.open_bx = bx;
                    c.open_by = by;
                    c.open_bz = bz;
                    c.enchant_slots[0] = item::empty_stack();
                    c.enchant_slots[1] = item::empty_stack();
                    // Count bookshelves in vanilla 5x5x2 ring (distance 2 horizontally, dy 0..1)
                    var shelves: i32 = 0;
                    var dz:      i32 = -2;
                    while dz <= 2 {
                        var dx: i32 = -2;
                        while dx <= 2 {
                            if dx == -2 || dx == 2 || dz == -2 || dz == 2 {
                                for dy in 2 {
                                    var sname: u8[>..] = [];
                                    blocks::append_name(world::get_block(w, bx + dx, by + dy as i32, bz + dz), sname);
                                    if sname == "minecraft:bookshelf" { shelves++; }
                                }
                            }
                            dx++;
                        }
                        dz++;
                    }
                    c.enchant_bookshelves = if shelves > 15 { 15 } else { shelves };
                    var open_pkt: u8[>..] = [];
                    java_packets::encode_open_screen(open_pkt, 1, 13, "Enchant");
                    send_conn(c, open_pkt);
                    return true;
                }
                if redstone::interact_block(w, bx, by, bz) {
                    let new_st = world::get_block(w, bx, by, bz);
                    broadcast_block_update(s, bx, by, bz, new_st);
                    trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
                    return true;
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
                    return true;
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
                    let place_reach_ok = anticheat::check_player_block_reach(
                        pmgr.players[c.player_idx].x,
                        pmgr.players[c.player_idx].y,
                        pmgr.players[c.player_idx].z,
                        px,
                        py,
                        pz,
                        pmgr.players[c.player_idx].gamemode == 1,
                        pmgr.players[c.player_idx].ac_profile,
                    );
                    if !place_reach_ok || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, final_id) {
                        var rb: u8[>..] = [];
                        java_packets::encode_block_update(rb, px, py, pz, existing);
                        send_conn(c, rb);
                        return true;
                    }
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
    } else {
        return false;
    }
    return true;
}
