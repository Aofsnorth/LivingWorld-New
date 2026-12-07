// Vanilla 26.3 Village Raid & Pillager Patrol engine: Raid Omen trigger near village,
// difficulty-scaled wave counts (Easy=3, Normal=5, Hard=7 + bonus wave), raider wave
// composition (pillager, vindicator, witch, ravager, evoker), raid boss bar, Hero of
// the Village (48000 ticks, discount, exact 26.3 gift tables), and pillager patrols.
namespace raid;

import std;
import math;
import gameplay.item;

import entity.raid_core;

const RDRW_I64_MAX: i64 = 9223372036854775807;

fn rdrw_clamp_progress(remaining: i32, total: i32) -> f32 {
    if total <= 0 || remaining <= 0 { return 1.0; }
    if remaining >= total { return 0.0; }
    let elapsed = total - remaining;
    let p = (elapsed as f32) / total;
    if p < 0.0 { return 0.0; }
    if p > 1.0 { return 1.0; }
    return p;
}

fn rdrw_prof_eq(profession: const u8[:], bare: const u8[:]) -> bool {
    if profession == bare { return true; }
    let prefix = "minecraft:";
    if profession.len != prefix.len + bare.len { return false; }
    for i in prefix.len {
        if profession[i] != prefix[i] { return false; }
    }
    for i in bare.len {
        if profession[prefix.len + i] != bare[i] { return false; }
    }
    return true;
}

struct RaidBossBar {
    progress:          f32      = 0.0,
    color:             u8       = BOSS_BAR_COLOR_RED,
    overlay:           u8       = BOSS_BAR_OVERLAY_NOTCHED_10,
    title_key:         u8[..48] = "event.minecraft.raid",
    raiders_remaining: i32      = 0,
    dim:               i32      = 0,
}

