// Bedrock Edition Protocol 2225 StartGame spawn sequence and redstone/block sync.
namespace bedrock_proto;

import std;
import os;
import core.config;
import core.logging;
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import gameplay.container;
import world.world;
import world.weather;
import world.redstone;
import entity.player;
import entity.mob;
import entity.boat;
import entity.drops;
import entity.combat_sim;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;

const BEDROCK_CHUNK_PUMP_BUDGET_NS:     i64 = 8000000; // 8ms max per batch so 20 Hz tick never starves
const BEDROCK_MAX_NEW_CHUNKS_PER_BATCH: i32 = 2;       // cap brand-new terrain chunk generations per tick batch

var g_sess_lc:        u8[>..]                     = [];
var g_sess_pkt:       u8[>..]                     = [];
var g_bed_rs_changed: redstone::ChangedBlock[>..] = [];
var g_bed_rs_tnt:     redstone::ChangedBlock[>..] = [];

// Phase 1 of Bedrock 26.66 (Protocol 2225) startGame sequence (v1.26.66):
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

    g_sess_pkt.clear();
    bedrock_packets::encode_jigsaw_structure_data(g_sess_pkt);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_voxel_shapes(g_sess_pkt);
    send_reliable(s, peer_idx, g_sess_pkt);

    let sg_rain:    f32 = w.weather_state.rain_level;
    let sg_thunder: f32 = w.weather_state.thunder_level;
    g_sess_pkt.clear();
    bedrock_packets::encode_start_game_with_weather(g_sess_pkt, p.entity_id, p.gamemode, p.x as f32, eye_y, p.z as f32, w.seed, s.world_name, sg_rain, sg_thunder);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_item_registry(g_sess_pkt);
    send_reliable(s, peer_idx, g_sess_pkt);

    logging::info("bedrock", "Sent JigsawStructureData + VoxelShapes + StartGame + ItemRegistry");
}

