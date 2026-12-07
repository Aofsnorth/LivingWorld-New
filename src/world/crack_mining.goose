// Block mining crack-stage manager (0..9), vanilla Java 26.3 break speed / tool tiers / harvest gating,
// and BFS block support cascade rules.
//
// Public invariants:
// - Pure deterministic Java 26.3 mining math: `ITEM_AIR` classifies as `(ToolKind.None, TIER_HAND, 1.0)`.
// - Gold tools mine at `SPEED_GOLD (12.0)` but enforce `TIER_WOOD (1)` harvest gating.
namespace crack;

import std;
import gameplay.blocks;
import gameplay.item;

// Exact vanilla Java 26.3 base tool tier mining speeds.
const SPEED_HAND:      f64 = 1.0;
const SPEED_WOOD:      f64 = 2.0;
const SPEED_STONE:     f64 = 4.0;
const SPEED_IRON:      f64 = 6.0;
const SPEED_DIAMOND:   f64 = 8.0;
const SPEED_NETHERITE: f64 = 9.0;
const SPEED_GOLD:      f64 = 12.0;

// Tool tier identifiers (note: gold mines at 12.0 speed but harvests at wood tier = 1).
const TIER_HAND:      u8 = 0;
const TIER_WOOD:      u8 = 1;
const TIER_STONE:     u8 = 2;
const TIER_IRON:      u8 = 3;
const TIER_DIAMOND:   u8 = 4;
const TIER_NETHERITE: u8 = 5;
const TIER_GOLD:      u8 = 6;

struct MineContext {
    held_item:      u16  = item::ITEM_AIR,
    efficiency:     i32  = 0,    // Efficiency enchantment level (0..5)
    haste:          i32  = 0,    // Haste / Conduit Power level (1 = Haste I -> 1.2x)
    mining_fatigue: i32  = 0,    // Mining Fatigue level (1=0.3, 2=0.09, 3=0.0027, 4+=0.00081)
    underwater:     bool = false,
    aqua_affinity:  bool = false,
    on_ground:      bool = true,
}

fn tool_tier_speed(tier: u8) -> f64 {
    return match tier {
        1 => SPEED_WOOD,
        2 => SPEED_STONE,
        3 => SPEED_IRON,
        4 => SPEED_DIAMOND,
        5 => SPEED_NETHERITE,
        6 => SPEED_GOLD,
        _ => SPEED_HAND,
    };
}

fn starts_with(hay: const u8[:], pre: const u8[:]) -> bool {
    if pre.len == 0 || hay.len < pre.len { return false; }
    return hay[0..pre.len] == pre;
}

fn tool_kind_matches(a: blocks::ToolKind, b: blocks::ToolKind) -> bool {
    return match a {
        None => false,
        Pickaxe => match b { Pickaxe => true, _ => false },
        Axe => match b { Axe => true, _ => false },
        Shovel => match b { Shovel => true, _ => false },
        Sword => match b { Sword => true, _ => false },
        Shears => match b { Shears => true, _ => false },
    };
}

