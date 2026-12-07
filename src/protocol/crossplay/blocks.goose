// Cross-edition block updates, relit chunks, crack animations, furnace states, and falling blocks.
namespace crossplay;

import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.blockconv;
import gameplay.blocks;
import gameplay.container;
import entity.falling;
import entity.player;
import world.world;

// Bedrock falling blocks use center_y = feet_y + 0.49 on both AddActor and MoveActorDelta.
const BEDROCK_FALLING_Y_OFFSET: f64 = 0.49;
const FALLING_EID_MAX:          i64 = 2147483647;
const CRACK_STAGE_CLEAR:        u8  = 10;
const BEDROCK_CRACK_STAGE_STEP: i32 = 6553;
const FURNACE_STATE_SPAN:       u16 = 7;
const SMOKER_LIT:               u16 = 24111; // facing=north, lit=true (24111..24118: N/S/W/E x lit=true/false)
const BLAST_FURNACE_LIT:        u16 = 24119; // facing=north, lit=true (24119..24126: N/S/W/E x lit=true/false)

// Reusable non-aliasing scratch buffers for zero-allocation block & falling-block wire sync.
var g_blk_update_jpkt:    u8[>..]                = [];
var g_blk_update_bpkt:    u8[>..]                = [];
var g_blk_update_l1_bpkt: u8[>..]                = [];
var g_blk_relit:          world::DirtyChunk[>..] = [];
var g_blk_crack_jpkt:     u8[>..]                = [];
var g_blk_crack_bpkt:     u8[>..]                = [];
var g_blk_new_fall_jwire: u8[>..]                = [];
var g_blk_new_fall_bpkt:  u8[>..]                = [];
var g_blk_fall_jwire:     u8[>..]                = [];
var g_blk_fall_bpkt:      u8[>..]                = [];

fn broadcast_block_change(
    jsrv:            java_proto::Server&,
    bsrv:            bedrock_proto::Server&,
    x:               i32,
    y:               i32,
    z:               i32,
    canonical_state: u16,
) {
    java_proto::broadcast_block_update(jsrv, x, y, z, canonical_state);
    g_blk_update_bpkt.clear();
    bedrock_packets::encode_update_block(g_blk_update_bpkt, x, y, z, canonical_state);
    bedrock_proto::broadcast_game_packet(bsrv, g_blk_update_bpkt);
    g_blk_update_l1_bpkt.clear();
    bedrock_packets::encode_update_block_layer1(g_blk_update_l1_bpkt, x, y, z, canonical_state);
    bedrock_proto::broadcast_game_packet(bsrv, g_blk_update_l1_bpkt);
}

fn xpbl_send_bedrock_block_dim(
    bsrv:            bedrock_proto::Server&,
    dim:             i32,
    x:               i32,
    y:               i32,
    z:               i32,
    canonical_state: u16,
) {
    if bsrv.peers.len == 0 { return; }
    g_blk_update_bpkt.clear();
    bedrock_packets::encode_update_block(g_blk_update_bpkt, x, y, z, canonical_state);
    bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_blk_update_bpkt);
    g_blk_update_l1_bpkt.clear();
    bedrock_packets::encode_update_block_layer1(g_blk_update_l1_bpkt, x, y, z, canonical_state);
    bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_blk_update_l1_bpkt);
}

fn broadcast_block_change_dim(
    jsrv:            java_proto::Server&,
    bsrv:            bedrock_proto::Server&,
    pmgr:            player::Manager&,
    dim:             i32,
    x:               i32,
    y:               i32,
    z:               i32,
    canonical_state: u16,
) {
    if jsrv.conns.len > 0 {
        g_blk_update_jpkt.clear();
        java_packets::encode_block_update(g_blk_update_jpkt, x, y, z, canonical_state);
        java_proto::broadcast_play_dim(jsrv, pmgr, dim, g_blk_update_jpkt);
    }
    xpbl_send_bedrock_block_dim(bsrv, dim, x, y, z, canonical_state);
}

// Drain relit chunks from Starlight 3x3 lighting and push refreshed chunks to Java clients
// (bounded to 2 chunks/tick so cascading fluid/explosion relights never stall 20 Hz MSPT).
fn sync_relit_chunks(jsrv: java_proto::Server&, w: world::World&) -> i32 {
    g_blk_relit.clear();
    world::drain_relit_chunks_budgeted(w, g_blk_relit, 2);
    for dc in g_blk_relit {
        java_proto::broadcast_chunk_update_dim(jsrv, w, dc.dim, dc.cx, dc.cz);
    }
    return g_blk_relit.len as i32;
}

