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
import world.world;

// Bedrock falling blocks use center_y = feet_y + 0.49 on both AddActor and MoveActorDelta.
const BEDROCK_FALLING_Y_OFFSET: f64 = 0.49;
const CRACK_STAGE_CLEAR:        u8  = 10;
const BEDROCK_CRACK_STAGE_STEP: i32 = 6553;
const FURNACE_STATE_SPAN:       u16 = 7;

fn broadcast_block_change(
    jsrv:            java_proto::Server&,
    bsrv:            bedrock_proto::Server&,
    x:               i32,
    y:               i32,
    z:               i32,
    canonical_state: u16,
) {
    java_proto::broadcast_block_update(jsrv, x, y, z, canonical_state);
    var bpkt: u8[>..] = [];
    bedrock_packets::encode_update_block(bpkt, x, y, z, canonical_state);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

// Drain relit chunks from Starlight 3x3 lighting and push refreshed chunks to Java clients
// (bounded to 2 chunks/tick so cascading fluid/explosion relights never stall 20 Hz MSPT).
fn sync_relit_chunks(jsrv: java_proto::Server&, w: world::World&) -> i32 {
    var relit: world::DirtyChunk[>..] = [];
    world::drain_relit_chunks_budgeted(w, relit, 2);
    for dc in relit {
        java_proto::broadcast_chunk_update(jsrv, w, dc.cx, dc.cz);
    }
    return relit.len as i32;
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
    var jpkt: u8[>..] = [];
    java_packets::encode_block_destruction(jpkt, breaker_id, x, y, z, stage);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    let ev_id: i32 = if stage >= CRACK_STAGE_CLEAR {
        bedrock_packets::LEVEL_EVENT_STOP_CRACK
    } else {
        bedrock_packets::LEVEL_EVENT_START_CRACK
    };
    let data: i32 = if stage >= CRACK_STAGE_CLEAR { 0 } else { (stage as i32 + 1) * BEDROCK_CRACK_STAGE_STEP };
    bedrock_packets::encode_level_event(bpkt, ev_id, x, y, z, data);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

// Broadcast newly spawned FallingBlock entities (sand, gravel, concrete powder, anvil)
// right after their source block becomes AIR and before their first physics tick.
fn sync_new_falling_blocks(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    fstore: falling::Store&,
) {
    var jwire: u8[>..] = [];
    for &fb in fstore.blocks {
        if !fb.alive || fb.spawned_net { continue; }
        let jstate = blockconv::canonical_to_java(fb.block_state);
        java_packets::encode_spawn_falling_block(jwire, fb.id as i32, fb.x, fb.y, fb.z, jstate);
        var bpkt: u8[>..] = [];
        bedrock_packets::encode_add_actor_falling_block(
            bpkt,
            fb.id,
            fb.block_state,
            fb.x as f32,
            (fb.y + BEDROCK_FALLING_Y_OFFSET) as f32,
            fb.z as f32,
        );
        bedrock_proto::broadcast_game_packet(bsrv, bpkt);
        fb.spawned_net = true;
    }
    if jwire.len > 0 {
        java_proto::broadcast_play(jsrv, jwire);
    }
}

// Synchronize active FallingBlock 20Hz motion (Bedrock MoveActorDelta ticks=1) and removal
// after landing/breaking (Java simulates falling-block gravity locally from SpawnEntity).
fn sync_falling_blocks(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    fstore: falling::Store&,
) {
    var jwire: u8[>..] = [];
    for &fb in fstore.blocks {
        if fb.alive {
            if !fb.spawned_net {
                let jstate = blockconv::canonical_to_java(fb.block_state);
                java_packets::encode_spawn_falling_block(jwire, fb.id as i32, fb.x, fb.y, fb.z, jstate);
                var bpkt: u8[>..] = [];
                bedrock_packets::encode_add_actor_falling_block(
                    bpkt,
                    fb.id,
                    fb.block_state,
                    fb.x as f32,
                    (fb.y + BEDROCK_FALLING_Y_OFFSET) as f32,
                    fb.z as f32,
                );
                bedrock_proto::broadcast_game_packet(bsrv, bpkt);
                fb.spawned_net = true;
            } else {
                var bmv: u8[>..] = [];
                bedrock_packets::encode_move_actor_delta_pos(
                    bmv,
                    fb.id as! u64,
                    fb.x as f32,
                    (fb.y + BEDROCK_FALLING_Y_OFFSET) as f32,
                    fb.z as f32,
                    false,
                    false,
                    1,
                );
                bedrock_proto::broadcast_game_packet(bsrv, bmv);
            }
        } else if fb.spawned_net && !fb.despawn_notified {
            java_packets::encode_remove_entity(jwire, fb.id as i32);
            var brem: u8[>..] = [];
            bedrock_packets::encode_remove_actor(brem, fb.id);
            bedrock_proto::broadcast_game_packet(bsrv, brem);
            fb.despawn_notified = true;
        }
    }
    if jwire.len > 0 {
        java_proto::broadcast_play(jsrv, jwire);
    }
}

// Keep Furnace lit/unlit visual block states synchronized across both Java and Bedrock editions
// while preserving horizontal facing (Java furnace states 6883..6890: N/S/W/E x lit=true/false).
fn sync_furnace_block_states(
    containers: container::Store&,
    w:          world::World&,
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
) -> i32 {
    var transitions: i32 = 0;
    let furn_lit_base = blocks::FURNACE_LIT;
    let furn_max = furn_lit_base + FURNACE_STATE_SPAN;
    for f in containers.furnaces {
        if !f.active { continue; }
        let cur = world::get_block(w, f.x, f.y, f.z);
        if cur < furn_lit_base || cur > furn_max { continue; }
        let is_unlit = ((cur - furn_lit_base) & 1) == 1;
        if f.burn_ticks > 0 && is_unlit {
            let next_lit = cur - 1;
            world::set_block(w, f.x, f.y, f.z, next_lit);
            broadcast_block_change(jsrv, bsrv, f.x, f.y, f.z, next_lit);
            transitions++;
        } else if f.burn_ticks == 0 && !is_unlit {
            let next_unlit = cur + 1;
            world::set_block(w, f.x, f.y, f.z, next_unlit);
            broadcast_block_change(jsrv, bsrv, f.x, f.y, f.z, next_unlit);
            transitions++;
        }
    }
    return transitions;
}