// Classifies a held item into (ToolKind, harvest_tier, base_mining_speed) per vanilla Java 26.3.
// Gold tools have speed 12.0 but harvest tier 1 (wood) so they cannot harvest iron/diamond-tier blocks.
fn classify_tool_item(held_item: u16) -> blocks::ToolKind, u8, f64 {
    if held_item == item::ITEM_AIR {
        return blocks::ToolKind.None, TIER_HAND, SPEED_HAND;
    }
    var name: u8[>..] = [];
    item::append_name(held_item, name);
    if name == "minecraft:shears" {
        return blocks::ToolKind.Shears, TIER_WOOD, 5.0;
    }
    var kind = blocks::ToolKind.None;
    if ends_with(name, "_pickaxe") {
        kind = blocks::ToolKind.Pickaxe;
    } else if ends_with(name, "_axe") {
        kind = blocks::ToolKind.Axe;
    } else if ends_with(name, "_shovel") {
        kind = blocks::ToolKind.Shovel;
    } else if ends_with(name, "_sword") {
        kind = blocks::ToolKind.Sword;
    } else if ends_with(name, "_hoe") {
        let p = item::props(held_item);
        kind = p.tool_kind;
    } else {
        let p = item::props(held_item);
        if match p.tool_kind { None => false, _ => true } {
            let raw_spd = p.mine_speed as f64;
            let spd = if is_finite(raw_spd) && raw_spd > 1.0 { raw_spd } else { SPEED_HAND };
            return p.tool_kind, p.tool_tier, spd;
        }
        return blocks::ToolKind.None, TIER_HAND, SPEED_HAND;
    }
    if starts_with(name, "minecraft:wooden_") { return kind, TIER_WOOD, SPEED_WOOD; }
    if starts_with(name, "minecraft:stone_") { return kind, TIER_STONE, SPEED_STONE; }
    if starts_with(name, "minecraft:copper_") { return kind, TIER_STONE, 5.0; }
    if starts_with(name, "minecraft:iron_") { return kind, TIER_IRON, SPEED_IRON; }
    if starts_with(name, "minecraft:diamond_") { return kind, TIER_DIAMOND, SPEED_DIAMOND; }
    if starts_with(name, "minecraft:netherite_") { return kind, TIER_NETHERITE, SPEED_NETHERITE; }
    if starts_with(name, "minecraft:golden_") { return kind, TIER_WOOD, SPEED_GOLD; }
    return kind, TIER_HAND, SPEED_HAND;
}

// Vanilla correct-tool & tier harvest gating (returns false for unbreakable blocks or insufficient tier).
fn can_harvest_with_item(block_id: u16, held_item: u16) -> bool {
    let h = blocks::hardness(block_id) as f64;
    if !is_finite(h) || h < 0.0 { return false; }
    let kind, harvest_tier, _ = classify_tool_item(held_item);
    return blocks::can_harvest(block_id, kind, harvest_tier);
}

// Vanilla Player.getDestroySpeed(): tool speed, Efficiency (lvl^2+1), Haste (1+0.2*lvl),
// Mining Fatigue (1:0.3, 2:0.09, 3:0.0027, 4+:0.00081), underwater without Aqua Affinity (*0.2), airborne (*0.2).
fn effective_mine_speed(block_id: u16, ctx: MineContext) -> f64 {
    let kind, _, base_speed = classify_tool_item(ctx.held_item);
    let pref = blocks::preferred_tool(block_id);
    var speed: f64 = SPEED_HAND;
    if match kind { Shears => true, _ => false } {
        var bname: u8[>..] = [];
        blocks::append_name(block_id, bname);
        if bname == "minecraft:cobweb" || blocks::is_leaves(block_id) {
            speed = 15.0;
        } else if bname == "minecraft:vine" || bname == "minecraft:glow_lichen" {
            speed = 2.0;
        } else if ends_with(bname, "_wool") || tool_kind_matches(kind, pref) {
            speed = base_speed;
        }
    } else if match kind { Sword => true, _ => false } {
        var bname: u8[>..] = [];
        blocks::append_name(block_id, bname);
        if bname == "minecraft:cobweb" {
            speed = 15.0;
        } else if bname == "minecraft:bamboo" || bname == "minecraft:bamboo_sapling" {
            speed = 30.0;
        } else if tool_kind_matches(kind, pref) {
            speed = base_speed;
        }
    } else if tool_kind_matches(kind, pref) {
        speed = base_speed;
    }
    if speed > 1.0 && ctx.efficiency > 0 {
        let eff = ctx.efficiency as f64;
        speed += eff * eff + 1.0;
    }
    if ctx.haste > 0 {
        speed *= 1.0 + 0.2 * ctx.haste;
    }
    if ctx.mining_fatigue > 0 {
        if ctx.mining_fatigue == 1 {
            speed *= 0.3;
        } else if ctx.mining_fatigue == 2 {
            speed *= 0.09;
        } else if ctx.mining_fatigue == 3 {
            speed *= 0.0027;
        } else {
            speed *= 0.00081;
        }
    }
    if ctx.underwater && !ctx.aqua_affinity {
        speed *= 0.2;
    }
    if !ctx.on_ground {
        speed *= 0.2;
    }
    if !is_finite(speed) || speed < 0.0 { return 0.0; }
    return speed;
}

