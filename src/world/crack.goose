// Block mining crack-stage manager (0..9), vanilla Java 26.3 break speed / tool tiers / harvest gating,
// and BFS block support cascade rules.
namespace crack;

import std;
import gameplay.blocks;
import gameplay.item;
import world.world;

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
            let spd = if p.mine_speed > 1.0 { p.mine_speed as f64 } else { SPEED_HAND };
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
    if blocks::hardness(block_id) < 0.0 { return false; }
    let kind, harvest_tier, _ = classify_tool_item(held_item);
    return blocks::can_harvest(block_id, kind, harvest_tier);
}

// Vanilla Player.getDestroySpeed(): tool speed, Efficiency (lvl^2+1), Haste (1+0.2*lvl),
// Mining Fatigue (1:0.3, 2:0.09, 3:0.0027, 4+:0.00081), underwater without Aqua Affinity (*0.2), airborne (*0.2).
fn effective_mine_speed(block_id: u16, ctx: MineContext) -> f64 {
    let kind, _, base_speed = classify_tool_item(ctx.held_item);
    let pref = blocks::preferred_tool(block_id);
    var speed: f64 = SPEED_HAND;
    if tool_kind_matches(kind, pref) {
        speed = base_speed;
    } else if match kind { Shears => true, _ => false } {
        var bname: u8[>..] = [];
        blocks::append_name(block_id, bname);
        if bname == "minecraft:cobweb" || blocks::is_leaves(block_id) {
            speed = 15.0;
        } else if ends_with(bname, "_wool") {
            speed = 5.0;
        } else if bname == "minecraft:vine" || bname == "minecraft:glow_lichen" {
            speed = 2.0;
        }
    } else if match kind { Sword => true, _ => false } {
        var bname: u8[>..] = [];
        blocks::append_name(block_id, bname);
        if bname == "minecraft:cobweb" {
            speed = 15.0;
        } else if bname == "minecraft:bamboo" || bname == "minecraft:bamboo_sapling" {
            speed = 30.0;
        }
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
    return speed;
}

// Exact vanilla BlockBehaviour.getDestroyProgress():
//   - hardness < 0  -> 0.0 (unbreakable)
//   - hardness == 0 -> 1.0 (instant break)
//   - otherwise     -> speed / hardness / (canHarvest ? 30.0 : 100.0)
fn destroy_progress_per_tick(block_id: u16, ctx: MineContext) -> f64 {
    let h = blocks::hardness(block_id) as f64;
    if h < 0.0 { return 0.0; }
    if h == 0.0 { return 1.0; }
    let can_harv = can_harvest_with_item(block_id, ctx.held_item);
    let speed = effective_mine_speed(block_id, ctx);
    let divisor = if can_harv { 30.0 } else { 100.0 };
    return speed / h / divisor;
}

// Exact number of ticks required to break `block_id` under `ctx` (-1 if unbreakable, 1 if instant).
fn break_ticks_exact(block_id: u16, ctx: MineContext) -> i32 {
    if blocks::hardness(block_id) < 0.0 { return -1; }
    let dp = destroy_progress_per_tick(block_id, ctx);
    if dp <= 0.0 { return -1; }
    if dp >= 1.0 { return 1; }
    let raw = 1.0 / dp;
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

fn update_stage(t: Tracker&, breaker_id: i32, x: i32, y: i32, z: i32, stage: i8) {
    let clamped: i8 = if stage < 0 { -1 } else if stage > 9 { 9 } else { stage };
    let idx = find_breaker(t, breaker_id);
    if idx >= 0 {
        t.entries[idx].x = x;
        t.entries[idx].y = y;
        t.entries[idx].z = z;
        t.entries[idx].stage = clamped;
        t.entries[idx].ticks_left = if clamped < 0 { 0 } else { 40 };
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
        });
    }
}

