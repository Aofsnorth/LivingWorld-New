// Bedrock Edition Protocol 2225 chunk streaming, player/world sync, and redstone/block relay.
namespace bedrock_proto;

import std;
import os;
import core.config;
import gameplay.blocks;
import gameplay.item;
import gameplay.container;
import gameplay.anticheat;
import world.world;
import world.redstone;
import entity.player;
import entity.boat;
import entity.vehicle.minecart;
import entity.combat_sim;
import plugin.plugin;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.nethernet;
import protocol.bedrock.chunk_queue;

const BEDROCK_CHUNK_PUMP_BUDGET_NS:       i64 = 8000000;  // 8ms max per batch so 20 Hz tick never starves
const BEDROCK_MAX_NEW_CHUNKS_PER_BATCH:   i32 = 2;        // cap brand-new terrain chunk generations per tick batch
const BEDROCK_PUMP_MIN_INTERVAL_NS:       i64 = 40000000; // 40ms cooldown (~1 pump per 50ms 20 Hz tick across 2ms poll slices)
const BEDROCK_TX_COALESCE_MAX_BYTES:      i64 = 16384;    // 16 KiB uncompressed cap per coalesced 0xFE batch
const BEDROCK_TX_COALESCE_MAX_PKTS:       i32 = 16;       // max sub-packets coalesced per flush
const BEDROCK_ASYNC_DRAIN_MAX_PER_PUMP:   i32 = 4;        // max completed async chunks installed per Bedrock pump
const BEDROCK_ASYNC_DRAIN_BUDGET_NS:      i64 = 2000000;  // 2ms cap for draining completed async chunks in pump
const BEDROCK_ASYNC_PREFETCH_LOOKAHEAD:   i64 = 32;       // queued entries scanned ahead for async SteelMC prefetch
const BEDROCK_ASYNC_PREFETCH_MAX_ENQUEUE: i32 = 16;       // max new async chunk requests submitted per pump
const BEDROCK_ASYNC_MAX_DEFER_SCAN:       i32 = 32;       // max deferred unloaded entries scanned per pump
const BEDROCK_ASYNC_ENQUEUE_OK:           u8  = 1;        // matches terrain::ASYNC_ENQUEUE_OK
const BEDROCK_ASYNC_ENQUEUE_FULL:         u8  = 3;        // matches terrain::ASYNC_ENQUEUE_FULL

// Bedrock container window IDs used across session, inventory, block interaction, and combat handlers.
const WINDOW_ID_INVENTORY:   u8 = 0;
const WINDOW_ID_CHEST:       u8 = 1;
const WINDOW_ID_FURNACE:     u8 = 2;
const WINDOW_ID_CRAFTING:    u8 = 3;
const WINDOW_ID_WORKSTATION: u8 = 4;
const WINDOW_ID_OFFHAND:     u8 = 119;
const WINDOW_ID_ARMOR:       u8 = 120;
const WINDOW_ID_UI:          u8 = 124;

// Bedrock container types for ContainerOpen (0x2E).
const CONTAINER_TYPE_CHEST:         u8 = 0;
const CONTAINER_TYPE_WORKBENCH:     u8 = 1;
const CONTAINER_TYPE_FURNACE:       u8 = 2;
const CONTAINER_TYPE_ENCHANTMENT:   u8 = 3;
const CONTAINER_TYPE_BLAST_FURNACE: u8 = 27;
const CONTAINER_TYPE_SMOKER:        u8 = 28;
const CONTAINER_TYPE_INVENTORY:     u8 = 0xFF;

// MobEffect operation constants.
const MOB_EFFECT_OP_REMOVE: u8 = 3;

var g_sess_lc:            u8[>..]                     = [];
var g_sess_pkt:           u8[>..]                     = [];
var g_sess_batch_framed:  u8[>..]                     = [];
var g_sess_batch_tmp:     u8[>..]                     = [];
var g_sess_batch_wire:    u8[>..]                     = [];
var g_sess_batch_pkts:    i32                         = 0;
var g_sess_batch_has_dim: bool                        = false;
var g_sess_batch_dim:     i32                         = 0;
var g_bed_rs_changed:     redstone::ChangedBlock[>..] = [];
var g_bed_rs_tnt:         redstone::ChangedBlock[>..] = [];

// Per-peer last chunk pump timestamp, entity ID & chunk center to coalesce 2ms poll pumps and detect peer movement (0 allocs).
var g_sess_last_pump_ns:  i64[32] = [0; 32];
var g_sess_last_pump_eid: i32[32] = [0; 32];
var g_sess_last_cx:       i32[32] = [0; 32];
var g_sess_last_cz:       i32[32] = [0; 32];

// Per-peer open-container dimension side-table (0 allocs; mirrors JavaConn.open_dim without altering BedrockPeer).
var g_sess_open_dim:     i32[32]  = [0; 32];
var g_sess_open_dim_set: bool[32] = [false; 32];
var g_sess_open_eid:     i32[32]  = [0; 32];
var g_sess_open_wid:     u8[32]   = [0; 32];
var g_sess_open_bx:      i32[32]  = [0; 32];
var g_sess_open_by:      i32[32]  = [0; 32];
var g_sess_open_bz:      i32[32]  = [0; 32];

// Deterministic TX & poll-coalescing telemetry counters (0 allocs).
var g_sess_stat_tx_flushes:        u64 = 0;
var g_sess_stat_tx_pkts_in:        u64 = 0;
var g_sess_stat_tx_pkts_coalesced: u64 = 0;
var g_sess_stat_tx_bytes_raw:      u64 = 0;
var g_sess_stat_tx_bytes_wire:     u64 = 0;
var g_sess_stat_pump_calls:        u64 = 0;
var g_sess_stat_pump_coalesced:    u64 = 0;
var g_sess_stat_async_prefetched:  u64 = 0;
var g_sess_stat_async_drained:     u64 = 0;
var g_sess_stat_async_deferred:    u64 = 0;
var g_sess_stat_async_pruned:      u64 = 0;

fn reset_session_tx_state() {
    g_sess_batch_framed.clear();
    g_sess_batch_tmp.clear();
    g_sess_batch_wire.clear();
    g_sess_batch_pkts = 0;
    g_sess_batch_has_dim = false;
    g_sess_batch_dim = 0;
    for i in 32 {
        g_sess_last_pump_ns[i] = 0;
        g_sess_last_pump_eid[i] = 0;
        g_sess_last_cx[i] = 0;
        g_sess_last_cz[i] = 0;
        g_sess_open_dim[i] = 0;
        g_sess_open_dim_set[i] = false;
        g_sess_open_eid[i] = 0;
        g_sess_open_wid[i] = 0;
        g_sess_open_bx[i] = 0;
        g_sess_open_by[i] = 0;
        g_sess_open_bz[i] = 0;
    }
    g_sess_stat_tx_flushes = 0;
    g_sess_stat_tx_pkts_in = 0;
    g_sess_stat_tx_pkts_coalesced = 0;
    g_sess_stat_tx_bytes_raw = 0;
    g_sess_stat_tx_bytes_wire = 0;
    g_sess_stat_pump_calls = 0;
    g_sess_stat_pump_coalesced = 0;
    g_sess_stat_async_prefetched = 0;
    g_sess_stat_async_drained = 0;
    g_sess_stat_async_deferred = 0;
    g_sess_stat_async_pruned = 0;
}

