// Java Edition Play-state movement, block interaction, and world-action dispatcher.
namespace java_proto;

import math;
import binary;
import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.container;
import gameplay.anticheat;
import command.advancement;
import world.world;
import world.weather;
import world.hunger;
import world.redstone;
import world.interact;
import entity.player;
import entity.mob;
import entity.sound;
import entity.combat_sim;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.play_world_break;
import protocol.java.play_world_place;
import protocol.java.play_actions_slots;

// Module-level reusable scratch buffers for 20 Hz Java movement/interaction hot paths.
var g_pw_pkt:          u8[>..]                      = [];
var g_pw_str:          u8[>..]                      = [];
var g_pw_dripleaf_evs: interact::DripleafEvent[>..] = [];

fn validate_java_move(
    c:         JavaConn&,
    nx:        f64,
    ny:        f64,
    nz:        f64,
    yaw:       f32,
    pitch:     f32,
    on_ground: bool,
    w:         world::World&,
    pmgr:      player::Manager&,
) -> bool {
    let now_ns = clock_ns();
    var just_acked_tp = false;
    if pmgr.players[c.player_idx].tp_pending {
        let tdx = nx - pmgr.players[c.player_idx].tp_x;
        let tdy = ny - pmgr.players[c.player_idx].tp_y;
        let tdz = nz - pmgr.players[c.player_idx].tp_z;
        let near_tp = (tdx * tdx + tdy * tdy + tdz * tdz) <= 4.0;
        let ac_ex_tp = pmgr.players[c.player_idx].gamemode == 1 || pmgr.players[c.player_idx].gamemode == 3 || pmgr.players[c.player_idx].ac_profile.exempt;
        if near_tp || ac_ex_tp {
            pmgr.players[c.player_idx].tp_pending = false;
            pmgr.players[c.player_idx].last_move_ns = now_ns;
            just_acked_tp = true;
        } else if now_ns < pmgr.players[c.player_idx].tp_grace_until_ns {
            return false;
        } else {
            pmgr.players[c.player_idx].tp_pending = false;
        }
    }
    let p0 = pmgr.players[c.player_idx];
    // Vanilla Java 26.3 ServerGamePacketListenerImpl.handleMovePlayer "moved too quickly!"
    // snap-back: reject single-packet survival/adventure moves > 100 block^2/tick (> 300 when elytra flying).
    if !just_acked_tp && !p0.ac_profile.exempt && (p0.gamemode == 0 || p0.gamemode == 2) && !p0.flying {
        let mdx = nx - p0.x;
        let mdy = ny - p0.y;
        let mdz = nz - p0.z;
        let dist_sq = mdx * mdx + mdy * mdy + mdz * mdz;
        let max_dist_sq: f64 = if p0.elytra_flying { 300.0 } else { 100.0 };
        if !(dist_sq <= max_dist_sq) {
            player::mark_server_teleport(pmgr.players[c.player_idx], p0.x, p0.y, p0.z, 600000000);
            g_pw_pkt.clear();
            java_packets::encode_sync_player_pos(g_pw_pkt, p0.x, p0.y, p0.z, p0.yaw, p0.pitch, 999);
            send_conn(c, g_pw_pkt);
            return false;
        }
    }
    var move_dt: f64 = 0.05;
    if p0.last_move_ns > 0 && now_ns > p0.last_move_ns {
        let real_dt = ((now_ns - p0.last_move_ns) as f64) / 1000000000.0;
        if real_dt > move_dt { move_dt = real_dt; }
    }
    let ac_exempt = p0.gamemode == 1 || p0.gamemode == 3 || p0.ac_profile.exempt;
    let ac_mult = player::movement_anticheat_mult(pmgr.players[c.player_idx], w);
    if !just_acked_tp && !anticheat::check_player_move_dt(p0.username, p0.x, p0.y, p0.z, nx, ny, nz, yaw, pitch, p0.sprinting, p0.on_ground && on_ground, ac_exempt, move_dt, ac_mult) {
        player::mark_server_teleport(pmgr.players[c.player_idx], p0.x, p0.y, p0.z, 600000000);
        g_pw_pkt.clear();
        java_packets::encode_sync_player_pos(g_pw_pkt, p0.x, p0.y, p0.z, p0.yaw, p0.pitch, 999);
        send_conn(c, g_pw_pkt);
        return false;
    }
    pmgr.players[c.player_idx].last_move_ns = now_ns;
    return true;
}

