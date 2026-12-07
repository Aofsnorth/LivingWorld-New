// Bedrock Edition Protocol 2225 StartGame and spawn bootstrap sequences.
namespace bedrock_proto;

import std;
import core.access;
import core.logging;
import gameplay.item;
import world.world;
import world.weather;
import entity.player;
import entity.mob;
import entity.boat;
import entity.drops;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;

var g_spawn_pkt: u8[>..] = [];

// Maps internal Player.gamemode (0=Survival, 1=Creative, 2=Adventure, 3=Spectator) to
// Bedrock Protocol 2225 wire GameType (3 -> 6). Mirrors `play.goose:bedrock_wire_gamemode`
// without creating a `session_spawn -> play -> handshake` import cycle.
fn spawn_wire_gamemode(internal_gm: i32) -> i32 {
    if internal_gm == 3 { return 6; }
    if internal_gm >= 0 && internal_gm <= 2 { return internal_gm; }
    return 0;
}

// Maps internal Player.dim (0=Overworld, -1=Nether, 1=End) to Bedrock 26.66 wire
// dimension ID (0=Overworld, 1=Nether, 2=End) without importing `play_dimension`.
fn spawn_wire_bedrock_dim(world_dim: i32) -> i32 {
    if world_dim == world::DIM_NETHER { return bedrock_packets::BEDROCK_DIM_NETHER; }
    if world_dim == world::DIM_END { return bedrock_packets::BEDROCK_DIM_END; }
    return bedrock_packets::BEDROCK_DIM_OVERWORLD;
}

// Maps World.is_superflat to Bedrock 26.66 LevelSettings GeneratorType (2=Flat, 1=Overworld).
fn spawn_wire_bedrock_generator(is_superflat: bool) -> i32 {
    if is_superflat { return bedrock_packets::BEDROCK_GEN_FLAT; }
    return bedrock_packets::BEDROCK_GEN_OVERWORLD;
}

// Phase 1 of Bedrock 26.66 (Protocol 2225) startGame sequence (v1.26.66):
// sends JigsawStructureData -> VoxelShapes -> StartGame -> ItemRegistry, then waits for
// the client's RequestChunkRadius before sending ChunkRadiusUpdated + PlayerSpawn + chunks.
fn send_start_game_sequence(s: Server&, peer_idx: i64, w: world::World&, pmgr: player::Manager&) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p = pmgr.players[pidx];
    let join_dim = p.dim;
    let scx = world::floor_div16(floor(p.x) as i32);
    let scz = world::floor_div16(floor(p.z) as i32);
    s.peers[peer_idx].current_dim = join_dim;
    s.peers[peer_idx].last_cx = scx;
    s.peers[peer_idx].last_cz = scz;
    let eye_y: f32 = (p.y + 1.62) as f32;

    g_spawn_pkt.clear();
    bedrock_packets::encode_jigsaw_structure_data(g_spawn_pkt);
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_voxel_shapes(g_spawn_pkt);
    send_reliable(s, peer_idx, g_spawn_pkt);

    let sg_rain:    f32 = if join_dim == world::DIM_OVERWORLD { w.weather_state.rain_level } else { 0.0 };
    let sg_thunder: f32 = if join_dim == world::DIM_OVERWORLD { w.weather_state.thunder_level } else { 0.0 };
    let sg_is_op = access::is_op(access::g_ops, p.username);
    let sg_generator = spawn_wire_bedrock_generator(w.is_superflat);
    g_spawn_pkt.clear();
    bedrock_packets::encode_start_game_full(
        g_spawn_pkt,
        p.entity_id,
        spawn_wire_gamemode(p.gamemode),
        p.x as f32,
        eye_y,
        p.z as f32,
        w.seed,
        s.world_name,
        sg_rain,
        sg_thunder,
        spawn_wire_bedrock_dim(join_dim),
        sg_is_op,
        w.difficulty,
        sg_generator,
    );
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_item_registry(g_spawn_pkt);
    send_reliable(s, peer_idx, g_spawn_pkt);

    logging::info("bedrock", "Sent JigsawStructureData + VoxelShapes + StartGame + ItemRegistry");
}