fn sess_batch_begin() {
    g_sess_batch_framed.clear();
    g_sess_batch_pkts = 0;
    g_sess_batch_has_dim = false;
    g_sess_batch_dim = 0;
}

fn sess_batch_flush_peer(s: Server&, peer_idx: i64) {
    if g_sess_batch_framed.len == 0 {
        g_sess_batch_pkts = 0;
        g_sess_batch_has_dim = false;
        g_sess_batch_dim = 0;
        return;
    }
    g_sess_batch_wire.clear();
    bedrock_packets::wrap_game_batch_framed(g_sess_batch_wire, g_sess_batch_framed);
    g_sess_stat_tx_flushes++;
    if g_sess_batch_pkts > 1 {
        g_sess_stat_tx_pkts_coalesced += (g_sess_batch_pkts - 1) as! u64;
    }
    g_sess_stat_tx_bytes_wire += g_sess_batch_wire.len as! u64;
    send_reliable(s, peer_idx, g_sess_batch_wire);
    g_sess_batch_framed.clear();
    g_sess_batch_pkts = 0;
    g_sess_batch_has_dim = false;
    g_sess_batch_dim = 0;
}

fn sess_batch_flush_broadcast(s: Server&) {
    if g_sess_batch_framed.len == 0 {
        g_sess_batch_pkts = 0;
        g_sess_batch_has_dim = false;
        g_sess_batch_dim = 0;
        return;
    }
    g_sess_batch_wire.clear();
    bedrock_packets::wrap_game_batch_framed(g_sess_batch_wire, g_sess_batch_framed);
    g_sess_stat_tx_flushes++;
    if g_sess_batch_pkts > 1 {
        g_sess_stat_tx_pkts_coalesced += (g_sess_batch_pkts - 1) as! u64;
    }
    g_sess_stat_tx_bytes_wire += g_sess_batch_wire.len as! u64;
    if g_sess_batch_has_dim {
        broadcast_game_packet_dim(s, g_sess_batch_dim, g_sess_batch_wire);
    } else {
        broadcast_game_packet(s, g_sess_batch_wire);
    }
    g_sess_batch_framed.clear();
    g_sess_batch_pkts = 0;
    g_sess_batch_has_dim = false;
    g_sess_batch_dim = 0;
}

fn sess_batch_flush_broadcast_dim(s: Server&, dim: i32) {
    if g_sess_batch_framed.len == 0 {
        g_sess_batch_pkts = 0;
        g_sess_batch_has_dim = false;
        g_sess_batch_dim = 0;
        return;
    }
    var target_dim = dim;
    if g_sess_batch_has_dim {
        target_dim = g_sess_batch_dim;
    }
    g_sess_batch_wire.clear();
    bedrock_packets::wrap_game_batch_framed(g_sess_batch_wire, g_sess_batch_framed);
    g_sess_stat_tx_flushes++;
    if g_sess_batch_pkts > 1 {
        g_sess_stat_tx_pkts_coalesced += (g_sess_batch_pkts - 1) as! u64;
    }
    g_sess_stat_tx_bytes_wire += g_sess_batch_wire.len as! u64;
    broadcast_game_packet_dim(s, target_dim, g_sess_batch_wire);
    g_sess_batch_framed.clear();
    g_sess_batch_pkts = 0;
    g_sess_batch_has_dim = false;
    g_sess_batch_dim = 0;
}

// Push pre-framed raw Bedrock sub-packet bytes ([VarInt len][VarInt id][body]) directly into the coalesced
// batch buffer without wrap_game_batch / decompress_game_batch double-compression (VP-PF05, 0 allocs).
fn sess_batch_push_raw_peer(s: Server&, peer_idx: i64, framed_subpkt: const u8[:]) {
    if framed_subpkt.len == 0 { return; }
    g_sess_stat_tx_pkts_in++;
    g_sess_stat_tx_bytes_raw += framed_subpkt.len as! u64;
    if g_sess_batch_pkts > 0 && (g_sess_batch_pkts >= BEDROCK_TX_COALESCE_MAX_PKTS || g_sess_batch_framed.len + framed_subpkt.len > BEDROCK_TX_COALESCE_MAX_BYTES) {
        sess_batch_flush_peer(s, peer_idx);
    }
    g_sess_batch_framed.append(framed_subpkt);
    g_sess_batch_pkts++;
}

fn sess_batch_push_raw_broadcast(s: Server&, framed_subpkt: const u8[:]) {
    if framed_subpkt.len == 0 { return; }
    g_sess_stat_tx_pkts_in++;
    g_sess_stat_tx_bytes_raw += framed_subpkt.len as! u64;
    if g_sess_batch_pkts > 0 && g_sess_batch_has_dim {
        sess_batch_flush_broadcast_dim(s, g_sess_batch_dim);
    }
    if g_sess_batch_pkts > 0 && (g_sess_batch_pkts >= BEDROCK_TX_COALESCE_MAX_PKTS || g_sess_batch_framed.len + framed_subpkt.len > BEDROCK_TX_COALESCE_MAX_BYTES) {
        sess_batch_flush_broadcast(s);
    }
    g_sess_batch_framed.append(framed_subpkt);
    g_sess_batch_pkts++;
}

fn sess_batch_push_raw_broadcast_dim(s: Server&, dim: i32, framed_subpkt: const u8[:]) {
    if framed_subpkt.len == 0 { return; }
    g_sess_stat_tx_pkts_in++;
    g_sess_stat_tx_bytes_raw += framed_subpkt.len as! u64;
    if g_sess_batch_pkts > 0 {
        if !g_sess_batch_has_dim {
            sess_batch_flush_broadcast(s);
        } else if g_sess_batch_dim != dim {
            sess_batch_flush_broadcast_dim(s, g_sess_batch_dim);
        }
    }
    if g_sess_batch_pkts > 0 && (g_sess_batch_pkts >= BEDROCK_TX_COALESCE_MAX_PKTS || g_sess_batch_framed.len + framed_subpkt.len > BEDROCK_TX_COALESCE_MAX_BYTES) {
        sess_batch_flush_broadcast_dim(s, dim);
    }
    g_sess_batch_framed.append(framed_subpkt);
    g_sess_batch_has_dim = true;
    g_sess_batch_dim = dim;
    g_sess_batch_pkts++;
}

