// Server-loop Boss (Ender Dragon / Wither), Raid BossBar (Java 9 / Bedrock 0x4A),
// Pillager Patrol, Wandering Trader, and Village Iron Golem spawner wiring (S5 ICRs).
namespace server;

import std;
import math;
import world.world;
import world.terrain;
import world.worldgen.end;
import gameplay.blocks;
import gameplay.combat;
import command.command;
import entity.player;
import entity.mob;
import entity.mob.golem;
import entity.combat_sim;
import entity.boss;
import entity.raid;
import entity.villager;
import protocol.java;
import protocol.bedrock;
import protocol.crossplay;
import server.tick_state;

const BOSS_DRAGON_ACTOR_ID: i64 = 90001;
const BOSS_WITHER_ACTOR_ID: i64 = 90002;
const BOSS_RAID_ACTOR_ID:   i64 = 90003;

const BOSS_DRAGON_UUID: u8[16] = [0x4C, 0x57, 0x42, 1, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1];
const BOSS_WITHER_UUID: u8[16] = [0x4C, 0x57, 0x42, 2, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 2];
const BOSS_RAID_UUID:   u8[16] = [0x4C, 0x57, 0x42, 3, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 3];

const BOSS_COLOR_PINK:      i32 = 0;
const BOSS_COLOR_PURPLE:    i32 = 5;
const BOSS_OVERLAY_NONE:    i32 = 0;
const BOSS_FLAG_DARK_SKY:   u8  = 0x01;
const BOSS_FLAG_PLAY_MUSIC: u8  = 0x02;
const BOSS_FLAG_CREATE_FOG: u8  = 0x04;
const BOSS_FLAG_DRAGON:     u8  = 0x06; // PLAY_MUSIC | CREATE_WORLD_FOG (Vanilla EnderDragonFight)

const VILLAGE_GOLEM_CHECK_INTERVAL: i32 = 200;

struct BossRaidState {
    has_dragon:             bool                             = false,
    dragon:                 boss::EnderDragon                = boss::EnderDragon {},
    dragon_bar_added:       bool                             = false,
    dragon_last_ratio:      f32                              = -1.0,
    has_wither:             bool                             = false,
    wither:                 boss::Wither                     = boss::Wither {},
    wither_bar_added:       bool                             = false,
    wither_last_ratio:      f32                              = -1.0,
    raid_mgr:               raid::RaidManager                = raid::RaidManager {},
    raid_bar_added:         bool                             = false,
    raid_last_progress:     f32                              = -1.0,
    raid_last_status:       u8                               = 0,
    patrol_spawner:         raid::PatrolSpawner              = raid::PatrolSpawner {},
    trader_spawner:         villager::WanderingTraderSpawner = villager::WanderingTraderSpawner {},
    golem_check_ticks:      i32                              = 0,
    patrols_spawned:        i32                              = 0,
    traders_spawned:        i32                              = 0,
    golems_spawned:         i32                              = 0,
    boss_bar_events:        i32                              = 0,
    rng_state:              rng                              = rng { 0x5335424F53530001 },
    last_dragon_dim:        i32                              = 1,
    last_wither_dim:        i32                              = 0,
    last_raid_dim:          i32                              = 0,
    dragon_portal_y_synced: bool                             = false,
    dragon_portal_seed:     i64                              = 0,
    exit_portal_ignited:    bool                             = false,
}

var g_boss_raid = BossRaidState {};

fn boss_bar_uuid(tag: u8) -> u8[16] {
    if tag == 1 { return BOSS_DRAGON_UUID; }
    if tag == 2 { return BOSS_WITHER_UUID; }
    if tag == 3 { return BOSS_RAID_UUID; }
    var u: u8[16] = [0; 16];
    u[0] = 0x4C; // 'L'
    u[1] = 0x57; // 'W'
    u[2] = 0x42; // 'B'
    u[3] = tag;
    u[6] = 0x40; // UUID v4 marker
    u[8] = 0x80; // RFC 4122 variant
    u[15] = tag;
    return u;
}

fn dim_slot(dim: i32) -> i64 {
    if dim == world::DIM_OVERWORLD { return 0; }
    if dim == world::DIM_NETHER { return 1; }
    if dim == world::DIM_END { return 2; }
    return -1;
}

fn tbr_finite_pos(x: f64, y: f64, z: f64) -> bool {
    return is_finite(x) && is_finite(y) && is_finite(z);
}

fn tbr_clamp_difficulty_u8(diff: i32) -> u8 {
    if diff <= 0 { return 0; }
    if diff >= 3 { return 3; }
    return diff as u8;
}

fn tbr_inc_i32(v: i32&) {
    if v < 2147483647 {
        v++;
    }
}

fn tbr_floor_coord_i32(v: f64, lo: f64, hi: f64) -> bool, i32 {
    if !is_finite(v) || v < lo || v > hi {
        return false, 0;
    }
    return true, floor(v) as i32;
}

fn start_ender_dragon_dim(st: BossRaidState&, previously_killed: bool, dim: i32) {
    st.dragon = boss::spawn_ender_dragon_dim(previously_killed, dim);
    st.has_dragon = true;
    st.dragon_last_ratio = -1.0;
    st.dragon_portal_y_synced = false;
    st.dragon_portal_seed = 0;
}