// Phase 2 of Bedrock 26.66 spawn sequence: called right after ChunkRadiusUpdated on the
// client's first RequestChunkRadius (Protocol 2225 / v1.26.66 order).
fn send_spawn_bootstrap(s: Server&, peer_idx: i64, w: world::World&, pmgr: player::Manager&, drop_store: drops::Store&, mobs: mob::Store&, is_op: bool) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p = pmgr.players[pidx];
    let join_dim = p.dim;
    s.peers[peer_idx].current_dim = join_dim;
    let eye_y: f32 = (p.y + 1.62) as f32;

    g_spawn_pkt.clear();
    bedrock_packets::encode_creative_content(g_spawn_pkt);
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_crafting_data(g_spawn_pkt);
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_unlocked_recipes(g_spawn_pkt);
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_play_status(g_spawn_pkt, bedrock_packets::PLAY_STATUS_PLAYER_SPAWN);
    send_reliable(s, peer_idx, g_spawn_pkt);

    // Register Bedrock 26.66 actor property schemas (climate_variant + sound_variant) before any AddActor.
    g_spawn_pkt.clear();
    bedrock_packets::encode_sync_actor_property_pig(g_spawn_pkt);
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_sync_actor_property_chicken(g_spawn_pkt);
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_sync_actor_property_cow(g_spawn_pkt);
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_set_commands_enabled(g_spawn_pkt, true);
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_update_abilities(g_spawn_pkt, p.entity_id, p.gamemode, is_op);
    send_reliable(s, peer_idx, g_spawn_pkt);

    // Pair UpdateAbilities (0xBB) with UpdateAdventureSettings (0xBC) matching gamemode/permissions.
    let adv_no_pvm = p.gamemode == 3;
    let adv_no_mvp = p.gamemode == 1 || p.gamemode == 3;
    let adv_immutable = p.gamemode == 3 || (p.gamemode == 2 && !is_op);
    g_spawn_pkt.clear();
    bedrock_packets::encode_update_adventure_settings(g_spawn_pkt, adv_no_pvm, adv_no_mvp, adv_immutable, true, true);
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    let cmd_op_lvl: u8 = if is_op { 4 } else { 0 };
    bedrock_packets::encode_available_commands_for_level(g_spawn_pkt, cmd_op_lvl);
    send_reliable(s, peer_idx, g_spawn_pkt);

    // Mark spawned before pumping initial queued chunks so pump_peer_chunks delivers them immediately.
    s.peers[peer_idx].spawned = true;
    pump_peer_chunks(s, peer_idx, w, 25);

    // Teleport + gamemode + abilities + attributes + actor data (air=300) + 4 inventory windows + time
    s.peers[peer_idx].has_auth_tick = false;
    s.peers[peer_idx].last_auth_tick = 0;
    player::mark_server_teleport(pmgr.players[pidx], p.x, p.y, p.z, 1000000000);
    g_spawn_pkt.clear();
    bedrock_packets::encode_move_player_teleport(g_spawn_pkt, p.entity_id as! u64, p.x as f32, eye_y, p.z as f32, p.pitch, p.yaw);
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_set_player_game_type(g_spawn_pkt, spawn_wire_gamemode(p.gamemode));
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_update_abilities(g_spawn_pkt, p.entity_id, p.gamemode, is_op);
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_update_attributes(
        g_spawn_pkt,
        p.entity_id as! u64,
        p.health,
        p.max_health,
        p.hunger_state.food,
        p.hunger_state.saturation,
        w.age as! u64,
    );
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_update_xp_attributes(
        g_spawn_pkt,
        p.entity_id as! u64,
        p.xp_state.level,
        p.xp_state.progress,
        w.age as! u64,
    );
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_set_actor_data_local(g_spawn_pkt, p.entity_id as! u64, w.age as! u64);
    send_reliable(s, peer_idx, g_spawn_pkt);

    // Sync persisted/initial inventory (main 36 + armor 4 + offhand 1 + initial MobEquipment) + empty UI window
    sync_player_inventory(s, p.entity_id, pmgr.players[pidx]);
    sync_player_held_equipment(s, p.entity_id, pmgr.players[pidx]);
    g_spawn_pkt.clear();
    bedrock_packets::encode_inventory_content_empty(g_spawn_pkt, WINDOW_ID_UI, 54);
    send_reliable(s, peer_idx, g_spawn_pkt);

    g_spawn_pkt.clear();
    bedrock_packets::encode_set_time(g_spawn_pkt, w.daytime as i32);
    send_reliable(s, peer_idx, g_spawn_pkt);

    // Sync active rain/thunder weather state on join (Overworld only; matches Java handshake.goose & Go weather.go)
    if join_dim == world::DIM_OVERWORLD && w.weather_state.phase != weather::Phase.Clear {
        let max_w: f32 = bedrock_packets::LEVEL_EVENT_WEATHER_MAX_DATA;
        let scaled_rain = (w.weather_state.rain_level * max_w) as i32;
        let rain_data = if scaled_rain > 0 { scaled_rain } else { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA };
        g_spawn_pkt.clear();
        bedrock_packets::encode_level_event(g_spawn_pkt, bedrock_packets::LEVEL_EVENT_START_RAIN, 0.0, 0.0, 0.0, rain_data);
        send_reliable(s, peer_idx, g_spawn_pkt);
        if w.weather_state.phase == weather::Phase.Thunder {
            let scaled_th = (w.weather_state.thunder_level * max_w) as i32;
            let th_data = if scaled_th > 0 { scaled_th } else { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA };
            g_spawn_pkt.clear();
            bedrock_packets::encode_level_event(g_spawn_pkt, bedrock_packets::LEVEL_EVENT_START_THUNDER, 0.0, 0.0, 0.0, th_data);
            send_reliable(s, peer_idx, g_spawn_pkt);
        }
    }

    // Register the local Bedrock player in their own PlayerList so their skin renders in-hand & third-person,
    // and broadcast them to any other already-spawned Bedrock peers.
    let self_uuid = if s.peers[peer_idx].has_client_uuid { s.peers[peer_idx].client_uuid } else { p.uuid };
    g_spawn_pkt.clear();
    if player::has_skin_slot(pmgr, pidx) {
        let sslot = pmgr.players[pidx].skin_slot;
        bedrock_packets::encode_player_list_add_full(
            g_spawn_pkt,
            self_uuid,
            p.entity_id,
            p.username,
            p.xuid,
            p.playfab_id,
            pmgr.skins[sslot].skin_rgba,
            pmgr.skins[sslot].skin_width,
            pmgr.skins[sslot].skin_height,
            pmgr.skins[sslot].skin_slim,
            pmgr.skins[sslot].cape_rgba,
            pmgr.skins[sslot].cape_width,
            pmgr.skins[sslot].cape_height,
            pmgr.skins[sslot].cape_id,
        );
    } else {
        bedrock_packets::encode_player_list_add_skin(
            g_spawn_pkt,
            self_uuid,
            p.entity_id,
            p.username,
            "",
            0,
            0,
            false,
        );
    }
    send_reliable(s, peer_idx, g_spawn_pkt);
    broadcast_game_packet_except(s, peer_idx, g_spawn_pkt);
    g_spawn_pkt.clear();
    bedrock_packets::encode_add_player(g_spawn_pkt, self_uuid, p.username, p.entity_id, p.x as f32, p.y as f32, p.z as f32, p.pitch, p.yaw, spawn_wire_gamemode(p.gamemode));
    broadcast_game_packet_except_dim(s, p.dim, peer_idx, g_spawn_pkt);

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
            g_spawn_pkt.clear();
            if player::has_skin_slot(pmgr, oi) {
                let oslot = pmgr.players[oi].skin_slot;
                bedrock_packets::encode_player_list_add_full(
                    g_spawn_pkt,
                    op_uuid,
                    op.entity_id,
                    op.username,
                    op.xuid,
                    op.playfab_id,
                    pmgr.skins[oslot].skin_rgba,
                    pmgr.skins[oslot].skin_width,
                    pmgr.skins[oslot].skin_height,
                    pmgr.skins[oslot].skin_slim,
                    pmgr.skins[oslot].cape_rgba,
                    pmgr.skins[oslot].cape_width,
                    pmgr.skins[oslot].cape_height,
                    pmgr.skins[oslot].cape_id,
                );
            } else {
                bedrock_packets::encode_player_list_add_skin(
                    g_spawn_pkt,
                    op_uuid,
                    op.entity_id,
                    op.username,
                    "",
                    0,
                    0,
                    false,
                );
            }
            send_reliable(s, peer_idx, g_spawn_pkt);
            if op.dim == join_dim {
                g_spawn_pkt.clear();
                bedrock_packets::encode_add_player(g_spawn_pkt, op_uuid, op.username, op.entity_id, op.x as f32, op.y as f32, op.z as f32, op.pitch, op.yaw, spawn_wire_gamemode(op.gamemode));
                send_reliable(s, peer_idx, g_spawn_pkt);
                let ohs = if op.selected_slot < 9 { op.selected_slot } else { 0 };
                let ohst = op.inventory[ohs];
                if ohst.item_id != item::ITEM_AIR && ohst.count > 0 {
                    g_spawn_pkt.clear();
                    bedrock_packets::encode_mob_equipment(g_spawn_pkt, op.entity_id as! u64, ohst.item_id, ohst.count, ohs, ohs, WINDOW_ID_INVENTORY);
                    send_reliable(s, peer_idx, g_spawn_pkt);
                }
                if op.sneaking || op.sprinting || op.swimming || op.on_fire {
                    g_spawn_pkt.clear();
                    bedrock_packets::encode_set_actor_data_player(
                        g_spawn_pkt,
                        op.entity_id as! u64,
                        op.air_supply,
                        op.breathing,
                        op.sneaking,
                        op.sprinting,
                        op.swimming,
                        op.on_fire,
                        w.age as! u64,
                    );
                    send_reliable(s, peer_idx, g_spawn_pkt);
                }
                pmgr.players[oi].bedrock_spawned = true;
            }
            if player::has_skin_slot(pmgr, oi) {
                let oslot = pmgr.players[oi].skin_slot;
                if pmgr.skins[oslot].skin_rgba.len >= 16384 && pmgr.skins[oslot].skin_width > 0 && pmgr.skins[oslot].skin_height > 0 {
                    g_spawn_pkt.clear();
                    bedrock_packets::encode_player_skin_full(
                        g_spawn_pkt,
                        op_uuid,
                        op.entity_id,
                        pmgr.skins[oslot].skin_rgba,
                        pmgr.skins[oslot].skin_width,
                        pmgr.skins[oslot].skin_height,
                        pmgr.skins[oslot].skin_slim,
                        pmgr.skins[oslot].cape_rgba,
                        pmgr.skins[oslot].cape_width,
                        pmgr.skins[oslot].cape_height,
                        pmgr.skins[oslot].cape_id,
                    );
                    if g_spawn_pkt.len > 0 {
                        send_reliable(s, peer_idx, g_spawn_pkt);
                    }
                }
            }
        }
    }

    // Introduce all already-alive mobs within 80-block AOI (matches Go spawnExistingMobs in mobs.go:301)
    for &m in mobs.mobs {
        if !m.alive || !m.spawned_net || m.dim != join_dim { continue; }
        let dx = m.x - p.x;
        let dz = m.z - p.z;
        if dx * dx + dz * dz > 6400.0 { continue; }
        g_spawn_pkt.clear();
        bedrock_packets::encode_add_actor_mob(
            g_spawn_pkt,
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
        send_reliable(s, peer_idx, g_spawn_pkt);
    }

    // Introduce all already-alive boats within 80-block AOI
    for b in boat::g_boats {
        if !b.alive || b.dim != join_dim { continue; }
        let dx = b.x - p.x;
        let dz = b.z - p.z;
        if dx * dx + dz * dz > 6400.0 { continue; }
        g_spawn_pkt.clear();
        bedrock_packets::encode_add_actor_boat(
            g_spawn_pkt,
            b.entity_id,
            b.is_chest_boat,
            b.wood_variant,
            b.x as f32,
            b.y as f32,
            b.z as f32,
            b.yaw,
        );
        send_reliable(s, peer_idx, g_spawn_pkt);
        if b.passenger_id > 0 {
            g_spawn_pkt.clear();
            bedrock_packets::encode_set_actor_link(g_spawn_pkt, b.entity_id, b.passenger_id, 1);
            send_reliable(s, peer_idx, g_spawn_pkt);
        }
    }

    // Introduce all already-alive item drops within 80-block AOI (matches Go spawnExistingDropsFor in drops.go:728)
    for d in drop_store.items {
        if !d.alive || !d.spawned_net || d.dim != join_dim { continue; }
        let dx = d.x - p.x;
        let dz = d.z - p.z;
        if dx * dx + dz * dz > 6400.0 { continue; }
        g_spawn_pkt.clear();
        bedrock_packets::encode_add_item_actor(
            g_spawn_pkt,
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
        send_reliable(s, peer_idx, g_spawn_pkt);
    }

    g_spawn_pkt.clear();
    bedrock_packets::encode_set_local_player_init(g_spawn_pkt, p.entity_id as! u64);
    send_reliable(s, peer_idx, g_spawn_pkt);

    logging::info("bedrock", "Sent PlayerSpawn + CreativeContent + LevelChunks + SetLocalPlayerAsInitialised");
}