// Exact vanilla BlockBehaviour.getDestroyProgress():
//   - hardness < 0  -> 0.0 (unbreakable)
//   - hardness == 0 -> 1.0 (instant break)
//   - otherwise     -> speed / hardness / (canHarvest ? 30.0 : 100.0)
fn destroy_progress_per_tick(block_id: u16, ctx: MineContext) -> f64 {
    let h = blocks::hardness(block_id) as f64;
    if !is_finite(h) || h < 0.0 { return 0.0; }
    if h == 0.0 { return 1.0; }
    let can_harv = can_harvest_with_item(block_id, ctx.held_item);
    let speed = effective_mine_speed(block_id, ctx);
    if !is_finite(speed) || speed <= 0.0 { return 0.0; }
    let divisor = if can_harv { 30.0 } else { 100.0 };
    let dp = speed / h / divisor;
    if !is_finite(dp) { return if dp > 0.0 { 1.0 } else { 0.0 }; }
    return dp;
}

// Exact number of ticks required to break `block_id` under `ctx` (-1 if unbreakable, 1 if instant).
fn break_ticks_exact(block_id: u16, ctx: MineContext) -> i32 {
    let h = blocks::hardness(block_id) as f64;
    if !is_finite(h) || h < 0.0 { return -1; }
    let dp = destroy_progress_per_tick(block_id, ctx);
    if !is_finite(dp) { return if dp > 0.0 { 1 } else { -1 }; }
    if dp <= 0.0 { return -1; }
    if dp >= 1.0 { return 1; }
    let raw = 1.0 / dp;
    if !is_finite(raw) || raw >= 2147483647.0 { return 2147483647; }
    let fl = raw as i32;
    if raw - fl > 0.000001 {
        return fl + 1;
    }
    return if fl < 1 { 1 } else { fl };
}

// Exact break time in seconds (ticks / 20.0), or -1.0 if unbreakable.
fn break_seconds_exact(block_id: u16, ctx: MineContext) -> f64 {
    let ticks = break_ticks_exact(block_id, ctx);
    if ticks < 0 { return -1.0; }
    return ticks / 20.0;
}

struct CrackEntry {
    breaker_id:    i32,
    x:             i32,
    y:             i32,
    z:             i32,
    stage:         i8,      // 0..9, -1 = cleared
    total_seconds: f64,     // total break time in seconds
    elapsed_sec:   f64,     // accumulated mining seconds
    ticks_left:    i32,
    dim:           i32 = 0,
}

root struct Tracker {
    entries: CrackEntry[>..<] = [],
}

fn find_breaker(t: Tracker&, breaker_id: i32) -> i64 {
    for i in t.entries.len {
        if t.entries[i].breaker_id == breaker_id { return i; }
    }
    return -1;
}

fn update_stage_dim(t: Tracker&, dim: i32, breaker_id: i32, x: i32, y: i32, z: i32, stage: i8) {
    let clamped: i8 = if stage < 0 { -1 } else if stage > 9 { 9 } else { stage };
    let idx = find_breaker(t, breaker_id);
    if idx >= 0 {
        t.entries[idx].dim = dim;
        t.entries[idx].x = x;
        t.entries[idx].y = y;
        t.entries[idx].z = z;
        t.entries[idx].stage = clamped;
        t.entries[idx].ticks_left = if clamped < 0 { 0 } else { 40 };
        if clamped < 0 { t.entries[idx].elapsed_sec = 0.0; }
        return;
    }
    if clamped >= 0 {
        t.entries.push(CrackEntry {
            breaker_id:    breaker_id,
            x:             x,
            y:             y,
            z:             z,
            stage:         clamped,
            total_seconds: 1.0,
            elapsed_sec:   0.0,
            ticks_left:    40,
            dim:           dim,
        });
    }
}

fn update_stage(t: Tracker&, breaker_id: i32, x: i32, y: i32, z: i32, stage: i8) {
    update_stage_dim(t, 0, breaker_id, x, y, z, stage);
}