fn count_java_players_on_plate(pmgr: player::Manager&, bx: i32, by: i32, bz: i32) -> i32 {
    var count: i32 = 0;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.health <= 0.0 || p.gamemode == 3 { continue; }
        let px = floor(p.x) as i32;
        let py = floor(p.y + 0.05) as i32;
        let pz = floor(p.z) as i32;
        if px == bx && py == by && pz == bz && (p.y - py) < 0.25 {
            count++;
        }
    }
    return count;
}

fn java_plate_sound(blk: u16, on: bool) -> const u8[:] {
    g_pw_str.clear();
    blocks::append_name(blk, g_pw_str);
    if g_pw_str == "minecraft:light_weighted_pressure_plate" || g_pw_str == "minecraft:heavy_weighted_pressure_plate" {
        return if on { "minecraft:block.metal_pressure_plate.click_on" } else { "minecraft:block.metal_pressure_plate.click_off" };
    }
    if g_pw_str == "minecraft:stone_pressure_plate" || g_pw_str == "minecraft:polished_blackstone_pressure_plate" {
        return if on { "minecraft:block.stone_pressure_plate.click_on" } else { "minecraft:block.stone_pressure_plate.click_off" };
    }
    return if on { "minecraft:block.wooden_pressure_plate.click_on" } else { "minecraft:block.wooden_pressure_plate.click_off" };
}

fn check_java_pressure_plate(
    s:     Server&,
    c:     JavaConn&,
    old_x: f64,
    old_y: f64,
    old_z: f64,
    nx:    f64,
    ny:    f64,
    nz:    f64,
    w:     world::World&,
    pmgr:  player::Manager&,
) {
    let ox = floor(old_x) as i32;
    let oy = floor(old_y + 0.05) as i32;
    let oz = floor(old_z) as i32;
    let old_touch = (old_y - oy) < 0.25;

    let px = floor(nx) as i32;
    let py = floor(ny + 0.05) as i32;
    let pz = floor(nz) as i32;
    let new_touch = (ny - py) < 0.25;

    // Step-off check: if the player left a pressure plate cell, schedule vanilla release when unoccupied.
    if old_touch && (!new_touch || ox != px || oy != py || oz != pz) {
        let old_blk = world::get_block(w, ox, oy, oz);
        if redstone::is_pressure_plate(old_blk) {
            let rem = count_java_players_on_plate(pmgr, ox, oy, oz);
            if redstone::release_pressure_plate(w, ox, oy, oz, rem, true) {
                broadcast_block_update(s, ox, oy, oz, world::get_block(w, ox, oy, oz));
                trigger_redstone_and_tnt(s, w, pmgr, ox, oy, oz);
            }
        }
    }

    // Step-on check: spectators/dead players do not depress pressure plates.
    let p_cur = pmgr.players[c.player_idx];
    if !new_touch || p_cur.gamemode == 3 || !p_cur.alive || p_cur.health <= 0.0 { return; }
    let new_blk = world::get_block(w, px, py, pz);
    if !redstone::is_pressure_plate(new_blk) { return; }

    let cnt = count_java_players_on_plate(pmgr, px, py, pz);
    let eff_cnt: i32 = if cnt > 0 { cnt } else { 1 };
    if redstone::press_pressure_plate(w, px, py, pz, eff_cnt, true) {
        let new_st = world::get_block(w, px, py, pz);
        broadcast_block_update(s, px, py, pz, new_st);
        g_pw_pkt.clear();
        let sname = java_plate_sound(new_st, true);
        java_packets::encode_sound(g_pw_pkt, sname, 4, px + 0.5, py + 0.5, pz + 0.5, 0.3, 1.0, 0);
        broadcast_play(s, g_pw_pkt);
        trigger_redstone_and_tnt(s, w, pmgr, px, py, pz);
    }
}

fn count_java_players_on_dripleaf(pmgr: player::Manager&, bx: i32, by: i32, bz: i32) -> i32 {
    var count: i32 = 0;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.health <= 0.0 || p.gamemode == 3 { continue; }
        let px = floor(p.x) as i32;
        let py = floor(p.y - 0.1) as i32;
        let py2 = floor(p.y + 0.05) as i32;
        let pz = floor(p.z) as i32;
        if px == bx && pz == bz && (py == by || py2 == by) {
            count++;
        }
    }
    return count;
}