// Phase 2 of Bedrock 26.66 spawn sequence: called right after ChunkRadiusUpdated on the
// client's first RequestChunkRadius (Protocol 2225 / v1.26.66 order).
fn send_spawn_bootstrap(s: Server&, peer_idx: i64, w: world::World&, pmgr: player::Manager&, drop_store: drops::Store&, mobs: mob::Store&, is_op: bool) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p = pmgr.players[pidx];
    let eye_y: f32 = (p.y + 1.62) as f32;

    g_sess_pkt.clear();
    bedrock_packets::encode_creative_content(g_sess_pkt);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_crafting_data(g_sess_pkt);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_unlocked_recipes(g_sess_pkt);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_play_status(g_sess_pkt, bedrock_packets::PLAY_STATUS_PLAYER_SPAWN);
    send_reliable(s, peer_idx, g_sess_pkt);

    // Register Bedrock 26.66 actor property schemas (climate_variant + sound_variant) before any AddActor.
    g_sess_pkt.clear();
    bedrock_packets::encode_sync_actor_property_pig(g_sess_pkt);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_sync_actor_property_chicken(g_sess_pkt);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_sync_actor_property_cow(g_sess_pkt);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_set_commands_enabled(g_sess_pkt, true);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_update_abilities(g_sess_pkt, p.entity_id, p.gamemode, is_op);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    let cmd_op_lvl: u8 = if is_op { 4 } else { 0 };
    bedrock_packets::encode_available_commands_for_level(g_sess_pkt, cmd_op_lvl);
    send_reliable(s, peer_idx, g_sess_pkt);

    // Mark spawned before pumping initial queued chunks so pump_peer_chunks delivers them immediately.
    s.peers[peer_idx].spawned = true;
    pump_peer_chunks(s, peer_idx, w, 25);

    // Teleport + gamemode + abilities + attributes + actor data (air=300) + 4 inventory windows + time
    s.peers[peer_idx].has_auth_tick = false;
    s.peers[peer_idx].last_auth_tick = 0;
    player::mark_server_teleport(pmgr.players[pidx], p.x, p.y, p.z, 1000000000);
    g_sess_pkt.clear();
    bedrock_packets::encode_move_player_teleport(g_sess_pkt, p.entity_id as! u64, p.x as f32, eye_y, p.z as f32, p.pitch, p.yaw);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_set_player_game_type(g_sess_pkt, p.gamemode);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_update_abilities(g_sess_pkt, p.entity_id, p.gamemode, is_op);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_update_attributes(
        g_sess_pkt,
        p.entity_id as! u64,
        p.health,
        p.max_health,
        p.hunger_state.food,
        p.hunger_state.saturation,
        w.age as! u64,
    );
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_update_xp_attributes(
        g_sess_pkt,
        p.entity_id as! u64,
        p.xp_state.level,
        p.xp_state.progress,
        w.age as! u64,
    );
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_set_actor_data_local(g_sess_pkt, p.entity_id as! u64, w.age as! u64);
    send_reliable(s, peer_idx, g_sess_pkt);

    // Sync persisted/initial inventory (main 36 + armor 4 + offhand 1 + initial MobEquipment) + empty UI window
    sync_player_inventory(s, p.entity_id, pmgr.players[pidx]);
    sync_player_held_equipment(s, p.entity_id, pmgr.players[pidx]);
    g_sess_pkt.clear();
    bedrock_packets::encode_inventory_content_empty(g_sess_pkt, 124, 54);
    send_reliable(s, peer_idx, g_sess_pkt);

    g_sess_pkt.clear();
    bedrock_packets::encode_set_time(g_sess_pkt, w.daytime as i32);
    send_reliable(s, peer_idx, g_sess_pkt);

    // Sync active rain/thunder weather state on join (matches Java handshake.goose & Go weather.go)
    if w.weather_state.phase != weather::Phase.Clear {
        let scaled_rain = (w.weather_state.rain_level * 65535.0) as i32;
        let rain_data = if scaled_rain > 0 { scaled_rain } else { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA };
        g_sess_pkt.clear();
        bedrock_packets::encode_level_event(g_sess_pkt, bedrock_packets::LEVEL_EVENT_START_RAIN, 0.0, 0.0, 0.0, rain_data);
        send_reliable(s, peer_idx, g_sess_pkt);
        if w.weather_state.phase == weather::Phase.Thunder {
            let scaled_th = (w.weather_state.thunder_level * 65535.0) as i32;
            let th_data = if scaled_th > 0 { scaled_th } else { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA };
            g_sess_pkt.clear();
            bedrock_packets::encode_level_event(g_sess_pkt, bedrock_packets::LEVEL_EVENT_START_THUNDER, 0.0, 0.0, 0.0, th_data);
            send_reliable(s, peer_idx, g_sess_pkt);
        }
    }

    // Register the local Bedrock player in their own PlayerList so their skin renders in-hand & third-person,
    // and broadcast them to any other already-spawned Bedrock peers.
    let self_uuid = if s.peers[peer_idx].has_client_uuid { s.peers[peer_idx].client_uuid } else { p.uuid };
    g_sess_pkt.clear();
    bedrock_packets::encode_player_list_add_skin(
        g_sess_pkt,
        self_uuid,
        p.entity_id,
        p.username,
        p.skin_rgba,
        p.skin_width,
        p.skin_height,
        p.skin_slim,
    );
    send_reliable(s, peer_idx, g_sess_pkt);
    broadcast_game_packet_except(s, peer_idx, g_sess_pkt);
    g_sess_pkt.clear();
    bedrock_packets::encode_add_player(g_sess_pkt, self_uuid, p.username, p.entity_id, p.x as f32, p.y as f32, p.z as f32, p.pitch, p.yaw, p.gamemode);
    broadcast_game_packet_except(s, peer_idx, g_sess_pkt);

    // Introduce all already-online remote players (Java & Bedrock) to this newly spawned Bedrock peer
    for oi in pmgr.players.len {
        if oi != pidx && pmgr.players[oi].online {
            let op = pmgr.players[oi];
            var op_uuid = op.uuid;
            for pi_o in s.peers.len {
                if s.peers[pi_o].active && s.peers[pi_o].player_idx == oi && s.peers[pi_o].has_client_uuid {
                    op_uuid = s.peers[pi_o].client_uuid;
                    break;
                }
            }
            g_sess_pkt.clear();
            bedrock_packets::encode_player_list_add_skin(
                g_sess_pkt,
                op_uuid,
                op.entity_id,
                op.username,
                op.skin_rgba,
                op.skin_width,
                op.skin_height,
                op.skin_slim,
            );
            send_reliable(s, peer_idx, g_sess_pkt);
            g_sess_pkt.clear();
            bedrock_packets::encode_add_player(g_sess_pkt, op_uuid, op.username, op.entity_id, op.x as f32, op.y as f32, op.z as f32, op.pitch, op.yaw, op.gamemode);
            send_reliable(s, peer_idx, g_sess_pkt);
            let ohs = if op.selected_slot < 9 { op.selected_slot } else { 0 };
            let ohst = op.inventory[ohs];
            if ohst.item_id != 0 && ohst.count > 0 {
                g_sess_pkt.clear();
                bedrock_packets::encode_mob_equipment(g_sess_pkt, op.entity_id as! u64, ohst.item_id, ohst.count, ohs, ohs, 0);
                send_reliable(s, peer_idx, g_sess_pkt);
            }
            if op.sneaking || op.sprinting || op.swimming || op.on_fire {
                g_sess_pkt.clear();
                bedrock_packets::encode_set_actor_data_player(
                    g_sess_pkt,
                    op.entity_id as! u64,
                    op.air_supply,
                    op.breathing,
                    op.sneaking,
                    op.sprinting,
                    op.swimming,
                    op.on_fire,
                    w.age as! u64,
                );
                send_reliable(s, peer_idx, g_sess_pkt);
            }
            if op.skin_rgba.len >= 16384 && op.skin_width > 0 && op.skin_height > 0 {
                g_sess_pkt.clear();
                bedrock_packets::encode_player_skin(g_sess_pkt, op_uuid, op.entity_id, op.skin_rgba, op.skin_width, op.skin_height, op.skin_slim);
                if g_sess_pkt.len > 0 {
                    send_reliable(s, peer_idx, g_sess_pkt);
                }
            }
            pmgr.players[oi].bedrock_spawned = true;
        }
    }

    // Introduce all already-alive mobs within 80-block AOI (matches Go spawnExistingMobs in mobs.go:301)
    for &m in mobs.mobs {
        if !m.alive || !m.spawned_net { continue; }
        let dx = m.x - p.x;
        let dz = m.z - p.z;
        if dx * dx + dz * dz > 6400.0 { continue; }
        g_sess_pkt.clear();
        bedrock_packets::encode_add_actor_mob(
            g_sess_pkt,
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
            mob::is_mob_angry(m),
        );
        send_reliable(s, peer_idx, g_sess_pkt);
    }

    // Introduce all already-alive boats within 80-block AOI
    for b in boat::g_boats {
        if !b.alive { continue; }
        let dx = b.x - p.x;
        let dz = b.z - p.z;
        if dx * dx + dz * dz > 6400.0 { continue; }
        g_sess_pkt.clear();
        bedrock_packets::encode_add_actor_boat(
            g_sess_pkt,
            b.entity_id,
            b.is_chest_boat,
            b.wood_variant,
            b.x as f32,
            b.y as f32,
            b.z as f32,
            b.yaw,
        );
        send_reliable(s, peer_idx, g_sess_pkt);
        if b.passenger_id > 0 {
            g_sess_pkt.clear();
            bedrock_packets::encode_set_actor_link(g_sess_pkt, b.entity_id, b.passenger_id, 1);
            send_reliable(s, peer_idx, g_sess_pkt);
        }
    }

    // Introduce all already-alive item drops within 80-block AOI (matches Go spawnExistingDropsFor in drops.go:728)
    for d in drop_store.items {
        if !d.alive || !d.spawned_net { continue; }
        let dx = d.x - p.x;
        let dz = d.z - p.z;
        if dx * dx + dz * dz > 6400.0 { continue; }
        g_sess_pkt.clear();
        bedrock_packets::encode_add_item_actor(
            g_sess_pkt,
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
        send_reliable(s, peer_idx, g_sess_pkt);
    }

    g_sess_pkt.clear();
    bedrock_packets::encode_set_local_player_init(g_sess_pkt, p.entity_id as! u64);
    send_reliable(s, peer_idx, g_sess_pkt);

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
    if s.peers[peer_idx].chunk_q_head >= s.peers[peer_idx].chunk_q_cx.len { return; }
    let t_start = clock_ns();
    var sent:    i32 = 0;
    var new_gen: i32 = 0;
    while sent < max_send && s.peers[peer_idx].chunk_q_head < s.peers[peer_idx].chunk_q_cx.len {
        if sent > 0 && (clock_ns() - t_start) >= BEDROCK_CHUNK_PUMP_BUDGET_NS { break; }
        let idx = s.peers[peer_idx].chunk_q_head;
        let cx = s.peers[peer_idx].chunk_q_cx[idx];
        let cz = s.peers[peer_idx].chunk_q_cz[idx];
        let already_loaded = world::find_chunk(w, cx, cz) >= 0;
        if !already_loaded && new_gen >= BEDROCK_MAX_NEW_CHUNKS_PER_BATCH && sent > 0 { break; }
        s.peers[peer_idx].chunk_q_head++;
        let cidx = world::ensure_chunk(w, cx, cz);
        if !already_loaded { new_gen++; }
        g_sess_lc.clear();
        bedrock_packets::encode_level_chunk_subchunk_mode(g_sess_lc, w.chunks[cidx]);
        send_reliable(s, peer_idx, g_sess_lc);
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
                g_sess_pkt.clear();
                bedrock_packets::encode_set_actor_data_player(
                    g_sess_pkt,
                    p.entity_id as! u64,
                    p.air_supply,
                    p.breathing,
                    p.sneaking,
                    p.sprinting,
                    p.swimming,
                    p.on_fire,
                    tick,
                );
                send_reliable(s, i, g_sess_pkt);
            }
            if send_attrs {
                g_sess_pkt.clear();
                bedrock_packets::encode_update_vitals_attributes(
                    g_sess_pkt,
                    p.entity_id as! u64,
                    p.health,
                    p.max_health,
                    p.hunger_state.food,
                    p.hunger_state.saturation,
                    tick,
                );
                send_reliable(s, i, g_sess_pkt);
            }
            return;
        }
    }
}

