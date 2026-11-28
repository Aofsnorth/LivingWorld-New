// Bedrock Edition Protocol 2193 StartGame spawn sequence and redstone/block sync.
namespace bedrock_proto;

import std;
import core.config;
import core.logging;
import gameplay.blocks;
import world.world;
import world.weather;
import world.redstone;
import entity.player;
import entity.mob;
import entity.drops;
import entity.combat_sim;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;

// Phase 1 of Bedrock 26.52 (Protocol 2193) startGame sequence (matches gophertunnel v1.62.0):
// sends JigsawStructureData -> VoxelShapes -> StartGame -> ItemRegistry, then waits for
// the client's RequestChunkRadius before sending ChunkRadiusUpdated + PlayerSpawn + chunks.
fn send_start_game_sequence(s: Server&, peer_idx: i64, w: world::World&, pmgr: player::Manager&) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p = pmgr.players[pidx];
    let scx = world::floor_div16(floor(p.x) as i32);
    let scz = world::floor_div16(floor(p.z) as i32);
    s.peers[peer_idx].last_cx = scx;
    s.peers[peer_idx].last_cz = scz;
    let eye_y: f32 = (p.y + 1.62) as f32;

    var jig: u8[>..] = [];
    bedrock_packets::encode_jigsaw_structure_data(jig);
    send_reliable(s, peer_idx, jig);

    var vox: u8[>..] = [];
    bedrock_packets::encode_voxel_shapes(vox);
    send_reliable(s, peer_idx, vox);

    var sg: u8[>..] = [];
    bedrock_packets::encode_start_game(sg, p.entity_id, p.gamemode, p.x as f32, eye_y, p.z as f32, w.seed, s.world_name);
    send_reliable(s, peer_idx, sg);

    var ireg: u8[>..] = [];
    bedrock_packets::encode_item_registry(ireg);
    send_reliable(s, peer_idx, ireg);

    logging::info("bedrock", "Sent JigsawStructureData + VoxelShapes + StartGame + ItemRegistry");
}