// Dimension-filtered sibling of `sync_relit_chunks`: drains relit chunks from Starlight
// 3x3 lighting (bounded to 2 chunks/tick) and only pushes refreshed chunks to Java Play
// viewers currently in each chunk's dimension (`dc.dim`).
fn sync_relit_chunks_dim(jsrv: java_proto::Server&, pmgr: player::Manager&, w: world::World&) -> i32 {
    g_blk_relit.clear();
    world::drain_relit_chunks_budgeted(w, g_blk_relit, 2);
    for dc in g_blk_relit {
        java_proto::broadcast_chunk_update_for_dim(jsrv, pmgr, w, dc.dim, dc.cx, dc.cz);
    }
    return g_blk_relit.len as i32;
}

// Safe i64 -> positive i32 mapping for Java falling-block entity IDs (preserves 1..i32::MAX verbatim).
fn falling_java_eid(id: i64) -> i32 {
    if id > 0 && id <= FALLING_EID_MAX {
        return id as i32;
    }
    var wrapped = id % FALLING_EID_MAX;
    if wrapped < 0 { wrapped += FALLING_EID_MAX; }
    if wrapped == 0 { return 1; }
    return wrapped as i32;
}

fn encode_block_crack_packets(
    breaker_id: i32,
    x:          i32,
    y:          i32,
    z:          i32,
    stage:      u8,
) {
    g_blk_crack_jpkt.clear();
    java_packets::encode_block_destruction(g_blk_crack_jpkt, breaker_id, x, y, z, stage);

    g_blk_crack_bpkt.clear();
    let ev_id: i32 = if stage >= CRACK_STAGE_CLEAR {
        bedrock_packets::LEVEL_EVENT_STOP_CRACK
    } else if stage == 0 {
        bedrock_packets::LEVEL_EVENT_START_CRACK
    } else {
        bedrock_packets::LEVEL_EVENT_UPDATE_CRACK
    };
    let data: i32 = if stage >= CRACK_STAGE_CLEAR { 0 } else { (stage as i32 + 1) * BEDROCK_CRACK_STAGE_STEP };
    bedrock_packets::encode_level_event(g_blk_crack_bpkt, ev_id, x, y, z, data);
}

fn broadcast_block_crack(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    breaker_id: i32,
    x:          i32,
    y:          i32,
    z:          i32,
    stage:      u8,
) {
    encode_block_crack_packets(breaker_id, x, y, z, stage);
    java_proto::broadcast_play(jsrv, g_blk_crack_jpkt);
    bedrock_proto::broadcast_game_packet(bsrv, g_blk_crack_bpkt);
}

fn broadcast_block_crack_dim(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    pmgr:       player::Manager&,
    dim:        i32,
    breaker_id: i32,
    x:          i32,
    y:          i32,
    z:          i32,
    stage:      u8,
) {
    encode_block_crack_packets(breaker_id, x, y, z, stage);
    java_proto::broadcast_play_dim(jsrv, pmgr, dim, g_blk_crack_jpkt);
    bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_blk_crack_bpkt);
}

// Broadcast newly spawned FallingBlock entities (sand, gravel, concrete powder, anvil)
// right after their source block becomes AIR and before their first physics tick
// (dimension-filtered on both Java and Bedrock; flushes Java wire on dim transitions).
fn sync_new_falling_blocks_dim(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    pmgr:   player::Manager&,
    fstore: falling::Store&,
) {
    g_blk_new_fall_jwire.clear();
    var cur_dim: i32 = 0;
    for &fb in fstore.blocks {
        if !fb.alive || fb.spawned_net { continue; }
        if g_blk_new_fall_jwire.len > 0 && fb.dim != cur_dim {
            java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_blk_new_fall_jwire);
            g_blk_new_fall_jwire.clear();
        }
        cur_dim = fb.dim;
        let jstate = blockconv::canonical_to_java(fb.block_state);
        java_packets::encode_spawn_falling_block(g_blk_new_fall_jwire, falling_java_eid(fb.id), fb.x, fb.y, fb.z, jstate);
        g_blk_new_fall_bpkt.clear();
        bedrock_packets::encode_add_actor_falling_block(
            g_blk_new_fall_bpkt,
            fb.id,
            fb.block_state,
            fb.x as f32,
            (fb.y + BEDROCK_FALLING_Y_OFFSET) as f32,
            fb.z as f32,
        );
        bedrock_proto::broadcast_game_packet_dim(bsrv, fb.dim, g_blk_new_fall_bpkt);
        fb.spawned_net = true;
    }
    if g_blk_new_fall_jwire.len > 0 {
        java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_blk_new_fall_jwire);
    }
}