// Extract inner framed Bedrock packet bytes from a post-NetworkSettings 0xFE batch into `g_sess_batch_framed`,
// flushing first whenever the coalesced batch cap would be exceeded (0 allocs; exact packet order preserved).
fn sess_batch_push_peer(s: Server&, peer_idx: i64, wrapped_pkt: const u8[:]) {
    if wrapped_pkt.len == 0 { return; }
    g_sess_stat_tx_pkts_in++;
    g_sess_stat_tx_bytes_raw += wrapped_pkt.len as! u64;
    if wrapped_pkt.len >= 2 && wrapped_pkt[0] == bedrock_packets::RAK_GAME_BATCH && wrapped_pkt[1] == 0xFF {
        let inner = wrapped_pkt[2..];
        if inner.len == 0 { return; }
        if g_sess_batch_pkts > 0 && (g_sess_batch_pkts >= BEDROCK_TX_COALESCE_MAX_PKTS || g_sess_batch_framed.len + inner.len > BEDROCK_TX_COALESCE_MAX_BYTES) {
            sess_batch_flush_peer(s, peer_idx);
        }
        g_sess_batch_framed.append(inner);
        g_sess_batch_pkts++;
        return;
    }
    if wrapped_pkt.len >= 2 && wrapped_pkt[0] == bedrock_packets::RAK_GAME_BATCH {
        // Already-compressed packet that alone meets or exceeds the coalesce cap: passthrough without decompress+recompress.
        if wrapped_pkt[1] == 0x00 && wrapped_pkt.len >= BEDROCK_TX_COALESCE_MAX_BYTES {
            sess_batch_flush_peer(s, peer_idx);
            g_sess_batch_wire.clear();
            g_sess_batch_wire.append(wrapped_pkt);
            g_sess_stat_tx_flushes++;
            g_sess_stat_tx_bytes_wire += wrapped_pkt.len as! u64;
            send_reliable(s, peer_idx, g_sess_batch_wire);
            return;
        }
        g_sess_batch_tmp.clear();
        if bedrock_packets::decompress_game_batch(wrapped_pkt, g_sess_batch_tmp) && g_sess_batch_tmp.len > 0 {
            if g_sess_batch_pkts > 0 && (g_sess_batch_pkts >= BEDROCK_TX_COALESCE_MAX_PKTS || g_sess_batch_framed.len + g_sess_batch_tmp.len > BEDROCK_TX_COALESCE_MAX_BYTES) {
                sess_batch_flush_peer(s, peer_idx);
            }
            g_sess_batch_framed.append(g_sess_batch_tmp);
            g_sess_batch_pkts++;
            return;
        }
    }
    // Non-standard or non-0xFE payload: flush pending batch first to strictly preserve order, then send directly.
    sess_batch_flush_peer(s, peer_idx);
    g_sess_stat_tx_flushes++;
    g_sess_stat_tx_bytes_wire += wrapped_pkt.len as! u64;
    send_reliable(s, peer_idx, wrapped_pkt);
}

fn sess_batch_push_broadcast(s: Server&, wrapped_pkt: const u8[:]) {
    if wrapped_pkt.len == 0 { return; }
    g_sess_stat_tx_pkts_in++;
    g_sess_stat_tx_bytes_raw += wrapped_pkt.len as! u64;
    if g_sess_batch_pkts > 0 && g_sess_batch_has_dim {
        sess_batch_flush_broadcast_dim(s, g_sess_batch_dim);
    }
    if wrapped_pkt.len >= 2 && wrapped_pkt[0] == bedrock_packets::RAK_GAME_BATCH && wrapped_pkt[1] == 0xFF {
        let inner = wrapped_pkt[2..];
        if inner.len == 0 { return; }
        if g_sess_batch_pkts > 0 && (g_sess_batch_pkts >= BEDROCK_TX_COALESCE_MAX_PKTS || g_sess_batch_framed.len + inner.len > BEDROCK_TX_COALESCE_MAX_BYTES) {
            sess_batch_flush_broadcast(s);
        }
        g_sess_batch_framed.append(inner);
        g_sess_batch_pkts++;
        return;
    }
    if wrapped_pkt.len >= 2 && wrapped_pkt[0] == bedrock_packets::RAK_GAME_BATCH {
        if wrapped_pkt[1] == 0x00 && wrapped_pkt.len >= BEDROCK_TX_COALESCE_MAX_BYTES {
            sess_batch_flush_broadcast(s);
            g_sess_batch_wire.clear();
            g_sess_batch_wire.append(wrapped_pkt);
            g_sess_stat_tx_flushes++;
            g_sess_stat_tx_bytes_wire += wrapped_pkt.len as! u64;
            broadcast_game_packet(s, g_sess_batch_wire);
            return;
        }
        g_sess_batch_tmp.clear();
        if bedrock_packets::decompress_game_batch(wrapped_pkt, g_sess_batch_tmp) && g_sess_batch_tmp.len > 0 {
            if g_sess_batch_pkts > 0 && (g_sess_batch_pkts >= BEDROCK_TX_COALESCE_MAX_PKTS || g_sess_batch_framed.len + g_sess_batch_tmp.len > BEDROCK_TX_COALESCE_MAX_BYTES) {
                sess_batch_flush_broadcast(s);
            }
            g_sess_batch_framed.append(g_sess_batch_tmp);
            g_sess_batch_pkts++;
            return;
        }
    }
    sess_batch_flush_broadcast(s);
    g_sess_stat_tx_flushes++;
    g_sess_stat_tx_bytes_wire += wrapped_pkt.len as! u64;
    broadcast_game_packet(s, wrapped_pkt);
}