fn raid_boss_bar(r: Raid&) -> RaidBossBar {
    var bb = RaidBossBar { dim: r.dim };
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
        bb.progress = rdrw_clamp_progress(r.omen_ticks_left, RAID_OMEN_TICKS);
        bb.title_key = "event.minecraft.raid";
        bb.raiders_remaining = 0;
        return bb;
    }
    if r.status == RaidStatus.Ongoing {
        let alive = alive_raiders_count(r);
        bb.raiders_remaining = alive;
        if alive > 0 && alive <= 2 {
            bb.title_key = "event.minecraft.raid.raiders_remaining";
        } else {
            bb.title_key = "event.minecraft.raid";
        }
        if alive == 0 && r.wave_prep_ticks > 0 {
            bb.progress = rdrw_clamp_progress(r.wave_prep_ticks, WAVE_PREP_TICKS);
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
    if hero_level == 0 || base_cost == 0 { return 0; }
    let pct = 0.3 + 0.0625 * ((hero_level - 1) as f64);
    var disc = floor(base_cost * pct) as i32;
    if disc < 1 { disc = 1; }
    if base_cost > 1 {
        let max_disc: i32 = base_cost - 1;
        if disc > max_disc { disc = max_disc; }
    } else if disc > 1 {
        disc = 1;
    }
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
    if rdrw_prof_eq(profession, "armorer") {
        let pick = r.rand_int(4) as i32;
        if pick == 0 { return make_hero_gift("chainmail_helmet"); }
        if pick == 1 { return make_hero_gift("chainmail_chestplate"); }
        if pick == 2 { return make_hero_gift("chainmail_leggings"); }
        return make_hero_gift("chainmail_boots");
    }
    if rdrw_prof_eq(profession, "butcher") {
        let pick = r.rand_int(5) as i32;
        if pick == 0 { return make_hero_gift("cooked_rabbit"); }
        if pick == 1 { return make_hero_gift("cooked_chicken"); }
        if pick == 2 { return make_hero_gift("cooked_porkchop"); }
        if pick == 3 { return make_hero_gift("cooked_beef"); }
        return make_hero_gift("cooked_mutton");
    }
    if rdrw_prof_eq(profession, "cartographer") {
        if (r.rand_int(2) as i32) == 0 { return make_hero_gift("map"); }
        return make_hero_gift("paper");
    }
    if rdrw_prof_eq(profession, "cleric") {
        if (r.rand_int(2) as i32) == 0 { return make_hero_gift("redstone"); }
        return make_hero_gift("lapis_lazuli");
    }
    if rdrw_prof_eq(profession, "farmer") {
        let pick = r.rand_int(3) as i32;
        if pick == 0 { return make_hero_gift("bread"); }
        if pick == 1 { return make_hero_gift("pumpkin_pie"); }
        return make_hero_gift("cookie");
    }
    if rdrw_prof_eq(profession, "fisherman") {
        if (r.rand_int(2) as i32) == 0 { return make_hero_gift("cod"); }
        return make_hero_gift("salmon");
    }
    if rdrw_prof_eq(profession, "fletcher") {
        // Official Java 26.3 fletcher_gift.json: arrow weight 26 vs 13 tipped_arrow entries weight 1 each (total 39).
        if (r.rand_int(39) as i32) < 26 { return make_hero_gift("arrow"); }
        return make_hero_gift("tipped_arrow");
    }
    if rdrw_prof_eq(profession, "leatherworker") { return make_hero_gift("leather"); }
    if rdrw_prof_eq(profession, "librarian") { return make_hero_gift("book"); }
    if rdrw_prof_eq(profession, "mason") { return make_hero_gift("clay"); }
    if rdrw_prof_eq(profession, "shepherd") {
        let colors: const u8[:][16] = [
            "white_wool", "orange_wool", "magenta_wool", "light_blue_wool",
            "yellow_wool", "lime_wool", "pink_wool", "gray_wool",
            "light_gray_wool", "cyan_wool", "purple_wool", "blue_wool",
            "brown_wool", "green_wool", "red_wool", "black_wool",
        ];
        return make_hero_gift(colors[r.rand_int(16) as i32]);
    }
    if rdrw_prof_eq(profession, "toolsmith") {
        let pick = r.rand_int(4) as i32;
        if pick == 0 { return make_hero_gift("stone_pickaxe"); }
        if pick == 1 { return make_hero_gift("stone_axe"); }
        if pick == 2 { return make_hero_gift("stone_hoe"); }
        return make_hero_gift("stone_shovel");
    }
    if rdrw_prof_eq(profession, "weaponsmith") {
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
    dim:                i32  = 0,
}

struct Patrol {
    members: PatrolMember[..5] = [],
    dim:     i32               = 0,
}

struct CaptainDrop {
    drops_ominous_banner: bool = false,
    banner_item_id:       u16  = 0,
    ominous_bottle_id:    u16  = 0,
    ominous_bottle_level: u8   = 0, // 1..5 (amplifier 0..4)
}

// Vanilla PatrolSpawner.tick: requires day_time >= 120000 (5 in-game days), non-peaceful,
// not near a village, doPatrolSpawning enabled, 20% spawn chance per 12000..13199 tick cycle.
fn try_spawn_patrol_dim(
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
    dim:                 i32,
) -> Patrol, bool {
    var pat = Patrol { dim: dim };
    if !do_patrol_spawning || difficulty < DIFFICULTY_EASY || difficulty > DIFFICULTY_HARD {
        return pat, false;
    }
    if !is_finite(px) || !is_finite(py) || !is_finite(pz) {
        return pat, false;
    }
    if day_time < PATROL_INITIAL_DELAY_TICKS {
        return pat, false;
    }
    if sp.next_tick > 0 && day_time < sp.next_tick {
        return pat, false;
    }
    let delay: i64 = PATROL_BASE_INTERVAL_TICKS + r.rand_int(PATROL_INTERVAL_JITTER);
    if day_time > RDRW_I64_MAX - delay {
        sp.next_tick = RDRW_I64_MAX;
    } else {
        sp.next_tick = day_time + delay;
    }
    if near_village {
        return pat, false;
    }
    if (r.rand_int(PATROL_SPAWN_CHANCE_DENOM) as i32) != 0 {
        return pat, false;
    }

    var count: i32 = 1;
    if is_finite(regional_difficulty) && regional_difficulty > 0.0 {
        if regional_difficulty >= MAX_PATROL_MEMBERS {
            count = MAX_PATROL_MEMBERS;
        } else {
            count = (ceil(regional_difficulty) as i32) + 1;
        }
    }
    if count < 1 { count = 1; }
    if count > MAX_PATROL_MEMBERS { count = MAX_PATROL_MEMBERS; }

    let off_x = ((r.rand_int(24) as i32) + 24) * (if (r.rand_int(2) as i32) == 0 { 1 } else { -1 });
    let off_z = ((r.rand_int(24) as i32) + 24) * (if (r.rand_int(2) as i32) == 0 { 1 } else { -1 });
    for i in count {
        let is_cap = i == 0;
        pat.members.push(PatrolMember {
            id:                 (i as i64) + 1,
            x:                  px + off_x + i,
            y:                  py,
            z:                  pz + off_z,
            is_captain:         is_cap,
            has_ominous_banner: is_cap,
            dim:                dim,
        });
    }
    return pat, true;
}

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
    return try_spawn_patrol_dim(
        sp,
        day_time,
        difficulty,
        regional_difficulty,
        near_village,
        do_patrol_spawning,
        px,
        py,
        pz,
        r,
        0,
    );
}

// Vanilla 26.3 raid/patrol captain death loot: drops Ominous Banner + Ominous Bottle (level 1..5).
fn on_patrol_captain_killed(m: PatrolMember, r: rng&) -> CaptainDrop {
    if !m.is_captain {
        return CaptainDrop {};
    }
    let level = ((r.rand_int(5) as i32) + 1) as u8;
    let banner_id: u16 = if m.has_ominous_banner { resolve_raid_item("white_banner") } else { item::ITEM_AIR };
    return CaptainDrop {
        drops_ominous_banner: m.has_ominous_banner,
        banner_item_id:       banner_id,
        ominous_bottle_id:    resolve_raid_item("ominous_bottle"),
        ominous_bottle_level: level,
    };
}