fn sync_player_xp_packet(s: Server&, entity_id: i32, pkt: const u8[:]) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            send_reliable(s, i, pkt);
            return;
        }
    }
}

fn sync_open_furnaces(s: Server&, containers: container::Store&) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].open_window_id != 2 { continue; }
        let fidx = container::find_furnace(containers, s.peers[i].open_bx, s.peers[i].open_by, s.peers[i].open_bz);
        if fidx < 0 { continue; }
        let f = containers.furnaces[fidx];
        var f_ids: u16[3] = [f.input.item_id, f.fuel.item_id, f.output.item_id];
        var f_cnt: u8[3]  = [f.input.count, f.fuel.count, f.output.count];
        g_sess_pkt.clear();
        bedrock_packets::encode_inventory_content(g_sess_pkt, 2, f_ids, f_cnt, 80);
        send_reliable(s, i, g_sess_pkt);
        g_sess_pkt.clear();
        bedrock_packets::encode_container_set_data(g_sess_pkt, 2, 0, f.cook_ticks);
        send_reliable(s, i, g_sess_pkt);
        g_sess_pkt.clear();
        bedrock_packets::encode_container_set_data(g_sess_pkt, 2, 1, f.burn_ticks);
        send_reliable(s, i, g_sess_pkt);
        g_sess_pkt.clear();
        bedrock_packets::encode_container_set_data(g_sess_pkt, 2, 2, f.burn_max);
        send_reliable(s, i, g_sess_pkt);
    }
}