// Legacy 3-argument wrapper retained for existing callers/tests without player::Manager.
fn sync_new_falling_blocks(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    fstore: falling::Store&,
) {
    g_blk_new_fall_jwire.clear();
    for &fb in fstore.blocks {
        if !fb.alive || fb.spawned_net { continue; }
        let jstate = blockconv::canonical_to_java(fb.block_state);
        java_packets::encode_spawn_falling_block(g_blk_new_fall_jwire, falling_java_eid(fb.id), fb.x, fb.y, fb.z, jstate);
        g_blk_new_fall_bpkt.clear();
        bedrock_packets::encode_add_actor_falling_block(
            g_blk_new_fall_bpkt,
            fb.id,
            fb.block_state,
            fb.x as f32,
            (fb.y + BEDROCK_FALLING_Y_OFFSET) as f32,
            fb.z as f32,
        );
        bedrock_proto::broadcast_game_packet_dim(bsrv, fb.dim, g_blk_new_fall_bpkt);
        fb.spawned_net = true;
    }
    if g_blk_new_fall_jwire.len > 0 {
        java_proto::broadcast_play(jsrv, g_blk_new_fall_jwire);
    }
}

// Synchronize active FallingBlock 20Hz motion (Bedrock MoveActorDelta ticks=1) and removal
// after landing/breaking (Java simulates falling-block gravity locally from SpawnEntity;
// dimension-filtered on both editions, flushing Java wire on dim transitions).
fn sync_falling_blocks_dim(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    pmgr:   player::Manager&,
    fstore: falling::Store&,
) {
    g_blk_fall_jwire.clear();
    var cur_dim: i32 = 0;
    for &fb in fstore.blocks {
        if fb.alive {
            if !fb.spawned_net {
                if g_blk_fall_jwire.len > 0 && fb.dim != cur_dim {
                    java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_blk_fall_jwire);
                    g_blk_fall_jwire.clear();
                }
                cur_dim = fb.dim;
                let jstate = blockconv::canonical_to_java(fb.block_state);
                java_packets::encode_spawn_falling_block(g_blk_fall_jwire, falling_java_eid(fb.id), fb.x, fb.y, fb.z, jstate);
                g_blk_fall_bpkt.clear();
                bedrock_packets::encode_add_actor_falling_block(
                    g_blk_fall_bpkt,
                    fb.id,
                    fb.block_state,
                    fb.x as f32,
                    (fb.y + BEDROCK_FALLING_Y_OFFSET) as f32,
                    fb.z as f32,
                );
                bedrock_proto::broadcast_game_packet_dim(bsrv, fb.dim, g_blk_fall_bpkt);
                fb.spawned_net = true;
            } else {
                g_blk_fall_bpkt.clear();
                bedrock_packets::encode_move_actor_delta_pos(
                    g_blk_fall_bpkt,
                    fb.id as! u64,
                    fb.x as f32,
                    (fb.y + BEDROCK_FALLING_Y_OFFSET) as f32,
                    fb.z as f32,
                    false,
                    false,
                    1,
                );
                bedrock_proto::broadcast_game_packet_dim(bsrv, fb.dim, g_blk_fall_bpkt);
            }
        } else if fb.spawned_net && !fb.despawn_notified {
            if g_blk_fall_jwire.len > 0 && fb.dim != cur_dim {
                java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_blk_fall_jwire);
                g_blk_fall_jwire.clear();
            }
            cur_dim = fb.dim;
            java_packets::encode_remove_entity(g_blk_fall_jwire, falling_java_eid(fb.id));
            g_blk_fall_bpkt.clear();
            bedrock_packets::encode_remove_actor(g_blk_fall_bpkt, fb.id);
            bedrock_proto::broadcast_game_packet_dim(bsrv, fb.dim, g_blk_fall_bpkt);
            fb.despawn_notified = true;
        }
    }
    if g_blk_fall_jwire.len > 0 {
        java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_blk_fall_jwire);
    }
}