fn start_ender_dragon(st: BossRaidState&, previously_killed: bool) {
    start_ender_dragon_dim(st, previously_killed, world::DIM_END);
}

fn sync_dragon_exit_portal_y(st: BossRaidState&, seed: i64) -> i32 {
    let py = terrain::end_exit_podium_y(seed);
    boss::set_exit_portal_y(st.dragon, py);
    st.dragon_portal_y_synced = true;
    st.dragon_portal_seed = seed;
    return py;
}

fn start_ender_dragon_for_world(st: BossRaidState&, w: world::World&, previously_killed: bool, dim: i32) {
    start_ender_dragon_dim(st, previously_killed, dim);
    if dim == world::DIM_END {
        let py = sync_dragon_exit_portal_y(st, w.seed);
        let spawn_y: f64 = py + boss::DRAGON_SPAWN_Y_OFFSET;
        st.dragon.y = spawn_y;
    }
}

// Stamps Vanilla Java 26.3 EndPodiumFeature blocks around (0, podium_y, 0) via world::set_block_dim
// so all modified blocks (20 inner end_portal basin blocks around the central bedrock pillar,
// rim/base bedrock, and cardinal wall_torches) are recorded in w.block_changes for client broadcast.
fn stamp_end_exit_podium(w: world::World&, dim: i32, podium_y: i32, active: bool) {
    if dim != world::DIM_END || podium_y < -64 || podium_y > 320 {
        return;
    }
    let blk_end_portal = blocks::id_by_name("minecraft:end_portal");
    let blk_wt_n = terrain::state_or_fallback("minecraft:wall_torch[facing=north]", blocks::TORCH);
    let blk_wt_s = terrain::state_or_fallback("minecraft:wall_torch[facing=south]", blocks::TORCH);
    let blk_wt_w = terrain::state_or_fallback("minecraft:wall_torch[facing=west]", blocks::TORCH);
    let blk_wt_e = terrain::state_or_fallback("minecraft:wall_torch[facing=east]", blocks::TORCH);
    var dz: i32 = -4;
    while dz <= 4 {
        var dx: i32 = -4;
        while dx <= 4 {
            if dx * dx + dz * dz <= 12 {
                let wx = boss::EXIT_PORTAL_X + dx;
                let wz = boss::EXIT_PORTAL_Z + dz;
                var dy: i32 = -1;
                while dy <= 32 {
                    let wy = podium_y + dy;
                    if wy >= 0 && wy <= 255 {
                        let is_torch = dy == 2 && ((dx == 0 && (dz == -1 || dz == 1)) || (dz == 0 && (dx == -1 || dx == 1)));
                        if !is_torch {
                            let pblk = worldgen::end_podium_block_at(dx, dy, dz, active, blk_end_portal);
                            if pblk >= 0 && pblk <= 65535 {
                                world::set_block_dim(w, dim, wx, wy, wz, pblk as u16);
                            }
                        }
                    }
                    dy++;
                }
            }
            dx++;
        }
        dz++;
    }
    // Restore the 4 cardinal wall torches after the central bedrock pillar (dy = 0..3) is in place.
    let torch_y = podium_y + 2;
    if torch_y >= 0 && torch_y <= 255 {
        world::set_block_dim(w, dim, boss::EXIT_PORTAL_X, torch_y, boss::EXIT_PORTAL_Z - 1, blk_wt_n);
        world::set_block_dim(w, dim, boss::EXIT_PORTAL_X, torch_y, boss::EXIT_PORTAL_Z + 1, blk_wt_s);
        world::set_block_dim(w, dim, boss::EXIT_PORTAL_X - 1, torch_y, boss::EXIT_PORTAL_Z, blk_wt_w);
        world::set_block_dim(w, dim, boss::EXIT_PORTAL_X + 1, torch_y, boss::EXIT_PORTAL_Z, blk_wt_e);
    }
}

fn flush_podium_block_changes(
    rt:       Runtime&,
    w:        world::World&,
    players:  player::Manager&,
    java_srv: java_proto::Server&,
) {
    if w.block_changes.len > 0 && (java_srv.conns.len > 0 || rt.bedrock_srv.peers.len > 0) {
        crossplay::broadcast_block_changes_dim(java_srv, rt.bedrock_srv, players, w.block_changes);
        w.block_changes.clear();
    }
}

// Respawns the Ender Dragon when 4 End Crystals are placed on the exit podium and extinguishes
// the exit portal basin back to inactive AIR, recording block changes in w.block_changes.
fn try_respawn_ender_dragon(st: BossRaidState&, w: world::World&, portal_crystals: i32) -> bool {
    if !boss::respawn_ender_dragon_dim(st.dragon, portal_crystals, world::DIM_END) {
        return false;
    }
    let py = sync_dragon_exit_portal_y(st, w.seed);
    let spawn_y: f64 = py + boss::DRAGON_SPAWN_Y_OFFSET;
    st.dragon.y = spawn_y;
    st.has_dragon = true;
    st.dragon_last_ratio = -1.0;
    st.exit_portal_ignited = false;
    stamp_end_exit_podium(w, world::DIM_END, py, false);
    return true;
}

fn start_wither_dim(st: BossRaidState&, x: f64, y: f64, z: f64, dim: i32) {
    st.wither = boss::spawn_wither_edition_dim(x, y, z, combat::is_bedrock_mechanics(), dim);
    st.has_wither = true;
    st.wither_last_ratio = -1.0;
}

