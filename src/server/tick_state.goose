// LivingWorld Server Runtime State, tick budget constants, and reusable per-tick scratch buffers.
namespace server;

import std;
import core.config;
import core.version;
import world.world;
import world.fire;
import world.randomticks;
import world.interact;
import world.crack;
import entity.falling;
import entity.mob;
import entity.combat_sim;
import entity.player;
import entity.player.persistence;
import protocol.bedrock;
import plugin.plugin;

const TICK_INTERVAL_NS:            i64 = 50000000; // 20 Hz = 50 ms
const RANDOM_TICK_BUDGET_NS:       i64 = 20000000; // skip random ticks if tick work already exceeds 20 ms
const MAINTENANCE_BUDGET_NS:       i64 = 25000000; // defer non-critical maintenance if tick work > 25 ms
const WORLD_LIGHT_PRESSURE_NS:     i64 = 8000000;  // halve light budget when pre-world work >= 8 ms
const MSPT_SAMPLE_WINDOW:          i64 = 10;       // rolling tick window for work MSPT average
const TENTHS_MS_NS:                i64 = 100000;   // 0.1 ms in nanoseconds
const TICKS_PER_SECOND:            i64 = 20;
const DEFAULT_LIGHT_BUDGET:        i32 = 2;
const PRESSURE_LIGHT_BUDGET:       i32 = 1;
const OVERLOAD_LIGHT_BUDGET:       i32 = 0;
const DEFAULT_SCHED_BUDGET:        i32 = 256;
const OVERLOAD_SCHED_BUDGET:       i32 = 64;
const DEATH_POOF_TICKS:            i32 = 20;
const MOB_SYNC_PERIOD_TICKS:       i64 = 2;
const MOB_SPAWN_PERIOD_TICKS:      i64 = 5;
const MOB_SPAWN_PHASE:             i64 = 1;
const CREATURE_SPAWN_PERIOD_TICKS: i64 = 400; // Vanilla 26.3 persistent CREATURE (passive) spawn cadence (20 s)
const FURNACE_SYNC_PERIOD:         i64 = 5;
const FURNACE_SYNC_PHASE:          i64 = 3;
const TIME_SYNC_PERIOD_TICKS:      i64 = 20;
const IDLE_WORLDGEN_PHASE:         i64 = 10;
const IDLE_WORLDGEN_RELEASE_NS:    i64 = 3000000000; // 3 s idle threshold for SteelMC release
const CHUNK_EVICT_PERIOD_TICKS:    i64 = 200;
const CHUNK_EVICT_PHASE:           i64 = 107;
const CHUNK_EVICT_KEEP_MARGIN:     i32 = 2;
const AUTOSAVE_MAX_CHUNKS_TICK:    i64 = 4;
const AUTOSAVE_MAX_PLAYERS_TICK:   i64 = 4;
const AUTOSAVE_BUDGET_NS:          i64 = 4000000; // 4 ms per tick incremental autosave budget
const EVICT_MAX_CHUNKS_TICK:       i64 = 4;
const EVICT_BUDGET_NS:             i64 = 4000000; // 4 ms per tick incremental eviction budget
const BEDROCK_IDLE_POLL_PERIOD:    i64 = 4;       // poll idle Bedrock UDP/NetherNet at 5 Hz when 0 peers connected

var g_cracks = crack::Tracker {};
var g_falling = falling::Store {};
var g_rt_drops:        randomticks::LeafDrop[>..]       = [];
var g_rt_centers:      randomticks::PlayerChunk[>..<]   = [];
var g_detonated:       mob::QueuedExplosion[>..]        = [];
var g_due_fire:        world::ScheduledTick[>..]        = [];
var g_fire_players:    fire::PlayerPos[>..]             = [];
var g_ignited_tnt:     fire::IgnitedTnt[>..]            = [];
var g_anvil_impacts:   falling::AnvilImpact[>..]        = [];
var g_tnt_expls:       combat_sim::ExplosionResult[>..] = [];
var g_dripleaf_events: interact::DripleafEvent[>..]     = [];
var g_prev_hp:         f32[>..<]                        = [];
var g_prev_food:       i32[>..<]                        = [];
var g_host_acts:       plugin::HostAction[>..]          = [];
var g_cmd_line:        u8[>..]                          = [];
var g_save_dir:        u8[>..]                          = [];
var g_save_msg:        u8[>..]                          = [];

struct Runtime {
    cfg:                    config::Config        = config::Config {},
    bedrock_srv:            bedrock_proto::Server = bedrock_proto::Server {},
    started:                bool                  = false,
    stopped:                bool                  = false,
    use_tui:                bool                  = false,
    bench_metrics:          bool                  = false,
    bench_profile:          bool                  = false,
    profile_ns:             i64[6]                = [0; 6],
    ticks_executed:         i64                   = 0,
    last_tick_work_ns:      i64                   = 0,
    tick_work_accum_ns:     i64                   = 0,
    tick_work_samples:      i64                   = 0,
    mspt_work_x10:          i64                   = 0, // work-only MSPT in tenths of ms (excludes sleep)
    peak_tick_work_ns:      i64                   = 0,
    evict_pending:          bool                  = false,
    autosave_pending:       bool                  = false,
    autosave_saved_acc:     i64                   = 0,
    autosave_player_cursor: i64                   = 0,
    last_online_count:      i32                   = 0,
}

