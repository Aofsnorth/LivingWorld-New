// Native Minecraft: Bedrock Edition UDP / RakNet Server (Bedrock 26.66 / Protocol 2225).
// Handles RakNet Unconnected Ping/Pong MOTD, OpenConnection 1/2, FrameSet ACK,
// ConnectedPing/Pong, ConnectionRequest/Accepted, NewIncomingConnection, and full
// GamePacket (0xFE) Login -> ResourcePacks -> StartGame -> LevelChunk -> Play loop.
namespace bedrock_proto;

import std;
import os;
import binary;
import math;
import core.net;
import core.auth;
import core.version;
import core.config;
import core.logging;
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import gameplay.loot;
import entity.drops;
import gameplay.permission;
import command.command;
import world.world;
import world.redstone;
import world.crack;
import protocol.codec;
import protocol.bedrock_packets;
import protocol.bedrock.nethernet.change_dimension;
import entity.player;
import entity.mob;
import entity.combat_sim;

const RAKNET_MAGIC: u8[16] = [
    0x00, 0xFF, 0xFF, 0x00, 0xFE, 0xFE, 0xFE, 0xFE,
    0xFD, 0xFD, 0xFD, 0xFD, 0x12, 0x34, 0x56, 0x78,
];

const ID_UNCONNECTED_PING:      u8 = 0x01;
const ID_UNCONNECTED_PING_OPEN: u8 = 0x02;
const ID_OPEN_CONN_REQ_1:       u8 = 0x05;
const ID_OPEN_CONN_REPLY_1:     u8 = 0x06;
const ID_OPEN_CONN_REQ_2:       u8 = 0x07;
const ID_OPEN_CONN_REPLY_2:     u8 = 0x08;
const ID_UNCONNECTED_PONG:      u8 = 0x1C;

const MAX_SPLIT_PARTS:    i64 = 128;
const SPLIT_PART_CAP:     i64 = 1500;
const RETX_SLOTS:         i64 = 512;
const RETX_MASK:          u32 = 511;
const REASM_SLOTS:        i64 = 2;
const PREAUTH_MAX_PEERS:  i64 = 16;
const PREAUTH_MAX_PER_IP: i64 = 4;

struct RetxEntry {
    valid:   bool     = false,
    seq:     u32      = 0,
    len:     u16      = 0,
    retries: u8       = 0,
    sent_ns: i64      = 0,
    data:    u8[1500] = [0; 1500],
}

struct PeerRetx {
    entries: RetxEntry[512] = [RetxEntry {}; 512],
}

struct SplitReassembly {
    active:    bool       = false,
    split_id:  u16        = 0,
    count:     u32        = 0,
    received:  u32        = 0,
    got_mask:  u64[2]     = [0; 2],
    part_lens: u16[128]   = [0; 128],
    part_bufs: u8[192000] = [0; 192000], // 128 * 1500
}

struct PeerReasm {
    slots:      SplitReassembly[2] = [SplitReassembly {}; 2],
    next_evict: i64                = 0,
}

// Pack downloads are bounded by MAX_PACK_ARCHIVE_BYTES / PACK_CHUNK_SIZE.
// The bitmap tracks chunks actually offered to this connection, not client
// claims or previous connections. The client still verifies the hash.
struct PackDownload {
    pack_idx: i64     = -1,
    count:    u32     = 0,
    sent:     u32     = 0,
    mask:     u64[16] = [0; 16],
}