fn sync_player_inventory(s: Server&, entity_id: i32, p: player::Player&) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            var main_ids: u16[36] = [0; 36];
            var main_cnt: u8[36]  = [0; 36];
            var main_dmg: i16[36] = [0; 36];
            for slot in 36 {
                main_ids[slot] = p.inventory[slot].item_id;
                main_cnt[slot] = p.inventory[slot].count;
                main_dmg[slot] = p.inventory[slot].durability;
            }
            g_sess_pkt.clear();
            bedrock_packets::encode_inventory_content_damaged(g_sess_pkt, 0, main_ids, main_cnt, main_dmg, 0);
            send_reliable(s, i, g_sess_pkt);

            // Armor: Bedrock slots 0..3 = helmet(39), chestplate(38), leggings(37), boots(36)
            var arm_ids: u16[4] = [0; 4];
            var arm_cnt: u8[4]  = [0; 4];
            var arm_dmg: i16[4] = [0; 4];
            for a in 4 {
                let st = p.inventory[39 - a];
                arm_ids[a] = st.item_id;
                arm_cnt[a] = st.count;
                arm_dmg[a] = st.durability;
            }
            g_sess_pkt.clear();
            bedrock_packets::encode_inventory_content_damaged(g_sess_pkt, 120, arm_ids, arm_cnt, arm_dmg, 36);
            send_reliable(s, i, g_sess_pkt);

            // Offhand: shared slot 40 (matches Java inventory[40] and Go drops.go)
            var off_ids: u16[1] = [p.inventory[player::SLOT_OFFHAND_LEGACY].item_id];
            var off_cnt: u8[1]  = [p.inventory[player::SLOT_OFFHAND_LEGACY].count];
            var off_dmg: i16[1] = [p.inventory[player::SLOT_OFFHAND_LEGACY].durability];
            g_sess_pkt.clear();
            bedrock_packets::encode_inventory_content_damaged(g_sess_pkt, 119, off_ids, off_cnt, off_dmg, 40);
            send_reliable(s, i, g_sess_pkt);
            return;
        }
    }
}