// Phase 2 of Bedrock 26.52 spawn sequence: called right after ChunkRadiusUpdated on the
// client's first RequestChunkRadius (matches gophertunnel v1.62.0 + LivingWorld Go order).
fn send_spawn_bootstrap(s: Server&, peer_idx: i64, w: world::World&, pmgr: player::Manager&, drop_store: drops::Store&, mobs: mob::Store&, is_op: bool) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p = pmgr.players[pidx];
    let eye_y: f32 = (p.y + 1.62) as f32;

    var ps: u8[>..] = [];
    bedrock_packets::encode_play_status(ps, bedrock_packets::PLAY_STATUS_PLAYER_SPAWN);
    send_reliable(s, peer_idx, ps);

    var cc: u8[>..] = [];
    bedrock_packets::encode_creative_content_empty(cc);
    send_reliable(s, peer_idx, cc);

    var ce: u8[>..] = [];
    bedrock_packets::encode_set_commands_enabled(ce, is_op);
    send_reliable(s, peer_idx, ce);

    var cmds: u8[>..] = [];
    bedrock_packets::encode_available_commands(cmds);
    send_reliable(s, peer_idx, cmds);

    // Mark spawned before pumping initial queued chunks so pump_peer_chunks delivers them immediately.
    s.peers[peer_idx].spawned = true;
    pump_peer_chunks(s, peer_idx, w, 9);

    // Teleport + gamemode + abilities + attributes + actor data (air=300) + 4 inventory windows + time
    s.peers[peer_idx].has_auth_tick = false;
    s.peers[peer_idx].last_auth_tick = 0;
    player::mark_server_teleport(pmgr.players[pidx], p.x, p.y, p.z, 1000000000);
    var tp: u8[>..] = [];
    bedrock_packets::encode_move_player_teleport(tp, p.entity_id as! u64, p.x as f32, eye_y, p.z as f32, p.pitch, p.yaw);
    send_reliable(s, peer_idx, tp);

    var gm: u8[>..] = [];
    bedrock_packets::encode_set_player_game_type(gm, p.gamemode);
    send_reliable(s, peer_idx, gm);

    var ab: u8[>..] = [];
    bedrock_packets::encode_update_abilities(ab, p.entity_id, p.gamemode, is_op);
    send_reliable(s, peer_idx, ab);

    var attrs: u8[>..] = [];
    bedrock_packets::encode_update_attributes(
        attrs,
        p.entity_id as! u64,
        p.health,
        p.max_health,
        p.hunger_state.food,
        p.hunger_state.saturation,
        w.age as! u64,
    );
    send_reliable(s, peer_idx, attrs);

    var ad: u8[>..] = [];
    bedrock_packets::encode_set_actor_data_local(ad, p.entity_id as! u64, w.age as! u64);
    send_reliable(s, peer_idx, ad);

    // Sync persisted/initial inventory (main 36 + armor 4 + offhand 1 + MobEquipment) + empty UI window
    sync_player_inventory(s, p.entity_id, pmgr.players[pidx]);
    var inv_ui: u8[>..] = [];
    bedrock_packets::encode_inventory_content_empty(inv_ui, 124, 54);
    send_reliable(s, peer_idx, inv_ui);

    var st: u8[>..] = [];
    bedrock_packets::encode_set_time(st, w.daytime as i32);
    send_reliable(s, peer_idx, st);

    // Sync active rain/thunder weather state on join (matches Java handshake.goose & Go weather.go)
    if w.weather_state.phase != weather::Phase.Clear {
        var rain_ev: u8[>..] = [];
        bedrock_packets::encode_level_event(rain_ev, 3001, 0.0, 0.0, 0.0, 65535);
        send_reliable(s, peer_idx, rain_ev);
        if w.weather_state.phase == weather::Phase.Thunder {
            var th_ev: u8[>..] = [];
            bedrock_packets::encode_level_event(th_ev, 3002, 0.0, 0.0, 0.0, 65535);
            send_reliable(s, peer_idx, th_ev);
        }
    }

    // Introduce all already-online remote players (Java & Bedrock) to this newly spawned Bedrock peer
    for oi in pmgr.players.len {
        if oi != pidx && pmgr.players[oi].online {
            let op = pmgr.players[oi];
            var pl: u8[>..] = [];
            bedrock_packets::encode_player_list_add_skin(
                pl,
                op.uuid,
                op.entity_id,
                op.username,
                op.skin_rgba,
                op.skin_width,
                op.skin_height,
                op.skin_slim,
            );
            send_reliable(s, peer_idx, pl);
            var ap: u8[>..] = [];
            bedrock_packets::encode_add_player(ap, op.uuid, op.username, op.entity_id, op.x as f32, op.y as f32, op.z as f32, op.pitch, op.yaw, op.gamemode);
            send_reliable(s, peer_idx, ap);
            let ohs = if op.selected_slot < 9 { op.selected_slot } else { 0 };
            let ohst = op.inventory[ohs];
            if ohst.item_id != 0 && ohst.count > 0 {
                var oeq: u8[>..] = [];
                bedrock_packets::encode_mob_equipment(oeq, op.entity_id as! u64, ohst.item_id, ohst.count, ohs, ohs, 0);
                send_reliable(s, peer_idx, oeq);
            }
            if op.sneaking || op.sprinting || op.swimming || op.on_fire {
                var oad: u8[>..] = [];
                bedrock_packets::encode_set_actor_data_player(
                    oad,
                    op.entity_id as! u64,
                    op.air_supply,
                    op.breathing,
                    op.sneaking,
                    op.sprinting,
                    op.swimming,
                    op.on_fire,
                    w.age as! u64,
                );
                send_reliable(s, peer_idx, oad);
            }
            pmgr.players[oi].bedrock_spawned = true;
        }
    }

    // Introduce all already-alive mobs within 80-block AOI (matches Go spawnExistingMobs in mobs.go:301)
    for m in mobs.mobs {
        if !m.alive || !m.spawned_net { continue; }
        let dx = m.x - p.x;
        let dz = m.z - p.z;
        if dx * dx + dz * dz > 6400.0 { continue; }
        var bsp: u8[>..] = [];
        bedrock_packets::encode_add_actor_mob(
            bsp,
            m.entity_id,
            mob::def_by_id(m.species).name,
            m.x as f32,
            m.y as f32,
            m.z as f32,
            m.head_pitch,
            m.yaw,
            m.head_yaw,
            m.baby,
            m.size,
            m.fire_ticks > 0,
            m.fuse_progress > 0,
        );
        send_reliable(s, peer_idx, bsp);
    }

    // Introduce all already-alive item drops within 80-block AOI (matches Go spawnExistingDropsFor in drops.go:728)
    for d in drop_store.items {
        if !d.alive || !d.spawned_net { continue; }
        let dx = d.x - p.x;
        let dz = d.z - p.z;
        if dx * dx + dz * dz > 6400.0 { continue; }
        var dpkt: u8[>..] = [];
        bedrock_packets::encode_add_item_actor(
            dpkt,
            d.id,
            d.stack.item_id,
            d.stack.count,
            d.x as f32,
            d.y as f32,
            d.z as f32,
            0.0,
            0.0,
            0.0,
        );
        send_reliable(s, peer_idx, dpkt);
    }

    var init_pkt: u8[>..] = [];
    bedrock_packets::encode_set_local_player_init(init_pkt, p.entity_id as! u64);
    send_reliable(s, peer_idx, init_pkt);

    logging::info("bedrock", "Sent PlayerSpawn + CreativeContent + LevelChunks + SetLocalPlayerAsInitialised");
}