struct BedrockPeer {
    host:                 u8[..64]             = "",
    port:                 i32                  = 0,
    mtu:                  u16                  = 1400,
    send_seq:             u32                  = 0,
    msg_idx:              u32                  = 0,
    order_idx:            u32                  = 0,
    next_split:           u16                  = 0,
    last_cx:              i32                  = 0,
    last_cz:              i32                  = 0,
    view_dist:            i32                  = 4,
    connected:            bool                 = false,
    logged_in:            bool                 = false,
    rp_stack_sent:        bool                 = false,
    start_game_sent:      bool                 = false,
    spawned:              bool                 = false,
    initial_radius_sent:  bool                 = false,
    inv_opened:           bool                 = false,
    open_window_id:       u8                   = 0,
    open_container_type:  u8                   = 0,
    open_is_ender_chest:  bool                 = false,
    open_partner_checked: bool                 = false,
    open_has_partner:     bool                 = false,
    open_partner_bx:      i32                  = 0,
    open_partner_by:      i32                  = 0,
    open_partner_bz:      i32                  = 0,
    open_bx:              i32                  = 0,
    open_by:              i32                  = 0,
    open_bz:              i32                  = 0,
    cursor_item:          item::ItemStack      = item::ItemStack {},
    craft_grid:           item::ItemStack[9]   = [item::ItemStack {}; 9],
    created_output:       item::ItemStack      = item::ItemStack {},
    client_uuid:          u8[16]               = [0; 16],
    has_client_uuid:      bool                 = false,
    breaking:             bool                 = false,
    break_x:              i32                  = 0,
    break_y:              i32                  = 0,
    break_z:              i32                  = 0,
    break_ticks:          i32                  = 0,
    break_elapsed:        i32                  = 0,
    break_stage:          i32                  = -1,
    player_idx:           i64                  = -1,
    entity_id:            i32                  = 0,
    active:               bool                 = true,
    chunk_q_cx:           i32[..512]           = [],
    chunk_q_cz:           i32[..512]           = [],
    chunk_q_head:         i64                  = 0,
    has_auth_tick:        bool                 = false,
    last_auth_tick:       u64                  = 0,
    is_nethernet:         bool                 = false,
    nn_slot:              i64                  = -1,
    compression_enabled:  bool                 = false,
    last_recv_ns:         i64                  = 0,
    death_sent:           bool                 = false,
    pending_disconnect:   bool                 = false,
    pack_downloads:       PackDownload[..32]   = [],
    cooldown_hud_enabled: bool                 = false,
    cooldown_hud_active:  bool                 = false,
    cooldown_hud_step:    i32                  = -1,
    current_dim:          i32                  = world::DIM_OVERWORLD,
    dim_change:           ChangeDimensionState = ChangeDimensionState {},
    portal_ticks:         i32                  = 0,
    portal_cooldown:      i32                  = 0,
}

struct BedrockBlockRelay {
    x:     i32 = 0,
    y:     i32 = 0,
    z:     i32 = 0,
    state: u16 = 0,
    dim:   i32 = 0,
}

struct BedrockContainerSlotRelay {
    bx:    i32             = 0,
    by:    i32             = 0,
    bz:    i32             = 0,
    slot:  i32             = 0,
    stack: item::ItemStack = item::ItemStack {},
    dim:   i32             = 0,
}

struct BedrockChatRelay {
    target_entity_id: i32       = 0,
    text:             u8[..160] = "",
}

struct Server {
    udp_fd:                  i64                             = -1,
    port:                    i32                             = 19132,
    server_guid:             u64                             = 0x4C57474F4F534501,
    motd:                    u8[..128]                       = "LivingWorld Server (Goose)",
    world_name:              u8[..64]                        = "LivingWorld",
    max_p:                   i32                             = 20,
    view_dist:               i32                             = 8,
    default_gamemode:        i32                             = 0,
    auth_disabled:           bool                            = true,
    skin_source:             u8[..16]                        = "auto",
    peers:                   BedrockPeer[..32]               = [],
    chunk_pump_ns:           i64                             = 0,
    chunk_pump_loads:        i32                             = 0,
    chunk_pump_cursor:       i64                             = 0,
    pending_blocks:          BedrockBlockRelay[..32]         = [],
    pending_chats:           BedrockChatRelay[..16]          = [],
    pending_effects:         BedrockEffectRelay[..32]        = [],
    pending_container_slots: BedrockContainerSlotRelay[..32] = [],
}

