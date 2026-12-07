// Vanilla 26.3 Village Raid & Pillager Patrol engine: Raid Omen trigger near village,
// difficulty-scaled wave counts (Easy=3, Normal=5, Hard=7 + bonus wave), raider wave
// composition (pillager, vindicator, witch, ravager, evoker), raid boss bar, Hero of
// the Village (48000 ticks, discount, exact 26.3 gift tables), and pillager patrols.
namespace raid;

import std;
import math;

const VILLAGE_RAID_RADIUS:        f64 = 64.0;
const VILLAGE_RAID_RADIUS_SQ:     f64 = 4096.0;
const RAID_OMEN_TICKS:            i32 = 600;   // 30 seconds
const WAVE_PREP_TICKS:            i32 = 300;   // 15 seconds between waves
const RAID_MAX_DURATION_TICKS:    i32 = 48000; // 40 minutes
const HERO_EFFECT_DURATION_TICKS: i32 = 48000;
const MAX_RAIDS:                  i32 = 8;
const MAX_RAIDERS_PER_WAVE:       i32 = 32;
const MAX_HERO_PLAYERS:           i32 = 16;

// Java BossEvent constants for Raid Boss Bar (Red=2, Notched 10=2).
const BOSS_BAR_COLOR_RED:          u8 = 2;
const BOSS_BAR_OVERLAY_NOTCHED_10: u8 = 2;

// Vanilla Pillager Patrol constants (5 in-game days initial cooldown = 120000 ticks).
const PATROL_INITIAL_DELAY_TICKS: i64 = 120000;
const PATROL_BASE_INTERVAL_TICKS: i64 = 12000;
const PATROL_INTERVAL_JITTER:     i32 = 1200;
const PATROL_SPAWN_CHANCE_DENOM:  i32 = 5; // 20%
const MAX_PATROL_MEMBERS:         i32 = 5;
const OMINOUS_BANNER_LAYER_COUNT: u8  = 8;

const DIFFICULTY_PEACEFUL: u8 = 0;
const DIFFICULTY_EASY:     u8 = 1;
const DIFFICULTY_NORMAL:   u8 = 2;
const DIFFICULTY_HARD:     u8 = 3;

enum RaidStatus {
    Inactive,
    OmenCountdown,
    Ongoing,
    Victory,
    Defeat,
    Expired,
}

enum RaiderKind {
    Pillager,
    Vindicator,
    Witch,
    Ravager,
    Evoker,
}

struct WaveCounts {
    pillagers:   u8 = 0,
    vindicators: u8 = 0,
    witches:     u8 = 0,
    ravagers:    u8 = 0,
    evokers:     u8 = 0,
}

struct Raider {
    id:     i64        = 0,
    kind:   RaiderKind = RaiderKind.Pillager,
    hp:     f32        = 24.0,
    max_hp: f32        = 24.0,
    alive:  bool       = true,
    wave:   u8         = 1,
    dim:    i32        = 0,
}

struct Raid {
    active:              bool         = false,
    status:              RaidStatus   = RaidStatus.Inactive,
    difficulty:          u8           = DIFFICULTY_NORMAL,
    omen_level:          u8           = 1,
    center_x:            f64          = 0.0,
    center_y:            f64          = 64.0,
    center_z:            f64          = 0.0,
    omen_ticks_left:     i32          = 0,
    wave_prep_ticks:     i32          = 0,
    elapsed_ticks:       i32          = 0,
    current_wave:        u8           = 0,
    base_waves:          u8           = 0,
    total_waves:         u8           = 0,
    next_raider_id:      i64          = 1,
    raiders:             Raider[..32] = [],
    heroes:              i64[..16]    = [],
    hero_awarded:        bool         = false,
    hero_level:          u8           = 0,
    hero_duration_ticks: i32          = 0,
    dim:                 i32          = 0,
}

struct RaidManager {
    raids: Raid[..8] = [],
}

fn base_waves_for_difficulty(difficulty: u8) -> u8 {
    if difficulty == DIFFICULTY_EASY { return 3; }
    if difficulty == DIFFICULTY_NORMAL { return 5; }
    if difficulty == DIFFICULTY_HARD { return 7; }
    return 0;
}

fn total_waves_for(difficulty: u8, omen_level: u8) -> u8 {
    let base = base_waves_for_difficulty(difficulty);
    if base == 0 || omen_level == 0 { return 0; }
    if omen_level > 1 { return base + 1; }
    return base;
}

fn raider_max_hp(kind: RaiderKind) -> f32 {
    return match kind {
        Pillager => 24.0,
        Vindicator => 24.0,
        Witch => 26.0,
        Ravager => 100.0,
        Evoker => 24.0,
    };
}

