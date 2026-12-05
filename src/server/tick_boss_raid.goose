// Server-loop Boss (Ender Dragon / Wither), Raid BossBar (Java 9 / Bedrock 0x4A),
// Pillager Patrol, Wandering Trader, and Village Iron Golem spawner wiring (S5 ICRs).
namespace server;

import std;
import math;
import world.world;
import command.command;
import entity.player;
import entity.mob;
import entity.mob.golem;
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

const BOSS_COLOR_PURPLE:    i32 = 5;
const BOSS_OVERLAY_NONE:    i32 = 0;
const BOSS_FLAG_DARK_SKY:   u8  = 0x01;
const BOSS_FLAG_PLAY_MUSIC: u8  = 0x02;

const VILLAGE_GOLEM_CHECK_INTERVAL: i32 = 200;

struct BossRaidState {
    has_dragon:         bool                             = false,
    dragon:             boss::EnderDragon                = boss::EnderDragon {},
    dragon_bar_added:   bool                             = false,
    dragon_last_ratio:  f32                              = -1.0,
    has_wither:         bool                             = false,
    wither:             boss::Wither                     = boss::Wither {},
    wither_bar_added:   bool                             = false,
    wither_last_ratio:  f32                              = -1.0,
    raid_mgr:           raid::RaidManager                = raid::RaidManager {},
    raid_bar_added:     bool                             = false,
    raid_last_progress: f32                              = -1.0,
    raid_last_status:   u8                               = 0,
    patrol_spawner:     raid::PatrolSpawner              = raid::PatrolSpawner {},
    trader_spawner:     villager::WanderingTraderSpawner = villager::WanderingTraderSpawner {},
    golem_check_ticks:  i32                              = 0,
    patrols_spawned:    i32                              = 0,
    traders_spawned:    i32                              = 0,
    golems_spawned:     i32                              = 0,
    boss_bar_events:    i32                              = 0,
    rng_state:          rng                              = rng { 0x5335424F53530001 },
}

var g_boss_raid = BossRaidState {};

