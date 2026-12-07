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
import world.chunk;
import world.world;
import world.crack;
import world.hunger;
import world.redstone;
import world.randomticks;
import world.interact;
import entity.player;
import entity.mob;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;
import protocol.java.play_world_place;

// Reusable alias-safe scratch buffers (cleared upfront before reuse).
var _jbreak_pkt_buf:        u8[>..]                          = [];
var _jbreak_cur_name_buf:   u8[>..]                          = [];
var _jbreak_other_name_buf: u8[>..]                          = [];
var _jbreak_popped_buf:     crack::PoppedBlock[>..]          = [];
var _jbreak_drops_buf:      item::ItemStack[>..]             = [];
var _jbreak_campfire_drops: container::CampfireCookDrop[>..] = [];

fn jvwb_dim_y_in_bounds(dim: i32, y: i32) -> bool {
    return y >= chunk::dim_min_y(dim) && y <= chunk::dim_max_y(dim);
}

fn jvwb_send_block_ack(c: JavaConn&, seq: i32) {
    _jbreak_pkt_buf.clear();
    java_packets::encode_block_changed_ack(_jbreak_pkt_buf, seq);
    send_conn(c, _jbreak_pkt_buf);
}

fn jvwb_reject_block_break(c: JavaConn&, bx: i32, by: i32, bz: i32, cur_blk: u16, seq: i32) {
    _jbreak_pkt_buf.clear();
    java_packets::encode_block_update(_jbreak_pkt_buf, bx, by, bz, cur_blk);
    java_packets::encode_block_changed_ack(_jbreak_pkt_buf, seq);
    send_conn(c, _jbreak_pkt_buf);
}

fn jvwb_creative_item_blocks_destroy(held: item::ItemStack) -> bool {
    if item::is_empty(held) { return false; }
    let ip = item::props(held.item_id);
    let is_sword = match ip.tool_kind { Sword => true, _ => false };
    if is_sword { return true; }
    return ip.name == "minecraft:trident"
        || ip.name == "minecraft:mace"
        || ip.name == "minecraft:debug_stick";
}