fn start_wither(st: BossRaidState&, x: f64, y: f64, z: f64) {
    start_wither_dim(st, x, y, z, world::DIM_OVERWORLD);
}

fn start_wither_summoned_dim(st: BossRaidState&, x: f64, y: f64, z: f64, dim: i32) {
    st.wither = boss::spawn_wither_summoned_dim(x, y, z, dim);
    if combat::is_bedrock_mechanics() {
        st.wither.max_health = boss::WITHER_BEDROCK_MAX_HP;
        st.wither.health = boss::WITHER_BEDROCK_MAX_HP;
    }
    st.has_wither = true;
    st.wither_last_ratio = -1.0;
}

fn start_wither_summoned(st: BossRaidState&, x: f64, y: f64, z: f64) {
    start_wither_summoned_dim(st, x, y, z, world::DIM_OVERWORLD);
}

fn start_village_raid_dim(
    st:              BossRaidState&,
    player_id:       i64,
    px:              f64,
    py:              f64,
    pz:              f64,
    omen_level:      u8,
    villagers_alive: i32,
    difficulty:      u8,
    dim:             i32,
) -> i32 {
    let idx = raid::try_trigger_raid_omen_dim(
        st.raid_mgr,
        player_id,
        px,
        py,
        pz,
        omen_level,
        px,
        py,
        pz,
        villagers_alive,
        difficulty,
        dim,
        dim,
    );
    if idx >= 0 {
        st.raid_last_progress = -1.0;
        st.raid_last_status = 0;
    }
    return idx;
}

fn start_village_raid(
    st:              BossRaidState&,
    player_id:       i64,
    px:              f64,
    py:              f64,
    pz:              f64,
    omen_level:      u8,
    villagers_alive: i32,
    difficulty:      u8,
) -> i32 {
    return start_village_raid_dim(
        st,
        player_id,
        px,
        py,
        pz,
        omen_level,
        villagers_alive,
        difficulty,
        world::DIM_OVERWORLD,
    );
}

fn raid_status_code(st: raid::RaidStatus) -> u8 {
    return match st {
        Inactive => 0,
        OmenCountdown => 1,
        Ongoing => 2,
        Victory => 3,
        Defeat => 4,
        Expired => 5,
    };
}

fn tbr_raid_title_code(st: raid::RaidStatus, raiders_remaining: i32) -> u8 {
    let base = raid_status_code(st);
    if base == 2 && raiders_remaining > 0 && raiders_remaining <= 2 {
        return 6;
    }
    return base;
}

fn clamp_unit_ratio(v: f32) -> f32 {
    if !is_finite(v) || v <= 0.0 { return 0.0; }
    if v >= 1.0 { return 1.0; }
    return v;
}

fn safe_boss_ratio(health: f32, max_health: f32) -> f32 {
    if !is_finite(health) || !is_finite(max_health) || max_health <= 0.0 { return 0.0; }
    return clamp_unit_ratio(health / max_health);
}

// Vanilla Java 26.3 WitherBoss.customServerAiStep: during spawn invulnerability (220 -> 0),
// boss bar fills linearly 0.0 -> 1.0 via `1.0 - invuln_ticks / 220.0`, then tracks health/max_health.
fn wither_boss_ratio(w: boss::Wither&) -> f32 {
    if w.invuln_ticks > 0 && boss::WITHER_INVULN_TICKS > 0 {
        let rem:   f32 = w.invuln_ticks;
        let total: f32 = boss::WITHER_INVULN_TICKS;
        return clamp_unit_ratio(1.0 - (rem / total));
    }
    return safe_boss_ratio(w.health, w.max_health);
}