fn check_java_big_dripleaf(
    s:     Server&,
    c:     JavaConn&,
    old_x: f64,
    old_y: f64,
    old_z: f64,
    nx:    f64,
    ny:    f64,
    nz:    f64,
    w:     world::World&,
    pmgr:  player::Manager&,
) {
    let ox = floor(old_x) as i32;
    let oy = floor(old_y - 0.1) as i32;
    let oz = floor(old_z) as i32;
    let px = floor(nx) as i32;
    let py = floor(ny - 0.1) as i32;
    let pz = floor(nz) as i32;

    g_pw_dripleaf_evs.clear();
    // Step-off check on previous cell (and exact feet cell)
    if ox != px || oy != py || oz != pz {
        if interact::is_big_dripleaf(world::get_block(w, ox, oy, oz)) && count_java_players_on_dripleaf(pmgr, ox, oy, oz) == 0 {
            let _ = interact::step_big_dripleaf(w, ox, oy, oz, false, g_pw_dripleaf_evs);
        }
    }

    // Step-on check (skip spectators / dead players)
    let p_cur = pmgr.players[c.player_idx];
    if p_cur.gamemode != 3 && p_cur.alive && p_cur.health > 0.0 {
        if interact::is_big_dripleaf(world::get_block(w, px, py, pz)) {
            let _ = interact::step_big_dripleaf(w, px, py, pz, true, g_pw_dripleaf_evs);
        } else {
            let py2 = floor(ny + 0.05) as i32;
            if py2 != py && interact::is_big_dripleaf(world::get_block(w, px, py2, pz)) {
                let _ = interact::step_big_dripleaf(w, px, py2, pz, true, g_pw_dripleaf_evs);
            }
        }
    }

    for &ev in g_pw_dripleaf_evs {
        broadcast_block_update(s, ev.x, ev.y, ev.z, ev.new_state);
        if ev.has_sound && ev.java_sound.len > 0 {
            g_pw_pkt.clear();
            java_packets::encode_sound(g_pw_pkt, ev.java_sound, 4, ev.x + 0.5, ev.y + 0.5, ev.z + 0.5, ev.volume, ev.pitch, 0);
            broadcast_play(s, g_pw_pkt);
        }
    }
}