// Legacy 3-argument wrapper retained for existing callers/tests without player::Manager.
fn sync_falling_blocks(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    fstore: falling::Store&,
) {
    g_blk_fall_jwire.clear();
    for &fb in fstore.blocks {
        if fb.alive {
            if !fb.spawned_net {
                let jstate = blockconv::canonical_to_java(fb.block_state);
                java_packets::encode_spawn_falling_block(g_blk_fall_jwire, falling_java_eid(fb.id), fb.x, fb.y, fb.z, jstate);
                g_blk_fall_bpkt.clear();
                bedrock_packets::encode_add_actor_falling_block(
                    g_blk_fall_bpkt,
                    fb.id,
                    fb.block_state,
                    fb.x as f32,
                    (fb.y + BEDROCK_FALLING_Y_OFFSET) as f32,
                    fb.z as f32,
                );
                bedrock_proto::broadcast_game_packet_dim(bsrv, fb.dim, g_blk_fall_bpkt);
                fb.spawned_net = true;
            } else {
                g_blk_fall_bpkt.clear();
                bedrock_packets::encode_move_actor_delta_pos(
                    g_blk_fall_bpkt,
                    fb.id as! u64,
                    fb.x as f32,
                    (fb.y + BEDROCK_FALLING_Y_OFFSET) as f32,
                    fb.z as f32,
                    false,
                    false,
                    1,
                );
                bedrock_proto::broadcast_game_packet_dim(bsrv, fb.dim, g_blk_fall_bpkt);
            }
        } else if fb.spawned_net && !fb.despawn_notified {
            java_packets::encode_remove_entity(g_blk_fall_jwire, falling_java_eid(fb.id));
            g_blk_fall_bpkt.clear();
            bedrock_packets::encode_remove_actor(g_blk_fall_bpkt, fb.id);
            bedrock_proto::broadcast_game_packet_dim(bsrv, fb.dim, g_blk_fall_bpkt);
            fb.despawn_notified = true;
        }
    }
    if g_blk_fall_jwire.len > 0 {
        java_proto::broadcast_play(jsrv, g_blk_fall_jwire);
    }
}

fn furnace_lit_base(cur: u16) -> u16 {
    let furn_lit_base = blocks::FURNACE_LIT;
    if cur >= furn_lit_base && cur <= furn_lit_base + FURNACE_STATE_SPAN {
        return furn_lit_base;
    }
    if cur >= BLAST_FURNACE_LIT && cur <= BLAST_FURNACE_LIT + FURNACE_STATE_SPAN {
        return BLAST_FURNACE_LIT;
    }
    if cur >= SMOKER_LIT && cur <= SMOKER_LIT + FURNACE_STATE_SPAN {
        return SMOKER_LIT;
    }
    return 0;
}

fn furnace_next_visual_state(burn_ticks: i32, cur: u16) -> u16, bool {
    let lit_base = furnace_lit_base(cur);
    if lit_base == 0 { return 0, false; }
    let is_unlit = ((cur - lit_base) & 1) == 1;
    if burn_ticks > 0 && is_unlit {
        return cur - 1, true;
    }
    if burn_ticks <= 0 && !is_unlit {
        return cur + 1, true;
    }
    return 0, false;
}

// Keep Furnace, Blast Furnace, and Smoker lit/unlit visual block states synchronized across
// both Java and Bedrock editions (dimension-filtered on both) while preserving horizontal
// facing (N/S/W/E x lit=true/false: furnace 6883..6890, smoker 24111..24118,
// blast_furnace 24119..24126).
fn sync_furnace_block_states_dim(
    containers: container::Store&,
    w:          world::World&,
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    pmgr:       player::Manager&,
) -> i32 {
    var transitions: i32 = 0;
    for f in containers.furnaces {
        if !f.active { continue; }
        let cur = world::get_block_dim(w, f.dim, f.x, f.y, f.z);
        let next_state, changed = furnace_next_visual_state(f.burn_ticks, cur);
        if !changed { continue; }
        world::set_block_dim(w, f.dim, f.x, f.y, f.z, next_state);
        broadcast_block_change_dim(jsrv, bsrv, pmgr, f.dim, f.x, f.y, f.z, next_state);
        transitions++;
    }
    return transitions;
}

// Legacy 4-argument wrapper retained for existing callers/tests without player::Manager.
fn sync_furnace_block_states(
    containers: container::Store&,
    w:          world::World&,
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
) -> i32 {
    var transitions: i32 = 0;
    for f in containers.furnaces {
        if !f.active { continue; }
        let cur = world::get_block_dim(w, f.dim, f.x, f.y, f.z);
        let next_state, changed = furnace_next_visual_state(f.burn_ticks, cur);
        if !changed { continue; }
        world::set_block_dim(w, f.dim, f.x, f.y, f.z, next_state);
        if jsrv.conns.len > 0 {
            g_blk_update_jpkt.clear();
            java_packets::encode_block_update(g_blk_update_jpkt, f.x, f.y, f.z, next_state);
            java_proto::broadcast_play(jsrv, g_blk_update_jpkt);
        }
        xpbl_send_bedrock_block_dim(bsrv, f.dim, f.x, f.y, f.z, next_state);
        transitions++;
    }
    return transitions;
}