struct BedrockEffectRelay {
    kind:      u8  = 0, // 1 = crack stage (data=0..10), 2 = destroy block (data=canonical_state), 3 = footstep (data=canonical_state)
    entity_id: i32 = 0,
    x:         i32 = 0,
    y:         i32 = 0,
    z:         i32 = 0,
    data:      i32 = 0,
    dim:       i32 = 0,
}

// Lazily grown per connected Bedrock peer so idle servers allocate 0 bytes.
var g_reasm: PeerReasm[>..] = [];
var g_retx:  PeerRetx[>..]  = [];

// Module-level static zero templates so ensure_peer_buffers() and ensure_peer()
// never materialize multi-MiB struct literals on the call stack (VP-PF03 P0).
var g_zero_reasm: PeerReasm   = PeerReasm {};
var g_zero_retx:  PeerRetx    = PeerRetx {};
var g_zero_peer:  BedrockPeer = BedrockPeer {};

fn ensure_peer_reasm(idx: i64) {
    if idx < 0 || idx >= 32 { return; }
    while g_reasm.len <= idx {
        g_reasm.push(g_zero_reasm);
    }
}

fn ensure_peer_retx(idx: i64) {
    if idx < 0 || idx >= 32 { return; }
    while g_retx.len <= idx {
        g_retx.push(g_zero_retx);
    }
}

fn ensure_peer_buffers(idx: i64) {
    ensure_peer_reasm(idx);
    ensure_peer_retx(idx);
}

fn shrink_idle_peer_buffers(s: Server&) {
    var max_active: i64 = -1;
    for i in s.peers.len {
        if s.peers[i].active {
            max_active = i;
        }
    }
    let keep = max_active + 1;
    while g_reasm.len > keep {
        let _ = g_reasm.pop();
    }
    while g_retx.len > keep {
        let _ = g_retx.pop();
    }
    while g_pack_state.len > keep {
        let _ = g_pack_state.pop();
    }
}

fn shrink_idle_peers(s: Server&) {
    var max_active: i64 = -1;
    for i in s.peers.len {
        if s.peers[i].active {
            max_active = i;
        }
    }
    let keep = max_active + 1;
    while s.peers.len > keep {
        let _ = s.peers.pop();
    }
    while g_reasm.len > keep {
        let _ = g_reasm.pop();
    }
    while g_retx.len > keep {
        let _ = g_retx.pop();
    }
    while g_pack_state.len > keep {
        let _ = g_pack_state.pop();
    }
}

fn reset_peer_reasm(idx: i64) {
    if idx < 0 || idx >= g_reasm.len { return; }
    for si in REASM_SLOTS { g_reasm[idx].slots[si].active = false; }
    g_reasm[idx].next_evict = 0;
}

fn reset_peer_retx(idx: i64) {
    if idx < 0 || idx >= g_retx.len { return; }
    for j in RETX_SLOTS { g_retx[idx].entries[j].valid = false; }
}

fn reset_all_peer_side_tables(idx: i64) {
    reset_peer_reasm(idx);
    reset_peer_retx(idx);
    reset_retx_window(idx);
    reset_peer_recv_win(idx);
    reset_peer_pack_state(idx);
}

fn start(s: Server&, cfg: config::Config) -> bool {
    s.port = cfg.bedrock.port;
    s.max_p = cfg.bedrock.max_players;
    s.view_dist = cfg.bedrock.view_distance;
    s.default_gamemode = cfg.default_gamemode;
    s.auth_disabled = cfg.bedrock.auth_disabled;
    s.skin_source.clear();
    for i in cfg.java.skin_source.len {
        if i < 16 { s.skin_source.push(cfg.java.skin_source[i]); }
    }
    s.motd.clear();
    for i in cfg.motd.len {
        if i < 128 { s.motd.push(cfg.motd[i]); }
    }
    s.pending_blocks.clear();
    s.pending_chats.clear();
    s.pending_effects.clear();
    s.pending_container_slots.clear();
    s.udp_fd = net::udp_bind(cfg.bedrock.bind, cfg.bedrock.port);
    if s.udp_fd < 0 {
        logging::err("bedrock", "failed to bind Bedrock UDP listener");
        return false;
    }
    var msg: u8[>..] = [];
    format(msg, "Bedrock Edition UDP/RakNet listening on ", cfg.bedrock.bind, ":", cfg.bedrock.port);
    logging::info("bedrock", msg);
    return true;
}

