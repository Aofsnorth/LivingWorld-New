// Native Minecraft: Java Edition TCP Server (Java 26.3 / Protocol 777).
// Full Login -> Configuration (32 vanilla 26.3 registries + tags) -> Play loop:
// chunk streaming, KeepAlive, movement, block break/place + prediction ack, chat, commands, entity sync.
//
// Invariants:
// - Connection state progresses strictly along `Handshake -> Status|Login -> Configuration -> Play -> Closed`;
//   `JavaConn.player_idx` is valid in `[0, pmgr.players.len)` iff `state == ConnState.Play`.
// - Per-connection buffers are fixed-capacity inline arrays (`rx_buf`: 32773 B = 32 KiB + 5-byte VarInt
//   length prefix, `tx_buf`: 128 KiB, `loaded_chunks`/`chunk_queue`: 1024 entries) so connections cannot grow unboundedly.
namespace java_proto;

import std;
import os;
import binary;
import math;
import core.net;
import core.version;
import core.config;
import core.logging;
import gameplay.item;
import world.world;

enum ConnState {
    Handshake,
    Status,
    Login,
    Configuration,
    Play,
    Closed,
}

// Must match `JavaConn.rx_buf` inline capacity: 32 KiB max packet payload + up to 5-byte VarInt length prefix.
const RX_BUF_CAP: i64 = 32773;

struct JavaConn {
    fd:                    i64                = -1,
    peer_ip:               u8[..46]           = "",
    state:                 ConnState          = ConnState.Handshake,
    protocol_version:      i32                = 0,
    username:              u8[..32]           = "",
    player_idx:            i64                = -1,
    entity_id:             i32                = 0,
    last_cx:               i32                = 0,
    last_cz:               i32                = 0,
    client_view_dist:      i32                = 0,
    pending_teleport_id:   i32                = 0,
    compression_threshold: i32                = -1,
    keep_alive_tick:       i64                = 0,
    last_keep_alive_id:    i64                = -1,
    tx_error:              bool               = false,
    death_sent:            bool               = false,
    pending_death_health:  bool               = false,
    respawn_tick:          i64                = -1,
    receives_waypoints:    bool               = false,
    tracked_motion:        f64[3]             = [0.0; 3],
    login_finished_sent:   bool               = false,
    cfg_known_packs_ack:   bool               = false,
    cfg_registries_sent:   bool               = false,
    cfg_wait_polls:        i32                = 0,
    open_window_id:        i32                = 0,
    next_window_id:        i32                = 1,
    open_window_type:      i32                = 0,
    open_is_ender_chest:   bool               = false,
    open_bx:               i32                = 0,
    open_by:               i32                = 0,
    open_bz:               i32                = 0,
    open_dim:              i32                = 0,
    state_id:              i32                = 1,
    cursor:                item::ItemStack    = item::ItemStack {},
    drag_active:           bool               = false,
    drag_mode:             i8                 = 0,
    drag_win_id:           i32                = 0,
    drag_slots:            i16[..64]          = [],
    craft_grid:            item::ItemStack[9] = [item::ItemStack {}; 9],
    enchant_slots:         item::ItemStack[2] = [item::ItemStack {}; 2],
    enchant_costs:         i32[3]             = [0; 3],
    enchant_ids:           u8[3]              = [0; 3],
    enchant_lvls:          u8[3]              = [0; 3],
    enchant_bookshelves:   i32                = 0,
    loaded_chunks:         i64[..1024]        = [],
    chunk_queue:           i64[..1024]        = [],
    chunk_q_head:          i64                = 0,
    initial_chunk_sent:    bool               = false,
    rx_buf:                u8[..32773]        = [],
    rx_head:               i64                = 0,
    tx_buf:                u8[..131072]       = [],
    tx_head:               i64                = 0,
}

struct JavaBlockRelay {
    x:     i32 = 0,
    y:     i32 = 0,
    z:     i32 = 0,
    state: u16 = 0,
    dim:   i32 = 0,
}