fn enqueue_peer_chunk(s: Server&, peer_idx: i64, cx: i32, cz: i32) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    // Compact queue if head has advanced past half
    if s.peers[peer_idx].chunk_q_head > 0 && s.peers[peer_idx].chunk_q_head >= s.peers[peer_idx].chunk_q_cx.len {
        s.peers[peer_idx].chunk_q_cx.clear();
        s.peers[peer_idx].chunk_q_cz.clear();
        s.peers[peer_idx].chunk_q_head = 0;
    }
    if s.peers[peer_idx].chunk_q_cx.len >= 512 { return; }
    s.peers[peer_idx].chunk_q_cx.push(cx);
    s.peers[peer_idx].chunk_q_cz.push(cz);
}

fn pump_peer_chunks(s: Server&, peer_idx: i64, w: world::World&, max_send: i32) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    if !s.peers[peer_idx].active || !s.peers[peer_idx].spawned { return; }
    var sent: i32 = 0;
    while sent < max_send && s.peers[peer_idx].chunk_q_head < s.peers[peer_idx].chunk_q_cx.len {
        let idx = s.peers[peer_idx].chunk_q_head;
        let cx = s.peers[peer_idx].chunk_q_cx[idx];
        let cz = s.peers[peer_idx].chunk_q_cz[idx];
        s.peers[peer_idx].chunk_q_head++;
        let cidx = world::ensure_chunk(w, cx, cz);
        var lc: u8[>..] = [];
        bedrock_packets::encode_level_chunk_subchunk_mode(lc, w.chunks[cidx]);
        send_reliable(s, peer_idx, lc);
        sent++;
    }
    if s.peers[peer_idx].chunk_q_head >= s.peers[peer_idx].chunk_q_cx.len && s.peers[peer_idx].chunk_q_cx.len > 0 {
        s.peers[peer_idx].chunk_q_cx.clear();
        s.peers[peer_idx].chunk_q_cz.clear();
        s.peers[peer_idx].chunk_q_head = 0;
    }
}

fn sync_player_vitals(s: Server&, p: player::Player&, tick: u64, send_meta: bool, send_attrs: bool) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == p.entity_id {
            if send_meta {
                var ad: u8[>..] = [];
                bedrock_packets::encode_set_actor_data_player(
                    ad,
                    p.entity_id as! u64,
                    p.air_supply,
                    p.breathing,
                    p.sneaking,
                    p.sprinting,
                    p.swimming,
                    p.on_fire,
                    tick,
                );
                send_reliable(s, i, ad);
            }
            if send_attrs {
                var attrs: u8[>..] = [];
                bedrock_packets::encode_update_attributes(
                    attrs,
                    p.entity_id as! u64,
                    p.health,
                    p.max_health,
                    p.hunger_state.food,
                    p.hunger_state.saturation,
                    tick,
                );
                send_reliable(s, i, attrs);
            }
            return;
        }
    }
}

