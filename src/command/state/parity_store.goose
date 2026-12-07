// Domain state stores for Vanilla Java 26.3 parity commands
// (/forceload, /random, /stopwatch, /schedule, /datapack, /function, /waypoint,
//  /spectate, /trigger, /swing, /dialog, /posteffect, /transfer, /defaultgamemode,
//  /setidletimeout, /debug, /jfr, /publish, /unpublish).
//
// Invariants:
// - Hard-DAG compliant: imports only `std` and `command.parser` (zero `src/protocol/*` imports).
// - All stores are cleanly resettable via `reset_parity_stores()` for deterministic unit tests.
namespace command;

import std;
import command.parser.parser;

struct ForceloadChunk {
    dim: i32 = 0,
    cx:  i32 = 0,
    cz:  i32 = 0,
}

struct RandomSeqState {
    id:                 u8[..64] = "",
    state:              u64      = 0,
    include_world_seed: bool     = true,
    include_seq_id:     bool     = true,
}

struct StopwatchEntry {
    id:         u8[..64] = "",
    start_tick: i64      = 0,
}

struct ScheduleEntry {
    id:        u8[..64] = "",
    exec_tick: i64      = 0,
}

struct DatapackEntry {
    name:    u8[..64] = "",
    enabled: bool     = true,
}

struct FunctionEntry {
    id:           u8[..64]  = "",
    command_line: u8[..128] = "",
}

struct WaypointEntry {
    target: u8[..32] = "",
    color:  u8[..24] = "reset",
    style:  u8[..64] = "minecraft:default",
}

struct SpectateEntry {
    player: u8[..32] = "",
    target: u8[..32] = "",
}

struct TriggerAccess {
    player:    u8[..32] = "",
    objective: u8[..32] = "",
    enabled:   bool     = false,
}

struct SwingCmdEvent {
    target:         u8[..32] = "",
    hand:           u8[..16] = "mainhand",
    duration_ticks: i32      = 6,
    animation:      u8[..32] = "",
}

struct DialogCmdEvent {
    target: u8[..32] = "",
    dialog: u8[..96] = "",
    clear:  bool     = false,
}

struct PostEffectEntry {
    target: u8[..32] = "",
    effect: u8[..96] = "",
}

struct TransferCmdEvent {
    target: u8[..32] = "",
    host:   u8[..64] = "",
    port:   i32      = 25565,
}

root struct ParityCmdStore {
    forceloads:      ForceloadChunk[>..]   = [],
    random_seqs:     RandomSeqState[>..]   = [],
    stopwatches:     StopwatchEntry[>..]   = [],
    schedules:       ScheduleEntry[>..]    = [],
    datapacks:       DatapackEntry[>..]    = [],
    functions:       FunctionEntry[>..]    = [],
    waypoints:       WaypointEntry[>..]    = [],
    spectates:       SpectateEntry[>..]    = [],
    triggers:        TriggerAccess[>..]    = [],
    swing_events:    SwingCmdEvent[>..]    = [],
    dialog_events:   DialogCmdEvent[>..]   = [],
    post_effects:    PostEffectEntry[>..]  = [],
    transfer_events: TransferCmdEvent[>..] = [],
}

const PARST_MAX_TRIGGERS:  i64 = 4096;
const PARST_MAX_FUNCTIONS: i64 = 4096;

var g_parity_store = ParityCmdStore {};
var g_datapacks_inited:     bool = false;
var g_default_gamemode:     u8   = 0;
var g_idle_timeout_minutes: i32  = 0;
var g_debug_profiling:      bool = false;
var g_debug_start_tick:     i64  = 0;
var g_jfr_running:          bool = false;
var g_lan_published:        bool = false;
var g_lan_port:             i32  = 0;
var g_lan_allow_cmds:       bool = false;
var g_lan_gamemode:         u8   = 0;
var g_random_counter:       u64  = 0;

fn copy_p16(dst: u8[..16]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 16 { src.len } else { 16 };
    for i in n { dst.push(src[i]); }
}

fn copy_p24(dst: u8[..24]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 24 { src.len } else { 24 };
    for i in n { dst.push(src[i]); }
}

