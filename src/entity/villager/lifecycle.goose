// MB9: Villager daily schedule, gossip decay/sharing, breeding, zombie conversion & curing.
namespace villager;

import std;
import entity.villager.types;
import entity.villager.trading;

const SCHEDULE_WORK_START:   i64 = 2000;
const SCHEDULE_GATHER_START: i64 = 9000;
const SCHEDULE_WANDER_PM:    i64 = 11000;
const SCHEDULE_SLEEP_START:  i64 = 12000;
const BREED_FOOD_REQUIRED:   i32 = 12;
const BREED_COOLDOWN_TICKS:  i32 = 6000;
const CURE_MIN_TICKS:        i32 = 3600;
const CURE_MAX_TICKS:        i32 = 6000;

enum VillagerActivity {
    Wander,
    Work,
    Gather,
    Sleep,
}

// Vanilla 26.3 adult villager daily schedule (daytime = world_tick % 24000).
fn activity_for_time(time_of_day: i64, is_nitwit: bool) -> VillagerActivity {
    let t = time_of_day % TICKS_PER_DAY;
    if t >= SCHEDULE_SLEEP_START { return VillagerActivity.Sleep; }
    if t >= SCHEDULE_WANDER_PM { return VillagerActivity.Wander; }
    if t >= SCHEDULE_GATHER_START { return VillagerActivity.Gather; }
    if t >= SCHEDULE_WORK_START {
        return if is_nitwit { VillagerActivity.Wander } else { VillagerActivity.Work };
    }
    return VillagerActivity.Wander;
}

// Vanilla daily gossip decay (every 24000 ticks):
// major_positive: 0, minor_positive: -1, trading: -2, minor_negative: -20, major_negative: -10.
fn decay_gossip(v: Villager&) {
    for &g in v.gossip {
        if g.minor_positive > 0 { g.minor_positive = clamp_i32((g.minor_positive as i32) - 1, 0, 200) as u8; }
        if g.trading > 0 { g.trading = clamp_i32((g.trading as i32) - 2, 0, 25) as u8; }
        if g.minor_negative > 0 { g.minor_negative = clamp_i32((g.minor_negative as i32) - 20, 0, 200) as u8; }
        if g.major_negative > 0 { g.major_negative = clamp_i32((g.major_negative as i32) - 10, 0, 100) as u8; }
    }
}

// Vanilla villager food point values for breeding: Bread=4, Carrot/Potato/Beetroot=1.
fn villager_food_points(bread: i32, carrots: i32, potatoes: i32, beetroots: i32) -> i32 {
    return bread * 4 + carrots + potatoes + beetroots;
}

fn can_breed_villagers(food_a: i32, food_b: i32, cooldown_a: i32, cooldown_b: i32, unclaimed_beds: i32) -> bool {
    return food_a >= BREED_FOOD_REQUIRED
        && food_b >= BREED_FOOD_REQUIRED
        && cooldown_a <= 0
        && cooldown_b <= 0
        && unclaimed_beds >= 1;
}

// Vanilla zombie villager conversion probability by difficulty (Easy=0%, Normal=50%, Hard=100%).
fn zombie_convert_chance_pct(difficulty: i32) -> i32 {
    if difficulty <= 1 { return 0; }
    if difficulty == 2 { return 50; }
    return 100;
}

struct ZombieVillagerCure {
    curing:          bool       = false,
    cure_ticks_left: i32        = 0,
    curer_player_id: i64        = 0,
    saved_prof:      Profession = Profession.Unemployed,
    saved_tier:      u8         = 1,
    saved_xp:        i32        = 0,
}

// Requires Weakness effect + Golden Apple. Sets cure timer in [3600..6000] ticks.
fn start_zombie_villager_cure(z: ZombieVillagerCure&, player_id: i64, has_weakness: bool, r: rng&) -> bool {
    if z.curing || !has_weakness || player_id <= 0 { return false; }
    z.curing = true;
    z.curer_player_id = player_id;
    z.cure_ticks_left = CURE_MIN_TICKS + (r.rand_int(CURE_MAX_TICKS - CURE_MIN_TICKS + 1) as i32);
    return true;
}

// Ticks cure timer (iron bars / beds within 9x9x9 speed up by ~4% per tick).
// On completion, restores villager profession/tier/xp and grants +20 MajorPositive & +25 MinorPositive gossip.
fn tick_zombie_villager_cure(z: ZombieVillagerCure&, out_villager: Villager&, speedup_blocks: i32, r: rng&) -> bool {
    if !z.curing { return false; }
    var step: i32 = 1;
    if speedup_blocks > 0 && r.rand_f32() < 0.01 {
        let cap = if speedup_blocks > 14 { 14 } else { speedup_blocks };
        step += cap;
    }
    z.cure_ticks_left -= step;
    if z.cure_ticks_left > 0 { return false; }
    z.curing = false;
    z.cure_ticks_left = 0;
    out_villager.profession = z.saved_prof;
    out_villager.tier = z.saved_tier;
    out_villager.xp = z.saved_xp;
    add_gossip(out_villager, z.curer_player_id, GossipKind.MajorPositive, 20);
    add_gossip(out_villager, z.curer_player_id, GossipKind.MinorPositive, 25);
    return true;
}