struct JavaContainerSlotRelay {
    bx:    i32             = 0,
    by:    i32             = 0,
    bz:    i32             = 0,
    slot:  i32             = 0,
    stack: item::ItemStack = item::ItemStack {},
    dim:   i32             = 0,
}

var g_java_pending_chest_slots: JavaContainerSlotRelay[..32] = [];

struct JavaChatRelay {
    target_entity_id: i32       = 0,
    text:             u8[..160] = "",
}

struct JavaEffectRelay {
    kind:      u8  = 0, // 1 = crack stage (data=0..10), 2 = destroy block (data=canonical_state), 3 = footstep (data=canonical_state)
    entity_id: i32 = 0,
    x:         i32 = 0,
    y:         i32 = 0,
    z:         i32 = 0,
    data:      i32 = 0,
    dim:       i32 = 0,
}

// Snapshot a dirty air field at simulation tick T for tracking at T+1.
struct JavaAirMetadata {
    entity_id:      i32  = 0,
    air:            i16  = 0,
    health:         f32  = 0.0,
    include_health: bool = false,
}

struct JavaContactMetadata {
    entity_id:      i32  = 0,
    flags:          u8   = 0,
    health:         f32  = 0.0,
    include_flags:  bool = false,
    include_health: bool = false,
}

struct JavaMotionUpdate {
    entity_id:     i32  = 0,
    motion_x:      f64  = 0.0,
    motion_y:      f64  = 0.0,
    motion_z:      f64  = 0.0,
    include_owner: bool = false,
}

struct JavaMeleeVitals {
    entity_id:  i32 = 0,
    health:     f32 = 0.0,
    food:       i32 = 0,
    saturation: f32 = 0.0,
}

// Published player position shared by all Java locator bar receivers.
struct PlayerWaypoint {
    tracked:        bool = false,
    available_tick: i64  = 0,
    x:              i32  = 0,
    y:              i32  = 0,
    z:              i32  = 0,
}

root struct Server {
    listen_fd:                i64                      = -1,
    port:                     i32                      = 25565,
    motd:                     u8[..128]                = "LivingWorld Server (Goose)",
    max_p:                    i32                      = 20,
    view_dist:                i32                      = 10,
    sim_dist:                 i32                      = 10,
    spawn_protection:         i32                      = 16,
    default_gamemode:         i32                      = 0,
    difficulty:               u8                       = 2,
    online_mode:              bool                     = false,
    skin_source:              u8[..16]                 = "auto",
    mineskin_api_key:         u8[..128]                = "",
    enable_compression:       bool                     = true,
    locator_bar:              bool                     = true,
    waypoints:                PlayerWaypoint[>..]      = [],
    tick_count:               i64                      = 0,
    conns:                    JavaConn[>..]            = [],
    pending_blocks:           JavaBlockRelay[..32]     = [],
    pending_chats:            JavaChatRelay[..16]      = [],
    pending_effects:          JavaEffectRelay[..32]    = [],
    pending_contact_metadata: JavaContactMetadata[>..] = [],
    pending_air_metadata:     JavaAirMetadata[>..]     = [],
    pending_fire_flags:       JavaContactMetadata[>..] = [],
    pending_motion:           JavaMotionUpdate[>..]    = [],
    pending_melee_vitals:     JavaMeleeVitals[>..]     = [],
}

fn parse_difficulty(s: const u8[:]) -> u8 {
    if config::eq_ignore_case(s, "peaceful") { return 0; }
    if config::eq_ignore_case(s, "easy") { return 1; }
    if config::eq_ignore_case(s, "hard") { return 3; }
    return 2;
}

fn jvty_utf8_prefix_len(src: const u8[:], max_bytes: i64) -> i64 {
    if max_bytes <= 0 { return 0; }
    if src.len <= max_bytes { return src.len; }
    var end = max_bytes;
    while end > 0 && (src[end] & 0xC0) == 0x80 {
        end--;
    }
    return end;
}