// Continue mining the same block in `dim` or switch to a new block with computed break duration.
fn continue_or_switch_dim(t: Tracker&, dim: i32, breaker_id: i32, x: i32, y: i32, z: i32, total_seconds: f64) -> i8 {
    let idx = find_breaker(t, breaker_id);
    if !is_finite(total_seconds) || total_seconds < 0.0 {
        return if idx >= 0 { t.entries[idx].stage } else { -1 };
    }
    let dur = if total_seconds > 0.05 { total_seconds } else { 0.05 };
    if idx >= 0 {
        if t.entries[idx].dim == dim && t.entries[idx].x == x && t.entries[idx].y == y && t.entries[idx].z == z && t.entries[idx].stage >= 0 {
            let prev_dur = t.entries[idx].total_seconds;
            if prev_dur != dur {
                if is_finite(prev_dur) && prev_dur > 0.0 && is_finite(t.entries[idx].elapsed_sec) && t.entries[idx].elapsed_sec > 0.0 {
                    var frac = t.entries[idx].elapsed_sec / prev_dur;
                    if !is_finite(frac) || frac < 0.0 { frac = 0.0; }
                    if frac > 1.0 { frac = 1.0; }
                    t.entries[idx].elapsed_sec = frac * dur;
                } else {
                    t.entries[idx].elapsed_sec = 0.0;
                }
            }
            t.entries[idx].total_seconds = dur;
            t.entries[idx].ticks_left = 40;
            return t.entries[idx].stage;
        }
        t.entries[idx].dim = dim;
        t.entries[idx].x = x;
        t.entries[idx].y = y;
        t.entries[idx].z = z;
        t.entries[idx].stage = 0;
        t.entries[idx].total_seconds = dur;
        t.entries[idx].elapsed_sec = 0.0;
        t.entries[idx].ticks_left = 40;
        return 0;
    }
    t.entries.push(CrackEntry {
        breaker_id:    breaker_id,
        x:             x,
        y:             y,
        z:             z,
        stage:         0,
        total_seconds: dur,
        elapsed_sec:   0.0,
        ticks_left:    40,
        dim:           dim,
    });
    return 0;
}

// Continue mining the same block or switch to a new block with computed break duration (Overworld default).
fn continue_or_switch(t: Tracker&, breaker_id: i32, x: i32, y: i32, z: i32, total_seconds: f64) -> i8 {
    return continue_or_switch_dim(t, 0, breaker_id, x, y, z, total_seconds);
}

// Advance mining progress by dt_sec; returns (new_stage, stage_changed, finished).
fn advance_stage(t: Tracker&, breaker_id: i32, dt_sec: f64) -> i8, bool, bool {
    let idx = find_breaker(t, breaker_id);
    if idx < 0 || t.entries[idx].stage < 0 { return -1, false, false; }
    if !is_finite(dt_sec) || dt_sec < 0.0 {
        return t.entries[idx].stage, false, false;
    }
    let tot = t.entries[idx].total_seconds;
    if !is_finite(tot) || tot <= 0.0 {
        return t.entries[idx].stage, false, false;
    }
    if !is_finite(t.entries[idx].elapsed_sec) || t.entries[idx].elapsed_sec < 0.0 {
        t.entries[idx].elapsed_sec = 0.0;
    }
    t.entries[idx].elapsed_sec += dt_sec;
    if !is_finite(t.entries[idx].elapsed_sec) {
        t.entries[idx].elapsed_sec = tot;
    }
    t.entries[idx].ticks_left = 40;
    let frac = t.entries[idx].elapsed_sec / tot;
    if !is_finite(frac) || frac >= 1.0 {
        t.entries[idx].stage = 9;
        return 9, true, true;
    }
    var st = (frac * 10.0) as i32;
    if st < 0 { st = 0; }
    if st > 9 { st = 9; }
    let st_i8 = st as i8;
    let changed = st_i8 != t.entries[idx].stage;
    t.entries[idx].stage = st_i8;
    return t.entries[idx].stage, changed, false;
}

fn clear_breaker(t: Tracker&, breaker_id: i32) {
    let idx = find_breaker(t, breaker_id);
    if idx >= 0 {
        t.entries[idx].stage = -1;
        t.entries[idx].ticks_left = 0;
        t.entries[idx].elapsed_sec = 0.0;
    }
}

fn tick(t: Tracker&) {
    for &e in t.entries {
        if e.ticks_left > 0 {
            e.ticks_left--;
            if e.ticks_left == 0 {
                e.stage = -1;
                e.elapsed_sec = 0.0;
            }
        }
    }
}