fn boss_bar_uuid(tag: u8) -> u8[16] {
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

fn start_ender_dragon(st: BossRaidState&, previously_killed: bool) {
    st.dragon = boss::spawn_ender_dragon(previously_killed);
    st.has_dragon = true;
    st.dragon_bar_added = false;
    st.dragon_last_ratio = -1.0;
}

fn start_wither(st: BossRaidState&, x: f64, y: f64, z: f64) {
    st.wither = boss::spawn_wither(x, y, z);
    st.has_wither = true;
    st.wither_bar_added = false;
    st.wither_last_ratio = -1.0;
}

fn start_wither_summoned(st: BossRaidState&, x: f64, y: f64, z: f64) {
    st.wither = boss::spawn_wither_summoned(x, y, z);
    st.has_wither = true;
    st.wither_bar_added = false;
    st.wither_last_ratio = -1.0;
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
    let idx = raid::try_trigger_raid_omen(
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
    );
    if idx >= 0 {
        st.raid_bar_added = false;
        st.raid_last_progress = -1.0;
        st.raid_last_status = 0;
    }
    return idx;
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

fn sync_boss_and_raid_bars(
    st:   BossRaidState&,
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
) {
    // 1. Ender Dragon boss bar (The End only)
    let dragon_uuid = boss_bar_uuid(1);
    if st.has_dragon && st.dragon.alive {
        let ratio = if st.dragon.max_health > 0.0 { st.dragon.health / st.dragon.max_health } else { 0.0 };
        if !st.dragon_bar_added {
            crossplay::broadcast_bossbar_add_dim(
                jsrv, bsrv, pmgr, world::DIM_END, dragon_uuid, BOSS_DRAGON_ACTOR_ID, "Ender Dragon", ratio,
                BOSS_COLOR_PURPLE, BOSS_OVERLAY_NONE, BOSS_FLAG_PLAY_MUSIC,
            );
            st.dragon_bar_added = true;
            st.dragon_last_ratio = ratio;
            st.boss_bar_events++;
        } else if abs(ratio - st.dragon_last_ratio) > 0.001 {
            crossplay::broadcast_bossbar_update_health_dim(
                jsrv, bsrv, pmgr, world::DIM_END, dragon_uuid, BOSS_DRAGON_ACTOR_ID, "Ender Dragon", ratio,
                BOSS_COLOR_PURPLE, BOSS_OVERLAY_NONE,
            );
            st.dragon_last_ratio = ratio;
            st.boss_bar_events++;
        }
    } else if st.dragon_bar_added {
        crossplay::broadcast_bossbar_remove_dim(jsrv, bsrv, pmgr, world::DIM_END, dragon_uuid, BOSS_DRAGON_ACTOR_ID);
        st.dragon_bar_added = false;
        st.dragon_last_ratio = -1.0;
        st.has_dragon = false;
        st.boss_bar_events++;
    }

    // 2. Wither boss bar
    let wither_uuid = boss_bar_uuid(2);
    if st.has_wither && st.wither.alive {
        let ratio = if st.wither.max_health > 0.0 { st.wither.health / st.wither.max_health } else { 0.0 };
        if !st.wither_bar_added {
            crossplay::broadcast_bossbar_add(
                jsrv, bsrv, wither_uuid, BOSS_WITHER_ACTOR_ID, "Wither", ratio,
                BOSS_COLOR_PURPLE, BOSS_OVERLAY_NONE, BOSS_FLAG_DARK_SKY,
            );
            st.wither_bar_added = true;
            st.wither_last_ratio = ratio;
            st.boss_bar_events++;
        } else if abs(ratio - st.wither_last_ratio) > 0.001 {
            crossplay::broadcast_bossbar_update_health(
                jsrv, bsrv, wither_uuid, BOSS_WITHER_ACTOR_ID, "Wither", ratio,
                BOSS_COLOR_PURPLE, BOSS_OVERLAY_NONE,
            );
            st.wither_last_ratio = ratio;
            st.boss_bar_events++;
        }
    } else if st.wither_bar_added {
        crossplay::broadcast_bossbar_remove(jsrv, bsrv, wither_uuid, BOSS_WITHER_ACTOR_ID);
        st.wither_bar_added = false;
        st.wither_last_ratio = -1.0;
        st.has_wither = false;
        st.boss_bar_events++;
    }

    // 3. Active Raid boss bar (raid::raid_boss_bar -> Java 9 / Bedrock 0x4A)
    let raid_uuid = boss_bar_uuid(3);
    var active_ridx: i64 = -1;
    for i in st.raid_mgr.raids.len {
        if st.raid_mgr.raids[i].active {
            active_ridx = i;
            break;
        }
    }
    if active_ridx >= 0 {
        let bb = raid::raid_boss_bar(st.raid_mgr.raids[active_ridx]);
        let scode = raid_status_code(st.raid_mgr.raids[active_ridx].status);
        if !st.raid_bar_added {
            crossplay::broadcast_bossbar_add(
                jsrv, bsrv, raid_uuid, BOSS_RAID_ACTOR_ID, bb.title_key, bb.progress,
                bb.color, bb.overlay, 0,
            );
            st.raid_bar_added = true;
            st.raid_last_progress = bb.progress;
            st.raid_last_status = scode;
            st.boss_bar_events++;
        } else if abs(bb.progress - st.raid_last_progress) > 0.001 || scode != st.raid_last_status {
            crossplay::broadcast_bossbar_update_health(
                jsrv, bsrv, raid_uuid, BOSS_RAID_ACTOR_ID, bb.title_key, bb.progress,
                bb.color, bb.overlay,
            );
            st.raid_last_progress = bb.progress;
            st.raid_last_status = scode;
            st.boss_bar_events++;
        }
    } else if st.raid_bar_added {
        crossplay::broadcast_bossbar_remove(jsrv, bsrv, raid_uuid, BOSS_RAID_ACTOR_ID);
        st.raid_bar_added = false;
        st.raid_last_progress = -1.0;
        st.raid_last_status = 0;
        st.boss_bar_events++;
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
    let has_active_boss = (st.has_dragon && st.dragon.alive) || (st.has_wither && st.wither.alive);
    let run_spawners = has_online && rt.cfg.world.spawn_mobs;
    let need_bars = st.has_dragon || st.dragon_bar_added || st.has_wither || st.wither_bar_added || st.raid_bar_added || st.raid_mgr.raids.len > 0;
    let need_villagers = mobs.mobs.len > 0 && (!command::g_gamerules.disable_raids || st.raid_mgr.raids.len > 0 || run_spawners);
    if !has_active_boss && !need_bars && !run_spawners && !need_villagers && st.raid_mgr.raids.len == 0 {
        return;
    }

    // Locate first online player (for boss targeting & world spawners) and count alive villagers.
    var has_target = false;
    var tx: f64 = 0.0;
    var ty: f64 = 64.0;
    var tz: f64 = 0.0;
    if has_active_boss || run_spawners {
        for &p in players.players {
            if p.online && p.alive {
                has_target = true;
                tx = p.x;
                ty = p.y;
                tz = p.z;
                break;
            }
        }
    }

    var villager_cnt: i32 = 0;
    var vdim:         i32 = world::DIM_OVERWORLD;
    var vx:           f64 = 0.0;
    var vy:           f64 = 64.0;
    var vz:           f64 = 0.0;
    if need_villagers {
        for &m in mobs.mobs {
            if m.alive && m.species == mob::MOB_VILLAGER {
                if villager_cnt == 0 {
                    vdim = m.dim;
                    vx = m.x;
                    vy = m.y;
                    vz = m.z;
                }
                villager_cnt++;
            }
        }
    }

    // 1. Tick Ender Dragon & Wither bosses.
    if st.has_dragon && st.dragon.alive {
        let _ = boss::tick_dragon(st.dragon, tx, ty, tz, has_target, st.rng_state);
    }
    if st.has_wither && st.wither.alive {
        let _, _, exploded = boss::tick_wither(st.wither, tx, ty, tz, has_target, false, st.rng_state);
        if exploded {
            // Wave 99: replace world::DIM_OVERWORLD with st.wither.dim once boss::Wither.dim lands.
            crossplay::broadcast_explosion_dim(
                java_srv, rt.bedrock_srv, players, world::DIM_OVERWORLD,
                st.wither.x, st.wither.y, st.wither.z, boss::WITHER_SPAWN_EXPLOSION_POWER,
            );
        }
    }

    // 2. Trigger & tick village raids when players carry Raid Omen near villagers.
    if !command::g_gamerules.disable_raids && villager_cnt > 0 {
        for &p in players.players {
            if !p.online || !p.alive { continue; }
            let omen_amp = player::effect_amplifier(p, player::EFFECT_RAID_OMEN);
            if omen_amp >= 0 {
                let ridx = raid::try_trigger_raid_omen(
                    st.raid_mgr,
                    p.entity_id,
                    p.x, p.y, p.z,
                    (omen_amp + 1) as u8,
                    vx, vy, vz,
                    villager_cnt,
                    w.difficulty as u8,
                );
                if ridx >= 0 {
                    let _ = player::remove_effect(p, player::EFFECT_RAID_OMEN);
                }
            }
        }
    }
    for &r in st.raid_mgr.raids {
        if r.active {
            raid::tick_raid(r, villager_cnt);
        }
    }

    // 3. Sync Boss & Raid boss bars to Java (9) & Bedrock (0x4A).
    if need_bars && (has_online || st.dragon_bar_added || st.wither_bar_added || st.raid_bar_added) {
        sync_boss_and_raid_bars(st, java_srv, rt.bedrock_srv, players);
    }

    // 4. Periodic world spawners (Pillager Patrols, Wandering Trader, Village Iron Golems).
    if has_online && rt.cfg.world.spawn_mobs && has_target {
        let pat, spawned_pat = raid::try_spawn_patrol(
            st.patrol_spawner,
            w.daytime,
            w.difficulty as u8,
            1.0,
            villager_cnt > 0,
            command::g_gamerules.do_patrol_spawning,
            tx, ty, tz,
            st.rng_state,
        );
        if spawned_pat {
            for pm in pat.members {
                let _ = mob::spawn_by_name(mobs, "pillager", pm.x, pm.y, pm.z);
            }
            st.patrols_spawned++;
        }

        if command::g_gamerules.do_trader_spawning {
            if villager::tick_wandering_trader_spawner(st.trader_spawner, st.rng_state) {
                let _ = mob::spawn_by_name(mobs, "wandering_trader", tx + 8.0, ty, tz + 8.0);
                st.traders_spawned++;
            }
        }

        st.golem_check_ticks++;
        if st.golem_check_ticks >= VILLAGE_GOLEM_CHECK_INTERVAL {
            st.golem_check_ticks = 0;
            if villager_cnt >= mob::IRON_GOLEM_MIN_VILLAGERS {
                let gid = mob::try_spawn_village_iron_golem_dim(mobs, w, vdim, vx, vy, vz, villager_cnt, true, true, st.rng_state);
                if gid >= 0 {
                    st.golems_spawned++;
                }
            }
        }
    }
}