fn finish_java_move(
    s:         Server&,
    c:         JavaConn&,
    nx:        f64,
    ny:        f64,
    nz:        f64,
    on_ground: bool,
    with_head: bool,
    w:         world::World&,
    pmgr:      player::Manager&,
) {
    if !pmgr.players[c.player_idx].alive { return; }
    let old_x = pmgr.players[c.player_idx].x;
    let old_y = pmgr.players[c.player_idx].y;
    let old_z = pmgr.players[c.player_idx].z;
    let was_on_ground = pmgr.players[c.player_idx].on_ground;
    let fdmg = player::update_movement_in_world(pmgr.players[c.player_idx], w, nx, ny, nz, on_ground);
    let p .= pmgr.players[c.player_idx];
    // A positive vertical position delta from the grounded state produces the
    // measured Java jump velocity even when the PlayerInput jump bit is clear.
    if p.edition == version::Edition.Java && was_on_ground && !on_ground && ny > old_y && !p.flying {
        let jump_velocity: f32 = 0.42;
        p.motion_y = jump_velocity;
        queue_player_motion(s, p.entity_id, p.motion_x, p.motion_y, p.motion_z, false);
    }
    check_java_pressure_plate(s, c, old_x, old_y, old_z, nx, ny, nz, w, pmgr);
    check_java_big_dripleaf(s, c, old_x, old_y, old_z, nx, ny, nz, w, pmgr);
    if player::advance_step_distance(pmgr.players[c.player_idx], old_x, old_z, nx, nz, on_ground) {
        let step_blk = player::step_block_under_feet(w, nx, ny, nz);
        if step_blk != blocks::AIR {
            g_pw_str.clear();
            blocks::append_name(step_blk, g_pw_str);
            let step_snd = sound::block_step_sound(g_pw_str);
            g_pw_pkt.clear();
            java_packets::encode_sound(g_pw_pkt, step_snd, 7, nx, ny, nz, 0.15, 1.0, 0);
            broadcast_play_except(s, c.fd, g_pw_pkt);
            if s.pending_effects.len < 32 {
                s.pending_effects.push(JavaEffectRelay {
                    kind:      3,
                    entity_id: pmgr.players[c.player_idx].entity_id,
                    x:         floor(nx) as i32,
                    y:         floor(ny) as i32,
                    z:         floor(nz) as i32,
                    data:      step_blk,
                });
            }
        }
    }
    if fdmg > 0.0 {
        let fall_blk = player::step_block_under_feet(w, nx, ny, nz);
        sync_player_fall_damage(s, pmgr, c.player_idx, fdmg, fall_blk);
    }
    let ncx = world::floor_div16(floor(nx) as i32);
    let ncz = world::floor_div16(floor(nz) as i32);
    if ncx != c.last_cx || ncz != c.last_cz {
        c.last_cx = ncx;
        c.last_cz = ncz;
        update_chunk_window(s, c, ncx, ncz);
        pump_chunk_queue(c, w, 4);
    }
    if nx == old_x && ny == old_y && nz == old_z && on_ground == was_on_ground && !with_head { return; }
    g_pw_pkt.clear();
    let p_end = pmgr.players[c.player_idx];
    java_packets::encode_entity_position_sync(g_pw_pkt, p_end.entity_id, nx, ny, nz, p_end.yaw, p_end.pitch, on_ground);
    if with_head {
        java_packets::encode_rotate_head(g_pw_pkt, p_end.entity_id, p_end.yaw);
    }
    broadcast_play_except(s, c.fd, g_pw_pkt);
}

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
    if !within_block_interact_reach(pmgr.players[c.player_idx], bx, by, bz) {
        // Vanilla Java 26.3 ServerGamePacketListenerImpl.handleUseItemOn returns immediately
        // when out of interact reach without emitting BlockUpdate resync packets (ICR-S9-01).
        return;
    }
    let target_blk = world::get_block(w, bx, by, bz);
    let sneaking = pmgr.players[c.player_idx].sneaking;
    let slot_pre = pmgr.players[c.player_idx].selected_slot as i64;
    let has_held_item = slot_pre >= 0 && slot_pre < 9 && !item::is_empty(pmgr.players[c.player_idx].inventory[slot_pre]);
    if !sneaking || !has_held_item {
        var tname: u8[>..] = [];
        blocks::append_name(target_blk, tname);
        if target_blk == blocks::CRAFTING_TABLE || tname == "minecraft:crafting_table" {
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = 12; // Crafting 3x3
            for i in 9 { c.craft_grid[i] = item::empty_stack(); }
            var open_pkt: u8[>..] = [];
            java_packets::encode_open_screen(open_pkt, wid, 12, "Crafting");
            send_conn(c, open_pkt);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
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
            var open_pkt: u8[>..] = [];
            java_packets::encode_open_screen(open_pkt, wid, wtype, title);
            encode_chest_content(open_pkt, wid, c.state_id, containers.chests[cidx], pmgr.players[c.player_idx], c.cursor);
            send_conn(c, open_pkt);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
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
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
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
            java_packets::encode_open_screen(open_pkt, wid, 13, "Enchant");
            encode_refresh_enchant_offers(c, w, open_pkt);
            send_conn(c, open_pkt);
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
            java_packets::encode_sound(bsnd, "minecraft:block.bell.use", 4, bx + 0.5, by + 0.5, bz + 0.5, 2.0, 1.0, 0);
            broadcast_play(s, bsnd);
            var sw_bell: u8[>..] = [];
            java_packets::encode_entity_animation(sw_bell, pmgr.players[c.player_idx].entity_id, 0);
            broadcast_play_except(s, c.fd, sw_bell);
            pmgr.players[c.player_idx].pending_swing = true;
            if s.pending_effects.len < 32 {
                s.pending_effects.push(JavaEffectRelay { kind: 4, entity_id: c.entity_id, x: bx, y: by, z: bz, data: bell_dir });
            }
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        let ws_jtype, _, ws_title, is_ws = interact::workstation_menu_info(tname);
        if is_ws {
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
        let held_id: u16 = if fslot >= 0 && fslot < 9 && !item::is_empty(pmgr.players[c.player_idx].inventory[fslot]) {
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
            pmgr.players[c.player_idx].gamemode == 1,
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
                java_packets::encode_sound(fsnd, fres.java_sound, 4, bx + 0.5, by + 0.5, bz + 0.5, fres.sound_volume, fres.sound_pitch, 0);
                broadcast_play(s, fsnd);
            }
            if fres.add_food > 0 {
                hunger::eat(pmgr.players[c.player_idx].hunger_state, fres.add_food, fres.add_saturation);
                let _ = command::trigger_consume_food(command::g_advancements, pmgr.players[c.player_idx].username);
                var hpkt: u8[>..] = [];
                let p_f = pmgr.players[c.player_idx];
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
            if pmgr.players[c.player_idx].gamemode != 1 && fslot >= 0 && fslot < 9 {
                if fres.replace_held_id != item::ITEM_AIR {
                    if pmgr.players[c.player_idx].inventory[fslot].count <= 1 {
                        pmgr.players[c.player_idx].inventory[fslot] = item::ItemStack { item_id: fres.replace_held_id, count: 1 };
                    } else {
                        pmgr.players[c.player_idx].inventory[fslot].count--;
                        let rep_st = item::ItemStack { item_id: fres.replace_held_id, count: 1 };
                        if !player::give_item(pmgr.players[c.player_idx], rep_st) {
                            let p_r = pmgr.players[c.player_idx];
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
            java_packets::encode_entity_animation(fsw, pmgr.players[c.player_idx].entity_id, 0);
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
                if other_y >= -64 && other_y <= 319 {
                    broadcast_block_update(s, bx, other_y, bz, world::get_block(w, bx, other_y, bz));
                }
            }
            let is_open_now = java_has_sub(new_canon, "open=true");
            let dsnd_name = sound::door_toggle_sound(new_name, is_open_now);
            if dsnd_name.len > 0 {
                var dsnd: u8[>..] = [];
                java_packets::encode_sound(dsnd, dsnd_name, 4, bx + 0.5, by + 0.5, bz + 0.5, 1.0, 1.0, 0);
                broadcast_play(s, dsnd);
                if s.pending_effects.len < 32 {
                    s.pending_effects.push(JavaEffectRelay { kind: 5, entity_id: c.entity_id, x: bx, y: by, z: bz, data: new_st });
                }
            }
            var sw_int: u8[>..] = [];
            java_packets::encode_entity_animation(sw_int, pmgr.players[c.player_idx].entity_id, 0);
            broadcast_play_except(s, c.fd, sw_int);
            pmgr.players[c.player_idx].pending_swing = true;
            trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
    }
    let slot = pmgr.players[c.player_idx].selected_slot as i64;
    if target_blk == blocks::TNT && slot >= 0 && slot < 9 {
        let held_ign = pmgr.players[c.player_idx].inventory[slot];
        if !item::is_empty(held_ign) {
            if held_ign.item_id == item::id_by_name("minecraft:flint_and_steel") || held_ign.item_id == item::id_by_name("minecraft:fire_charge") {
                let _ = combat_sim::spawn_primed_tnt_default(combat_sim::g_primed_tnt, w, bx, by, bz);
                broadcast_block_update(s, bx, by, bz, blocks::AIR);
                var sw_pkt: u8[>..] = [];
                java_packets::encode_entity_animation(sw_pkt, pmgr.players[c.player_idx].entity_id, 0);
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
        if slot >= 0 && slot < 9 && !item::is_empty(pmgr.players[c.player_idx].inventory[slot]) {
            var bkt_name: u8[>..] = [];
            item::append_name(pmgr.players[c.player_idx].inventory[slot].item_id, bkt_name);
            let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, bkt_name);
        }
        send_use_item_on_resync(c, w, bx, by, bz, face);
        return;
    }
    var held_before_place: u16 = item::ITEM_AIR;
    if slot >= 0 && slot < 9 && !item::is_empty(pmgr.players[c.player_idx].inventory[slot]) {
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
        send_use_item_on_resync(c, w, bx, by, bz, face);
    }
}

fn handle_play_use_item_on(
    s:          Server&,
    c:          JavaConn&,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    let hand, bx, by, bz, face, cy, seq, ok = java_packets::decode_use_item_on_full(payload);
    if !ok { return; }
    handle_play_use_item_on_inner(s, c, hand, bx, by, bz, face, cy, w, pmgr, drop_store, mobs, containers);
    // Send BlockChangedAck AFTER all BlockUpdate / container / inventory sync packets so
    // the Java 1.19+ BlockStatePredictionHandler confirms placed blocks instead of rolling them back.
    g_pw_pkt.clear();
    java_packets::encode_block_changed_ack(g_pw_pkt, seq);
    send_conn(c, g_pw_pkt);
}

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
    var dummy_mobs = mob::Store {};
    return handle_play_world(s, c, pid, payload, w, pmgr, drop_store, dummy_mobs, containers);
}

fn handle_play_world(
    s:          Server&,
    c:          JavaConn&,
    pid:        i32,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) -> bool {
    if pid == java_packets::SB_PLAY_ACCEPT_TELEPORT {
        // SB 0x00: minecraft:accept_teleportation (Java 26.3 Protocol 777:
        // VarInt id, f64 x, f64 y, f64 z, f32 yRot, f32 xRot)
        let _, n1, ok1 = codec::read_i32(payload, 0);
        if ok1 && n1 + 32 <= payload.len {
            let _, ok_x = binary::read_f64be(payload, n1);
            let _, ok_y = binary::read_f64be(payload, n1 + 8);
            let _, ok_z = binary::read_f64be(payload, n1 + 16);
            let _, ok_yr = binary::read_f32be(payload, n1 + 24);
            let _, ok_xr = binary::read_f32be(payload, n1 + 28);
            if ok_x && ok_y && ok_z && ok_yr && ok_xr {
                pmgr.players[c.player_idx].tp_pending = false;
                pmgr.players[c.player_idx].last_move_ns = clock_ns();
            }
        }
    } else if pid == java_packets::SB_PLAY_MOVE_POS {
        let nx, ny, nz, on_ground, ok = java_packets::decode_move_pos(payload);
        if ok {
            let p0 = pmgr.players[c.player_idx];
            if !validate_java_move(c, nx, ny, nz, p0.yaw, p0.pitch, on_ground, w, pmgr) {
                return true;
            }
            finish_java_move(s, c, nx, ny, nz, on_ground, false, w, pmgr);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_POS_ROT {
        let nx, ny, nz, yaw, pitch, on_ground, ok = java_packets::decode_move_pos_rot(payload);
        if ok {
            if !validate_java_move(c, nx, ny, nz, yaw, pitch, on_ground, w, pmgr) {
                return true;
            }
            let rotation_changed = yaw != pmgr.players[c.player_idx].yaw || pitch != pmgr.players[c.player_idx].pitch;
            pmgr.players[c.player_idx].yaw = yaw;
            pmgr.players[c.player_idx].pitch = pitch;
            finish_java_move(s, c, nx, ny, nz, on_ground, rotation_changed, w, pmgr);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_ROT {
        let yaw, pitch, on_ground, ok = java_packets::decode_move_rot(payload);
        if ok {
            pmgr.players[c.player_idx].yaw = yaw;
            pmgr.players[c.player_idx].pitch = pitch;
            if !pmgr.players[c.player_idx].on_ground && on_ground {
                let px = pmgr.players[c.player_idx].x;
                let py = pmgr.players[c.player_idx].y;
                let pz = pmgr.players[c.player_idx].z;
                let fdmg = player::update_movement_in_world(pmgr.players[c.player_idx], w, px, py, pz, on_ground);
                if fdmg > 0.0 {
                    let fall_blk = player::step_block_under_feet(w, px, py, pz);
                    sync_player_fall_damage(s, pmgr, c.player_idx, fdmg, fall_blk);
                }
            } else {
                pmgr.players[c.player_idx].on_ground = on_ground;
            }
            g_pw_pkt.clear();
            java_packets::encode_move_entity_rot(g_pw_pkt, pmgr.players[c.player_idx].entity_id, yaw, pitch, on_ground);
            java_packets::encode_rotate_head(g_pw_pkt, pmgr.players[c.player_idx].entity_id, yaw);
            broadcast_play_except(s, c.fd, g_pw_pkt);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_STATUS {
        let og, ok = java_packets::decode_move_status(payload);
        if ok {
            if !pmgr.players[c.player_idx].on_ground && og {
                let px = pmgr.players[c.player_idx].x;
                let py = pmgr.players[c.player_idx].y;
                let pz = pmgr.players[c.player_idx].z;
                let fdmg = player::update_movement_in_world(pmgr.players[c.player_idx], w, px, py, pz, og);
                if fdmg > 0.0 {
                    let fall_blk = player::step_block_under_feet(w, px, py, pz);
                    sync_player_fall_damage(s, pmgr, c.player_idx, fdmg, fall_blk);
                }
            } else {
                pmgr.players[c.player_idx].on_ground = og;
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_ABILITIES {
        if payload.len >= 1 {
            let flags = payload[0];
            let gm = pmgr.players[c.player_idx].gamemode;
            pmgr.players[c.player_idx].flying = (flags & 0x02) != 0 && (gm == 1 || gm == 3);
            if pmgr.players[c.player_idx].flying {
                pmgr.players[c.player_idx].fall_distance = 0.0;
            }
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
                g_pw_pkt.clear();
                java_packets::encode_player_metadata(g_pw_pkt, pmgr.players[c.player_idx]);
                broadcast_play_except(s, c.fd, g_pw_pkt);
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_INPUT {
        let flags, ok = java_packets::decode_player_input(payload);
        if ok {
            pmgr.players[c.player_idx].input_flags = flags;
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
                g_pw_pkt.clear();
                java_packets::encode_player_metadata(g_pw_pkt, pmgr.players[c.player_idx]);
                broadcast_play_except(s, c.fd, g_pw_pkt);
            }
            // Fall through to handle_play_actions for vehicle dismount / steering input
            if pmgr.players[c.player_idx].riding_entity_id > 0 {
                return false;
            }
        }
    } else if pid == 11 {
        // SB 11 (0x0B): minecraft:chunk_batch_received (f32be chunksPerTick)
        if payload.len >= 4 {
            let cpt, ok = binary::read_f32be(payload, 0);
            if ok && cpt == cpt && cpt >= 0.0 && cpt <= 1024.0 {
                record_chunk_batch_received(c.fd, cpt);
            }
        }
    } else if pid == 13 || pid == 44 {
        // SB 13 (0x0D): minecraft:client_tick_end, SB 44 (0x2C): minecraft:player_loaded
    } else if pid == java_packets::SB_PLAY_CLIENT_INFO {
        let _, n1, ok1 = codec::read_string(payload, 0, 32);
        if ok1 && n1 < payload.len {
            let vd = payload[n1] as i32;
            if vd > 0 { c.client_view_dist = vd; }
            let _, n2, ok2 = codec::read_i32(payload, n1 + 1);
            if ok2 {
                let sp_off = n1 + 1 + n2 + 1;
                if sp_off < payload.len {
                    let skin_parts = payload[sp_off];
                    var main_hand = pmgr.players[c.player_idx].main_hand;
                    let mh, _, ok_mh = codec::read_i32(payload, sp_off + 1);
                    if ok_mh {
                        main_hand = if mh == 0 { 0 } else { 1 };
                    }
                    let meta_changed = pmgr.players[c.player_idx].skin_parts != skin_parts
                        || pmgr.players[c.player_idx].main_hand != main_hand;
                    pmgr.players[c.player_idx].skin_parts = skin_parts;
                    pmgr.players[c.player_idx].main_hand = main_hand;
                    if meta_changed {
                        pmgr.players[c.player_idx].meta_dirty = true;
                        var mp: u8[>..] = [];
                        java_packets::encode_player_metadata(mp, pmgr.players[c.player_idx]);
                        broadcast_play(s, mp);
                    }
                }
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_ACTION {
        let act_st, abx, aby, abz, _, _, act_ok = java_packets::decode_player_action(payload);
        var prev_blk: u16 = blocks::AIR;
        if act_ok && (act_st == 0 || act_st == 3) {
            prev_blk = world::get_block(w, abx, aby, abz);
        }
        handle_play_player_action(s, c, payload, w, pmgr, drop_store, containers);
        if act_ok && !blocks::is_air_like(prev_blk) && world::get_block(w, abx, aby, abz) == blocks::AIR {
            var bname: u8[>..] = [];
            blocks::append_name(prev_blk, bname);
            if bname == "minecraft:stone" {
                let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, "cobblestone");
            } else if bname == "minecraft:deepslate" {
                let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, "cobbled_deepslate");
            } else if bname == "minecraft:diamond_ore" || bname == "minecraft:deepslate_diamond_ore" {
                let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, "diamond");
            } else {
                let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, bname);
            }
        }
    } else if pid == java_packets::SB_PLAY_USE_ITEM_ON {
        handle_play_use_item_on(s, c, payload, w, pmgr, drop_store, mobs, containers);
    } else {
        return false;
    }
    return true;
}