// Continue mining the same block or switch to a new block with computed break duration.
fn continue_or_switch(t: Tracker&, breaker_id: i32, x: i32, y: i32, z: i32, total_seconds: f64) -> i8 {
    let dur = if total_seconds > 0.05 { total_seconds } else { 0.05 };
    let idx = find_breaker(t, breaker_id);
    if idx >= 0 {
        if t.entries[idx].x == x && t.entries[idx].y == y && t.entries[idx].z == z && t.entries[idx].stage >= 0 {
            t.entries[idx].total_seconds = dur;
            t.entries[idx].ticks_left = 40;
            return t.entries[idx].stage;
        }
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
    });
    return 0;
}

// Advance mining progress by dt_sec; returns (new_stage, stage_changed, finished).
fn advance_stage(t: Tracker&, breaker_id: i32, dt_sec: f64) -> i8, bool, bool {
    let idx = find_breaker(t, breaker_id);
    if idx < 0 || t.entries[idx].stage < 0 { return -1, false, false; }
    t.entries[idx].elapsed_sec += dt_sec;
    t.entries[idx].ticks_left = 40;
    let frac = t.entries[idx].elapsed_sec / t.entries[idx].total_seconds;
    if frac >= 1.0 {
        t.entries[idx].stage = 9;
        return 9, true, true;
    }
    var st = (frac * 10.0) as i32;
    if st < 0 { st = 0; }
    if st > 9 { st = 9; }
    let changed = (st as i8) != t.entries[idx].stage;
    t.entries[idx].stage = st as i8;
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
            if e.ticks_left == 0 { e.stage = -1; }
        }
    }
}

