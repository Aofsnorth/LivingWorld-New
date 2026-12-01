// Vanilla 26.3 Village Raid & Pillager Patrol engine: Raid Omen trigger near village,
// difficulty-scaled wave counts (Easy=3, Normal=5, Hard=7 + bonus wave), raider wave
// composition (pillager, vindicator, witch, ravager, evoker), raid boss bar, Hero of
// the Village (48000 ticks, discount, exact 26.3 gift tables), and pillager patrols.
namespace raid;

import std;
import math;
import gameplay.item;

const VILLAGE_RAID_RADIUS:        f64 = 64.0;
const VILLAGE_RAID_RADIUS_SQ:     f64 = 4096.0;
const RAID_OMEN_TICKS:            i32 = 600;   // 30 seconds
const WAVE_PREP_TICKS:            i32 = 300;   // 15 seconds between waves
const RAID_MAX_DURATION_TICKS:    i32 = 48000; // 40 minutes
const HERO_EFFECT_DURATION_TICKS: i32 = 48000;
const MAX_RAIDS:                  i32 = 8;
const MAX_RAIDERS_PER_WAVE:       i32 = 32;
const MAX_HERO_PLAYERS:           i32 = 16;

// Java BossEvent constants for Raid Boss Bar (Red, Notched 10).
const BOSS_BAR_COLOR_RED:          u8 = 2;
const BOSS_BAR_OVERLAY_NOTCHED_10: u8 = 3;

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
    if base == 0 { return 0; }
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
    if is_bonus {
        if difficulty == DIFFICULTY_EASY {
            return WaveCounts { pillagers: 3, vindicators: 1, witches: 1, ravagers: 0, evokers: 0 };
        }
        if difficulty == DIFFICULTY_NORMAL {
            return WaveCounts { pillagers: 4, vindicators: 2, witches: 1, ravagers: 1, evokers: 1 };
        }
        return WaveCounts { pillagers: 4, vindicators: 3, witches: 2, ravagers: 2, evokers: 2 };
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
        let rid = r.next_raider_id;
        r.next_raider_id++;
        r.raiders.push(Raider {
            id:     rid,
            kind:   kind,
            hp:     hp,
            max_hp: hp,
            alive:  true,
            wave:   wave,
        });
    }
}

fn spawn_next_wave(r: Raid&) -> bool {
    if r.current_wave >= r.total_waves {
        return false;
    }
    r.current_wave++;
    r.raiders.clear();
    let is_bonus = r.current_wave > r.base_waves;
    let wc = wave_composition(r.current_wave, is_bonus, r.difficulty);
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
        max_sum += m.max_hp;
        if m.alive && m.hp > 0.0 {
            cur += m.hp;
        }
    }
    if max_sum <= 0.0 { return 0.0; }
    return cur / max_sum;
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
    if difficulty == DIFFICULTY_PEACEFUL || bad_omen_level == 0 || villagers_alive <= 0 {
        return -1;
    }
    let dx = px - village_x;
    let dy = py - village_y;
    let dz = pz - village_z;
    if dx * dx + dy * dy + dz * dz > VILLAGE_RAID_RADIUS_SQ {
        return -1;
    }
    let clamped_omen: u8 = if bad_omen_level > 5 { 5 } else { bad_omen_level };
    let base_w = base_waves_for_difficulty(difficulty);
    let total_w = total_waves_for(difficulty, clamped_omen);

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
    };
    add_hero_participant(raid_obj, player_id);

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

fn damage_raider(r: Raid&, raider_idx: i32, attacker_player_id: i64, amount: f32) -> bool {
    if r.status != RaidStatus.Ongoing || amount <= 0.0 {
        return false;
    }
    if raider_idx < 0 || raider_idx >= (r.raiders.len as i32) {
        return false;
    }
    if !r.raiders[raider_idx].alive {
        return false;
    }
    add_hero_participant(r, attacker_player_id);
    r.raiders[raider_idx].hp -= amount;
    if r.raiders[raider_idx].hp <= 0.0 {
        r.raiders[raider_idx].hp = 0.0;
        r.raiders[raider_idx].alive = false;
        return true;
    }
    return false;
}