fn sync_player_inventory(s: Server&, entity_id: i32, p: player::Player&) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            var main_ids: u16[36] = [0; 36];
            var main_cnt: u8[36]  = [0; 36];
            for slot in 36 {
                main_ids[slot] = p.inventory[slot].item_id;
                main_cnt[slot] = p.inventory[slot].count;
            }
            var inv0: u8[>..] = [];
            bedrock_packets::encode_inventory_content(inv0, 0, main_ids, main_cnt, 0);
            send_reliable(s, i, inv0);

            // Armor: Bedrock slots 0..3 = helmet(39), chestplate(38), leggings(37), boots(36)
            var arm_ids: u16[4] = [0; 4];
            var arm_cnt: u8[4]  = [0; 4];
            for a in 4 {
                let st = p.inventory[39 - a];
                arm_ids[a] = st.item_id;
                arm_cnt[a] = st.count;
            }
            var inv_arm: u8[>..] = [];
            bedrock_packets::encode_inventory_content(inv_arm, 120, arm_ids, arm_cnt, 36);
            send_reliable(s, i, inv_arm);

            // Offhand: shared slot 40 (matches Java inventory[40] and Go drops.go)
            var off_ids: u16[1]  = [p.inventory[player::SLOT_OFFHAND_LEGACY].item_id];
            var off_cnt: u8[1]   = [p.inventory[player::SLOT_OFFHAND_LEGACY].count];
            var inv_off: u8[>..] = [];
            bedrock_packets::encode_inventory_content(inv_off, 119, off_ids, off_cnt, 40);
            send_reliable(s, i, inv_off);

            let hs = if p.selected_slot < 9 { p.selected_slot } else { 0 };
            var eq0: u8[>..] = [];
            bedrock_packets::encode_mob_equipment(eq0, p.entity_id as! u64, main_ids[hs], main_cnt[hs], hs, hs, 0);
            send_reliable(s, i, eq0);
            return;
        }
    }
}

fn send_player_motion(s: Server&, entity_id: i32, vx: f32, vy: f32, vz: f32, tick: u64) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            var mpkt: u8[>..] = [];
            bedrock_packets::encode_set_actor_motion(mpkt, entity_id as! u64, vx, vy, vz, tick);
            send_reliable(s, i, mpkt);
            return;
        }
    }
}

fn send_mob_effect(
    s:            Server&,
    entity_id:    i32,
    operation:    u8,
    effect_type:  i32,
    amplifier:    i32,
    duration_sec: i32,
    tick:         u64,
) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            var pkt: u8[>..] = [];
            bedrock_packets::encode_mob_effect(pkt, entity_id as! u64, operation, effect_type, amplifier, operation != 3, duration_sec, tick);
            send_reliable(s, i, pkt);
            return;
        }
    }
}

fn kick_player(s: Server&, pmgr: player::Manager&, username: const u8[:], reason: const u8[:]) -> bool {
    for i in s.peers.len {
        if !s.peers[i].active { continue; }
        let pidx = s.peers[i].player_idx;
        if pidx >= 0 && pidx < pmgr.players.len && config::eq_ignore_case(pmgr.players[pidx].username, username) {
            var disc: u8[>..] = [];
            bedrock_packets::encode_disconnect(disc, reason);
            send_reliable(s, i, disc);
            pmgr.players[pidx].online = false;
            s.peers[i].active = false;
            return true;
        }
    }
    return false;
}

fn emit_block_change(s: Server&, x: i32, y: i32, z: i32, state: u16) {
    var ub: u8[>..] = [];
    bedrock_packets::encode_update_block(ub, x, y, z, state);
    broadcast_game_packet(s, ub);
    if s.pending_blocks.len < 32 {
        s.pending_blocks.push(BedrockBlockRelay { x: x, y: y, z: z, state: state });
    }
}

fn trigger_redstone_and_tnt(s: Server&, w: world::World&, pmgr: player::Manager&, x: i32, y: i32, z: i32) {
    var changed:  redstone::ChangedBlock[>..] = [];
    var tnt_hits: redstone::ChangedBlock[>..] = [];
    let _ = redstone::propagate_collect(w, x, y, z, changed, tnt_hits);
    for ch in changed {
        emit_block_change(s, ch.x, ch.y, ch.z, ch.state);
    }
    for tnt in tnt_hits {
        world::set_block(w, tnt.x, tnt.y, tnt.z, blocks::AIR);
        emit_block_change(s, tnt.x, tnt.y, tnt.z, blocks::AIR);
        let _ = combat_sim::explode(w, pmgr, tnt.x + 0.5, tnt.y + 0.5, tnt.z + 0.5, 3.0);
        var dz: i32 = -2;
        while dz <= 2 {
            var dy: i32 = -2;
            while dy <= 2 {
                var dx: i32 = -2;
                while dx <= 2 {
                    let bx = tnt.x + dx;
                    let by = tnt.y + dy;
                    let bz = tnt.z + dz;
                    if world::get_block(w, bx, by, bz) == blocks::AIR {
                        emit_block_change(s, bx, by, bz, blocks::AIR);
                    }
                    dx++;
                }
                dy++;
            }
            dz++;
        }
    }
}
