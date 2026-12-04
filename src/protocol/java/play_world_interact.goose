// Java Edition Play-state UseItemOn block interaction, container opening, and placement dispatch.
namespace java_proto;

import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.container;
import command.state.advancement;
import world.chunk;
import world.world;
import world.weather;
import world.hunger;
import world.redstone;
import world.interact;
import entity.player;
import entity.mob;
import entity.sound;
import entity.combat_sim;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;
import protocol.java.play_actions_slots;
import protocol.java.play_actions_containers;
import protocol.java.play_world_place;
import protocol.java.play_world_items;
import protocol.java.play_world_move;

// EFFECT_RELAY_BELL_RING is defined in protocol.java.transport_vitals.
const EFFECT_RELAY_DOOR_TOGGLE: u8 = 5;

fn handle_play_use_item_on_inner(
    s:          Server&,
    c:          JavaConn&,
    hand:       i32,
    bx:         i32,
    by:         i32,
    bz:         i32,
    face:       i32,
    cy:         f32,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if hand != 0 {
        // Offhand UseItemOn often fires right after main-hand placement/interact;
        // do not re-open containers or place from main hand on offhand packets.
        send_use_item_on_resync(c, w, bx, by, bz, face);
        return;
    }
    if by < chunk::MIN_Y || by > chunk::MAX_Y {
        return;
    }
    if !within_block_interact_reach(pmgr.players[c.player_idx], bx, by, bz) {
        // Vanilla Java 26.3 ServerGamePacketListenerImpl.handleUseItemOn returns immediately
        // when out of interact reach without emitting BlockUpdate resync packets (ICR-S9-01).
        return;
    }
    let target_blk = world::get_block(w, bx, by, bz);
    let sneaking = pmgr.players[c.player_idx].sneaking;
    let slot_pre = pmgr.players[c.player_idx].selected_slot as i64;
    let has_held_item = slot_pre >= 0 && slot_pre < player::HOTBAR_SIZE && !item::is_empty(pmgr.players[c.player_idx].inventory[slot_pre]);
    if !sneaking || !has_held_item {
        var tname: u8[>..] = [];
        blocks::append_name(target_blk, tname);
        if target_blk == blocks::CRAFTING_TABLE || tname == "minecraft:crafting_table" {
            close_open_barrel_for_conn(s, c, w);
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = MENU_TYPE_CRAFTING;
            for i in 9 { c.craft_grid[i] = item::empty_stack(); }
            var open_pkt: u8[>..] = [];
            java_packets::encode_open_screen(open_pkt, wid, MENU_TYPE_CRAFTING, "Crafting");
            send_conn(c, open_pkt);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        let is_shulker = tname.len >= 11 && tname[tname.len - 11..] == "shulker_box";
        if target_blk == blocks::CHEST || tname == "minecraft:chest" || tname == "minecraft:trapped_chest" || tname == "minecraft:barrel" || tname == "minecraft:ender_chest" || is_shulker {
            let is_barrel = tname == "minecraft:barrel";
            let is_lid_chest = !is_barrel && !is_shulker;
            if is_lid_chest && by < chunk::MAX_Y && blocks::is_redstone_solid(world::get_block(w, bx, by + 1, bz)) {
                // Vanilla Java 26.3 ChestBlock.isChestBlockedAt / EnderChestBlock.useWithoutItem:
                // A redstone-conducting solid block directly above blocks opening the chest,
                // while still consuming the interaction (no OpenScreen, no held-block placement).
                send_use_item_on_resync(c, w, bx, by, bz, face);
                return;
            }
            let same_open_barrel = is_barrel && c.open_window_id > 0 && c.open_bx == bx && c.open_by == by && c.open_bz == bz;
            if !same_open_barrel {
                close_open_barrel_for_conn(s, c, w);
            }
            let wtype: i32 = if is_shulker { MENU_TYPE_SHULKER_BOX } else { MENU_TYPE_GENERIC_9X3 };
            let title: const u8[:] = if is_barrel {
                "Barrel"
            } else if tname == "minecraft:ender_chest" {
                "Ender Chest"
            } else if is_shulker {
                "Shulker Box"
            } else {
                "Chest"
            };
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = wtype;
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            c.state_id++;
            let existed = container::find_chest(containers, bx, by, bz) >= 0;
            let cidx = container::ensure_chest(containers, bx, by, bz);
            if !existed && tname != "minecraft:ender_chest" && !is_shulker {
                var near_blks: u16[>..] = [];
                var dy:        i32      = -2;
                while dy <= 1 {
                    var dz: i32 = -2;
                    while dz <= 2 {
                        var dx: i32 = -2;
                        while dx <= 2 {
                            if dx != 0 || dy != 0 || dz != 0 {
                                near_blks.push(world::get_block(w, bx + dx, by + dy, bz + dz));
                            }
                            dx++;
                        }
                        dz++;
                    }
                    dy++;
                }
                let skind = container::classify_structure_chest_kind(near_blks, by);
                container::populate_structure_chest_loot(containers.chests[cidx], skind, w.seed as! u64);
                containers.dirty = true;
            }
            if is_barrel {
                let _ = set_barrel_open_state(s, w, bx, by, bz, true);
            }
            var open_pkt: u8[>..] = [];
            java_packets::encode_open_screen(open_pkt, wid, wtype, title);
            encode_chest_content(open_pkt, wid, c.state_id, containers.chests[cidx], pmgr.players[c.player_idx], c.cursor);
            send_conn(c, open_pkt);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        if target_blk == blocks::FURNACE || target_blk == blocks::FURNACE_LIT || tname == "minecraft:furnace" || tname == "minecraft:blast_furnace" || tname == "minecraft:smoker" {
            close_open_barrel_for_conn(s, c, w);
            let wtype: i32 = if tname == "minecraft:blast_furnace" {
                MENU_TYPE_BLAST_FURNACE
            } else if tname == "minecraft:smoker" {
                MENU_TYPE_SMOKER
            } else {
                MENU_TYPE_FURNACE
            };
            let title: const u8[:] = if wtype == MENU_TYPE_BLAST_FURNACE {
                "Blast Furnace"
            } else if wtype == MENU_TYPE_SMOKER {
                "Smoker"
            } else {
                "Furnace"
            };
            let fkind = if wtype == MENU_TYPE_BLAST_FURNACE {
                container::FurnaceKind.BlastFurnace
            } else if wtype == MENU_TYPE_SMOKER {
                container::FurnaceKind.Smoker
            } else {
                container::FurnaceKind.Regular
            };
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = wtype;
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            c.state_id++;
            let fidx = container::ensure_furnace_kind(containers, bx, by, bz, fkind);
            let f = containers.furnaces[fidx];
            var open_pkt: u8[>..] = [];
            java_packets::encode_open_screen(open_pkt, wid, wtype, title);
            encode_furnace_content(open_pkt, wid, c.state_id, containers.furnaces[fidx], pmgr.players[c.player_idx], c.cursor);
            java_packets::encode_set_container_data(open_pkt, wid, 0, f.burn_ticks as i16);
            java_packets::encode_set_container_data(open_pkt, wid, 1, f.burn_max as i16);
            java_packets::encode_set_container_data(open_pkt, wid, 2, f.cook_ticks as i16);
            java_packets::encode_set_container_data(open_pkt, wid, 3, container::cook_time_for(f.kind) as i16);
            send_conn(c, open_pkt);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        if tname == "minecraft:enchanting_table" {
            close_open_barrel_for_conn(s, c, w);
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = MENU_TYPE_ENCHANTMENT;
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
            java_packets::encode_open_screen(open_pkt, wid, MENU_TYPE_ENCHANTMENT, "Enchant");
            encode_refresh_enchant_offers(c, w, open_pkt);
            send_conn(c, open_pkt);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        if pmgr.players[c.player_idx].gamemode == GM_SPECTATOR {
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        if player::is_bed_block(target_blk) {
            let tod = w.daytime % world::DAY_LENGTH_TICKS;
            let is_night = (tod >= 12541 && tod <= 23458) || w.weather_state.phase == weather::Phase.Thunder;
            let _ = player::start_sleep(pmgr.players[c.player_idx], bx, by, bz, target_blk, is_night);
            let _ = command::trigger_sleep_in_bed(command::g_advancements, pmgr.players[c.player_idx].username);
            var sp_msg: u8[>..] = [];
            java_packets::encode_system_chat(sp_msg, "Respawn point set", false);
            send_conn(c, sp_msg);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        if redstone::is_bell(target_blk) {
            var bell_dir: i32 = if face >= 2 && face <= 5 { face } else { 2 };
            if face < 2 || face > 5 {
                var bcanon: u8[>..] = [];
                blocks::append_canonical_state(target_blk, bcanon);
                if java_has_sub(bcanon, "facing=south") { bell_dir = 3; }
                else if java_has_sub(bcanon, "facing=west") { bell_dir = 4; }
                else if java_has_sub(bcanon, "facing=east") { bell_dir = 5; }
            }
            var be_pkt: u8[>..] = [];
            java_packets::encode_block_event(be_pkt, bx, by, bz, 1, bell_dir as u8, java_packets::JAVA_BLOCK_ID_BELL);
            broadcast_play(s, be_pkt);
            var bsnd: u8[>..] = [];
            java_packets::encode_sound(bsnd, "minecraft:block.bell.use", SOUND_CAT_BLOCKS, bx + 0.5, by + 0.5, bz + 0.5, 2.0, 1.0, 0);
            broadcast_play(s, bsnd);
            var sw_bell: u8[>..] = [];
            java_packets::encode_entity_animation(sw_bell, pmgr.players[c.player_idx].entity_id, ANIM_SWING_MAIN_HAND);
            broadcast_play_except(s, c.fd, sw_bell);
            pmgr.players[c.player_idx].pending_swing = true;
            if s.pending_effects.len < 32 {
                s.pending_effects.push(JavaEffectRelay { kind: EFFECT_RELAY_BELL_RING, entity_id: c.entity_id, x: bx, y: by, z: bz, data: bell_dir });
            }
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        if tname == "minecraft:brewing_stand" {
            close_open_barrel_for_conn(s, c, w);
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = MENU_TYPE_BREWING_STAND;
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            c.state_id++;
            let bidx = ensure_java_brewing_stand(bx, by, bz);
            var open_pkt: u8[>..] = [];
            java_packets::encode_open_screen(open_pkt, wid, MENU_TYPE_BREWING_STAND, "Brewing Stand");
            encode_brewing_stand_content(open_pkt, wid, c.state_id, g_java_brewing_stands[bidx], pmgr.players[c.player_idx], c.cursor);
            java_packets::encode_set_container_data(open_pkt, wid, 0, g_java_brewing_stands[bidx].data.brew_ticks as i16);
            java_packets::encode_set_container_data(open_pkt, wid, 1, g_java_brewing_stands[bidx].data.fuel_uses as i16);
            send_conn(c, open_pkt);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        let ws_jtype, _, ws_title, is_ws = interact::workstation_menu_info(tname);
        if is_ws {
            close_open_barrel_for_conn(s, c, w);
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = ws_jtype;
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            var open_pkt: u8[>..] = [];
            java_packets::encode_open_screen(open_pkt, wid, ws_jtype, ws_title);
            send_conn(c, open_pkt);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        let fslot = pmgr.players[c.player_idx].selected_slot as i64;
        let held_id: u16 = if fslot >= 0 && fslot < player::HOTBAR_SIZE && !item::is_empty(pmgr.players[c.player_idx].inventory[fslot]) {
            pmgr.players[c.player_idx].inventory[fslot].item_id
        } else {
            item::ITEM_AIR
        };
        let fres = interact::interact_functional_block(
            w,
            bx,
            by,
            bz,
            held_id,
            pmgr.players[c.player_idx].hunger_state.food,
            pmgr.players[c.player_idx].gamemode == GM_CREATIVE,
            false,
        );
        if fres.handled {
            if fres.block_changed {
                broadcast_block_update(s, bx, by, bz, fres.new_state);
            }
            if fres.has_second_block {
                broadcast_block_update(s, fres.second_x, fres.second_y, fres.second_z, fres.second_state);
            }
            if fres.has_sound && fres.java_sound.len > 0 {
                var fsnd: u8[>..] = [];
                java_packets::encode_sound(fsnd, fres.java_sound, SOUND_CAT_BLOCKS, bx + 0.5, by + 0.5, bz + 0.5, fres.sound_volume, fres.sound_pitch, 0);
                broadcast_play(s, fsnd);
            }
            if fres.add_food > 0 {
                hunger::eat(pmgr.players[c.player_idx].hunger_state, fres.add_food, fres.add_saturation);
                let _ = command::trigger_consume_food(command::g_advancements, pmgr.players[c.player_idx].username);
                var hpkt: u8[>..] = [];
                let p_f .= pmgr.players[c.player_idx];
                java_packets::encode_set_health(hpkt, p_f.health, p_f.hunger_state.food, p_f.hunger_state.saturation);
                send_conn(c, hpkt);
            }
            if fres.set_respawn {
                pmgr.players[c.player_idx].has_respawn_point = true;
                pmgr.players[c.player_idx].respawn_x = bx + 0.5;
                pmgr.players[c.player_idx].respawn_y = by + 1.0;
                pmgr.players[c.player_idx].respawn_z = bz + 0.5;
            }
            if fres.chat_message.len > 0 {
                var cmsg: u8[>..] = [];
                java_packets::encode_system_chat(cmsg, fres.chat_message, false);
                send_conn(c, cmsg);
            }
            if fres.anger_bees {
                mob::queue_bee_hive_anger(bx, by, bz, pmgr.players[c.player_idx].entity_id, 2);
            }
            if fres.safely_harvested_honey {
                let hidx = command::find_advancement_index("minecraft:husbandry/safely_harvest_honey");
                if hidx >= 0 {
                    let hlo, hhi = command::adv_bit_at(hidx);
                    let _ = command::adv_apply_masks(command::g_advancements, pmgr.players[c.player_idx].username, hlo, hhi, true);
                }
            }
            var inv_dirty = false;
            if pmgr.players[c.player_idx].gamemode != GM_CREATIVE && fslot >= 0 && fslot < player::HOTBAR_SIZE {
                if fres.replace_held_id != item::ITEM_AIR {
                    if pmgr.players[c.player_idx].inventory[fslot].count <= 1 {
                        pmgr.players[c.player_idx].inventory[fslot] = item::ItemStack { item_id: fres.replace_held_id, count: 1 };
                    } else {
                        pmgr.players[c.player_idx].inventory[fslot].count--;
                        let rep_st = item::ItemStack { item_id: fres.replace_held_id, count: 1 };
                        if !player::give_item(pmgr.players[c.player_idx], rep_st) {
                            let p_r .= pmgr.players[c.player_idx];
                            let _ = drops::spawn(drop_store, p_r.x, p_r.y + 0.5, p_r.z, rep_st);
                        }
                    }
                    inv_dirty = true;
                } else if fres.consume_held && pmgr.players[c.player_idx].inventory[fslot].count > 0 {
                    pmgr.players[c.player_idx].inventory[fslot].count--;
                    if pmgr.players[c.player_idx].inventory[fslot].count == 0 {
                        pmgr.players[c.player_idx].inventory[fslot] = item::empty_stack();
                    }
                    inv_dirty = true;
                }
            }
            if fres.give_item_id != item::ITEM_AIR && fres.give_item_count > 0 {
                let gst = item::ItemStack { item_id: fres.give_item_id, count: fres.give_item_count };
                if !player::give_item(pmgr.players[c.player_idx], gst) {
                    let _ = drops::spawn(drop_store, bx + 0.5, by + 0.8, bz + 0.5, gst);
                }
                inv_dirty = true;
            }
            if inv_dirty {
                c.state_id++;
                sync_hotbar(c, pmgr.players[c.player_idx]);
                if fres.replace_held_id != item::ITEM_AIR {
                    var rname: u8[>..] = [];
                    item::append_name(fres.replace_held_id, rname);
                    let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, rname);
                }
                if fres.give_item_id != item::ITEM_AIR && fres.give_item_count > 0 {
                    var gname: u8[>..] = [];
                    item::append_name(fres.give_item_id, gname);
                    let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, gname);
                }
            }
            if fres.trigger_redstone {
                trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
            }
            var fsw: u8[>..] = [];
            java_packets::encode_entity_animation(fsw, pmgr.players[c.player_idx].entity_id, ANIM_SWING_MAIN_HAND);
            broadcast_play_except(s, c.fd, fsw);
            pmgr.players[c.player_idx].pending_swing = true;
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        if redstone::interact_block(w, bx, by, bz) {
            let new_st = world::get_block(w, bx, by, bz);
            broadcast_block_update(s, bx, by, bz, new_st);
            var new_name: u8[>..] = [];
            blocks::append_name(new_st, new_name);
            var new_canon: u8[>..] = [];
            blocks::append_canonical_state(new_st, new_canon);
            if is_java_door_name(new_name) {
                let other_y = if java_has_sub(new_canon, "half=lower") { by + 1 } else { by - 1 };
                if other_y >= chunk::MIN_Y && other_y <= chunk::MAX_Y {
                    broadcast_block_update(s, bx, other_y, bz, world::get_block(w, bx, other_y, bz));
                }
            }
            let is_open_now = java_has_sub(new_canon, "open=true");
            let dsnd_name = sound::door_toggle_sound(new_name, is_open_now);
            if dsnd_name.len > 0 {
                var dsnd: u8[>..] = [];
                java_packets::encode_sound(dsnd, dsnd_name, SOUND_CAT_BLOCKS, bx + 0.5, by + 0.5, bz + 0.5, 1.0, 1.0, 0);
                broadcast_play(s, dsnd);
                if s.pending_effects.len < 32 {
                    s.pending_effects.push(JavaEffectRelay { kind: EFFECT_RELAY_DOOR_TOGGLE, entity_id: c.entity_id, x: bx, y: by, z: bz, data: new_st });
                }
            }
            var sw_int: u8[>..] = [];
            java_packets::encode_entity_animation(sw_int, pmgr.players[c.player_idx].entity_id, ANIM_SWING_MAIN_HAND);
            broadcast_play_except(s, c.fd, sw_int);
            pmgr.players[c.player_idx].pending_swing = true;
            trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
    }
    if pmgr.players[c.player_idx].gamemode == GM_SPECTATOR {
        send_use_item_on_resync(c, w, bx, by, bz, face);
        return;
    }
    let slot = pmgr.players[c.player_idx].selected_slot as i64;
    if target_blk == blocks::TNT && slot >= 0 && slot < player::HOTBAR_SIZE {
        let held_ign = pmgr.players[c.player_idx].inventory[slot];
        if !item::is_empty(held_ign) {
            if held_ign.item_id == item::id_by_name("minecraft:flint_and_steel") || held_ign.item_id == item::id_by_name("minecraft:fire_charge") {
                let _ = combat_sim::spawn_primed_tnt_default(combat_sim::g_primed_tnt, w, bx, by, bz);
                broadcast_block_update(s, bx, by, bz, blocks::AIR);
                var sw_pkt: u8[>..] = [];
                java_packets::encode_entity_animation(sw_pkt, pmgr.players[c.player_idx].entity_id, ANIM_SWING_MAIN_HAND);
                broadcast_play_except(s, c.fd, sw_pkt);
                pmgr.players[c.player_idx].pending_swing = true;
                send_use_item_on_resync(c, w, bx, by, bz, face);
                return;
            }
        }
    }
    if try_place_java_minecart(s, c, slot, bx, by, bz, w, pmgr) {
        send_use_item_on_resync(c, w, bx, by, bz, face);
        return;
    }
    if try_use_java_spawn_egg(s, c, slot, bx, by, bz, face, w, pmgr, mobs) {
        send_use_item_on_resync(c, w, bx, by, bz, face);
        return;
    }
    if try_use_java_bucket(s, c, slot, true, bx, by, bz, face, w, pmgr, drop_store) {
        if slot >= 0 && slot < player::HOTBAR_SIZE && !item::is_empty(pmgr.players[c.player_idx].inventory[slot]) {
            var bkt_name: u8[>..] = [];
            item::append_name(pmgr.players[c.player_idx].inventory[slot].item_id, bkt_name);
            let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, bkt_name);
        }
        send_use_item_on_resync(c, w, bx, by, bz, face);
        return;
    }
    var held_before_place: u16 = item::ITEM_AIR;
    if slot >= 0 && slot < player::HOTBAR_SIZE && !item::is_empty(pmgr.players[c.player_idx].inventory[slot]) {
        held_before_place = pmgr.players[c.player_idx].inventory[slot].item_id;
    }
    if held_before_place != item::ITEM_AIR {
        place_java_block(s, c, slot, bx, by, bz, face, cy, target_blk, w, pmgr, containers);
        var pl_name: u8[>..] = [];
        item::append_name(held_before_place, pl_name);
        if pl_name == "minecraft:wheat_seeds" || pl_name == "minecraft:pumpkin_seeds"
            || pl_name == "minecraft:melon_seeds" || pl_name == "minecraft:beetroot_seeds"
            || pl_name == "minecraft:torchflower_seeds" || pl_name == "minecraft:pitcher_pod"
            || pl_name == "minecraft:nether_wart"
        {
            let _ = command::trigger_plant_seed(command::g_advancements, pmgr.players[c.player_idx].username);
        }
    }
    // Vanilla Java 26.3 ServerGamePacketListenerImpl.handleUseItemOn always sends
    // BlockUpdate resync packets for both target and face-adjacent blocks on any
    // in-reach UseItemOn, including empty-hand non-interactive hits (ICR-W7-05-A).
    send_use_item_on_resync(c, w, bx, by, bz, face);
}