fn raider_kind_name(kind: RaiderKind) -> const u8[:] {
    return match kind {
        Pillager => "pillager",
        Vindicator => "vindicator",
        Witch => "witch",
        Ravager => "ravager",
        Evoker => "evoker",
    };
}

// Vanilla Java wave composition across waves 1..7 plus optional bonus wave.
fn wave_composition(wave: u8, is_bonus: bool, difficulty: u8) -> WaveCounts {
    if difficulty < DIFFICULTY_EASY || difficulty > DIFFICULTY_HARD {
        return WaveCounts {};
    }
    if is_bonus {
        // Vanilla Raid.getDefaultNumSpawns repeats final base wave (Easy=3, Normal=5, Hard=7) + bonus spawns.
        if difficulty == DIFFICULTY_EASY {
            return WaveCounts { pillagers: 3, vindicators: 1, witches: 0, ravagers: 1, evokers: 0 };
        }
        if difficulty == DIFFICULTY_NORMAL {
            return WaveCounts { pillagers: 4, vindicators: 4, witches: 1, ravagers: 1, evokers: 1 };
        }
        return WaveCounts { pillagers: 3, vindicators: 5, witches: 1, ravagers: 2, evokers: 2 };
    }
    if wave == 0 || wave > 7 {
        return WaveCounts {};
    }
    if wave == 1 {
        let p: u8 = if difficulty == DIFFICULTY_EASY { 3 } else { 4 };
        return WaveCounts { pillagers: p };
    }
    if wave == 2 {
        return WaveCounts { pillagers: 3, vindicators: 2 };
    }
    if wave == 3 {
        return WaveCounts { pillagers: 3, ravagers: 1 };
    }
    if wave == 4 {
        return WaveCounts { pillagers: 4, vindicators: 1, witches: 3 };
    }
    if wave == 5 {
        return WaveCounts { pillagers: 4, vindicators: 4, ravagers: 1, evokers: 1 };
    }
    if wave == 6 {
        return WaveCounts { pillagers: 4, vindicators: 2, evokers: 1 };
    }
    return WaveCounts { pillagers: 2, vindicators: 5, witches: 1, ravagers: 2, evokers: 2 };
}

fn wave_total_count(wc: WaveCounts) -> i32 {
    return (wc.pillagers as i32) + wc.vindicators + wc.witches + wc.ravagers + wc.evokers;
}

fn add_hero_participant(r: Raid&, player_id: i64) {
    if player_id <= 0 { return; }
    for h in r.heroes {
        if h == player_id { return; }
    }
    if r.heroes.len < MAX_HERO_PLAYERS {
        r.heroes.push(player_id);
    }
}

fn push_raiders(r: Raid&, kind: RaiderKind, count: u8, wave: u8) {
    let hp = raider_max_hp(kind);
    for _ in count {
        if r.raiders.len >= MAX_RAIDERS_PER_WAVE { return; }
        if r.next_raider_id <= 0 {
            r.next_raider_id = 1;
        }
        let rid = r.next_raider_id;
        r.next_raider_id++;
        r.raiders.push(Raider {
            id:     rid,
            kind:   kind,
            hp:     hp,
            max_hp: hp,
            alive:  true,
            wave:   wave,
            dim:    r.dim,
        });
    }
}

fn spawn_next_wave(r: Raid&) -> bool {
    if r.current_wave >= r.total_waves {
        return false;
    }
    let diff_base = base_waves_for_difficulty(r.difficulty);
    if diff_base == 0 {
        return false;
    }
    let next_wave: u8 = r.current_wave + 1;
    let max_waves: u8 = diff_base + 1;
    if next_wave > max_waves {
        return false;
    }
    let base_w = if r.base_waves > 0 { r.base_waves } else { diff_base };
    let is_bonus = next_wave > base_w;
    let wc = wave_composition(next_wave, is_bonus, r.difficulty);
    if wave_total_count(wc) <= 0 {
        return false;
    }
    r.current_wave = next_wave;
    r.raiders.clear();
    push_raiders(r, RaiderKind.Pillager, wc.pillagers, r.current_wave);
    push_raiders(r, RaiderKind.Vindicator, wc.vindicators, r.current_wave);
    push_raiders(r, RaiderKind.Witch, wc.witches, r.current_wave);
    push_raiders(r, RaiderKind.Ravager, wc.ravagers, r.current_wave);
    push_raiders(r, RaiderKind.Evoker, wc.evokers, r.current_wave);
    r.wave_prep_ticks = 0;
    return true;
}