fn sess_batch_push_broadcast_dim(s: Server&, dim: i32, wrapped_pkt: const u8[:]) {
    if wrapped_pkt.len == 0 { return; }
    g_sess_stat_tx_pkts_in++;
    g_sess_stat_tx_bytes_raw += wrapped_pkt.len as! u64;
    if g_sess_batch_pkts > 0 {
        if !g_sess_batch_has_dim {
            sess_batch_flush_broadcast(s);
        } else if g_sess_batch_dim != dim {
            sess_batch_flush_broadcast_dim(s, g_sess_batch_dim);
        }
    }
    if wrapped_pkt.len >= 2 && wrapped_pkt[0] == bedrock_packets::RAK_GAME_BATCH && wrapped_pkt[1] == 0xFF {
        let inner = wrapped_pkt[2..];
        if inner.len == 0 { return; }
        if g_sess_batch_pkts > 0 && (g_sess_batch_pkts >= BEDROCK_TX_COALESCE_MAX_PKTS || g_sess_batch_framed.len + inner.len > BEDROCK_TX_COALESCE_MAX_BYTES) {
            sess_batch_flush_broadcast_dim(s, dim);
        }
        g_sess_batch_framed.append(inner);
        g_sess_batch_has_dim = true;
        g_sess_batch_dim = dim;
        g_sess_batch_pkts++;
        return;
    }
    if wrapped_pkt.len >= 2 && wrapped_pkt[0] == bedrock_packets::RAK_GAME_BATCH {
        if wrapped_pkt[1] == 0x00 && wrapped_pkt.len >= BEDROCK_TX_COALESCE_MAX_BYTES {
            sess_batch_flush_broadcast_dim(s, dim);
            g_sess_batch_wire.clear();
            g_sess_batch_wire.append(wrapped_pkt);
            g_sess_stat_tx_flushes++;
            g_sess_stat_tx_bytes_wire += wrapped_pkt.len as! u64;
            broadcast_game_packet_dim(s, dim, g_sess_batch_wire);
            return;
        }
        g_sess_batch_tmp.clear();
        if bedrock_packets::decompress_game_batch(wrapped_pkt, g_sess_batch_tmp) && g_sess_batch_tmp.len > 0 {
            if g_sess_batch_pkts > 0 && (g_sess_batch_pkts >= BEDROCK_TX_COALESCE_MAX_PKTS || g_sess_batch_framed.len + g_sess_batch_tmp.len > BEDROCK_TX_COALESCE_MAX_BYTES) {
                sess_batch_flush_broadcast_dim(s, dim);
            }
            g_sess_batch_framed.append(g_sess_batch_tmp);
            g_sess_batch_has_dim = true;
            g_sess_batch_dim = dim;
            g_sess_batch_pkts++;
            return;
        }
    }
    sess_batch_flush_broadcast_dim(s, dim);
    g_sess_stat_tx_flushes++;
    g_sess_stat_tx_bytes_wire += wrapped_pkt.len as! u64;
    broadcast_game_packet_dim(s, dim, wrapped_pkt);
}

fn enqueue_peer_chunk(s: Server&, peer_idx: i64, cx: i32, cz: i32) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let _ = peer_chunk_q_enqueue(s.peers[peer_idx], cx, cz);
}

fn begin_chunk_tick(s: Server&) {
    s.chunk_pump_ns = 0;
    s.chunk_pump_loads = 0;
}

fn sess_chebyshev_dist(cx: i32, cz: i32, ref_cx: i32, ref_cz: i32) -> i32 {
    let cxi:  i64 = cx;
    let rcxi: i64 = ref_cx;
    var dx = cxi - rcxi;
    if dx < 0 { dx = -dx; }
    let czi:  i64 = cz;
    let rczi: i64 = ref_cz;
    var dz = czi - rczi;
    if dz < 0 { dz = -dz; }
    let d = if dx > dz { dx } else { dz };
    if d > 2147483647 { return 2147483647; }
    return d as i32;
}

// Submits upcoming queued Overworld chunks to the non-blocking async SteelMC queue
// prioritized by Chebyshev distance from the peer chunk (0 allocs).
fn prefetch_peer_chunks_async(s: Server&, peer_idx: i64, w: world::World&) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let dim = s.peers[peer_idx].current_dim;
    if dim != world::DIM_OVERWORLD || w.is_superflat { return; }
    let head = s.peers[peer_idx].chunk_q_head;
    let total = s.peers[peer_idx].chunk_q_cx.len;
    if head < 0 || head >= total { return; }
    let limit = if head + BEDROCK_ASYNC_PREFETCH_LOOKAHEAD < total {
        head + BEDROCK_ASYNC_PREFETCH_LOOKAHEAD
    } else {
        total
    };
    let ref_cx = s.peers[peer_idx].last_cx;
    let ref_cz = s.peers[peer_idx].last_cz;
    var enqueued: i32 = 0;
    var idx = head;
    while idx < limit && enqueued < BEDROCK_ASYNC_PREFETCH_MAX_ENQUEUE {
        let cx = s.peers[peer_idx].chunk_q_cx[idx];
        let cz = s.peers[peer_idx].chunk_q_cz[idx];
        let prio = sess_chebyshev_dist(cx, cz, ref_cx, ref_cz);
        let st = world::request_chunk_dim_async(w, dim, cx, cz, prio);
        if st == BEDROCK_ASYNC_ENQUEUE_OK {
            g_sess_stat_async_prefetched++;
            enqueued++;
        } else if st == BEDROCK_ASYNC_ENQUEUE_FULL {
            break;
        }
        idx++;
    }
}

// Prune stale queued chunks outside the peer's view distance + 1 after movement and cancel
// unneeded pending async Overworld worldgen requests (equivalent to Java prune_stale_async_chunks, 0 allocs).
fn prune_stale_peer_chunks(s: Server&, peer_idx: i64, w: world::World&) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let head = s.peers[peer_idx].chunk_q_head;
    let orig_len = s.peers[peer_idx].chunk_q_cx.len;
    if head < 0 || head >= orig_len { return; }
    let dim = s.peers[peer_idx].current_dim;
    let ref_cx = s.peers[peer_idx].last_cx;
    let ref_cz = s.peers[peer_idx].last_cz;
    let raw_r = s.peers[peer_idx].view_dist;
    let r = if raw_r > 10 { 10 } else if raw_r < 2 { 2 } else { raw_r };
    let max_dist = r + 1;
    let cancel_async = dim == world::DIM_OVERWORLD && !w.is_superflat;
    var dst = head;
    var i = head;
    while i < orig_len {
        let cx = s.peers[peer_idx].chunk_q_cx[i];
        let cz = s.peers[peer_idx].chunk_q_cz[i];
        if sess_chebyshev_dist(cx, cz, ref_cx, ref_cz) > max_dist {
            if cancel_async {
                var needed_elsewhere = false;
                for o_idx in s.peers.len {
                    if o_idx == peer_idx { continue; }
                    if !s.peers[o_idx].active || !s.peers[o_idx].spawned { continue; }
                    if s.peers[o_idx].current_dim != dim { continue; }
                    let o_raw = s.peers[o_idx].view_dist;
                    let o_r = if o_raw > 10 { 10 } else if o_raw < 2 { 2 } else { o_raw };
                    if sess_chebyshev_dist(cx, cz, s.peers[o_idx].last_cx, s.peers[o_idx].last_cz) <= o_r + 1 {
                        needed_elsewhere = true;
                        break;
                    }
                }
                if !needed_elsewhere {
                    let _ = world::cancel_chunk_dim_async(w, dim, cx, cz);
                }
            }
            g_sess_stat_async_pruned++;
        } else {
            if dst != i {
                s.peers[peer_idx].chunk_q_cx[dst] = cx;
                s.peers[peer_idx].chunk_q_cz[dst] = cz;
            }
            dst++;
        }
        i++;
    }
    var to_pop = orig_len - dst;
    while to_pop > 0 {
        let _ = s.peers[peer_idx].chunk_q_cx.pop();
        let _ = s.peers[peer_idx].chunk_q_cz.pop();
        to_pop--;
    }
    if s.peers[peer_idx].chunk_q_head >= s.peers[peer_idx].chunk_q_cx.len && s.peers[peer_idx].chunk_q_cx.len > 0 {
        s.peers[peer_idx].chunk_q_cx.clear();
        s.peers[peer_idx].chunk_q_cz.clear();
        s.peers[peer_idx].chunk_q_head = 0;
    }
}