fn tick_raid(r: Raid&, villagers_alive: i32) {
    if !r.active { return; }
    if r.status == RaidStatus.Victory || r.status == RaidStatus.Defeat || r.status == RaidStatus.Expired {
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
        if r.omen_ticks_left > 0 {
            r.omen_ticks_left--;
        }
        if r.omen_ticks_left <= 0 {
            r.status = RaidStatus.Ongoing;
            let _ = spawn_next_wave(r);
        }
        return;
    }

    // Ongoing raid.
    r.elapsed_ticks++;
    if r.elapsed_ticks >= RAID_MAX_DURATION_TICKS {
        r.status = RaidStatus.Expired;
        r.active = false;
        return;
    }

    if alive_raiders_count(r) == 0 {
        if r.current_wave >= r.total_waves {
            r.status = RaidStatus.Victory;
            r.active = false;
            r.hero_awarded = true;
            r.hero_level = r.omen_level;
            r.hero_duration_ticks = HERO_EFFECT_DURATION_TICKS;
            return;
        }
        if r.wave_prep_ticks == 0 {
            r.wave_prep_ticks = WAVE_PREP_TICKS;
        } else {
            r.wave_prep_ticks--;
            if r.wave_prep_ticks == 0 {
                let _ = spawn_next_wave(r);
            }
        }
    }
}

fn is_hero_of_village(r: Raid&, player_id: i64) -> bool {
    if !r.hero_awarded { return false; }
    for h in r.heroes {
        if h == player_id { return true; }
    }
    return false;
}

// --- Raid Boss Bar ---

struct RaidBossBar {
    progress:          f32      = 0.0,
    color:             u8       = BOSS_BAR_COLOR_RED,
    overlay:           u8       = BOSS_BAR_OVERLAY_NOTCHED_10,
    title_key:         u8[..48] = "event.minecraft.raid",
    raiders_remaining: i32      = 0,
}

fn raid_boss_bar(r: Raid&) -> RaidBossBar {
    var bb = RaidBossBar {};
    if r.status == RaidStatus.Victory {
        bb.progress = 1.0;
        bb.title_key = "event.minecraft.raid.victory.full";
        bb.raiders_remaining = 0;
        return bb;
    }
    if r.status == RaidStatus.Defeat {
        bb.progress = 0.0;
        bb.title_key = "event.minecraft.raid.defeat.full";
        bb.raiders_remaining = alive_raiders_count(r);
        return bb;
    }
    if r.status == RaidStatus.OmenCountdown {
        let elapsed = RAID_OMEN_TICKS - r.omen_ticks_left;
        bb.progress = (elapsed as f32) / RAID_OMEN_TICKS;
        bb.title_key = "event.minecraft.raid";
        bb.raiders_remaining = 0;
        return bb;
    }
    if r.status == RaidStatus.Ongoing {
        let alive = alive_raiders_count(r);
        bb.raiders_remaining = alive;
        bb.title_key = "event.minecraft.raid";
        if alive == 0 && r.wave_prep_ticks > 0 {
            let elapsed = WAVE_PREP_TICKS - r.wave_prep_ticks;
            bb.progress = (elapsed as f32) / WAVE_PREP_TICKS;
        } else {
            bb.progress = boss_bar_progress(r);
        }
        return bb;
    }
    return bb;
}

// --- Hero of the Village Discount & Official Java 26.3 Gift Loot Tables ---

// Vanilla Villager.updateSpecialPrices Hero of the Village discount:
// max(1, floor(base_cost * (0.3 + 0.0625 * (hero_level - 1)))).
fn hero_discount_amount(base_cost: u8, hero_level: u8) -> u8 {
    if hero_level == 0 { return 0; }
    let pct = 0.3 + 0.0625 * ((hero_level - 1) as f64);
    var disc = floor(base_cost * pct) as i32;
    if disc < 1 { disc = 1; }
    if disc > 64 { disc = 64; }
    return disc as u8;
}