fn alive_raiders_count(r: Raid&) -> i32 {
    var c: i32 = 0;
    for m in r.raiders {
        if m.alive { c++; }
    }
    return c;
}

fn boss_bar_progress(r: Raid&) -> f32 {
    var cur:     f32 = 0.0;
    var max_sum: f32 = 0.0;
    for m in r.raiders {
        if is_finite(m.max_hp) && m.max_hp > 0.0 {
            max_sum += m.max_hp;
            if m.alive && is_finite(m.hp) && m.hp > 0.0 {
                let clamped_hp = if m.hp > m.max_hp { m.max_hp } else { m.hp };
                cur += clamped_hp;
            }
        }
    }
    if !is_finite(max_sum) || !(max_sum > 0.0) { return 0.0; }
    let ratio = cur / max_sum;
    if !is_finite(ratio) || !(ratio > 0.0) { return 0.0; }
    if ratio > 1.0 { return 1.0; }
    return ratio;
}

fn try_trigger_raid_omen_dim(
    mgr:             RaidManager&,
    player_id:       i64,
    px:              f64,
    py:              f64,
    pz:              f64,
    bad_omen_level:  u8,
    village_x:       f64,
    village_y:       f64,
    village_z:       f64,
    villagers_alive: i32,
    difficulty:      u8,
    player_dim:      i32,
    village_dim:     i32,
) -> i32 {
    let _ = player_id;
    if difficulty < DIFFICULTY_EASY || difficulty > DIFFICULTY_HARD || bad_omen_level == 0 || villagers_alive <= 0 {
        return -1;
    }
    if player_dim != village_dim {
        return -1;
    }
    if !is_finite(px) || !is_finite(py) || !is_finite(pz) || !is_finite(village_x) || !is_finite(village_y) || !is_finite(village_z) {
        return -1;
    }
    let dx = px - village_x;
    let dy = py - village_y;
    let dz = pz - village_z;
    let d2 = dx * dx + dy * dy + dz * dz;
    if !(d2 <= VILLAGE_RAID_RADIUS_SQ) {
        return -1;
    }
    let clamped_omen: u8 = if bad_omen_level > 5 { 5 } else { bad_omen_level };
    let base_w = base_waves_for_difficulty(difficulty);
    let total_w = total_waves_for(difficulty, clamped_omen);
    if base_w == 0 || total_w == 0 {
        return -1;
    }

    // Merge/upgrade an existing active raid in the same village & dimension instead of stacking.
    for i in mgr.raids.len {
        if !mgr.raids[i].active || mgr.raids[i].dim != village_dim {
            continue;
        }
        if mgr.raids[i].status != RaidStatus.OmenCountdown && mgr.raids[i].status != RaidStatus.Ongoing {
            continue;
        }
        let rdx = mgr.raids[i].center_x - village_x;
        let rdy = mgr.raids[i].center_y - village_y;
        let rdz = mgr.raids[i].center_z - village_z;
        let rd2 = rdx * rdx + rdy * rdy + rdz * rdz;
        if rd2 <= VILLAGE_RAID_RADIUS_SQ {
            let cur_omen:  u8 = if mgr.raids[i].omen_level > 5 { 5 } else { mgr.raids[i].omen_level };
            let next_omen: u8 = if cur_omen + clamped_omen > 5 { 5 } else { cur_omen + clamped_omen };
            if next_omen != mgr.raids[i].omen_level {
                mgr.raids[i].omen_level = next_omen;
                if mgr.raids[i].base_waves == 0 {
                    mgr.raids[i].base_waves = base_waves_for_difficulty(mgr.raids[i].difficulty);
                }
                let upgraded_total = total_waves_for(mgr.raids[i].difficulty, next_omen);
                if upgraded_total > mgr.raids[i].total_waves {
                    mgr.raids[i].total_waves = upgraded_total;
                }
            }
            return i as i32;
        }
    }

    var raid_obj = Raid {
        active:          true,
        status:          RaidStatus.OmenCountdown,
        difficulty:      difficulty,
        omen_level:      clamped_omen,
        center_x:        village_x,
        center_y:        village_y,
        center_z:        village_z,
        omen_ticks_left: RAID_OMEN_TICKS,
        current_wave:    0,
        base_waves:      base_w,
        total_waves:     total_w,
        dim:             village_dim,
    };

    // Reuse an inactive slot if available.
    for i in mgr.raids.len {
        if !mgr.raids[i].active {
            mgr.raids[i] = raid_obj;
            return i as i32;
        }
    }
    if mgr.raids.len >= MAX_RAIDS {
        return -1;
    }
    let idx = mgr.raids.len as i32;
    mgr.raids.push(raid_obj);
    return idx;
}