fn handle_play_player_action(
    s:          Server&,
    c:          JavaConn&,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p .= pmgr.players[pidx];
    let status, bx, by, bz, _, seq, ok = java_packets::decode_player_action(payload);
    if !ok { return; }
    // Exact 26.3 ordinals: 0=START_DESTROY, 1=CHANGE_DESTROY_DIR, 2=ABORT_DESTROY, 3=STOP_DESTROY,
    // 4=DROP_ALL, 5=DROP_ITEM, 6=RELEASE_USE, 7=SWAP_OFFHAND, 8=STAB
    if status >= 0 && status <= 3 {
        if !p.alive || p.health <= 0.0 || !jvwb_dim_y_in_bounds(p.dim, by) {
            jvwb_send_block_ack(c, seq);
            return;
        }
        if (status == 0 || status == 3) && p.gamemode != GM_SPECTATOR {
            p.pending_swing = true;
            _jbreak_pkt_buf.clear();
            java_packets::encode_entity_animation(_jbreak_pkt_buf, p.entity_id, 0);
            broadcast_play_except_dim(s, pmgr, p.dim, c.fd, _jbreak_pkt_buf);
        }
        let cur_blk = world::get_block_dim(w, p.dim, bx, by, bz);
        let blk_hardness = blocks::hardness(cur_blk);
        let instant_zero = !blocks::is_air_like(cur_blk) && !blocks::is_liquid(cur_blk) && blk_hardness == 0.0;
        if status == 3 || (status == 0 && (p.gamemode == GM_CREATIVE || instant_zero)) {
            if !blocks::is_air_like(cur_blk) {
                if blocks::is_liquid(cur_blk) {
                    jvwb_reject_block_break(c, bx, by, bz, cur_blk, seq);
                    return;
                }
                let sel_slot: i64 = if p.selected_slot < player::HOTBAR_SIZE { p.selected_slot } else { 0 };
                let held = p.inventory[sel_slot];
                // Adventure (2) and Spectator (3) cannot break blocks; Creative cannot break with weapons/debug_stick;
                // non-Creative cannot break unbreakable blocks (hardness < 0.0).
                let can_break_mode = (p.gamemode == GM_CREATIVE && !jvwb_creative_item_blocks_destroy(held))
                    || (p.gamemode != GM_CREATIVE
                        && p.gamemode != GM_ADVENTURE
                        && p.gamemode != GM_SPECTATOR
                        && blk_hardness >= 0.0
                        && cur_blk != blocks::BEDROCK);
                if !can_break_mode {
                    jvwb_reject_block_break(c, bx, by, bz, cur_blk, seq);
                    return;
                }
                let eye_h = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
                let reach_ok = within_block_interact_reach(p, bx, by, bz)
                    && anticheat::check_player_block_reach_dim_eye(
                        p.dim,
                        p.x,
                        p.y,
                        p.z,
                        eye_h,
                        p.dim,
                        bx,
                        by,
                        bz,
                        p.gamemode == GM_CREATIVE,
                        p.ac_profile,
                    );
                if !reach_ok
                    || is_java_spawn_protected(s, w, p.dim, p.username, bx, bz)
                    || !plugin::emit_block(plugin::EventKind.BlockBreak, p.username, bx, by, bz, cur_blk) {
                    jvwb_reject_block_break(c, bx, by, bz, cur_blk, seq);
                    return;
                }
                world::set_block_dim(w, p.dim, bx, by, bz, blocks::AIR);
                broadcast_block_update_dim(s, pmgr, p.dim, bx, by, bz, blocks::AIR);
                if s.pending_effects.len < 32 {
                    s.pending_effects.push(JavaEffectRelay { kind: 1, entity_id: c.entity_id, x: bx, y: by, z: bz, data: 10, dim: p.dim });
                }
                if s.pending_effects.len < 32 {
                    s.pending_effects.push(JavaEffectRelay { kind: 2, entity_id: c.entity_id, x: bx, y: by, z: bz, data: cur_blk, dim: p.dim });
                }
                // Clear paired upper/lower half of 2-block-tall plants (matches Bedrock break_block_bedrock).
                if blocks::is_double_plant(cur_blk) {
                    _jbreak_cur_name_buf.clear();
                    blocks::append_name(cur_blk, _jbreak_cur_name_buf);
                    let dys: i32[2] = [1, -1];
                    for di in 2 {
                        let oy = by + dys[di];
                        if !jvwb_dim_y_in_bounds(p.dim, oy) { continue; }
                        let ob = world::get_block_dim(w, p.dim, bx, oy, bz);
                        if ob == blocks::AIR { continue; }
                        _jbreak_other_name_buf.clear();
                        blocks::append_name(ob, _jbreak_other_name_buf);
                        if _jbreak_other_name_buf == _jbreak_cur_name_buf {
                            world::set_block_dim(w, p.dim, bx, oy, bz, blocks::AIR);
                            broadcast_block_update_dim(s, pmgr, p.dim, bx, oy, bz, blocks::AIR);
                            if s.pending_effects.len < 32 {
                                s.pending_effects.push(JavaEffectRelay { kind: 2, entity_id: c.entity_id, x: bx, y: oy, z: bz, data: ob, dim: p.dim });
                            }
                        }
                    }
                }
                _jbreak_popped_buf.clear();
                let _ = crack::cascade_support_break_collect_dim(w, p.dim, bx, by, bz, _jbreak_popped_buf);
                for pb in _jbreak_popped_buf {
                    broadcast_block_update_dim(s, pmgr, pb.dim, pb.x, pb.y, pb.z, blocks::AIR);
                    if pb.drop_loot {
                        let pld = loot::eval_block_loot(pb.old_state, false, 0, w.rng_state);
                        if !item::is_empty(pld.stack) {
                            let _ = drops::spawn_dim(drop_store, pb.dim, pb.x + 0.5, pb.y + 0.5, pb.z + 0.5, pld.stack);
                        }
                    }
                }
                if redstone::is_redstone_block(cur_blk) {
                    trigger_redstone_and_tnt_dim(s, w, pmgr, p.dim, bx, by, bz);
                }
                if randomticks::is_log_block(cur_blk) {
                    randomticks::notify_log_broken(w, p.dim, bx, by, bz);
                }
                if cur_blk == blocks::CHEST || container::find_chest_dim(containers, p.dim, bx, by, bz) >= 0 {
                    let cidx = container::find_chest_dim(containers, p.dim, bx, by, bz);
                    if cidx >= 0 && cidx < containers.chests.len {
                        let ch .= containers.chests[cidx];
                        for si in 27 {
                            let st = ch.slots[si];
                            if !item::is_empty(st) {
                                let _ = drops::spawn_dim(drop_store, p.dim, bx + 0.5, by + 0.5, bz + 0.5, st);
                            }
                        }
                        let _ = container::remove_chest_dim(containers, p.dim, bx, by, bz);
                    }
                } else if cur_blk == blocks::FURNACE || cur_blk == blocks::FURNACE_LIT || container::find_furnace_dim(containers, p.dim, bx, by, bz) >= 0 {
                    let fidx = container::find_furnace_dim(containers, p.dim, bx, by, bz);
                    if fidx >= 0 && fidx < containers.furnaces.len {
                        let fn_ent .= containers.furnaces[fidx];
                        if !item::is_empty(fn_ent.input) {
                            let _ = drops::spawn_dim(drop_store, p.dim, bx + 0.5, by + 0.5, bz + 0.5, fn_ent.input);
                        }
                        if !item::is_empty(fn_ent.fuel) {
                            let _ = drops::spawn_dim(drop_store, p.dim, bx + 0.5, by + 0.5, bz + 0.5, fn_ent.fuel);
                        }
                        if !item::is_empty(fn_ent.output) {
                            let _ = drops::spawn_dim(drop_store, p.dim, bx + 0.5, by + 0.5, bz + 0.5, fn_ent.output);
                        }
                        let fxp = container::extract_furnace_xp(containers, fidx, w.rng_state);
                        if fxp > 0 {
                            let prev_lvl = p.xp_state.level;
                            p.xp_state = experience::add_points(p.xp_state, fxp);
                            let xs = p.xp_state;
                            _jbreak_pkt_buf.clear();
                            java_packets::encode_set_experience(_jbreak_pkt_buf, xs.progress, xs.level, xs.total_xp);
                            if xs.level > prev_lvl {
                                java_packets::encode_sound(_jbreak_pkt_buf, "minecraft:entity.player.levelup", 7, p.x, p.y, p.z, 0.75, 1.0, 0);
                            } else {
                                java_packets::encode_sound(_jbreak_pkt_buf, "minecraft:entity.experience_orb.pickup", 7, p.x, p.y, p.z, 0.2, 1.0, 0);
                            }
                            send_conn(c, _jbreak_pkt_buf);
                        }
                        let _ = container::remove_furnace_dim(containers, p.dim, bx, by, bz);
                    }
                } else if container::find_campfire_dim(containers, p.dim, bx, by, bz) >= 0 {
                    _jbreak_campfire_drops.clear();
                    let _ = container::campfire_pop_all_dim(containers, p.dim, bx, by, bz, _jbreak_campfire_drops);
                    for ci in _jbreak_campfire_drops.len {
                        let cd = _jbreak_campfire_drops[ci];
                        if !item::is_empty(cd.item) {
                            let _ = drops::spawn_dim(drop_store, p.dim, bx + 0.5, by + 0.5, bz + 0.5, cd.item);
                        }
                    }
                    let _ = container::remove_campfire_dim(containers, p.dim, bx, by, bz);
                } else if container::find_hopper_dim(containers, p.dim, bx, by, bz) >= 0 {
                    let hidx = container::find_hopper_dim(containers, p.dim, bx, by, bz);
                    if hidx >= 0 && hidx < containers.hoppers.len {
                        let hp .= containers.hoppers[hidx];
                        for si in container::HOPPER_SLOTS {
                            let st = hp.slots[si];
                            if !item::is_empty(st) {
                                let _ = drops::spawn_dim(drop_store, p.dim, bx + 0.5, by + 0.5, bz + 0.5, st);
                            }
                        }
                        let _ = container::remove_hopper_dim(containers, p.dim, bx, by, bz);
                    }
                } else if container::find_dispenser_dim(containers, p.dim, bx, by, bz) >= 0 {
                    let didx = container::find_dispenser_dim(containers, p.dim, bx, by, bz);
                    if didx >= 0 && didx < containers.dispensers.len {
                        let dp .= containers.dispensers[didx];
                        for si in container::DISPENSER_SLOTS {
                            let st = dp.slots[si];
                            if !item::is_empty(st) {
                                let _ = drops::spawn_dim(drop_store, p.dim, bx + 0.5, by + 0.5, bz + 0.5, st);
                            }
                        }
                        let _ = container::remove_dispenser_dim(containers, p.dim, bx, by, bz);
                    }
                } else if container::find_bookshelf_dim(containers, p.dim, bx, by, bz) >= 0 {
                    let bsidx = container::find_bookshelf_dim(containers, p.dim, bx, by, bz);
                    if bsidx >= 0 && bsidx < containers.bookshelves.len {
                        let bs .= containers.bookshelves[bsidx];
                        for si in 6 {
                            let st = bs.slots[si];
                            if !item::is_empty(st) {
                                let _ = drops::spawn_dim(drop_store, p.dim, bx + 0.5, by + 0.5, bz + 0.5, st);
                            }
                        }
                        let _ = container::remove_bookshelf_dim(containers, p.dim, bx, by, bz);
                    }
                } else if container::find_decorated_pot_dim(containers, p.dim, bx, by, bz) >= 0 {
                    let ptidx = container::find_decorated_pot_dim(containers, p.dim, bx, by, bz);
                    if ptidx >= 0 && ptidx < containers.pots.len {
                        let st = containers.pots[ptidx].item;
                        if !item::is_empty(st) {
                            let _ = drops::spawn_dim(drop_store, p.dim, bx + 0.5, by + 0.5, bz + 0.5, st);
                        }
                        let _ = container::remove_decorated_pot_dim(containers, p.dim, bx, by, bz);
                    }
                } else {
                    let be_name = blocks::props(cur_blk).name;
                    if be_name == "minecraft:jukebox" && redstone::get_prop_bool(cur_blk, "has_record") {
                        let disc_id = interact::take_jukebox_disc_dim(p.dim, bx, by, bz);
                        if disc_id != item::ITEM_AIR {
                            let _ = drops::spawn_dim(drop_store, p.dim, bx + 0.5, by + 0.5, bz + 0.5, item::ItemStack { item_id: disc_id, count: 1 });
                        }
                    } else if be_name == "minecraft:lectern" && redstone::get_prop_bool(cur_blk, "has_book") {
                        let book_id = interact::take_lectern_book_dim(p.dim, bx, by, bz);
                        if book_id != item::ITEM_AIR {
                            let _ = drops::spawn_dim(drop_store, p.dim, bx + 0.5, by + 0.5, bz + 0.5, item::ItemStack { item_id: book_id, count: 1 });
                        }
                    }
                }
                if p.gamemode != GM_CREATIVE {
                    let brk_bname = blocks::props(cur_blk).name;
                    if brk_bname == "minecraft:bee_nest" || brk_bname == "minecraft:beehive" {
                        mob::queue_bee_hive_anger_dim(p.dim, bx, by, bz, p.entity_id, 2);
                    }
                    hunger::exhaust_break_block(p.hunger_state);
                    var tk = blocks::ToolKind.None;
                    var tier:    u8  = 0;
                    var atk_dmg: f64 = 0.0;
                    var with_shears = false;
                    if !item::is_empty(held) {
                        let ip = item::props(held.item_id);
                        tk = ip.tool_kind;
                        tier = ip.tool_tier;
                        atk_dmg = ip.attack_damage;
                        with_shears = match tk { Shears => true, _ => false };
                    }
                    if blocks::can_harvest(cur_blk, tk, tier) {
                        _jbreak_drops_buf.clear();
                        let xp = loot::eval_block_loot_with_tool(cur_blk, with_shears, false, 0, w.rng_state, _jbreak_drops_buf);
                        for ds in _jbreak_drops_buf {
                            if !item::is_empty(ds) {
                                let _ = drops::spawn_dim(drop_store, p.dim, bx + 0.5, by + 0.5, bz + 0.5, ds);
                            }
                        }
                        if xp > 0 {
                            let prev_lvl = p.xp_state.level;
                            p.xp_state = experience::add_points(p.xp_state, xp);
                            let xs = p.xp_state;
                            _jbreak_pkt_buf.clear();
                            java_packets::encode_set_experience(_jbreak_pkt_buf, xs.progress, xs.level, xs.total_xp);
                            if xs.level > prev_lvl {
                                java_packets::encode_sound(_jbreak_pkt_buf, "minecraft:entity.player.levelup", 7, p.x, p.y, p.z, 0.75, 1.0, 0);
                            } else {
                                java_packets::encode_sound(_jbreak_pkt_buf, "minecraft:entity.experience_orb.pickup", 7, p.x, p.y, p.z, 0.2, 1.0, 0);
                            }
                            send_conn(c, _jbreak_pkt_buf);
                        }
                    }
                    if !item::is_empty(held) && item::max_durability(held.item_id) > 0 && item::armor_slot(held.item_id) == 0 {
                        let is_tool = match tk {
                            Pickaxe => true,
                            Axe => true,
                            Shovel => true,
                            Shears => true,
                            _ => item::is_hoe(held.item_id),
                        };
                        let is_weapon = match tk {
                            Sword => true,
                            _ => !is_tool && atk_dmg > 1.0,
                        };
                        if (is_tool || is_weapon) && (blk_hardness > 0.0 || with_shears) {
                            let wear: u16 = if is_weapon { 2 } else { 1 };
                            let broke = item::damage_tool(p.inventory[sel_slot], wear);
                            c.state_id++;
                            _jbreak_pkt_buf.clear();
                            java_packets::encode_set_container_slot_stack(
                                _jbreak_pkt_buf,
                                0,
                                c.state_id,
                                (36 + sel_slot) as i16,
                                p.inventory[sel_slot],
                            );
                            send_conn(c, _jbreak_pkt_buf);
                            if broke {
                                p.attack_ticks = 0;
                                _jbreak_pkt_buf.clear();
                                java_packets::encode_sound(_jbreak_pkt_buf, "minecraft:entity.item.break", 7, p.x, p.y + 1.0, p.z, 0.8, 0.9, 0);
                                broadcast_play_dim(s, pmgr, p.dim, _jbreak_pkt_buf);
                                _jbreak_pkt_buf.clear();
                                java_packets::encode_set_equipment(_jbreak_pkt_buf, p.entity_id, 0, p.inventory[sel_slot]);
                                broadcast_play_except_dim(s, pmgr, p.dim, c.fd, _jbreak_pkt_buf);
                            }
                        }
                    }
                }
            }
        }
        jvwb_send_block_ack(c, seq);
    } else if status == 4 || status == 5 {
        // 4 = DROP_ALL_ITEMS (Ctrl+Q), 5 = DROP_ITEM (Q)
        if !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { return; }
        let slot: i64 = if p.selected_slot < player::HOTBAR_SIZE { p.selected_slot } else { 0 };
        let held = p.inventory[slot];
        if !item::is_empty(held) {
            let drop_cnt: u8 = if status == 4 { held.count } else { 1 };
            let dstack = item::ItemStack { item_id: held.item_id, count: drop_cnt, durability: held.durability, potion_id: held.potion_id };
            let eye_h = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
            let _ = drops::spawn_from_player_dim(
                drop_store,
                p.dim,
                p.x,
                p.y + eye_h - 0.3,
                p.z,
                p.pitch,
                p.yaw,
                dstack,
            );
            if drop_cnt >= held.count {
                p.inventory[slot] = item::empty_stack();
                p.attack_ticks = 0;
            } else {
                p.inventory[slot].count -= drop_cnt;
            }
            c.state_id++;
            sync_hotbar(c, p);
            p.pending_swing = true;
            _jbreak_pkt_buf.clear();
            java_packets::encode_set_equipment(_jbreak_pkt_buf, p.entity_id, 0, p.inventory[slot]);
            java_packets::encode_entity_animation(_jbreak_pkt_buf, p.entity_id, 0);
            broadcast_play_except_dim(s, pmgr, p.dim, c.fd, _jbreak_pkt_buf);
        }
    } else if status == 7 {
        // 7 = SWAP_ITEM_WITH_OFFHAND (F)
        if !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { return; }
        let slot: i64 = if p.selected_slot < player::HOTBAR_SIZE { p.selected_slot } else { 0 };
        let tmp = p.inventory[slot];
        let off = p.inventory[40];
        p.inventory[slot] = off;
        p.inventory[40] = tmp;
        if tmp.item_id != off.item_id || tmp.count != off.count || tmp.durability != off.durability {
            p.attack_ticks = 0;
        }
        c.state_id++;
        sync_hotbar(c, p);
        _jbreak_pkt_buf.clear();
        java_packets::encode_set_equipment(_jbreak_pkt_buf, p.entity_id, 0, p.inventory[slot]);
        java_packets::encode_set_equipment(_jbreak_pkt_buf, p.entity_id, 1, p.inventory[40]);
        broadcast_play_except_dim(s, pmgr, p.dim, c.fd, _jbreak_pkt_buf);
    } else if status == 8 {
        // 8 = STAB
        if !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { return; }
        p.pending_swing = true;
        _jbreak_pkt_buf.clear();
        java_packets::encode_entity_animation(_jbreak_pkt_buf, p.entity_id, 0);
        broadcast_play_except_dim(s, pmgr, p.dim, c.fd, _jbreak_pkt_buf);
    }
}
