// Java Edition Play-state digging, block-breaking, item drop, and offhand-swap handlers.
namespace java_proto;

import gameplay.blocks;
import gameplay.item;
import gameplay.experience;
import gameplay.loot;
import entity.drops;
import gameplay.container;
import gameplay.anticheat;
import plugin.plugin;
import world.world;
import world.crack;
import world.hunger;
import world.redstone;
import world.randomticks;
import entity.player;
import entity.mob;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;

fn handle_play_player_action(
    s:          Server&,
    c:          JavaConn&,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    let status, bx, by, bz, _, seq, ok = java_packets::decode_player_action(payload);
    if !ok { return; }
    // Exact 26.3 ordinals: 0=START_DESTROY, 1=CHANGE_DESTROY_DIR, 2=ABORT_DESTROY, 3=STOP_DESTROY,
    // 4=DROP_ALL, 5=DROP_ITEM, 6=RELEASE_USE, 7=SWAP_OFFHAND, 8=STAB
    if status >= 0 && status <= 3 {
        var ack: u8[>..] = [];
        java_packets::encode_block_changed_ack(ack, seq);
        send_conn(c, ack);
    }
    if status == 0 || status == 3 {
        pmgr.players[c.player_idx].pending_swing = true;
        var sw_anim: u8[>..] = [];
        java_packets::encode_entity_animation(sw_anim, pmgr.players[c.player_idx].entity_id, 0);
        broadcast_play_except(s, c.fd, sw_anim);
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
                return;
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
            if randomticks::is_log_block(cur_blk) {
                randomticks::notify_log_broken(w, world::DIM_OVERWORLD, bx, by, bz);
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
            } else if cur_blk == blocks::FURNACE || cur_blk == blocks::FURNACE_LIT || container::find_furnace(containers, bx, by, bz) >= 0 {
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
                    let fxp = container::extract_furnace_xp(containers, fidx, w.rng_state);
                    if fxp > 0 {
                        let prev_lvl = pmgr.players[c.player_idx].xp_state.level;
                        pmgr.players[c.player_idx].xp_state = experience::add_points(pmgr.players[c.player_idx].xp_state, fxp);
                        let xs = pmgr.players[c.player_idx].xp_state;
                        let xp_p = pmgr.players[c.player_idx];
                        var fxpk: u8[>..] = [];
                        java_packets::encode_set_experience(fxpk, xs.progress, xs.level, xs.total_xp);
                        if xs.level > prev_lvl {
                            java_packets::encode_sound(fxpk, "minecraft:entity.player.levelup", 7, xp_p.x, xp_p.y, xp_p.z, 0.75, 1.0, 0);
                        } else {
                            java_packets::encode_sound(fxpk, "minecraft:entity.experience_orb.pickup", 7, xp_p.x, xp_p.y, xp_p.z, 0.2, 1.0, 0);
                        }
                        send_conn(c, fxpk);
                    }
                    let _ = container::remove_furnace(containers, bx, by, bz);
                }
            }
            if pmgr.players[c.player_idx].gamemode != 1 {
                var brk_bname: u8[>..] = [];
                blocks::append_name(cur_blk, brk_bname);
                if brk_bname == "minecraft:bee_nest" || brk_bname == "minecraft:beehive" {
                    mob::queue_bee_hive_anger(bx, by, bz, pmgr.players[c.player_idx].entity_id, 2);
                }
                hunger::exhaust_break_block(pmgr.players[c.player_idx].hunger_state);
                let sel_slot = pmgr.players[c.player_idx].selected_slot as i64;
                let held = pmgr.players[c.player_idx].inventory[sel_slot];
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
                if !item::is_empty(held) && item::max_durability(held.item_id) > 0 {
                    let is_tool_or_weapon = match tk {
                        Pickaxe => true,
                        Axe => true,
                        Shovel => true,
                        Sword => true,
                        Shears => true,
                        _ => item::is_hoe(held.item_id),
                    };
                    if is_tool_or_weapon && (blocks::hardness(cur_blk) > 0.0 || with_shears) {
                        let wear: u16 = match tk { Sword => 2, _ => 1 };
                        let broke = item::damage_tool(pmgr.players[c.player_idx].inventory[sel_slot], wear);
                        c.state_id++;
                        var spkt: u8[>..] = [];
                        java_packets::encode_set_container_slot_stack(
                            spkt,
                            0,
                            c.state_id,
                            (36 + sel_slot) as i16,
                            pmgr.players[c.player_idx].inventory[sel_slot],
                        );
                        send_conn(c, spkt);
                        if broke {
                            pmgr.players[c.player_idx].attack_ticks = 0;
                            let bp = pmgr.players[c.player_idx];
                            var bsnd: u8[>..] = [];
                            java_packets::encode_sound(bsnd, "minecraft:entity.item.break", 7, bp.x, bp.y + 1.0, bp.z, 0.8, 0.9, 0);
                            broadcast_play(s, bsnd);
                            var beq: u8[>..] = [];
                            java_packets::encode_set_equipment(beq, bp.entity_id, 0, item::empty_stack());
                            broadcast_play_except(s, c.fd, beq);
                        }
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
                pmgr.players[c.player_idx].attack_ticks = 0;
            } else {
                pmgr.players[c.player_idx].inventory[slot].count -= drop_cnt;
            }
            sync_hotbar(c, pmgr.players[c.player_idx]);
            pmgr.players[c.player_idx].pending_swing = true;
            var drop_vis: u8[>..] = [];
            java_packets::encode_set_equipment(drop_vis, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[slot]);
            java_packets::encode_entity_animation(drop_vis, pmgr.players[c.player_idx].entity_id, 0);
            broadcast_play_except(s, c.fd, drop_vis);
        }
    } else if status == 7 {
        // 7 = SWAP_ITEM_WITH_OFFHAND (F)
        let slot = pmgr.players[c.player_idx].selected_slot as i64;
        let tmp = pmgr.players[c.player_idx].inventory[slot];
        let off = pmgr.players[c.player_idx].inventory[40];
        pmgr.players[c.player_idx].inventory[slot] = off;
        pmgr.players[c.player_idx].inventory[40] = tmp;
        if tmp.item_id != off.item_id || tmp.count != off.count || tmp.durability != off.durability {
            pmgr.players[c.player_idx].attack_ticks = 0;
        }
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