struct HeroGift {
    item_name: u8[..32] = "wheat_seeds",
    item_id:   u16      = 0,
    count:     u8       = 1,
}

fn resolve_raid_item(bare_name: const u8[:]) -> u16 {
    let id = item::id_by_name(bare_name);
    if id != item::ITEM_AIR { return id; }
    var full: u8[..64] = "minecraft:";
    for c in bare_name {
        if full.len < 64 { full.push(c); }
    }
    return item::id_by_name(full);
}

fn make_hero_gift(name: const u8[:]) -> HeroGift {
    var g = HeroGift {
        item_id: resolve_raid_item(name),
        count:   1,
    };
    g.item_name.clear();
    for c in name {
        if g.item_name.len < 32 { g.item_name.push(c); }
    }
    return g;
}

// Official Java 26.3 data/minecraft/loot_table/gameplay/hero_of_the_village/*.json
fn roll_hero_gift(profession: const u8[:], is_baby: bool, r: rng&) -> HeroGift {
    if is_baby {
        return make_hero_gift("poppy");
    }
    if profession == "armorer" {
        let pick = r.rand_int(4) as i32;
        if pick == 0 { return make_hero_gift("chainmail_helmet"); }
        if pick == 1 { return make_hero_gift("chainmail_chestplate"); }
        if pick == 2 { return make_hero_gift("chainmail_leggings"); }
        return make_hero_gift("chainmail_boots");
    }
    if profession == "butcher" {
        let pick = r.rand_int(5) as i32;
        if pick == 0 { return make_hero_gift("cooked_rabbit"); }
        if pick == 1 { return make_hero_gift("cooked_chicken"); }
        if pick == 2 { return make_hero_gift("cooked_porkchop"); }
        if pick == 3 { return make_hero_gift("cooked_beef"); }
        return make_hero_gift("cooked_mutton");
    }
    if profession == "cartographer" {
        if (r.rand_int(2) as i32) == 0 { return make_hero_gift("map"); }
        return make_hero_gift("paper");
    }
    if profession == "cleric" {
        if (r.rand_int(2) as i32) == 0 { return make_hero_gift("redstone"); }
        return make_hero_gift("lapis_lazuli");
    }
    if profession == "farmer" {
        let pick = r.rand_int(3) as i32;
        if pick == 0 { return make_hero_gift("bread"); }
        if pick == 1 { return make_hero_gift("pumpkin_pie"); }
        return make_hero_gift("cookie");
    }
    if profession == "fisherman" {
        if (r.rand_int(2) as i32) == 0 { return make_hero_gift("cod"); }
        return make_hero_gift("salmon");
    }
    if profession == "fletcher" {
        // Official Java 26.3 fletcher_gift.json: arrow weight 26 vs 13 tipped_arrow entries weight 1 each (total 39).
        if (r.rand_int(39) as i32) < 26 { return make_hero_gift("arrow"); }
        return make_hero_gift("tipped_arrow");
    }
    if profession == "leatherworker" { return make_hero_gift("leather"); }
    if profession == "librarian" { return make_hero_gift("book"); }
    if profession == "mason" { return make_hero_gift("clay"); }
    if profession == "shepherd" {
        let colors: const u8[:][16] = [
            "white_wool", "orange_wool", "magenta_wool", "light_blue_wool",
            "yellow_wool", "lime_wool", "pink_wool", "gray_wool",
            "light_gray_wool", "cyan_wool", "purple_wool", "blue_wool",
            "brown_wool", "green_wool", "red_wool", "black_wool",
        ];
        return make_hero_gift(colors[r.rand_int(16) as i32]);
    }
    if profession == "toolsmith" {
        let pick = r.rand_int(4) as i32;
        if pick == 0 { return make_hero_gift("stone_pickaxe"); }
        if pick == 1 { return make_hero_gift("stone_axe"); }
        if pick == 2 { return make_hero_gift("stone_hoe"); }
        return make_hero_gift("stone_shovel");
    }
    if profession == "weaponsmith" {
        let pick = r.rand_int(3) as i32;
        if pick == 0 { return make_hero_gift("stone_axe"); }
        if pick == 1 { return make_hero_gift("golden_axe"); }
        return make_hero_gift("iron_axe");
    }
    return make_hero_gift("wheat_seeds");
}