fn sync_boss_and_raid_bars(
    st:   BossRaidState&,
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
) {
    if !st.has_dragon && !st.dragon_bar_added
        && !st.has_wither && !st.wither_bar_added
        && !st.raid_bar_added && st.raid_mgr.raids.len == 0 {
        return;
    }

    // 1. Ender Dragon boss bar (per-dimension)
    if st.has_dragon && st.dragon.alive {
        let ddim = st.dragon.dim;
        let ratio = safe_boss_ratio(st.dragon.health, st.dragon.max_health);
        if !st.dragon_bar_added {
            crossplay::broadcast_bossbar_add_dim(
                jsrv, bsrv, pmgr, ddim, BOSS_DRAGON_UUID, BOSS_DRAGON_ACTOR_ID, "Ender Dragon", ratio,
                BOSS_COLOR_PINK, BOSS_OVERLAY_NONE, BOSS_FLAG_DRAGON,
            );
            st.dragon_bar_added = true;
            st.dragon_last_ratio = ratio;
            st.last_dragon_dim = ddim;
            tbr_inc_i32(st.boss_bar_events);
        } else if ddim != st.last_dragon_dim {
            crossplay::broadcast_bossbar_remove_dim(jsrv, bsrv, pmgr, st.last_dragon_dim, BOSS_DRAGON_UUID, BOSS_DRAGON_ACTOR_ID);
            tbr_inc_i32(st.boss_bar_events);
            crossplay::broadcast_bossbar_add_dim(
                jsrv, bsrv, pmgr, ddim, BOSS_DRAGON_UUID, BOSS_DRAGON_ACTOR_ID, "Ender Dragon", ratio,
                BOSS_COLOR_PINK, BOSS_OVERLAY_NONE, BOSS_FLAG_DRAGON,
            );
            st.dragon_last_ratio = ratio;
            st.last_dragon_dim = ddim;
            tbr_inc_i32(st.boss_bar_events);
        } else if abs(ratio - st.dragon_last_ratio) > 0.001 {
            crossplay::broadcast_bossbar_update_health_dim(
                jsrv, bsrv, pmgr, ddim, BOSS_DRAGON_UUID, BOSS_DRAGON_ACTOR_ID, "Ender Dragon", ratio,
                BOSS_COLOR_PINK, BOSS_OVERLAY_NONE,
            );
            st.dragon_last_ratio = ratio;
            tbr_inc_i32(st.boss_bar_events);
        }
    } else if st.dragon_bar_added {
        crossplay::broadcast_bossbar_remove_dim(jsrv, bsrv, pmgr, st.last_dragon_dim, BOSS_DRAGON_UUID, BOSS_DRAGON_ACTOR_ID);
        st.dragon_bar_added = false;
        st.dragon_last_ratio = -1.0;
        st.has_dragon = false;
        tbr_inc_i32(st.boss_bar_events);
    } else {
        st.has_dragon = false;
    }

    // 2. Wither boss bar (per-dimension)
    if st.has_wither && st.wither.alive {
        let wdim = st.wither.dim;
        let ratio = wither_boss_ratio(st.wither);
        if !st.wither_bar_added {
            crossplay::broadcast_bossbar_add_dim(
                jsrv, bsrv, pmgr, wdim, BOSS_WITHER_UUID, BOSS_WITHER_ACTOR_ID, "Wither", ratio,
                BOSS_COLOR_PURPLE, BOSS_OVERLAY_NONE, BOSS_FLAG_DARK_SKY,
            );
            st.wither_bar_added = true;
            st.wither_last_ratio = ratio;
            st.last_wither_dim = wdim;
            tbr_inc_i32(st.boss_bar_events);
        } else if wdim != st.last_wither_dim {
            crossplay::broadcast_bossbar_remove_dim(jsrv, bsrv, pmgr, st.last_wither_dim, BOSS_WITHER_UUID, BOSS_WITHER_ACTOR_ID);
            tbr_inc_i32(st.boss_bar_events);
            crossplay::broadcast_bossbar_add_dim(
                jsrv, bsrv, pmgr, wdim, BOSS_WITHER_UUID, BOSS_WITHER_ACTOR_ID, "Wither", ratio,
                BOSS_COLOR_PURPLE, BOSS_OVERLAY_NONE, BOSS_FLAG_DARK_SKY,
            );
            st.wither_last_ratio = ratio;
            st.last_wither_dim = wdim;
            tbr_inc_i32(st.boss_bar_events);
        } else if abs(ratio - st.wither_last_ratio) > 0.001 {
            crossplay::broadcast_bossbar_update_health_dim(
                jsrv, bsrv, pmgr, wdim, BOSS_WITHER_UUID, BOSS_WITHER_ACTOR_ID, "Wither", ratio,
                BOSS_COLOR_PURPLE, BOSS_OVERLAY_NONE,
            );
            st.wither_last_ratio = ratio;
            tbr_inc_i32(st.boss_bar_events);
        }
    } else if st.wither_bar_added {
        crossplay::broadcast_bossbar_remove_dim(jsrv, bsrv, pmgr, st.last_wither_dim, BOSS_WITHER_UUID, BOSS_WITHER_ACTOR_ID);
        st.wither_bar_added = false;
        st.wither_last_ratio = -1.0;
        st.has_wither = false;
        tbr_inc_i32(st.boss_bar_events);
    } else {
        st.has_wither = false;
    }

    // 3. Active Raid boss bar (raid::raid_boss_bar -> Java 9 / Bedrock 0x4A, per-dimension)
    var active_ridx: i64 = -1;
    for i in st.raid_mgr.raids.len {
        if st.raid_mgr.raids[i].active {
            active_ridx = i;
            break;
        }
    }
    if active_ridx >= 0 {
        let bb = raid::raid_boss_bar(st.raid_mgr.raids[active_ridx]);
        let rprog = clamp_unit_ratio(bb.progress);
        let scode = tbr_raid_title_code(st.raid_mgr.raids[active_ridx].status, bb.raiders_remaining);
        if !st.raid_bar_added {
            crossplay::broadcast_bossbar_add_dim(
                jsrv, bsrv, pmgr, bb.dim, BOSS_RAID_UUID, BOSS_RAID_ACTOR_ID, bb.title_key, rprog,
                bb.color, bb.overlay, 0,
            );
            st.raid_bar_added = true;
            st.raid_last_progress = rprog;
            st.raid_last_status = scode;
            st.last_raid_dim = bb.dim;
            tbr_inc_i32(st.boss_bar_events);
        } else if bb.dim != st.last_raid_dim {
            crossplay::broadcast_bossbar_remove_dim(jsrv, bsrv, pmgr, st.last_raid_dim, BOSS_RAID_UUID, BOSS_RAID_ACTOR_ID);
            tbr_inc_i32(st.boss_bar_events);
            crossplay::broadcast_bossbar_add_dim(
                jsrv, bsrv, pmgr, bb.dim, BOSS_RAID_UUID, BOSS_RAID_ACTOR_ID, bb.title_key, rprog,
                bb.color, bb.overlay, 0,
            );
            st.raid_last_progress = rprog;
            st.raid_last_status = scode;
            st.last_raid_dim = bb.dim;
            tbr_inc_i32(st.boss_bar_events);
        } else {
            if abs(rprog - st.raid_last_progress) > 0.001 {
                crossplay::broadcast_bossbar_update_health_dim(
                    jsrv, bsrv, pmgr, bb.dim, BOSS_RAID_UUID, BOSS_RAID_ACTOR_ID, bb.title_key, rprog,
                    bb.color, bb.overlay,
                );
                st.raid_last_progress = rprog;
                tbr_inc_i32(st.boss_bar_events);
            }
            if scode != st.raid_last_status {
                crossplay::broadcast_bossbar_update_title_dim(
                    jsrv, bsrv, pmgr, bb.dim, BOSS_RAID_UUID, BOSS_RAID_ACTOR_ID, bb.title_key,
                );
                st.raid_last_status = scode;
                tbr_inc_i32(st.boss_bar_events);
            }
        }
    } else if st.raid_bar_added {
        crossplay::broadcast_bossbar_remove_dim(jsrv, bsrv, pmgr, st.last_raid_dim, BOSS_RAID_UUID, BOSS_RAID_ACTOR_ID);
        st.raid_bar_added = false;
        st.raid_last_progress = -1.0;
        st.raid_last_status = 0;
        tbr_inc_i32(st.boss_bar_events);
    }
}