fn has_substring(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn ends_with(hay: const u8[:], suf: const u8[:]) -> bool {
    if suf.len == 0 || hay.len < suf.len { return false; }
    return hay[hay.len - suf.len..hay.len] == suf;
}

fn same_block_name(a: u16, b: u16) -> bool {
    if a == b { return true; }
    if blocks::is_air_like(a) || blocks::is_air_like(b) { return false; }
    var na: u8[>..] = [];
    var nb: u8[>..] = [];
    blocks::append_name(a, na);
    blocks::append_name(b, nb);
    return na == nb;
}

fn facing_offset_from_state(st: const u8[:]) -> i32, i32, i32 {
    if has_substring(st, "facing=north") { return 0, 0, -1; }
    if has_substring(st, "facing=south") { return 0, 0, 1; }
    if has_substring(st, "facing=west") { return -1, 0, 0; }
    if has_substring(st, "facing=east") { return 1, 0, 0; }
    if has_substring(st, "facing=up") { return 0, 1, 0; }
    if has_substring(st, "facing=down") { return 0, -1, 0; }
    return 0, 0, 0;
}

const CF_SUPPORT_BELOW: u16 = 0x0001;
const CF_REQ_SOLID:     u16 = 0x0002;
const CF_WALL_AWAY:     u16 = 0x0004;
const CF_VINE:          u16 = 0x0008;
const CF_REQ_ABOVE:     u16 = 0x0010;
const CF_DOOR:          u16 = 0x0020;
const CF_BED:           u16 = 0x0040;
const CF_FACE_MOUNTED:  u16 = 0x0080;
const CF_LANTERN:       u16 = 0x0100;
const CF_CACHED:        u16 = 0x8000;

var g_crack_flag_cache: u16[>..] = [];

fn is_door_name(name: const u8[:]) -> bool {
    return ends_with(name, "_door") && !ends_with(name, "_trapdoor");
}

fn is_wall_attached_facing_away(name: const u8[:]) -> bool {
    return has_substring(name, "wall_torch") || has_substring(name, "wall_sign") ||
           has_substring(name, "wall_banner") || has_substring(name, "wall_fan") ||
           has_substring(name, "wall_head") || has_substring(name, "wall_skull") ||
           has_substring(name, "ladder") || has_substring(name, "tripwire_hook") ||
           name == "minecraft:shelf_mushroom";
}

fn crack_flags(id: u16) -> u16 {
    let idx = id as i64;
    if idx < g_crack_flag_cache.len && (g_crack_flag_cache[idx] & CF_CACHED) != 0 {
        return g_crack_flag_cache[idx];
    }
    while g_crack_flag_cache.len <= idx { g_crack_flag_cache.push(0); }
    var f: u16 = CF_CACHED;
    if blocks::is_air_like(id) {
        g_crack_flag_cache[idx] = f;
        return f;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);

    if !blocks::is_fluid(id) {
        if blocks::is_solid(id) || name == "minecraft:farmland" || name == "minecraft:dirt_path" ||
           name == "minecraft:mud" || name == "minecraft:soul_sand" || name == "minecraft:scaffolding" ||
           name == "minecraft:hopper" || ends_with(name, "_fence") || ends_with(name, "_wall") ||
           ends_with(name, "_glass") {
            f |= CF_SUPPORT_BELOW;
        } else if ends_with(name, "_slab") {
            var st: u8[>..] = [];
            blocks::append_canonical_state(id, st);
            if has_substring(st, "type=top") || has_substring(st, "type=double") { f |= CF_SUPPORT_BELOW; }
        } else if ends_with(name, "_stairs") {
            var st: u8[>..] = [];
            blocks::append_canonical_state(id, st);
            if has_substring(st, "half=top") { f |= CF_SUPPORT_BELOW; }
        }
    }

    if is_door_name(name) { f |= CF_DOOR; }
    if ends_with(name, "_bed") { f |= CF_BED; }
    if name == "minecraft:lever" || ends_with(name, "_button") || name == "minecraft:grindstone" { f |= CF_FACE_MOUNTED; }
    if name == "minecraft:lantern" || name == "minecraft:soul_lantern" { f |= CF_LANTERN; }
    if is_wall_attached_facing_away(name) { f |= CF_WALL_AWAY; }
    if name == "minecraft:vine" { f |= CF_VINE; }

    if id == blocks::TORCH || id == blocks::REDSTONE_TORCH || id == blocks::REDSTONE_WIRE ||
       id == blocks::SHORT_GRASS || id == blocks::WHEAT || id == blocks::SUGAR_CANE ||
       id == blocks::CACTUS || id == blocks::SNOW || id == blocks::SEAGRASS ||
       has_substring(name, "_carpet") || has_substring(name, "pressure_plate") ||
       has_substring(name, "rail") || has_substring(name, "_sapling") ||
       has_substring(name, "_propagule") || has_substring(name, "repeater") ||
       has_substring(name, "comparator") || has_substring(name, "flower") ||
       has_substring(name, "poppy") || has_substring(name, "dandelion") ||
       has_substring(name, "tulip") || has_substring(name, "orchid") ||
       has_substring(name, "allium") || has_substring(name, "azure_bluet") ||
       has_substring(name, "oxeye_daisy") || has_substring(name, "lily_of_the_valley") ||
       has_substring(name, "wither_rose") || has_substring(name, "fern") ||
       (has_substring(name, "mushroom") && name != "minecraft:shelf_mushroom") ||
       has_substring(name, "red_shrub") || has_substring(name, "bamboo") ||
       has_substring(name, "kelp") || has_substring(name, "twisting_vines") ||
       has_substring(name, "dead_bush") || has_substring(name, "sweet_berry_bush") ||
       has_substring(name, "pink_petals") || has_substring(name, "leaf_litter") ||
       has_substring(name, "carrots") || has_substring(name, "potatoes") ||
       has_substring(name, "beetroots") || has_substring(name, "nether_wart") ||
       has_substring(name, "candle") || has_substring(name, "cake") ||
       has_substring(name, "sea_pickle") || has_substring(name, "lily_pad") ||
       has_substring(name, "potted_") || has_substring(name, "soul_torch") ||
       (has_substring(name, "_sign") && !has_substring(name, "_wall_sign") && !has_substring(name, "_hanging_sign")) ||
       (has_substring(name, "_banner") && !has_substring(name, "_wall_banner")) {
        f |= CF_REQ_SOLID;
    }

    if has_substring(name, "weeping_vines") || has_substring(name, "cave_vines") ||
       has_substring(name, "pale_hanging_moss") || has_substring(name, "hanging_roots") ||
       has_substring(name, "spore_blossom") ||
       (has_substring(name, "_hanging_sign") && !has_substring(name, "_wall_hanging_sign")) {
        f |= CF_REQ_ABOVE;
    }

    g_crack_flag_cache[idx] = f;
    return f;
}

fn is_support_below(id: u16) -> bool { return (crack_flags(id) & CF_SUPPORT_BELOW) != 0; }
fn requires_solid_below(id: u16) -> bool { return (crack_flags(id) & CF_REQ_SOLID) != 0; }
fn is_wall_attached(id: u16) -> bool { return (crack_flags(id) & (CF_WALL_AWAY | CF_VINE)) != 0; }
fn requires_support_above(id: u16) -> bool { return (crack_flags(id) & CF_REQ_ABOVE) != 0; }

struct SupportPos {
    x: i32,
    y: i32,
    z: i32,
}

struct PoppedBlock {
    x:         i32,
    y:         i32,
    z:         i32,
    old_state: u16,
    drop_loot: bool,
}

fn has_any_solid_neighbor(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return blocks::is_solid(world::get_block(w, x + 1, y, z)) ||
           blocks::is_solid(world::get_block(w, x - 1, y, z)) ||
           blocks::is_solid(world::get_block(w, x, y, z + 1)) ||
           blocks::is_solid(world::get_block(w, x, y, z - 1));
}

fn is_cactus_crowded(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let n1 = world::get_block(w, x + 1, y, z);
    let n2 = world::get_block(w, x - 1, y, z);
    let n3 = world::get_block(w, x, y, z + 1);
    let n4 = world::get_block(w, x, y, z - 1);
    return blocks::is_solid(n1) || n1 == blocks::CACTUS ||
           blocks::is_solid(n2) || n2 == blocks::CACTUS ||
           blocks::is_solid(n3) || n3 == blocks::CACTUS ||
           blocks::is_solid(n4) || n4 == blocks::CACTUS;
}

// 6-directional BFS support cascade from changed block (x, y, z).
// Appends exact coordinates and prior state of every broken block into `out`.
fn cascade_support_break_collect(w: world::World&, x: i32, y: i32, z: i32, out: PoppedBlock[>..]&) -> i32 {
    var queue: SupportPos[>..] = [];
    queue.push(SupportPos { x: x, y: y, z: z });

    let dx6: i32[6] = [0, 1, -1, 0, 0, 0];
    let dy6: i32[6] = [1, 0, 0, 0, 0, -1];
    let dz6: i32[6] = [0, 0, 0, 1, -1, 0];

    var popped: i32 = 0;
    var head:   i64 = 0;
    while head < queue.len && popped < 128 {
        let cur = queue[head];
        head++;
        for d in 6 {
            let nx = cur.x + dx6[d];
            let ny = cur.y + dy6[d];
            let nz = cur.z + dz6[d];
            if ny < -64 || ny > 319 { continue; }
            let nb = world::get_block(w, nx, ny, nz);
            if blocks::is_air_like(nb) { continue; }

            var unsupported = false;
            var drop_loot = true;
            let cf = crack_flags(nb);

            if (cf & CF_DOOR) != 0 || blocks::is_double_plant(nb) {
                var st: u8[>..] = [];
                blocks::append_canonical_state(nb, st);
                if has_substring(st, "half=upper") {
                    let below = world::get_block(w, nx, ny - 1, nz);
                    var bst: u8[>..] = [];
                    blocks::append_canonical_state(below, bst);
                    if !same_block_name(below, nb) || !has_substring(bst, "half=lower") {
                        unsupported = true;
                        drop_loot = false;
                    }
                } else {
                    let below = world::get_block(w, nx, ny - 1, nz);
                    if !is_support_below(below) {
                        unsupported = true;
                        drop_loot = true;
                    } else {
                        let above = world::get_block(w, nx, ny + 1, nz);
                        var ast: u8[>..] = [];
                        blocks::append_canonical_state(above, ast);
                        if !same_block_name(above, nb) || !has_substring(ast, "half=upper") {
                            unsupported = true;
                            drop_loot = false;
                        }
                    }
                }
            } else if (cf & CF_BED) != 0 {
                var st: u8[>..] = [];
                blocks::append_canonical_state(nb, st);
                let fdx, _, fdz = facing_offset_from_state(st);
                if fdx != 0 || fdz != 0 {
                    if has_substring(st, "part=foot") {
                        let head_b = world::get_block(w, nx + fdx, ny, nz + fdz);
                        if !same_block_name(head_b, nb) {
                            unsupported = true;
                            drop_loot = false;
                        }
                    } else if has_substring(st, "part=head") {
                        let foot_b = world::get_block(w, nx - fdx, ny, nz - fdz);
                        if !same_block_name(foot_b, nb) {
                            unsupported = true;
                            drop_loot = false;
                        }
                    }
                }
            } else if (cf & CF_FACE_MOUNTED) != 0 {
                var st: u8[>..] = [];
                blocks::append_canonical_state(nb, st);
                if has_substring(st, "face=floor") {
                    if !is_support_below(world::get_block(w, nx, ny - 1, nz)) {
                        unsupported = true;
                    }
                } else if has_substring(st, "face=ceiling") {
                    if !blocks::is_solid(world::get_block(w, nx, ny + 1, nz)) {
                        unsupported = true;
                    }
                } else {
                    let fdx, _, fdz = facing_offset_from_state(st);
                    if (fdx != 0 || fdz != 0) && !blocks::is_solid(world::get_block(w, nx - fdx, ny, nz - fdz)) {
                        unsupported = true;
                    }
                }
            } else if (cf & CF_LANTERN) != 0 {
                var st: u8[>..] = [];
                blocks::append_canonical_state(nb, st);
                if has_substring(st, "hanging=true") {
                    let above = world::get_block(w, nx, ny + 1, nz);
                    if blocks::is_air_like(above) || blocks::is_fluid(above) {
                        unsupported = true;
                    }
                } else {
                    if !is_support_below(world::get_block(w, nx, ny - 1, nz)) {
                        unsupported = true;
                    }
                }
            } else if (cf & CF_WALL_AWAY) != 0 {
                var st: u8[>..] = [];
                blocks::append_canonical_state(nb, st);
                let fdx, _, fdz = facing_offset_from_state(st);
                if fdx != 0 || fdz != 0 {
                    if !blocks::is_solid(world::get_block(w, nx - fdx, ny, nz - fdz)) {
                        unsupported = true;
                    }
                } else if !has_any_solid_neighbor(w, nx, ny, nz) {
                    unsupported = true;
                }
            } else if (cf & CF_VINE) != 0 {
                let above = world::get_block(w, nx, ny + 1, nz);
                if !has_any_solid_neighbor(w, nx, ny, nz) && !same_block_name(above, nb) && !blocks::is_solid(above) {
                    unsupported = true;
                    drop_loot = false;
                }
            } else if nb == blocks::CACTUS {
                let below = world::get_block(w, nx, ny - 1, nz);
                if (!blocks::is_solid(below) && below != blocks::CACTUS) || is_cactus_crowded(w, nx, ny, nz) {
                    unsupported = true;
                }
            } else if (cf & CF_REQ_SOLID) != 0 {
                let below = world::get_block(w, nx, ny - 1, nz);
                if !is_support_below(below) && !same_block_name(below, nb) {
                    unsupported = true;
                }
            } else if (cf & CF_REQ_ABOVE) != 0 {
                let above = world::get_block(w, nx, ny + 1, nz);
                if !blocks::is_solid(above) && !same_block_name(above, nb) {
                    unsupported = true;
                }
            }
            if unsupported {
                world::set_block(w, nx, ny, nz, blocks::AIR);
                out.push(PoppedBlock { x: nx, y: ny, z: nz, old_state: nb, drop_loot: drop_loot });
                popped++;
                queue.push(SupportPos { x: nx, y: ny, z: nz });
            }
        }
    }
    return popped;
}

// 6-directional BFS support cascade from broken block (x, y, z). Returns count of popped blocks.
fn cascade_support_break(w: world::World&, x: i32, y: i32, z: i32) -> i32 {
    var popped_list: PoppedBlock[>..] = [];
    return cascade_support_break_collect(w, x, y, z, popped_list);
}