// Sync a single main-inventory slot (0..35) to a Bedrock player via InventorySlot (0x32)
// so non-held slot updates (such as item pickups) never overwrite the held hotbar slot
// or interrupt first-person hand swing animations.
fn sync_player_inventory_slot(s: Server&, entity_id: i32, slot: i64, p: player::Player&) {
    if slot < 0 || slot >= 36 { return; }
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            let st = p.inventory[slot];
            let nid: i32 = if !item::is_empty(st) { (slot as i32) + 1 } else { 0 };
            let dmg: i32 = if st.durability > 0 { st.durability } else { 0 };
            g_sess_pkt.clear();
            bedrock_packets::encode_inventory_slot_damaged(g_sess_pkt, 0, slot as! u32, st.item_id, st.count, nid, dmg);
            send_reliable(s, i, g_sess_pkt);
            return;
        }
    }
}

// Send initial/respawn MobEquipment to the local Bedrock player so their active hotbar slot is selected.
// Kept separate from sync_player_inventory because sending self-MobEquipment on routine inventory updates
// replays the first-person equip-rise bob and makes hand swing animations look choppy.
fn sync_player_held_equipment(s: Server&, entity_id: i32, p: player::Player&) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            let hs = if p.selected_slot < 9 { p.selected_slot } else { 0 };
            let st = p.inventory[hs];
            let hs_dmg: i32 = if st.durability > 0 { st.durability } else { 0 };
            g_sess_pkt.clear();
            bedrock_packets::encode_mob_equipment_damaged(g_sess_pkt, p.entity_id as! u64, st.item_id, st.count, hs_dmg, hs, hs, 0);
            send_reliable(s, i, g_sess_pkt);
            return;
        }
    }
}