fn pump_peer_chunks(s: Server&, peer_idx: i64, w: world::World&, max_send: i32) {
    if max_send <= 0 || peer_idx < 0 || peer_idx >= s.peers.len { return; }
    if !s.peers[peer_idx].active || !s.peers[peer_idx].spawned { return; }
    if s.peers[peer_idx].chunk_q_head < 0 || s.peers[peer_idx].chunk_q_head >= s.peers[peer_idx].chunk_q_cx.len { return; }
    g_sess_stat_pump_calls++;
    let t_start = clock_ns();
    // Prune stale queued chunks & cancel unneeded async requests whenever a peer moves across chunks.
    let cur_cx = s.peers[peer_idx].last_cx;
    let cur_cz = s.peers[peer_idx].last_cz;
    if peer_idx < 32 {
        if g_sess_last_pump_eid[peer_idx] == s.peers[peer_idx].entity_id
            && (g_sess_last_cx[peer_idx] != cur_cx || g_sess_last_cz[peer_idx] != cur_cz)
        {
            prune_stale_peer_chunks(s, peer_idx, w);
            g_sess_last_cx[peer_idx] = cur_cx;
            g_sess_last_cz[peer_idx] = cur_cz;
            if s.peers[peer_idx].chunk_q_head >= s.peers[peer_idx].chunk_q_cx.len { return; }
        }
    } else {
        prune_stale_peer_chunks(s, peer_idx, w);
        if s.peers[peer_idx].chunk_q_head >= s.peers[peer_idx].chunk_q_cx.len { return; }
    }
    // Coalesce redundant sub-tick 2ms poll pumps into ~1 paced pump per 20 Hz tick (bypassed for initial spawn burst >= 25).
    if max_send < 25 && peer_idx < 32 {
        let last_ns = g_sess_last_pump_ns[peer_idx];
        if last_ns > 0
            && g_sess_last_pump_eid[peer_idx] == s.peers[peer_idx].entity_id
            && (t_start - last_ns) >= 0
            && (t_start - last_ns) < BEDROCK_PUMP_MIN_INTERVAL_NS
        {
            g_sess_stat_pump_coalesced++;
            return;
        }
    }
    let dim = s.peers[peer_idx].current_dim;
    let use_async_overworld = dim == world::DIM_OVERWORLD && !w.is_superflat;
    if dim == world::DIM_OVERWORLD && !w.is_superflat && world::async_chunk_gen_has_work() {
        let drained = world::drain_async_chunks_budgeted(
            w,
            BEDROCK_ASYNC_DRAIN_MAX_PER_PUMP,
            BEDROCK_ASYNC_DRAIN_BUDGET_NS,
        );
        if drained > 0 {
            g_sess_stat_async_drained += drained as! u64;
        }
    }
    let head = s.peers[peer_idx].chunk_q_head;
    let orig_len = s.peers[peer_idx].chunk_q_cx.len;
    let ref_cx = s.peers[peer_idx].last_cx;
    let ref_cz = s.peers[peer_idx].last_cz;
    var scan = head;
    var keep = head;
    var sent:     i32 = 0;
    var new_gen:  i32 = 0;
    var deferred: i32 = 0;
    sess_batch_begin();
    while sent < max_send && scan < orig_len {
        if (sent > 0 || new_gen > 0 || deferred > 0) && (clock_ns() - t_start) >= BEDROCK_CHUNK_PUMP_BUDGET_NS { break; }
        let cx = s.peers[peer_idx].chunk_q_cx[scan];
        let cz = s.peers[peer_idx].chunk_q_cz[scan];
        let existing = world::find_chunk_dim(w, dim, cx, cz);
        if existing >= 0 {
            scan++;
            g_sess_lc.clear();
            bedrock_packets::encode_level_chunk_subchunk_mode(g_sess_lc, w.chunks[existing]);
            sess_batch_push_peer(s, peer_idx, g_sess_lc);
            sent++;
            continue;
        }
        if use_async_overworld {
            let prio = sess_chebyshev_dist(cx, cz, ref_cx, ref_cz);
            let req_st = world::request_chunk_dim_async(w, dim, cx, cz, prio);
            if req_st == BEDROCK_ASYNC_ENQUEUE_OK {
                g_sess_stat_async_prefetched++;
            }
            if req_st != world::CHUNK_ASYNC_SYNC_FALLBACK {
                s.peers[peer_idx].chunk_q_cx[keep] = cx;
                s.peers[peer_idx].chunk_q_cz[keep] = cz;
                keep++;
                scan++;
                deferred++;
                g_sess_stat_async_deferred++;
                if deferred >= BEDROCK_ASYNC_MAX_DEFER_SCAN { break; }
                continue;
            }
        }
        if new_gen >= BEDROCK_MAX_NEW_CHUNKS_PER_BATCH && (sent > 0 || new_gen > 0) { break; }
        if (sent > 0 || deferred > 0) && (clock_ns() - t_start) >= BEDROCK_CHUNK_PUMP_BUDGET_NS { break; }
        scan++;
        let cidx = world::ensure_chunk_dim(w, dim, cx, cz);
        new_gen++;
        g_sess_lc.clear();
        bedrock_packets::encode_level_chunk_subchunk_mode(g_sess_lc, w.chunks[cidx]);
        sess_batch_push_peer(s, peer_idx, g_sess_lc);
        sent++;
    }
    sess_batch_flush_peer(s, peer_idx);
    if keep == head {
        s.peers[peer_idx].chunk_q_head = scan;
    } else if keep < scan {
        var dst = keep;
        var src = scan;
        while src < orig_len {
            s.peers[peer_idx].chunk_q_cx[dst] = s.peers[peer_idx].chunk_q_cx[src];
            s.peers[peer_idx].chunk_q_cz[dst] = s.peers[peer_idx].chunk_q_cz[src];
            dst++;
            src++;
        }
        var to_pop = orig_len - dst;
        while to_pop > 0 {
            let _ = s.peers[peer_idx].chunk_q_cx.pop();
            let _ = s.peers[peer_idx].chunk_q_cz.pop();
            to_pop--;
        }
    }
    if (sent > 0 || deferred > 0) && peer_idx < 32 {
        g_sess_last_pump_ns[peer_idx] = clock_ns();
        g_sess_last_pump_eid[peer_idx] = s.peers[peer_idx].entity_id;
        g_sess_last_cx[peer_idx] = ref_cx;
        g_sess_last_cz[peer_idx] = ref_cz;
    }
    if s.peers[peer_idx].chunk_q_head >= s.peers[peer_idx].chunk_q_cx.len && s.peers[peer_idx].chunk_q_cx.len > 0 {
        s.peers[peer_idx].chunk_q_cx.clear();
        s.peers[peer_idx].chunk_q_cz.clear();
        s.peers[peer_idx].chunk_q_head = 0;
    } else if s.peers[peer_idx].chunk_q_head < s.peers[peer_idx].chunk_q_cx.len {
        prefetch_peer_chunks_async(s, peer_idx, w);
    }
}