fn find_target_player_in_dim(players: player::Manager&, dim: i32) -> bool, f64, f64, f64 {
    for &p in players.players {
        if p.online && p.alive && p.dim == dim && tbr_finite_pos(p.x, p.y, p.z) {
            return true, p.x, p.y, p.z;
        }
    }
    return false, 0.0, 64.0, 0.0;
}

fn count_villagers_in_dim(mobs: mob::Store&, dim: i32) -> i32, f64, f64, f64 {
    var cnt: i32 = 0;
    var has_pos = false;
    var vx: f64 = 0.0;
    var vy: f64 = 64.0;
    var vz: f64 = 0.0;
    for &m in mobs.mobs {
        if m.alive && m.species == mob::MOB_VILLAGER && m.dim == dim {
            if !has_pos && tbr_finite_pos(m.x, m.y, m.z) {
                vx = m.x;
                vy = m.y;
                vz = m.z;
                has_pos = true;
            }
            cnt++;
        }
    }
    return cnt, vx, vy, vz;
}

// Finds a Vanilla 26.3 village iron golem spawn cluster in `dim` (Overworld only; requires >=3
// panicked villagers or >=5 gossiping villagers clustered within 10 blocks of a bed/hostile).
fn find_village_golem_cluster_dim(
    mobs: mob::Store&,
    w:    world::World&,
    dim:  i32,
) -> i32, f64, f64, f64, bool, bool {
    if dim != world::DIM_OVERWORLD {
        return 0, 0.0, 0.0, 0.0, false, false;
    }
    for i in mobs.mobs.len {
        let anchor .= mobs.mobs[i];
        if !anchor.alive || anchor.dim != dim || anchor.species != mob::MOB_VILLAGER { continue; }
        let ok_ax, ax_i = tbr_floor_coord_i32(anchor.x, -30000000.0, 30000000.0);
        let ok_ay, ay_i = tbr_floor_coord_i32(anchor.y, -64.0, 320.0);
        let ok_az, az_i = tbr_floor_coord_i32(anchor.z, -30000000.0, 30000000.0);
        if !ok_ax || !ok_ay || !ok_az { continue; }
        var cluster_cnt: i32 = 0;
        var has_panic = false;
        for j in mobs.mobs.len {
            let m .= mobs.mobs[j];
            if !m.alive || m.dim != dim || !tbr_finite_pos(m.x, m.y, m.z) { continue; }
            let dx = m.x - anchor.x;
            let dy = m.y - anchor.y;
            let dz = m.z - anchor.z;
            let d2 = dx * dx + dy * dy + dz * dz;
            if m.species == mob::MOB_VILLAGER && d2 <= 100.0 {
                cluster_cnt++;
            } else if (m.kind == mob::MobKind.Zombie || m.kind == mob::MobKind.Skeleton) && d2 <= 64.0 {
                has_panic = true;
            }
        }
        let gossip_ok = cluster_cnt >= 5;
        let panic_ok = has_panic && cluster_cnt >= mob::IRON_GOLEM_MIN_VILLAGERS;
        if !panic_ok && !gossip_ok { continue; }
        // Require a nearby bed within +/-4 blocks horizontally and +/-2 vertically as sleep evidence.
        var has_bed = false;
        var bname: u8[>..] = [];
        let bx0 = ax_i - 4;
        let by0 = ay_i - 1;
        let bz0 = az_i - 4;
        var by = by0;
        while by <= by0 + 2 && !has_bed {
            if by >= -64 && by <= 319 {
                var bz = bz0;
                while bz <= bz0 + 8 && !has_bed {
                    var bx = bx0;
                    while bx <= bx0 + 8 {
                        let bid = world::get_block_dim(w, dim, bx, by, bz);
                        if bid != blocks::AIR {
                            bname.clear();
                            blocks::append_name(bid, bname);
                            if bname.len >= 4 && bname[bname.len - 4..] == "_bed" {
                                has_bed = true;
                                break;
                            }
                        }
                        bx++;
                    }
                    bz++;
                }
            }
            by++;
        }
        if has_bed {
            return cluster_cnt, anchor.x, anchor.y, anchor.z, true, (panic_ok || gossip_ok);
        }
    }
    return 0, 0.0, 0.0, 0.0, false, false;
}