// --- Pillager Patrols (5-day cooldown, captain with Ominous Banner, Ominous Bottle drop) ---

struct PatrolSpawner {
    next_tick: i64 = PATROL_INITIAL_DELAY_TICKS,
}

struct PatrolMember {
    id:                 i64  = 0,
    x:                  f64  = 0.0,
    y:                  f64  = 64.0,
    z:                  f64  = 0.0,
    is_captain:         bool = false,
    has_ominous_banner: bool = false,
}

struct Patrol {
    members: PatrolMember[..5] = [],
}

struct CaptainDrop {
    drops_ominous_banner: bool = false,
    banner_item_id:       u16  = 0,
    ominous_bottle_id:    u16  = 0,
    ominous_bottle_level: u8   = 0, // 1..5 (amplifier 0..4)
}

// Vanilla PatrolSpawner.tick: requires day_time >= 120000 (5 in-game days), non-peaceful,
// not near a village, doPatrolSpawning enabled, 20% spawn chance per 12000..13199 tick cycle.
fn try_spawn_patrol(
    sp:                  PatrolSpawner&,
    day_time:            i64,
    difficulty:          u8,
    regional_difficulty: f64,
    near_village:        bool,
    do_patrol_spawning:  bool,
    px:                  f64,
    py:                  f64,
    pz:                  f64,
    r:                   rng&,
) -> Patrol, bool {
    var pat = Patrol {};
    if !do_patrol_spawning || difficulty == DIFFICULTY_PEACEFUL {
        return pat, false;
    }
    if day_time < PATROL_INITIAL_DELAY_TICKS {
        return pat, false;
    }
    if sp.next_tick > 0 && day_time < sp.next_tick {
        return pat, false;
    }
    sp.next_tick = day_time + PATROL_BASE_INTERVAL_TICKS + r.rand_int(PATROL_INTERVAL_JITTER);
    if near_village {
        return pat, false;
    }
    if (r.rand_int(PATROL_SPAWN_CHANCE_DENOM) as i32) != 0 {
        return pat, false;
    }

    var count = (ceil(regional_difficulty) as i32) + 1;
    if count < 1 { count = 1; }
    if count > MAX_PATROL_MEMBERS { count = MAX_PATROL_MEMBERS; }

    let off_x = ((r.rand_int(25) as i32) + 24) * (if (r.rand_int(2) as i32) == 0 { 1 } else { -1 });
    let off_z = ((r.rand_int(25) as i32) + 24) * (if (r.rand_int(2) as i32) == 0 { 1 } else { -1 });
    for i in count {
        let is_cap = i == 0;
        pat.members.push(PatrolMember {
            id:                 (i as i64) + 1,
            x:                  px + off_x + i,
            y:                  py,
            z:                  pz + off_z,
            is_captain:         is_cap,
            has_ominous_banner: is_cap,
        });
    }
    return pat, true;
}

// Vanilla 1.21+ / 26.3 raid/patrol captain death loot: drops Ominous Banner + Ominous Bottle (level 1..5).
fn on_patrol_captain_killed(m: PatrolMember, r: rng&) -> CaptainDrop {
    if !m.is_captain {
        return CaptainDrop {};
    }
    let level = ((r.rand_int(5) as i32) + 1) as u8;
    return CaptainDrop {
        drops_ominous_banner: m.has_ominous_banner,
        banner_item_id:       resolve_raid_item("white_banner"),
        ominous_bottle_id:    resolve_raid_item("ominous_bottle"),
        ominous_bottle_level: level,
    };
}