fn pump_queued_chunks(s: Server&, w: world::World&) {
    let count = s.peers.len;
    if count == 0 { return; }
    for i in count {
        pump_peer_chunks(s, i, w, 16);
    }
}

fn sync_player_vitals(s: Server&, p: player::Player&, tick: u64, send_meta: bool, send_attrs: bool) {
    if !send_meta && !send_attrs { return; }
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == p.entity_id {
            sess_batch_begin();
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
                sess_batch_push_peer(s, i, g_sess_pkt);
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
                sess_batch_push_peer(s, i, g_sess_pkt);
            }
            sess_batch_flush_peer(s, i);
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

fn record_peer_open_dim(s: Server&, peer_idx: i64, dim: i32) {
    if peer_idx < 0 || peer_idx >= 32 || peer_idx >= s.peers.len { return; }
    g_sess_open_dim[peer_idx] = dim;
    g_sess_open_dim_set[peer_idx] = true;
    g_sess_open_eid[peer_idx] = s.peers[peer_idx].entity_id;
    g_sess_open_wid[peer_idx] = s.peers[peer_idx].open_window_id;
    g_sess_open_bx[peer_idx] = s.peers[peer_idx].open_bx;
    g_sess_open_by[peer_idx] = s.peers[peer_idx].open_by;
    g_sess_open_bz[peer_idx] = s.peers[peer_idx].open_bz;
}

fn clear_peer_open_dim(peer_idx: i64) {
    if peer_idx < 0 || peer_idx >= 32 { return; }
    g_sess_open_dim[peer_idx] = 0;
    g_sess_open_dim_set[peer_idx] = false;
    g_sess_open_eid[peer_idx] = 0;
    g_sess_open_wid[peer_idx] = 0;
    g_sess_open_bx[peer_idx] = 0;
    g_sess_open_by[peer_idx] = 0;
    g_sess_open_bz[peer_idx] = 0;
}

fn peer_open_dim(s: Server&, peer_idx: i64) -> i32 {
    if peer_idx < 0 || peer_idx >= s.peers.len { return world::DIM_OVERWORLD; }
    if peer_idx < 32
        && g_sess_open_dim_set[peer_idx]
        && g_sess_open_eid[peer_idx] == s.peers[peer_idx].entity_id
        && g_sess_open_wid[peer_idx] == s.peers[peer_idx].open_window_id
        && g_sess_open_bx[peer_idx] == s.peers[peer_idx].open_bx
        && g_sess_open_by[peer_idx] == s.peers[peer_idx].open_by
        && g_sess_open_bz[peer_idx] == s.peers[peer_idx].open_bz {
        return g_sess_open_dim[peer_idx];
    }
    return s.peers[peer_idx].current_dim;
}

fn close_peer_open_container(s: Server&, peer_idx: i64) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let wid = s.peers[peer_idx].open_window_id;
    let ctype = s.peers[peer_idx].open_container_type;
    clear_peer_open_dim(peer_idx);
    if wid == WINDOW_ID_INVENTORY { return; }
    s.peers[peer_idx].inv_opened = false;
    s.peers[peer_idx].open_window_id = 0;
    s.peers[peer_idx].open_container_type = 0;
    s.peers[peer_idx].open_is_ender_chest = false;
    s.peers[peer_idx].open_partner_checked = false;
    s.peers[peer_idx].open_has_partner = false;
    g_sess_pkt.clear();
    bedrock_packets::encode_container_close(g_sess_pkt, wid, ctype, true);
    send_reliable(s, peer_idx, g_sess_pkt);
}

fn sync_open_furnaces(s: Server&, containers: container::Store&) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].open_window_id == WINDOW_ID_INVENTORY {
            if i < 32 && g_sess_open_dim_set[i] {
                clear_peer_open_dim(i);
            }
            continue;
        }
        let open_dim = peer_open_dim(s, i);
        if s.peers[i].current_dim != open_dim {
            close_peer_open_container(s, i);
            continue;
        }
        if s.peers[i].open_window_id != WINDOW_ID_FURNACE { continue; }
        let fidx = container::find_furnace_dim(containers, open_dim, s.peers[i].open_bx, s.peers[i].open_by, s.peers[i].open_bz);
        if fidx < 0 { continue; }
        let f = containers.furnaces[fidx];
        var f_ids: u16[3] = [f.input.item_id, f.fuel.item_id, f.output.item_id];
        var f_cnt: u8[3]  = [f.input.count, f.fuel.count, f.output.count];
        sess_batch_begin();
        g_sess_pkt.clear();
        bedrock_packets::encode_inventory_content(g_sess_pkt, WINDOW_ID_FURNACE, f_ids, f_cnt, 80);
        sess_batch_push_peer(s, i, g_sess_pkt);
        g_sess_pkt.clear();
        bedrock_packets::encode_container_set_data(g_sess_pkt, WINDOW_ID_FURNACE, 0, f.cook_ticks);
        sess_batch_push_peer(s, i, g_sess_pkt);
        g_sess_pkt.clear();
        bedrock_packets::encode_container_set_data(g_sess_pkt, WINDOW_ID_FURNACE, 1, f.burn_ticks);
        sess_batch_push_peer(s, i, g_sess_pkt);
        g_sess_pkt.clear();
        bedrock_packets::encode_container_set_data(g_sess_pkt, WINDOW_ID_FURNACE, 2, f.burn_max);
        sess_batch_push_peer(s, i, g_sess_pkt);
        sess_batch_flush_peer(s, i);
    }
}