fn send_player_motion(s: Server&, entity_id: i32, vx: f32, vy: f32, vz: f32, tick: u64) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            g_sess_pkt.clear();
            bedrock_packets::encode_set_actor_motion(g_sess_pkt, entity_id as! u64, vx, vy, vz, tick);
            send_reliable(s, i, g_sess_pkt);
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
            g_sess_pkt.clear();
            bedrock_packets::encode_mob_effect(g_sess_pkt, entity_id as! u64, operation, effect_type, amplifier, operation != 3, duration_sec, tick);
            send_reliable(s, i, g_sess_pkt);
            return;
        }
    }
}

fn send_boss_event(
    s:               Server&,
    target_actor_id: i64,
    event_type:      u8,
    name:            const u8[:],
    filtered_name:   const u8[:],
    health_percent:  f32,
    color:           u8,
    overlay:         u8,
) {
    if !has_spawned_peers(s) { return; }
    g_sess_pkt.clear();
    bedrock_packets::encode_boss_event(g_sess_pkt, target_actor_id, event_type, name, filtered_name, health_percent, color, overlay);
    broadcast_game_packet(s, g_sess_pkt);
}

fn kick_player(s: Server&, pmgr: player::Manager&, username: const u8[:], reason: const u8[:]) -> bool {
    for i in s.peers.len {
        if !s.peers[i].active { continue; }
        let pidx = s.peers[i].player_idx;
        if pidx >= 0 && pidx < pmgr.players.len && config::eq_ignore_case(pmgr.players[pidx].username, username) {
            g_sess_pkt.clear();
            bedrock_packets::encode_disconnect(g_sess_pkt, reason);
            send_reliable(s, i, g_sess_pkt);
            pmgr.players[pidx].online = false;
            s.peers[i].active = false;
            return true;
        }
    }
    return false;
}

fn emit_block_change(s: Server&, x: i32, y: i32, z: i32, state: u16) {
    if s.udp_fd >= 0 && has_spawned_peers(s) {
        g_sess_pkt.clear();
        bedrock_packets::encode_update_block(g_sess_pkt, x, y, z, state);
        broadcast_game_packet(s, g_sess_pkt);
    }
    if s.pending_blocks.len < 32 {
        s.pending_blocks.push(BedrockBlockRelay { x: x, y: y, z: z, state: state });
    }
}

fn trigger_redstone_and_tnt(s: Server&, w: world::World&, pmgr: player::Manager&, x: i32, y: i32, z: i32) {
    g_bed_rs_changed.clear();
    g_bed_rs_tnt.clear();
    let _ = redstone::propagate_collect(w, x, y, z, g_bed_rs_changed, g_bed_rs_tnt);
    for ch in g_bed_rs_changed {
        emit_block_change(s, ch.x, ch.y, ch.z, ch.state);
        if redstone::is_bell(ch.state) && redstone::get_prop_bool(ch.state, "powered") {
            g_sess_pkt.clear();
            bedrock_packets::encode_block_event(g_sess_pkt, ch.x, ch.y, ch.z, bedrock_packets::BLOCK_EVENT_BELL_RING, 2);
            broadcast_game_packet(s, g_sess_pkt);
            g_sess_pkt.clear();
            bedrock_packets::encode_bell_block_actor_data(g_sess_pkt, ch.x, ch.y, ch.z, 2);
            broadcast_game_packet(s, g_sess_pkt);
            g_sess_pkt.clear();
            bedrock_packets::encode_play_sound(g_sess_pkt, "block.bell.hit", ch.x + 0.5, ch.y + 0.5, ch.z + 0.5, 2.0, 1.0);
            broadcast_game_packet(s, g_sess_pkt);
            if s.pending_effects.len < 32 {
                s.pending_effects.push(BedrockEffectRelay { kind: 4, entity_id: 0, x: ch.x, y: ch.y, z: ch.z, data: 2 });
            }
        }
    }
    for tnt in g_bed_rs_tnt {
        let _ = combat_sim::spawn_primed_tnt_default(combat_sim::g_primed_tnt, w, tnt.x, tnt.y, tnt.z);
        emit_block_change(s, tnt.x, tnt.y, tnt.z, blocks::AIR);
    }
}