fn try_spawn_village_golem_in_dim(
    st:      BossRaidState&,
    w:       world::World&,
    players: player::Manager&,
    mobs:    mob::Store&,
    dim:     i32,
) {
    let has_p, _, _, _ = find_target_player_in_dim(players, dim);
    if !has_p {
        return;
    }
    let vcnt, vx, vy, vz, slept, panic_or_gossip = find_village_golem_cluster_dim(mobs, w, dim);
    if vcnt >= mob::IRON_GOLEM_MIN_VILLAGERS && slept && panic_or_gossip {
        let gid = mob::try_spawn_village_iron_golem_dim(mobs, w, dim, vx, vy, vz, vcnt, slept, panic_or_gossip, st.rng_state);
        if gid >= 0 {
            tbr_inc_i32(st.golems_spawned);
        }
    }
}

fn tick_boss_raid_and_spawners(
    st:         BossRaidState&,
    rt:         Runtime&,
    w:          world::World&,
    players:    player::Manager&,
    mobs:       mob::Store&,
    java_srv:   java_proto::Server&,
    has_online: bool,
) {
    var has_active_boss = (st.has_dragon && st.dragon.alive) || (st.has_wither && st.wither.alive);
    var has_active_raid = false;
    for &r in st.raid_mgr.raids {
        if r.active {
            has_active_raid = true;
            break;
        }
    }
    let pending_dragon_respawn = java_proto::has_pending_end_dragon_respawn();
    let run_spawners = has_online && rt.cfg.world.spawn_mobs;
    var need_bars = st.has_dragon || st.dragon_bar_added || st.has_wither || st.wither_bar_added || st.raid_bar_added || has_active_raid;
    let check_raid_omen = has_online && !command::g_gamerules.disable_raids && mobs.mobs.len > 0;
    if !has_active_boss && !has_active_raid && !need_bars && !run_spawners && !check_raid_omen && !pending_dragon_respawn {
        return;
    }

    if pending_dragon_respawn && (!st.has_dragon || !st.dragon.alive) {
        let crystals = java_proto::consume_pending_end_dragon_respawn(w.seed);
        if crystals > 0 && try_respawn_ender_dragon(st, w, crystals) {
            flush_podium_block_changes(rt, w, players, java_srv);
            has_active_boss = true;
            need_bars = true;
        }
    }

    // Single collapsed pass over players.players: per-dimension first alive target + Raid Omen presence.
    var has_target = false;
    var has_raid_omen_player = false;
    var dim_has_player: bool[3] = [false; 3];
    var dim_px:         f64[3]  = [0.0; 3];
    var dim_py:         f64[3]  = [64.0, 64.0, 64.0];
    var dim_pz:         f64[3]  = [0.0; 3];
    if has_active_boss || run_spawners || check_raid_omen {
        for &p in players.players {
            if !p.online || !p.alive { continue; }
            if tbr_finite_pos(p.x, p.y, p.z) {
                has_target = true;
                let ds = dim_slot(p.dim);
                if ds >= 0 && !dim_has_player[ds] {
                    dim_has_player[ds] = true;
                    dim_px[ds] = p.x;
                    dim_py[ds] = p.y;
                    dim_pz[ds] = p.z;
                }
            }
            if check_raid_omen && !has_raid_omen_player {
                if player::effect_amplifier(p, player::EFFECT_RAID_OMEN) >= 0 {
                    has_raid_omen_player = true;
                }
            }
        }
    }

    let patrol_due = run_spawners
        && dim_has_player[0]
        && command::g_gamerules.do_patrol_spawning
        && w.difficulty >= 1
        && w.difficulty <= 3
        && w.daytime >= raid::PATROL_INITIAL_DELAY_TICKS
        && (st.patrol_spawner.next_tick <= 0 || w.daytime >= st.patrol_spawner.next_tick);
    let golem_due = run_spawners && has_target && (st.golem_check_ticks + 1 >= VILLAGE_GOLEM_CHECK_INTERVAL);

    // Single collapsed pass over mobs.mobs ONLY when a raid, Raid Omen player, due patrol, or golem check needs villager counts.
    var villager_cnt: i32     = 0;
    var dim_vcnt:     i32[3]  = [0; 3];
    var dim_vpos:     bool[3] = [false; 3];
    var dim_vx:       f64[3]  = [0.0; 3];
    var dim_vy:       f64[3]  = [64.0, 64.0, 64.0];
    var dim_vz:       f64[3]  = [0.0; 3];
    if mobs.mobs.len > 0 && (has_raid_omen_player || has_active_raid || patrol_due || golem_due) {
        for &m in mobs.mobs {
            if m.alive && m.species == mob::MOB_VILLAGER {
                villager_cnt++;
                let ds = dim_slot(m.dim);
                if ds >= 0 {
                    if !dim_vpos[ds] && tbr_finite_pos(m.x, m.y, m.z) {
                        dim_vx[ds] = m.x;
                        dim_vy[ds] = m.y;
                        dim_vz[ds] = m.z;
                        dim_vpos[ds] = true;
                    }
                    dim_vcnt[ds]++;
                }
            }
        }
    }

    // 1. Tick Ender Dragon & Wither bosses (dimension-scoped targeting, projectiles, exit portal & death podium egg).
    if st.has_dragon && st.dragon.alive {
        if st.dragon.dim == world::DIM_END && (!st.dragon_portal_y_synced || st.dragon_portal_seed != w.seed) {
            let _ = sync_dragon_exit_portal_y(st, w.seed);
        }
        if st.dragon.dim == world::DIM_END && st.exit_portal_ignited && !st.dragon.exit_portal_open && st.dragon.previously_killed {
            stamp_end_exit_podium(w, st.dragon.dim, st.dragon.exit_portal_y, false);
            st.exit_portal_ignited = false;
            flush_podium_block_changes(rt, w, players, java_srv);
        }
        var d_has_tgt = false;
        var dtx: f64 = 0.0;
        var dty: f64 = 64.0;
        var dtz: f64 = 0.0;
        let d_ds = dim_slot(st.dragon.dim);
        if d_ds >= 0 {
            d_has_tgt = dim_has_player[d_ds];
            dtx = dim_px[d_ds];
            dty = dim_py[d_ds];
            dtz = dim_pz[d_ds];
        } else {
            let found, fx, fy, fz = find_target_player_in_dim(players, st.dragon.dim);
            d_has_tgt = found;
            dtx = fx;
            dty = fy;
            dtz = fz;
        }
        let fired_fb = boss::tick_dragon_dim(st.dragon, dtx, dty, dtz, d_has_tgt, st.rng_state, st.dragon.dim);
        if fired_fb && d_has_tgt && tbr_finite_pos(st.dragon.x, st.dragon.y, st.dragon.z) {
            let fdx = dtx - st.dragon.x;
            let fdy = (dty + 1.0) - st.dragon.y;
            let fdz = dtz - st.dragon.z;
            let flen = sqrt(fdx * fdx + fdy * fdy + fdz * fdz);
            if is_finite(flen) && flen > 0.001 {
                let spd = 1.0 / flen;
                let _ = combat_sim::spawn_projectile_kind_dim(
                    combat_sim::g_projectiles,
                    BOSS_DRAGON_ACTOR_ID as i32,
                    true,
                    combat_sim::PROJ_FIREBALL,
                    st.dragon.x, st.dragon.y, st.dragon.z,
                    fdx * spd, fdy * spd, fdz * spd,
                    6.0, 0.0,
                    player::EFFECT_NONE, 0, 0,
                    st.dragon.dim,
                );
            }
        }
        if !st.dragon.alive && st.dragon.exit_portal_open && st.dragon.dim == world::DIM_END {
            stamp_end_exit_podium(w, st.dragon.dim, st.dragon.exit_portal_y, true);
            st.exit_portal_ignited = true;
            if st.dragon.dragon_egg_spawned {
                world::set_block_dim(
                    w, st.dragon.dim,
                    st.dragon.dragon_egg_x, st.dragon.dragon_egg_y, st.dragon.dragon_egg_z,
                    blocks::DRAGON_EGG,
                );
            }
            flush_podium_block_changes(rt, w, players, java_srv);
        }
    }
    if st.has_wither && st.wither.alive {
        var w_has_tgt = false;
        var wtx: f64 = 0.0;
        var wty: f64 = 64.0;
        var wtz: f64 = 0.0;
        let w_ds = dim_slot(st.wither.dim);
        if w_ds >= 0 {
            w_has_tgt = dim_has_player[w_ds];
            wtx = dim_px[w_ds];
            wty = dim_py[w_ds];
            wtz = dim_pz[w_ds];
        } else {
            let found, fx, fy, fz = find_target_player_in_dim(players, st.wither.dim);
            w_has_tgt = found;
            wtx = fx;
            wty = fy;
            wtz = fz;
        }
        let sk, fired_skull, exploded = boss::tick_wither_dim(st.wither, wtx, wty, wtz, w_has_tgt, false, st.rng_state, st.wither.dim);
        if fired_skull && tbr_finite_pos(sk.x, sk.y, sk.z) && tbr_finite_pos(sk.dx, sk.dy, sk.dz) {
            let eff_ticks = boss::wither_skull_effect_ticks(w.difficulty);
            let eff_id = if eff_ticks > 0 { player::EFFECT_WITHER } else { player::EFFECT_NONE };
            let eff_amp: u8 = if eff_ticks > 0 { 1 } else { 0 };
            let _ = combat_sim::spawn_projectile_kind_dim(
                combat_sim::g_projectiles,
                BOSS_WITHER_ACTOR_ID as i32,
                true,
                combat_sim::PROJ_FIREBALL,
                sk.x, sk.y, sk.z,
                sk.dx, sk.dy, sk.dz,
                sk.damage, sk.blast_power,
                eff_id, eff_amp, eff_ticks,
                sk.dim,
            );
        }
        if exploded && tbr_finite_pos(st.wither.x, st.wither.y, st.wither.z) {
            crossplay::broadcast_explosion_dim(
                java_srv, rt.bedrock_srv, players, st.wither.dim,
                st.wither.x, st.wither.y, st.wither.z, boss::WITHER_SPAWN_EXPLOSION_POWER,
            );
        }
    }

    // 2. Trigger & tick village raids when players carry Raid Omen near villagers (per-dimension).
    let diff_u8 = tbr_clamp_difficulty_u8(w.difficulty);
    if has_raid_omen_player && villager_cnt > 0 {
        for &p in players.players {
            if !p.online || !p.alive { continue; }
            let omen_amp = player::effect_amplifier(p, player::EFFECT_RAID_OMEN);
            if omen_amp >= 0 {
                var p_vcnt: i32 = 0;
                var p_vx:   f64 = 0.0;
                var p_vy:   f64 = 64.0;
                var p_vz:   f64 = 0.0;
                let p_ds = dim_slot(p.dim);
                if p_ds >= 0 {
                    p_vcnt = dim_vcnt[p_ds];
                    p_vx = dim_vx[p_ds];
                    p_vy = dim_vy[p_ds];
                    p_vz = dim_vz[p_ds];
                } else {
                    let c, vx, vy, vz = count_villagers_in_dim(mobs, p.dim);
                    p_vcnt = c;
                    p_vx = vx;
                    p_vy = vy;
                    p_vz = vz;
                }
                if p_vcnt > 0 {
                    let omen_level: u8 = if omen_amp >= 254 { 255 } else { (omen_amp + 1) as u8 };
                    let ridx = raid::try_trigger_raid_omen_dim(
                        st.raid_mgr,
                        p.entity_id,
                        p.x, p.y, p.z,
                        omen_level,
                        p_vx, p_vy, p_vz,
                        p_vcnt,
                        diff_u8,
                        p.dim,
                        p.dim,
                    );
                    if ridx >= 0 {
                        let _ = player::remove_effect(p, player::EFFECT_RAID_OMEN);
                        has_active_raid = true;
                        need_bars = true;
                    }
                }
            }
        }
    }
    if has_active_raid {
        for &r in st.raid_mgr.raids {
            if r.active {
                var r_vcnt: i32 = 0;
                if villager_cnt > 0 {
                    let r_ds = dim_slot(r.dim);
                    if r_ds >= 0 {
                        r_vcnt = dim_vcnt[r_ds];
                    } else {
                        let cnt_dim, _, _, _ = count_villagers_in_dim(mobs, r.dim);
                        r_vcnt = cnt_dim;
                    }
                }
                raid::tick_raid(r, r_vcnt);
            }
        }
    }

    // 3. Sync Boss & Raid boss bars to Java (9) & Bedrock (0x4A).
    if need_bars && (has_online || st.dragon_bar_added || st.wither_bar_added || st.raid_bar_added) {
        sync_boss_and_raid_bars(st, java_srv, rt.bedrock_srv, players);
    }

    // 4. Periodic world spawners (Pillager Patrols, Wandering Trader, Village Iron Golems).
    if run_spawners && has_target {
        let has_ow_target = dim_has_player[0];
        let ow_tx = dim_px[0];
        let ow_ty = dim_py[0];
        let ow_tz = dim_pz[0];
        if patrol_due {
            let pat, spawned_pat = raid::try_spawn_patrol_dim(
                st.patrol_spawner,
                w.daytime,
                diff_u8,
                1.0,
                dim_vcnt[0] > 0,
                command::g_gamerules.do_patrol_spawning,
                ow_tx, ow_ty, ow_tz,
                st.rng_state,
                world::DIM_OVERWORLD,
            );
            if spawned_pat {
                var spawned_any = false;
                for pm in pat.members {
                    if mob::spawn_by_name_dim(mobs, "pillager", pm.x, pm.y, pm.z, pm.dim) >= 0 {
                        spawned_any = true;
                    }
                }
                if spawned_any {
                    tbr_inc_i32(st.patrols_spawned);
                }
            }
        }

        if has_ow_target && command::g_gamerules.do_trader_spawning {
            if villager::tick_wandering_trader_spawner(st.trader_spawner, st.rng_state) {
                if mob::spawn_by_name_dim(mobs, "wandering_trader", ow_tx + 8.0, ow_ty, ow_tz + 8.0, world::DIM_OVERWORLD) >= 0 {
                    tbr_inc_i32(st.traders_spawned);
                }
            }
        }

        st.golem_check_ticks++;
        if st.golem_check_ticks >= VILLAGE_GOLEM_CHECK_INTERVAL {
            st.golem_check_ticks = 0;
            if dim_has_player[0] && dim_vcnt[0] >= mob::IRON_GOLEM_MIN_VILLAGERS {
                let vcnt, vx, vy, vz, slept, panic_or_gossip = find_village_golem_cluster_dim(mobs, w, world::DIM_OVERWORLD);
                if vcnt >= mob::IRON_GOLEM_MIN_VILLAGERS && slept && panic_or_gossip {
                    let gid = mob::try_spawn_village_iron_golem_dim(
                        mobs, w, world::DIM_OVERWORLD, vx, vy, vz, vcnt, slept, panic_or_gossip, st.rng_state,
                    );
                    if gid >= 0 { tbr_inc_i32(st.golems_spawned); }
                }
            }
        }
    }
}