fn sync_player_inventory(s: Server&, entity_id: i32, p: player::Player&) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            sess_batch_begin();
            var main_ids: u16[36] = [0; 36];
            var main_cnt: u8[36]  = [0; 36];
            var main_dmg: i16[36] = [0; 36];
            for slot in 36 {
                main_ids[slot] = p.inventory[slot].item_id;
                main_cnt[slot] = p.inventory[slot].count;
                main_dmg[slot] = p.inventory[slot].durability;
            }
            g_sess_pkt.clear();
            bedrock_packets::encode_inventory_content_damaged(g_sess_pkt, WINDOW_ID_INVENTORY, main_ids, main_cnt, main_dmg, 0);
            sess_batch_push_peer(s, i, g_sess_pkt);

            // Armor: Bedrock slots 0..3 = helmet(39), chestplate(38), leggings(37), boots(36)
            var arm_ids: u16[4] = [0; 4];
            var arm_cnt: u8[4]  = [0; 4];
            var arm_dmg: i16[4] = [0; 4];
            for a in 4 {
                let st = p.inventory[player::SLOT_HELMET - a];
                arm_ids[a] = st.item_id;
                arm_cnt[a] = st.count;
                arm_dmg[a] = st.durability;
            }
            g_sess_pkt.clear();
            bedrock_packets::encode_inventory_content_damaged(g_sess_pkt, WINDOW_ID_ARMOR, arm_ids, arm_cnt, arm_dmg, player::SLOT_BOOTS as i32);
            sess_batch_push_peer(s, i, g_sess_pkt);

            // Offhand: shared slot 40 (matches Java inventory[40] and Go drops.go)
            var off_ids: u16[1] = [p.inventory[player::SLOT_OFFHAND_LEGACY].item_id];
            var off_cnt: u8[1]  = [p.inventory[player::SLOT_OFFHAND_LEGACY].count];
            var off_dmg: i16[1] = [p.inventory[player::SLOT_OFFHAND_LEGACY].durability];
            g_sess_pkt.clear();
            bedrock_packets::encode_inventory_content_damaged(g_sess_pkt, WINDOW_ID_OFFHAND, off_ids, off_cnt, off_dmg, player::SLOT_OFFHAND_LEGACY as i32);
            sess_batch_push_peer(s, i, g_sess_pkt);
            sess_batch_flush_peer(s, i);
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
            bedrock_packets::encode_inventory_slot_damaged(g_sess_pkt, WINDOW_ID_INVENTORY, slot as! u32, st.item_id, st.count, nid, dmg);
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
            bedrock_packets::encode_mob_equipment_damaged(g_sess_pkt, p.entity_id as! u64, st.item_id, st.count, hs_dmg, hs, hs, WINDOW_ID_INVENTORY);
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
    s:              Server&,
    entity_id:      i32,
    operation:      u8,
    effect_type:    i32,
    amplifier:      i32,
    duration_ticks: i32,
    tick:           u64,
) {
    send_mob_effect_opts(s, entity_id, operation, effect_type, amplifier, operation != MOB_EFFECT_OP_REMOVE, duration_ticks, tick);
}

fn send_mob_effect_opts(
    s:              Server&,
    entity_id:      i32,
    operation:      u8,
    effect_type:    i32,
    amplifier:      i32,
    particles:      bool,
    duration_ticks: i32,
    tick:           u64,
) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            g_sess_pkt.clear();
            bedrock_packets::encode_mob_effect(g_sess_pkt, entity_id as! u64, operation, effect_type, amplifier, particles, duration_ticks, tick);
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

fn send_boss_event_dim(
    s:               Server&,
    dim:             i32,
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
    broadcast_game_packet_dim(s, dim, g_sess_pkt);
}

fn kick_player(s: Server&, pmgr: player::Manager&, username: const u8[:], reason: const u8[:]) -> bool {
    for i in s.peers.len {
        if !s.peers[i].active || s.peers[i].pending_disconnect { continue; }
        let pidx = s.peers[i].player_idx;
        if pidx >= 0 && pidx < pmgr.players.len && config::eq_ignore_case(pmgr.players[pidx].username, username) {
            g_sess_pkt.clear();
            if s.peers[i].compression_enabled {
                bedrock_packets::encode_disconnect(g_sess_pkt, reason);
            } else {
                bedrock_packets::encode_disconnect_raw(g_sess_pkt, reason);
            }
            send_reliable(s, i, g_sess_pkt);
            if i < 32 {
                g_sess_last_pump_ns[i] = 0;
                g_sess_last_pump_eid[i] = 0;
                g_sess_last_cx[i] = 0;
                g_sess_last_cz[i] = 0;
            }
            // Live transport path: route through poll()'s pending_disconnect -> disconnect_bedrock_peer_with_world()
            // so the Disconnect packet flushes cleanly and full NetherNet/RakNet/persistence/vehicle/anticheat teardown runs.
            if s.peers[i].is_nethernet || (s.udp_fd >= 0 && s.peers[i].port > 0) {
                s.peers[i].pending_disconnect = true;
                return true;
            }
            // Socketless / offline fixture fallback: perform full inline teardown without leaking slots or state.
            let was_nn = s.peers[i].is_nethernet;
            let nn_slot = s.peers[i].nn_slot;
            let has_cuuid = s.peers[i].has_client_uuid;
            let cuuid = s.peers[i].client_uuid;
            if !item::is_empty(s.peers[i].cursor_item) {
                let cur = s.peers[i].cursor_item;
                let _ = player::give_item_remainder(pmgr.players[pidx], cur);
            }
            for gi in 9 {
                if !item::is_empty(s.peers[i].craft_grid[gi]) {
                    let gst = s.peers[i].craft_grid[gi];
                    let _ = player::give_item_remainder(pmgr.players[pidx], gst);
                }
            }
            s.peers[i].active = false;
            s.peers[i].connected = false;
            s.peers[i].logged_in = false;
            s.peers[i].spawned = false;
            s.peers[i].initial_radius_sent = false;
            s.peers[i].rp_stack_sent = false;
            s.peers[i].start_game_sent = false;
            s.peers[i].pack_downloads.clear();
            s.peers[i].inv_opened = false;
            s.peers[i].open_window_id = 0;
            s.peers[i].open_container_type = 0;
            s.peers[i].open_is_ender_chest = false;
            s.peers[i].open_partner_checked = false;
            s.peers[i].open_has_partner = false;
            s.peers[i].open_partner_bx = 0;
            s.peers[i].open_partner_by = 0;
            s.peers[i].open_partner_bz = 0;
            s.peers[i].open_bx = 0;
            s.peers[i].open_by = 0;
            s.peers[i].open_bz = 0;
            s.peers[i].cursor_item = item::empty_stack();
            for gi in 9 { s.peers[i].craft_grid[gi] = item::empty_stack(); }
            s.peers[i].created_output = item::empty_stack();
            s.peers[i].breaking = false;
            s.peers[i].break_ticks = 0;
            s.peers[i].break_elapsed = 0;
            s.peers[i].break_stage = -1;
            s.peers[i].chunk_q_cx.clear();
            s.peers[i].chunk_q_cz.clear();
            s.peers[i].chunk_q_head = 0;
            s.peers[i].has_auth_tick = false;
            s.peers[i].last_auth_tick = 0;
            s.peers[i].compression_enabled = false;
            s.peers[i].is_nethernet = false;
            s.peers[i].nn_slot = -1;
            s.peers[i].cooldown_hud_enabled = false;
            s.peers[i].cooldown_hud_active = false;
            s.peers[i].cooldown_hud_step = -1;
            s.peers[i].pending_disconnect = false;
            s.peers[i].death_sent = false;
            s.peers[i].current_dim = world::DIM_OVERWORLD;
            s.peers[i].dim_change = ChangeDimensionState {};
            s.peers[i].portal_ticks = 0;
            s.peers[i].portal_cooldown = 0;
            s.peers[i].player_idx = -1;
            clear_peer_open_dim(i);
            reset_peer_reasm(i);
            reset_peer_retx(i);
            reset_retx_window(i);
            shrink_idle_peer_buffers(s);
            if was_nn && nn_slot >= 0 {
                nethernet_release_slot(nn_slot);
            }
            pmgr.players[pidx].online = false;
            player::release_skin_slot(pmgr, pidx);
            let dc_boat = boat::dismount_player(pmgr.players[pidx].entity_id, boat::ORIGIN_BEDROCK);
            if dc_boat > 0 {
                pmgr.players[pidx].riding_entity_id = -1;
                if has_spawned_peers(s) {
                    g_sess_pkt.clear();
                    bedrock_packets::encode_set_actor_link(g_sess_pkt, dc_boat, pmgr.players[pidx].entity_id, 0);
                    broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_sess_pkt);
                }
            } else {
                let dc_mc = minecart::dismount_player(minecart::g_minecarts, pmgr.players[pidx]);
                if dc_mc > 0 {
                    pmgr.players[pidx].riding_entity_id = -1;
                    if has_spawned_peers(s) {
                        g_sess_pkt.clear();
                        bedrock_packets::encode_set_actor_link(g_sess_pkt, dc_mc, pmgr.players[pidx].entity_id, 0);
                        broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_sess_pkt);
                    }
                } else if pmgr.players[pidx].riding_entity_id > 0 {
                    let dc_mob = pmgr.players[pidx].riding_entity_id;
                    pmgr.players[pidx].riding_entity_id = -1;
                    if has_spawned_peers(s) {
                        g_sess_pkt.clear();
                        bedrock_packets::encode_set_actor_link(g_sess_pkt, dc_mob, pmgr.players[pidx].entity_id, 0);
                        broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_sess_pkt);
                    }
                }
            }
            if has_spawned_peers(s) {
                g_sess_pkt.clear();
                bedrock_packets::encode_remove_actor(g_sess_pkt, pmgr.players[pidx].entity_id);
                broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_sess_pkt);
                g_sess_pkt.clear();
                bedrock_packets::encode_player_list_remove(g_sess_pkt, if has_cuuid { cuuid } else { pmgr.players[pidx].uuid });
                broadcast_game_packet(s, g_sess_pkt);
            }
            let _ = plugin::emit_actor(plugin::EventKind.PlayerLeave, pmgr.players[pidx].username);
            anticheat::forget(anticheat::g_engine, pmgr.players[pidx].username);
            return true;
        }
    }
    return false;
}