fn try_trigger_raid_omen(
    mgr:             RaidManager&,
    player_id:       i64,
    px:              f64,
    py:              f64,
    pz:              f64,
    bad_omen_level:  u8,
    village_x:       f64,
    village_y:       f64,
    village_z:       f64,
    villagers_alive: i32,
    difficulty:      u8,
) -> i32 {
    return try_trigger_raid_omen_dim(
        mgr,
        player_id,
        px,
        py,
        pz,
        bad_omen_level,
        village_x,
        village_y,
        village_z,
        villagers_alive,
        difficulty,
        0,
        0,
    );
}

fn damage_raider(r: Raid&, raider_idx: i32, attacker_player_id: i64, amount: f32) -> bool {
    if !r.active || r.status != RaidStatus.Ongoing || !is_finite(amount) || !(amount > 0.0) {
        return false;
    }
    if raider_idx < 0 || raider_idx >= r.raiders.len {
        return false;
    }
    if !r.raiders[raider_idx].alive {
        return false;
    }
    r.raiders[raider_idx].hp -= amount;
    if !(r.raiders[raider_idx].hp > 0.0) {
        r.raiders[raider_idx].hp = 0.0;
        r.raiders[raider_idx].alive = false;
        add_hero_participant(r, attacker_player_id);
        return true;
    }
    return false;
}

fn rdcr_award_victory(r: Raid&) {
    r.status = RaidStatus.Victory;
    r.active = false;
    r.hero_awarded = true;
    var h_lvl = r.omen_level;
    if h_lvl < 1 { h_lvl = 1; }
    if h_lvl > 5 { h_lvl = 5; }
    r.hero_level = h_lvl;
    r.hero_duration_ticks = HERO_EFFECT_DURATION_TICKS;
}

fn tick_raid(r: Raid&, villagers_alive: i32) {
    if !r.active { return; }
    if r.status != RaidStatus.OmenCountdown && r.status != RaidStatus.Ongoing {
        r.active = false;
        return;
    }
    if r.total_waves == 0 || r.difficulty < DIFFICULTY_EASY || r.difficulty > DIFFICULTY_HARD {
        r.status = RaidStatus.Expired;
        r.active = false;
        return;
    }
    // Village lost -> immediate defeat.
    if villagers_alive <= 0 {
        r.status = RaidStatus.Defeat;
        r.active = false;
        return;
    }
    if r.status == RaidStatus.OmenCountdown {
        if r.omen_ticks_left > RAID_OMEN_TICKS {
            r.omen_ticks_left = RAID_OMEN_TICKS;
        }
        if r.omen_ticks_left > 0 {
            r.omen_ticks_left--;
        }
        if r.omen_ticks_left <= 0 {
            r.omen_ticks_left = 0;
            r.status = RaidStatus.Ongoing;
            if !spawn_next_wave(r) {
                r.status = RaidStatus.Expired;
                r.active = false;
            }
        }
        return;
    }

    // Ongoing raid: grant victory before timeout if all waves are already cleared.
    let alive = alive_raiders_count(r);
    if alive == 0 && r.current_wave > 0 && r.current_wave >= r.total_waves {
        rdcr_award_victory(r);
        return;
    }

    if r.elapsed_ticks < 0 {
        r.elapsed_ticks = 0;
    }
    if r.elapsed_ticks >= RAID_MAX_DURATION_TICKS - 1 {
        r.elapsed_ticks = RAID_MAX_DURATION_TICKS;
        r.status = RaidStatus.Expired;
        r.active = false;
        return;
    }
    r.elapsed_ticks++;

    if alive == 0 {
        if r.wave_prep_ticks <= 0 {
            r.wave_prep_ticks = WAVE_PREP_TICKS;
        } else {
            if r.wave_prep_ticks > WAVE_PREP_TICKS {
                r.wave_prep_ticks = WAVE_PREP_TICKS;
            }
            r.wave_prep_ticks--;
            if r.wave_prep_ticks == 0 {
                if !spawn_next_wave(r) {
                    if r.current_wave > 0 && r.current_wave >= r.total_waves {
                        rdcr_award_victory(r);
                    } else {
                        r.status = RaidStatus.Expired;
                        r.active = false;
                    }
                }
            }
        }
    } else if r.wave_prep_ticks != 0 {
        r.wave_prep_ticks = 0;
    }
}

fn is_hero_of_village(r: Raid&, player_id: i64) -> bool {
    if !r.hero_awarded || player_id <= 0 { return false; }
    for h in r.heroes {
        if h == player_id { return true; }
    }
    return false;
}