fn start(s: Server&, cfg: config::Config) -> bool {
    if s.listen_fd >= 0 {
        net::close(s.listen_fd);
        s.listen_fd = -1;
    }
    for &c in s.conns {
        if c.fd >= 0 {
            net::close(c.fd);
            c.fd = -1;
            c.state = ConnState.Closed;
        }
    }
    s.conns.clear();
    s.waypoints.clear();
    s.tick_count = 0;
    s.pending_blocks.clear();
    s.pending_chats.clear();
    s.pending_effects.clear();
    s.pending_contact_metadata.clear();
    s.pending_air_metadata.clear();
    s.pending_fire_flags.clear();
    s.pending_motion.clear();
    s.pending_melee_vitals.clear();
    g_java_pending_chest_slots.clear();
    s.port = cfg.java.port;
    s.max_p = cfg.java.max_players;
    s.view_dist = cfg.java.view_distance;
    s.sim_dist = cfg.java.simulation_distance;
    s.default_gamemode = cfg.default_gamemode;
    s.difficulty = parse_difficulty(cfg.world.difficulty);
    s.online_mode = cfg.java.online_mode;
    s.locator_bar = cfg.world.locator_bar;
    s.skin_source.clear();
    for i in cfg.java.skin_source.len {
        if i < 16 { s.skin_source.push(cfg.java.skin_source[i]); }
    }
    s.mineskin_api_key.clear();
    for i in cfg.java.mineskin_api_key.len {
        if i < 128 { s.mineskin_api_key.push(cfg.java.mineskin_api_key[i]); }
    }
    s.motd.clear();
    let motd_len = jvty_utf8_prefix_len(cfg.motd, 128);
    for i in motd_len {
        s.motd.push(cfg.motd[i]);
    }
    s.listen_fd = net::tcp_listen(cfg.java.bind, cfg.java.port);
    if s.listen_fd < 0 {
        logging::err("java", "failed to bind Java TCP listener");
        return false;
    }
    var msg: u8[>..] = [];
    format(msg, "Java Edition TCP listening on ", cfg.java.bind, ":", cfg.java.port);
    logging::info("java", msg);
    return true;
}

// `stop(s: Server&)` lives in `protocol.java.poll` (same `java_proto` namespace) so it can
// clear fd-keyed encryption, pending-pack, and chunk-pacing tables without circular imports.

const SLP_JSON_CTRL_LIMIT: u8 = 0x20;

fn append_slp_json_escaped(src: const u8[:], out: u8[>..]&) {
    let hex = "0123456789abcdef";
    for i in src.len {
        let ch = src[i];
        if ch == '"' {
            out.append("\\\"");
        } else if ch == '\\' {
            out.append("\\\\");
        } else if ch == '\n' {
            out.append("\\n");
        } else if ch == '\r' {
            out.append("\\r");
        } else if ch == '\t' {
            out.append("\\t");
        } else if ch < SLP_JSON_CTRL_LIMIT {
            out.append("\\u00");
            out.push(hex[(ch >> 4) & 0x0F]);
            out.push(hex[ch & 0x0F]);
        } else {
            out.push(ch);
        }
    }
}

fn build_slp_json(s: Server&, online: i32, out: u8[>..]&) {
    out.clear();
    let cur = version::current();
    let safe_max = if s.max_p < 0 { 0 } else { s.max_p };
    let safe_online = if online < 0 { 0 } else { online };
    var esc_builds: u8[>..] = [];
    var esc_motd:   u8[>..] = [];
    append_slp_json_escaped(cur.java_builds, esc_builds);
    append_slp_json_escaped(s.motd, esc_motd);
    format(out, "{\"version\":{\"name\":\"LivingWorld ", esc_builds, "\",\"protocol\":", cur.java_protocol, "},\"players\":{\"max\":", safe_max, ",\"online\":", safe_online, "},\"description\":{\"text\":\"", esc_motd, "\"}}");
}