fn record_tick_work(rt: Runtime&, work_ns: i64) {
    let clamped = if work_ns < 0 { 0 } else { work_ns };
    rt.last_tick_work_ns = clamped;
    if clamped > rt.peak_tick_work_ns {
        rt.peak_tick_work_ns = clamped;
    }
    rt.tick_work_accum_ns += clamped;
    rt.tick_work_samples++;
    if rt.tick_work_samples >= MSPT_SAMPLE_WINDOW {
        rt.mspt_work_x10 = (rt.tick_work_accum_ns / rt.tick_work_samples) / TENTHS_MS_NS;
        rt.tick_work_accum_ns = 0;
        rt.tick_work_samples = 0;
    } else if rt.ticks_executed <= 1 {
        rt.mspt_work_x10 = clamped / TENTHS_MS_NS;
    }
}

fn current_mspt_x10(rt: Runtime&) -> i64 {
    return rt.mspt_work_x10;
}

// Vanilla 26.3 runs persistent CREATURE (passive) mob spawning every 400 ticks (20 s),
// separate from the faster hostile mob spawn cadence (`MOB_SPAWN_PERIOD_TICKS`).
fn is_creature_spawn_tick(world_age: i64) -> bool {
    return world_age >= 0 && (world_age % CREATURE_SPAWN_PERIOD_TICKS) == 0;
}

// True exactly once per 400-tick Vanilla CREATURE spawn window when sampled on the
// staggered `MOB_SPAWN_PERIOD_TICKS` cadence (400 % 5 == 0, independent of `MOB_SPAWN_PHASE`).
fn should_spawn_creatures_in_window(world_age: i64) -> bool {
    return world_age >= 0 && (world_age % CREATURE_SPAWN_PERIOD_TICKS) < MOB_SPAWN_PERIOD_TICKS;
}

fn count_online_players(players: player::Manager&) -> i32 {
    var count: i32 = 0;
    for &p in players.players {
        if p.online { count++; }
    }
    return count;
}

fn scan_player_presence(players: player::Manager&) -> i32, bool, bool {
    var count: i32 = 0;
    var has_bedrock = false;
    var has_combat = false;
    for &p in players.players {
        if p.online {
            count++;
            if p.edition == version::Edition.Bedrock {
                has_bedrock = true;
            }
            if p.pending_kb || p.pending_hurt || p.pending_crit || p.pending_shield_block {
                has_combat = true;
            }
        }
    }
    return count, has_bedrock, has_combat;
}

fn save_all_players(rt: Runtime&, players: player::Manager&) {
    if !rt.cfg.world.persistence { return; }
    if count_online_players(players) == 0 { return; }
    g_save_dir.clear();
    format(g_save_dir, rt.cfg.world.directory, "/playerdata");
    for &p in players.players {
        if p.online && p.username.len > 0 {
            let _ = player_persistence::save_player_by_uuid(g_save_dir, p);
        }
    }
}

// Persists up to `max_players` online players within `budget_ns` per tick,
// resuming from `rt.autosave_player_cursor` and resetting it to 0 when finished.
fn save_players_budgeted(rt: Runtime&, players: player::Manager&, max_players: i64, budget_ns: i64) -> i64, bool {
    if !rt.cfg.world.persistence {
        rt.autosave_player_cursor = 0;
        return 0, false;
    }
    if rt.autosave_player_cursor < 0 {
        rt.autosave_player_cursor = 0;
    }
    if rt.autosave_player_cursor >= players.players.len {
        rt.autosave_player_cursor = 0;
        return 0, false;
    }
    let start_ns = clock_ns();
    var attempted: i64 = 0;
    var saved:     i64 = 0;
    var dir_ready = false;
    while rt.autosave_player_cursor < players.players.len {
        let idx = rt.autosave_player_cursor;
        if !players.players[idx].online || players.players[idx].username.len == 0 {
            rt.autosave_player_cursor++;
            continue;
        }
        if attempted >= max_players || (attempted > 0 && (clock_ns() - start_ns) >= budget_ns) {
            return saved, true;
        }
        if !dir_ready {
            g_save_dir.clear();
            format(g_save_dir, rt.cfg.world.directory, "/playerdata");
            dir_ready = true;
        }
        if player_persistence::save_player_by_uuid(g_save_dir, players.players[idx]) {
            saved++;
        }
        attempted++;
        rt.autosave_player_cursor++;
    }
    rt.autosave_player_cursor = 0;
    return saved, false;
}