fn stop(s: Server&) {
    for i in RAKNET_MAX_PEERS {
        reset_all_peer_side_tables(i);
    }
    s.peers.clear();
    g_reasm.clear();
    g_retx.clear();
    g_pack_state.clear();
    if s.udp_fd >= 0 {
        net::close(s.udp_fd);
        s.udp_fd = -1;
    }
}

fn is_preauth_peer(p: BedrockPeer) -> bool {
    return p.active && !p.connected && !p.logged_in && !p.spawned && p.player_idx < 0 && !p.is_nethernet;
}

fn alloc_peer_slot(s: Server&, host: const u8[:], port: i32, alloc_buffers: bool) -> i64 {
    let host_key = if host.len <= 64 { host } else { host[..64] };
    var free_idx:               i64 = -1;
    var preauth_count:          i64 = 0;
    var oldest_preauth_idx:     i64 = -1;
    var oldest_preauth_ns:      i64 = 0;
    var host_preauth_count:     i64 = 0;
    var oldest_host_preauth:    i64 = -1;
    var oldest_host_preauth_ns: i64 = 0;
    for i in s.peers.len {
        if s.peers[i].active && s.peers[i].port == port && s.peers[i].host == host_key {
            if alloc_buffers {
                ensure_peer_buffers(i);
            }
            return i;
        }
        if !s.peers[i].active && free_idx < 0 {
            free_idx = i;
        } else if is_preauth_peer(s.peers[i]) {
            preauth_count++;
            if oldest_preauth_idx < 0 || s.peers[i].last_recv_ns < oldest_preauth_ns {
                oldest_preauth_idx = i;
                oldest_preauth_ns = s.peers[i].last_recv_ns;
            }
            if s.peers[i].host == host_key {
                host_preauth_count++;
                if oldest_host_preauth < 0 || s.peers[i].last_recv_ns < oldest_host_preauth_ns {
                    oldest_host_preauth = i;
                    oldest_host_preauth_ns = s.peers[i].last_recv_ns;
                }
            }
        }
    }
    var idx: i64 = -1;
    if !alloc_buffers && host_preauth_count >= PREAUTH_MAX_PER_IP && oldest_host_preauth >= 0 {
        idx = oldest_host_preauth;
        s.peers[idx] = g_zero_peer;
    } else if !alloc_buffers && preauth_count >= PREAUTH_MAX_PEERS && oldest_preauth_idx >= 0 {
        idx = oldest_preauth_idx;
        s.peers[idx] = g_zero_peer;
    } else if free_idx >= 0 {
        idx = free_idx;
        s.peers[idx] = g_zero_peer;
    } else if s.peers.len < 32 {
        idx = s.peers.len;
        s.peers.push(g_zero_peer);
    } else if oldest_preauth_idx >= 0 {
        idx = oldest_preauth_idx;
        s.peers[idx] = g_zero_peer;
    } else {
        return -1;
    }
    for i in host_key.len { s.peers[idx].host.push(host_key[i]); }
    s.peers[idx].port = port;
    s.peers[idx].active = true;
    s.peers[idx].last_recv_ns = time_ns();
    if alloc_buffers {
        ensure_peer_buffers(idx);
    }
    reset_all_peer_side_tables(idx);
    return idx;
}

fn ensure_peer_preauth(s: Server&, host: const u8[:], port: i32) -> i64 {
    return alloc_peer_slot(s, host, port, false);
}

fn ensure_peer(s: Server&, host: const u8[:], port: i32) -> i64 {
    return alloc_peer_slot(s, host, port, true);
}