fn emit_block_change_dim(s: Server&, dim: i32, x: i32, y: i32, z: i32, state: u16) {
    if s.udp_fd >= 0 && has_spawned_peers(s) {
        g_sess_pkt.clear();
        bedrock_packets::encode_update_block(g_sess_pkt, x, y, z, state);
        broadcast_game_packet_dim(s, dim, g_sess_pkt);
    }
    if s.pending_blocks.len < 32 {
        s.pending_blocks.push(BedrockBlockRelay { x: x, y: y, z: z, state: state, dim: dim });
    }
}

fn emit_block_change(s: Server&, x: i32, y: i32, z: i32, state: u16) {
    emit_block_change_dim(s, world::DIM_OVERWORLD, x, y, z, state);
}

fn trigger_redstone_and_tnt_dim(s: Server&, w: world::World&, pmgr: player::Manager&, dim: i32, x: i32, y: i32, z: i32) {
    g_bed_rs_changed.clear();
    g_bed_rs_tnt.clear();
    let _ = redstone::propagate_collect_dim(w, dim, x, y, z, g_bed_rs_changed, g_bed_rs_tnt);
    let can_broadcast = s.udp_fd >= 0 && has_spawned_peers(s);
    if can_broadcast {
        sess_batch_begin();
    }
    for ch in g_bed_rs_changed {
        if can_broadcast {
            g_sess_pkt.clear();
            bedrock_packets::encode_update_block(g_sess_pkt, ch.x, ch.y, ch.z, ch.state);
            sess_batch_push_broadcast_dim(s, dim, g_sess_pkt);
        }
        if s.pending_blocks.len < 32 {
            s.pending_blocks.push(BedrockBlockRelay { x: ch.x, y: ch.y, z: ch.z, state: ch.state, dim: dim });
        }
        if redstone::is_bell(ch.state) && redstone::get_prop_bool(ch.state, "powered") {
            if can_broadcast {
                g_sess_pkt.clear();
                bedrock_packets::encode_block_event(g_sess_pkt, ch.x, ch.y, ch.z, bedrock_packets::BLOCK_EVENT_BELL_RING, 2);
                sess_batch_push_broadcast_dim(s, dim, g_sess_pkt);
                g_sess_pkt.clear();
                bedrock_packets::encode_bell_block_actor_data(g_sess_pkt, ch.x, ch.y, ch.z, 2);
                sess_batch_push_broadcast_dim(s, dim, g_sess_pkt);
                g_sess_pkt.clear();
                bedrock_packets::encode_play_sound(g_sess_pkt, "block.bell.hit", ch.x + 0.5, ch.y + 0.5, ch.z + 0.5, 2.0, 1.0);
                sess_batch_push_broadcast_dim(s, dim, g_sess_pkt);
            }
            if s.pending_effects.len < 32 {
                s.pending_effects.push(BedrockEffectRelay { kind: 4, entity_id: 0, x: ch.x, y: ch.y, z: ch.z, data: 2, dim: dim });
            }
        }
    }
    for tnt in g_bed_rs_tnt {
        let _ = combat_sim::spawn_primed_tnt_default_dim(combat_sim::g_primed_tnt, w, dim, tnt.x, tnt.y, tnt.z);
        if can_broadcast {
            g_sess_pkt.clear();
            bedrock_packets::encode_update_block(g_sess_pkt, tnt.x, tnt.y, tnt.z, blocks::AIR);
            sess_batch_push_broadcast_dim(s, dim, g_sess_pkt);
        }
        if s.pending_blocks.len < 32 {
            s.pending_blocks.push(BedrockBlockRelay { x: tnt.x, y: tnt.y, z: tnt.z, state: blocks::AIR, dim: dim });
        }
    }
    if can_broadcast {
        sess_batch_flush_broadcast_dim(s, dim);
    }
}

fn trigger_redstone_and_tnt(s: Server&, w: world::World&, pmgr: player::Manager&, x: i32, y: i32, z: i32) {
    trigger_redstone_and_tnt_dim(s, w, pmgr, world::DIM_OVERWORLD, x, y, z);
}