fn copy_p32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn copy_p64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn copy_p96(dst: u8[..96]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 96 { src.len } else { 96 };
    for i in n { dst.push(src[i]); }
}

fn copy_p128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 128 { src.len } else { 128 };
    for i in n { dst.push(src[i]); }
}

fn ensure_default_datapacks() {
    if g_datapacks_inited { return; }
    g_datapacks_inited = true;
    for dp in g_parity_store.datapacks {
        if eq_ci(dp.name, "vanilla") { return; }
    }
    var vp = DatapackEntry {};
    copy_p64(vp.name, "vanilla");
    vp.enabled = true;
    g_parity_store.datapacks.push(vp);
}

fn reset_parity_stores() {
    g_parity_store.forceloads.clear();
    g_parity_store.random_seqs.clear();
    g_parity_store.stopwatches.clear();
    g_parity_store.schedules.clear();
    g_parity_store.datapacks.clear();
    g_parity_store.functions.clear();
    g_parity_store.waypoints.clear();
    g_parity_store.spectates.clear();
    g_parity_store.triggers.clear();
    g_parity_store.swing_events.clear();
    g_parity_store.dialog_events.clear();
    g_parity_store.post_effects.clear();
    g_parity_store.transfer_events.clear();
    g_datapacks_inited = false;
    g_default_gamemode = 0;
    g_idle_timeout_minutes = 0;
    g_debug_profiling = false;
    g_debug_start_tick = 0;
    g_jfr_running = false;
    g_lan_published = false;
    g_lan_port = 0;
    g_lan_allow_cmds = false;
    g_lan_gamemode = 0;
    g_random_counter = 0;
}

fn parity_enable_trigger(player_name: const u8[:], objective: const u8[:]) {
    if player_name.len == 0 || objective.len == 0 { return; }
    let p_cmp: const u8[:] = if player_name.len > 32 { player_name[..32] } else { player_name };
    let o_cmp: const u8[:] = if objective.len > 32 { objective[..32] } else { objective };
    for &t in g_parity_store.triggers {
        if eq_ci(t.player, p_cmp) && eq_ci(t.objective, o_cmp) {
            t.enabled = true;
            return;
        }
    }
    if g_parity_store.triggers.len >= PARST_MAX_TRIGGERS {
        for &t in g_parity_store.triggers {
            if !t.enabled {
                copy_p32(t.player, p_cmp);
                copy_p32(t.objective, o_cmp);
                t.enabled = true;
                return;
            }
        }
        return;
    }
    var rec = TriggerAccess {};
    copy_p32(rec.player, p_cmp);
    copy_p32(rec.objective, o_cmp);
    rec.enabled = true;
    g_parity_store.triggers.push(rec);
}

fn parity_register_function(id: const u8[:], cmd_line: const u8[:]) {
    if id.len == 0 || cmd_line.len == 0 { return; }
    if g_parity_store.functions.len >= PARST_MAX_FUNCTIONS { return; }
    var rec = FunctionEntry {};
    copy_p64(rec.id, id);
    copy_p128(rec.command_line, cmd_line);
    g_parity_store.functions.push(rec);
}

fn parity_default_gamemode() -> u8 {
    return g_default_gamemode;
}

fn parity_idle_timeout_minutes() -> i32 {
    return g_idle_timeout_minutes;
}

fn parity_forceload_count(dim: i32) -> i32 {
    var cnt: i32 = 0;
    for fc in g_parity_store.forceloads {
        if fc.dim == dim && cnt < 2147483647 { cnt++; }
    }
    return cnt;
}

fn parity_is_forceloaded(dim: i32, cx: i32, cz: i32) -> bool {
    for fc in g_parity_store.forceloads {
        if fc.dim == dim && fc.cx == cx && fc.cz == cz { return true; }
    }
    return false;
}

fn parity_splitmix64(x_in: u64) -> u64 {
    var z = x_in + 11400714819323198485;
    z = (z ^ (z >> 30)) * 13787848793156543929;
    z = (z ^ (z >> 27)) * 10723151780598845931;
    return z ^ (z >> 31);
}

fn parity_hash_str64(s: const u8[:]) -> u64 {
    var h: u64 = 14695981039346656037;
    for i in s.len {
        h = (h ^ s[i]) * 1099511628211;
    }
    return h;
}
